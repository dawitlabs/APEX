import ApexCore
import ApexDiscovery
import Foundation

/// Parses every discovered Swift file with the installed compiler frontend.
///
/// This is a parse, not a compilation: a file importing UIKit parses on Linux
/// and will still fail to type-check without an Apple SDK. The evidence says so
/// in its limitations, and the outcome is never described as a build.
public struct SwiftSyntaxCheck: Sendable {
    public static let checkID = "swift.syntax"
    public static let checkVersion = 1

    /// Argument sets tried against the installed toolchain, best first.
    /// Nothing is assumed: the winner is the first one that parses a probe file.
    public static let candidateArgumentSets: [[String]] = [
        ["-frontend", "-parse"],
        ["-parse"],
    ]

    private let runner: ProcessRunning
    private let redactor: Redactor

    public init(runner: ProcessRunning, redactor: Redactor) {
        self.runner = runner
        self.redactor = redactor
    }

    public func run(
        location: ProjectLocation,
        inventory: ProjectInventory,
        configuration: ApexConfiguration,
        sourceRevision: String?,
        scratchDirectory: URL,
        timeout: TimeInterval
    ) async -> CheckEvidence {
        let started = Date()
        let title = "Swift syntax parse"
        let workingDirectory = redactor.portablePath(location.root.path)
        let limitations = [
            "Syntax parsing only. It does not type-check, resolve modules, link, or prove the project compiles.",
            "A source importing an Apple framework parses here; proving it compiles needs an Apple SDK.",
        ]

        func evidence(
            outcome: CheckOutcome,
            summary: String,
            toolchain: ToolchainIdentity? = nil,
            commands: [CommandRecord] = [],
            files: FileTally? = nil,
            diagnostics: [Diagnostic] = [],
            extraLimitations: [String] = []
        ) -> CheckEvidence {
            CheckEvidence(
                checkID: Self.checkID,
                checkVersion: Self.checkVersion,
                title: title,
                outcome: outcome,
                summary: summary,
                startedAt: started,
                durationSeconds: Date().timeIntervalSince(started),
                workingDirectory: workingDirectory,
                sourceRevision: sourceRevision,
                toolchain: toolchain,
                commands: commands,
                files: files,
                diagnostics: diagnostics,
                limitations: limitations + extraLimitations
            )
        }

        guard let compilerPath = SystemProcessRunner.resolve(executable: "swiftc") else {
            return evidence(
                outcome: .unsupported,
                summary: "No Swift compiler on PATH, so no source could be parsed.",
                extraLimitations: ["Install a Swift toolchain, or run APEX inside the documented container, to enable this check."]
            )
        }

        let toolchain = await identifyToolchain(compilerPath: compilerPath, workingDirectory: location.root.path, timeout: timeout)
        let paths = inventory.absoluteSourcePaths(root: location.root, includeTests: true)

        guard !paths.isEmpty else {
            return evidence(
                outcome: .skipped,
                summary: "No Swift sources were discovered, so there was nothing to parse.",
                toolchain: toolchain,
                files: FileTally()
            )
        }

        guard let arguments = await discoverParseArguments(
            compilerPath: compilerPath,
            scratchDirectory: scratchDirectory,
            timeout: timeout
        ) else {
            return evidence(
                outcome: .unsupported,
                summary: "The installed compiler accepted none of the known syntax-parse invocations.",
                toolchain: toolchain,
                files: FileTally(discovered: paths.count, skipped: paths.count),
                extraLimitations: ["Tried: " + Self.candidateArgumentSets.map { $0.joined(separator: " ") }.joined(separator: ", ")]
            )
        }

        let parallelism = max(1, min(configuration.verification.maximumParallelProcesses, paths.count))
        var outcomes: [FileOutcome] = []
        outcomes.reserveCapacity(paths.count)

        await withTaskGroup(of: FileOutcome.self) { group in
            var next = 0
            func enqueue() {
                guard next < paths.count else { return }
                let path = paths[next]
                next += 1
                group.addTask { [runner, redactor] in
                    await Self.parse(
                        path: path,
                        compilerPath: compilerPath,
                        arguments: arguments,
                        workingDirectory: location.root.path,
                        timeout: timeout,
                        runner: runner,
                        redactor: redactor
                    )
                }
            }
            for _ in 0..<parallelism { enqueue() }
            while let outcome = await group.next() {
                outcomes.append(outcome)
                enqueue()
            }
        }

        outcomes.sort { $0.path < $1.path }
        let failedOutcomes = outcomes.filter { $0.state == .failed }
        let infrastructureOutcomes = outcomes.filter { $0.state == .infrastructure }
        let tally = FileTally(
            discovered: paths.count,
            attempted: outcomes.count - infrastructureOutcomes.count,
            passed: outcomes.filter { $0.state == .passed }.count,
            failed: failedOutcomes.count,
            skipped: infrastructureOutcomes.count
        )
        let diagnostics = outcomes.flatMap(\.diagnostics)
        let commands = outcomes.prefix(1).compactMap(\.command)
            + failedOutcomes.prefix(10).compactMap(\.command)

        if !infrastructureOutcomes.isEmpty, failedOutcomes.isEmpty {
            return evidence(
                outcome: .infrastructureError,
                summary: "\(infrastructureOutcomes.count) of \(paths.count) files could not be handed to the compiler.",
                toolchain: toolchain,
                commands: Array(commands),
                files: tally,
                diagnostics: diagnostics,
                extraLimitations: infrastructureOutcomes.prefix(5).map { "\(redactor.portablePath($0.path)): \($0.note ?? "unknown error")" }
            )
        }
        if !failedOutcomes.isEmpty {
            return evidence(
                outcome: .failed,
                summary: "\(failedOutcomes.count) of \(tally.attempted) Swift files failed to parse.",
                toolchain: toolchain,
                commands: Array(commands),
                files: tally,
                diagnostics: diagnostics
            )
        }
        return evidence(
            outcome: .passed,
            summary: "All \(tally.passed) discovered Swift files parsed with \(toolchain.versionDescription ?? "the installed compiler").",
            toolchain: toolchain,
            commands: Array(commands),
            files: tally,
            diagnostics: diagnostics
        )
    }

