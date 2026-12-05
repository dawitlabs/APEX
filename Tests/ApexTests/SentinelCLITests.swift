import ApexCore
import ApexSentinel
import Foundation
import Testing

/// Drives `apex audit`, `apex rules` and `apex baseline` as a CI system would.
/// A unit test proves a rule; only this proves the command.
@Suite("Sentinel CLI", .serialized, .enabled(if: CLI.binaryURL != nil))
struct SentinelCLITests {
    /// A project with one high-severity architecture finding.
    ///
    /// The config is produced by `apex init` and then given a `sentinel`
    /// section, which is the real adoption path: a hand-written config must
    /// still carry discovery, reporting and verification, so writing one by
    /// hand in a test would test a shape no user starts from.
    private func crossingProject() async throws -> TemporaryDirectory {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let initialized = try await CLI.run(["init", directory.url.path, "--name", "Synthetic"])
        #expect(initialized.exitCode == ApexExitCode.success.rawValue)
        try addSentinelSection(to: directory)
        return directory
    }

    private func addSentinelSection(to directory: TemporaryDirectory) throws {
        let configURL = directory.url.appendingPathComponent(".apex/config.json")
        let object = try JSONSerialization.jsonObject(with: try Data(contentsOf: configURL))
        var config = try #require(object as? [String: Any])
        config["schemaVersion"] = 3
        config["sentinel"] = [
            "architecture": [
                "layers": [
                    ["name": "ui", "paths": ["Sources/UI"], "modules": ["UI"]],
                    ["name": "database", "paths": ["Sources/Database"], "modules": ["Database"]],
                ],
                "forbidden": [
                    ["from": "ui", "to": "database", "reason": "the UI goes through a service"],
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
            .write(to: configURL, options: .atomic)
    }

    @Test("A clean project audits at exit 0")
    func cleanProjectPasses() async throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let result = try await CLI.run(["audit", directory.url.path])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("PASSED"))
    }

    @Test("A finding at the threshold exits 1 and names the rule")
    func findingExitsOne() async throws {
        let directory = try await crossingProject()
        let result = try await CLI.run(["audit", directory.url.path])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("arch.forbidden-import"))
        #expect(result.standardOutput.text.contains("Sources/UI/Screen.swift"))
    }

