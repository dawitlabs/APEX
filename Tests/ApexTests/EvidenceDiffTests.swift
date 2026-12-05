import ApexCore
import ApexDiscovery
import ApexReporting
import Foundation
import Testing

@Suite("Evidence comparison")
struct EvidenceDiffTests {
    private func evidence(
        checkID: String = "swiftpm.test",
        componentID: String? = "swiftpm:.",
        outcome: CheckOutcome,
        checkVersion: Int = 1,
        executed: Int? = nil,
        failed: Int? = nil,
        toolchain: String? = nil,
        filesAttempted: Int? = nil
    ) -> CheckEvidence {
        CheckEvidence(
            checkID: checkID,
            checkVersion: checkVersion,
            title: checkID,
            outcome: outcome,
            summary: "fixture",
            startedAt: Date(timeIntervalSince1970: 1_765_000_000),
            durationSeconds: 1,
            workingDirectory: "<project>",
            componentID: componentID,
            ecosystem: "swift",
            toolchain: toolchain.map { ToolchainIdentity(tool: "swift", versionDescription: $0) },
            files: filesAttempted.map { FileTally(discovered: $0, attempted: $0, passed: $0) },
            testCounts: executed == nil && failed == nil ? nil : TestCounts(executed: executed, failed: failed)
        )
    }

    private func record(
        _ checks: [CheckEvidence],
        projectName: String = "Fixture",
        runID: String = UUID().uuidString,
        schemaVersion: Int = EvidenceBundle.currentSchemaVersion,
        components: [ComponentSummary]? = nil
    ) -> RunRecord {
        RunRecord(evidence: EvidenceBundle(
            schemaVersion: schemaVersion,
            runID: runID,
            generatedAt: Date(),
            projectName: projectName,
            projectRoot: "<project>",
            hostPlatform: "Linux",
            hostArchitecture: "x86_64",
            checks: checks,
            inventory: components.map { summaries in
                InventorySummary(
                    detectedKinds: ["swift_package"],
                    productionSourceCount: 1,
                    testSourceCount: 1,
                    unclassifiedSourceCount: 0,
                    manifestCount: 1,
                    excludedDirectoryCount: 0,
                    truncated: false,
                    components: summaries
                )
            }
        ))
    }

    @Test("An identical run is unchanged")
    func unchanged() {
        let checks = [evidence(outcome: .passed, executed: 10)]
        let comparison = EvidenceDiff.compare(baseline: record(checks), current: record(checks))
        #expect(comparison.verdict == DiffVerdict.unchanged.rawValue)
        #expect(comparison.exitCode == .success)
        #expect(comparison.regressions.isEmpty)
    }

