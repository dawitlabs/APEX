import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// Type-checks Swift sources with the real compiler, inside a context APEX can
/// assemble without a build system.
///
/// Type checking is not a per-file operation. A file referring to a type
/// declared in a sibling file does not type-check alone, and a file importing
/// another module cannot type-check without that module built. So the unit here
/// is a *group*: either a group the owner configured, or every Swift file in one
/// directory, attempted only when none of those files imports a module APEX
/// cannot supply.
///
/// Which files are skipped is decided from their imports **before** anything
/// runs. A file is never dropped because it failed, and the count of
/// unattempted files is reported next to the count that passed.
public struct SwiftTypeCheck: Sendable {
    public static let checkID = "swift.typecheck"
    public static let checkVersion = 1

    public static let descriptor = CheckDescriptor(
        id: checkID,
        title: "Swift type check",
        ecosystem: .swift,
        executesProjectCode: false,
        requiredCapabilities: [RequiredCapability(id: "swiftc", reason: "the compiler performs the type check")],
        synopsis: "Type-check Swift sources the compiler can resolve without a build. Bounded, and says what it skipped."
    )

    /// Modules the compiler resolves with no build system and no SDK beyond the
    /// toolchain's own.
    public static let resolvableModules: Set<String> = [
        "Swift", "Foundation", "FoundationEssentials", "FoundationNetworking", "FoundationXML",
        "Dispatch", "Glibc", "Musl", "Darwin", "ObjectiveC", "_Concurrency", "Synchronization",
    ]

    /// Modules that need an Apple SDK. Their absence is a host property.
    public static let appleModules: Set<String> = [
        "UIKit", "SwiftUI", "AppKit", "Combine", "CoreData", "CoreGraphics", "CoreLocation",
        "AVFoundation", "WatchKit", "WidgetKit", "StoreKit", "MapKit", "QuartzCore", "Metal",
        "Photos", "PhotosUI", "CloudKit", "HealthKit", "ARKit", "SpriteKit", "SceneKit",
    ]

    /// Test frameworks the build system supplies rather than the toolchain.
    public static let testModules: Set<String> = ["XCTest", "Testing"]

    public init() {}

    struct Group {
        var name: String
        var absolutePaths: [String]
        var relativePaths: [String]
        var skipReason: String?
    }

