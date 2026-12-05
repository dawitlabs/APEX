import ApexCore
import ApexDiscovery
import ApexReporting
import ApexVerification
import Foundation
import Testing

@Suite("Reporting")
struct ReportTests {
    private func record(outcomes: [CheckOutcome] = [.passed]) -> RunRecord {
        let checks = outcomes.enumerated().map { index, outcome in
            CheckEvidence(
                checkID: index == 0 ? "swift.syntax" : "check.\(index)",
                checkVersion: 1,
                title: "Check \(index)",
                outcome: outcome,
                summary: "summary \(index)",
                startedAt: Date(timeIntervalSince1970: 1_700_000_000),
                durationSeconds: 1.25,
                workingDirectory: "<project>",
                toolchain: ToolchainIdentity(tool: "swiftc", path: "/usr/bin/swiftc", versionDescription: "Swift version 6.1.3", targetTriple: "x86_64-unknown-linux-gnu"),
                commands: [CommandRecord(executable: "/usr/bin/swiftc", arguments: ["-frontend", "-parse"], exitCode: 0)],
                files: FileTally(discovered: 3, attempted: 3, passed: 2, failed: 1),
                testCounts: TestCounts(executed: 4, failed: 1, frameworks: [
                    FrameworkTestCounts(framework: "XCTest", executed: 2, failed: 1, source: "all-tests summary"),
                ], testFilesDiscovered: 2),
                diagnostics: [Diagnostic(severity: .error, file: "<project>/A.swift", line: 4, column: 15, message: "broken")],
                limitations: ["Syntax parsing is not compilation."],
                artifacts: [ArtifactReference(kind: "stdout", path: "<project>/.apex/evidence/logs/x.out.log", byteCount: 42)]
            )
        }
        let bundle = EvidenceBundle(
            runID: "00000000-0000-0000-0000-00000000000a",
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            projectName: "Example",
            projectRoot: "<project>",
            hostPlatform: "Linux",
            hostArchitecture: "x86_64",
            checks: checks,
            inventory: InventorySummary(
                detectedKinds: ["swift_package"],
                productionSourceCount: 2,
                testSourceCount: 1,
                unclassifiedSourceCount: 0,
                manifestCount: 1,
                excludedDirectoryCount: 2,
                truncated: false
            ),
            capabilities: [CapabilitySummary(id: "swiftc", state: "available", detail: "Swift version 6.1.3")]
        )
        return RunRecord(evidence: bundle)
    }

    @Test("A run record round-trips through JSON unchanged")
    func roundTrip() throws {
        let original = record(outcomes: [.passed, .failed, .inconclusive])
        let decoded = try RunRecord.decode(from: try ApexJSON.encoder().encode(original))
        #expect(decoded == original)
    }

    @Test("JSON output is valid JSON and carries no terminal escape codes")
    func jsonIsClean() throws {
        let renderer = ReportRenderer(style: .init(color: true, verbose: true))
        let json = try renderer.render(record(outcomes: [.failed]), as: .json)
        #expect(json.contains("\u{001B}[") == false, "colour must never reach machine output")
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        #expect(parsed?["schemaVersion"] as? Int == 1)
    }

    @Test("JSON output is byte-identical across renders of the same evidence")
    func jsonIsDeterministic() throws {
        let renderer = ReportRenderer(style: .init(color: false))
        let subject = record(outcomes: [.passed, .failed])
        #expect(try renderer.render(subject, as: .json) == (try renderer.render(subject, as: .json)))
    }

    @Test("Markdown names the outcome and refuses to publish a score")
    func markdownContent() throws {
        let renderer = ReportRenderer(style: .init(color: false))
        let markdown = try renderer.render(record(outcomes: [.passed, .failed]), as: .markdown)
        #expect(markdown.contains("# APEX verification report"))
        #expect(markdown.contains("**FAILED**"))
        #expect(markdown.contains("## What this report does not claim"))
        #expect(markdown.contains("no overall engineering score"))
        #expect(markdown.contains("Syntax parsing is not compilation."))
    }

    @Test("Markdown records the limitations of every check")
    func markdownKeepsLimitations() throws {
        let renderer = ReportRenderer(style: .init(color: false))
        let markdown = try renderer.render(record(), as: .markdown)
        #expect(markdown.contains("Limitations:"))
    }

    @Test("Terminal output has no escape codes when colour is off")
    func terminalWithoutColor() throws {
        let plain = ReportRenderer(style: .init(color: false)).terminal(record())
        #expect(plain.contains("\u{001B}[") == false)
        let colored = ReportRenderer(style: .init(color: true)).terminal(record())
        #expect(colored.contains("\u{001B}["))
    }

    @Test("Terminal output distinguishes test files from executed tests")
    func terminalSeparatesFilesFromTests() throws {
        let plain = ReportRenderer(style: .init(color: false)).terminal(record())
        #expect(plain.contains("(files, not tests)"))
    }

    @Test("An unknown test count renders as 'unknown', never as 0")
    func unknownRendersAsUnknown() throws {
        var subject = record()
        subject.evidence.checks[0].testCounts = TestCounts(executed: nil, failed: nil)
        let plain = ReportRenderer(style: .init(color: false)).terminal(subject)
        #expect(plain.contains("unknown executed"))
        #expect(plain.contains("0 executed") == false)
    }