    private enum FileState { case passed, failed, infrastructure }

    private struct FileOutcome {
        var path: String
        var state: FileState
        var diagnostics: [Diagnostic]
        var command: CommandRecord?
        var note: String?
    }

    private static func parse(
        path: String,
        compilerPath: String,
        arguments: [String],
        workingDirectory: String,
        timeout: TimeInterval,
        runner: ProcessRunning,
        redactor: Redactor
    ) async -> FileOutcome {
        let invocation = ProcessInvocation(
            executable: compilerPath,
            arguments: arguments + [path],
            workingDirectory: workingDirectory,
            timeout: timeout
        )
        do {
            let result = try await runner.run(invocation)
            let diagnostics = DiagnosticParser.parse(result.combinedOutput, redactor: redactor)
            let command = CommandRecord(result: result, redactor: redactor)
            if result.timedOut {
                return FileOutcome(path: path, state: .infrastructure, diagnostics: diagnostics, command: command, note: "parse timed out")
            }
            return FileOutcome(
                path: path,
                state: result.toolSucceeded ? .passed : .failed,
                diagnostics: diagnostics,
                command: command
            )
        } catch {
            return FileOutcome(path: path, state: .infrastructure, diagnostics: [], command: nil, note: String(describing: error))
        }
    }

    private func identifyToolchain(compilerPath: String, workingDirectory: String, timeout: TimeInterval) async -> ToolchainIdentity {
        var identity = ToolchainIdentity(tool: "swiftc", path: redactor.portablePath(compilerPath))
        guard let result = try? await runner.run(ProcessInvocation(
            executable: compilerPath,
            arguments: ["--version"],
            workingDirectory: workingDirectory,
            timeout: timeout
        )) else { return identity }
        for line in result.combinedOutput.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.lowercased().contains("swift version") { identity.versionDescription = text }
            if text.hasPrefix("Target: ") { identity.targetTriple = String(text.dropFirst("Target: ".count)) }
        }
        return identity
    }

    /// Writes a trivial source and finds which invocation the installed compiler
    /// actually accepts, instead of assuming a flag exists.
    private func discoverParseArguments(compilerPath: String, scratchDirectory: URL, timeout: TimeInterval) async -> [String]? {
        let probeDirectory = scratchDirectory.appendingPathComponent("syntax-probe", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: probeDirectory, withIntermediateDirectories: true)) != nil else {
            return nil
        }
        let probe = probeDirectory.appendingPathComponent("ApexParseProbe.swift")
        guard (try? "enum ApexParseProbe { static let ok = true }\n".write(to: probe, atomically: true, encoding: .utf8)) != nil else {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: probeDirectory) }
        for candidate in Self.candidateArgumentSets {
            guard let result = try? await runner.run(ProcessInvocation(
                executable: compilerPath,
                arguments: candidate + [probe.path],
                workingDirectory: probeDirectory.path,
                timeout: timeout
            )) else { continue }
            if result.toolSucceeded { return candidate }
        }
        return nil
    }
}
