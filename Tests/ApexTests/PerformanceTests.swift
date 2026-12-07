import ApexCore
import ApexPerformance
import Foundation
import Testing

/// Helpers shared by the performance suites.
enum PerformanceFixtures {
    static func environment(
        operatingSystem: String = "Linux",
        architecture: String = "x86_64",
        buildConfiguration: BuildConfigurationIdentity = .release,
        cpuModel: String? = "Test CPU",
        logicalCPUCount: Int? = 4,
        sourceRevision: String? = "0000000000000000000000000000000000000000",
        loadAverage1m: Double? = 0.5
    ) -> EnvironmentIdentity {
        EnvironmentIdentity(
            operatingSystem: operatingSystem,
            architecture: architecture,
            cpuModel: cpuModel,
            logicalCPUCount: logicalCPUCount,
            buildConfiguration: buildConfiguration,
            sourceRevision: sourceRevision,
            loadAverage1m: loadAverage1m,
            measurementTool: "test",
            capturedAt: Date(timeIntervalSince1970: 0)
        )
    }

    static func definition(
        id: String = "fixture",
        executable: String = "true",
        measuredIterations: Int = 3,
        warmupIterations: Int = 1,
        requiredMetrics: [String] = [MetricCatalogue.elapsedWallClock.id],
        buildConfiguration: BuildConfigurationIdentity = .release,
        workloadVersion: Int = 1
    ) -> BenchmarkDefinition {
        BenchmarkDefinition(
            id: id,
            description: "a fixture",
            executable: executable,
            warmupIterations: warmupIterations,
            measuredIterations: measuredIterations,
            requiredMetrics: requiredMetrics,
            optionalMetrics: [],
            buildConfiguration: buildConfiguration,
            workloadVersion: workloadVersion
        )
    }

    /// A result built from stated samples, so a comparison or a budget can be
    /// tested against numbers chosen by hand rather than measured.
    static func result(
        benchmarkID: String = "fixture",
        definition: BenchmarkDefinition? = nil,
        metric: MetricDescriptor = MetricCatalogue.elapsedWallClock,
        measuredSamples: [Double],
        warmupSamples: [Double] = [],
        failedMeasured: Int = 0,
        requiredMetrics: [String]? = nil
    ) -> BenchmarkResult {
        let definition = definition ?? Self.definition(id: benchmarkID, measuredIterations: measuredSamples.count)
        var iterations: [BenchmarkIteration] = []
        for (index, value) in warmupSamples.enumerated() {
            iterations.append(BenchmarkIteration(
                index: index + 1,
                role: .warmup,
                outcome: .completed,
                exitStatus: 0,
                startedAt: Date(timeIntervalSince1970: 0),
                observations: [MetricObservation(descriptor: metric, value: value)]
            ))
        }
        for (index, value) in measuredSamples.enumerated() {
            iterations.append(BenchmarkIteration(
                index: index + 1,
                role: .measured,
                outcome: .completed,
                exitStatus: 0,
                startedAt: Date(timeIntervalSince1970: 0),
                observations: [MetricObservation(descriptor: metric, value: value)]
            ))
        }
        for index in 0..<failedMeasured {
            iterations.append(BenchmarkIteration(
                index: measuredSamples.count + index + 1,
                role: .measured,
                outcome: .unexpectedExitStatus,
                exitStatus: 7,
                startedAt: Date(timeIntervalSince1970: 0),
                observations: [MetricObservation.absent(descriptor: metric, provenance: .unavailable, detail: "the iteration failed")]
            ))
        }
        var result = BenchmarkResult(
            benchmarkID: benchmarkID,
            description: "a fixture",
            workload: definition.workloadIdentity,
            outcome: failedMeasured > 0 ? .partiallyMeasured : .measured,
            summary: "fixture",
            requestedWarmupIterations: warmupSamples.count,
            requestedMeasuredIterations: measuredSamples.count + failedMeasured,
            completedWarmupIterations: warmupSamples.count,
            completedMeasuredIterations: measuredSamples.count,
            failedMeasuredIterations: failedMeasured,
            iterations: iterations,
            requiredMetrics: requiredMetrics ?? [metric.id]
        )
        result.statistics = result.recomputedStatistics()
        result.missingRequiredMetrics = result.requiredMetrics.filter {
            (result.statistics(for: $0)?.sampleCount ?? 0) == 0
        }
        return result
    }

    static func run(
        runID: String = "run",
        results: [BenchmarkResult],
        environment: EnvironmentIdentity? = nil,
        source: BenchmarkEvidenceSource = .executedByApex
    ) -> BenchmarkRun {
        BenchmarkRun(
            runID: runID,
            generatedAt: Date(timeIntervalSince1970: 0),
            projectName: "Fixture",
            projectRoot: "<project>",
            source: source,
            environment: environment ?? Self.environment(),
            results: results
        )
    }
}

