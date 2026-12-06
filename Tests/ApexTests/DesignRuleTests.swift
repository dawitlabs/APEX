import ApexCore
import ApexDesign
import ApexDiscovery
import ApexSentinel
import Foundation
import Testing

@Suite("Design Sentinel rules")
struct DesignSentinelRuleTests {
    /// The design rules need a project the scanner recognises, so each test
    /// writes a package and copies a design-system fixture's contents into it.
    private func project(_ fixture: String) throws -> TemporaryDirectory {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let source = Repository.fixtures.appendingPathComponent(fixture, isDirectory: true)
        let manager = FileManager.default
        for relative in try manager.subpathsOfDirectory(atPath: source.path) {
            let origin = source.appendingPathComponent(relative)
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: origin.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue { continue }
            let text = try String(contentsOf: origin, encoding: .utf8)
            _ = try directory.write(text, to: relative)
        }
        return directory
    }

    private var designRuleIDs: [String] {
        DesignSentinelRules.all.map { type(of: $0).descriptor.id }
    }

    @Test("Twelve rules ship, one per check, each with its own id")
    func oneRulePerCheck() {
        #expect(DesignSentinelRules.all.count == DesignCheckID.allCases.count)
        #expect(Set(designRuleIDs).count == DesignSentinelRules.all.count)
        for id in designRuleIDs {
            #expect(id.hasPrefix("design."), Comment(rawValue: id))
        }
    }

    @Test("Each rule states its limitations and names at least one reference")
    func descriptorsAreComplete() {
        for rule in DesignSentinelRules.all {
            let descriptor = type(of: rule).descriptor
            #expect(!descriptor.limitations.isEmpty, Comment(rawValue: descriptor.id))
            #expect(!descriptor.references.isEmpty, Comment(rawValue: descriptor.id))
            #expect(!descriptor.remediation.isEmpty, Comment(rawValue: descriptor.id))
        }
    }

