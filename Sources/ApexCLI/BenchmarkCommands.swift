import ApexBenchmark
import ApexCore
import ApexDiscovery
import ApexPerformance
import ApexReporting
import ApexVerification
import Foundation

extension Commands {
    struct BenchmarkOptions {
        var format: ReportFormat
        var output: String?
        var benchmarks: [String]
        var allowExecution: Bool
        var warmup: Int?
        var iterations: Int?
        var timeout: Int?
        var save: Bool
        var runPath: String?
        var baselinePath: String?
        var currentPath: String?
        var filePath: String?
        var tool: String?
        var statistic: StatisticKind?
        var toleranceFraction: Double?
        var force: Bool
        var showMetrics: Bool
        /// Enforce only the budgets the owner declared portable.
        var sharedOnly: Bool
    }

    // MARK: list

    func benchmarkList(path: String, options: BenchmarkOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        if options.showMetrics {
            if json {
                terminal.writeData(try ApexJSON.string(MetricCatalogue.all))
            } else {
                terminal.write("Metric catalogue (\(MetricCatalogue.all.count))")
                for descriptor in MetricCatalogue.all {
                    terminal.write("  \(descriptor.id)")
                    terminal.write("    \(descriptor.title)")
                    terminal.write("    unit \(descriptor.unit.rawValue) · method \(descriptor.method.rawValue) · scope \(descriptor.scope.rawValue) · \(descriptor.preference.rawValue)")
                    terminal.write("    supported on: \(descriptor.supportedOperatingSystems.isEmpty ? "every environment APEX runs in" : descriptor.supportedOperatingSystems.joined(separator: ", "))")
                    for limitation in descriptor.limitations {
                        terminal.write("    - \(limitation)")
                    }
                }
            }
            return .success
        }

        guard let suite = try BenchmarkSuite.load(projectRoot: location.root) else {
            terminal.failure("no benchmark suite at \(BenchmarkSuite.defaultRelativePath)")
            terminal.writeError("Write one, then run 'apex benchmark list'. The format is documented in Documentation/performance/benchmark-configuration.md.")
            return .usageError
        }
        if json {
            terminal.writeData(try ApexJSON.string(suite))
            return .success
        }
        terminal.write("Benchmark suite — \(BenchmarkSuite.defaultRelativePath) (schema \(suite.schemaVersion))")
        terminal.write("  limits: \(suite.limits.maximumMeasuredIterations) measured iterations, \(suite.limits.maximumWarmupIterations) warmup, \(suite.limits.maximumTimeoutSeconds)s per iteration, \(suite.limits.maximumTotalSeconds)s in total")
        terminal.write("")
        terminal.write("Benchmarks (\(suite.benchmarks.count))")
        for definition in suite.benchmarks {
            terminal.write("  \(definition.id)")
            terminal.write("    \(definition.description)")
            terminal.write("    command:    \(definition.executable) \(definition.arguments.joined(separator: " "))")
            terminal.write("    in:         \(definition.workingDirectory) · environment \(definition.environmentPolicy.rawValue) · build \(definition.buildConfiguration.rawValue)")
            terminal.write("    iterations: \(definition.warmupIterations) warmup, \(definition.measuredIterations) measured, \(definition.timeoutSeconds)s timeout, expect exit \(definition.expectedExitStatus)")
            terminal.write("    required:   \(definition.requiredMetrics.joined(separator: ", "))")
            terminal.write("    workload:   \(definition.workloadIdentity.digest) v\(definition.workloadVersion)")
            for requirement in definition.setupRequirements {
                terminal.write("    setup you must do yourself: \(requirement)")
            }
        }
        terminal.write("")
        terminal.write("Budgets (\(suite.budgets.count))")
        for budget in suite.budgets {
            let bound = [
                budget.maximum.map { "max \($0)" },
                budget.minimum.map { "min \($0)" },
                budget.maximumRegressionFraction.map { "max regression \(String(format: "%.1f%%", $0 * 100))" },
                budget.minimumMeasuredIterations.map { "at least \($0) iterations" },
                budget.maximumFailedIterations.map { "at most \($0) failed iterations" },
            ].compactMap { $0 }.joined(separator: ", ")
            terminal.write("  \(budget.id): \(budget.benchmark) · \(budget.metric) \(budget.statistic.rawValue) \(budget.unit.rawValue) — \(bound) [\(budget.failureBehavior.rawValue)]")
        }
        terminal.write("")
        terminal.note("Listing a benchmark does not run it. 'apex benchmark run --allow-benchmark-execution' does.")
        return .success
    }

    // MARK: run