@Suite("Performance statistics")
struct PerformanceStatisticsTests {
    /// Expected values computed by hand from the sample [1, 2, 3, 4, 5]:
    /// mean 3, median 3, sample standard deviation sqrt(10/4) = 1.5811388…,
    /// MAD = median(|x-3|) = median([0,1,1,2,2]) = 1.
    @Test("Descriptive statistics match independently calculated values")
    func knownValues() throws {
        let statistics = try #require(summarize([1, 2, 3, 4, 5]))
        #expect(statistics.sampleCount == 5)
        #expect(statistics.minimum == 1)
        #expect(statistics.maximum == 5)
        #expect(statistics.mean == 3)
        #expect(statistics.median == 3)
        let deviation = try #require(statistics.standardDeviation)
        #expect(abs(deviation - 1.5811388300841898) < 1e-12)
        #expect(statistics.medianAbsoluteDeviation == 1)
        let variation = try #require(statistics.coefficientOfVariation)
        #expect(abs(variation - 1.5811388300841898 / 3) < 1e-12)
    }

    /// The R-7 definition on [1, 2, 3, 4, 5]: rank = 4p, so p75 lands on
    /// index 3 exactly (4.0) and p90 is 4.6 between indices 3 and 4.
    @Test("Percentiles follow the documented R-7 interpolation")
    func percentiles() throws {
        let statistics = try #require(summarize([1, 2, 3, 4, 5]))
        #expect(statistics.p75 == 4)
        let p90 = try #require(statistics.p90)
        #expect(abs(p90 - 4.6) < 1e-12)
        #expect(DescriptiveStatistics.percentile(0.5, ofSorted: [1, 2, 3, 4]) == 2.5)
        #expect(DescriptiveStatistics.percentile(0, ofSorted: [1, 2, 3]) == 1)
        #expect(DescriptiveStatistics.percentile(1, ofSorted: [1, 2, 3]) == 3)
    }

    @Test("An even-sized median is the mean of the two middle samples")
    func evenMedian() throws {
        let statistics = try #require(summarize([10, 20, 30, 40]))
        #expect(statistics.median == 25)
    }

    @Test("An empty dataset produces no summary at all")
    func emptyDataset() {
        #expect(DescriptiveStatistics.summarize(metricID: "time.elapsed.wall", observations: []) == nil)
        #expect(DescriptiveStatistics.percentile(0.5, ofSorted: []) == nil)
        #expect(DescriptiveStatistics.median(ofSorted: []) == nil)
    }

    @Test("A single sample has no standard deviation, and says so")
    func singleSample() throws {
        let statistics = try #require(summarize([0.25]))
        #expect(statistics.sampleCount == 1)
        #expect(statistics.median == 0.25)
        #expect(statistics.standardDeviation == nil)
        #expect(statistics.coefficientOfVariation == nil)
        #expect(statistics.limitations.contains { $0.contains("single sample has no spread") })
    }

    @Test("Zero-valued samples are real samples, not missing ones")
    func zeroValues() throws {
        let statistics = try #require(summarize([0, 0, 0]))
        #expect(statistics.sampleCount == 3)
        #expect(statistics.median == 0)
        #expect(statistics.coefficientOfVariation == nil)
    }

    @Test("Duplicate samples give a zero spread, and the noise floor falls back to it")
    func duplicates() throws {
        let statistics = try #require(summarize([2, 2, 2, 2]))
        #expect(statistics.medianAbsoluteDeviation == 0)
        #expect(statistics.standardDeviation == 0)
        #expect(statistics.noiseFloor == nil)
    }

    @Test("A non-finite value is rejected and counted, never averaged in")
    func nonFiniteRejected() throws {
        let descriptor = MetricCatalogue.elapsedWallClock
        let observations = [
            MetricObservation(descriptor: descriptor, value: 1),
            MetricObservation(descriptor: descriptor, value: .nan),
            MetricObservation(descriptor: descriptor, value: .infinity),
            MetricObservation(descriptor: descriptor, value: 3),
        ]
        let statistics = try #require(DescriptiveStatistics.summarize(metricID: descriptor.id, observations: observations))
        #expect(statistics.sampleCount == 2)
        #expect(statistics.rejectedSampleCount == 2)
        #expect(statistics.mean == 2)
        #expect(statistics.limitations.contains { $0.contains("rejected") })
    }

    @Test("A negative duration is impossible, so it is rejected rather than recorded")
    func negativeRejected() throws {
        let observation = MetricObservation(descriptor: MetricCatalogue.elapsedWallClock, value: -1)
        #expect(observation.provenance == .invalid)
        #expect(observation.value == nil)
    }

    @Test("Extremely large values keep their precision")
    func largeValues() throws {
        let statistics = try #require(summarize([1e15, 2e15, 3e15]))
        #expect(statistics.median == 2e15)
        #expect(statistics.maximum == 3e15)
    }

    @Test("An unavailable metric has no value and is never stored as zero")
    func unavailableIsNotZero() {
        let observation = MetricObservation.absent(
            descriptor: MetricCatalogue.userCPUTime,
            provenance: .unavailable,
            detail: "no accounting"
        )
        #expect(observation.value == nil)
        #expect(observation.provenance.carriesValue == false)
    }

    @Test("A small sample carries an explicit tail-percentile limitation")
    func tailLimitation() throws {
        let small = try #require(summarize([1, 2, 3, 4, 5]))
        #expect(small.limitations.contains { $0.contains("p95 and p99 are interpolated") })
        let medium = try #require(summarize(Array(stride(from: 1.0, through: 40.0, by: 1.0))))
        #expect(medium.limitations.contains { $0.contains("p99 is interpolated") })
    }

