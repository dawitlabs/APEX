import ApexCore
import ApexPerformance
import Foundation

/// Runs benchmark definitions against this host, one iteration at a time.
///
/// Serial by construction. Two workloads measured at once measure each other,
/// and there is no option to do it: the brief for this module is a number
/// somebody can act on, not throughput.
///
/// Authorization is checked here rather than only in the CLI, so there is one
/// place where "a definition exists" becomes "the definition ran". Without it
/// every benchmark is recorded as `not_executed` with the flag named, which is
/// evidence of a run that measured nothing rather than silence.
public struct BenchmarkRunner: Sendable {
    public struct Request: Sendable {
        public var projectRoot: URL
        public var projectName: String
        public var suite: BenchmarkSuite
        public var definitions: [BenchmarkDefinition]
        public var authorized: Bool
        /// Where per-iteration capture files go. Removed as the run proceeds
        /// unless a definition asks for them to be kept.
        public var scratchRoot: URL
        /// Where kept captures are copied to, when a definition asks.
        public var artifactRoot: URL?
        public var redactor: Redactor
        public var environment: EnvironmentIdentity
        public var warmupOverride: Int?
        public var measuredOverride: Int?
        public var timeoutOverride: Int?
        public var runID: String
        public var now: Date

        public init(
            projectRoot: URL,
            projectName: String,
            suite: BenchmarkSuite,
            definitions: [BenchmarkDefinition],
            authorized: Bool,
            scratchRoot: URL,
            artifactRoot: URL? = nil,
            redactor: Redactor,
            environment: EnvironmentIdentity,
            warmupOverride: Int? = nil,
            measuredOverride: Int? = nil,
            timeoutOverride: Int? = nil,
            runID: String = UUID().uuidString,
            now: Date = Date()
        ) {
            self.projectRoot = projectRoot
            self.projectName = projectName
            self.suite = suite
            self.definitions = definitions
            self.authorized = authorized
            self.scratchRoot = scratchRoot
            self.artifactRoot = artifactRoot
            self.redactor = redactor
            self.environment = environment
            self.warmupOverride = warmupOverride
            self.measuredOverride = measuredOverride
            self.timeoutOverride = timeoutOverride
            self.runID = runID
            self.now = now
        }
    }

    public init() {}

    public func run(_ request: Request) -> BenchmarkRun {
        var results: [BenchmarkResult] = []
        var runLimitations: [String] = [
            "Every number here was measured on the machine described in `environment`, under whatever else it was doing at the time. They are measurements under those conditions and are not an upper bound on what this software can do.",
            "Warmup iterations are excluded from every statistic. They are kept in `iterations` so that the exclusion is visible rather than assumed.",
        ]
        if let load = request.environment.loadAverage1m, load > 2 {
            runLimitations.append(String(
                format: "The one-minute load average was %.2f when the run started, so other work on this machine was competing for the CPU.",
                load
            ))
        }

        let budget = Double(request.suite.limits.maximumTotalSeconds)
        let runStarted = BenchmarkSpawner.monotonicSeconds()
        var exhausted = false

        for definition in request.definitions {
            guard request.authorized else {
                results.append(unauthorized(definition))
                continue
            }
            if exhausted {
                results.append(notExecuted(
                    definition,
                    summary: "Not run: the suite's total time budget of \(request.suite.limits.maximumTotalSeconds)s was already spent.",
                    limitation: "Raise limits.maximumTotalSeconds, or select fewer benchmarks, and run it again."
                ))
                continue
            }
            let result = runOne(definition, request: request, runStarted: runStarted, budget: budget, exhausted: &exhausted)
            results.append(result)
        }

        // The run's build configuration is the one its benchmarks declare, when
        // they all declare the same. A caller cannot supply it: `apex` does not
        // build the binary under test, so the definitions are the only thing
        // that states which configuration was measured. Mixed selections stay
        // `unspecified`, because one label cannot describe both.
        var environment = request.environment
        let declared = Set(request.definitions.map(\.buildConfiguration))
        if environment.buildConfiguration == .unspecified, let only = declared.first, declared.count == 1 {
            environment.buildConfiguration = only
        } else if declared.count > 1 {
            runLimitations.append(
                "The selected benchmarks declare more than one build configuration (\(declared.map(\.rawValue).sorted().joined(separator: ", "))), so the run's environment leaves it unspecified and a budget stated for one configuration will not evaluate."
            )
        }

        return BenchmarkRun(
            runID: request.runID,
            generatedAt: request.now,
            projectName: request.projectName,
            projectRoot: request.redactor.portablePath(request.projectRoot.path),
            source: .executedByApex,
            environment: environment,
            results: results,
            limitations: runLimitations
        )
    }

