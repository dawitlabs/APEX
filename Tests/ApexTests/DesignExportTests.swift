import ApexCore
import ApexDesign
import ApexExperience
import Foundation
import Testing

@Suite("Design token export")
struct DesignExportTests {
    private func exporter() -> TokenExporter {
        TokenExporter(systemID: "test.system", systemName: "Test System", systemVersion: "1.0.0")
    }

    private func export(_ target: ExportTarget, tokens: String = DesignFixtures.everyType) throws -> ExportedFile {
        try exporter().export(try DesignFixtures.resolve(tokens), to: target)
    }

    @Test("Exporting the same resolution twice produces identical bytes")
    func deterministic() throws {
        for target in ExportTarget.allCases {
            let first = try export(target)
            let second = try export(target)
            #expect(first.contents == second.contents, Comment(rawValue: target.rawValue))
        }
    }

    @Test("A token in a unit the target's platform does not have is excluded with its reason, never converted")
    func foreignUnitsExcluded() throws {
        let swift = try export(.swift)
        #expect(swift.exclusions.contains { $0.tokenID == "size.android" })
        #expect(swift.exclusions.contains { $0.tokenID == "size.scaled" })
        #expect(try #require(swift.exclusions.first).reason.contains("does not convert"))
        #expect(!swift.contents.contains("sizeAndroid"))

        let kotlin = try export(.kotlin)
        #expect(kotlin.exclusions.contains { $0.tokenID == "size.body" })
        #expect(kotlin.exclusions.contains { $0.tokenID == "size.small" })
        #expect(!kotlin.contents.contains("sizeBody"))
    }

    @Test("Every excluded token is named in the generated file's own header")
    func exclusionsAreInTheFile() throws {
        let swift = try export(.swift)
        for exclusion in swift.exclusions {
            #expect(swift.contents.contains(exclusion.tokenID), Comment(rawValue: exclusion.tokenID))
        }
    }

    @Test("Only the plain Swift target is claimed as compiled by this build")
    func compilationClaims() {
        #expect(ExportTarget.allCases.filter(\.isCompiledByThisBuild) == [.swift])
        for target in ExportTarget.allCases where !target.isCompiledByThisBuild {
            #expect(target != .swift)
        }
    }

    @Test("The Kotlin and Compose output says in its own header that it has never been compiled")
    func kotlinDisclosure() throws {
        for target in [ExportTarget.kotlin, .compose] {
            let file = try export(target)
            #expect(file.contents.contains("never been compiled"), Comment(rawValue: target.rawValue))
            #expect(file.contents.contains("kotlinc"), Comment(rawValue: target.rawValue))
        }
    }

    @Test("The SwiftUI output says it has never been compiled, and names why")
    func swiftUIDisclosure() throws {
        let file = try export(.swiftUI)
        #expect(file.contents.contains("never been compiled"))
        #expect(file.contents.contains("iOS SDK"))
        #expect(file.contents.contains("import SwiftUI"))
    }

    @Test("The JSON export carries every token, whatever unit it is in, with its unit named")
    func jsonCarriesEveryUnit() throws {
        let file = try export(.json)
        #expect(file.exclusions.isEmpty)
        for unit in ["pt", "dp", "sp", "rem"] {
            #expect(file.contents.contains("\"\(unit)\""), Comment(rawValue: unit))
        }
        let resolution = try DesignFixtures.resolve(DesignFixtures.everyType)
        #expect(file.tokenCount == resolution.tokens.count)
    }

    @Test("The JSON export carries each token's provenance and reference chain")
    func jsonProvenance() throws {
        let file = try export(.json)
        let decoded = try JSONDecoder().decode(TokenExporter.JSONExport.self, from: Data(file.contents.utf8))
        #expect(decoded.outcome == .complete)
        let body = try #require(decoded.tokens.first { $0.id == "type.body" })
        #expect(body.referenceChain.contains("size.body"))
        #expect(body.provenance.source == "tokens.json")
        #expect(body.provenance.pointer == "/type/body")
    }
}

@Suite("Generated identifiers and literals")
struct DesignIdentifierTests {
    @Test("A token id becomes a lower-camel identifier of its parts")
    func identifiers() throws {
        #expect(try IdentifierBuilder.identifier(for: "color.surface.raised") == "colorSurfaceRaised")
        #expect(try IdentifierBuilder.identifier(for: "space.100") == "space100")
        #expect(try IdentifierBuilder.identifier(for: "size.type.tracking-tight") == "sizeTypeTrackingTight")
    }

