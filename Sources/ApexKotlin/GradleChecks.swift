import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// Gradle-driven verification: an explicitly named compile task, and an
/// explicitly named test task whose results are read from JUnit XML.
///
/// Nothing here has a default task. `compileKotlin` does not exist in every
/// Gradle build, and running every task a build declares would execute
/// arbitrary project code for no stated reason. A task runs because the owner
/// named it and authorized execution.
public struct GradleChecks: Sendable {
    public static let compileCheckID = "kotlin.gradle.compile"
    public static let testCheckID = "kotlin.gradle.test"
    public static let checkVersion = 1

    public static let compileDescriptor = CheckDescriptor(
        id: compileCheckID,
        title: "Gradle Kotlin compilation",
        ecosystem: .kotlin,
        executesProjectCode: true,
        requiredCapabilities: [
            RequiredCapability(id: "gradle", reason: "a Gradle installation runs the task, unless the project's wrapper is authorized"),
            RequiredCapability(id: "java", reason: "Gradle runs on a JVM"),
        ],
        synopsis: "Run the configured Gradle compile task. Executes project code: needs --allow-build and a named task."
    )

    public static let testDescriptor = CheckDescriptor(
        id: testCheckID,
        title: "Gradle Kotlin tests",
        ecosystem: .kotlin,
        executesProjectCode: true,
        requiredCapabilities: [
            RequiredCapability(id: "gradle", reason: "a Gradle installation runs the task, unless the project's wrapper is authorized"),
            RequiredCapability(id: "java", reason: "Gradle runs on a JVM"),
        ],
        synopsis: "Run the configured Gradle test task and read its JUnit XML results. Executes project code: needs --allow-test and a named task."
    )

    public init() {}

    // MARK: Compile

