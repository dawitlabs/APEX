import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// Compiles self-contained Kotlin sources with `kotlinc`.
///
/// This is a compilation, not a syntax parse. `kotlinc` has no parse-only mode
/// that stops before resolution, so a file referring to a symbol it cannot see
/// fails here, and the evidence says the failure was a compilation failure.
/// Which sources are attempted is decided before anything runs: either the
/// owner names them, or APEX takes the Kotlin files whose imports it can
/// resolve from the standard library alone.
public struct KotlinCompileCheck: Sendable {
    public static let checkID = "kotlin.compile"
    public static let checkVersion = 1

    public static let descriptor = CheckDescriptor(
        id: checkID,
        title: "Kotlin/JVM compilation",
        ecosystem: .kotlin,
        executesProjectCode: false,
        requiredCapabilities: [
            RequiredCapability(id: "kotlinc", reason: "the Kotlin compiler performs the compilation"),
            RequiredCapability(id: "java", reason: "kotlinc runs on a JVM"),
        ],
        synopsis: "Compile self-contained Kotlin sources with kotlinc. Reads sources; runs only the compiler."
    )

    /// Packages `kotlinc` resolves from its own distribution and the JDK.
    public static let resolvablePrefixes = ["kotlin.", "java.", "javax.", "jdk."]

    /// Packages under `resolvablePrefixes` that `kotlinc` does not place on its
    /// default classpath, because each ships as a separate artifact that only a
    /// build's dependency resolution supplies. Established by compiling one
    /// import of every `kotlin.*` subpackage with kotlinc 2.1.20, not inferred:
    /// `kotlinx.coroutines` was allowed here until that run, and every Kotlin
    /// test file importing `kotlin.test` was reported as a source defect.
    public static let unresolvableSubpackages = ["kotlin.test", "kotlin.metadata"]

    static func resolvesWithoutABuild(_ module: String) -> Bool {
        let excluded = unresolvableSubpackages.contains { module == $0 || module.hasPrefix($0 + ".") }
        guard !excluded else { return false }
        return resolvablePrefixes.contains { module.hasPrefix($0) }
    }

    /// Resolves a toolchain executable the way the Gradle checks do: from the
    /// environment report, which probed it once already. Resolving it a second
    /// time against PATH invites the two answers to disagree, and makes a test
    /// that supplies a report describing a missing tool pass for the wrong
    /// reason on a host that happens to have one. PATH is consulted only where
    /// the report says nothing about the executable at all.
    static func resolve(_ executable: String, context: CheckContext) -> String? {
        guard let probed = context.environment.capability(executable) else {
            return SystemProcessRunner.resolve(executable: executable)
        }
        guard probed.state.isExecutable, let path = probed.path else { return nil }
        return path
    }

    public init() {}