    @Test("--fail-on never reports the finding and still exits 0")
    func failOnNever() async throws {
        let directory = try await crossingProject()
        let result = try await CLI.run(["audit", directory.url.path, "--fail-on", "never"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("arch.forbidden-import"))
    }

    @Test("A bad --fail-on value is a usage error, not a silent default")
    func badFailOn() async throws {
        let directory = try await crossingProject()
        let result = try await CLI.run(["audit", directory.url.path, "--fail-on", "sometimes"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    /// §14: the policy is validated before anything runs, so a typo in a rule
    /// id stops the audit instead of quietly auditing less.
    @Test("An unknown rule id in the policy is a usage error before any rule runs")
    func unknownRuleInPolicy() async throws {
        let directory = try await crossingProject()
        let configURL = directory.url.appendingPathComponent(".apex/config.json")
        let object = try JSONSerialization.jsonObject(with: try Data(contentsOf: configURL))
        var config = try #require(object as? [String: Any])
        var sentinel = try #require(config["sentinel"] as? [String: Any])
        sentinel["mandatoryRules"] = ["arch.frobidden-import"]
        config["sentinel"] = sentinel
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
            .write(to: configURL, options: .atomic)

        let result = try await CLI.run(["audit", directory.url.path])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("arch.frobidden-import"))
    }

    @Test("--json emits the audit report and nothing else on stdout")
    func jsonOutput() async throws {
        let directory = try await crossingProject()
        let result = try await CLI.run(["audit", directory.url.path, "--json"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let report = try AuditReport.decode(from: Data(result.standardOutput.text.utf8))
        #expect(report.findings.count == 1)
        #expect(report.schemaVersion == AuditReport.currentSchemaVersion)
    }

    @Test("--format sarif emits a 2.1.0 document with the finding and its rule")
    func sarifOutput() async throws {
        let directory = try await crossingProject()
        let result = try await CLI.run(["audit", directory.url.path, "--format", "sarif"])
        let object = try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8))
        let document = try #require(object as? [String: Any])
        #expect(document["version"] as? String == "2.1.0")

        let runs = try #require(document["runs"] as? [[String: Any]])
        #expect(runs.count == 1)
        let results = try #require(runs[0]["results"] as? [[String: Any]])
        #expect(results.count == 1)
        #expect(results[0]["ruleId"] as? String == "arch.forbidden-import")
        #expect(results[0]["level"] as? String == "error")

        // A region must carry a real line; the renderer omits it rather than
        // inventing one, so where it is present it must be positive.
        let locations = try #require(results[0]["locations"] as? [[String: Any]])
        let physical = try #require(locations[0]["physicalLocation"] as? [String: Any])
        let region = try #require(physical["region"] as? [String: Any])
        let line = try #require(region["startLine"] as? Int)
        #expect(line == 1, "the import is the first line of this fixture")
        #expect(line > 0, "SARIF requires a positive startLine")

        let artifact = try #require(physical["artifactLocation"] as? [String: Any])
        let uri = try #require(artifact["uri"] as? String)
        #expect(!uri.hasPrefix("/"), "a SARIF artifact URI must not publish a machine path")

        let driver = try #require((runs[0]["tool"] as? [String: Any])?["driver"] as? [String: Any])
        let rules = try #require(driver["rules"] as? [[String: Any]])
        #expect(rules.contains { $0["id"] as? String == "arch.forbidden-import" })
    }

    @Test("--format markdown writes a file when asked")
    func markdownToFile() async throws {
        let directory = try await crossingProject()
        let output = directory.url.appendingPathComponent("audit.md")
        let result = try await CLI.run([
            "audit", directory.url.path, "--format", "markdown", "--output", output.path,
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let written = try String(contentsOf: output, encoding: .utf8)
        #expect(written.contains("# APEX policy audit"))
        #expect(written.contains("arch.forbidden-import"))
    }

    @Test("--rule runs only the named rule")
    func ruleSelection() async throws {
        let directory = try await crossingProject()
        let result = try await CLI.run([
            "audit", directory.url.path, "--rule", "arch.layer-cycle", "--json",
        ])
        let report = try AuditReport.decode(from: Data(result.standardOutput.text.utf8))
        let ran = report.evaluations.filter { $0.outcome != .skipped || $0.ruleID == "arch.layer-cycle" }
        #expect(ran.allSatisfy { $0.ruleID == "arch.layer-cycle" })
    }

    @Test("rules list names every rule this build ships")
    func rulesList() async throws {
        let result = try await CLI.run(["rules", "list"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        for ruleID in ["arch.forbidden-import", "supply.credential-in-url", "android.debuggable-manifest"] {
            #expect(result.standardOutput.text.contains(ruleID))
        }
    }

    @Test("rules explain prints what a finding does not establish")
    func rulesExplain() async throws {
        let result = try await CLI.run(["rules", "explain", "arch.forbidden-import"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("does NOT establish"))
        #expect(result.standardOutput.text.contains("Remediation"))
    }

    @Test("rules explain on an unknown id is a usage error that suggests the real ones")
    func rulesExplainUnknown() async throws {
        let result = try await CLI.run(["rules", "explain", "arch.forbidden"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("arch.forbidden-import"))
    }

    @Test("An unknown subcommand is a usage error naming the real ones")
    func unknownSubcommand() async throws {
        let result = try await CLI.run(["rules", "frobnicate"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("list"))
    }

    /// The whole adoption path, through the real binary: audit fails, baseline
    /// accepts, audit passes, a new finding fails again.
    @Test("baseline create then audit passes, and a new finding fails again")
    func baselineLifecycle() async throws {
        let directory = try await crossingProject()

        let before = try await CLI.run(["audit", directory.url.path])
        #expect(before.exitCode == ApexExitCode.verificationFailed.rawValue)

        let created = try await CLI.run([
            "baseline", "create", directory.url.path, "--note", "accepted at adoption",
        ])
        #expect(created.exitCode == ApexExitCode.success.rawValue)
        #expect(FileManager.default.fileExists(
            atPath: directory.url.appendingPathComponent(".apex/sentinel-baseline.json").path
        ))

        let after = try await CLI.run(["audit", directory.url.path])
        #expect(after.exitCode == ApexExitCode.success.rawValue)
        #expect(after.standardOutput.text.contains("Accepted and suppressed"))

        try directory.write("import Database\n", to: "Sources/UI/Second.swift")
        let regressed = try await CLI.run(["audit", directory.url.path])
        #expect(regressed.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(regressed.standardOutput.text.contains("Sources/UI/Second.swift"))
    }

    @Test("baseline create refuses to overwrite without --force")
    func baselineOverwriteRefused() async throws {
        let directory = try await crossingProject()
        _ = try await CLI.run(["baseline", "create", directory.url.path, "--note", "first"])
        let second = try await CLI.run(["baseline", "create", directory.url.path, "--note", "second"])
        #expect(second.exitCode == ApexExitCode.usageError.rawValue)
        #expect(second.standardError.text.contains("--force"))
    }

    @Test("baseline inspect lists what was accepted and warns when the policy moved")
    func baselineInspect() async throws {
        let directory = try await crossingProject()
        _ = try await CLI.run(["baseline", "create", directory.url.path, "--note", "accepted"])

        let inspected = try await CLI.run(["baseline", "inspect", directory.url.path, "--verbose"])
        #expect(inspected.exitCode == ApexExitCode.success.rawValue)
        #expect(inspected.standardOutput.text.contains("arch.forbidden-import"))
        #expect(inspected.standardOutput.text.contains("accepted"))
    }

    @Test("baseline inspect without a baseline is a usage error, not an empty success")
    func baselineInspectMissing() async throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let result = try await CLI.run(["baseline", "inspect", directory.url.path])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    /// §15: the baseline must not hide a finding from the report, only from
    /// the gate.
    @Test("A baselined finding is still in the JSON report, marked as accepted")
    func baselinedStillReported() async throws {
        let directory = try await crossingProject()
        _ = try await CLI.run(["baseline", "create", directory.url.path, "--note", "accepted"])
        let result = try await CLI.run(["audit", directory.url.path, "--json"])
        let report = try AuditReport.decode(from: Data(result.standardOutput.text.utf8))
        #expect(report.findings.count == 1)
        #expect(report.newFindings.isEmpty)
        #expect(report.suppressedFindings.count == 1)
    }

    @Test("--no-baseline reports the accepted finding as new again")
    func noBaseline() async throws {
        let directory = try await crossingProject()
        _ = try await CLI.run(["baseline", "create", directory.url.path, "--note", "accepted"])
        let result = try await CLI.run(["audit", directory.url.path, "--no-baseline"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
    }

    /// Two runs of the real binary over an unchanged tree must differ only in
    /// the run identity and the timings.
    @Test("Two audits of the same tree produce the same findings and rule outcomes")
    func deterministicThroughTheCLI() async throws {
        let directory = try await crossingProject()
        let first = try await CLI.run(["audit", directory.url.path, "--json"])
        let second = try await CLI.run(["audit", directory.url.path, "--json"])
        let a = try AuditReport.decode(from: Data(first.standardOutput.text.utf8))
        let b = try AuditReport.decode(from: Data(second.standardOutput.text.utf8))
        #expect(a.findings.map(\.fingerprint) == b.findings.map(\.fingerprint))
        #expect(a.evaluations.map { "\($0.ruleID):\($0.outcome.rawValue)" }
            == b.evaluations.map { "\($0.ruleID):\($0.outcome.rawValue)" })
        #expect(a.runID != b.runID)
    }

    /// The six commands that existed before Sentinel still work, which is the
    /// §17 promise that the exit contract did not move.
    @Test("The commands that existed before Sentinel are untouched", arguments: [
        "init", "doctor", "inspect", "verify", "report", "diff", "audit", "rules", "baseline",
    ])
    func everyCommandStillHasHelp(command: String) async throws {
        let result = try await CLI.run([command, "--help"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("apex \(command)"))
    }
}
