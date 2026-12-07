import ApexCore
import ApexDesign
import Foundation
import Testing

/// Drives `apex design` as a developer and a CI system would. A unit test
/// proves the engine; only this proves the command, its exit code and its
/// output.
@Suite("Design CLI", .serialized, .enabled(if: CLI.binaryURL != nil))
struct DesignCLITests {
    private func fixture(_ name: String) -> String {
        Repository.fixtures.appendingPathComponent(name, isDirectory: true).path
    }

    private var clean: String { fixture("DesignSystemProject") }
    private var broken: String { fixture("BrokenDesignSystem") }

    @Test("inspect reports the declared system and its resolution")
    func inspect() async throws {
        let result = try await CLI.run(["design", "inspect", clean])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("Ledger"))
        #expect(text.contains("COMPLETE") || text.contains("complete"))
    }

    @Test("A project with no design system is an error naming the file, not a silent pass")
    func inspectWithoutSystem() async throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        for subcommand in ["inspect", "audit", "export"] {
            let result = try await CLI.run(["design", subcommand, directory.url.path])
            #expect(result.exitCode != ApexExitCode.success.rawValue, Comment(rawValue: subcommand))
            #expect(result.standardError.text.contains(".apex/design.json"), Comment(rawValue: subcommand))
        }
    }

    @Test("A symlinked token document pointing outside the project is not read")
    func symlinkedTokenDocumentRefused() async throws {
        // The textual guard accepts 'tokens/outside.json'; only resolving the
        // link catches it. Before this was closed, `apex design audit` read and
        // printed a JSON file from outside the root while `apex audit`, which
        // reads through the bounded reader, refused the same document.
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let secret = try directory.write(
            ##"{ "secret": { "$type": "color", "value": { "$value": "#123456" } } }"##,
            to: "outside/secret.json"
        )
        try directory.makeDirectory("project/tokens")
        try FileManager.default.createSymbolicLink(
            at: directory.url.appendingPathComponent("project/tokens/outside.json"),
            withDestinationURL: secret
        )
        _ = try directory.write(
            """
            {
              "schemaVersion": 1,
              "id": "escape",
              "name": "Escape",
              "version": "1.0.0",
              "tokenFiles": ["tokens/outside.json"],
              "platforms": ["apple"]
            }
            """,
            to: "project/.apex/design.json"
        )
        let project = directory.url.appendingPathComponent("project").path
        let result = try await CLI.run(["design", "audit", project])
        let text = result.standardOutput.text + result.standardError.text
        #expect(text.contains("outside the project root"))
        #expect(!text.contains("#123456"))
        #expect(!text.contains("secret.value"))
    }

    @Test("tokens validate passes the clean documents and fails the broken ones")
    func tokensValidate() async throws {
        let passing = try await CLI.run(["design", "tokens", "validate", clean])
        #expect(passing.exitCode == ApexExitCode.success.rawValue)

        let failing = try await CLI.run(["design", "tokens", "validate", broken])
        #expect(failing.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = failing.standardOutput.text + failing.standardError.text
        #expect(text.contains("invalid-name"))
        #expect(text.contains("unsupported-type"))
        #expect(text.contains("undeclared-type"))
        // Parsing follows no alias, and the command says so rather than
        // letting a reader take it for a resolution.
        #expect(text.contains("no alias was followed"))
    }

    @Test("tokens resolve prints each token with the chain it travelled")
    func tokensResolve() async throws {
        let result = try await CLI.run(["design", "tokens", "resolve", clean])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("semantic.color.text.primary"))
    }

    @Test("tokens resolve --theme applies that theme's overrides")
    func tokensResolveTheme() async throws {
        let base = try await CLI.run(["design", "tokens", "resolve", clean, "--format", "json"])
        let dark = try await CLI.run(["design", "tokens", "resolve", clean, "--theme", "dark", "--format", "json"])
        #expect(dark.exitCode == ApexExitCode.success.rawValue)
        #expect(dark.standardOutput.text != base.standardOutput.text)
        #expect(dark.standardOutput.text.contains("\"dark\""))
    }

    @Test("tokens resolve names an undeclared theme rather than resolving the base one")
    func unknownTheme() async throws {
        let result = try await CLI.run(["design", "tokens", "resolve", clean, "--theme", "midnight"])
        #expect(result.exitCode != ApexExitCode.success.rawValue)
        #expect((result.standardOutput.text + result.standardError.text).contains("midnight"))
    }

    @Test("audit exits 0 on the clean fixture and 1 on the broken one")
    func auditExitCodes() async throws {
        let passing = try await CLI.run(["design", "audit", clean])
        #expect(passing.exitCode == ApexExitCode.success.rawValue)

        let failing = try await CLI.run(["design", "audit", broken])
        #expect(failing.exitCode == ApexExitCode.verificationFailed.rawValue)
    }

    @Test("audit marks an observation as one, and the clean fixture has observations and no defect")
    func auditSeparatesObservations() async throws {
        let result = try await CLI.run(["design", "audit", clean])
        let text = result.standardOutput.text
        #expect(text.contains("- observation"))
        #expect(!text.contains("x defect"))
        #expect(result.exitCode == ApexExitCode.success.rawValue)

        let failing = try await CLI.run(["design", "audit", broken])
        #expect(failing.standardOutput.text.contains("x defect"))
    }

    @Test("audit --check runs only that check and reports the rest as skipped")
    func auditCheckSelection() async throws {
        let result = try await CLI.run(["design", "audit", broken, "--check", "color.contrast"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("design.color.contrast"))
        #expect(text.contains("SKIP"))
    }

    @Test("audit names an unknown check rather than running everything")
    func unknownCheck() async throws {
        let result = try await CLI.run(["design", "audit", clean, "--check", "vibes"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect((result.standardOutput.text + result.standardError.text).contains("vibes"))
    }

    @Test("audit --format json is valid JSON carrying every check's outcome")
    func auditJSON() async throws {
        let result = try await CLI.run(["design", "audit", broken, "--format", "json"])
        let text = result.standardOutput.text
        let start = try #require(text.firstIndex(of: "{"))
        let object = try JSONSerialization.jsonObject(with: Data(text[start...].utf8))
        let root = try #require(object as? [String: Any])
        let evaluations = try #require(root["evaluations"] as? [[String: Any]])
        #expect(evaluations.count == DesignCheckID.allCases.count)
        for evaluation in evaluations {
            #expect(evaluation["outcome"] != nil)
        }
    }

    @Test("contrast computes a pair from the design system, and from two literal colours")
    func contrast() async throws {
        let declared = try await CLI.run(["design", "contrast", clean])
        #expect(declared.exitCode == ApexExitCode.success.rawValue)
        // Only the contrast check runs; the other eleven report as skipped
        // rather than as having found nothing.
        #expect(declared.standardOutput.text.contains("PASSED  design.color.contrast"))
        #expect(declared.standardOutput.text.contains("SKIPPED  design.tokens.resolution"))

        let failing = try await CLI.run(["design", "contrast", broken])
        #expect(failing.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(failing.standardOutput.text.contains("1.59:1"))

        let literal = try await CLI.run([
            "design", "contrast", "--foreground", "#101114", "--background", "#FFFFFF",
        ])
        #expect(literal.exitCode == ApexExitCode.success.rawValue)
        #expect(literal.standardOutput.text.contains("18.88:1"))
        #expect(literal.standardOutput.text.contains("SC 1.4.3"))
    }

    @Test("contrast refuses a colour it cannot read rather than guessing one")
    func contrastInvalidColor() async throws {
        let result = try await CLI.run([
            "design", "contrast", "--foreground", "burgundy", "--background", "#FFFFFF",
        ])
        #expect(result.exitCode != ApexExitCode.success.rawValue)
        #expect((result.standardOutput.text + result.standardError.text).contains("burgundy"))
    }

    /// A copy of the clean fixture, because export writes into the project and
    /// a test must not write into the repository's own fixtures.
    private func copyOfCleanFixture() throws -> TemporaryDirectory {
        let directory = try TemporaryDirectory()
        let source = Repository.fixtures.appendingPathComponent("DesignSystemProject", isDirectory: true)
        let manager = FileManager.default
        for relative in try manager.subpathsOfDirectory(atPath: source.path) {
            let origin = source.appendingPathComponent(relative)
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: origin.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                continue
            }
            _ = try directory.write(try String(contentsOf: origin, encoding: .utf8), to: relative)
        }
        return directory
    }

    @Test("export --preview writes nothing and still names the path it would write")
    func exportPreviews() async throws {
        let directory = try copyOfCleanFixture()
        let result = try await CLI.run([
            "design", "export", directory.url.path, "--target", "swift", "--export-to", "Generated", "--preview",
        ])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        #expect(result.standardOutput.text.contains("Generated/DesignTokens.swift"))
        #expect(!FileManager.default.fileExists(
            atPath: directory.url.appendingPathComponent("Generated").path
        ))
    }

    @Test("export writes one file per target into the project-relative directory it was given")
    func exportWrites() async throws {
        let directory = try copyOfCleanFixture()
        for target in ExportTarget.allCases {
            let result = try await CLI.run([
                "design", "export", directory.url.path,
                "--target", target.rawValue,
                "--export-to", "Generated",
            ])
            #expect(result.exitCode == ApexExitCode.success.rawValue, Comment(rawValue: target.rawValue))
            let written = directory.url.appendingPathComponent("Generated/\(target.fileName)")
            #expect(FileManager.default.fileExists(atPath: written.path), Comment(rawValue: target.fileName))
            let contents = try String(contentsOf: written, encoding: .utf8)
            #expect(contents.contains("Generated by APEX"), Comment(rawValue: target.fileName))
        }
    }

    @Test("export refuses a directory outside the project rather than writing there")
    func exportRefusesEscape() async throws {
        let directory = try copyOfCleanFixture()
        let result = try await CLI.run([
            "design", "export", directory.url.path, "--target", "swift", "--export-to", "../escape",
        ])
        #expect(result.exitCode != ApexExitCode.success.rawValue)
        #expect((result.standardOutput.text + result.standardError.text).contains("escape"))
    }

    @Test("export refuses to overwrite a file APEX did not generate, and leaves it as it was")
    func exportRefusesForeignFile() async throws {
        let directory = try copyOfCleanFixture()
        _ = try directory.write("import UIKit\n// hand-written\n", to: "Generated/DesignTokens.swift")
        let result = try await CLI.run([
            "design", "export", directory.url.path, "--target", "swift", "--export-to", "Generated",
        ])
        #expect(result.exitCode != ApexExitCode.success.rawValue)
        #expect((result.standardOutput.text + result.standardError.text).contains("DesignTokens.swift"))
        let kept = try String(
            contentsOf: directory.url.appendingPathComponent("Generated/DesignTokens.swift"),
            encoding: .utf8
        )
        #expect(kept.contains("hand-written"))
    }

    @Test("compare resolves its records against the project root, not the working directory")
    func comparePathsAreProjectRelative() async throws {
        let directory = try TemporaryDirectory()
        let result = try await CLI.run(
            [
                "design", "compare", clean,
                "--baseline", "evidence/baseline.json",
                "--candidate", "evidence/candidate.json",
            ],
            in: directory.url.path
        )
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("IDENTICAL BYTES"))
    }

    @Test("compare refuses a record outside the project root")
    func compareRefusesEscape() async throws {
        let result = try await CLI.run([
            "design", "compare", clean,
            "--baseline", "../../../etc/passwd",
            "--candidate", "evidence/candidate.json",
        ])
        #expect(result.exitCode != ApexExitCode.verificationFailed.rawValue)
        #expect(result.exitCode != ApexExitCode.success.rawValue)
    }

    @Test("compare reports the fixture's three captures and exits 1 on the incompatible pair")
    func compareEvidence() async throws {
        let result = try await CLI.run([
            "design", "compare", clean,
            "--baseline", "evidence/baseline.json",
            "--candidate", "evidence/candidate.json",
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("IDENTICAL BYTES"))
        #expect(text.contains("BYTES DIFFER"))
        #expect(text.contains("NOT COMPARABLE"))
        #expect(text.contains("not a regression"))
        #expect(!text.lowercased().contains("regression detected"))
    }

    @Test("compare --pixel reports pixel comparison unsupported rather than approximating it")
    func comparePixel() async throws {
        let result = try await CLI.run([
            "design", "compare", clean,
            "--baseline", "evidence/baseline.json",
            "--candidate", "evidence/candidate.json",
            "--pixel",
        ])
        #expect(result.standardOutput.text.contains("decodes no image"))
        #expect(!result.standardOutput.text.contains("BYTES DIFFER"))
    }

    @Test("report renders markdown carrying the limitations verbatim")
    func report() async throws {
        let result = try await CLI.run(["design", "report", clean, "--format", "markdown"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let text = result.standardOutput.text
        #expect(text.contains("# "))
        #expect(text.contains("rendered no screen"))
    }

    @Test("help names the subcommands, the checks, and what the command does not do")
    func help() async throws {
        let result = try await CLI.run(["design", "--help"])
        #expect(result.exitCode == ApexExitCode.success.rawValue)
        let text = result.standardOutput.text
        for check in DesignCheckID.allCases {
            #expect(text.contains(check.rawValue), Comment(rawValue: check.rawValue))
        }
        #expect(text.contains("WHAT THIS COMMAND DOES NOT DO"))
        #expect(text.contains("Only the plain Swift target has ever"))
        #expect(text.contains("EXIT CODES"))
    }

    @Test("design appears in the top-level command list")
    func listedInHelp() async throws {
        let result = try await CLI.run(["--help"])
        #expect(result.standardOutput.text.contains("design"))
    }

    @Test("Two identical invocations differ only in the time the evidence was recorded")
    func deterministicOutput() async throws {
        let first = try await CLI.run(["design", "audit", broken, "--format", "json"])
        let second = try await CLI.run(["design", "audit", broken, "--format", "json"])
        // Every report carries the time its run happened, so byte equality is
        // the wrong assertion: it would be satisfied only by a report that
        // does not say when it was produced. The gate it was actually guarding
        // — sorted keys, no set iteration order, no path or clock anywhere
        // else — is what this compares, with the one volatile field masked and
        // its presence asserted on both sides so masking cannot hide its loss.
        func masked(_ text: String) -> String {
            text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.contains("\"recordedAt\"") ? "      \"recordedAt\" : \"<masked>\"" : String($0) }
                .joined(separator: "\n")
        }
        #expect(first.standardOutput.text.contains("\"recordedAt\""))
        #expect(second.standardOutput.text.contains("\"recordedAt\""))
        #expect(masked(first.standardOutput.text) == masked(second.standardOutput.text))
        // The evidence identity is derived from what the evidence is about, so
        // it is the same in both. A nonce here would have made every APEX
        // report non-reproducible.
        #expect(
            first.standardOutput.text.split(separator: "\n").first { $0.contains("\"evidenceID\"") }
                == second.standardOutput.text.split(separator: "\n").first { $0.contains("\"evidenceID\"") }
        )
    }
}