    @Test("Observations that disagree on unit, method or scope are flagged, not blended silently")
    func mixedUnits() throws {
        let seconds = MetricObservation(descriptor: MetricCatalogue.elapsedWallClock, value: 1)
        let bytes = MetricObservation(
            metricID: MetricCatalogue.elapsedWallClock.id,
            unit: .bytes,
            method: .streamCapture,
            scope: .container,
            provenance: .observed,
            value: 2
        )
        let statistics = try #require(DescriptiveStatistics.summarize(
            metricID: MetricCatalogue.elapsedWallClock.id,
            observations: [seconds, bytes]
        ))
        #expect(statistics.limitations.contains { $0.contains("did not agree on") })
    }

    @Test("Every metric in the catalogue declares a unit, a method, a scope and its limits")
    func catalogueIsComplete() {
        #expect(!MetricCatalogue.all.isEmpty)
        for descriptor in MetricCatalogue.all {
            #expect(!descriptor.id.isEmpty)
            #expect(!descriptor.limitations.isEmpty, "\(descriptor.id) states no limitation")
        }
        #expect(Set(MetricCatalogue.all.map(\.id)).count == MetricCatalogue.all.count)
        // Memory, CPU and I/O must not share a metric id across scopes.
        #expect(MetricCatalogue.maximumResidentSetSize.scope == .targetProcessTreePeak)
        #expect(MetricCatalogue.elapsedWallClock.scope == .targetProcess)
    }

    private func summarize(_ samples: [Double], descriptor: MetricDescriptor = MetricCatalogue.elapsedWallClock) -> MetricStatistics? {
        DescriptiveStatistics.summarize(
            metricID: descriptor.id,
            observations: samples.map { MetricObservation(descriptor: descriptor, value: $0) }
        )
    }
}

@Suite("Benchmark definitions")
struct BenchmarkDefinitionTests {
    @Test("A definition with only the three unguessable fields decodes with defaults")
    func minimalDefinition() throws {
        let json = """
        {"schemaVersion":1,"benchmarks":[{"id":"a","executable":"true"}]}
        """
        let suite = try BenchmarkSuite.decode(from: Data(json.utf8))
        let definition = try #require(suite.benchmark(id: "a"))
        #expect(definition.workingDirectory == ".")
        #expect(definition.environmentPolicy == .inheritMinimal)
        #expect(definition.measuredIterations == 10)
        #expect(definition.expectedExitStatus == 0)
        #expect(definition.requiredMetrics == [MetricCatalogue.elapsedWallClock.id])
        #expect(suite.limits == .default)
    }

    @Test("A budget naming a benchmark the suite does not declare is refused")
    func budgetWithoutItsBenchmark() {
        let json = """
        {"schemaVersion":1,"benchmarks":[],"budgets":[{"id":"b","benchmark":"scenario.one",
        "metric":"time.elapsed.wall","unit":"seconds","maximum":0.2}]}
        """
        #expect(throws: ApexError.self) { try BenchmarkSuite.decode(from: Data(json.utf8)) }
    }

    @Test("A trace-derived budget needs no benchmark definition, because a scenario has no executable")
    func traceDerivedBudgetLoads() throws {
        // The documented workflow: 'apex experience measure' writes a run whose
        // result id is the scenario id, and a budget names that scenario. The
        // scenario has no executable, so it cannot be a benchmark definition,
        // and without the opt-in the suite refused the budget at load and the
        // workflow could not be used at all.
        let json = """
        {"schemaVersion":1,"benchmarks":[],"budgets":[{"id":"b","benchmark":"scenario.one",
        "metric":"time.elapsed.wall","unit":"seconds","maximum":0.2,
        "traceDerivedBenchmark":true}]}
        """
        let suite = try BenchmarkSuite.decode(from: Data(json.utf8))
        #expect(suite.budgets.count == 1)
        #expect(suite.budgets[0].traceDerivedBenchmark)
        // Nothing is loosened: the suite declares no benchmark of that id, so a
        // run carrying no such result still leaves the budget unsatisfied.
        #expect(suite.benchmark(id: "scenario.one") == nil)
    }

    @Test("An absolute executable path is refused")
    func absoluteExecutable() {
        let definition = PerformanceFixtures.definition(executable: "/usr/bin/true")
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
    }

    @Test("A path escaping the project root is refused")
    func escapingPath() {
        var definition = PerformanceFixtures.definition(executable: "../outside/tool")
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
        definition = PerformanceFixtures.definition()
        definition.workingDirectory = "../elsewhere"
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
    }

    @Test("Iteration counts above the suite limit are refused")
    func iterationLimits() {
        var definition = PerformanceFixtures.definition()
        definition.measuredIterations = 10_000
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
        definition = PerformanceFixtures.definition()
        definition.measuredIterations = 0
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
        definition = PerformanceFixtures.definition()
        definition.warmupIterations = 10_000
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
    }