    public func run(context: CheckContext) async -> CheckEvidence {
        let builder = EvidenceBuilder(descriptor: Self.descriptor, checkVersion: Self.checkVersion, context: context)
        var limitations = [
            "Type checking is bounded: a group is attempted only where the compiler can resolve every module it imports without a build system.",
            "Which files are skipped is decided from their imports before the compiler runs, never from a failure.",
            "A module declared by this project is not available here, so a file importing one is skipped rather than reported as broken.",
            "Passing a group proves its declarations type-check together. It does not prove the project builds or links.",
        ]

        guard let compilerPath = SystemProcessRunner.resolve(executable: "swiftc") else {
            return builder.finish(
                outcome: .unsupported,
                summary: "No Swift compiler on PATH, so nothing could be type-checked.",
                limitations: limitations
            )
        }
        let toolchain = await SwiftToolchain.identify(compilerPath: compilerPath, context: context)

        switch await verifyTypeCheckingWorks(compilerPath: compilerPath, context: context) {
        case .ok:
            break
        case .failed(let reason):
            return builder.finish(
                outcome: .infrastructureError,
                summary: "The installed compiler did not behave as a type checker, so no result here would mean anything.",
                toolchain: toolchain,
                limitations: limitations + [reason]
            )
        }

        let groups = makeGroups(context: context)
        let discovered = groups.reduce(0) { $0 + $1.absolutePaths.count }
        guard discovered > 0 else {
            return builder.finish(
                outcome: .skipped,
                summary: "No Swift sources were discovered\(context.component.map { " under \($0.id)" } ?? ""), so there was nothing to type-check.",
                toolchain: toolchain,
                files: FileTally(),
                limitations: limitations
            )
        }

        let attemptable = groups.filter { $0.skipReason == nil }
        let skipped = groups.filter { $0.skipReason != nil }
        let skippedFileCount = skipped.reduce(0) { $0 + $1.absolutePaths.count }

        for group in skipped.prefix(20) {
            limitations.append("not type-checked — \(group.name) (\(group.absolutePaths.count) file\(group.absolutePaths.count == 1 ? "" : "s")): \(group.skipReason ?? "")")
        }
        if skipped.count > 20 {
            limitations.append("\(skipped.count - 20) further groups were skipped for the same kinds of reason.")
        }

        guard !attemptable.isEmpty else {
            return builder.finish(
                outcome: .skipped,
                summary: "None of the \(discovered) discovered Swift files could be type-checked in a context APEX can assemble; \(groups.count) groups were all skipped.",
                toolchain: toolchain,
                files: FileTally(discovered: discovered, skipped: skippedFileCount),
                limitations: limitations + ["Configure verification.swift.typecheckSourceGroups to state groups that do type-check together."]
            )
        }

        var commands: [CommandRecord] = []
        var diagnostics: [Diagnostic] = []
        var passedFiles = 0
        var failedFiles = 0
        var failedGroups: [String] = []
        var infrastructureGroups: [String] = []

        for group in attemptable {
            do {
                let result = try await context.run(
                    compilerPath,
                    ["-typecheck"] + group.absolutePaths,
                    workingDirectory: context.location.root
                )
                commands.append(CommandRecord(result: result, redactor: context.redactor))
                diagnostics += DiagnosticParser.parse(result.combinedOutput, redactor: context.redactor)
                if result.timedOut {
                    infrastructureGroups.append(group.name)
                    limitations.append("\(group.name): the type check was still running after \(Int(context.timeout))s and was terminated.")
                } else if result.toolSucceeded {
                    passedFiles += group.absolutePaths.count
                } else {
                    failedFiles += group.absolutePaths.count
                    failedGroups.append(group.name)
                }
            } catch {
                infrastructureGroups.append(group.name)
                limitations.append("\(group.name): could not be handed to the compiler: \(error)")
            }
        }

        let tally = FileTally(
            discovered: discovered,
            attempted: passedFiles + failedFiles,
            passed: passedFiles,
            failed: failedFiles,
            skipped: skippedFileCount
        )
        let scopeNote = "\(tally.attempted) of \(discovered) discovered Swift files were type-checked; \(skippedFileCount) were skipped with a reason recorded."

        if !failedGroups.isEmpty {
            return builder.finish(
                outcome: .failed,
                summary: "Type checking failed in \(failedGroups.count) of \(attemptable.count) groups (\(failedGroups.prefix(5).joined(separator: ", "))). \(scopeNote)",
                toolchain: toolchain,
                commands: Array(commands.prefix(12)),
                files: tally,
                diagnostics: diagnostics,
                limitations: limitations
            )
        }
        if !infrastructureGroups.isEmpty {
            return builder.finish(
                outcome: .infrastructureError,
                summary: "\(infrastructureGroups.count) of \(attemptable.count) groups could not be type-checked at all. \(scopeNote)",
                toolchain: toolchain,
                commands: Array(commands.prefix(12)),
                files: tally,
                diagnostics: diagnostics,
                limitations: limitations
            )
        }
        return builder.finish(
            outcome: .passed,
            summary: "\(attemptable.count) group\(attemptable.count == 1 ? "" : "s") type-checked with \(toolchain.versionDescription ?? "the installed compiler"). \(scopeNote)",
            toolchain: toolchain,
            commands: Array(commands.prefix(3)),
            files: tally,
            diagnostics: diagnostics,
            limitations: limitations
        )
    }

    // MARK: Group construction