    // MARK: one benchmark

    private func runOne(
        _ definition: BenchmarkDefinition,
        request: Request,
        runStarted: Double,
        budget: Double,
        exhausted: inout Bool
    ) -> BenchmarkResult {
        let warmupCount = min(request.warmupOverride ?? definition.warmupIterations, request.suite.limits.maximumWarmupIterations)
        let measuredCount = min(request.measuredOverride ?? definition.measuredIterations, request.suite.limits.maximumMeasuredIterations)
        let timeout = Double(min(request.timeoutOverride ?? definition.timeoutSeconds, request.suite.limits.maximumTimeoutSeconds))

        guard let executablePath = resolve(definition.executable, projectRoot: request.projectRoot) else {
            return BenchmarkResult(
                benchmarkID: definition.id,
                description: definition.description,
                component: definition.component,
                workload: definition.workloadIdentity,
                outcome: .unsupported,
                summary: "The executable '\(definition.executable)' is not present or not executable here, so nothing was measured.",
                environmentPolicy: definition.environmentPolicy,
                requestedWarmupIterations: warmupCount,
                requestedMeasuredIterations: measuredCount,
                requiredMetrics: definition.requiredMetrics,
                missingRequiredMetrics: definition.requiredMetrics,
                limitations: definition.setupRequirements.isEmpty
                    ? ["Build or install the workload, then run the benchmark again."]
                    : ["This benchmark states setup APEX does not perform: " + definition.setupRequirements.joined(separator: "; ")]
            )
        }
        let workingDirectory = request.projectRoot.appendingPathComponent(definition.workingDirectory, isDirectory: true)
        guard FileManager.default.fileExists(atPath: workingDirectory.path) else {
            return BenchmarkResult(
                benchmarkID: definition.id,
                description: definition.description,
                component: definition.component,
                workload: definition.workloadIdentity,
                outcome: .infrastructureError,
                summary: "The working directory '\(definition.workingDirectory)' does not exist.",
                environmentPolicy: definition.environmentPolicy,
                requestedWarmupIterations: warmupCount,
                requestedMeasuredIterations: measuredCount,
                requiredMetrics: definition.requiredMetrics,
                missingRequiredMetrics: definition.requiredMetrics
            )
        }

        let environment = childEnvironment(for: definition)
        var limitations: [String] = metricLimitations(for: definition, environment: request.environment)
        if definition.environmentPolicy == .inheritAll {
            limitations.append("This benchmark inherits every environment variable of the apex process, so the measurement is not reproducible from its definition alone.")
        }
        if !definition.setupRequirements.isEmpty {
            limitations.append("Setup APEX did not perform and cannot confirm: " + definition.setupRequirements.joined(separator: "; "))
        }
        if warmupCount == 0 {
            limitations.append("No warmup iterations were run, so the first measured iteration includes whatever cold state this machine was in. 'Cold' here means only that: first run after whatever came before, with no cache flushed and no operating-system state changed.")
        }

        var iterations: [BenchmarkIteration] = []
        var completedWarmup = 0
        var completedMeasured = 0
        var failedMeasured = 0
        var command: CommandRecord?

        let plan: [(IterationRole, Int)] = (1...max(warmupCount, 0) + measuredCount).map { index in
            index <= warmupCount ? (.warmup, index) : (.measured, index - warmupCount)
        }.filter { warmupCount > 0 || $0.0 == .measured }

        for (role, index) in plan {
            if BenchmarkSpawner.monotonicSeconds() - runStarted > budget {
                exhausted = true
                iterations.append(BenchmarkIteration(
                    index: index,
                    role: role,
                    outcome: .notExecuted,
                    startedAt: Date(),
                    observations: absentObservations(for: definition, provenance: .notExecuted, detail: "the suite's total time budget was spent"),
                    note: "the suite's total time budget of \(request.suite.limits.maximumTotalSeconds)s was spent"
                ))
                limitations.append("The run stopped after \(request.suite.limits.maximumTotalSeconds)s; iterations after that are recorded as not executed.")
                break
            }

            let scratch = request.scratchRoot
                .appendingPathComponent(definition.id, isDirectory: true)
                .appendingPathComponent("\(role.rawValue)-\(index)", isDirectory: true)
            let startedAt = Date()
            do {
                let outcome = try BenchmarkSpawner.run(
                    executablePath: executablePath,
                    arguments: definition.arguments,
                    workingDirectory: workingDirectory.path,
                    environment: environment,
                    captureDirectory: scratch,
                    timeoutSeconds: timeout
                )
                if command == nil {
                    command = CommandRecord(
                        executable: request.redactor.portablePath(executablePath),
                        arguments: request.redactor.redact(arguments: definition.arguments),
                        exitCode: outcome.exitStatus,
                        timedOut: outcome.timedOut,
                        terminatedBySignal: outcome.signal != nil,
                        durationSeconds: outcome.elapsedSeconds,
                        standardOutputBytes: outcome.standardOutputBytes,
                        standardErrorBytes: outcome.standardErrorBytes
                    )
                }
                let iterationOutcome = classify(outcome, expected: definition.expectedExitStatus)
                iterations.append(BenchmarkIteration(
                    index: index,
                    role: role,
                    outcome: iterationOutcome,
                    exitStatus: outcome.exitStatus,
                    signal: outcome.signal,
                    startedAt: startedAt,
                    observations: observations(for: definition, from: outcome, environment: request.environment, iterationOutcome: iterationOutcome),
                    note: note(for: iterationOutcome, outcome: outcome, expected: definition.expectedExitStatus, timeout: timeout)
                ))
                if iterationOutcome.isSuccess {
                    if role == .warmup { completedWarmup += 1 } else { completedMeasured += 1 }
                } else if role == .measured {
                    failedMeasured += 1
                }
                if outcome.standardOutputBytes + outcome.standardErrorBytes > request.suite.limits.maximumCapturedBytesPerIteration {
                    limitations.append("Iteration \(role.rawValue) \(index) wrote \(outcome.standardOutputBytes + outcome.standardErrorBytes) bytes, above the suite's per-iteration output limit; the capture was discarded and only its size is recorded.")
                }
            } catch {
                iterations.append(BenchmarkIteration(
                    index: index,
                    role: role,
                    outcome: .startFailed,
                    startedAt: startedAt,
                    observations: absentObservations(for: definition, provenance: .unavailable, detail: "the process did not start"),
                    note: "\(error)"
                ))
                if role == .measured { failedMeasured += 1 }
            }
            if definition.cleanup == .removeScratch {
                try? FileManager.default.removeItem(at: scratch)
            }
        }

        var artifacts: [ArtifactReference] = []
        if definition.cleanup == .keepScratch, let artifactRoot = request.artifactRoot {
            artifacts = retainCaptures(
                from: request.scratchRoot.appendingPathComponent(definition.id, isDirectory: true),
                to: artifactRoot.appendingPathComponent(definition.id, isDirectory: true),
                limit: request.suite.limits.maximumCapturedBytesPerIteration,
                redactor: request.redactor
            )
        }

        var result = BenchmarkResult(
            benchmarkID: definition.id,
            description: definition.description,
            component: definition.component,
            workload: definition.workloadIdentity,
            outcome: .failed,
            summary: "",
            command: command,
            environmentPolicy: definition.environmentPolicy,
            requestedWarmupIterations: warmupCount,
            requestedMeasuredIterations: measuredCount,
            completedWarmupIterations: completedWarmup,
            completedMeasuredIterations: completedMeasured,
            failedMeasuredIterations: failedMeasured,
            iterations: iterations,
            requiredMetrics: definition.requiredMetrics,
            limitations: limitations,
            artifacts: artifacts
        )
        result.statistics = result.recomputedStatistics()
        result.missingRequiredMetrics = definition.requiredMetrics.filter { metricID in
            (result.statistics(for: metricID)?.sampleCount ?? 0) == 0
        }
        result.outcome = outcome(
            completedMeasured: completedMeasured,
            requestedMeasured: measuredCount,
            missingRequired: result.missingRequiredMetrics
        )
        result.summary = summary(for: result)
        return result
    }