    @Test("A timeout above the suite limit is refused")
    func timeoutLimit() {
        var definition = PerformanceFixtures.definition()
        definition.timeoutSeconds = 100_000
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
    }

    @Test("A definition requiring no metric is refused, because it could pass having measured nothing")
    func noRequiredMetric() {
        var definition = PerformanceFixtures.definition()
        definition.requiredMetrics = []
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
    }

    @Test("An unknown metric id is refused")
    func unknownMetric() {
        var definition = PerformanceFixtures.definition()
        definition.requiredMetrics = ["memory.vibes"]
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
    }

    @Test("A credential-shaped environment variable is refused")
    func credentialEnvironment() {
        var definition = PerformanceFixtures.definition()
        definition.environmentPolicy = .explicit
        definition.environment = ["API_TOKEN": "x"]
        #expect(throws: ApexError.self) { try definition.validated(against: .default) }
    }

    @Test("Duplicate benchmark ids are refused")
    func duplicateIDs() {
        let suite = BenchmarkSuite(benchmarks: [
            PerformanceFixtures.definition(id: "a"),
            PerformanceFixtures.definition(id: "a"),
        ])
        #expect(throws: ApexError.self) { try suite.validated() }
    }

    @Test("A budget naming a benchmark the suite does not declare is refused")
    func danglingBudget() {
        let suite = BenchmarkSuite(
            benchmarks: [PerformanceFixtures.definition(id: "a")],
            budgets: [PerformanceBudget(id: "b", benchmark: "missing", metric: MetricCatalogue.elapsedWallClock.id, unit: .seconds, maximum: 1)]
        )
        #expect(throws: ApexError.self) { try suite.validated() }
    }

    @Test("A budget whose unit is not the metric's unit is refused")
    func budgetUnitMismatch() {
        let budget = PerformanceBudget(id: "b", benchmark: "a", metric: MetricCatalogue.elapsedWallClock.id, unit: .bytes, maximum: 1)
        #expect(throws: ApexError.self) { try budget.validated() }
    }

    @Test("A budget that states no requirement is refused, because it could never fail")
    func emptyBudget() {
        let budget = PerformanceBudget(id: "b", benchmark: "a", metric: MetricCatalogue.elapsedWallClock.id, unit: .seconds)
        #expect(throws: ApexError.self) { try budget.validated() }
    }

    @Test("An unsupported suite schema version is refused rather than part-decoded")
    func schemaVersion() {
        #expect(throws: ApexError.self) {
            try BenchmarkSuite.decode(from: Data(#"{"schemaVersion":99,"benchmarks":[]}"#.utf8))
        }
    }

    @Test("Workload identity changes with anything that changes what runs, and not with what does not")
    func workloadIdentity() {
        let base = PerformanceFixtures.definition()
        var sameMeaning = base
        sameMeaning.description = "reworded"
        sameMeaning.measuredIterations = 99
        #expect(sameMeaning.workloadIdentity.digest == base.workloadIdentity.digest)

        for mutate in [
            { (d: inout BenchmarkDefinition) in d.arguments = ["--other"] },
            { (d: inout BenchmarkDefinition) in d.workloadVersion = 2 },
            { (d: inout BenchmarkDefinition) in d.buildConfiguration = .debug },
            { (d: inout BenchmarkDefinition) in d.inputIdentity = "other" },
            { (d: inout BenchmarkDefinition) in d.workingDirectory = "Sub" },
        ] {
            var changed = base
            mutate(&changed)
            #expect(changed.workloadIdentity.digest != base.workloadIdentity.digest)
            #expect(!changed.workloadIdentity.mismatches(against: base.workloadIdentity).isEmpty)
        }
    }
}

@Suite("Benchmark comparison")
struct BenchmarkComparisonTests {
    @Test("A clear drop beyond tolerance and noise is an improvement")
    func improvement() throws {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [1.00, 1.01, 0.99, 1.00, 1.02]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(measuredSamples: [0.50, 0.51, 0.49, 0.50, 0.52]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarks.count == 1)
        #expect(comparison.benchmarks[0].outcome == .improvement)
        let metric = try #require(comparison.benchmarks[0].metrics.first)
        #expect(metric.relativeDifference.map { abs($0 + 0.5) < 0.01 } == true)
        #expect(comparison.exitCode == .success)
    }

    @Test("A clear rise beyond tolerance and noise is a regression, and gates")
    func regression() {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [1.00, 1.01, 0.99, 1.00, 1.02]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(measuredSamples: [2.00, 2.01, 1.99, 2.00, 2.02]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarks[0].outcome == .regression)
        #expect(comparison.exitCode == .verificationFailed)
    }

    @Test("A lower median inside the tolerance is not an improvement")
    func withinTolerance() {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [1.00, 1.00, 1.00]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(measuredSamples: [0.97, 0.97, 0.97]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarks[0].metrics[0].outcome == .withinTolerance)
    }

    @Test("A difference no larger than the measured spread is inconclusive, not an improvement")
    func inconclusive() {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [1.0, 1.4, 0.6, 1.2, 0.8]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(measuredSamples: [0.8, 1.2, 0.4, 1.0, 0.6]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current, tolerance: ComparisonTolerance(relative: 0.01))
        #expect(comparison.benchmarks[0].metrics[0].outcome == .inconclusive)
        #expect(comparison.exitCode == .verificationFailed)
    }