    public func runCompile(context: CheckContext) async -> CheckEvidence {
        let builder = EvidenceBuilder(descriptor: Self.compileDescriptor, checkVersion: Self.checkVersion, context: context)
        guard Self.isGradleComponent(context) else {
            return builder.finish(outcome: .skipped, summary: "No Gradle build was discovered in this scope, so there is no task to run.")
        }
        let tasks = context.configuration.verification.kotlin?.gradleCompileTasks ?? []
        guard !tasks.isEmpty else {
            return builder.finish(
                outcome: .notExecuted,
                summary: "No Gradle compile task is configured, and APEX does not guess one.",
                limitations: [
                    "Set verification.kotlin.gradleCompileTasks to the task names this build actually declares, such as ':app:compileDebugKotlin' or ':compileKotlin'.",
                    "A task name that happens to exist in other projects is not evidence it exists here; APEX reads no task list without evaluating the build.",
                ]
            )
        }
        guard context.authorization(for: Self.compileDescriptor) else {
            return builder.notAuthorized(
                summary: "Running a Gradle task executes the build script, its plugins and any build logic they load, and was not authorized.",
                flag: "--allow-build",
                setting: "verification.allowBuildExecution",
                extra: ["Tasks that would have run: \(tasks.joined(separator: ", "))."]
            )
        }

        let runner: GradleRunner
        switch GradleRunner.resolve(context: context) {
        case .success(let resolved): runner = resolved
        case .failure(let reason): return Self.unavailable(builder: builder, reason: reason)
        }

        let offline = context.configuration.verification.kotlin?.offline ?? true
        let arguments = runner.arguments(tasks: tasks, offline: offline)
        let result: ProcessResult
        do {
            result = try await context.run(runner.executable, arguments, workingDirectory: runner.buildRoot, retainCapture: true)
        } catch {
            return builder.finish(outcome: .infrastructureError, summary: "Could not run Gradle: \(error)", limitations: runner.limitations)
        }

        let command = CommandRecord(result: result, redactor: context.redactor)
        let parsed = GradleOutputParser.parse(result.combinedOutput)
        let diagnostics = KotlinDiagnosticParser.parse(result.combinedOutput, redactor: context.redactor)
        let artifacts = Self.artifacts(from: result, redactor: context.redactor)
        var limitations = runner.limitations + [Self.taskStateSummary(parsed.tasks)]
        limitations.append("A compile task proves the sources it owns compile with the dependencies Gradle resolved. It says nothing about other variants or targets of the same build.")

        if result.timedOut {
            return builder.finish(
                outcome: .inconclusive,
                summary: "Gradle was still running after \(Int(context.timeout))s and was terminated.",
                commands: [command], diagnostics: diagnostics,
                limitations: limitations + ["The build was interrupted, so there is no verdict. Descendant processes Gradle started may still be running."],
                artifacts: artifacts
            )
        }
        guard result.toolSucceeded else {
            let errors = diagnostics.filter { $0.severity == .error }.count
            return builder.finish(
                outcome: .failed,
                summary: "Gradle exited \(result.exitCode) running \(tasks.joined(separator: ", ")) with \(errors) reported error\(errors == 1 ? "" : "s").",
                commands: [command], diagnostics: diagnostics, limitations: limitations, artifacts: artifacts
            )
        }

        let requested = parsed.tasks.filter { record in tasks.contains { record.path.hasSuffix($0) || $0.hasSuffix(record.path) } }
        guard !requested.isEmpty else {
            return builder.finish(
                outcome: .inconclusive,
                summary: "Gradle exited 0 but its output names none of the requested tasks, so it is unknown whether they ran.",
                commands: [command], diagnostics: diagnostics,
                limitations: limitations + ["Task outcomes are read from Gradle's plain console output; a different console mode or a quiet log level hides them."],
                artifacts: artifacts
            )
        }
        guard requested.contains(where: { $0.state.didWork }) else {
            let states = requested.map { "\($0.path) \($0.state.rawValue)" }.joined(separator: ", ")
            return builder.finish(
                outcome: .inconclusive,
                summary: "Gradle exited 0 but no requested task did any work: \(states).",
                commands: [command], diagnostics: diagnostics,
                limitations: limitations + [
                    "UP-TO-DATE, FROM-CACHE, NO-SOURCE and SKIPPED all mean the compiler did not run in this invocation.",
                    "A cached or up-to-date result is not fresh evidence and is never recorded as a compilation.",
                ],
                artifacts: artifacts
            )
        }
        let executedTasks = requested.filter { $0.state.didWork }
        return builder.finish(
            outcome: .passed,
            summary: "Gradle executed \(executedTasks.count) of \(requested.count) requested task\(requested.count == 1 ? "" : "s") via \(runner.description): \(executedTasks.map(\.path).joined(separator: ", ")).",
            commands: [command], diagnostics: diagnostics, limitations: limitations, artifacts: artifacts
        )
    }

    // MARK: Test