    // MARK: outcomes

    private func classify(_ outcome: SpawnOutcome, expected: Int32) -> IterationOutcome {
        if outcome.timedOut { return .timedOut }
        if let signal = outcome.signal, signal != 0 { return .terminatedBySignal }
        if let status = outcome.exitStatus { return status == expected ? .completed : .unexpectedExitStatus }
        return .startFailed
    }

    private func note(for iterationOutcome: IterationOutcome, outcome: SpawnOutcome, expected: Int32, timeout: Double) -> String? {
        switch iterationOutcome {
        case .completed: return nil
        case .unexpectedExitStatus:
            return "exited \(outcome.exitStatus.map(String.init) ?? "unknown"), expected \(expected)"
        case .terminatedBySignal:
            return "terminated by signal \(outcome.signal.map(String.init) ?? "unknown")"
        case .timedOut:
            return "still running after \(Int(timeout))s; its process group was signalled"
        case .startFailed, .notExecuted:
            return nil
        }
    }

    private func outcome(completedMeasured: Int, requestedMeasured: Int, missingRequired: [String]) -> BenchmarkOutcome {
        if completedMeasured == 0 { return .failed }
        if completedMeasured < requestedMeasured || !missingRequired.isEmpty { return .partiallyMeasured }
        return .measured
    }

