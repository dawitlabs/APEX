import ApexCore
import Foundation
import Testing

@Suite("Evidence classification")
struct EvidenceTests {
    private func check(_ id: String, _ outcome: CheckOutcome) -> CheckEvidence {
        CheckEvidence(
            checkID: id,
            checkVersion: 1,
            title: id,
            outcome: outcome,
            summary: "summary",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            durationSeconds: 0.5,
            workingDirectory: "<project>"
        )
    }

    private func bundle(_ outcomes: [CheckOutcome]) -> EvidenceBundle {
        EvidenceBundle(
            runID: "00000000-0000-0000-0000-000000000001",
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            projectName: "Example",
            projectRoot: "<project>",
            hostPlatform: "Linux",
            hostArchitecture: "x86_64",
            checks: outcomes.enumerated().map { check("check.\($0.offset)", $0.element) }
        )
    }

    @Test("Only a passed outcome is a passing one")
    func onlyPassedIsPassing() {
        for outcome in CheckOutcome.allCases {
            #expect(outcome.isPassing == (outcome == .passed))
        }
    }

    @Test("A skipped check never counts as assurance")
    func skippedIsNotAssurance() {
        #expect(CheckOutcome.skipped.withholdsAssurance)
        #expect(CheckOutcome.notExecuted.withholdsAssurance)
        #expect(CheckOutcome.unsupported.withholdsAssurance)
        #expect(CheckOutcome.inconclusive.withholdsAssurance)
        #expect(CheckOutcome.passed.withholdsAssurance == false)
    }

    @Test("One failure decides the overall status, however many checks passed")
    func failureDominates() {
        let status = bundle([.passed, .passed, .passed, .passed, .failed]).overallStatus
        #expect(status == .failed)
    }

    @Test("An inconclusive result cannot be averaged away by passing checks")
    func inconclusiveDominatesPasses() {
        #expect(bundle([.passed, .passed, .inconclusive]).overallStatus == .inconclusive)
    }

    @Test("An infrastructure error is reported as a failure, not as a pass")
    func infrastructureErrorFails() {
        #expect(bundle([.passed, .infrastructureError]).overallStatus == .failed)
    }

    @Test("Skipped and unsupported checks alone are not a pass")
    func skippedOnlyIsNotExecuted() {
        #expect(bundle([.skipped, .unsupported, .notExecuted]).overallStatus == .notExecuted)
    }

    @Test("A run with no checks is 'not executed', never passed")
    func emptyRunIsNotExecuted() {
        #expect(bundle([]).overallStatus == .notExecuted)
    }

    @Test("A pass alongside unsupported checks is still a pass for what ran")
    func passWithUnsupported() {
        #expect(bundle([.passed, .unsupported, .skipped]).overallStatus == .passed)
    }

    @Test(
        "Exit codes follow the overall status",
        arguments: [
            ([CheckOutcome.passed], ApexExitCode.success),
            ([.failed], .verificationFailed),
            ([.inconclusive], .verificationFailed),
            ([.skipped], .success),
            ([], .success),
        ]
    )
    func exitCodes(outcomes: [CheckOutcome], expected: ApexExitCode) {
        #expect(bundle(outcomes).exitCode == expected)
    }

    @Test("Unknown test counts stay unknown and never decode as zero")
    func unknownTestCounts() throws {
        let counts = TestCounts(executed: nil, failed: nil)
        let decoded = try ApexJSON.decoder().decode(TestCounts.self, from: try ApexJSON.encoder().encode(counts))
        #expect(decoded.executed == nil)
        #expect(decoded.failed == nil)
    }

    @Test("A test file count is kept apart from an executed test count")
    func fileCountIsNotTestCount() {
        let counts = TestCounts(executed: 4, failed: 0, frameworks: [], testFilesDiscovered: 2)
        #expect(counts.executed != counts.testFilesDiscovered)
    }

    @Test("An evidence bundle round-trips through JSON unchanged")
    func roundTrip() throws {
        let original = bundle([.passed, .failed, .inconclusive])
        let decoded = try EvidenceBundle.decode(from: try ApexJSON.encoder().encode(original))
        #expect(decoded == original)
    }

    @Test("Encoding is deterministic, so identical runs produce identical bytes")
    func deterministicEncoding() throws {
        let original = bundle([.passed, .failed])
        let first = try ApexJSON.encoder().encode(original)
        let second = try ApexJSON.encoder().encode(original)
        #expect(first == second)
    }

    @Test("An evidence file with an unsupported schema version is refused")
    func unsupportedSchema() {
        let json = #"{"schemaVersion": 42}"#
        #expect(throws: ApexError.unsupportedSchemaVersion(found: 42, supported: 1)) {
            try EvidenceBundle.decode(from: Data(json.utf8))
        }
    }

    @Test("Outcome raw values are stable, because they are a published schema")
    func stableRawValues() {
        #expect(CheckOutcome.notExecuted.rawValue == "not_executed")
        #expect(CheckOutcome.infrastructureError.rawValue == "infrastructure_error")
        #expect(CheckOutcome.inconclusive.rawValue == "inconclusive")
        #expect(OverallStatus.notExecuted.rawValue == "not_executed")
    }

    @Test("A command record keeps the tool's exit code apart from the check outcome")
    func commandRecordIsSeparateFromOutcome() {
        let result = ProcessResult(
            invocation: ProcessInvocation(executable: "/usr/bin/swift", arguments: ["test", "--token=secret"], workingDirectory: "/work/p"),
            exitCode: 0,
            terminatedBySignal: false,
            standardOutput: CapturedStream(text: "", totalBytes: 0, truncated: false),
            standardError: .empty,
            duration: 1,
            timedOut: false
        )
        let record = CommandRecord(result: result, redactor: Redactor(projectRoot: "/work/p", homeDirectory: nil))
        #expect(record.exitCode == 0)
        #expect(record.arguments.contains("--token=<redacted>"))
    }
}