    public func runTest(context: CheckContext) async -> CheckEvidence {
        let builder = EvidenceBuilder(descriptor: Self.testDescriptor, checkVersion: Self.checkVersion, context: context)
        let testFileCount = Self.testFileCount(context)

        guard Self.isGradleComponent(context) else {
            return builder.finish(outcome: .skipped, summary: "No Gradle build was discovered in this scope, so there is no test task to run.")
        }
        let tasks = context.configuration.verification.kotlin?.gradleTestTasks ?? []
        guard !tasks.isEmpty else {
            return builder.finish(
                outcome: .notExecuted,
                summary: "No Gradle test task is configured, and APEX does not guess one.",
                testCounts: TestCounts(executed: nil, failed: nil, testFilesDiscovered: testFileCount),
                limitations: [
                    "Set verification.kotlin.gradleTestTasks to the task this build declares, such as ':app:testDebugUnitTest' or ':test'.",
                    "\(testFileCount) files look like test sources, which is not the same as \(testFileCount) tests.",
                ]
            )
        }
        guard context.authorization(for: Self.testDescriptor) else {
            return builder.finish(
                outcome: .notExecuted,
                summary: "Running a Gradle test task executes the build and the tests themselves, and was not authorized.",
                testCounts: TestCounts(executed: nil, failed: nil, testFilesDiscovered: testFileCount),
                limitations: [
                    "Pass --allow-test, or set verification.allowTestExecution, to run it.",
                    "Tasks that would have run: \(tasks.joined(separator: ", ")).",
                    "\(testFileCount) files look like test sources, which is not the same as \(testFileCount) tests.",
                ]
            )
        }

        let runner: GradleRunner
        switch GradleRunner.resolve(context: context) {
        case .success(let resolved): runner = resolved
        case .failure(let reason): return Self.unavailable(builder: builder, reason: reason, testFileCount: testFileCount)
        }

        let offline = context.configuration.verification.kotlin?.offline ?? true
        let arguments = runner.arguments(tasks: tasks, offline: offline)
        let result: ProcessResult
        do {
            result = try await context.run(runner.executable, arguments, workingDirectory: runner.buildRoot, retainCapture: true)
        } catch {
            return builder.finish(outcome: .infrastructureError, summary: "Could not run Gradle: \(error)", limitations: runner.limitations)
        }

        let command = CommandRecord(result: result, redactor: context.redactor)
        let parsed = GradleOutputParser.parse(result.combinedOutput)
        let artifacts = Self.artifacts(from: result, redactor: context.redactor)
        let reports = JUnitResults.collect(
            directories: Self.resultDirectories(context: context, runner: runner),
            runStartedAt: context.runStartedAt,
            redactor: context.redactor
        )
        var counts = reports.counts
        counts.testFilesDiscovered = testFileCount
        var limitations = runner.limitations + [Self.taskStateSummary(parsed.tasks)] + reports.limitations
        limitations.append("Report freshness is established from file modification time against the start of this run: JUnit XML carries no run identifier.")
        let diagnostics = reports.failureDiagnostics

        if result.timedOut {
            return builder.finish(
                outcome: .inconclusive,
                summary: "Gradle was still running after \(Int(context.timeout))s and was terminated; the suite did not complete.",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations + ["Counts above, if any, are partial."],
                artifacts: artifacts
            )
        }

        let requested = parsed.tasks.filter { record in tasks.contains { record.path.hasSuffix($0) || $0.hasSuffix(record.path) } }
        let didWork = requested.contains { $0.state.didWork }

        if !result.toolSucceeded {
            let failedCount = reports.failed ?? 0
            let summary = reports.executed.map { executed in
                "Gradle exited \(result.exitCode); \(failedCount) of \(executed) executed tests failed."
            } ?? "Gradle exited \(result.exitCode) and no usable JUnit XML was produced, so no test count is known."
            return builder.finish(
                outcome: .failed,
                summary: summary,
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }

        guard didWork else {
            let states = requested.isEmpty
                ? "Gradle's output names none of the requested tasks"
                : requested.map { "\($0.path) \($0.state.rawValue)" }.joined(separator: ", ")
            return builder.finish(
                outcome: .inconclusive,
                summary: "Gradle exited 0 but no test task did any work: \(states).",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations + [
                    "UP-TO-DATE, FROM-CACHE, NO-SOURCE and SKIPPED all mean no test was executed in this invocation.",
                    "BUILD SUCCESSFUL is not proof that tests ran.",
                ],
                artifacts: artifacts
            )
        }
        guard !reports.suites.isEmpty else {
            return builder.finish(
                outcome: .inconclusive,
                summary: "The test task executed and Gradle exited 0, but no JUnit XML belonging to this run was found, so the executed test count is unknown.",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations + ["Set verification.kotlin.testResultDirectories if this build writes its results elsewhere."],
                artifacts: artifacts
            )
        }
        guard let executed = reports.executed else {
            return builder.finish(
                outcome: .inconclusive,
                summary: "JUnit XML was read but no suite stated a usable total, so the executed test count is unknown.",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations, artifacts: artifacts
            )
        }
        guard executed > 0 else {
            return builder.finish(
                outcome: .inconclusive,
                summary: "The test task ran and Gradle exited 0, but zero tests were executed across \(reports.suites.count) suite\(reports.suites.count == 1 ? "" : "s").",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations + ["A test task that executes zero tests proves nothing about the project and is never recorded as a passing suite."],
                artifacts: artifacts
            )
        }
        if let failed = reports.failed, failed > 0 {
            return builder.finish(
                outcome: .failed,
                summary: "\(failed) of \(executed) executed tests failed across \(reports.suites.count) suite\(reports.suites.count == 1 ? "" : "s").",
                commands: [command], testCounts: counts, diagnostics: diagnostics,
                limitations: limitations + ["Gradle exited 0 while the reports record failures; the reports decide the outcome."],
                artifacts: artifacts
            )
        }
        return builder.finish(
            outcome: .passed,
            summary: "\(executed) tests executed with no failures across \(reports.suites.count) suite\(reports.suites.count == 1 ? "" : "s"), read from \(reports.filesRead.count) JUnit XML file\(reports.filesRead.count == 1 ? "" : "s") written by this run.",
            commands: [command], testCounts: counts, diagnostics: diagnostics,
            limitations: limitations, artifacts: artifacts
        )
    }

    // MARK: Shared

    static func isGradleComponent(_ context: CheckContext) -> Bool {
        if let component = context.component {
            return component.buildSystems.contains(.gradle)
        }
        return context.inventory.components.contains { $0.buildSystems.contains(.gradle) }
    }

    static func testFileCount(_ context: CheckContext) -> Int {
        guard let componentID = context.component?.id else {
            return context.inventory.testSources.filter { $0.language == .kotlin || $0.language == .java }.count
        }
        return context.inventory.testSources.filter {
            $0.componentID == componentID && ($0.language == .kotlin || $0.language == .java)
        }.count
    }

    static func resultDirectories(context: CheckContext, runner: GradleRunner) -> [URL] {
        if let configured = context.configuration.verification.kotlin?.testResultDirectories, !configured.isEmpty {
            return configured.map { context.location.root.appendingPathComponent($0, isDirectory: true) }
        }
        var directories = [context.workingDirectory.appendingPathComponent("build/test-results", isDirectory: true)]
        let rootResults = runner.buildRoot.appendingPathComponent("build/test-results", isDirectory: true)
        if rootResults.path != directories[0].path { directories.append(rootResults) }
        return directories
    }

    static func taskStateSummary(_ tasks: [GradleTaskRecord]) -> String {
        guard !tasks.isEmpty else {
            return "Gradle's output named no tasks, so no task outcome could be read."
        }
        var counts: [String: Int] = [:]
        for task in tasks { counts[task.state.rawValue, default: 0] += 1 }
        let text = counts.keys.sorted().map { "\($0): \(counts[$0]!)" }.joined(separator: ", ")
        return "Task outcomes read from Gradle's console output — \(text)."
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

    static func unavailable(
        builder: EvidenceBuilder,
        reason: GradleRunner.Unavailable,
        testFileCount: Int? = nil
    ) -> CheckEvidence {
        let counts = testFileCount.map { TestCounts(executed: nil, failed: nil, testFilesDiscovered: $0) }
        switch reason {
        case .noGradle:
            return builder.finish(
                outcome: .unsupported,
                summary: "No Gradle on PATH and no authorized wrapper, so no Gradle task could run.",
                testCounts: counts,
                limitations: [
                    "APEX installs nothing. Install Gradle, or authorize the project's wrapper with verification.kotlin.allowProjectWrapper.",
                    "The Swift container APEX builds in carries no JVM and no Gradle; see Documentation/development/building.md.",
                ]
            )
        case .wrapperNotAuthorized(let path):
            return builder.finish(
                outcome: .notExecuted,
                summary: "The only Gradle available is the project's own wrapper at \(path), which is not authorized.",
                testCounts: counts,
                limitations: [
                    "A wrapper script runs gradle-wrapper.jar, which downloads and executes a Gradle distribution the project names. All of that is project-controlled code.",
                    "Set verification.kotlin.allowProjectWrapper to true for a project you trust, or install Gradle on the host.",
                    "APEX will not download a Gradle distribution for a read-only inspection.",
                ]
            )
        case .wrapperMissing:
            return builder.finish(
                outcome: .unsupported,
                summary: "The project's wrapper was authorized but no executable gradlew was found at the build root.",
                testCounts: counts,
                limitations: ["Check that gradlew exists and is executable, or install Gradle on the host."]
            )
        }
    }
}
