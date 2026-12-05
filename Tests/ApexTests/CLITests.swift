import ApexCore
import Foundation
import Testing

/// Drives the built `apex` executable as a user and a CI system would, so the
/// exit-code contract and the output formats are tested for real.
@Suite("CLI", .serialized, .enabled(if: CLI.binaryURL != nil))
struct CLITests {
    @Test("--version prints the version and exits 0")
    func version() async throws {
        let result = try await CLI.run(["--version"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains(Apex.version))
    }

    @Test("--help lists every command and documents the exit codes")
    func help() async throws {
        let result = try await CLI.run(["--help"])
        #expect(result.exitCode == 0)
        for command in ["init", "doctor", "inspect", "verify", "report"] {
            #expect(result.standardOutput.text.contains(command))
        }
        #expect(result.standardOutput.text.contains("EXIT CODES"))
    }

    @Test("Every command has its own help", arguments: ["init", "doctor", "inspect", "verify", "report"])
    func commandHelp(command: String) async throws {
        let result = try await CLI.run([command, "--help"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("apex \(command)"))
        #expect(result.standardOutput.text.contains("USAGE"))
    }

    @Test("No arguments prints help and exits with a usage error")
    func noArguments() async throws {
        let result = try await CLI.run([])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    @Test("An unknown command is a usage error")
    func unknownCommand() async throws {
        let result = try await CLI.run(["frobnicate"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("unknown command"))
    }

    @Test("An unknown option is a usage error and does not run the command")
    func unknownOption() async throws {
        let result = try await CLI.run(["inspect", "--not-an-option"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("unknown option"))
    }

    @Test("An option missing its value is a usage error")
    func missingOptionValue() async throws {
        let result = try await CLI.run(["verify", "--checks"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    @Test("A non-numeric limit is a usage error")
    func badNumericOption() async throws {
        let result = try await CLI.run(["inspect", "--limit", "many"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    @Test("A missing project path is an infrastructure error, not a verification failure")
    func missingPath() async throws {
        let result = try await CLI.run(["inspect", "/apex-no-such-directory"])
        #expect(result.exitCode == ApexExitCode.infrastructureError.rawValue)
        #expect(result.standardError.text.contains("does not exist"))
    }

    @Test("More than one path is refused")
    func tooManyPaths() async throws {
        let directory = try TemporaryDirectory()
        let result = try await CLI.run(["inspect", directory.url.path, directory.url.path])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    @Test("init writes a configuration, and running it again changes nothing")
    func initIsIdempotent() async throws {
        let directory = try TemporaryDirectory()
        let first = try await CLI.run(["init", directory.url.path])
        #expect(first.exitCode == 0)

        let configurationPath = directory.url.appendingPathComponent(".apex/config.json")
        let afterFirst = try Data(contentsOf: configurationPath)

        let second = try await CLI.run(["init", directory.url.path])
        #expect(second.exitCode == 0, "a second init must succeed")
        #expect(second.standardOutput.text.contains("left unchanged"))
        #expect(try Data(contentsOf: configurationPath) == afterFirst, "the file must be byte-identical")
    }

    /// Fails before the fix: doctor used `try?`, so an unreadable
    /// configuration became nil and the whole run described an unconfigured
    /// project — with the configured image, its digest pin and the required
    /// capability list all silently not applied, at exit 0.
    @Test("doctor reports an unreadable configuration instead of probing as if there were none")
    func doctorRefusesToIgnoreABrokenConfiguration() async throws {
        let directory = try TemporaryDirectory()
        // `project` has to be an object. A configuration that merely omits
        // sections is valid — `discovery`, `verification` and `reporting` all
        // have defaults — so an omission would no longer exercise this path.
        try directory.write(
            #"{"schemaVersion": 2, "project": "Broken"}"#,
            to: ".apex/config.json"
        )
        let result = try await CLI.run(["doctor", directory.url.path])
        #expect(result.exitCode == ApexExitCode.infrastructureError.rawValue)
        #expect(result.combinedOutput.contains("could not be read"))
        #expect(result.combinedOutput.contains("was not applied"))
    }

    @Test("init refuses to replace a configuration it cannot decode, even with --force")
    func initRefusesToReplaceAnUndecodableConfiguration() async throws {
        let directory = try TemporaryDirectory()
        let broken = #"{"schemaVersion": 2, "project": "Broken"}"#
        try directory.write(broken, to: ".apex/config.json")
        let result = try await CLI.run(["init", directory.url.path, "--force"])
        #expect(result.exitCode != 0, "a corrupt configuration is reported, not quietly overwritten")
        let onDisk = try String(
            contentsOf: directory.url.appendingPathComponent(".apex/config.json"),
            encoding: .utf8
        )
        #expect(onDisk == broken, "the file must be left exactly as it was")
    }

    @Test("init records the given project name and never touches project sources")
    func initRecordsName() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("let original = 1\n", to: "Sources/Lib/A.swift")
        let before = try Data(contentsOf: directory.url.appendingPathComponent("Sources/Lib/A.swift"))

        let result = try await CLI.run(["init", directory.url.path, "--name", "Chosen Name", "--json"])
        #expect(result.exitCode == 0)
        let configuration = try ApexConfiguration.decode(from: Data(result.standardOutput.text.utf8))
        #expect(configuration.project.name == "Chosen Name")
        #expect(configuration.verification.allowBuildExecution == false)
        #expect(try Data(contentsOf: directory.url.appendingPathComponent("Sources/Lib/A.swift")) == before)
    }

    @Test("init refuses to overwrite an invalid configuration silently")
    func initRejectsInvalidConfiguration() async throws {
        let directory = try TemporaryDirectory()
        try directory.write(#"{"schemaVersion": 99}"#, to: ".apex/config.json")
        let result = try await CLI.run(["init", directory.url.path])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("schemaVersion"))
    }

    @Test("--force replaces an existing configuration")
    func initForce() async throws {
        let directory = try TemporaryDirectory()
        _ = try await CLI.run(["init", directory.url.path, "--name", "First"])
        let result = try await CLI.run(["init", directory.url.path, "--name", "Second", "--force", "--json"])
        #expect(result.exitCode == 0)
        let configuration = try ApexConfiguration.decode(from: Data(result.standardOutput.text.utf8))
        #expect(configuration.project.name == "Second")
    }

    @Test("doctor emits valid JSON naming this host's capabilities")
    func doctorJSON() async throws {
        let directory = try TemporaryDirectory()
        let result = try await CLI.run(["doctor", directory.url.path, "--json"])
        #expect(result.exitCode == 0)
        let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        let capabilities = try #require(parsed?["capabilities"] as? [[String: Any]])
        #expect(capabilities.contains { $0["id"] as? String == "swiftc" })
        #expect(result.standardOutput.text.contains("\u{001B}[") == false)
    }

    @Test("doctor reports Apple SDK verification as unavailable off macOS")
    func doctorAppleState() async throws {
        let directory = try TemporaryDirectory()
        let result = try await CLI.run(["doctor", directory.url.path, "--json"])
        let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        #if !os(macOS)
        #expect(parsed?["appleVerificationAvailable"] as? Bool == false)
        let capabilities = try #require(parsed?["capabilities"] as? [[String: Any]])
        let sdk = try #require(capabilities.first { $0["id"] as? String == "apple.sdk" })
        #expect(sdk["state"] as? String == "unsupported_on_platform")
        #else
        #expect(parsed?["appleVerificationAvailable"] != nil)
        #endif
    }

    @Test("inspect emits a valid JSON inventory and writes nothing to the project")
    func inspectJSON() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("// swift-tools-version:6.1\n", to: "Package.swift")
        try directory.write("public enum A {}\n", to: "Sources/Lib/A.swift")
        try directory.write("import XCTest\n", to: "Tests/LibTests/ATests.swift")

        let before = Set(try FileManager.default.contentsOfDirectory(atPath: directory.url.path))
        let result = try await CLI.run(["inspect", directory.url.path, "--json"])
        #expect(result.exitCode == 0)
        let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        #expect(parsed?["schemaVersion"] as? Int == 3)
        #expect((parsed?["productionSources"] as? [[String: Any]])?.count == 1)
        #expect((parsed?["detectedKinds"] as? [String]) == ["swift_package"])

        let after = Set(try FileManager.default.contentsOfDirectory(atPath: directory.url.path))
        #expect(before == after, "inspect must not create files in the project")
    }

    @Test("inspect works on a project that is not a Git repository")
    func inspectWithoutGit() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("let x = 1\n", to: "A.swift")
        let result = try await CLI.run(["inspect", directory.url.path, "--json"])
        #expect(result.exitCode == 0)
    }

    @Test("verify fails on invalid Swift source and exits 1")
    func verifyFailsOnInvalidSource() async throws {
        let directory = try TemporaryDirectory()
        let invalid = try String(
            contentsOf: Repository.fixtures.appendingPathComponent("SyntaxFixtures/InvalidSource.swift"),
            encoding: .utf8
        )
        try directory.write(invalid, to: "Sources/Lib/Invalid.swift")
        _ = try await CLI.run(["init", directory.url.path])

        let result = try await CLI.run(["verify", directory.url.path, "--checks", "swift.syntax"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("FAIL"))
    }

    @Test("verify persists evidence that report then renders without re-running anything")
    func verifyThenReport() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("struct A { let x: Int }\n", to: "Sources/Lib/A.swift")
        _ = try await CLI.run(["init", directory.url.path])

        let verify = try await CLI.run(["verify", directory.url.path, "--checks", "swift.syntax"])
        #expect(verify.exitCode == 0)

        let evidenceDirectory = directory.url.appendingPathComponent(".apex/evidence")
        let files = try FileManager.default.contentsOfDirectory(atPath: evidenceDirectory.path)
            .filter { $0.hasPrefix("run-") }
        #expect(files.count == 1)

        let json = try await CLI.run(["report", directory.url.path, "--format", "json"])
        #expect(json.exitCode == 0)
        let parsed = try JSONSerialization.jsonObject(with: Data(json.standardOutput.text.utf8)) as? [String: Any]
        #expect(parsed?["schemaVersion"] as? Int == 2)

        let markdown = try await CLI.run(["report", directory.url.path, "--format", "markdown"])
        #expect(markdown.exitCode == 0)
        #expect(markdown.standardOutput.text.contains("# APEX verification report"))
        #expect(markdown.standardOutput.text.contains("no overall engineering score"))

        // Reporting must not have added a second run record.
        let after = try FileManager.default.contentsOfDirectory(atPath: evidenceDirectory.path)
            .filter { $0.hasPrefix("run-") }
        #expect(after.count == 1, "report must never run verification")
    }

    @Test("report before any verification exits 2 and says what to do")
    func reportWithoutEvidence() async throws {
        let directory = try TemporaryDirectory()
        _ = try await CLI.run(["init", directory.url.path])
        let result = try await CLI.run(["report", directory.url.path])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("apex verify"))
    }

    @Test("report --output writes the file without colour codes")
    func reportToFile() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("struct A {}\n", to: "Sources/Lib/A.swift")
        _ = try await CLI.run(["init", directory.url.path])
        _ = try await CLI.run(["verify", directory.url.path, "--checks", "swift.syntax"])

        let output = directory.url.appendingPathComponent("report.md")
        let result = try await CLI.run(["report", directory.url.path, "--format", "markdown", "--output", output.path])
        #expect(result.exitCode == 0)
        let contents = try String(contentsOf: output, encoding: .utf8)
        #expect(contents.contains("# APEX verification report"))
        #expect(contents.contains("\u{001B}[") == false)
    }

    @Test("verify --no-save leaves no evidence behind")
    func verifyNoSave() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("struct A {}\n", to: "Sources/Lib/A.swift")
        let result = try await CLI.run(["verify", directory.url.path, "--checks", "swift.syntax", "--no-save"])
        #expect(result.exitCode == 0)
        #expect(FileManager.default.fileExists(atPath: directory.url.appendingPathComponent(".apex/evidence").path) == false)
    }

    @Test("verify refuses an unknown check before running anything")
    func verifyUnknownCheck() async throws {
        let directory = try TemporaryDirectory()
        let result = try await CLI.run(["verify", directory.url.path, "--checks", "no.such.check"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("unknown check"))
    }

    @Test("verify does not build or test a package unless authorized")
    func verifyWithoutAuthorization() async throws {
        let directory = try TemporaryDirectory()
        let package = try Repository.copyFixture("SamplePackage", into: directory)
        let result = try await CLI.run(["verify", package.path, "--checks", "swiftpm.build,swiftpm.test", "--json"])
        #expect(result.exitCode == 0)
        let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.text.utf8)) as? [String: Any]
        let evidence = try #require(parsed?["evidence"] as? [String: Any])
        let checks = try #require(evidence["checks"] as? [[String: Any]])
        #expect(checks.allSatisfy { $0["outcome"] as? String == "not_executed" })
        #expect(FileManager.default.fileExists(atPath: package.appendingPathComponent(".build").path) == false)
    }

    @Test("A project path containing spaces and non-ASCII characters works end to end")
    func unicodePath() async throws {
        let directory = try TemporaryDirectory()
        let awkward = try directory.makeDirectory("プロジェクト with spaces")
        try "struct A { let x: Int }\n".write(
            to: awkward.appendingPathComponent("A.swift"),
            atomically: true, encoding: .utf8
        )
        #expect(try await CLI.run(["init", awkward.path]).exitCode == 0)
        #expect(try await CLI.run(["inspect", awkward.path, "--json"]).exitCode == 0)
        let verify = try await CLI.run(["verify", awkward.path, "--checks", "swift.syntax"])
        #expect(verify.exitCode == 0)
        #expect(try await CLI.run(["report", awkward.path, "--format", "json"]).exitCode == 0)
    }

    @Test("--quiet suppresses prose but keeps machine output")
    func quiet() async throws {
        let directory = try TemporaryDirectory()
        let result = try await CLI.run(["doctor", directory.url.path, "--json", "--quiet"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("capabilities"))
    }

    @Test("report --list names the stored run records")
    func reportList() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("struct A {}\n", to: "Sources/Lib/A.swift")
        _ = try await CLI.run(["init", directory.url.path])
        _ = try await CLI.run(["verify", directory.url.path, "--checks", "swift.syntax"])
        let result = try await CLI.run(["report", directory.url.path, "--list"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("run-"))
    }
}

/// Locates and runs the built executable.
enum CLI {
    /// Found next to the test bundle, which is where SwiftPM puts both.
    static let binaryURL: URL? = {
        if let override = ProcessInfo.processInfo.environment["APEX_BINARY"] {
            return FileManager.default.isExecutableFile(atPath: override) ? URL(fileURLWithPath: override) : nil
        }
        let testBinary = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0]).resolvingSymlinksInPath()
        for directory in [testBinary.deletingLastPathComponent(), testBinary.deletingLastPathComponent().deletingLastPathComponent()] {
            let candidate = directory.appendingPathComponent("apex")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }()

    static func run(_ arguments: [String], in workingDirectory: String? = nil) async throws -> ProcessResult {
        let binary = try #require(binaryURL, "build the package first: the apex executable was not found next to the test bundle")
        return try await SystemProcessRunner().run(ProcessInvocation(
            executable: binary.path,
            arguments: arguments,
            workingDirectory: workingDirectory ?? FileManager.default.currentDirectoryPath,
            timeout: 600
        ))
    }
}
