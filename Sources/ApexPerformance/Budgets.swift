import ApexCore
import Foundation

/// What a budget violation does to the gate.
public enum BudgetFailureBehavior: String, Codable, Sendable {
    /// Printed and gates the exit code.
    case fail
    /// Printed and does not gate. The outcome recorded is still the real one.
    case warn
}

/// The environment a budget is stated for.
///
/// A threshold measured on one machine means nothing on another, so a budget
/// may name the environment it holds for. Where the run's environment does not
/// match, the budget is `environment_mismatch` — which is not satisfied.
public struct BudgetEnvironmentRequirement: Codable, Sendable, Equatable {
    public var operatingSystem: String?
    public var architecture: String?
    public var buildConfiguration: BuildConfigurationIdentity?
    public var minimumLogicalCPUCount: Int?
    /// Refuse to evaluate the budget when the one-minute load average is above
    /// this. A threshold checked on a busy machine is a coin toss.
    public var maximumLoadAverage1m: Double?

    public init(
        operatingSystem: String? = nil,
        architecture: String? = nil,
        buildConfiguration: BuildConfigurationIdentity? = nil,
        minimumLogicalCPUCount: Int? = nil,
        maximumLoadAverage1m: Double? = nil
    ) {
        self.operatingSystem = operatingSystem
        self.architecture = architecture
        self.buildConfiguration = buildConfiguration
        self.minimumLogicalCPUCount = minimumLogicalCPUCount
        self.maximumLoadAverage1m = maximumLoadAverage1m
    }

    func mismatches(against environment: EnvironmentIdentity) -> [String] {
        var reasons: [String] = []
        if let operatingSystem, operatingSystem != environment.operatingSystem {
            reasons.append("operating system is \(environment.operatingSystem), the budget is stated for \(operatingSystem)")
        }
        if let architecture, architecture != environment.architecture {
            reasons.append("architecture is \(environment.architecture), the budget is stated for \(architecture)")
        }
        if let buildConfiguration, buildConfiguration != environment.buildConfiguration {
            reasons.append("build configuration is \(environment.buildConfiguration.rawValue), the budget is stated for \(buildConfiguration.rawValue)")
        }
        if let minimum = minimumLogicalCPUCount {
            guard let actual = environment.logicalCPUCount else {
                reasons.append("the budget needs at least \(minimum) logical CPUs and the count was not observable")
                return reasons
            }
            if actual < minimum {
                reasons.append("\(actual) logical CPUs, the budget needs at least \(minimum)")
            }
        }
        if let maximum = maximumLoadAverage1m {
            guard let load = environment.loadAverage1m else {
                reasons.append("the budget needs a load average below \(maximum) and the load was not observable")
                return reasons
            }
            if load > maximum {
                reasons.append(String(format: "one-minute load average was %.2f, above the budget's limit of %.2f", load, maximum))
            }
        }
        return reasons
    }
}

/// One performance requirement, stated completely.
///
/// There are no shipped budgets. A threshold is a property of a workload on a
/// machine, and APEX has no basis for a universal one; `Examples/` carries the
/// ones APEX uses on itself, with the measurements they were derived from.
public struct PerformanceBudget: Codable, Sendable, Equatable {
    public var id: String
    public var benchmark: String
    public var metric: String
    public var unit: MeasurementUnit
    public var statistic: StatisticKind
    /// The statistic must be at most this.
    public var maximum: Double?
    /// The statistic must be at least this.
    public var minimum: Double?
    /// Fraction of the baseline the metric may regress by. Needs a baseline;
    /// without one the budget is not satisfied rather than skipped.
    public var maximumRegressionFraction: Double?
    public var minimumMeasuredIterations: Int?
    public var maximumFailedIterations: Int?
    public var requiredMethod: MeasurementMethod?
    public var requiredScope: MeasurementScope?
    public var requiredEnvironment: BudgetEnvironmentRequirement?
    public var failureBehavior: BudgetFailureBehavior
    /// True when the threshold is a fact about one machine rather than about
    /// the program.
    ///
    /// A wall-clock ceiling derived on a laptop says nothing on a CI runner
    /// with four times the cores, and enforcing it there measures the runner.
    /// A ratio, a count or a byte figure derived from the program's own
    /// behaviour travels. Nothing is inferred: the owner says which kind a
    /// budget is, and 'apex benchmark gate --shared-only' enforces only the
    /// ones that travel.
    public var machineSpecific: Bool
    /// True when the sample comes from `apex experience measure` rather than
    /// from a workload this suite declares.
    ///
    /// A trace-derived scenario has no executable, so it cannot be a benchmark
    /// definition, and the suite would otherwise refuse the budget for naming a
    /// benchmark nobody declared. Nothing is loosened by the flag: the gate
    /// still reports `not_satisfied_missing_evidence` when no run carries a
    /// result with this id, so a typo fails rather than passes.
    public var traceDerivedBenchmark: Bool
    public var note: String?