    @Test("A workload that stopped completing is missing evidence, never an improvement")
    func stoppedWorkload() {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [1.0, 1.0, 1.0]),
        ])
        var broken = PerformanceFixtures.result(measuredSamples: [], failedMeasured: 3)
        broken.outcome = .failed
        let comparison = PerformanceComparator.compare(
            baseline: baseline,
            current: PerformanceFixtures.run(runID: "head", results: [broken])
        )
        #expect(comparison.benchmarks[0].outcome == .missingEvidence)
        #expect(comparison.exitCode == .verificationFailed)
    }

    @Test("A benchmark the baseline measured and this run did not is lost coverage and gates")
    func lostCoverage() {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(benchmarkID: "a", measuredSamples: [1.0, 1.0, 1.0]),
            PerformanceFixtures.result(benchmarkID: "b", measuredSamples: [1.0, 1.0, 1.0]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(benchmarkID: "a", measuredSamples: [0.1, 0.1, 0.1]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarksMissingFromCurrent == ["b"])
        #expect(comparison.exitCode == .verificationFailed)
        #expect(comparison.limitations.contains { $0.contains("lost coverage") })
    }

    @Test("Debug and release results are incomparable rather than a large improvement")
    func buildConfigurationMismatch() {
        let debugDefinition = PerformanceFixtures.definition(buildConfiguration: .debug)
        let releaseDefinition = PerformanceFixtures.definition(buildConfiguration: .release)
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(definition: debugDefinition, measuredSamples: [5.0, 5.0, 5.0]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(definition: releaseDefinition, measuredSamples: [1.0, 1.0, 1.0]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarks[0].outcome == .incomparable)
        #expect(comparison.benchmarks[0].workloadMismatches.contains { $0.contains("build configuration") })
    }

    @Test("A changed measurement scope is incomparable, not an equivalent measurement")
    func scopeChange() {
        let descriptor = MetricCatalogue.elapsedWallClock
        var rescoped = descriptor
        rescoped.scope = .container
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(metric: descriptor, measuredSamples: [1.0, 1.0, 1.0]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(metric: rescoped, measuredSamples: [0.1, 0.1, 0.1]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarks[0].metrics[0].outcome == .incomparable)
    }

    @Test("Incompatible units are never compared")
    func unitChange() {
        var rescaled = MetricCatalogue.elapsedWallClock
        rescaled.unit = .count
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [1.0, 1.0, 1.0]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(metric: rescaled, measuredSamples: [1000, 1000, 1000]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarks[0].metrics[0].outcome == .incomparable)
    }

    @Test("A zero baseline gives an absolute difference and no relative one, and never divides by zero")
    func zeroBaseline() throws {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [0, 0, 0]),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(measuredSamples: [1, 1, 1]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        let metric = try #require(comparison.benchmarks[0].metrics.first)
        #expect(metric.relativeDifference == nil)
        #expect(metric.absoluteDifference == 1)
        #expect(metric.limitations.contains { $0.contains("relative difference is undefined") })
    }

    @Test("Two different operating systems are incomparable, and a changed revision is not")
    func environmentCompatibility() {
        let linux = PerformanceFixtures.environment(operatingSystem: "Linux", sourceRevision: "a")
        let mac = PerformanceFixtures.environment(operatingSystem: "Darwin", sourceRevision: "a")
        #expect(linux.blockingDifferences(from: mac).contains { $0.contains("operating system") })
        let later = PerformanceFixtures.environment(sourceRevision: "b")
        #expect(later.blockingDifferences(from: linux).isEmpty)
    }

    @Test("Two Linux hosts with different CPUs are compared, with the difference recorded")
    func notableDifferences() {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: [1.0, 1.0, 1.0]),
        ], environment: PerformanceFixtures.environment(cpuModel: "A"))
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(measuredSamples: [1.0, 1.0, 1.0]),
        ], environment: PerformanceFixtures.environment(cpuModel: "B"))
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.environmentBlockers.isEmpty)
        #expect(comparison.environmentNotes.contains { $0.contains("CPU model") })
    }

    @Test("Fewer measured iterations than the baseline is recorded as a limitation")
    func reducedSampleCount() {
        let baseline = PerformanceFixtures.run(runID: "base", results: [
            PerformanceFixtures.result(measuredSamples: Array(repeating: 1.0, count: 20)),
        ])
        let current = PerformanceFixtures.run(runID: "head", results: [
            PerformanceFixtures.result(measuredSamples: [1.0, 1.0]),
        ])
        let comparison = PerformanceComparator.compare(baseline: baseline, current: current)
        #expect(comparison.benchmarks[0].limitations.contains { $0.contains("measured iterations against the baseline's") })
    }
}

@Suite("Performance budgets")
struct PerformanceBudgetTests {
    private func run(samples: [Double], failed: Int = 0, benchmarkID: String = "fixture") -> BenchmarkRun {
        PerformanceFixtures.run(results: [
            PerformanceFixtures.result(benchmarkID: benchmarkID, measuredSamples: samples, failedMeasured: failed),
        ])
    }