    @Test("Two tokens that would share one constant are refused, and both are named")
    func collisionRefused() throws {
        #expect(throws: (any Error).self) {
            try IdentifierBuilder.identifiers(for: ["color.surface-raised", "color.surface.raised"])
        }
        do {
            _ = try IdentifierBuilder.identifiers(for: ["a.b", "a-b"])
            #expect(Bool(false), "a collision must be refused")
        } catch let error as ApexError {
            #expect(error.description.contains("a.b"))
            #expect(error.description.contains("a-b"))
        }
    }

    @Test("An id that cannot become an identifier is refused rather than renamed")
    func invalidIdentifiers() {
        #expect(throws: (any Error).self) { try IdentifierBuilder.identifier(for: "...") }
        #expect(throws: (any Error).self) { try IdentifierBuilder.identifier(for: "100.space") }
        #expect(throws: (any Error).self) { try IdentifierBuilder.identifier(for: "") }
    }

    @Test("A reserved word is escaped for the target rather than renamed")
    func reservedWords() throws {
        let identifier = try IdentifierBuilder.identifier(for: "state.default")
        #expect(identifier == "stateDefault")
        #expect(IdentifierBuilder.escaped("default", for: .swift) == "`default`")
        #expect(IdentifierBuilder.escaped("object", for: .kotlin) == "`object`")
        #expect(IdentifierBuilder.escaped("colorInk", for: .swift) == "colorInk")
    }

    @Test("A quote, a backslash and a newline in token text cannot close the literal early")
    func literalEscaping() {
        let hostile = "a\"b\\c\nd"
        // Every quote inside the literal is preceded by a backslash, so none of
        // them closes it. The exact comparison says so more plainly than a
        // search for a quote, which the escaped ones match too.
        #expect(SourceLiteral.quoted(hostile, for: .swift) == "\"a\\\"b\\\\c\\nd\"")
        #expect(SourceLiteral.quoted(hostile, for: .kotlin) == "\"a\\\"b\\\\c\\nd\"")
    }

    @Test("Kotlin string interpolation is escaped; Swift's needs no dollar escape")
    func interpolationEscaping() {
        #expect(SourceLiteral.quoted("$name", for: .kotlin) == "\"${'$'}name\"")
        #expect(SourceLiteral.quoted("$name", for: .swift) == "\"$name\"")
        // Swift interpolates on a backslash, which is already escaped.
        #expect(SourceLiteral.quoted("\\(evil)", for: .swift) == "\"\\\\(evil)\"")
    }

    @Test("A control character becomes an escape, so no raw byte below 0x20 reaches generated source")
    func controlCharacters() {
        let quoted = SourceLiteral.quoted("a\u{0008}b", for: .swift)
        #expect(!quoted.unicodeScalars.contains { $0.value < 0x20 })
        #expect(quoted.contains("\\u{08}"))
    }

    @Test("A comment cannot be closed early by token text")
    func commentEscaping() {
        #expect(!SourceLiteral.comment("end */ then code").contains("*/"))
        #expect(!SourceLiteral.comment("line\nbreak").contains("\n"))
    }

    @Test("A bidirectional override cannot make generated source read differently than it is")
    func trojanSourceEscaping() {
        // CVE-2021-42574: an override inside a comment or a literal reorders
        // what a reviewer sees without changing what compiles.
        let hostile = "safe\u{202E}elbisivni\u{202C}"
        let comment = SourceLiteral.comment(hostile)
        #expect(comment.contains("U+202E"))
        #expect(!comment.unicodeScalars.contains { $0.value == 0x202E })

        let quoted = SourceLiteral.quoted(hostile, for: .swift)
        #expect(quoted.contains("\\u{202E}"))
        #expect(!quoted.unicodeScalars.contains { $0.value == 0x202E })
    }

    @Test("A control character in a description becomes a note, not a raw byte in the comment")
    func controlCharacterInComment() {
        let comment = SourceLiteral.comment("before\u{0008}after\u{007F}")
        #expect(comment == "beforeU+0008afterU+007F")
        #expect(!comment.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F })
    }

    @Test("Hostile token text reaches the generated Swift only through the escaper")
    func hostileTokenInSource() throws {
        let tokens = """
        {
          "font": {
            "$type": "fontFamily",
            "evil": {
              "$value": ["Inter\\", \\"injected"],
              "$description": "closes a comment */ and a literal \\""
            }
          }
        }
        """
        let resolution = try DesignFixtures.resolve(tokens)
        #expect(resolution.outcome == .complete)
        let file = try TokenExporter(systemID: "t", systemName: "T", systemVersion: "1")
            .export(resolution, to: .swift)
        #expect(!file.contents.contains("*/"))
        #expect(file.contents.contains("\\\""))
    }
}

@Suite("Export writing")
struct DesignExportWriterTests {
    private func file(_ contents: String = "// Generated by APEX\n") -> ExportedFile {
        ExportedFile(target: .swift, fileName: "DesignTokens.swift", contents: contents, tokenCount: 0)
    }

