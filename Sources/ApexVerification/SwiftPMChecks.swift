import ApexCore
import ApexDiscovery
import Foundation

/// Verification operations that execute code the inspected project controls:
/// its manifest, its build and its tests.
///
/// Each one is refused unless explicitly authorized, because a Package.swift,
/// a build plugin or a test can run arbitrary commands. APEX runs them as
/// ordinary child processes; that is not a sandbox and is never described as one.
public struct SwiftPMChecks: Sendable {
    public static let manifestCheckID = "swiftpm.manifest"
    public static let buildCheckID = "swiftpm.build"
    public static let testCheckID = "swiftpm.test"
    public static let checkVersion = 1

    private let runner: ProcessRunning
    private let redactor: Redactor

    public init(runner: ProcessRunning, redactor: Redactor) {
        self.runner = runner
        self.redactor = redactor
    }

    public struct Context: Sendable {
        public var location: ProjectLocation
        public var inventory: ProjectInventory
        public var configuration: ApexConfiguration
        public var sourceRevision: String?
        public var scratchDirectory: URL
        public var captureDirectory: URL?
        public var timeout: TimeInterval

        public init(
            location: ProjectLocation,
            inventory: ProjectInventory,
            configuration: ApexConfiguration,
            sourceRevision: String?,
            scratchDirectory: URL,
            captureDirectory: URL? = nil,
            timeout: TimeInterval
        ) {
            self.location = location
            self.inventory = inventory
            self.configuration = configuration
            self.sourceRevision = sourceRevision
            self.scratchDirectory = scratchDirectory
            self.captureDirectory = captureDirectory
            self.timeout = timeout
        }
    }

    // MARK: Manifest

    public func runManifest(context: Context, authorized: Bool) async -> CheckEvidence {
        let builder = Builder(
            checkID: Self.manifestCheckID,
            title: "Swift package manifest evaluation",
            context: context,
            redactor: redactor
        )
        guard context.inventory.detectedKinds.contains(.swiftPackage) else {
            return builder.finish(outcome: .skipped, summary: "No Package.swift was discovered, so there is no manifest to evaluate.")
        }
        guard authorized else {
            return builder.finish(
                outcome: .notExecuted,
                summary: "Evaluating Package.swift runs project-controlled code and was not authorized.",
                limitations: ["Pass --allow-manifest, or set verification.allowManifestExecution, to evaluate the manifest."]
            )
        }
        guard let swift = SystemProcessRunner.resolve(executable: "swift") else {
            return builder.finish(outcome: .unsupported, summary: "No Swift driver on PATH, so the manifest could not be evaluated.")
        }

        let result: ProcessResult
        do {
            result = try await invoke(swift, ["package", "dump-package"], context: context)
        } catch {
            return builder.finish(outcome: .infrastructureError, summary: "Could not run 'swift package dump-package': \(error)")
        }
        let command = CommandRecord(result: result, redactor: redactor)
        guard result.toolSucceeded else {
            return builder.finish(
                outcome: .failed,
                summary: "'swift package dump-package' exited \(result.exitCode); the manifest could not be evaluated.",
                commands: [command],
                diagnostics: DiagnosticParser.parse(result.combinedOutput, redactor: redactor)
            )
        }
        guard let targets = Self.parseDumpedPackage(result.standardOutput.text) else {
            return builder.finish(
                outcome: .inconclusive,
                summary: "The manifest was evaluated but its JSON could not be read, so declared targets are unknown.",
                commands: [command],
                limitations: ["'swift package dump-package' produced output APEX could not decode."]
            )
        }
        let targetList = targets.targets.isEmpty ? "none" : targets.targets.joined(separator: ", ")
        let testTargetList = targets.testTargets.isEmpty ? "none" : targets.testTargets.joined(separator: ", ")
        return builder.finish(
            outcome: .passed,
            summary: "Manifest declares \(targets.targets.count) \(targets.targets.count == 1 ? "target" : "targets") (\(targetList)) and \(targets.testTargets.count) \(targets.testTargets.count == 1 ? "test target" : "test targets") (\(testTargetList)).",
            commands: [command],
            limitations: ["These target names are declared in the manifest, not proven to build."]
        )
    }

    struct DumpedPackage: Decodable {
        struct Target: Decodable {
            let name: String
            let type: String
        }
        struct Platform: Decodable {
            let platformName: String
            let version: String?
        }
        struct Dependency: Decodable {
            struct SourceControl: Decodable {
                struct Identity: Decodable { let identity: String? }
                let identity: String?
            }
            let sourceControl: [SourceControl]?
            let fileSystem: [SourceControl]?
        }
        let targets: [Target]
        let platforms: [Platform]?
        let dependencies: [Dependency]?
    }

