import ApexCore
import ApexEcosystem
import Foundation
import Testing

/// Drives `apex ecosystem` and `apex intelligence` as a developer and a CI
/// system would. A unit test proves the engine; only this proves the command,
/// its exit code and its output.
@Suite("Ecosystem CLI", .serialized, .enabled(if: CLI.binaryURL != nil))
struct EcosystemCLITests {
    private func fixture(_ name: String) -> String {
        Repository.fixtures.appendingPathComponent(name, isDirectory: true).path
    }

    private var apple: String { fixture("EcosystemAppleProject") }
    private var android: String { fixture("EcosystemAndroidProject") }
    private var broken: String { fixture("BrokenEcosystemProject") }

    @Test("list prints the catalogue and reads no project")
    func list() async throws {
        let result = try await CLI.run(["ecosystem", "list"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("apple.widgetkit"))
        #expect(result.standardOutput.text.contains("android.workmanager"))
    }

    @Test("list filtered by platform and capability, and an unknown id is a usage error")
    func listFilters() async throws {
        let onePlatform = try await CLI.run(["ecosystem", "list", "--platform", "android"])
        #expect(onePlatform.exitCode == ApexExitCode.success.rawValue)
        #expect(!onePlatform.standardOutput.text.contains("apple."))

        let one = try await CLI.run(["ecosystem", "list", "--capability", "apple.healthkit"])
        #expect(one.exitCode == ApexExitCode.success.rawValue)
        #expect(!one.standardOutput.text.contains("apple.widgetkit"))

        let unknown = try await CLI.run(["ecosystem", "list", "--capability", "apple.no-such-thing"])
        #expect(unknown.exitCode == ApexExitCode.usageError.rawValue)
        #expect(unknown.standardError.text.contains("apple.no-such-thing"))
    }

    @Test("No capability catalogue entry states a minimum OS version")
    func noVersionFigures() async throws {
        let result = try await CLI.run(["ecosystem", "list", "--verbose"])
        let text = result.standardOutput.text
        for claim in ["iOS 1", "Android 1", "API level 2", "minimum deployment"] {
            #expect(!text.contains(claim), Comment(rawValue: claim))
        }
        #expect(text.contains("states no minimum OS version"))
    }

    @Test("inspect judges nothing and exits 0 even where validate would fail")
    func inspectJudgesNothing() async throws {
        let result = try await CLI.run(["ecosystem", "inspect", broken])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("apple.core-location"))
        #expect(result.standardError.text.contains("would fail"))
    }

    @Test("validate passes the two clean fixtures and fails the broken one")
    func validate() async throws {
        for path in [apple, android] {
            let result = try await CLI.run(["ecosystem", "validate", path])
            #expect(result.exitCode == ApexExitCode.success.rawValue, Comment(rawValue: path))
            #expect(result.standardOutput.text.contains("SATISFIED"), Comment(rawValue: path))
        }
        let failing = try await CLI.run(["ecosystem", "validate", broken])
        #expect(failing.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = failing.standardOutput.text
        for expected in ["NO EVIDENCE", "SOURCE ONLY", "PROHIBITED", "UNKNOWN"] {
            #expect(text.contains(expected), Comment(rawValue: expected))
        }
    }

    @Test("validate with no policy is a usage error naming the document to write")
    func validateWithoutPolicy() async throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let result = try await CLI.run(["ecosystem", "validate", directory.url.path])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains(".apex/capabilities.json"))
    }

    @Test("A validate report in JSON carries the outcome of every declaration")
    func validateJSON() async throws {
        let result = try await CLI.run(["ecosystem", "validate", broken, "--format", "json"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        // ApexJSON.decoder(), not a bare JSONDecoder: an APEX report encodes
        // dates as ISO-8601, which is the contract every reader of one has to
        // follow. A bare decoder expects a Double and worked only while no
        // report carried a date.
        let report = try ApexJSON.decoder().decode(
            EcosystemReport.self,
            from: Data(result.standardOutput.text.utf8)
        )
        #expect(report.evaluations.count == 5)
        #expect(report.gateFailures.count == 5)
        #expect(report.indeterminateCount == 1)
        #expect(report.evaluations.contains { $0.outcome == .unknownCapability })
    }

    @Test("intelligence validate passes the clean fixture and fails the broken one")
    func intelligenceValidate() async throws {
        let clean = try await CLI.run(["intelligence", "validate", apple])
        #expect(clean.exitCode == ApexExitCode.success.rawValue)
        #expect(clean.standardOutput.text.contains("0 defect(s)"))

        let failing = try await CLI.run(["intelligence", "validate", broken])
        #expect(failing.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = failing.standardOutput.text
        #expect(text.contains("artifact_size_mismatch"))
        #expect(text.contains("digest_malformed"))
        #expect(text.contains("unknown_metric"))
    }

    @Test("intelligence inspect judges nothing, and --metrics needs no project")
    func intelligenceInspect() async throws {
        let inspect = try await CLI.run(["intelligence", "inspect", broken])
        #expect(inspect.exitCode == ApexExitCode.success.rawValue)
        #expect(inspect.standardError.text.contains("would fail"))

        let metrics = try await CLI.run(["intelligence", "inspect", "--metrics"])
        #expect(metrics.exitCode == ApexExitCode.success.rawValue)
        #expect(metrics.standardOutput.text.contains("intelligence.inference.warm.latency"))
        #expect(metrics.standardOutput.text.contains("external_tool"))
        for forbidden in ["accuracy", "precision", "recall"] {
            #expect(!metrics.standardOutput.text.contains("intelligence.\(forbidden)"))
        }
    }

    @Test("intelligence with no declaration is a usage error, not an empty pass")
    func intelligenceWithoutDocument() async throws {
        let result = try await CLI.run(["intelligence", "validate", android])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains(".apex/intelligence.json"))
    }

    @Test("Both command groups have help, and it is reachable")
    func help() async throws {
        for command in ["ecosystem", "intelligence"] {
            let result = try await CLI.run([command, "--help"])
            #expect(result.exitCode == ApexExitCode.success.rawValue, Comment(rawValue: command))
            #expect(result.standardOutput.text.contains("USAGE"), Comment(rawValue: command))
        }
        let root = try await CLI.run(["--help"])
        #expect(root.standardOutput.text.contains("ecosystem"))
        #expect(root.standardOutput.text.contains("intelligence"))
    }

    @Test("A Markdown report escapes what the project wrote into it")
    func markdownIsEscaped() async throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        // A rationale is free text out of the project, and it lands in a table
        // cell of a report that gets attached to a pull request.
        try directory.write(
            """
            {
              "schemaVersion": 1,
              "declarations": [
                {
                  "capability": "apple.healthkit",
                  "requirement": "required",
                  "rationale": "evil | <script>alert(1)</script> [link](http://example.invalid)"
                }
              ]
            }
            """,
            to: ".apex/capabilities.json"
        )
        let result = try await CLI.run([
            "ecosystem", "validate", directory.url.path, "--format", "markdown", "--verbose",
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = result.standardOutput.text
        #expect(!text.contains("<script>"))
        #expect(text.contains("&lt;script&gt;") || !text.contains("script"))
        #expect(!text.contains("[link](http://example.invalid)"))
    }
}
