import ApexCore
import ApexDiscovery
import ApexKotlin
import ApexVerification
import Foundation
import Testing

@Suite("Kotlin adapter: wrapper inspection")
struct GradleWrapperCheckTests {
    private func context(
        fixture: String,
        componentID: String = "gradle:."
    ) throws -> (CheckContext, TemporaryDirectory) {
        let temporary = try TemporaryDirectory()
        let root = try Repository.copyFixture(fixture, into: temporary)
        let configuration = ApexConfiguration.makeDefault(projectName: fixture)
        let location = try ProjectLocation(path: root.path)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let component = inventory.component(id: componentID)
        return (try makeContext(temporary, root: root, configuration: configuration, component: component, runner: RecordingRunner()), temporary)
    }

    /// This is the one Kotlin check that can genuinely pass on a host with no
    /// JVM at all, because it reads files and executes nothing.
    @Test("A well-formed wrapper passes without executing anything")
    func wrapperPasses() async throws {
        let (context, _) = try context(fixture: "KotlinOnlyProject")
        let runner = try #require(context.runner as? RecordingRunner)
        let evidence = GradleWrapperCheck().run(context: context)
        #expect(evidence.outcome == .passed)
        #expect(runner.count == 0, "wrapper inspection must not run a process")
        #expect(evidence.commands.isEmpty)
        #expect(evidence.ecosystem == "kotlin")
    }

    @Test("A wrapper with no checksum passes with the gap recorded as a limitation")
    func missingChecksumIsALimitation() async throws {
        let temporary = try TemporaryDirectory()
        let root = try Repository.copyFixture("KotlinOnlyProject", into: temporary)
        let properties = root.appendingPathComponent("gradle/wrapper/gradle-wrapper.properties")
        let text = try String(contentsOf: properties, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("distributionSha256Sum") }
            .joined(separator: "\n")
        try text.write(to: properties, atomically: true, encoding: .utf8)

        let configuration = ApexConfiguration.makeDefault(projectName: "KotlinOnlyProject")
        let location = try ProjectLocation(path: root.path)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let context = try makeContext(
            temporary,
            root: root,
            configuration: configuration,
            component: inventory.component(id: "gradle:."),
            runner: RecordingRunner()
        )
        let evidence = GradleWrapperCheck().run(context: context)
        #expect(evidence.outcome == .passed)
        #expect(evidence.diagnostics.contains { $0.severity == .warning && $0.message.contains("distributionSha256Sum") })
    }

    @Test("A wrapper declaring a plain-http distribution fails")
    func insecureDistributionFails() async throws {
        let temporary = try TemporaryDirectory()
        let root = try Repository.copyFixture("KotlinOnlyProject", into: temporary)
        let properties = root.appendingPathComponent("gradle/wrapper/gradle-wrapper.properties")
        try """
        distributionUrl=http\\://example.invalid/gradle-8.14-bin.zip
        """.write(to: properties, atomically: true, encoding: .utf8)

        let configuration = ApexConfiguration.makeDefault(projectName: "KotlinOnlyProject")
        let location = try ProjectLocation(path: root.path)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let context = try makeContext(
            temporary,
            root: root,
            configuration: configuration,
            component: inventory.component(id: "gradle:."),
            runner: RecordingRunner()
        )
        let evidence = GradleWrapperCheck().run(context: context)
        #expect(evidence.outcome == .failed)
        #expect(evidence.errorDiagnostics.isEmpty == false)
    }

    @Test("A project with no Gradle component skips the check rather than passing it")
    func skipsWithoutGradle() async throws {
        let temporary = try TemporaryDirectory()
        try temporary.write("// swift-tools-version:6.1", to: "Package.swift")
        let context = try makeContext(temporary, runner: RecordingRunner())
        let evidence = GradleWrapperCheck().run(context: context)
        #expect(evidence.outcome == .skipped)
        #expect(evidence.outcome != .passed)
    }
}

@Suite("Kotlin adapter: standalone compilation")
struct KotlinCompileCheckTests {
    private func context(
        _ temporary: TemporaryDirectory,
        sources: [String],
        capabilities: [Capability],
        runner: ProcessRunning
    ) throws -> CheckContext {
        var configuration = ApexConfiguration.makeDefault(projectName: "KotlinSources")
        configuration.verification.kotlin = ApexConfiguration.KotlinPolicy(standaloneSources: sources)
        return try makeContext(
            temporary,
            configuration: configuration,
            runner: runner,
            environment: emptyEnvironment(capabilities: capabilities)
        )
    }