    public init(
        id: String,
        benchmark: String,
        metric: String,
        unit: MeasurementUnit,
        statistic: StatisticKind = .median,
        maximum: Double? = nil,
        minimum: Double? = nil,
        maximumRegressionFraction: Double? = nil,
        minimumMeasuredIterations: Int? = nil,
        maximumFailedIterations: Int? = nil,
        requiredMethod: MeasurementMethod? = nil,
        requiredScope: MeasurementScope? = nil,
        requiredEnvironment: BudgetEnvironmentRequirement? = nil,
        failureBehavior: BudgetFailureBehavior = .fail,
        machineSpecific: Bool = false,
        traceDerivedBenchmark: Bool = false,
        note: String? = nil
    ) {
        self.id = id
        self.benchmark = benchmark
        self.metric = metric
        self.unit = unit
        self.statistic = statistic
        self.maximum = maximum
        self.minimum = minimum
        self.maximumRegressionFraction = maximumRegressionFraction
        self.minimumMeasuredIterations = minimumMeasuredIterations
        self.maximumFailedIterations = maximumFailedIterations
        self.requiredMethod = requiredMethod
        self.requiredScope = requiredScope
        self.requiredEnvironment = requiredEnvironment
        self.failureBehavior = failureBehavior
        self.machineSpecific = machineSpecific
        self.traceDerivedBenchmark = traceDerivedBenchmark
        self.note = note
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        benchmark = try container.decode(String.self, forKey: .benchmark)
        metric = try container.decode(String.self, forKey: .metric)
        unit = try container.decode(MeasurementUnit.self, forKey: .unit)
        statistic = try container.decodeIfPresent(StatisticKind.self, forKey: .statistic) ?? .median
        maximum = try container.decodeIfPresent(Double.self, forKey: .maximum)
        minimum = try container.decodeIfPresent(Double.self, forKey: .minimum)
        maximumRegressionFraction = try container.decodeIfPresent(Double.self, forKey: .maximumRegressionFraction)
        minimumMeasuredIterations = try container.decodeIfPresent(Int.self, forKey: .minimumMeasuredIterations)
        maximumFailedIterations = try container.decodeIfPresent(Int.self, forKey: .maximumFailedIterations)
        requiredMethod = try container.decodeIfPresent(MeasurementMethod.self, forKey: .requiredMethod)
        requiredScope = try container.decodeIfPresent(MeasurementScope.self, forKey: .requiredScope)
        requiredEnvironment = try container.decodeIfPresent(BudgetEnvironmentRequirement.self, forKey: .requiredEnvironment)
        failureBehavior = try container.decodeIfPresent(BudgetFailureBehavior.self, forKey: .failureBehavior) ?? .fail
        machineSpecific = try container.decodeIfPresent(Bool.self, forKey: .machineSpecific) ?? false
        traceDerivedBenchmark = try container.decodeIfPresent(Bool.self, forKey: .traceDerivedBenchmark) ?? false
        note = try container.decodeIfPresent(String.self, forKey: .note)
    }