    func makeGroups(context: CheckContext) -> [Group] {
        let root = context.location.root
        if let configured = context.configuration.verification.swift?.typecheckSourceGroups, !configured.isEmpty {
            return configured.enumerated().map { index, relativePaths in
                let absolute = relativePaths.map { root.appendingPathComponent($0).path }
                let missing = absolute.filter { !FileManager.default.isReadableFile(atPath: $0) }
                return Group(
                    name: "configured group \(index + 1)",
                    absolutePaths: absolute,
                    relativePaths: relativePaths,
                    skipReason: missing.isEmpty
                        ? nil
                        : "\(missing.count) configured path\(missing.count == 1 ? " is" : "s are") not readable: \(missing.prefix(3).map { context.redactor.portablePath($0) }.joined(separator: ", "))"
                )
            }
        }
        guard context.configuration.verification.swift?.typecheckSelfContainedSources != false else {
            return []
        }

        var sources = context.inventory.allSources.filter { $0.language == .swift }
        if let componentID = context.component?.id {
            sources = sources.filter { $0.componentID == componentID }
        }
        var byDirectory: [String: [SourceFile]] = [:]
        for source in sources {
            let directory = source.path.contains("/")
                ? String(source.path[source.path.startIndex..<source.path.lastIndex(of: "/")!])
                : "."
            byDirectory[directory, default: []].append(source)
        }

        return byDirectory.keys.sorted().map { directory in
            let files = byDirectory[directory]!.sorted { $0.path < $1.path }
            let absolute = files.map { root.appendingPathComponent($0.path).path }
            var reason: String?
            for file in files {
                let imports = Self.imports(ofFileAt: root.appendingPathComponent(file.path))
                guard let imports else {
                    reason = "\(file.path) could not be read to find its imports"
                    break
                }
                let unresolvable = imports.filter { !Self.resolvableModules.contains($0) }
                guard let blocker = unresolvable.sorted().first else { continue }
                if Self.appleModules.contains(blocker) {
                    reason = "\(file.path) imports the Apple framework '\(blocker)', which needs an Apple SDK; that is a property of this host, not a defect in the source"
                } else if Self.testModules.contains(blocker) {
                    reason = "\(file.path) imports the test framework '\(blocker)', which the build system supplies rather than the toolchain"
                } else {
                    reason = "\(file.path) imports '\(blocker)', a module no isolated type check can resolve"
                }
                break
            }
            return Group(
                name: directory,
                absolutePaths: absolute,
                relativePaths: files.map(\.path),
                skipReason: reason
            )
        }
    }

    /// Module names imported by a file. `nil` when the file could not be read,
    /// which is not the same as importing nothing.
    static func imports(ofFileAt url: URL) -> Set<String>? {
        guard let text = EcosystemSignatures.readBoundedText(at: url) else { return nil }
        var modules: Set<String> = []
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("import ") || line.hasPrefix("@preconcurrency import ")
                    || line.hasPrefix("@_exported import ") || line.hasPrefix("@testable import ") else { continue }
            guard let keyword = line.range(of: "import ") else { continue }
            let remainder = line[keyword.upperBound...].trimmingCharacters(in: .whitespaces)
            // `import struct Foundation.Data` names the module second.
            let words = remainder.split(separator: " ").map(String.init)
            let subject = words.count > 1 && ["struct", "class", "enum", "protocol", "func", "var", "let", "typealias"].contains(words[0])
                ? words[1]
                : (words.first ?? "")
            guard let module = subject.split(separator: ".").first.map(String.init), !module.isEmpty else { continue }
            modules.insert(module)
        }
        return modules
    }

    // MARK: Negative control

    enum ProbeResult {
        case ok
        case failed(String)
    }

    /// Proves the compiler really type-checks before any result is trusted.
    ///
    /// A valid probe must be accepted and a probe with an incompatible
    /// assignment must be rejected. Were `-typecheck` to behave like a parse,
    /// the second probe would pass and every result from this check would be
    /// meaningless, so the check reports an infrastructure error instead.
    func verifyTypeCheckingWorks(compilerPath: String, context: CheckContext) async -> ProbeResult {
        guard let directory = try? context.makeScratch("typecheck-probe") else {
            return .failed("a scratch directory for the compiler probe could not be created")
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        let valid = directory.appendingPathComponent("ApexTypeProbeValid.swift")
        let invalid = directory.appendingPathComponent("ApexTypeProbeInvalid.swift")
        guard (try? "enum ApexTypeProbeValid { static let count: Int = 1 }\n".write(to: valid, atomically: true, encoding: .utf8)) != nil,
              (try? "enum ApexTypeProbeInvalid { static let count: Int = \"not a number\" }\n".write(to: invalid, atomically: true, encoding: .utf8)) != nil else {
            return .failed("the compiler probe sources could not be written")
        }

        guard let validResult = try? await context.run(compilerPath, ["-typecheck", valid.path], workingDirectory: directory) else {
            return .failed("the compiler could not be run on a valid probe source")
        }
        guard validResult.toolSucceeded else {
            return .failed("the compiler rejected a trivially valid probe source with exit \(validResult.exitCode), so '-typecheck' is not usable here")
        }
        guard let invalidResult = try? await context.run(compilerPath, ["-typecheck", invalid.path], workingDirectory: directory) else {
            return .failed("the compiler could not be run on an invalid probe source")
        }
        guard !invalidResult.toolSucceeded else {
            return .failed("the compiler accepted 'let count: Int = \"not a number\"', so '-typecheck' is not type-checking and no verdict from it can be trusted")
        }
        return .ok
    }
}