    static func parseDumpedPackage(_ json: String) -> DeclaredTargets? {
        guard let data = json.data(using: .utf8),
              let dumped = try? JSONDecoder().decode(DumpedPackage.self, from: data) else { return nil }
        let testTargets = dumped.targets.filter { $0.type.lowercased() == "test" }.map(\.name).sorted()
        let regularTargets = dumped.targets.filter { $0.type.lowercased() != "test" }.map(\.name).sorted()
        let platforms = (dumped.platforms ?? []).map { platform in
            platform.version.map { "\(platform.platformName) \($0)" } ?? platform.platformName
        }.sorted()
        let dependencies = (dumped.dependencies ?? []).flatMap { dependency in
            ((dependency.sourceControl ?? []) + (dependency.fileSystem ?? [])).compactMap(\.identity)
        }.sorted()
        return DeclaredTargets(
            basis: .observed,
            targets: regularTargets,
            testTargets: testTargets,
            platforms: platforms,
            dependencies: dependencies
        )
    }

    // MARK: Build

    public func runBuild(context: Context, authorized: Bool) async -> CheckEvidence {
        let builder = Builder(
            checkID: Self.buildCheckID,
            title: "Swift package build",
            context: context,
            redactor: redactor
        )
        guard context.inventory.detectedKinds.contains(.swiftPackage) else {
            return builder.finish(outcome: .skipped, summary: "No Package.swift was discovered, so there is nothing for SwiftPM to build.")
        }
        guard authorized else {
            return builder.finish(
                outcome: .notExecuted,
                summary: "Building runs project-controlled code (manifest, plugins, build tools) and was not authorized.",
                limitations: ["Pass --allow-build, or set verification.allowBuildExecution, to run the build."]
            )
        }
        guard let swift = SystemProcessRunner.resolve(executable: "swift") else {
            return builder.finish(outcome: .unsupported, summary: "No Swift driver on PATH, so the package could not be built.")
        }

        let result: ProcessResult
        do {
            result = try await invoke(swift, Self.buildArguments(context: context), context: context, retainCapture: true)
        } catch {
            return builder.finish(outcome: .infrastructureError, summary: "Could not run 'swift build': \(error)")
        }
        let command = CommandRecord(result: result, redactor: redactor)
        let diagnostics = DiagnosticParser.parse(result.combinedOutput, redactor: redactor)
        let artifacts = Self.artifacts(from: result, redactor: redactor)

        if result.timedOut {
            return builder.finish(
                outcome: .inconclusive,
                summary: "'swift build' was still running after \(Int(context.timeout))s and was terminated.",
                commands: [command], diagnostics: diagnostics,
                limitations: ["The build was interrupted, so no verdict about the project is available."],
                artifacts: artifacts
            )
        }
        guard result.toolSucceeded else {
            let errorCount = diagnostics.filter { $0.severity == .error }.count
            return builder.finish(
                outcome: .failed,
                summary: "'swift build' exited \(result.exitCode) with \(errorCount) compiler errors.",
                commands: [command], diagnostics: diagnostics,
                limitations: ["A failing build on this host may mean the package does not support \(EnvironmentProbe.currentOperatingSystem); read the diagnostics before treating it as a project defect."],
                artifacts: artifacts
            )
        }
        return builder.finish(
            outcome: .passed,
            summary: "'swift build' completed for the default configuration on \(EnvironmentProbe.currentOperatingSystem).",
            commands: [command], diagnostics: diagnostics,
            limitations: ["Proves only that targets reachable on this host compile and link. It says nothing about Apple-platform-only targets."],
            artifacts: artifacts
        )
    }

    static func buildArguments(context: Context) -> [String] {
        [
            "build",
            "--scratch-path", context.scratchDirectory.appendingPathComponent("swiftpm", isDirectory: true).path,
            "--jobs", String(context.configuration.verification.maximumParallelProcesses),
        ]
    }

    // MARK: Test