    public func validated() throws -> PerformanceBudget {
        guard !id.isEmpty, !benchmark.isEmpty, !metric.isEmpty else {
            throw ApexError.configurationInvalid(reason: "a performance budget needs an id, a benchmark and a metric")
        }
        guard let descriptor = MetricCatalogue.descriptor(metric) else {
            throw ApexError.configurationInvalid(reason: "performance budget '\(id)': unknown metric '\(metric)'")
        }
        guard descriptor.unit == unit else {
            throw ApexError.configurationInvalid(
                reason: "performance budget '\(id)': metric '\(metric)' is measured in \(descriptor.unit.rawValue), and the budget states \(unit.rawValue). APEX does not convert units between a budget and a measurement"
            )
        }
        guard maximum != nil || minimum != nil || maximumRegressionFraction != nil
                || minimumMeasuredIterations != nil || maximumFailedIterations != nil else {
            throw ApexError.configurationInvalid(
                reason: "performance budget '\(id)' states no requirement, so it could never fail"
            )
        }
        for value in [maximum, minimum, maximumRegressionFraction].compactMap({ $0 }) where !value.isFinite {
            throw ApexError.configurationInvalid(reason: "performance budget '\(id)': thresholds must be finite numbers")
        }
        if let fraction = maximumRegressionFraction, fraction < 0 {
            throw ApexError.configurationInvalid(reason: "performance budget '\(id)': maximumRegressionFraction must not be negative")
        }
        return self
    }
}

public enum BudgetOutcome: String, Codable, Sendable, CaseIterable {
    case satisfied
    case violated
    /// The metric, the benchmark or the baseline the budget needs is not there.
    /// A budget whose evidence is missing is never satisfied.
    case notSatisfiedMissingEvidence = "not_satisfied_missing_evidence"
    /// The run's environment is not the one the budget is stated for.
    case environmentMismatch = "environment_mismatch"

    public var isSatisfied: Bool { self == .satisfied }
}

public struct BudgetEvaluation: Codable, Sendable, Equatable {
    public var budgetID: String
    public var benchmarkID: String
    public var metricID: String
    public var statistic: StatisticKind
    public var outcome: BudgetOutcome
    public var summary: String
    public var observedValue: Double?
    public var threshold: Double?
    public var unit: MeasurementUnit
    public var failureBehavior: BudgetFailureBehavior
    public var limitations: [String]

    public init(
        budgetID: String,
        benchmarkID: String,
        metricID: String,
        statistic: StatisticKind,
        outcome: BudgetOutcome,
        summary: String,
        observedValue: Double? = nil,
        threshold: Double? = nil,
        unit: MeasurementUnit,
        failureBehavior: BudgetFailureBehavior,
        limitations: [String] = []
    ) {
        self.budgetID = budgetID
        self.benchmarkID = benchmarkID
        self.metricID = metricID
        self.statistic = statistic
        self.outcome = outcome
        self.summary = summary
        self.observedValue = observedValue
        self.threshold = threshold
        self.unit = unit
        self.failureBehavior = failureBehavior
        self.limitations = limitations
    }

    /// True only where this evaluation must fail the gate.
    public var gates: Bool { !outcome.isSatisfied && failureBehavior == .fail }
}

public struct BudgetReport: Codable, Sendable, Equatable {
    public var runID: String
    /// Where this report came from: project, revision, inputs, policy, the
    /// producer and whether the run finished.
    ///
    /// Written by the CLI after the engine has produced the report, because
    /// the identity of the inputs needs a SHA-256 and no engine here may spawn
    /// the tool that computes one. Absent on a report written by an APEX older
    /// than this field, and a reader classifies that as legacy evidence rather
    /// than filling the fields in from whatever it is being compared against
    /// ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
    public var evidence: EvidenceEnvelope?
    public var baselineRunID: String?
    public var evaluations: [BudgetEvaluation]
    public var limitations: [String]

    public init(runID: String, baselineRunID: String? = nil, evaluations: [BudgetEvaluation], limitations: [String] = []) {
        self.runID = runID
        self.baselineRunID = baselineRunID
        self.evaluations = evaluations
        self.limitations = limitations
    }

    public var violations: [BudgetEvaluation] { evaluations.filter { !$0.outcome.isSatisfied } }

    /// Exit 2 when there is nothing to evaluate: a gate with no budget is not
    /// a gate, and reporting success for it is the failure this avoids.
    public var exitCode: ApexExitCode {
        if evaluations.isEmpty { return .usageError }
        return evaluations.contains(where: \.gates) ? .verificationFailed : .success
    }
}