    private func summary(for result: BenchmarkResult) -> String {
        switch result.outcome {
        case .measured, .partiallyMeasured:
            let elapsed = result.statistics(for: MetricCatalogue.elapsedWallClock.id)
            let median = elapsed?.median.map { PerformanceComparator.format($0, unit: .seconds) } ?? "no wall-clock sample"
            var text = "\(result.completedMeasuredIterations) of \(result.requestedMeasuredIterations) measured iterations completed after \(result.completedWarmupIterations) warmup; median elapsed \(median)."
            if result.failedMeasuredIterations > 0 {
                text += " \(result.failedMeasuredIterations) measured iteration(s) failed and are in the evidence."
            }
            if !result.missingRequiredMetrics.isEmpty {
                text += " Required metrics with no usable sample: \(result.missingRequiredMetrics.joined(separator: ", "))."
            }
            return text
        case .failed:
            return "No measured iteration completed as expected out of \(result.requestedMeasuredIterations), so this benchmark measured nothing."
        case .notExecuted:
            return result.summary.isEmpty ? "Not executed." : result.summary
        case .unsupported, .infrastructureError:
            return result.summary
        }
    }

    // MARK: observations

    private func descriptors(for definition: BenchmarkDefinition) -> [MetricDescriptor] {
        definition.metricIDs.compactMap { MetricCatalogue.descriptor($0) }
    }

    private func metricLimitations(for definition: BenchmarkDefinition, environment: EnvironmentIdentity) -> [String] {
        var limitations: [String] = []
        for descriptor in descriptors(for: definition) where !descriptor.isSupported(onOperatingSystem: environment.operatingSystem) {
            limitations.append("\(descriptor.id) cannot be produced on \(environment.operatingSystem); it is recorded as unsupported with no value, not as zero.")
        }
        return limitations
    }

    private func absentObservations(
        for definition: BenchmarkDefinition,
        provenance: MeasurementProvenance,
        detail: String
    ) -> [MetricObservation] {
        descriptors(for: definition).map {
            MetricObservation.absent(descriptor: $0, provenance: provenance, detail: detail)
        }
    }