    private func capability(_ identifier: String, _ state: CapabilityState, path: String? = nil) -> Capability {
        Capability(id: identifier, name: identifier, state: state, path: path ?? "/usr/bin/\(identifier)")
    }

    @Test("Without kotlinc the check is unsupported and names the blocker precisely")
    func unsupportedWithoutKotlinc() async throws {
        let temporary = try TemporaryDirectory()
        try temporary.write("fun a() = 1\n", to: "A.kt")
        let runner = RecordingRunner()
        let context = try context(
            temporary,
            sources: ["A.kt"],
            capabilities: [capability("kotlinc", .missing, path: nil), capability("java", .missing, path: nil)],
            runner: runner
        )
        let evidence = await KotlinCompileCheck().run(context: context)
        #expect(evidence.outcome == .unsupported)
        #expect(evidence.outcome != .skipped, "a missing toolchain is a stated gap, not a non-applicable check")
        #expect(runner.count == 0)
        #expect(evidence.limitations.contains { $0.contains("kotlinc") })
        #expect(evidence.summary.contains("kotlinc"))
    }

    @Test("Without a JVM the check is unsupported even when kotlinc is on PATH")
    func unsupportedWithoutJava() async throws {
        let temporary = try TemporaryDirectory()
        try temporary.write("fun a() = 1\n", to: "A.kt")
        let context = try context(
            temporary,
            sources: ["A.kt"],
            capabilities: [capability("kotlinc", .available), capability("java", .missing, path: nil)],
            runner: RecordingRunner()
        )
        let evidence = await KotlinCompileCheck().run(context: context)
        #expect(evidence.outcome == .unsupported)
        #expect(evidence.limitations.contains { $0.lowercased().contains("jvm") || $0.contains("java") })
    }