    func benchmarkRun(path: String, options: BenchmarkOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        guard let suite = try BenchmarkSuite.load(projectRoot: location.root) else {
            terminal.failure("no benchmark suite at \(BenchmarkSuite.defaultRelativePath); there is nothing to run")
            return .usageError
        }
        let definitions = try select(options.benchmarks, from: suite)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let redactor = Redactor(
            projectRoot: location.root.path,
            enabled: configuration?.reporting.portablePaths ?? true
        )

        if !options.allowExecution, !json {
            terminal.note("--allow-benchmark-execution was not passed, so every benchmark below is recorded as not executed.")
        }

        // One version probe, before any iteration, so the toolchain that built
        // the workload is in the record rather than assumed.
        let toolchain: ToolchainIdentity? = options.allowExecution
            ? await swiftToolchain(workingDirectory: location.root.path, redactor: redactor)
            : nil
        let environment = HostEnvironment.capture(
            buildConfiguration: definitions.count == 1 ? definitions[0].buildConfiguration : .unspecified,
            sourceRevision: inventory.git?.headRevision,
            toolchain: toolchain
        )

        let runID = UUID().uuidString
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("apex-bench-\(runID.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = BenchmarkStore(projectRoot: location.root)

        let run = BenchmarkRunner().run(BenchmarkRunner.Request(
            projectRoot: location.root,
            projectName: configuration?.project.name ?? location.displayName,
            suite: suite,
            definitions: definitions,
            authorized: options.allowExecution,
            scratchRoot: scratch,
            artifactRoot: options.save ? store.directory.appendingPathComponent("captures", isDirectory: true) : nil,
            redactor: redactor,
            environment: environment,
            warmupOverride: options.warmup,
            measuredOverride: options.iterations,
            timeoutOverride: options.timeout,
            runID: runID
        ))

        if options.save, options.allowExecution {
            let url = try store.save(run)
            if !json { terminal.note("evidence: \(redactor.portablePath(url.path))") }
        }
        try emit(try BenchmarkRenderer(style: .init(color: terminal.colorEnabled && options.output == nil, verbose: verbose))
            .render(run, as: options.format), to: options.output, label: options.format.rawValue)
        return run.exitCode
    }

    // MARK: inspect

    func benchmarkInspect(path: String, options: BenchmarkOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let store = BenchmarkStore(projectRoot: location.root)
        let run = try load(options.runPath, from: store, fallbackToLatest: true)
        try emit(try BenchmarkRenderer(style: .init(color: terminal.colorEnabled && options.output == nil, verbose: verbose))
            .render(run, as: options.format), to: options.output, label: options.format.rawValue)
        return run.exitCode
    }

    // MARK: import

    func benchmarkImport(path: String, options: BenchmarkOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        guard let filePath = options.filePath else {
            terminal.failure("apex benchmark import requires --file <path to an APEX performance exchange document>")
            return .usageError
        }
        let configuration = try location.loadConfiguration()
        let redactor = Redactor(
            projectRoot: location.root.path,
            enabled: configuration?.reporting.portablePaths ?? true
        )
        let fileURL = URL(fileURLWithPath: filePath).standardizedFileURL
        let imported = try ExternalMeasurementImport.load(
            fileURL: fileURL,
            tool: options.tool,
            projectName: configuration?.project.name ?? location.displayName,
            portableArtifactPath: redactor.portablePath(fileURL.path)
        )
        if options.save {
            let url = try BenchmarkStore(projectRoot: location.root).save(imported.run)
            if !json { terminal.note("stored imported evidence: \(redactor.portablePath(url.path))") }
        }
        if !json {
            terminal.note("APEX did not execute these measurements; they are recorded as imported_external.")
            for note in imported.notes { terminal.note("\(note)") }
        }
        try emit(try BenchmarkRenderer(style: .init(color: terminal.colorEnabled && options.output == nil, verbose: verbose))
            .render(imported.run, as: options.format), to: options.output, label: options.format.rawValue)
        return imported.run.exitCode
    }

    // MARK: compare

    func benchmarkCompare(path: String, options: BenchmarkOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let store = BenchmarkStore(projectRoot: location.root)
        let baseline = try loadBaseline(options.baselinePath, from: store)
        let current = try load(options.currentPath, from: store, fallbackToLatest: true)
        let comparison = PerformanceComparator.compare(
            baseline: baseline,
            current: current,
            statistic: options.statistic ?? .median,
            tolerance: options.toleranceFraction.map { ComparisonTolerance(relative: $0) } ?? .default
        )
        try emit(try BenchmarkRenderer(style: .init(color: terminal.colorEnabled && options.output == nil, verbose: verbose))
            .render(comparison, as: options.format), to: options.output, label: options.format.rawValue)
        return comparison.exitCode
    }

    // MARK: gate

    func benchmarkGate(path: String, options: BenchmarkOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        guard let suite = try BenchmarkSuite.load(projectRoot: location.root) else {
            terminal.failure("no benchmark suite at \(BenchmarkSuite.defaultRelativePath), so there are no budgets to enforce")
            return .usageError
        }
        guard !suite.budgets.isEmpty else {
            terminal.failure("the benchmark suite declares no budget. A gate with no budget would pass whatever happened, so this is a usage error rather than a pass")
            return .usageError
        }
        let store = BenchmarkStore(projectRoot: location.root)
        let current = try load(options.currentPath, from: store, fallbackToLatest: true)
        let baseline: BenchmarkRun? = try {
            if let explicit = options.baselinePath { return try store.load(at: URL(fileURLWithPath: explicit)) }
            return try store.loadBaseline()
        }()
        var selected = options.benchmarks.isEmpty
            ? suite.budgets
            : suite.budgets.filter { options.benchmarks.contains($0.benchmark) }
        if options.sharedOnly {
            let machineSpecific = selected.filter(\.machineSpecific)
            selected = selected.filter { !$0.machineSpecific }
            guard !selected.isEmpty else {
                terminal.failure(
                    "--shared-only left no budget to enforce: all \(machineSpecific.count) selected budget(s) are declared machine-specific. A gate with no budget would pass whatever happened"
                )
                return .usageError
            }
            if !machineSpecific.isEmpty, !json {
                terminal.note(
                    "--shared-only skipped \(machineSpecific.count) machine-specific budget(s): \(machineSpecific.map(\.id).joined(separator: ", ")). They were not evaluated, so this gate establishes nothing about them."
                )
            }
        }
        var report = BudgetEvaluator.evaluate(budgets: selected, run: current, baseline: baseline)
        // Fewer budgets evaluated than the suite declares is a partial run,
        // whether --benchmarks or --shared-only narrowed it. A gate that
        // enforced four of twelve budgets has not enforced the suite.
        report.evidence = try await stampedEnvelope(
            kind: .performance,
            location: location,
            configuration: try location.loadConfiguration(),
            policyID: Self.policyIdentity(selected),
            workloadID: current.runID,
            completion: selected.count == suite.budgets.count ? .complete : .partial
        )
        try emit(try BenchmarkRenderer(style: .init(color: terminal.colorEnabled && options.output == nil, verbose: verbose))
            .render(report, as: options.format), to: options.output, label: options.format.rawValue)
        return report.exitCode
    }

    // MARK: accept

    func benchmarkAccept(path: String, options: BenchmarkOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let store = BenchmarkStore(projectRoot: location.root)
        let run = try load(options.runPath, from: store, fallbackToLatest: true)
        if run.results.contains(where: { $0.outcome.withholdsMeasurement }) {
            let withheld = run.results.filter { $0.outcome.withholdsMeasurement }.map(\.benchmarkID)
            terminal.failure("this run did not fully measure \(withheld.joined(separator: ", ")), so it is not a baseline anybody can be held to")
            terminal.writeError("Run the benchmarks again, or pass --force to accept it anyway with the gap recorded.")
            guard options.force else { return .verificationFailed }
        }
        let url = try store.acceptBaseline(run, force: options.force)
        terminal.write("Accepted run \(run.runID) as the performance baseline at \(url.lastPathComponent).")
        terminal.write("  benchmarks: \(run.results.map(\.benchmarkID).joined(separator: ", "))")
        terminal.write("  environment: \(run.environment.operatingSystem) \(run.environment.architecture), \(run.environment.buildConfiguration.rawValue)")
        terminal.note("A benchmark run never writes this file. Only 'apex benchmark accept' does.")
        return .success
    }

    // MARK: helpers

    private func select(_ requested: [String], from suite: BenchmarkSuite) throws -> [BenchmarkDefinition] {
        guard !requested.isEmpty else {
            guard !suite.benchmarks.isEmpty else {
                throw ApexError.invalidArgument("the benchmark suite declares no benchmark")
            }
            return suite.benchmarks
        }
        return try requested.map { id in
            guard let definition = suite.benchmark(id: id) else {
                throw ApexError.invalidArgument(
                    "no benchmark '\(id)'. Declared: \(suite.benchmarks.map(\.id).joined(separator: ", "))"
                )
            }
            return definition
        }
    }

    private func load(_ path: String?, from store: BenchmarkStore, fallbackToLatest: Bool) throws -> BenchmarkRun {
        if let path { return try store.load(at: URL(fileURLWithPath: path)) }
        guard fallbackToLatest else { throw ApexError.noEvidence(store.runsDirectory.path) }
        return try store.loadLatest().run
    }

    private func loadBaseline(_ path: String?, from store: BenchmarkStore) throws -> BenchmarkRun {
        if let path { return try store.load(at: URL(fileURLWithPath: path)) }
        guard let baseline = try store.loadBaseline() else {
            throw ApexError.noEvidence(
                "\(store.baselineURL.path): no accepted performance baseline. Create one with 'apex benchmark accept'"
            )
        }
        return baseline
    }

    private func emit(_ rendered: String, to output: String?, label: String) throws {
        guard let output else {
            terminal.writeDocument(rendered)
            return
        }
        let url = URL(fileURLWithPath: output)
        try Data(rendered.utf8).write(to: url, options: .atomic)
        terminal.note("wrote \(label) report to \(url.path)")
    }

    /// One `swift --version`, so the record names the toolchain rather than
    /// implying one. A failure here is recorded as an unknown toolchain, not
    /// as a reason to refuse to measure.
    private func swiftToolchain(workingDirectory: String, redactor: Redactor) async -> ToolchainIdentity? {
        let capability = await EnvironmentProbe(redactor: redactor).probe(
            id: "swift",
            name: "Swift driver",
            executable: "swift",
            arguments: ["--version"],
            workingDirectory: workingDirectory
        )
        guard capability.state == .available else { return nil }
        return ToolchainIdentity(tool: "swift", path: capability.path, versionDescription: capability.detail)
    }
}