    private func observations(
        for definition: BenchmarkDefinition,
        from outcome: SpawnOutcome,
        environment: EnvironmentIdentity,
        iterationOutcome: IterationOutcome
    ) -> [MetricObservation] {
        descriptors(for: definition).map { descriptor in
            guard descriptor.isSupported(onOperatingSystem: environment.operatingSystem) else {
                return .absent(
                    descriptor: descriptor,
                    provenance: .unsupported,
                    detail: "\(descriptor.method.rawValue) is not available on \(environment.operatingSystem)"
                )
            }
            if descriptor.method == .wait4Rusage, !outcome.resourceAccountingAvailable {
                return .absent(descriptor: descriptor, provenance: .unavailable, detail: "the kernel reported no resource accounting for this child")
            }
            switch descriptor.id {
            case MetricCatalogue.elapsedWallClock.id:
                return MetricObservation(descriptor: descriptor, value: outcome.elapsedSeconds)
            case MetricCatalogue.userCPUTime.id:
                return MetricObservation(descriptor: descriptor, value: outcome.userCPUSeconds)
            case MetricCatalogue.systemCPUTime.id:
                return MetricObservation(descriptor: descriptor, value: outcome.systemCPUSeconds)
            case MetricCatalogue.totalCPUTime.id:
                return MetricObservation(
                    descriptor: descriptor,
                    value: outcome.userCPUSeconds + outcome.systemCPUSeconds,
                    provenance: .derived
                )
            case MetricCatalogue.maximumResidentSetSize.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.maximumResidentSetBytes))
            case MetricCatalogue.minorPageFaults.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.minorPageFaults))
            case MetricCatalogue.majorPageFaults.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.majorPageFaults))
            case MetricCatalogue.voluntaryContextSwitches.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.voluntaryContextSwitches))
            case MetricCatalogue.involuntaryContextSwitches.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.involuntaryContextSwitches))
            case MetricCatalogue.blockInputOperations.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.blockInputOperations))
            case MetricCatalogue.blockOutputOperations.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.blockOutputOperations))
            case MetricCatalogue.standardOutputBytes.id:
                return MetricObservation(descriptor: descriptor, value: Double(outcome.standardOutputBytes))
            default:
                return .absent(
                    descriptor: descriptor,
                    provenance: .unsupported,
                    detail: "this build has no collector for \(descriptor.id)"
                )
            }
        }
    }

    // MARK: process environment

    /// What the child inherits. `PATH` is always present, because resolving a
    /// bare executable name without it is not possible and a benchmark that
    /// silently cannot find its own tools is worse than one that says so.
    func childEnvironment(for definition: BenchmarkDefinition) -> [String: String] {
        let process = ProcessInfo.processInfo.environment
        switch definition.environmentPolicy {
        case .inheritAll:
            return process
        case .inheritMinimal:
            var environment: [String: String] = [:]
            for key in BenchmarkEnvironmentPolicy.minimalKeys {
                if let value = process[key] { environment[key] = value }
            }
            return environment
        case .explicit:
            var environment = definition.environment ?? [:]
            if environment["PATH"] == nil, let path = process["PATH"] { environment["PATH"] = path }
            return environment
        }
    }

    /// A path inside the project, or a bare name on `PATH`. An absolute path is
    /// refused at validation, so there is nothing to resolve here.
    func resolve(_ executable: String, projectRoot: URL) -> String? {
        if executable.contains("/") {
            let candidate = projectRoot.appendingPathComponent(executable).standardizedFileURL.path
            guard candidate.hasPrefix(projectRoot.standardizedFileURL.path) else { return nil }
            return FileManager.default.isExecutableFile(atPath: candidate) ? candidate : nil
        }
        return SystemProcessRunner.resolve(executable: executable)
    }

    // MARK: artifacts

    private func retainCaptures(from source: URL, to destination: URL, limit: Int, redactor: Redactor) -> [ArtifactReference] {
        guard let contents = try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) else {
            return []
        }
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var artifacts: [ArtifactReference] = []
        for directory in contents.sorted(by: { $0.path < $1.path }) {
            for name in ["iteration.out.log", "iteration.err.log"] {
                let file = directory.appendingPathComponent(name)
                guard let handle = FileHandle(forReadingAtPath: file.path) else { continue }
                defer { try? handle.close() }
                let data = (try? handle.read(upToCount: limit)) ?? Data()
                guard !data.isEmpty else { continue }
                let target = destination.appendingPathComponent("\(directory.lastPathComponent).\(name)")
                guard (try? data.write(to: target, options: .atomic)) != nil else { continue }
                artifacts.append(ArtifactReference(
                    kind: "benchmark-capture",
                    path: redactor.portablePath(target.path),
                    byteCount: data.count
                ))
            }
        }
        return artifacts
    }

    // MARK: refusals

    private func unauthorized(_ definition: BenchmarkDefinition) -> BenchmarkResult {
        notExecuted(
            definition,
            summary: "Not run: benchmarking '\(definition.id)' executes '\(definition.executable)', which needs explicit authorization.",
            limitation: "Pass --allow-benchmark-execution to run it. A benchmark definition in a repository is executable intent, and its presence is not consent to run it."
        )
    }

    private func notExecuted(_ definition: BenchmarkDefinition, summary: String, limitation: String) -> BenchmarkResult {
        let warmupCount = definition.warmupIterations
        let measuredCount = definition.measuredIterations
        return BenchmarkResult(
            benchmarkID: definition.id,
            description: definition.description,
            component: definition.component,
            workload: definition.workloadIdentity,
            outcome: .notExecuted,
            summary: summary,
            environmentPolicy: definition.environmentPolicy,
            requestedWarmupIterations: warmupCount,
            requestedMeasuredIterations: measuredCount,
            iterations: [],
            statistics: [],
            requiredMetrics: definition.requiredMetrics,
            missingRequiredMetrics: definition.requiredMetrics,
            limitations: [limitation]
        )
    }
}