    /// Round 12, found by mounting a real kotlinc into the container for the
    /// first time: `kotlin.` was allowlisted whole, so every Kotlin test file
    /// in existence was handed to a compiler that cannot resolve `kotlin.test`,
    /// and `kotlin.compile` reported FAIL — four unresolved-reference errors
    /// against `Fixtures/KotlinOnlyProject`, a project with no defect in it.
    /// `kotlinx.coroutines` was allowlisted outright and does not resolve
    /// either. Both are now verified by compilation rather than assumed.
    @Test("A test file importing kotlin.test is skipped with its reason, never compiled and failed")
    func kotlinTestIsNotOnTheDefaultClasspath() async throws {
        let temporary = try TemporaryDirectory()
        try temporary.write(
            "import kotlin.test.Test\nimport kotlin.test.assertEquals\nclass T { @Test fun a() { assertEquals(1, 1) } }\n",
            to: "T.kt"
        )
        try temporary.write("import kotlinx.coroutines.runBlocking\nfun c() = runBlocking { }\n", to: "C.kt")
        try temporary.write("import kotlin.math.sqrt\nfun a(): Double = sqrt(4.0)\n", to: "A.kt")
        let runner = RecordingRunner()
        let context = try makeContext(
            temporary,
            configuration: .makeDefault(projectName: "KotlinSources"),
            runner: runner,
            environment: emptyEnvironment(capabilities: [
                capability("kotlinc", .available),
                capability("java", .available),
            ])
        )
        _ = await KotlinCompileCheck().run(context: context)

        let compiled = runner.invocations
            .filter { $0.arguments.contains("-nowarn") }
            .flatMap(\.arguments)
        #expect(compiled.contains { $0.hasSuffix("A.kt") }, "a stdlib-only source is still compiled")
        #expect(
            compiled.contains { $0.hasSuffix("T.kt") } == false,
            "kotlin.test ships as an artifact only a build resolves, so handing the file to kotlinc manufactures a defect"
        )
        #expect(
            compiled.contains { $0.hasSuffix("C.kt") } == false,
            "kotlinx.coroutines is not on kotlinc's default classpath either"
        )
    }

    /// Fails before the fix that made this check read the environment report:
    /// the old code resolved kotlinc from PATH, so on a host with a Kotlin
    /// toolchain the two tests above passed for the wrong reason, and on a host
    /// with one installed at a different path the wrong compiler ran.
    @Test("The compiler the environment report resolved is the one invoked")
    func usesTheResolvedCompilerPath() async throws {
        let temporary = try TemporaryDirectory()
        try temporary.write("fun a() = 1\n", to: "A.kt")
        let kotlinc = temporary.url.appendingPathComponent("fake-toolchain/kotlinc").path
        let runner = RecordingRunner(exitCode: 0)
        let context = try context(
            temporary,
            sources: ["A.kt"],
            capabilities: [
                capability("kotlinc", .available, path: kotlinc),
                capability("java", .available, path: "/usr/bin/java"),
            ],
            runner: runner
        )
        let evidence = await KotlinCompileCheck().run(context: context)
        #expect(evidence.outcome != .unsupported, "the report says a compiler is available")
        let compile = try #require(runner.invocations.last)
        #expect(compile.executable == kotlinc, "the check must run the compiler the report resolved, not one found on PATH")
    }

    @Test("A compiler diagnostic is parsed into a located finding")
    func parsesDiagnostics() throws {
        let redactor = Redactor(projectRoot: "/tmp/project", homeDirectory: nil)
        let diagnostics = KotlinDiagnosticParser.parse("""
        warning: unused variable
        /tmp/project/src/A.kt:4:17: error: type mismatch: inferred type is String but Int was expected
        /tmp/project/src/A.kt:9:5: warning: variable is never used
        i: compilation finished
        """, redactor: redactor)
        #expect(diagnostics.count == 3, "two located lines and one unlocated warning")
        let error = try #require(diagnostics.first { $0.severity == .error })
        #expect(error.file == "<project>/src/A.kt")
        #expect(error.line == 4)
        #expect(error.column == 17)
        #expect(error.message.contains("type mismatch"))
    }

    /// Real kotlinc, where the host has one. Skipped, never silently passed.
    @Suite("Real Kotlin toolchain", .serialized, .enabled(if: kotlinToolchainAvailable))
    struct RealKotlinTests {
        private func compile(_ fixtureFile: String) async throws -> CheckEvidence {
            let temporary = try TemporaryDirectory()
            let source = Repository.fixtures.appendingPathComponent("KotlinSources/\(fixtureFile)")
            try FileManager.default.copyItem(at: source, to: temporary.url.appendingPathComponent(fixtureFile))
            var configuration = ApexConfiguration.makeDefault(projectName: "KotlinSources")
            configuration.verification.kotlin = ApexConfiguration.KotlinPolicy(standaloneSources: [fixtureFile])
            let probe = EnvironmentProbe()
            let environment = await probe.run(workingDirectory: temporary.url.path)
            let context = try makeContext(
                temporary,
                configuration: configuration,
                runner: SystemProcessRunner(),
                timeout: 600,
                environment: environment
            )
            return await KotlinCompileCheck().run(context: context)
        }

        @Test("Valid Kotlin compiles, and the compiler that compiled it is recorded")
        func validCompiles() async throws {
            let evidence = try await compile("Valid.kt")
            #expect(evidence.outcome == .passed)
            #expect(evidence.toolchain?.versionDescription?.isEmpty == false)
        }

        @Test("A Kotlin parse error fails with the real diagnostic")
        func syntaxInvalidFails() async throws {
            let evidence = try await compile("SyntaxInvalid.kt")
            #expect(evidence.outcome == .failed)
            #expect(evidence.errorDiagnostics.isEmpty == false)
        }

        @Test("A Kotlin type error fails, which parsing alone would not catch")
        func typeInvalidFails() async throws {
            let evidence = try await compile("TypeInvalid.kt")
            #expect(evidence.outcome == .failed)
            #expect(evidence.errorDiagnostics.isEmpty == false)
        }

        @Test("An unresolved dependency is skipped with its reason, not reported as a source defect")
        func missingDependencyIsNotADefect() async throws {
            let temporary = try TemporaryDirectory()
            let source = Repository.fixtures.appendingPathComponent("KotlinSources/MissingDependency.kt")
            try FileManager.default.copyItem(at: source, to: temporary.url.appendingPathComponent("MissingDependency.kt"))
            let configuration = ApexConfiguration.makeDefault(projectName: "KotlinSources")
            let environment = await EnvironmentProbe().run(workingDirectory: temporary.url.path)
            let context = try makeContext(
                temporary,
                configuration: configuration,
                runner: SystemProcessRunner(),
                timeout: 600,
                environment: environment
            )
            let evidence = await KotlinCompileCheck().run(context: context)
            #expect(evidence.outcome != .failed, "a dependency APEX cannot resolve is not a defect in the source")
            #expect(evidence.limitations.contains { $0.contains("okhttp3") || $0.contains("import") })
        }
    }
}