    @Test("A statistic inside the maximum is satisfied")
    func satisfied() {
        let budget = PerformanceBudget(id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id, unit: .seconds, maximum: 1)
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [0.4, 0.5, 0.6]))
        #expect(report.evaluations[0].outcome == .satisfied)
        #expect(report.exitCode == .success)
    }

    @Test("A statistic above the maximum is violated and gates")
    func violated() {
        let budget = PerformanceBudget(id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id, unit: .seconds, maximum: 0.1)
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [0.4, 0.5, 0.6]))
        #expect(report.evaluations[0].outcome == .violated)
        #expect(report.exitCode == .verificationFailed)
    }

    @Test("A missing metric is not satisfied, and is never read as zero")
    func missingMetric() {
        let budget = PerformanceBudget(id: "b", benchmark: "fixture", metric: MetricCatalogue.maximumResidentSetSize.id, unit: .bytes, maximum: 1)
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [0.4, 0.5]))
        #expect(report.evaluations[0].outcome == .notSatisfiedMissingEvidence)
        #expect(report.evaluations[0].observedValue == nil)
        #expect(report.exitCode == .verificationFailed)
    }

    @Test("A missing benchmark is not satisfied")
    func missingBenchmark() {
        let budget = PerformanceBudget(id: "b", benchmark: "absent", metric: MetricCatalogue.elapsedWallClock.id, unit: .seconds, maximum: 1)
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [0.4]))
        #expect(report.evaluations[0].outcome == .notSatisfiedMissingEvidence)
    }

    @Test("Too few measured iterations is not satisfied")
    func tooFewIterations() {
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 1, minimumMeasuredIterations: 10
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [0.4, 0.5]))
        #expect(report.evaluations[0].outcome == .notSatisfiedMissingEvidence)
    }

    @Test("Too many failed iterations is a violation")
    func tooManyFailures() {
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 10, maximumFailedIterations: 0
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [0.4, 0.5], failed: 2))
        #expect(report.evaluations[0].outcome == .violated)
    }

    @Test("A regression budget with no baseline is not satisfied")
    func regressionWithoutBaseline() {
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximumRegressionFraction: 0.1
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [0.4, 0.5]))
        #expect(report.evaluations[0].outcome == .notSatisfiedMissingEvidence)
    }

    @Test("A regression beyond the allowed fraction is a violation")
    func regressionBudget() {
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximumRegressionFraction: 0.1
        )
        let baseline = run(samples: [1.0, 1.0, 1.0])
        let current = run(samples: [1.5, 1.5, 1.5])
        #expect(BudgetEvaluator.evaluate(budgets: [budget], run: current, baseline: baseline).evaluations[0].outcome == .violated)
        #expect(BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [1.05, 1.05, 1.05]), baseline: baseline).evaluations[0].outcome == .satisfied)
    }

    @Test("An environment the budget is not stated for is not a pass")
    func environmentMismatch() {
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 0.001,
            requiredEnvironment: BudgetEnvironmentRequirement(operatingSystem: "Darwin")
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [1.0]))
        #expect(report.evaluations[0].outcome == .environmentMismatch)
        #expect(report.exitCode == .verificationFailed)
    }

    @Test("A warn-only budget records the real outcome and does not gate")
    func warnOnly() {
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 0.001, failureBehavior: .warn
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [1.0]))
        #expect(report.evaluations[0].outcome == .violated)
        #expect(report.exitCode == .success)
    }

    @Test("A gate with no budget is a usage error, not a pass")
    func noBudgets() {
        let report = BudgetEvaluator.evaluate(budgets: [], run: run(samples: [1.0]))
        #expect(report.exitCode == .usageError)
    }

    @Test("A budget requiring a scope the run did not measure is not satisfied")
    func scopeRequirement() {
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 10, requiredScope: .deviceWide
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: run(samples: [1.0]))
        #expect(report.evaluations[0].outcome == .notSatisfiedMissingEvidence)
    }
}

@Suite("Machine-specific and shared budgets")
struct BudgetPortabilityTests {
    @Test("A budget is shared unless the owner says otherwise")
    func defaultIsShared() throws {
        let budget = PerformanceBudget(
            id: "b", benchmark: "w", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 1
        )
        #expect(!budget.machineSpecific)
    }

    @Test("The flag survives a round trip and defaults to false in an older document")
    func coding() throws {
        var budget = PerformanceBudget(
            id: "b", benchmark: "w", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 1
        )
        budget.machineSpecific = true
        let decoded = try ApexJSON.decoder().decode(
            PerformanceBudget.self,
            from: Data(try ApexJSON.string(budget).utf8)
        )
        #expect(decoded == budget)

        let older = """
        {"id":"b","benchmark":"w","metric":"\(MetricCatalogue.elapsedWallClock.id)",
         "unit":"seconds","maximum":1}
        """
        let legacy = try ApexJSON.decoder().decode(PerformanceBudget.self, from: Data(older.utf8))
        #expect(!legacy.machineSpecific)
    }

