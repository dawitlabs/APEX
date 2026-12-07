import ApexCertification
import ApexCore
import Foundation
import Testing

/// Drives `apex certify` as a developer and a CI system would.
///
/// The unit tests prove the gate. Only this proves the command: its exit code,
/// which is what a pipeline reads, and its output, which is what a person
/// reads.
@Suite("Certify CLI", .serialized, .enabled(if: CLI.binaryURL != nil))
struct CertifyCLITests {
    private func fixture(_ name: String) -> String {
        Repository.fixtures.appendingPathComponent(name, isDirectory: true).path
    }

    private var demonstration: String { fixture("ReleaseCandidateProject") }
    private var broken: String { fixture("BrokenReleaseCandidate") }

    // MARK: plan

    @Test("plan lists what native verification needs and exits 0 even with everything blocked")
    func plan() async throws {
        let result = try await CLI.run(["certify", "plan", demonstration])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("xcodebuild"))
        #expect(text.contains("apksigner"))
        #expect(text.contains("kotlinc"))
        // Nothing was dispatched, and the report says so.
        #expect(text.contains("dispatched nothing"))
        // The commands are not claimed to be verified against a toolchain.
        #expect(text.contains("have not been validated against an installed toolchain"))
    }

    @Test("plan as JSON names each blocked step's blocker and owner action")
    func planJSON() async throws {
        let result = try await CLI.run(["certify", "plan", demonstration, "--json"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        )
        let requirements = try #require(object["requirements"] as? [[String: Any]])
        #expect(requirements.count >= 15)
        for step in requirements where (step["availableHere"] as? Bool) == false {
            let id = step["id"] as? String ?? "?"
            #expect((step["blocker"] as? String)?.isEmpty == false, "\(id) is blocked with no blocker")
            #expect((step["ownerAction"] as? String)?.isEmpty == false, "\(id) is blocked with no owner action")
        }
        // A paid step is labelled, so nobody follows the plan into a bill.
        #expect(requirements.contains { ($0["cost"] as? String) == "paid_service" })
    }

    // MARK: evidence substitution, through the real command

    @Test("A clean audit report from a different project cannot certify this release")
    func gateRefusesAForeignAuditReport() async throws {
        // The reproduction of the Round 10 P0 defect, kept as a negative
        // control. Before the correction this exited 0 with
        // `PASS security_rules` and labelled the verdict `local_execution`
        // for a file the gate had only read.
        let directory = try TemporaryDirectory()
        let audit = try await CLI.run(["audit", Repository.root.path, "--format", "json"])
        // The audit's own exit code is irrelevant here: a *clean* report is
        // the stronger substitution, and whatever this run reported, it is a
        // report about APEX and not about the candidate.
        let report = try directory.write(audit.standardOutput.text, to: "foreign-audit.json")

        let result = try await CLI.run([
            "certify", "gate", demonstration,
            "--stage", "release_candidate",
            "--audit-report", report.path,
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("security_rules"))
        #expect(text.contains("not evidence about this release"))
        // The refusal names both ends, so the reader knows which report was
        // handed in and what was being certified.
        #expect(text.contains("APEX"))
        #expect(text.contains("Ledger"))
        // And this verdict is not labelled as locally executed. Other
        // requirements in the same report legitimately are, so the line under
        // test is the one naming the substitution.
        let refusal = try #require(
            text.split(separator: "\n").first { $0.contains("not evidence about this release") }
        )
        #expect(!refusal.contains("local_execution"))
    }

    @Test("evidence inspect reads an envelope and says what the document cannot establish")
    func evidenceInspect() async throws {
        let directory = try TemporaryDirectory()
        let audit = try await CLI.run(["audit", Repository.root.path, "--format", "json"])
        let report = try directory.write(audit.standardOutput.text, to: "audit.json")

        let result = try await CLI.run(["evidence", "inspect", "--report", report.path])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("APEX"))
        // The input identity is computed here, not read from the document,
        // and the scope it covers is printed rather than implied.
        #expect(text.contains("Inputs:"))
        #expect(text.contains("scope:"))
        // The recorded time is labelled as the producer's claim, because a
        // file's modification time is not a creation time and neither is a
        // timestamp inside the file.
        #expect(text.contains("the producer's claim"))
    }

    @Test("evidence validate exits 1 when the report is about another project")
    func evidenceValidateRefusesForeignEvidence() async throws {
        let directory = try TemporaryDirectory()
        let audit = try await CLI.run(["audit", Repository.root.path, "--format", "json"])
        let report = try directory.write(audit.standardOutput.text, to: "audit.json")

        let result = try await CLI.run(["evidence", "validate", demonstration, "--report", report.path])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("APEX"))
    }

    // MARK: gate

    @Test("the demonstration candidate passes internal testing and the command exits 0")
    func gatePasses() async throws {
        let result = try await CLI.run(["certify", "gate", demonstration, "--stage", "internal_testing"])
        #expect(result.exitCode == ApexExitCode.success.rawValue, "\(result.standardOutput.text)")
        let text = result.standardOutput.text
        #expect(text.contains("PASSED"))
        // The digest was recomputed here, not taken from the document.
        #expect(text.contains("artifact_digest_verified"))
        #expect(text.contains("hashes to the expected"))
        // A pass still states what it is not.
        #expect(text.contains("not approval by Apple or Google"))
    }

    @Test("the same candidate fails production, because a portable pass is not a native one")
    func gateFailsAtAHigherStage() async throws {
        let result = try await CLI.run(["certify", "gate", demonstration, "--stage", "production"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("FAILED"))
        #expect(text.contains("physical_device_testing"))
        #expect(text.contains("signature_verified"))
    }

    @Test("the broken candidate fails every requirement its stage declares, each for its own reason")
    func gateFailsBrokenCandidate() async throws {
        let result = try await CLI.run(["certify", "gate", broken, "--stage", "release_candidate"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("FAILED"))
        for expected in [
            "the build was not run",
            "every test record is imported",
            "none reports a test that ran",
            "no audit report was read",
            "these are different files",
            "the working tree was dirty",
            "expired",
        ] {
            #expect(text.contains(expected), "missing: \(expected)")
        }
        // Not one requirement passed.
        #expect(!text.contains("\n  PASS "))
    }

    @Test("gate without a stage is a usage error, because a stage is never defaulted")
    func gateNeedsAStage() async throws {
        let result = try await CLI.run(["certify", "gate", demonstration])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("--stage"))
    }

    @Test("gate against a stage the policy does not declare is a usage error naming what it does declare")
    func gateUndeclaredStage() async throws {
        let scratch = try ScratchDirectory()
        let project = scratch.url.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent(".apex"), withIntermediateDirectories: true
        )
        try Data(#"{"schemaVersion":1,"stages":{"development":{"requirements":[{"requirement":"waivers_reviewed","mandatory":false}]}}}"#.utf8)
            .write(to: project.appendingPathComponent(".apex/release.json"))
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: demonstration).appendingPathComponent(".apex/release-candidate.json"),
            to: project.appendingPathComponent(".apex/release-candidate.json")
        )
        let result = try await CLI.run(["certify", "gate", project.path, "--stage", "production"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("development"))
    }

    @Test("gate with no policy is a usage error that says where to write one")
    func gateNeedsAPolicy() async throws {
        let scratch = try ScratchDirectory()
        let project = scratch.url.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent(".apex"), withIntermediateDirectories: true
        )
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: demonstration).appendingPathComponent(".apex/release-candidate.json"),
            to: project.appendingPathComponent(".apex/release-candidate.json")
        )
        let result = try await CLI.run(["certify", "gate", project.path, "--stage", "production"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains(".apex/release.json"))
    }

    @Test("gate with no candidate is a usage error that names the document and where it is documented")
    func gateNeedsACandidate() async throws {
        let scratch = try ScratchDirectory()
        let result = try await CLI.run(["certify", "gate", scratch.url.path, "--stage", "production"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("release-candidate.json"))
    }

    @Test("gate as JSON carries every requirement, its outcome and its limitations")
    func gateJSON() async throws {
        let result = try await CLI.run([
            "certify", "gate", demonstration, "--stage", "internal_testing", "--json",
        ])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        )
        #expect(object["schemaVersion"] as? Int == CertificationReport.currentSchemaVersion)
        #expect(object["stage"] as? String == "internal_testing")
        let results = try #require(object["results"] as? [[String: Any]])
        #expect(results.count == 7)
        for entry in results {
            #expect((entry["requirement"] as? String)?.isEmpty == false)
            #expect((entry["outcome"] as? String)?.isEmpty == false)
            #expect((entry["summary"] as? String)?.isEmpty == false)
        }
        #expect((object["limitations"] as? [String])?.isEmpty == false)
    }

    // MARK: report

    @Test("report judges nothing: it exits 0 on a candidate that would fail a gate, and says so")
    func reportDoesNotJudge() async throws {
        let result = try await CLI.run(["certify", "report", broken, "--stage", "release_candidate"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("FAILED"))
        #expect(result.standardError.text.contains("Reporting does not judge"))
    }

    @Test("report with no stage renders the candidate's evidence rather than a verdict")
    func reportWithoutAStage() async throws {
        let result = try await CLI.run(["certify", "report", demonstration])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("artifact inspection"))
        #expect(result.standardError.text.contains("--stage"))
    }

    @Test("report as Markdown writes a file and carries the limitations into it")
    func reportMarkdown() async throws {
        let scratch = try ScratchDirectory()
        let output = scratch.url.appendingPathComponent("release.md")
        let result = try await CLI.run([
            "certify", "report", demonstration, "--stage", "internal_testing",
            "--format", "markdown", "--output", output.path,
        ])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text.hasPrefix("# APEX release certification"))
        // The requirement id is a value, so MarkdownLine escapes its
        // underscores: a renderer cannot be given emphasis by data.
        #expect(text.contains(#"| `artifact\_digest\_verified` |"#))
        #expect(text.contains("not approval by Apple or Google"))
    }

    // MARK: inspect

    @Test("inspect reads an artifact, needs no project, and exits 0")
    func inspect() async throws {
        let artifact = URL(fileURLWithPath: demonstration)
            .appendingPathComponent("artifacts/ledger-1.4.0.bin")
        let result = try await CLI.run(["certify", "inspect", artifact.path])
        // A plain build product is not an archive, so it is refused as one
        // rather than described as something it is not. Its digest is still
        // computed and reported, because that part did work.
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("not a ZIP archive APEX can read"))
        #expect(result.standardOutput.text.contains("computed"))
        #expect(result.standardOutput.text.contains("04f18074d9ebf1a66e26d1b436168b149a6e99993a86b3af3e1b875971626b95"))
    }

    @Test("inspect on a path with no file is an error naming the path, not an empty report")
    func inspectMissing() async throws {
        let result = try await CLI.run(["certify", "inspect", "/nonexistent/App.ipa"])
        #expect(result.exitCode != ApexExitCode.success.rawValue)
        #expect(result.standardError.text.contains("App.ipa"))
    }

    @Test("inspect refuses a hostile archive and reports the defect that made it unsafe")
    func inspectHostileArchive() async throws {
        let scratch = try ScratchDirectory()
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "Payload/Demo.app/Info.plist"),
            .init(name: "../../../../etc/passwd"),
        ]
        let url = scratch.url.appendingPathComponent("Hostile.ipa")
        try builder.write(to: url)
        let result = try await CLI.run(["certify", "inspect", url.path])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("path_traversal"))
        #expect(result.standardOutput.text.contains("Nothing was extracted"))
        // Nothing was written next to the archive.
        let siblings = try FileManager.default.contentsOfDirectory(atPath: scratch.url.path)
        #expect(siblings == ["Hostile.ipa"])
    }

    @Test("inspect reads a real IPA's identity, and --json carries no terminal escape")
    func inspectIPA() async throws {
        let scratch = try ScratchDirectory()
        var builder = HostileArchiveBuilder()
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.example.ledger\u{001B}[31m</string>
        <key>CFBundleShortVersionString</key><string>1.4.0</string>
        </dict></plist>
        """
        builder.entries = [
            .init(name: "Payload/Ledger.app/Info.plist", contents: Data(plist.utf8)),
            .init(name: "Payload/Ledger.app/_CodeSignature/CodeResources", contents: Data("<plist/>".utf8)),
        ]
        let url = scratch.url.appendingPathComponent("Ledger.ipa")
        try builder.write(to: url)

        let terminal = try await CLI.run(["certify", "inspect", url.path])
        #expect(terminal.exitCode == ApexExitCode.success.rawValue)
        #expect(terminal.standardOutput.text.contains("com.example.ledger"))
        // The identifier carried an escape. It did not reach the terminal.
        #expect(!terminal.standardOutput.text.contains("\u{001B}[31m"))

        let json = try await CLI.run(["certify", "inspect", url.path, "--json"])
        #expect(json.exitCode == ApexExitCode.success.rawValue)
        #expect(!json.standardOutput.text.contains("\u{001B}"))
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(json.standardOutput.text.utf8)) as? [String: Any]
        )
        #expect((object["artifact"] as? [String: Any])?["kind"] as? String == "ipa")
    }

    // MARK: import

    @Test("import adds a JUnit report as one imported record, and recomputes every artifact digest")
    func importJUnit() async throws {
        let scratch = try ScratchDirectory()
        let project = scratch.url.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for item in try FileManager.default.contentsOfDirectory(atPath: demonstration) {
            try FileManager.default.copyItem(
                at: URL(fileURLWithPath: demonstration).appendingPathComponent(item),
                to: project.appendingPathComponent(item)
            )
        }
        let junit = project.appendingPathComponent("evidence/results.xml")
        try Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuite name="LedgerDeviceTests" tests="18" failures="0" errors="0" skipped="2">
          <testcase classname="LedgerDeviceTests" name="balances" time="0.1"/>
        </testsuite>
        """.utf8).write(to: junit)

        let result = try await CLI.run([
            "certify", "import", project.path, "--file", junit.path, "--save", "--json",
        ])
        #expect(result.exitCode == ApexExitCode.success.rawValue, "\(result.standardError.text)")
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        )
        let tests = try #require(object["tests"] as? [[String: Any]])
        #expect(tests.count == 2)
        let imported = try #require(tests.last)
        #expect(imported["provenance"] as? String == "imported")
        #expect(imported["executed"] as? Int == 16)
        #expect(imported["skipped"] as? Int == 2)
        #expect(imported["framework"] as? String == "junit")
        #expect((imported["limitations"] as? [String])?.contains { $0.contains("no run identifier") } == true)

        // The declared digest in the document became a matched one, computed
        // here, and the candidate was written back.
        let artifacts = try #require(object["artifacts"] as? [[String: Any]])
        let digest = try #require(artifacts.first?["digest"] as? [String: Any])
        #expect(digest["state"] as? String == "matched")
        let saved = try ReleaseCandidate.load(projectRoot: project)
        #expect(saved?.tests.count == 2)
    }

    @Test("import without --file is a usage error that names the option")
    func importNeedsAFile() async throws {
        let result = try await CLI.run(["certify", "import", demonstration])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("--file"))
    }

    @Test("import refuses a document that is neither a candidate nor a JUnit report")
    func importRefusesRubbish() async throws {
        let scratch = try ScratchDirectory()
        let file = scratch.url.appendingPathComponent("notes.xml")
        try Data("<notes><line>nothing to see</line></notes>".utf8).write(to: file)
        let result = try await CLI.run(["certify", "import", demonstration, "--file", file.path])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("testsuite") || result.standardError.text.contains("notes"))
    }

    @Test("help describes the subcommands and says what a pass does not mean")
    func help() async throws {
        let result = try await CLI.run(["certify", "--help"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let text = result.standardOutput.text
        for subcommand in ["plan", "inspect", "import", "gate", "report"] {
            #expect(text.contains(subcommand))
        }
        #expect(text.contains("not Apple or Google approval"))
        #expect(try await CLI.run(["--help"]).standardOutput.text.contains("certify"))
    }

    @Test("an unknown subcommand is a usage error listing the real ones")
    func unknownSubcommand() async throws {
        let result = try await CLI.run(["certify", "approve"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("gate"))
    }
}