    @Test("A passing check that now fails is a regression")
    func passedToFailed() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed, executed: 10)]),
            current: record([evidence(outcome: .failed, executed: 10, failed: 1)])
        )
        #expect(comparison.verdict == DiffVerdict.regressed.rawValue)
        #expect(comparison.exitCode == .verificationFailed)
        #expect(comparison.regressions.count == 1)
    }

    /// The acceptance criterion: assurance can be lost without anything
    /// failing. A check that stops running is a regression.
    @Test("A passing check that stops running is a regression, for every non-passing outcome")
    func passedToNotExecuted() {
        for outcome in [CheckOutcome.notExecuted, .skipped, .unsupported, .inconclusive] {
            let comparison = EvidenceDiff.compare(
                baseline: record([evidence(outcome: .passed, executed: 10)]),
                current: record([evidence(outcome: outcome)])
            )
            #expect(comparison.verdict == DiffVerdict.regressed.rawValue, "\(outcome.rawValue)")
            #expect(comparison.regressions.first?.detail.contains("assurance was lost") == true, "\(outcome.rawValue)")
        }
    }

    @Test("A check that disappeared while passing is a regression, not an improvement")
    func disappearingCheckIsARegression() {
        let comparison = EvidenceDiff.compare(
            baseline: record([
                evidence(checkID: "swift.syntax", outcome: .passed),
                evidence(checkID: "swiftpm.test", outcome: .passed, executed: 10),
            ]),
            current: record([evidence(checkID: "swift.syntax", outcome: .passed)])
        )
        #expect(comparison.verdict == DiffVerdict.regressed.rawValue)
        #expect(comparison.changes.contains { $0.kind == .checkRemoved && $0.checkID == "swiftpm.test" })
    }

    /// The mutation this exists to catch: a run where the failing check simply
    /// stopped running must not read as "fewer failures, so better".
    @Test("Fewer failures are not an improvement when the failing check stopped running")
    func fewerFailuresIsNotProgress() {
        let comparison = EvidenceDiff.compare(
            baseline: record([
                evidence(checkID: "swiftpm.test", outcome: .failed, executed: 10, failed: 3),
                evidence(checkID: "swift.syntax", outcome: .passed),
            ]),
            current: record([evidence(checkID: "swift.syntax", outcome: .passed)])
        )
        #expect(comparison.verdict != DiffVerdict.improved.rawValue)
        #expect(comparison.improvements.isEmpty)
        #expect(comparison.notes.contains { $0.contains("not an improvement") })
    }

    @Test("A failing check that now passes is an improvement")
    func failedToPassed() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .failed, executed: 10, failed: 2)]),
            current: record([evidence(outcome: .passed, executed: 10)])
        )
        #expect(comparison.verdict == DiffVerdict.improved.rawValue)
        #expect(comparison.improvements.count == 1)
        #expect(comparison.exitCode == .success)
    }

    @Test("An inconclusive check that now fails is a regression")
    func inconclusiveToFailed() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .inconclusive)]),
            current: record([evidence(outcome: .failed, executed: 4, failed: 1)])
        )
        #expect(comparison.verdict == DiffVerdict.regressed.rawValue)
    }

    @Test("A fall in the executed count is a coverage change, not a regression")
    func fewerTestsIsAScopeChange() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed, executed: 20)]),
            current: record([evidence(outcome: .passed, executed: 12)])
        )
        #expect(comparison.verdict == DiffVerdict.scopeChanged.rawValue)
        #expect(comparison.regressions.isEmpty)
        #expect(comparison.changes.contains { $0.kind == .scopeChanged && $0.detail.contains("20 to 12") })
    }

    @Test("A known executed count that becomes unknown is a regression")
    func unknownCountIsARegression() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed, executed: 20)]),
            current: record([evidence(outcome: .passed)])
        )
        #expect(comparison.verdict == DiffVerdict.regressed.rawValue)
        #expect(comparison.regressions.first?.detail.contains("unknown count is not zero") == true)
    }

    @Test("A check whose own definition changed is incomparable, not compared")
    func changedCheckDefinition() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed, checkVersion: 1)]),
            current: record([evidence(outcome: .failed, checkVersion: 2)])
        )
        #expect(comparison.verdict == DiffVerdict.incomparable.rawValue)
        #expect(comparison.exitCode == .usageError)
    }

    @Test("Two different projects are never compared")
    func differentProjects() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed)], projectName: "Alpha"),
            current: record([evidence(outcome: .failed)], projectName: "Beta")
        )
        #expect(comparison.verdict == DiffVerdict.incomparable.rawValue)
        #expect(comparison.changes.isEmpty)
        #expect(comparison.notes.contains { $0.contains("different projects") })
    }

    @Test("The same check id on different components is not compared across them")
    func componentsAreNotCrossCompared() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(componentID: "gradle:app", outcome: .passed, executed: 5)]),
            current: record([evidence(componentID: "gradle:core", outcome: .passed, executed: 5)])
        )
        #expect(comparison.changes.contains { $0.kind == .checkRemoved && $0.componentID == "gradle:app" })
        #expect(comparison.changes.contains { $0.kind == .checkAdded && $0.componentID == "gradle:core" })
        #expect(comparison.verdict == DiffVerdict.regressed.rawValue, "the passing check on gradle:app is gone")
    }

    @Test("A changed toolchain is reported as a scope change")
    func changedToolchain() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed, executed: 5, toolchain: "Swift 6.1.3")]),
            current: record([evidence(outcome: .passed, executed: 5, toolchain: "Swift 6.2.0")])
        )
        #expect(comparison.changes.contains { $0.kind == .scopeChanged && $0.detail.contains("toolchain") })
    }

    @Test("A component that disappeared is named in the notes")
    func componentIdentityChange() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed)], components: [
                ComponentSummary(id: "gradle:app", classification: "android_application", ecosystem: "kotlin", sourceCount: 2),
            ]),
            current: record([evidence(outcome: .passed)], components: [
                ComponentSummary(id: "gradle:application", classification: "android_application", ecosystem: "kotlin", sourceCount: 2),
            ])
        )
        #expect(comparison.notes.contains { $0.contains("gradle:app") && $0.contains("not as fixed") })
        #expect(comparison.notes.contains { $0.contains("gradle:application") })
    }

    @Test("Fewer files attempted is a scope change")
    func fewerFilesIsAScopeChange() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(checkID: "swift.syntax", outcome: .passed, filesAttempted: 87)]),
            current: record([evidence(checkID: "swift.syntax", outcome: .passed, filesAttempted: 40)])
        )
        #expect(comparison.changes.contains { $0.kind == .scopeChanged && $0.detail.contains("87 to 40") })
    }

    @Test("The comparison renders for a human and as JSON, with no escape codes in the JSON")
    func rendering() throws {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed, executed: 10)]),
            current: record([evidence(outcome: .failed, executed: 10, failed: 1)])
        )
        let terminal = EvidenceDiff.terminal(comparison, color: false)
        #expect(terminal.contains("REGRESSION"))
        #expect(terminal.contains("\u{001B}[") == false)

        let json = try EvidenceDiff.json(comparison)
        #expect(json.contains("\u{001B}[") == false)
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        #expect(parsed?["verdict"] as? String == "regressed")
        #expect(parsed?["schemaVersion"] as? Int == 1)
    }

    @Test("Colour is emitted only when asked for")
    func colorIsOptional() {
        let comparison = EvidenceDiff.compare(
            baseline: record([evidence(outcome: .passed)]),
            current: record([evidence(outcome: .failed)])
        )
        #expect(EvidenceDiff.terminal(comparison, color: true).contains("\u{001B}["))
    }
}