    public func runTest(context: Context, authorized: Bool) async -> CheckEvidence {
        let builder = Builder(
            checkID: Self.testCheckID,
            title: "Swift package tests",
            context: context,
            redactor: redactor
        )
        let testFileCount = context.inventory.testSources.count

        guard context.inventory.detectedKinds.contains(.swiftPackage) else {
            return builder.finish(outcome: .skipped, summary: "No Package.swift was discovered, so SwiftPM cannot run tests.")
        }
        guard authorized else {
            return builder.finish(
                outcome: .notExecuted,
                summary: "Running tests executes project-controlled code and was not authorized.",
                testCounts: TestCounts(executed: nil, failed: nil, testFilesDiscovered: testFileCount),
                limitations: ["Pass --allow-test, or set verification.allowTestExecution, to run the suite.",
                              "\(testFileCount) files look like test sources, which is not the same as \(testFileCount) tests."]
            )
        }
        guard let swift = SystemProcessRunner.resolve(executable: "swift") else {
            return builder.finish(outcome: .unsupported, summary: "No Swift driver on PATH, so the tests could not be run.")
        }

        let result: ProcessResult
        do {
            result = try await invoke(swift, Self.testArguments(context: context), context: context, retainCapture: true)
        } catch {
            return builder.finish(outcome: .infrastructureError, summary: "Could not run 'swift test': \(error)")
        }

        let command = CommandRecord(result: result, redactor: redactor)
        let artifacts = Self.artifacts(from: result, redactor: redactor)
        let parse = TestOutputParser.parse(result.combinedOutput)
        var counts = parse.counts
        counts.testFilesDiscovered = testFileCount
        var limitations = parse.limitations
        limitations.append("Test counts are read from the runner's text output; the parser understands the XCTest and Swift Testing formats shipped with the toolchain in use.")
        let diagnostics = parse.failures.map(redactor.redact)

        if result.timedOut {
            limitations.append("The suite was interrupted by APEX's timeout, so any counts above are partial.")
            return builder.finish(
                outcome: .inconclusive,
                summary: "'swift test' was still running after \(Int(context.timeout))s and was terminated; the suite did not complete.",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }
        if result.standardOutput.truncated || result.standardError.truncated {
            limitations.append("The runner's output exceeded the capture limit, so parsed counts may be incomplete.")
        }

        if !result.toolSucceeded {
            return builder.finish(
                outcome: .failed,
                summary: Self.failureSummary(result: result, parse: parse),
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }

        // The command exited 0. That is tool success, not verification success.
        guard let executed = parse.totalExecuted else {
            return builder.finish(
                outcome: .inconclusive,
                summary: "'swift test' exited 0 but its output was not recognized, so the executed test count is unknown.",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }
        guard executed > 0 else {
            limitations.append("A test command that executes zero tests proves nothing about the project and is never recorded as a passing suite.")
            return builder.finish(
                outcome: .inconclusive,
                summary: "'swift test' exited 0 but executed zero tests across \(parse.frameworks.map(\.framework).joined(separator: " and ")).",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }
        if let failed = parse.totalFailed, failed > 0 {
            limitations.append("The runner exited 0 while reporting \(failed) failed tests; the reported failures decide the outcome.")
            return builder.finish(
                outcome: .failed,
                summary: "\(failed) of \(executed) executed tests failed.",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }
        return builder.finish(
            outcome: .passed,
            summary: "\(executed) tests executed with no failures (" + parse.frameworks.map { "\($0.framework): \($0.executed.map(String.init) ?? "unknown")" }.joined(separator: ", ") + ").",
            commands: [command], testCounts: counts, diagnostics: diagnostics,
            limitations: limitations, artifacts: artifacts
        )
    }

    static func testArguments(context: Context) -> [String] {
        [
            "test",
            "--scratch-path", context.scratchDirectory.appendingPathComponent("swiftpm", isDirectory: true).path,
            "--jobs", String(context.configuration.verification.maximumParallelProcesses),
        ]
    }

    static func failureSummary(result: ProcessResult, parse: TestRunParse) -> String {
        if let executed = parse.totalExecuted, executed > 0 {
            let failed = parse.totalFailed ?? 0
            return "'swift test' exited \(result.exitCode); \(failed) of \(executed) executed tests failed."
        }
        return "'swift test' exited \(result.exitCode) before any test result could be read; the suite did not run."
    }

    // MARK: Shared

    private func invoke(_ executable: String, _ arguments: [String], context: Context, retainCapture: Bool = false) async throws -> ProcessResult {
        try await runner.run(ProcessInvocation(
            executable: executable,
            arguments: arguments,
            workingDirectory: context.location.root.path,
            timeout: context.timeout,
            retainCaptureDirectory: retainCapture ? context.captureDirectory : nil
        ))
    }

    static func artifacts(from result: ProcessResult, redactor: Redactor) -> [ArtifactReference] {
        [
            result.standardOutput.fileURL.map {
                ArtifactReference(kind: "stdout", path: redactor.portablePath($0.path), byteCount: result.standardOutput.totalBytes)
            },
            result.standardError.fileURL.map {
                ArtifactReference(kind: "stderr", path: redactor.portablePath($0.path), byteCount: result.standardError.totalBytes)
            },
        ].compactMap { $0 }
    }

    /// Assembles evidence so every exit path records the same shared fields.
    private struct Builder {
        let checkID: String
        let title: String
        let context: Context
        let redactor: Redactor
        let started = Date()

        func finish(
            outcome: CheckOutcome,
            summary: String,
            commands: [CommandRecord] = [],
            testCounts: TestCounts? = nil,
            diagnostics: [Diagnostic] = [],
            limitations: [String] = [],
            artifacts: [ArtifactReference] = []
        ) -> CheckEvidence {
            CheckEvidence(
                checkID: checkID,
                checkVersion: SwiftPMChecks.checkVersion,
                title: title,
                outcome: outcome,
                summary: summary,
                startedAt: started,
                durationSeconds: Date().timeIntervalSince(started),
                workingDirectory: redactor.portablePath(context.location.root.path),
                sourceRevision: context.sourceRevision,
                toolchain: nil,
                commands: commands,
                files: nil,
                testCounts: testCounts,
                diagnostics: diagnostics,
                limitations: limitations,
                artifacts: artifacts
            )
        }
    }
}