    @Test("Declaring a budget machine-specific does not change what it evaluates to")
    func evaluationIsUnchanged() throws {
        let run = PerformanceFixtures.run(
            results: [PerformanceFixtures.result(measuredSamples: [0.5, 0.5, 0.5])]
        )
        let shared = PerformanceBudget(
            id: "b", benchmark: run.results[0].benchmarkID,
            metric: MetricCatalogue.elapsedWallClock.id, unit: .seconds, maximum: 0.1
        )
        var machine = shared
        machine.machineSpecific = true
        let a = BudgetEvaluator.evaluate(budgets: [shared], run: run, baseline: nil)
        let b = BudgetEvaluator.evaluate(budgets: [machine], run: run, baseline: nil)
        #expect(a.evaluations.map(\.outcome) == b.evaluations.map(\.outcome))
        #expect(a.evaluations[0].outcome == .violated)
    }

    @Test("This repository's own budgets are all declared machine-specific")
    func apexOwnBudgets() throws {
        let suite = try BenchmarkSuite.load(projectRoot: Repository.root)
        let budgets = try #require(suite?.budgets)
        #expect(!budgets.isEmpty)
        // Every one was derived from wall-clock and RSS figures on a single
        // laptop. None of them is a statement about the program that another
        // machine could be held to, and the suite has to say so.
        for budget in budgets {
            #expect(budget.machineSpecific, "\(budget.id) is not declared machine-specific")
        }
    }
}

@Suite("External measurement import")
struct ExternalImportTests {
    private func document(source: BenchmarkEvidenceSource = .importedExternal, tool: String? = "Tool") throws -> Data {
        var run = PerformanceFixtures.run(results: [
            PerformanceFixtures.result(measuredSamples: [1.0, 2.0, 3.0]),
        ], source: source)
        run.externalTool = tool.map { ExternalToolIdentity(name: $0, version: "1.2") }
        return try run.encoded()
    }

    @Test("An imported document keeps its values and records where they came from")
    func importPreservesValues() throws {
        let result = try ExternalMeasurementImport.decode(
            data: try document(),
            tool: nil,
            projectName: "P",
            portableArtifactPath: "<project>/report.json"
        )
        #expect(result.run.source == .importedExternal)
        #expect(result.run.externalTool?.name == "Tool")
        #expect(result.run.externalTool?.artifactDigestFNV1a?.count == 16)
        let statistics = try #require(result.run.results[0].statistics(for: MetricCatalogue.elapsedWallClock.id))
        #expect(statistics.median == 2.0)
        #expect(result.run.results[0].limitations.contains { $0.contains("not executed or independently authenticated") })
    }

    @Test("A document claiming APEX executed it is still recorded as imported")
    func sourceIsForced() throws {
        let result = try ExternalMeasurementImport.decode(
            data: try document(source: .executedByApex),
            tool: "Other",
            projectName: "P",
            portableArtifactPath: "<project>/report.json"
        )
        #expect(result.run.source == .importedExternal)
        #expect(result.notes.contains { $0.contains("executed_by_apex") })
    }

    @Test("An observation claiming it was observed is re-labelled imported, with its value untouched")
    func provenanceRewritten() throws {
        let result = try ExternalMeasurementImport.decode(
            data: try document(),
            tool: nil,
            projectName: "P",
            portableArtifactPath: "<project>/report.json"
        )
        let observations = result.run.results[0].measuredIterations.flatMap(\.observations)
        #expect(observations.allSatisfy { $0.provenance == .imported })
        #expect(observations.compactMap(\.value).sorted() == [1.0, 2.0, 3.0])
        #expect(result.notes.contains { $0.contains("recorded as 'imported'") })
    }

    @Test("A document that names no tool is refused")
    func toolRequired() throws {
        #expect(throws: ApexError.self) {
            try ExternalMeasurementImport.decode(
                data: try document(tool: nil),
                tool: nil,
                projectName: "P",
                portableArtifactPath: "<project>/report.json"
            )
        }
    }

    @Test("Malformed input is refused with a reason, not part-decoded")
    func malformed() {
        #expect(throws: ApexError.self) {
            try ExternalMeasurementImport.decode(
                data: Data("not json".utf8),
                tool: "Tool",
                projectName: "P",
                portableArtifactPath: "<project>/report.json"
            )
        }
        #expect(throws: ApexError.self) {
            try ExternalMeasurementImport.decode(
                data: Data(#"{"schemaVersion":99}"#.utf8),
                tool: "Tool",
                projectName: "P",
                portableArtifactPath: "<project>/report.json"
            )
        }
    }

    @Test("A non-finite measurement is refused")
    func nonFiniteRefused() throws {
        var text = String(decoding: try document(), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"value\" : 2", with: "\"value\" : 1e400")
        #expect(throws: ApexError.self) {
            try ExternalMeasurementImport.decode(
                data: Data(text.utf8),
                tool: "Tool",
                projectName: "P",
                portableArtifactPath: "<project>/report.json"
            )
        }
    }

    @Test("A document above the size limit is refused before it is decoded")
    func sizeLimit() throws {
        #expect(throws: ApexError.self) {
            try ExternalMeasurementImport.decode(
                data: try document(),
                tool: "Tool",
                projectName: "P",
                portableArtifactPath: "<project>/report.json",
                limits: ImportLimits(maximumFileBytes: 10)
            )
        }
    }

    @Test("More results than the limit allows is refused")
    func resultLimit() throws {
        #expect(throws: ApexError.self) {
            try ExternalMeasurementImport.decode(
                data: try document(),
                tool: "Tool",
                projectName: "P",
                portableArtifactPath: "<project>/report.json",
                limits: ImportLimits(maximumResults: 0)
            )
        }
    }

    @Test("More observations than the limit allows is refused")
    func observationLimit() throws {
        #expect(throws: ApexError.self) {
            try ExternalMeasurementImport.decode(
                data: try document(),
                tool: "Tool",
                projectName: "P",
                portableArtifactPath: "<project>/report.json",
                limits: ImportLimits(maximumObservations: 1)
            )
        }
    }

    @Test("An imported run is marked as such in a budget report")
    func budgetsOnImported() throws {
        let result = try ExternalMeasurementImport.decode(
            data: try document(),
            tool: nil,
            projectName: "P",
            portableArtifactPath: "<project>/report.json"
        )
        let budget = PerformanceBudget(
            id: "b", benchmark: "fixture", metric: MetricCatalogue.elapsedWallClock.id,
            unit: .seconds, maximum: 10
        )
        let report = BudgetEvaluator.evaluate(budgets: [budget], run: result.run)
        #expect(report.limitations.contains { $0.contains("imported from an external tool") })
    }
}