/// Evaluates budgets against a run, and against a baseline where a budget
/// states a regression limit.
public enum BudgetEvaluator {
    public static func evaluate(
        budgets: [PerformanceBudget],
        run: BenchmarkRun,
        baseline: BenchmarkRun? = nil
    ) -> BudgetReport {
        var report = BudgetReport(runID: run.runID, baselineRunID: baseline?.runID, evaluations: [])
        if run.source == .importedExternal {
            report.limitations.append(
                "This run's measurements were imported from an external tool. APEX did not execute them, so these budget outcomes are only as good as that tool's report."
            )
        }
        for budget in budgets {
            report.evaluations.append(evaluateOne(budget: budget, run: run, baseline: baseline))
        }
        return report
    }

    static func evaluateOne(
        budget: PerformanceBudget,
        run: BenchmarkRun,
        baseline: BenchmarkRun?
    ) -> BudgetEvaluation {
        func missing(_ summary: String, _ limitations: [String] = []) -> BudgetEvaluation {
            BudgetEvaluation(
                budgetID: budget.id,
                benchmarkID: budget.benchmark,
                metricID: budget.metric,
                statistic: budget.statistic,
                outcome: .notSatisfiedMissingEvidence,
                summary: summary,
                unit: budget.unit,
                failureBehavior: budget.failureBehavior,
                limitations: limitations + ["A budget whose evidence is missing is not satisfied. Treating a missing sample as a pass is how a performance gate stops being one."]
            )
        }

        if let requirement = budget.requiredEnvironment {
            let reasons = requirement.mismatches(against: run.environment)
            if !reasons.isEmpty {
                return BudgetEvaluation(
                    budgetID: budget.id,
                    benchmarkID: budget.benchmark,
                    metricID: budget.metric,
                    statistic: budget.statistic,
                    outcome: .environmentMismatch,
                    summary: "Not evaluated: \(reasons.joined(separator: "; ")).",
                    unit: budget.unit,
                    failureBehavior: budget.failureBehavior,
                    limitations: ["An environment mismatch is not a pass: this budget established nothing about this run."]
                )
            }
        }

        guard let result = run.result(budget.benchmark) else {
            return missing("The run has no result for benchmark '\(budget.benchmark)'.")
        }
        if let minimum = budget.minimumMeasuredIterations, result.completedMeasuredIterations < minimum {
            return missing(
                "Only \(result.completedMeasuredIterations) measured iterations completed; the budget needs at least \(minimum).",
                ["A threshold checked against too few samples is not the threshold the budget states."]
            )
        }
        if let maximum = budget.maximumFailedIterations, result.failedMeasuredIterations > maximum {
            return BudgetEvaluation(
                budgetID: budget.id,
                benchmarkID: budget.benchmark,
                metricID: budget.metric,
                statistic: budget.statistic,
                outcome: .violated,
                summary: "\(result.failedMeasuredIterations) measured iterations failed; the budget allows at most \(maximum).",
                observedValue: Double(result.failedMeasuredIterations),
                threshold: Double(maximum),
                unit: .count,
                failureBehavior: budget.failureBehavior
            )
        }

        guard let statistics = result.recomputedStatistics().first(where: { $0.metricID == budget.metric }) else {
            return missing("Benchmark '\(budget.benchmark)' collected no observation of '\(budget.metric)'.")
        }
        if statistics.unit != budget.unit {
            return missing(
                "'\(budget.metric)' was measured in \(statistics.unit.rawValue) and the budget states \(budget.unit.rawValue).",
                ["APEX never converts between a budget's unit and a measurement's; the two have to agree."]
            )
        }
        if let method = budget.requiredMethod, statistics.method != method {
            return missing(
                "'\(budget.metric)' was measured by \(statistics.method.rawValue) and the budget requires \(method.rawValue)."
            )
        }
        if let scope = budget.requiredScope, statistics.scope != scope {
            return missing(
                "'\(budget.metric)' was measured at scope \(statistics.scope.rawValue) and the budget requires \(scope.rawValue).",
                ["A changed measurement scope is a different measurement, not the same one under another name."]
            )
        }
        guard statistics.sampleCount > 0, let observed = statistics.value(of: budget.statistic) else {
            return missing(
                "'\(budget.metric)' has no usable \(budget.statistic.rawValue) in this run (\(statistics.sampleCount) samples).",
                statistics.limitations
            )
        }

        var limitations = statistics.limitations
        if result.outcome.withholdsMeasurement {
            limitations.append("The benchmark's outcome was \(result.outcome.rawValue), so this budget is evaluated against an incomplete measurement.")
        }

        if let maximum = budget.maximum, observed > maximum {
            return violated(budget, observed: observed, threshold: maximum, limitations: limitations,
                            summary: "\(budget.metric) \(budget.statistic.rawValue) was \(PerformanceComparator.format(observed, unit: budget.unit)), above the budget's maximum of \(PerformanceComparator.format(maximum, unit: budget.unit)).")
        }
        if let minimum = budget.minimum, observed < minimum {
            return violated(budget, observed: observed, threshold: minimum, limitations: limitations,
                            summary: "\(budget.metric) \(budget.statistic.rawValue) was \(PerformanceComparator.format(observed, unit: budget.unit)), below the budget's minimum of \(PerformanceComparator.format(minimum, unit: budget.unit)).")
        }
        if let fraction = budget.maximumRegressionFraction {
            guard let baseline, let baselineResult = baseline.result(budget.benchmark),
                  let baselineStatistics = baselineResult.recomputedStatistics().first(where: { $0.metricID == budget.metric }),
                  baselineStatistics.sampleCount > 0,
                  let baselineValue = baselineStatistics.value(of: budget.statistic) else {
                return missing(
                    "The budget limits regression to \(String(format: "%.1f%%", fraction * 100)) and there is no baseline value for '\(budget.metric)' to measure it against.",
                    ["Create one with 'apex benchmark accept', after a run you are willing to be held to."]
                )
            }
            guard baselineStatistics.unit == statistics.unit, baselineStatistics.method == statistics.method,
                  baselineStatistics.scope == statistics.scope else {
                return missing("The baseline measured '\(budget.metric)' with a different unit, method or scope, so no regression fraction can be computed.")
            }
            guard baselineValue != 0 else {
                return missing("The baseline value for '\(budget.metric)' is zero, so a regression fraction is undefined.")
            }
            let preference = MetricCatalogue.descriptor(budget.metric)?.preference ?? .neither
            let signedChange = (observed - baselineValue) / baselineValue
            let regression = preference == .higherIsBetter ? -signedChange : signedChange
            if regression > fraction {
                return violated(
                    budget, observed: observed, threshold: baselineValue * (1 + fraction), limitations: limitations,
                    summary: String(
                        format: "%@ %@ regressed %.1f%% against the baseline (%@ → %@); the budget allows %.1f%%.",
                        budget.metric, budget.statistic.rawValue, regression * 100,
                        PerformanceComparator.format(baselineValue, unit: budget.unit),
                        PerformanceComparator.format(observed, unit: budget.unit),
                        fraction * 100
                    )
                )
            }
        }

        return BudgetEvaluation(
            budgetID: budget.id,
            benchmarkID: budget.benchmark,
            metricID: budget.metric,
            statistic: budget.statistic,
            outcome: .satisfied,
            summary: "\(budget.metric) \(budget.statistic.rawValue) was \(PerformanceComparator.format(observed, unit: budget.unit)) over \(statistics.sampleCount) samples, within the budget.",
            observedValue: observed,
            threshold: budget.maximum ?? budget.minimum,
            unit: budget.unit,
            failureBehavior: budget.failureBehavior,
            limitations: limitations
        )
    }

    private static func violated(
        _ budget: PerformanceBudget,
        observed: Double,
        threshold: Double,
        limitations: [String],
        summary: String
    ) -> BudgetEvaluation {
        BudgetEvaluation(
            budgetID: budget.id,
            benchmarkID: budget.benchmark,
            metricID: budget.metric,
            statistic: budget.statistic,
            outcome: .violated,
            summary: summary,
            observedValue: observed,
            threshold: threshold,
            unit: budget.unit,
            failureBehavior: budget.failureBehavior,
            limitations: limitations
        )
    }
}
