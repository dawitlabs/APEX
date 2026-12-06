import ApexBenchmark
import ApexCore
import ApexPerformance
import ApexReporting
import Foundation
import Testing
#if canImport(Glibc)
import Glibc
#endif

/// Real processes, spawned and reaped, with the kernel's own accounting read
/// back. Nothing here is faked: the point of the suite is that the numbers come
/// from `wait4`, and a stub would prove the opposite.
@Suite("Benchmark execution", .serialized)
struct BenchmarkExecutionTests {
    private func request(
        root: URL,
        definitions: [BenchmarkDefinition],
        authorized: Bool = true,
        scratch: URL,
        artifactRoot: URL? = nil,
        limits: BenchmarkLimits = .default,
        environment: EnvironmentIdentity? = nil,
        warmupOverride: Int? = nil,
        measuredOverride: Int? = nil,
        timeoutOverride: Int? = nil
    ) -> BenchmarkRunner.Request {
        BenchmarkRunner.Request(
            projectRoot: root,
            projectName: "Fixture",
            suite: BenchmarkSuite(limits: limits, benchmarks: definitions),
            definitions: definitions,
            authorized: authorized,
            scratchRoot: scratch,
            artifactRoot: artifactRoot,
            redactor: Redactor(projectRoot: root.path, homeDirectory: nil),
            environment: environment ?? HostEnvironment.capture(
                buildConfiguration: .debug,
                sourceRevision: nil,
                toolchain: nil
            ),
            warmupOverride: warmupOverride,
            measuredOverride: measuredOverride,
            timeoutOverride: timeoutOverride
        )
    }

    private func definition(
        id: String = "probe",
        executable: String,
        arguments: [String] = [],
        warmup: Int = 0,
        measured: Int = 3,
        expectedExitStatus: Int32 = 0,
        timeoutSeconds: Int = 60,
        required: [String] = [MetricCatalogue.elapsedWallClock.id],
        optional: [String] = MetricCatalogue.defaultMetricIDs,
        environmentPolicy: BenchmarkEnvironmentPolicy = .inheritMinimal,
        cleanup: BenchmarkCleanupPolicy = .removeScratch
    ) -> BenchmarkDefinition {
        BenchmarkDefinition(
            id: id,
            description: "a probe",
            executable: executable,
            arguments: arguments,
            environmentPolicy: environmentPolicy,
            warmupIterations: warmup,
            measuredIterations: measured,
            timeoutSeconds: timeoutSeconds,
            expectedExitStatus: expectedExitStatus,
            requiredMetrics: required,
            optionalMetrics: optional,
            buildConfiguration: .debug,
            cleanup: cleanup
        )
    }