@Suite("Kotlin adapter: Gradle tasks")
struct GradleChecksTests {
    private func kotlinContext(
        _ temporary: TemporaryDirectory,
        policy: ApexConfiguration.KotlinPolicy,
        authorization: ExecutionAuthorization = .none,
        runner: ProcessRunning,
        capabilities: [Capability] = [Capability(id: "gradle", name: "Gradle", state: .available, path: "/usr/bin/gradle")]
    ) throws -> (CheckContext, URL) {
        let root = try Repository.copyFixture("KotlinOnlyProject", into: temporary)
        var configuration = ApexConfiguration.makeDefault(projectName: "KotlinOnlyProject")
        configuration.verification.kotlin = policy
        let location = try ProjectLocation(path: root.path)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let context = try makeContext(
            temporary,
            root: root,
            configuration: configuration,
            component: inventory.component(id: "gradle:."),
            runner: runner,
            authorization: authorization,
            timeout: 120,
            environment: emptyEnvironment(capabilities: capabilities)
        )
        return (context, root)
    }

    @Test("With no task configured the check does not run and does not guess a task name")
    func refusesToGuessTaskNames() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner()
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(),
            authorization: ExecutionAuthorization(build: true),
            runner: runner
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.outcome == .notExecuted)
        #expect(runner.count == 0)
        #expect(evidence.limitations.contains { $0.contains("gradleCompileTasks") })
        #expect(evidence.limitations.contains { $0.contains("compileKotlin") }, "the refusal to assume must be stated")
    }

    @Test("An unauthorized Gradle task is not executed and the task it would have run is named")
    func needsAuthorization() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner()
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleCompileTasks: ["compileKotlin"]),
            runner: runner
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.outcome == .notExecuted)
        #expect(runner.count == 0, "nothing may run before authorization")
        #expect(evidence.summary.contains("compileKotlin"))
        #expect(evidence.limitations.contains { $0.contains("--allow-build") })
    }

    @Test("The project's own wrapper is refused unless it is explicitly authorized")
    func wrapperNeedsItsOwnOptIn() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner()
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleCompileTasks: ["compileKotlin"]),
            authorization: ExecutionAuthorization(build: true),
            runner: runner,
            capabilities: []
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.outcome != .passed)
        #expect(runner.count == 0, "a project-controlled wrapper script must not be executed")
        #expect(evidence.limitations.contains { $0.contains("allowProjectWrapper") })
    }

    @Test("BUILD SUCCESSFUL with no task executed is inconclusive, never a pass")
    func buildSuccessfulIsNotProofOfWork() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(standardOutput: """
        > Task :compileKotlin UP-TO-DATE

        BUILD SUCCESSFUL in 412ms
        1 actionable task: 1 up-to-date
        """)
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleCompileTasks: ["compileKotlin"]),
            authorization: ExecutionAuthorization(build: true),
            runner: runner
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.outcome == .inconclusive)
        #expect(evidence.outcome != .passed)
        #expect(runner.count == 1)
        #expect(evidence.limitations.contains { $0.contains("UP-TO-DATE") || $0.contains("up to date") })
    }

    @Test("A task reported NO-SOURCE did no work")
    func noSourceIsNotWork() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(standardOutput: """
        > Task :compileKotlin NO-SOURCE

        BUILD SUCCESSFUL in 300ms
        """)
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleCompileTasks: ["compileKotlin"]),
            authorization: ExecutionAuthorization(build: true),
            runner: runner
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.outcome == .inconclusive)
    }

    @Test("A task that genuinely executed passes")
    func executedTaskPasses() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(standardOutput: """
        > Task :compileKotlin

        BUILD SUCCESSFUL in 4s
        2 actionable tasks: 2 executed
        """)
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleCompileTasks: ["compileKotlin"]),
            authorization: ExecutionAuthorization(build: true),
            runner: runner
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.outcome == .passed)
    }

    @Test("A Gradle failure is reported as failed with the task named")
    func failedTaskFails() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(exitCode: 1, standardOutput: """
        > Task :compileKotlin FAILED

        FAILURE: Build failed with an exception.
        """)
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleCompileTasks: ["compileKotlin"]),
            authorization: ExecutionAuthorization(build: true),
            runner: runner
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.outcome == .failed)
        #expect(evidence.commands.first?.exitCode == 1)
    }

    @Test("A test task that exits 0 with no fresh report is inconclusive")
    func testWithoutReportsIsInconclusive() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(standardOutput: """
        > Task :test

        BUILD SUCCESSFUL in 6s
        """)
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleTestTasks: ["test"]),
            authorization: ExecutionAuthorization(test: true),
            runner: runner
        )
        let evidence = await GradleChecks().runTest(context: context)
        #expect(evidence.outcome == .inconclusive)
        #expect(evidence.testCounts?.executed == nil, "no report means unknown, not zero")
    }

    @Test("A test task that exits 0 while its report records failures is failed")
    func reportFailuresBeatAZeroExit() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(standardOutput: """
        > Task :test

        BUILD SUCCESSFUL in 6s
        """)
        var policy = ApexConfiguration.KotlinPolicy(gradleTestTasks: ["test"])
        policy.testResultDirectories = ["build/test-results/test"]
        let (context, root) = try kotlinContext(
            temporary,
            policy: policy,
            authorization: ExecutionAuthorization(test: true),
            runner: runner
        )
        let results = root.appendingPathComponent("build/test-results/test", isDirectory: true)
        try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: Repository.fixtures.appendingPathComponent("JUnitReports/failing-suite.xml"),
            to: results.appendingPathComponent("failing-suite.xml")
        )
        let evidence = await GradleChecks().runTest(context: context)
        #expect(evidence.outcome == .failed)
        #expect(evidence.testCounts?.executed == 4)
        #expect(evidence.testCounts?.failed == 2)
        #expect(evidence.commands.first?.exitCode == 0)
    }

    @Test("A test task whose report says zero tests ran is never a pass")
    func zeroTestsIsNotAPass() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(standardOutput: "> Task :test\n\nBUILD SUCCESSFUL in 2s\n")
        var policy = ApexConfiguration.KotlinPolicy(gradleTestTasks: ["test"])
        policy.testResultDirectories = ["build/test-results/test"]
        let (context, root) = try kotlinContext(
            temporary,
            policy: policy,
            authorization: ExecutionAuthorization(test: true),
            runner: runner
        )
        let results = root.appendingPathComponent("build/test-results/test", isDirectory: true)
        try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: Repository.fixtures.appendingPathComponent("JUnitReports/zero-tests-suite.xml"),
            to: results.appendingPathComponent("zero.xml")
        )
        let evidence = await GradleChecks().runTest(context: context)
        #expect(evidence.outcome == .inconclusive)
        #expect(evidence.outcome != .passed)
        #expect(evidence.testCounts?.executed == 0)
    }

    @Test("Gradle's own limitations are recorded, including that the runner is not a sandbox")
    func recordsHonestLimitations() async throws {
        let temporary = try TemporaryDirectory()
        let runner = RecordingRunner(standardOutput: "> Task :compileKotlin\n\nBUILD SUCCESSFUL in 4s\n")
        let (context, _) = try kotlinContext(
            temporary,
            policy: ApexConfiguration.KotlinPolicy(gradleCompileTasks: ["compileKotlin"]),
            authorization: ExecutionAuthorization(build: true),
            runner: runner
        )
        let evidence = await GradleChecks().runCompile(context: context)
        #expect(evidence.limitations.contains { $0.contains("not a sandbox") })
        #expect(evidence.limitations.contains { $0.contains("--no-daemon") })
        #expect(evidence.limitations.contains { $0.contains("offline") })
        let invocation = try #require(runner.invocations.first)
        #expect(invocation.arguments.contains("--no-daemon"))
        #expect(invocation.arguments.contains("--offline"))
        #expect(invocation.arguments.contains("compileKotlin"))
    }
}