    public func run(context: CheckContext) async -> CheckEvidence {
        let builder = EvidenceBuilder(descriptor: Self.descriptor, checkVersion: Self.checkVersion, context: context)
        var limitations = [
            "kotlinc compiles; it does not offer a resolution-free syntax check. A failure here is a compilation failure, not necessarily a syntax error.",
            "Only sources whose imports resolve from the Kotlin standard library and the JDK are attempted. Anything needing a Gradle-resolved dependency is skipped with its reason recorded.",
            "Compiling a file proves nothing about the Gradle build that normally compiles it.",
        ]

        guard let kotlinc = Self.resolve("kotlinc", context: context) else {
            return builder.finish(
                outcome: .unsupported,
                summary: "No kotlinc on PATH, so no Kotlin source was compiled.",
                limitations: limitations + [
                    "APEX installs no toolchain. Install a Kotlin compiler, or run APEX in an image that has one, to enable this check.",
                    "The Swift container APEX builds in carries no JVM and no Kotlin compiler; see Documentation/development/building.md.",
                ]
            )
        }
        guard Self.resolve("java", context: context) != nil else {
            return builder.finish(
                outcome: .unsupported,
                summary: "kotlinc was resolved at \(context.redactor.portablePath(kotlinc)) but no java was, and kotlinc runs on a JVM.",
                limitations: limitations + [
                    "Blocked by a missing JVM: java is not available, so kotlinc could not be started.",
                    "APEX installs no toolchain. Install a JDK, or run APEX where one is available, to enable this check.",
                ]
            )
        }

        let selection = sources(context: context)
        guard !selection.attempted.isEmpty else {
            let summary = selection.skipped.isEmpty
                ? "No Kotlin sources were discovered\(context.component.map { " under \($0.id)" } ?? ""), so there was nothing to compile."
                : "None of the \(selection.skipped.count) discovered Kotlin sources could be compiled outside their Gradle build."
            return builder.finish(
                outcome: .skipped,
                summary: summary,
                files: FileTally(discovered: selection.skipped.count, skipped: selection.skipped.count),
                limitations: limitations + selection.skipped.prefix(20).map { "not compiled — \($0.path): \($0.reason)" }
                    + (selection.skipped.isEmpty ? [] : ["Name compilable files in verification.kotlin.standaloneSources to compile them here."])
            )
        }

        guard let output = try? context.makeScratch("kotlinc") else {
            return builder.finish(
                outcome: .infrastructureError,
                summary: "A scratch directory for compiler output could not be created.",
                limitations: limitations
            )
        }

        let toolchain = await identifyToolchain(kotlinc: kotlinc, context: context)
        let arguments = ["-d", output.path, "-nowarn"] + selection.attempted.map(\.absolutePath)
        let result: ProcessResult
        do {
            result = try await context.run(kotlinc, arguments, workingDirectory: context.location.root, retainCapture: true)
        } catch {
            return builder.finish(
                outcome: .infrastructureError,
                summary: "Could not run kotlinc: \(error)",
                toolchain: toolchain,
                limitations: limitations
            )
        }

        let command = CommandRecord(result: result, redactor: context.redactor)
        let diagnostics = KotlinDiagnosticParser.parse(result.combinedOutput, redactor: context.redactor)
        let artifacts = Self.classFiles(in: output, redactor: context.redactor)
        let tally = FileTally(
            discovered: selection.attempted.count + selection.skipped.count,
            attempted: selection.attempted.count,
            passed: result.toolSucceeded ? selection.attempted.count : 0,
            failed: result.toolSucceeded ? 0 : selection.attempted.count,
            skipped: selection.skipped.count
        )
        limitations += selection.skipped.prefix(20).map { "not compiled — \($0.path): \($0.reason)" }

        if result.timedOut {
            return builder.finish(
                outcome: .inconclusive,
                summary: "kotlinc was still running after \(Int(context.timeout))s and was terminated.",
                toolchain: toolchain, commands: [command], files: tally, diagnostics: diagnostics,
                limitations: limitations + ["The compilation was interrupted, so there is no verdict."],
                artifacts: artifacts
            )
        }
        guard result.toolSucceeded else {
            let errors = diagnostics.filter { $0.severity == .error }.count
            return builder.finish(
                outcome: .failed,
                summary: "kotlinc exited \(result.exitCode) with \(errors) error\(errors == 1 ? "" : "s") across \(selection.attempted.count) attempted source\(selection.attempted.count == 1 ? "" : "s").",
                toolchain: toolchain, commands: [command], files: tally, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }
        guard !artifacts.isEmpty else {
            return builder.finish(
                outcome: .inconclusive,
                summary: "kotlinc exited 0 but produced no class file, so nothing was actually compiled.",
                toolchain: toolchain, commands: [command], files: tally, diagnostics: diagnostics,
                limitations: limitations + ["An exit status of 0 with no output artifact is not a compilation."]
            )
        }
        return builder.finish(
            outcome: .passed,
            summary: "\(selection.attempted.count) Kotlin source\(selection.attempted.count == 1 ? "" : "s") compiled with \(toolchain.versionDescription ?? "kotlinc"), producing \(artifacts.count) class file\(artifacts.count == 1 ? "" : "s"); \(selection.skipped.count) were skipped with a reason recorded.",
            toolchain: toolchain, commands: [command], files: tally, diagnostics: diagnostics,
            limitations: limitations, artifacts: artifacts
        )
    }

    // MARK: Source selection

    struct Candidate {
        var path: String
        var absolutePath: String
    }

    struct Skipped {
        var path: String
        var reason: String
    }

    struct Selection {
        var attempted: [Candidate] = []
        var skipped: [Skipped] = []
    }

    func sources(context: CheckContext) -> Selection {
        var selection = Selection()
        let root = context.location.root

        if let configured = context.configuration.verification.kotlin?.standaloneSources, !configured.isEmpty {
            for path in configured.sorted() {
                let absolute = root.appendingPathComponent(path).path
                if FileManager.default.isReadableFile(atPath: absolute) {
                    selection.attempted.append(Candidate(path: path, absolutePath: absolute))
                } else {
                    selection.skipped.append(Skipped(path: path, reason: "configured source is not readable"))
                }
            }
            return selection
        }

        var kotlinSources = context.inventory.allSources.filter { $0.language == .kotlin }
        if let componentID = context.component?.id {
            kotlinSources = kotlinSources.filter { $0.componentID == componentID }
        }
        for source in kotlinSources.sorted(by: { $0.path < $1.path }) {
            if source.path.hasSuffix(".kts") {
                selection.skipped.append(Skipped(path: source.path, reason: "a .kts script is compiled by Gradle with its own classpath, not standalone"))
                continue
            }
            let absolute = root.appendingPathComponent(source.path)
            guard let imports = Self.imports(ofFileAt: absolute) else {
                selection.skipped.append(Skipped(path: source.path, reason: "the file could not be read to find its imports"))
                continue
            }
            let unresolvable = imports.filter { !Self.resolvesWithoutABuild($0) }.sorted()
            if let blocker = unresolvable.first {
                selection.skipped.append(Skipped(
                    path: source.path,
                    reason: "imports '\(blocker)', which only the Gradle build's dependency resolution can supply"
                ))
                continue
            }
            selection.attempted.append(Candidate(path: source.path, absolutePath: absolute.path))
        }
        return selection
    }

    /// Imported names. `nil` when the file could not be read, which is not the
    /// same as importing nothing.
    static func imports(ofFileAt url: URL) -> Set<String>? {
        guard let text = EcosystemSignatures.readBoundedText(at: url) else { return nil }
        var modules: Set<String> = []
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("import ") else { continue }
            let remainder = String(line.dropFirst("import ".count)).trimmingCharacters(in: .whitespaces)
            let name = remainder.split(separator: " ").first.map(String.init) ?? remainder
            guard !name.isEmpty else { continue }
            modules.insert(name)
        }
        return modules
    }