    @Test("A real process is spawned, reaped, and its wall-clock time measured")
    func realInvocation() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", measured: 3)],
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        #expect(result.outcome == .measured)
        #expect(result.completedMeasuredIterations == 3)
        #expect(result.failedMeasuredIterations == 0)
        let elapsed = try #require(result.statistics(for: MetricCatalogue.elapsedWallClock.id))
        #expect(elapsed.sampleCount == 3)
        let median = try #require(elapsed.median)
        #expect(median > 0)
        #expect(run.exitCode == .success)
        #expect(run.source == .executedByApex)
    }

    @Test("A workload that waits for a child it spawned is measured, not timed out")
    func workloadThatWaitsForItsOwnChild() throws {
        // The negative control for the signal state APEX hands a workload. A
        // mask or disposition inherited from APEX crosses exec, and with
        // SIGCHLD inherited blocked this script never sees its child finish:
        // the iteration ran to the watchdog and was reported as a timeout,
        // which looks exactly like a slow workload. Four seconds is far above
        // what the script needs and far below the ten-second timeout, so a
        // regression here fails as a timeout rather than as flake.
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let script = directory.url.appendingPathComponent("waits.sh")
        try """
        #!/bin/sh
        sleep 0.2 &
        wait "$!"
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: script.path
        )

        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(
                executable: "./waits.sh", measured: 2, timeoutSeconds: 10
            )],
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        #expect(result.outcome == .measured)
        #expect(result.completedMeasuredIterations == 2)
        #expect(result.failedMeasuredIterations == 0)
        for iteration in result.iterations {
            #expect(iteration.outcome != .timedOut, "the workload waited for its own child and was killed")
        }
        let elapsed = try #require(result.statistics(for: MetricCatalogue.elapsedWallClock.id))
        let median = try #require(elapsed.median)
        #expect(median < 4.0, "measured \(median)s; a timeout would be near 10s")
    }

    @Test("The kernel's resource accounting is read back for the process it belongs to")
    func resourceAccounting() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", measured: 3)],
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        let iteration = try #require(result.measuredIterations.first)

        let user = try #require(iteration.observation(MetricCatalogue.userCPUTime.id))
        #expect(user.provenance == .observed)
        #expect(user.method == .wait4Rusage)
        #expect(user.scope == .targetProcessTree)
        #expect(user.value != nil)

        let total = try #require(iteration.observation(MetricCatalogue.totalCPUTime.id))
        #expect(total.provenance == .derived)

        let memory = try #require(iteration.observation(MetricCatalogue.maximumResidentSetSize.id))
        #expect(memory.unit == .bytes)
        #expect(memory.scope == .targetProcessTreePeak)
        let bytes = try #require(memory.value)
        #expect(bytes > 0, "ru_maxrss was zero, which no real process produces")

        for metricID in [
            MetricCatalogue.minorPageFaults.id,
            MetricCatalogue.voluntaryContextSwitches.id,
            MetricCatalogue.blockInputOperations.id,
        ] {
            let observation = try #require(iteration.observation(metricID))
            #expect(observation.provenance == .observed)
        }
    }

    @Test("Warmup iterations are kept in the evidence and excluded from every statistic")
    func warmupExcluded() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", warmup: 2, measured: 3)],
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        #expect(result.iterations.count == 5)
        #expect(result.iterations.filter { $0.role == .warmup }.count == 2)
        #expect(result.completedWarmupIterations == 2)
        let elapsed = try #require(result.statistics(for: MetricCatalogue.elapsedWallClock.id))
        #expect(elapsed.sampleCount == 3, "a warmup sample reached the summary")
    }

    @Test("A failing iteration is recorded rather than dropped, and no statistic hides it")
    func failedIterationsRecorded() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "false", measured: 3)],
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        #expect(result.outcome == .failed)
        #expect(result.failedMeasuredIterations == 3)
        #expect(result.completedMeasuredIterations == 0)
        #expect(result.iterations.count == 3)
        #expect(result.iterations.allSatisfy { $0.outcome == .unexpectedExitStatus })
        #expect(result.iterations.allSatisfy { $0.exitStatus == 1 })
        #expect(result.missingRequiredMetrics.contains(MetricCatalogue.elapsedWallClock.id) == false,
                "a failed iteration still measures elapsed time")
        #expect(run.exitCode == .verificationFailed)
    }

    @Test("A non-zero exit status the definition expects is a success")
    func expectedNonZeroExit() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "false", measured: 2, expectedExitStatus: 1)],
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        #expect(result.outcome == .measured)
        #expect(result.completedMeasuredIterations == 2)
    }

    @Test("An iteration past its timeout has its process group signalled and is recorded as timed out")
    func timeout() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let started = Date()
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "sleep", arguments: ["30"], measured: 1, timeoutSeconds: 1)],
            scratch: scratch
        ))
        let elapsed = Date().timeIntervalSince(started)
        let result = try #require(run.results.first)
        #expect(result.outcome == .failed)
        let iteration = try #require(result.iterations.first)
        #expect(iteration.outcome == .timedOut)
        #expect(elapsed < 25, "the watchdog did not terminate a process that outlived its timeout")
    }

    @Test("Without authorization nothing runs, and the evidence says which flag is missing")
    func authorizationRequired() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", measured: 3)],
            authorized: false,
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        #expect(result.outcome == .notExecuted)
        #expect(result.iterations.isEmpty, "an unauthorized benchmark executed something")
        #expect(result.statistics.isEmpty)
        #expect(result.missingRequiredMetrics == result.requiredMetrics)
        #expect(result.limitations.contains { $0.contains("--allow-benchmark-execution") })
        #expect(run.exitCode == .verificationFailed)
        // Nothing was written into the scratch directory, which is the only
        // place an iteration leaves a trace.
        let contents = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
        #expect(contents.isEmpty)
    }

    @Test("A missing executable is unsupported, with no measurement invented")
    func missingExecutable() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "apex-no-such-binary", measured: 2)],
            scratch: scratch
        ))
        let result = try #require(run.results.first)
        #expect(result.outcome == .unsupported)
        #expect(result.iterations.isEmpty)
        #expect(result.missingRequiredMetrics == result.requiredMetrics)
    }

    @Test("An executable outside the project root is not resolved")
    func escapingExecutable() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "../../../usr/bin/true", measured: 1)],
            scratch: scratch
        ))
        #expect(run.results.first?.outcome == .unsupported)
    }

    @Test("A metric this host cannot produce is unsupported with no value, not zero")
    func unsupportedMetric() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        // The environment claims another operating system, which is exactly
        // the condition the rusage metrics declare they need Linux for.
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(
                executable: "true",
                measured: 2,
                required: [MetricCatalogue.elapsedWallClock.id],
                optional: [MetricCatalogue.userCPUTime.id]
            )],
            scratch: scratch,
            environment: PerformanceFixtures.environment(operatingSystem: "Haiku")
        ))
        let result = try #require(run.results.first)
        let iteration = try #require(result.measuredIterations.first)
        let cpu = try #require(iteration.observation(MetricCatalogue.userCPUTime.id))
        #expect(cpu.provenance == .unsupported)
        #expect(cpu.value == nil)
        let statistics = try #require(result.statistics(for: MetricCatalogue.userCPUTime.id))
        #expect(statistics.sampleCount == 0)
        #expect(statistics.absentSampleCounts["unsupported"] == 2)
        #expect(result.limitations.contains { $0.contains("recorded as unsupported with no value, not as zero") })
    }

    @Test("A required metric with no usable sample makes the result partial, not measured")
    func missingRequiredMetric() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(
                executable: "true",
                measured: 2,
                required: [MetricCatalogue.elapsedWallClock.id, MetricCatalogue.userCPUTime.id],
                optional: []
            )],
            scratch: scratch,
            environment: PerformanceFixtures.environment(operatingSystem: "Haiku")
        ))
        let result = try #require(run.results.first)
        #expect(result.outcome == .partiallyMeasured)
        #expect(result.missingRequiredMetrics == [MetricCatalogue.userCPUTime.id])
    }

    @Test("The suite's limits cap an override rather than letting it through")
    func limitsCapOverrides() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", measured: 3)],
            scratch: scratch,
            limits: BenchmarkLimits(maximumWarmupIterations: 1, maximumMeasuredIterations: 2),
            warmupOverride: 50,
            measuredOverride: 500
        ))
        let result = try #require(run.results.first)
        #expect(result.requestedMeasuredIterations == 2)
        #expect(result.requestedWarmupIterations == 1)
        #expect(result.iterations.count == 3)
    }

    @Test("The total time budget stops the run and records what did not execute")
    func totalTimeBudget() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(id: "a", executable: "sleep", arguments: ["2"], measured: 3, timeoutSeconds: 30),
                          definition(id: "b", executable: "true", measured: 2)],
            scratch: scratch,
            limits: BenchmarkLimits(maximumTotalSeconds: 1)
        ))
        #expect(run.results.count == 2)
        #expect(run.results[1].outcome == .notExecuted)
        #expect(run.results[1].limitations.contains { $0.contains("maximumTotalSeconds") })
    }

    @Test("inherit_minimal does not pass the parent's other variables to the child")
    func environmentIsolation() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let artifacts = try directory.makeDirectory("artifacts")
        setenv("APEX_BENCHMARK_LEAK_PROBE", "leaked", 1)
        defer { unsetenv("APEX_BENCHMARK_LEAK_PROBE") }

        func captured(policy: BenchmarkEnvironmentPolicy) throws -> String {
            let run = BenchmarkRunner().run(request(
                root: directory.url,
                definitions: [definition(
                    id: "env-\(policy.rawValue)",
                    executable: "env",
                    measured: 1,
                    environmentPolicy: policy,
                    cleanup: .keepScratch
                )],
                scratch: scratch,
                artifactRoot: artifacts
            ))
            let artifact = try #require(run.results.first?.artifacts.first)
            let path = artifact.path.replacingOccurrences(of: "<project>", with: directory.url.path)
            return try String(contentsOfFile: path, encoding: .utf8)
        }

        let minimal = try captured(policy: .inheritMinimal)
        #expect(minimal.contains("PATH="))
        #expect(!minimal.contains("APEX_BENCHMARK_LEAK_PROBE"))

        let everything = try captured(policy: .inheritAll)
        #expect(everything.contains("APEX_BENCHMARK_LEAK_PROBE"))
    }

    @Test("A credential-shaped argument is redacted in the recorded command")
    func argumentRedaction() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", arguments: ["--api-token=hunter2"], measured: 1)],
            scratch: scratch
        ))
        let command = try #require(run.results.first?.command)
        #expect(command.arguments == ["--api-token=<redacted>"])
        #expect(!command.arguments.joined().contains("hunter2"))
    }

    @Test("Statistics are recomputed from the iterations, so an edited summary does not survive")
    func statisticsAreRecomputed() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        var run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", measured: 3)],
            scratch: scratch
        ))
        run.results[0].statistics = [MetricStatistics(
            metricID: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds,
            method: .monotonicClock,
            scope: .targetProcess,
            sampleCount: 999,
            median: 0
        )]
        let recomputed = run.results[0].recomputedStatistics()
        #expect(recomputed.first { $0.metricID == MetricCatalogue.elapsedWallClock.id }?.sampleCount == 3)
    }

    @Test("Rendering the same stored record twice produces identical output")
    func deterministicRendering() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        let run = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", measured: 2)],
            scratch: scratch
        ))
        let renderer = BenchmarkRenderer(style: .init(color: false, verbose: true))
        #expect(renderer.terminal(run) == renderer.terminal(run))
        #expect(renderer.markdown(run) == renderer.markdown(run))
        let firstJSON = try renderer.render(run, as: .json)
        let secondJSON = try renderer.render(run, as: .json)
        #expect(firstJSON == secondJSON)
    }

    @Test("Scratch output is removed as the run proceeds unless the definition keeps it")
    func scratchCleanup() throws {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        _ = BenchmarkRunner().run(request(
            root: directory.url,
            definitions: [definition(executable: "true", measured: 2)],
            scratch: scratch
        ))
        let remaining = FileManager.default.enumerator(atPath: scratch.path)?
            .compactMap { $0 as? String }
            .filter { $0.hasSuffix(".log") } ?? []
        #expect(remaining.isEmpty)
    }

    @Test("The environment APEX records names the machine and admits what it could not read")
    func environmentCapture() throws {
        let environment = HostEnvironment.capture(buildConfiguration: .release, sourceRevision: "abc", toolchain: nil)
        #expect(environment.operatingSystem == "Linux")
        #expect(environment.architecture.isEmpty == false)
        #expect(environment.logicalCPUCount ?? 0 > 0)
        #expect(environment.buildConfiguration == .release)
        #expect(environment.sourceRevision == "abc")
        #expect(environment.measurementTool.contains("wait4"))
        // No hostname, user or environment variable is captured anywhere.
        let encoded = String(decoding: try ApexJSON.encoder().encode(environment), as: UTF8.self)
        #expect(!encoded.contains(ProcessInfo.processInfo.hostName))
    }
}

@Suite("Run environment identity", .serialized)
struct RunEnvironmentTests {
    private func run(definitions: [BenchmarkDefinition]) throws -> BenchmarkRun {
        let directory = try TemporaryDirectory()
        let scratch = try directory.makeDirectory("scratch")
        return BenchmarkRunner().run(BenchmarkRunner.Request(
            projectRoot: directory.url,
            projectName: "Fixture",
            suite: BenchmarkSuite(benchmarks: definitions),
            definitions: definitions,
            authorized: true,
            scratchRoot: scratch,
            redactor: Redactor(projectRoot: directory.url.path, homeDirectory: nil),
            environment: HostEnvironment.capture(buildConfiguration: .unspecified, sourceRevision: nil, toolchain: nil)
        ))
    }

    private func definition(id: String, configuration: BuildConfigurationIdentity) -> BenchmarkDefinition {
        BenchmarkDefinition(
            id: id,
            description: "a probe",
            executable: "true",
            warmupIterations: 0,
            measuredIterations: 1,
            buildConfiguration: configuration
        )
    }

    @Test("A run takes the build configuration its benchmarks declare")
    func singleConfiguration() throws {
        let run = try run(definitions: [definition(id: "a", configuration: .release)])
        #expect(run.environment.buildConfiguration == .release)
    }

    @Test("A mixed selection leaves it unspecified and says a budget will not evaluate")
    func mixedConfigurations() throws {
        let run = try run(definitions: [
            definition(id: "a", configuration: .release),
            definition(id: "b", configuration: .debug),
        ])
        #expect(run.environment.buildConfiguration == .unspecified)
        #expect(run.limitations.contains { $0.contains("more than one build configuration") })

        let budget = PerformanceBudget(
            id: "b", benchmark: "a", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 100,
            requiredEnvironment: BudgetEnvironmentRequirement(buildConfiguration: .release)
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run)
        #expect(report.evaluations[0].outcome == .environmentMismatch)
    }
}