@Suite("Gradle output parsing")
struct GradleOutputParserTests {
    @Test("Every task state Gradle prints is told apart, and only 'executed' did work")
    func parsesTaskStates() {
        let (tasks, succeeded, failed) = GradleOutputParser.parse("""
        > Task :a
        > Task :b UP-TO-DATE
        > Task :c FROM-CACHE
        > Task :d NO-SOURCE
        > Task :e SKIPPED
        > Task :f FAILED

        BUILD SUCCESSFUL in 1s
        """)
        #expect(tasks.count == 6)
        #expect(tasks.first(where: { $0.path == ":a" })?.state == .executed)
        #expect(tasks.first(where: { $0.path == ":b" })?.state == .upToDate)
        #expect(tasks.first(where: { $0.path == ":c" })?.state == .fromCache)
        #expect(tasks.first(where: { $0.path == ":d" })?.state == .noSource)
        #expect(tasks.first(where: { $0.path == ":e" })?.state == .skipped)
        #expect(tasks.first(where: { $0.path == ":f" })?.state == .failed)
        #expect(tasks.filter(\.state.didWork).map(\.path) == [":a"])
        #expect(succeeded == true)
        #expect(failed == false)
    }

    @Test("A build failure is recognised even when tasks printed nothing")
    func parsesFailure() {
        let (_, succeeded, failed) = GradleOutputParser.parse("FAILURE: Build failed with an exception.\nBUILD FAILED in 2s")
        #expect(failed)
        #expect(succeeded != true)
    }

    @Test("Output with no build verdict leaves success unknown rather than false")
    func unknownVerdict() {
        let (_, succeeded, failed) = GradleOutputParser.parse("Starting a Gradle Daemon\n")
        #expect(succeeded == nil)
        #expect(failed == false)
    }
}