    static func classFiles(in directory: URL, redactor: Redactor, limit: Int = 50) -> [ArtifactReference] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return []
        }
        var artifacts: [ArtifactReference] = []
        for case let url as URL in enumerator where url.pathExtension == "class" {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? nil
            artifacts.append(ArtifactReference(kind: "class", path: redactor.portablePath(url.path), byteCount: size))
            if artifacts.count >= limit { break }
        }
        return artifacts.sorted { $0.path < $1.path }
    }

    func identifyToolchain(kotlinc: String, context: CheckContext) async -> ToolchainIdentity {
        var identity = ToolchainIdentity(tool: "kotlinc", path: context.redactor.portablePath(kotlinc))
        if let result = try? await context.run(kotlinc, ["-version"], workingDirectory: context.location.root) {
            identity.versionDescription = result.combinedOutput
                .split(separator: "\n").first
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        if let java = context.environment.capability("java")?.detail {
            identity.targetTriple = "JVM via \(java)"
        }
        return identity
    }
}

/// Parses `kotlinc` diagnostics, which are `file:line:column: severity: message`
/// with a leading `e:`/`w:` marker in some versions.
public enum KotlinDiagnosticParser {
    public static func parse(_ output: String, redactor: Redactor, limit: Int = 200) -> [Diagnostic] {
        var diagnostics: [Diagnostic] = []
        for rawLine in output.split(separator: "\n") {
            guard diagnostics.count < limit else { break }
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            var severity: Diagnostic.Severity?
            if line.hasPrefix("e: ") {
                severity = .error
                line = String(line.dropFirst(3))
            } else if line.hasPrefix("w: ") {
                severity = .warning
                line = String(line.dropFirst(3))
            } else if line.hasPrefix("i: ") {
                severity = .note
                line = String(line.dropFirst(3))
            }
            if line.contains(": error: ") { severity = .error }
            else if line.contains(": warning: ") { severity = .warning }
            guard let severity else { continue }

            var message = line
            var file: String?
            var lineNumber: Int?
            var column: Int?
            if let marker = line.range(of: ": error: ") ?? line.range(of: ": warning: ") {
                let location = String(line[line.startIndex..<marker.lowerBound])
                message = String(line[marker.upperBound...])
                let parts = location.split(separator: ":").map(String.init)
                if parts.count >= 3, let parsedLine = Int(parts[parts.count - 2]), let parsedColumn = Int(parts[parts.count - 1]) {
                    file = redactor.portablePath(parts[0..<(parts.count - 2)].joined(separator: ":"))
                    lineNumber = parsedLine
                    column = parsedColumn
                }
            } else if let colon = line.range(of: ": ") {
                let location = String(line[line.startIndex..<colon.lowerBound])
                let parts = location.split(separator: ":").map(String.init)
                if parts.count >= 3, let parsedLine = Int(parts[parts.count - 2]), let parsedColumn = Int(parts[parts.count - 1]) {
                    file = redactor.portablePath(parts[0..<(parts.count - 2)].joined(separator: ":"))
                    lineNumber = parsedLine
                    column = parsedColumn
                    message = String(line[colon.upperBound...])
                }
            }
            diagnostics.append(Diagnostic(
                severity: severity,
                file: file,
                line: lineNumber,
                column: column,
                message: redactor.portableText(message)
            ))
        }
        return diagnostics
    }
}
