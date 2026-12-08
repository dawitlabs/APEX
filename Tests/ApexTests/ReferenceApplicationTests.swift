import ApexCore
import Foundation
import Testing

/// The reference application, driven through the commands a developer runs.
///
/// Every defect Fixtures/ReferenceApplication/README.md lists is asserted here
/// by the outcome of a real command, and every one is asserted to be gone from
/// the corrected candidate. A fixture whose defects nothing detects demonstrates
/// nothing, and a correction nothing re-checks is a claim.
@Suite("Reference application", .serialized, .enabled(if: CLI.binaryURL != nil))
struct ReferenceApplicationTests {
    private var defective: String {
        Repository.fixtures.appendingPathComponent("ReferenceApplication", isDirectory: true).path
    }

    // MARK: the defective tree

    @Test("the audit finds the layering, lifecycle and capability defects, and exits 1")
    func auditFindsThem() async throws {
        let result = try await CLI.run(["audit", defective, "--no-baseline"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        // Defect 1: the domain reaching into storage.
        #expect(text.contains("arch.forbidden-import"))
        #expect(text.contains("Layer 'core' imports 'TrailmarkData'"))
        // Defect 2: a superseded save applied after the newer one.
        #expect(text.contains("ownership.stale-generation"))
        // Defect 3: a cache that outlived its account.
        #expect(text.contains("ownership.owner-change-without-transfer"))
        // Defect 6: a required capability nothing evidences.
        #expect(text.contains("ecosystem.required-capability-missing"))
        #expect(text.contains("apple.healthkit"))
        // The count itself, because the figure in
        // Documentation/engineering/reference-application.md drifted from 7 to
        // a documented 4 while every assertion around it stayed green: rule
        // IDs alone do not pin a total.
        #expect(text.contains("13 new findings"), "the documented total")
    }

    /// The severity split the documentation records, read from the machine
    /// format rather than the rendered status line.
    @Test("the defective audit reports 13 findings, 5 critical and 8 high")
    func auditFindingCountsAreTheDocumentedOnes() async throws {
        let result = try await CLI.run(["audit", defective, "--no-baseline", "--format", "json"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let root = try #require(
            try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        )
        let findings = try #require(root["findings"] as? [[String: Any]])
        #expect(findings.count == 13)
        let severities = findings.compactMap { $0["severity"] as? String }
        #expect(severities.filter { $0 == "critical" }.count == 5)
        #expect(severities.filter { $0 == "high" }.count == 8)
        #expect(severities.filter { $0 == "medium" || $0 == "low" }.isEmpty)
    }

    @Test("the design audit finds the unresolved token and the 3.26:1 pair, and exits 1")
    func designAuditFindsThem() async throws {
        let result = try await CLI.run(["design", "audit", defective])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        // Defect 4, named twice: the alias itself, and the component using it.
        #expect(text.contains("semantic.color.border.focus"))
        #expect(text.contains("{color.trail.700}"))
        #expect(text.contains("card.activity/error/border"))
        // Defect 5, with the arithmetic rather than a verdict alone.
        #expect(text.contains("3.26:1"))
        #expect(text.contains("below the 4.5:1 requirement"))
        // No score, and the limitation is still printed on a failing run.
        #expect(text.contains("APEX rendered no screen"))
    }

    @Test("two scenario runs of the five verify, and the trace says which")
    func experienceValidateFindsThem() async throws {
        let result = try await CLI.run([
            "experience", "validate", defective,
            "--file", defective + "/traces/session-and-feed.json",
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        #expect(text.contains("5 scenario run(s)"))
        #expect(text.contains("2 verified, 3 violations"))
        // Defect 9, four invariants from one scenario. The cleartext one fires
        // per event that records the plaintext transport, so the retry is
        // visible as having repeated the mistake rather than inheriting it.
        #expect(text.contains("http.unsafe-method-retried-unkeyed"))
        #expect(text.contains("sent 2 POST attempt(s) and none carries an idempotency key"))
        #expect(text.contains("reliability.idempotency-key-missing"))
        #expect(text.contains("persistence.interruption-unrecovered"))
        let cleartextViolations = text.components(separatedBy: "critical transport.cleartext-request").count - 1
        #expect(cleartextViolations == 3,
                "once for the connection and once for each of the two requests, not \(cleartextViolations)")
        // APEX opened no socket: the cleartext claim is the producer's own, and
        // the declared gap saying so is reported rather than swallowed.
        #expect(text.contains("producer_declared_gap"))
        #expect(text.contains("APEX performed no handshake"))
        // The effective provenance is imported whatever the producer declared.
        #expect(text.contains("Provenance: imported — the producer declared 'recorded'"))
    }

    @Test("the capability policy reports no evidence for HealthKit and nothing unknown")
    func ecosystemValidateFindsIt() async throws {
        let result = try await CLI.run(["ecosystem", "validate", defective])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        #expect(text.contains("NO EVIDENCE"))
        #expect(text.contains("apple.healthkit"))
        // Every declaration resolves to a capability this build knows, so
        // nothing is failing for the unrelated reason of a mistyped id.
        #expect(!text.contains("UNKNOWN"))
        #expect(text.contains("0 that established nothing"))
        // An Info.plist with UIBackgroundModes but no remote-notification is
        // not a notifications declaration.
        #expect(!text.contains("apple.user-notifications"))
    }

    @Test("the budget on the scenario that verifies is violated by a number")
    func benchmarkGateFindsIt() async throws {
        let workspace = try TemporaryDirectory()
        let project = try Repository.copyFixture("ReferenceApplication", into: workspace)
        let measured = try await CLI.run([
            "experience", "measure", project.path,
            "--file", project.path + "/traces/session-and-feed.json",
        ])
        #expect(measured.exitCode == ApexExitCode.verificationFailed.rawValue, "\(measured.standardOutput.text)")

        let result = try await CLI.run(["benchmark", "gate", project.path])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        // Defect 7: a scenario that verified and was still too slow.
        #expect(text.contains("VIOLATED"))
        #expect(text.contains("feed.first-page.readiness"))
        #expect(text.contains("420.000 ms"))
        // The two budgets on the scenario that did not verify have no usable
        // sample, which is not a pass and not a violation either.
        #expect(text.contains("MISSING EVIDENCE"))
        #expect(text.contains("imported from an external tool"))
    }

    @Test("a candidate with an empty tests array cannot pass internal testing")
    func certifyGateRefusesIt() async throws {
        let result = try await CLI.run(["certify", "gate", defective, "--stage", "internal_testing"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        #expect(text.contains("FAILED"))
        // Defect 8, and the two requirements it starves.
        #expect(text.contains("native_tests_executed"))
        #expect(text.contains("the candidate carries no test evidence"))
        // A build that was recorded is not a suite that ran.
        #expect(text.contains("PASS         native_compilation"))
        // And a design report nobody handed in establishes nothing, which is
        // not the same as the design checks having passed.
        #expect(text.contains("NOT RUN      design_checks"))
    }

    // MARK: the corrected candidate

    @Test("the corrected candidate passes the audit, the design audit and the trace")
    func correctionIsClean() async throws {
        let workspace = try TemporaryDirectory()
        let project = try Repository.correctedReferenceApplication(into: workspace)

        let audit = try await CLI.run(["audit", project.path, "--no-baseline"])
        #expect(audit.exitCode == ApexExitCode.success.rawValue, "\(audit.standardOutput.text)")
        #expect(audit.standardOutput.text.contains("PASSED"))

        let design = try await CLI.run(["design", "audit", project.path])
        #expect(design.exitCode == ApexExitCode.success.rawValue, "\(design.standardOutput.text)")
        #expect(design.standardOutput.text.contains("0 defect(s)"))

        let trace = try await CLI.run([
            "experience", "validate", project.path,
            "--file", project.path + "/traces/session-and-feed.json",
        ])
        #expect(trace.exitCode == ApexExitCode.success.rawValue, "\(trace.standardOutput.text)")
        #expect(trace.standardOutput.text.contains("6 scenario run(s)"))
        #expect(trace.standardOutput.text.contains("6 verified"))
        // Defect 9 is corrected by behaviour, not by a looser contract: the
        // invariants it broke were evaluated again and held.
        #expect(!trace.standardOutput.text.contains("http.unsafe-method-retried-unkeyed [upload-91]"))
        #expect(trace.standardOutput.text.contains("20 invariant(s) of contract 'sync' evaluated and held"))

        let ecosystem = try await CLI.run(["ecosystem", "validate", project.path])
        #expect(ecosystem.exitCode == ApexExitCode.success.rawValue, "\(ecosystem.standardOutput.text)")
        #expect(ecosystem.standardOutput.text.contains("2 satisfied"))
    }

    /// The README claims no contract was loosened to make the correction pass.
    /// A claim about a fixture that nothing compares is a claim, so this
    /// compares the one contract defect 9 is judged by, in both trees.
    @Test("the sync contract is identical in the defective and corrected trees")
    func theSyncContractIsNotLoosened() throws {
        func syncContract(at path: String) throws -> NSDictionary {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let contracts = try #require(root["contracts"] as? [[String: Any]])
            let sync = try #require(contracts.first { $0["id"] as? String == "sync" })
            return sync as NSDictionary
        }

        let defectiveContract = try syncContract(at: defective + "/.apex/experience.json")
        let correctedContract = try syncContract(
            at: Repository.fixtures
                .appendingPathComponent("ReferenceApplicationCorrection/overlay/.apex/experience.json")
                .path
        )
        #expect(defectiveContract == correctedContract,
                "the correction changed the application, not the judgement")
    }

    @Test("the correction brings all three budgets inside their thresholds")
    func correctionSatisfiesTheBudgets() async throws {
        let workspace = try TemporaryDirectory()
        let project = try Repository.correctedReferenceApplication(into: workspace)
        let measured = try await CLI.run([
            "experience", "measure", project.path,
            "--file", project.path + "/traces/session-and-feed.json",
        ])
        #expect(measured.exitCode == ApexExitCode.success.rawValue, "\(measured.standardOutput.text)")

        let result = try await CLI.run(["benchmark", "gate", project.path])
        #expect(result.exitCode == ApexExitCode.success.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        #expect(text.contains("All 3 budget(s) that gate are satisfied"))
        // Not by raising a threshold: the thresholds are the fixture's own and
        // the overlay does not contain .apex/benchmarks.json.
        #expect(text.contains("158.000 ms"))
        #expect(text.contains("within the budget"))
    }

    @Test("the corrected candidate passes internal testing once the audit is handed in")
    func correctionPassesInternalTesting() async throws {
        let workspace = try TemporaryDirectory()
        let project = try Repository.correctedReferenceApplication(into: workspace)

        let audit = try await CLI.run([
            "audit", project.path, "--no-baseline", "--format", "json",
            "--output", project.appendingPathComponent("audit.json").path,
        ])
        #expect(audit.exitCode == ApexExitCode.success.rawValue, "\(audit.standardOutput.text)")

        let design = try await CLI.run([
            "design", "audit", project.path, "--format", "json",
            "--output", project.appendingPathComponent("design.json").path,
        ])
        #expect(design.exitCode == ApexExitCode.success.rawValue, "\(design.standardOutput.text)")

        let result = try await CLI.run([
            "certify", "gate", project.path, "--stage", "internal_testing",
            "--audit-report", project.appendingPathComponent("audit.json").path,
            "--design-report", project.appendingPathComponent("design.json").path,
        ])
        #expect(result.exitCode == ApexExitCode.success.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        #expect(text.contains("PASSED"))
        #expect(text.contains("4 required rule(s) ran and reported no findings"))
        #expect(text.contains("2 required design check(s) passed"))
        #expect(text.contains("5 test(s) executed"))
        // A pass is still not approval by anybody.
        #expect(text.contains("not approval by Apple or Google"))
    }

    @Test("production still cannot pass here, and names the two reasons that need hardware")
    func productionCannotPassOnThisHost() async throws {
        let workspace = try TemporaryDirectory()
        let project = try Repository.correctedReferenceApplication(into: workspace)

        for arguments in [
            ["audit", project.path, "--no-baseline", "--format", "json", "--output", project.appendingPathComponent("audit.json").path],
            ["ecosystem", "validate", project.path, "--format", "json", "--output", project.appendingPathComponent("caps.json").path],
            ["experience", "accessibility", project.path, "--format", "json", "--output", project.appendingPathComponent("a11y.json").path],
            ["experience", "measure", project.path, "--file", project.path + "/traces/session-and-feed.json"],
            ["benchmark", "gate", project.path, "--format", "json", "--output", project.appendingPathComponent("perf.json").path],
        ] {
            let step = try await CLI.run(arguments)
            #expect(step.exitCode == ApexExitCode.success.rawValue, "\(arguments.first ?? "") — \(step.standardOutput.text)")
        }

        let result = try await CLI.run([
            "certify", "gate", project.path, "--stage", "production",
            "--audit-report", project.appendingPathComponent("audit.json").path,
            "--capability-report", project.appendingPathComponent("caps.json").path,
            "--accessibility-report", project.appendingPathComponent("a11y.json").path,
            "--performance-report", project.appendingPathComponent("perf.json").path,
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        // The portable evidence is accepted.
        #expect(text.contains("PASS         security_rules"))
        #expect(text.contains("PASS         performance_budgets"))
        #expect(text.contains("PASS         native_integration_evidence"))
        // What needs hardware is not rounded up, and the two kinds of absence
        // are kept apart: a host destination is a defect against the
        // requirement, a missing signature is incomplete evidence, and an
        // assistive-technology requirement is unsupported here.
        #expect(text.contains("FAIL         physical_device_testing"))
        #expect(text.contains("INCOMPLETE   signature_verified"))
        #expect(text.contains("UNSUPPORTED  accessibility_evidence"))
        #expect(text.contains("APEX drove no assistive technology"))
    }
}