    @Test("A project with no design system reports not_applicable for every design rule, never a pass")
    func noDesignSystem() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let report = try audit(directory)
        for id in designRuleIDs {
            #expect(report.outcome(id) == .notApplicable, Comment(rawValue: id))
            #expect(report.findings(ruleID: id).isEmpty, Comment(rawValue: id))
        }
    }

    @Test("The clean fixture passes every design rule with no finding")
    func cleanFixture() throws {
        let report = try audit(try project("DesignSystemProject"))
        for id in designRuleIDs {
            let outcome = try #require(report.outcome(id), Comment(rawValue: id))
            #expect(outcome == .passed || outcome == .notApplicable, Comment(rawValue: "\(id): \(outcome.rawValue)"))
            #expect(report.findings(ruleID: id).isEmpty, Comment(rawValue: id))
        }
    }

    @Test("The broken fixture produces a finding under the rule that owns it, and under no other")
    func brokenFixtureAttribution() throws {
        let report = try audit(try project("BrokenDesignSystem"))
        let expected = [
            "design.unresolved-token", "design.brand-token", "design.contrast-violation",
            "design.typography-contract", "design.incompatible-unit", "design.touch-target",
            "design.layout-policy", "design.icon-reference", "design.component-contract",
            "design.flow-contract", "design.motion-policy",
        ]
        for id in expected {
            #expect(!report.findings(ruleID: id).isEmpty, Comment(rawValue: id))
            #expect(report.outcome(id) == .findings, Comment(rawValue: id))
        }
        // The evidence record the fixture names does not exist, so the rule
        // that reports it establishes nothing rather than finding something.
        #expect(report.outcome("design.missing-evidence")?.isIncomplete == true)
    }

    @Test("A finding's remediation is about its own check")
    func remediationIsSpecific() throws {
        let report = try audit(try project("BrokenDesignSystem"))
        let flow = try #require(report.findings(ruleID: "design.flow-contract").first)
        #expect(flow.remediation.lowercased().contains("destination") || flow.remediation.lowercased().contains("flow"))
        let touch = try #require(report.findings(ruleID: "design.touch-target").first)
        #expect(!touch.remediation.lowercased().contains("unit conversion"))
    }

    @Test("Every design finding carries a fingerprint, so a baseline can hold it")
    func fingerprints() throws {
        let report = try audit(try project("BrokenDesignSystem"))
        var fingerprints: Set<String> = []
        var designFindings = 0
        for finding in report.findings where finding.ruleID.hasPrefix("design.") {
            designFindings += 1
            #expect(!finding.fingerprint.isEmpty)
            fingerprints.insert(finding.fingerprint)
        }
        #expect(designFindings > 30)
        #expect(fingerprints.count == designFindings)
    }

    @Test("A baselined design finding is accepted and still reported; a new one is not")
    func baselineAcceptance() throws {
        let directory = try project("BrokenDesignSystem")
        let first = try audit(directory)
        #expect(!first.findings.filter { $0.ruleID.hasPrefix("design.") }.isEmpty)

        let committed = SentinelBaseline(
            createdAt: first.generatedAt,
            projectName: first.projectName,
            policyID: SentinelPolicy.default.identity,
            ruleVersions: Dictionary(
                first.evaluations.map { ($0.ruleID, $0.ruleVersion) },
                uniquingKeysWith: { earlier, _ in earlier }
            ),
            rulesCovered: Array(Set(first.evaluations.map(\.ruleID))).sorted(),
            entries: first.findings.map { BaselineEntry(finding: $0) }
        )
        let second = try audit(directory, baseline: committed)
        #expect(second.newFindings.filter { $0.ruleID.hasPrefix("design.") }.isEmpty)
        #expect(second.findings.contains { $0.ruleID == "design.unresolved-token" })
        let accepted = try #require(second.findings(ruleID: "design.flow-contract").first)
        #expect(accepted.suppression?.kind == .baselined)

        // One more defect, and only that one is new: the fingerprint carries
        // the subject, so a second unreachable destination is not the first.
        let document = try String(
            contentsOf: directory.url.appendingPathComponent(".apex/design.json"),
            encoding: .utf8
        )
        _ = try directory.write(
            document.replacingOccurrences(of: "\"orphan\"", with: "\"orphan-two\""),
            to: ".apex/design.json"
        )
        let third = try audit(directory, baseline: committed)
        let newDesign = third.newFindings.filter { $0.ruleID.hasPrefix("design.") }
        #expect(newDesign.count == 1)
        #expect(try #require(newDesign.first).location.locator == "checkout/orphan-two")
    }

    @Test("Selecting one design rule runs that one and reports the other eleven as skipped, with the reason")
    func ruleSelection() throws {
        let directory = try project("BrokenDesignSystem")
        let single = try audit(directory, selection: RuleSelection(ruleIDs: ["design.contrast-violation"]))
        #expect(single.outcome("design.contrast-violation") == .findings)
        #expect(!single.findings(ruleID: "design.contrast-violation").isEmpty)
        for id in designRuleIDs where id != "design.contrast-violation" {
            #expect(single.outcome(id) == .skipped, Comment(rawValue: id))
            #expect(single.findings(ruleID: id).isEmpty, Comment(rawValue: id))
            let evaluation = try #require(single.evaluation(id), Comment(rawValue: id))
            #expect(evaluation.summary.contains("--rule"), Comment(rawValue: id))
        }
    }

    @Test("A design.json that is not valid JSON is inconclusive under every design rule, not a pass")
    func unreadableDocument() throws {
        let directory = try project("DesignSystemProject")
        _ = try directory.write("{ not json", to: ".apex/design.json")
        let report = try audit(directory)
        for id in designRuleIDs {
            let outcome = try #require(report.outcome(id), Comment(rawValue: id))
            #expect(outcome == .inconclusive, Comment(rawValue: "\(id): \(outcome.rawValue)"))
            #expect(outcome.establishesAbsence == false)
        }
    }

    @Test("An unreadable token document makes a clean check inconclusive rather than passed")
    func unreadableTokenDocument() throws {
        let directory = try project("DesignSystemProject")
        try FileManager.default.removeItem(at: directory.url.appendingPathComponent("tokens/semantic.json"))
        let report = try audit(directory)
        let evaluation = try #require(report.evaluation("design.contrast-violation"))
        #expect(evaluation.outcome != .passed)
        #expect(evaluation.limitations.contains { $0.contains("not read") })
    }

    @Test("A design rule reads only through the bounded file reader, so a token file outside the root is refused")
    func pathConfinement() throws {
        let directory = try project("DesignSystemProject")
        let document = try String(
            contentsOf: directory.url.appendingPathComponent(".apex/design.json"),
            encoding: .utf8
        )
        let escaped = document.replacingOccurrences(
            of: "\"tokens/primitives.json\"",
            with: "\"../../../etc/passwd\""
        )
        _ = try directory.write(escaped, to: ".apex/design.json")
        let report = try audit(directory)
        let outcome = try #require(report.outcome("design.unresolved-token"))
        #expect(outcome != .passed)
        #expect(outcome.isIncomplete)
    }
}