    @Test("A preview writes nothing and still names the paths it would write")
    func preview() throws {
        let directory = try TemporaryDirectory()
        let result = try ExportWriter.write(
            [file()],
            projectRoot: directory.url,
            outputDirectory: "Generated",
            preview: true
        )
        #expect(result.previewOnly)
        #expect(result.written == ["Generated/DesignTokens.swift"])
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("Generated/DesignTokens.swift").path))
    }

    @Test("A file APEX generated is replaced; one it did not is refused and left alone")
    func overwriteRules() throws {
        let directory = try TemporaryDirectory()
        try directory.write("// Generated by APEX 0.1.0\n// old\n", to: "Generated/DesignTokens.swift")
        let replaced = try ExportWriter.write(
            [file("// Generated by APEX 0.1.0\n// new\n")],
            projectRoot: directory.url,
            outputDirectory: "Generated",
            preview: false
        )
        #expect(replaced.refused.isEmpty)
        let written = try String(
            contentsOf: directory.url.appendingPathComponent("Generated/DesignTokens.swift"),
            encoding: .utf8
        )
        #expect(written.contains("new"))

        try directory.write("import UIKit\n// somebody's real file\n", to: "App/DesignTokens.swift")
        let refused = try ExportWriter.write(
            [file()],
            projectRoot: directory.url,
            outputDirectory: "App",
            preview: false
        )
        #expect(refused.written.isEmpty)
        #expect(refused.refused.count == 1)
        let kept = try String(
            contentsOf: directory.url.appendingPathComponent("App/DesignTokens.swift"),
            encoding: .utf8
        )
        #expect(kept.contains("somebody's real file"))
    }

    @Test("An output directory outside the project is refused")
    func pathTraversalRefused() throws {
        let directory = try TemporaryDirectory()
        #expect(throws: (any Error).self) {
            try ExportWriter.write([file()], projectRoot: directory.url, outputDirectory: "../escape", preview: false)
        }
        #expect(throws: (any Error).self) {
            try ExportWriter.write([file()], projectRoot: directory.url, outputDirectory: "/etc", preview: false)
        }
    }
}

/// The one export claim that says "compiled": the plain Swift target, compiled
/// by the Swift compiler in the container this suite runs in. Skipped, never
/// quietly passed, where no toolchain is present.
@Suite("Generated Swift compilation", .serialized, .enabled(if: swiftToolchainAvailable))
struct DesignGeneratedSwiftCompilationTests {
    private func compile(_ contents: String, named name: String) async throws -> ProcessResult {
        let directory = try TemporaryDirectory()
        let source = try directory.write(contents, to: name)
        let swiftc = try requireExecutable("swiftc")
        return try await SystemProcessRunner().run(ProcessInvocation(
            executable: swiftc,
            arguments: ["-parse-as-library", "-typecheck", source.path],
            workingDirectory: directory.url.path,
            timeout: 180
        ))
    }

    /// The negative control for the three tests below: each of them finishes in
    /// well under a second, which is exactly what a compile that never ran
    /// would also look like.
    @Test("The compile step this suite relies on fails on source that does not compile")
    func brokenSwiftFails() async throws {
        let result = try await compile("public let x: Int = \"not an Int\"\n", named: "Broken.swift")
        #expect(!result.toolSucceeded)
        #expect(result.combinedOutput.contains("cannot convert"))
    }

    @Test("The generated Swift compiles with the real Swift compiler")
    func generatedSwiftCompiles() async throws {
        let file = try TokenExporter(systemID: "test.system", systemName: "Test System", systemVersion: "1.0.0")
            .export(try DesignFixtures.resolve(DesignFixtures.everyType), to: .swift)
        let result = try await compile(file.contents, named: "DesignTokens.swift")
        #expect(result.toolSucceeded, Comment(rawValue: result.combinedOutput))
    }

    @Test("The shipped fixture's export compiles too, so the documented example is real")
    func fixtureExportCompiles() async throws {
        let root = Repository.fixtures.appendingPathComponent("DesignSystemProject", isDirectory: true)
        let document = try #require(try DesignSystemDocument.load(projectRoot: root))
        var sets: [TokenDocumentSet] = []
        for path in document.tokenFiles {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            sets.append(TokenDocumentParser.parse(try DesignJSON.parse(text), source: path))
        }
        let resolution = TokenResolver.resolve(TokenDocumentParser.merge(sets), limits: document.limits)
        #expect(resolution.outcome == .complete)
        let file = try TokenExporter(
            systemID: document.id,
            systemName: document.name,
            systemVersion: document.version
        ).export(resolution, to: .swift)
        let result = try await compile(file.contents, named: "DesignTokens.swift")
        #expect(result.toolSucceeded, Comment(rawValue: result.combinedOutput))
    }

    @Test("A token whose description would close a comment still compiles")
    func hostileDescriptionCompiles() async throws {
        let tokens = """
        {
          "g": {
            "$type": "number",
            "x": {"$value": 1, "$description": "closes */ a comment and \\" a literal"}
          }
        }
        """
        let file = try TokenExporter(systemID: "t", systemName: "T", systemVersion: "1")
            .export(try DesignFixtures.resolve(tokens), to: .swift)
        let result = try await compile(file.contents, named: "DesignTokens.swift")
        #expect(result.toolSucceeded, Comment(rawValue: result.combinedOutput))
    }
}