    @Test(
        "Outcome labels never describe an unrun check as a pass",
        arguments: CheckOutcome.allCases
    )
    func labelsAreHonest(outcome: CheckOutcome) {
        let label = ReportRenderer.label(for: outcome)
        if outcome != .passed {
            #expect(label != "PASS")
        } else {
            #expect(label == "PASS")
        }
    }

    @Test("Recommendations are derived from recorded outcomes only")
    func recommendations() {
        var subject = record(outcomes: [.failed])
        subject.evidence.checks[0].checkID = "swiftpm.test"
        subject.evidence.checks[0].outcome = .notExecuted
        let lines = Recommendations.derive(from: subject)
        #expect(lines.contains { $0.contains("--allow-test") })
    }

    @Test("A run with no checks recommends running verify")
    func recommendsVerify() {
        let empty = RunRecord(evidence: EvidenceBundle(
            runID: "r", generatedAt: Date(), projectName: "p", projectRoot: "<project>",
            hostPlatform: "Linux", hostArchitecture: "x86_64", checks: []
        ))
        #expect(Recommendations.derive(from: empty).contains { $0.contains("apex verify") })
    }

    @Test("An unknown report format is refused with the valid options named")
    func unknownFormat() {
        #expect(throws: ApexError.self) { try ReportFormat.parse("pdf") }
        #expect((try? ReportFormat.parse("MARKDOWN")) == .markdown)
    }
}

@Suite("Evidence store")
struct EvidenceStoreTests {
    private func record(id: String, at date: Date, outcome: CheckOutcome = .passed) -> RunRecord {
        RunRecord(evidence: EvidenceBundle(
            runID: id,
            generatedAt: date,
            projectName: "Example",
            projectRoot: "<project>",
            hostPlatform: "Linux",
            hostArchitecture: "x86_64",
            checks: [CheckEvidence(
                checkID: "swift.syntax", checkVersion: 1, title: "t", outcome: outcome,
                summary: "s", startedAt: date, durationSeconds: 0, workingDirectory: "<project>"
            )]
        ))
    }

    @Test("Reading before anything was verified reports that there is no evidence")
    func noEvidence() throws {
        let directory = try TemporaryDirectory()
        let store = EvidenceStore(directory: directory.url.appendingPathComponent("evidence"))
        #expect(throws: ApexError.self) { try store.loadLatest() }
        do {
            _ = try store.loadLatest()
        } catch let error as ApexError {
            #expect(error.exitCode == .usageError)
        }
    }

    @Test("A saved record reloads identically")
    func saveAndLoad() throws {
        let directory = try TemporaryDirectory()
        let store = EvidenceStore(directory: directory.url.appendingPathComponent("evidence"))
        let original = record(id: "abcdef12-0000-0000-0000-000000000000", at: Date(timeIntervalSince1970: 1_700_000_000))
        let url = try store.save(original)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try store.load(at: url) == original)
    }

    @Test("The latest record is the most recent run")
    func latestIsNewest() throws {
        let directory = try TemporaryDirectory()
        let store = EvidenceStore(directory: directory.url.appendingPathComponent("evidence"))
        try store.save(record(id: "11111111-0000-0000-0000-000000000000", at: Date(timeIntervalSince1970: 1_700_000_000)))
        try store.save(record(id: "22222222-0000-0000-0000-000000000000", at: Date(timeIntervalSince1970: 1_700_003_600), outcome: .failed))
        let latest = try store.loadLatest().record
        #expect(latest.evidence.runID == "22222222-0000-0000-0000-000000000000")
        #expect(store.runFiles().count == 2)
    }

    @Test("Run file names sort chronologically")
    func fileNamesSort() throws {
        let early = EvidenceStore.fileName(for: record(id: "aaaaaaaa-0000-0000-0000-000000000000", at: Date(timeIntervalSince1970: 1_700_000_000)))
        let late = EvidenceStore.fileName(for: record(id: "bbbbbbbb-0000-0000-0000-000000000000", at: Date(timeIntervalSince1970: 1_800_000_000)))
        #expect(early < late)
        #expect(early.hasPrefix("run-"))
        #expect(early.hasSuffix(".json"))
    }

    @Test("A corrupt evidence file is reported, not silently ignored")
    func corruptFile() throws {
        let directory = try TemporaryDirectory()
        let evidenceDirectory = try directory.makeDirectory("evidence")
        try "not json".write(to: evidenceDirectory.appendingPathComponent("run-20260101T000000Z-aaaaaaaa.json"), atomically: true, encoding: .utf8)
        let store = EvidenceStore(directory: evidenceDirectory)
        #expect(throws: ApexError.self) { try store.loadLatest() }
    }

    @Test("An evidence file from a newer schema is refused with its version named")
    func futureSchema() throws {
        let directory = try TemporaryDirectory()
        let evidenceDirectory = try directory.makeDirectory("evidence")
        try #"{"schemaVersion": 7}"#.write(
            to: evidenceDirectory.appendingPathComponent("run-20260101T000000Z-aaaaaaaa.json"),
            atomically: true, encoding: .utf8
        )
        #expect(throws: ApexError.unsupportedSchemaVersion(found: 7, supported: 1)) {
            try EvidenceStore(directory: evidenceDirectory).loadLatest()
        }
    }
}