@Suite("Benchmark evidence store")
struct BenchmarkStoreTests {
    @Test("A saved run is read back unchanged")
    func roundTrip() throws {
        let directory = try TemporaryDirectory()
        let store = BenchmarkStore(projectRoot: directory.url)
        let run = PerformanceFixtures.run(results: [PerformanceFixtures.result(measuredSamples: [1, 2, 3])])
        let url = try store.save(run)
        let reloaded = try store.load(at: url)
        #expect(reloaded == run)
        let latest = try store.loadLatest().run
        #expect(latest == run)
    }

    @Test("Encoding the same run twice produces identical bytes")
    func deterministicEncoding() throws {
        let run = PerformanceFixtures.run(results: [PerformanceFixtures.result(measuredSamples: [1, 2, 3])])
        let first = try run.encoded()
        let second = try run.encoded()
        #expect(first == second)
    }

    @Test("A benchmark run never overwrites an accepted baseline")
    func baselineIsExplicit() throws {
        let directory = try TemporaryDirectory()
        let store = BenchmarkStore(projectRoot: directory.url)
        let first = PerformanceFixtures.run(runID: "first", results: [PerformanceFixtures.result(measuredSamples: [1])])
        _ = try store.acceptBaseline(first, force: false)
        // Saving further runs leaves the baseline alone.
        _ = try store.save(PerformanceFixtures.run(runID: "second", results: [PerformanceFixtures.result(measuredSamples: [9])]))
        #expect((try store.loadBaseline())?.runID == "first")
        #expect(throws: ApexError.self) {
            _ = try store.acceptBaseline(
                PerformanceFixtures.run(runID: "third", results: [PerformanceFixtures.result(measuredSamples: [9])]),
                force: false
            )
        }
        _ = try store.acceptBaseline(
            PerformanceFixtures.run(runID: "third", results: [PerformanceFixtures.result(measuredSamples: [9])]),
            force: true
        )
        #expect((try store.loadBaseline())?.runID == "third")
    }

    @Test("Reading a record with an unsupported schema version is refused")
    func schemaGuard() throws {
        let directory = try TemporaryDirectory()
        let url = try directory.write(#"{"schemaVersion":99}"#, to: "performance/runs/bench-x.json")
        let store = BenchmarkStore(directory: directory.url.appendingPathComponent("performance"))
        #expect(throws: ApexError.self) { try store.load(at: url) }
    }

    @Test("With no evidence at all the store reports that, rather than inventing a run")
    func noEvidence() throws {
        let directory = try TemporaryDirectory()
        let store = BenchmarkStore(projectRoot: directory.url)
        #expect(throws: ApexError.self) { _ = try store.loadLatest() }
        #expect((try store.loadBaseline()) == nil)
    }
}

@Suite("Performance value rendering")
struct PerformanceFormattingTests {
    @Test("A count below one keeps its decimals, so a sub-unit noise floor is legible")
    func subUnitCounts() {
        #expect(PerformanceComparator.format(0.5477, unit: .count) == "0.55")
        #expect(PerformanceComparator.format(1, unit: .count) == "1")
        #expect(PerformanceComparator.format(0, unit: .count) == "0")
        #expect(PerformanceComparator.format(1320, unit: .count) == "1320")
    }

    @Test("Durations and sizes are rendered in the unit a reader can judge")
    func unitsAreLegible() {
        #expect(PerformanceComparator.format(0.0086, unit: .seconds) == "8.600 ms")
        #expect(PerformanceComparator.format(1.5633, unit: .seconds) == "1.5633 s")
        #expect(PerformanceComparator.format(24_862_720, unit: .bytes) == "23.71 MiB")
        #expect(PerformanceComparator.format(512, unit: .bytes) == "512 B")
    }
}
