import ApexCore
import Foundation

/// What a comparison of one metric established.
public enum ComparisonOutcome: String, Codable, Sendable, CaseIterable {
    case improvement
    case regression
    /// Inside the configured tolerance.
    case withinTolerance = "within_tolerance"
    /// Outside the tolerance but no larger than the measured spread, so the
    /// difference cannot be told apart from noise.
    case inconclusive
    /// The two sides are not measurements of the same thing.
    case incomparable
    /// One side has no usable sample, so there is nothing to compare.
    case missingEvidence = "missing_evidence"

    /// Outcomes a reader must not summarise as "no regression".
    public var withholdsVerdict: Bool {
        self == .inconclusive || self == .incomparable || self == .missingEvidence
    }
}

/// How much difference is accepted before a comparison reports a change.
///
/// There is no universal default here. `relative: 0.10` is the value APEX uses
/// when a caller states nothing, and it is a starting point for a workload
/// nobody has characterised yet, not a standard.
public struct ComparisonTolerance: Codable, Sendable, Equatable {
    /// Fraction of the baseline value, such as 0.10 for ten per cent.
    public var relative: Double?
    /// Absolute difference in the metric's own unit.
    public var absolute: Double?

    public init(relative: Double? = 0.10, absolute: Double? = nil) {
        self.relative = relative
        self.absolute = absolute
    }

    public static let `default` = ComparisonTolerance()

    /// The threshold in the metric's unit, given the baseline value.
    /// `nil` when neither bound is usable, which makes every difference
    /// outside the noise floor a change.
    func threshold(baselineValue: Double) -> Double? {
        var candidates: [Double] = []
        if let relative, relative >= 0 { candidates.append(abs(baselineValue) * relative) }
        if let absolute, absolute >= 0 { candidates.append(absolute) }
        return candidates.max()
    }
}

public struct MetricComparison: Codable, Sendable, Equatable {
    public var metricID: String
    public var statistic: StatisticKind
    public var outcome: ComparisonOutcome
    public var unit: MeasurementUnit?
    public var baselineValue: Double?
    public var currentValue: Double?
    public var absoluteDifference: Double?
    /// `nil` when the baseline value is zero, where a ratio is undefined.
    public var relativeDifference: Double?
    public var baselineSampleCount: Int
    public var currentSampleCount: Int
    /// The spread the difference had to clear, in the metric's unit.
    public var noiseFloor: Double?
    public var toleranceThreshold: Double?
    public var limitations: [String]

    public init(
        metricID: String,
        statistic: StatisticKind,
        outcome: ComparisonOutcome,
        unit: MeasurementUnit? = nil,
        baselineValue: Double? = nil,
        currentValue: Double? = nil,
        absoluteDifference: Double? = nil,
        relativeDifference: Double? = nil,
        baselineSampleCount: Int = 0,
        currentSampleCount: Int = 0,
        noiseFloor: Double? = nil,
        toleranceThreshold: Double? = nil,
        limitations: [String] = []
    ) {
        self.metricID = metricID
        self.statistic = statistic
        self.outcome = outcome
        self.unit = unit
        self.baselineValue = baselineValue
        self.currentValue = currentValue
        self.absoluteDifference = absoluteDifference
        self.relativeDifference = relativeDifference
        self.baselineSampleCount = baselineSampleCount
        self.currentSampleCount = currentSampleCount
        self.noiseFloor = noiseFloor
        self.toleranceThreshold = toleranceThreshold
        self.limitations = limitations
    }
}

public struct BenchmarkComparison: Codable, Sendable, Equatable {
    public var benchmarkID: String
    public var outcome: ComparisonOutcome
    public var summary: String
    public var metrics: [MetricComparison]
    public var workloadMismatches: [String]
    public var limitations: [String]

    public init(
        benchmarkID: String,
        outcome: ComparisonOutcome,
        summary: String,
        metrics: [MetricComparison] = [],
        workloadMismatches: [String] = [],
        limitations: [String] = []
    ) {
        self.benchmarkID = benchmarkID
        self.outcome = outcome
        self.summary = summary
        self.metrics = metrics
        self.workloadMismatches = workloadMismatches
        self.limitations = limitations
    }
}

public struct PerformanceComparison: Codable, Sendable, Equatable {
    public var baselineRunID: String
    public var currentRunID: String
    public var statistic: StatisticKind
    public var tolerance: ComparisonTolerance
    public var environmentBlockers: [String]
    public var environmentNotes: [String]
    public var benchmarks: [BenchmarkComparison]
    /// Benchmarks the baseline measured and the current run did not.
    public var benchmarksMissingFromCurrent: [String]
    /// Benchmarks only the current run measured. Not a regression, and not
    /// counted as an improvement either.
    public var benchmarksNewInCurrent: [String]
    public var limitations: [String]

    public init(
        baselineRunID: String,
        currentRunID: String,
        statistic: StatisticKind,
        tolerance: ComparisonTolerance,
        environmentBlockers: [String] = [],
        environmentNotes: [String] = [],
        benchmarks: [BenchmarkComparison] = [],
        benchmarksMissingFromCurrent: [String] = [],
        benchmarksNewInCurrent: [String] = [],
        limitations: [String] = []
    ) {
        self.baselineRunID = baselineRunID
        self.currentRunID = currentRunID
        self.statistic = statistic
        self.tolerance = tolerance
        self.environmentBlockers = environmentBlockers
        self.environmentNotes = environmentNotes
        self.benchmarks = benchmarks
        self.benchmarksMissingFromCurrent = benchmarksMissingFromCurrent
        self.benchmarksNewInCurrent = benchmarksNewInCurrent
        self.limitations = limitations
    }

    public var regressions: [BenchmarkComparison] { benchmarks.filter { $0.outcome == .regression } }
    public var improvements: [BenchmarkComparison] { benchmarks.filter { $0.outcome == .improvement } }

    /// Exit 1 for a regression, for lost coverage, and for anything that
    /// withholds a verdict. Coverage loss gates for the same reason
    /// `apex diff` gates on it: a benchmark that stopped running cannot be
    /// read as a benchmark that got faster.
    public var exitCode: ApexExitCode {
        if !benchmarksMissingFromCurrent.isEmpty { return .verificationFailed }
        if !environmentBlockers.isEmpty { return .verificationFailed }
        if benchmarks.contains(where: { $0.outcome == .regression || $0.outcome.withholdsVerdict }) {
            return .verificationFailed
        }
        return .success
    }
}

/// Compares two benchmark runs, metric by metric.
///
/// The rules are stated rather than tuned:
///
/// 1. A metric with no usable sample on either side is `missing_evidence`. It
///    is never an improvement, however good the other side looks.
/// 2. Two sides must agree on unit, measurement method and measurement scope.
///    Any disagreement is `incomparable`; a changed scope is a different
///    measurement wearing the same metric id.
/// 3. The workload identity must match, including its version and build
///    configuration. A debug baseline and a release current run are
///    `incomparable` rather than an eighty-per-cent improvement.
/// 4. A difference no larger than the tolerance is `within_tolerance`.
/// 5. A difference larger than the tolerance but no larger than the measured
///    spread is `inconclusive`. A lower median is not an improvement on its own.
/// 6. Only past both thresholds does the metric's own preference decide
///    between `improvement` and `regression`. A metric whose preference is
///    `neither` reports `inconclusive` with the difference recorded, because
///    APEX has no basis for calling it either way.
public enum PerformanceComparator {
    public static func compare(
        baseline: BenchmarkRun,
        current: BenchmarkRun,
        statistic: StatisticKind = .median,
        tolerance: ComparisonTolerance = .default
    ) -> PerformanceComparison {
        var comparison = PerformanceComparison(
            baselineRunID: baseline.runID,
            currentRunID: current.runID,
            statistic: statistic,
            tolerance: tolerance,
            environmentBlockers: current.environment.blockingDifferences(from: baseline.environment),
            environmentNotes: current.environment.notableDifferences(from: baseline.environment)
        )

        if baseline.source != current.source {
            comparison.limitations.append(
                "The baseline was \(baseline.source.rawValue) and the current run was \(current.source.rawValue); an imported measurement and one APEX executed were not produced the same way."
            )
        }
        if !comparison.environmentBlockers.isEmpty {
            comparison.limitations.append(
                "The two runs are on incompatible environments (\(comparison.environmentBlockers.joined(separator: "; "))), so every metric below is reported as incomparable."
            )
        }
        if !comparison.environmentNotes.isEmpty {
            comparison.limitations.append(
                "The environments differ in ways that change how much the numbers are worth: \(comparison.environmentNotes.joined(separator: "; ")). Two hosts are not equivalent because both name the same operating system."
            )
        }

        let baselineIDs = baseline.results.map(\.benchmarkID)
        let currentIDs = Set(current.results.map(\.benchmarkID))
        comparison.benchmarksMissingFromCurrent = baselineIDs.filter { !currentIDs.contains($0) }
        comparison.benchmarksNewInCurrent = current.results.map(\.benchmarkID).filter { id in
            !baselineIDs.contains(id)
        }
        if !comparison.benchmarksMissingFromCurrent.isEmpty {
            comparison.limitations.append(
                "\(comparison.benchmarksMissingFromCurrent.count) benchmark(s) the baseline measured did not run here: \(comparison.benchmarksMissingFromCurrent.joined(separator: ", ")). Fewer benchmarks is lost coverage, not an improvement."
            )
        }
        if !comparison.benchmarksNewInCurrent.isEmpty {
            comparison.limitations.append(
                "\(comparison.benchmarksNewInCurrent.count) benchmark(s) have no baseline and are reported without a verdict: \(comparison.benchmarksNewInCurrent.joined(separator: ", "))."
            )
        }

        for baselineResult in baseline.results {
            guard let currentResult = current.result(baselineResult.benchmarkID) else {
                comparison.benchmarks.append(BenchmarkComparison(
                    benchmarkID: baselineResult.benchmarkID,
                    outcome: .missingEvidence,
                    summary: "The baseline measured this benchmark; the current run has no result for it.",
                    limitations: ["A benchmark that stopped running establishes nothing about the change."]
                ))
                continue
            }
            comparison.benchmarks.append(compareOne(
                baseline: baselineResult,
                current: currentResult,
                statistic: statistic,
                tolerance: tolerance,
                environmentBlocked: !comparison.environmentBlockers.isEmpty
            ))
        }
        return comparison
    }

    static func compareOne(
        baseline: BenchmarkResult,
        current: BenchmarkResult,
        statistic: StatisticKind,
        tolerance: ComparisonTolerance,
        environmentBlocked: Bool
    ) -> BenchmarkComparison {
        let mismatches = current.workload.mismatches(against: baseline.workload)
        var limitations: [String] = []

        if current.completedMeasuredIterations == 0 {
            return BenchmarkComparison(
                benchmarkID: baseline.benchmarkID,
                outcome: .missingEvidence,
                summary: "No measured iteration of the current run completed (\(current.outcome.rawValue)), so nothing here can be compared.",
                workloadMismatches: mismatches,
                limitations: ["A workload that stopped completing is never reported as an improvement."]
            )
        }
        if environmentBlocked || !mismatches.isEmpty {
            return BenchmarkComparison(
                benchmarkID: baseline.benchmarkID,
                outcome: .incomparable,
                summary: environmentBlocked
                    ? "The two runs are on incompatible environments."
                    : "The workload is not the same one: \(mismatches.joined(separator: "; ")).",
                workloadMismatches: mismatches,
                limitations: ["APEX refuses to compare two different workloads rather than report a difference nobody can act on."]
            )
        }
        if current.completedMeasuredIterations < baseline.completedMeasuredIterations {
            limitations.append(
                "The current run completed \(current.completedMeasuredIterations) measured iterations against the baseline's \(baseline.completedMeasuredIterations); the comparison rests on fewer samples than the baseline did."
            )
        }
        if current.failedMeasuredIterations > 0 || baseline.failedMeasuredIterations > 0 {
            limitations.append(
                "Failed measured iterations are in the evidence and excluded from the statistics: \(baseline.failedMeasuredIterations) in the baseline, \(current.failedMeasuredIterations) here."
            )
        }
        if !current.missingRequiredMetrics.isEmpty {
            limitations.append(
                "Required metrics missing from the current run: \(current.missingRequiredMetrics.joined(separator: ", "))."
            )
        }

        let baselineStatistics = baseline.recomputedStatistics()
        let currentStatistics = current.recomputedStatistics()
        var metrics: [MetricComparison] = []
        for baselineMetric in baselineStatistics {
            let currentMetric = currentStatistics.first { $0.metricID == baselineMetric.metricID }
            metrics.append(compareMetric(
                baseline: baselineMetric,
                current: currentMetric,
                statistic: statistic,
                tolerance: tolerance
            ))
        }
        for currentMetric in currentStatistics where !baselineStatistics.contains(where: { $0.metricID == currentMetric.metricID }) {
            metrics.append(MetricComparison(
                metricID: currentMetric.metricID,
                statistic: statistic,
                outcome: .missingEvidence,
                unit: currentMetric.unit,
                currentValue: currentMetric.value(of: statistic),
                currentSampleCount: currentMetric.sampleCount,
                limitations: ["The baseline has no sample of this metric, so there is nothing to compare it with."]
            ))
        }

        let outcome = benchmarkOutcome(from: metrics)
        return BenchmarkComparison(
            benchmarkID: baseline.benchmarkID,
            outcome: outcome,
            summary: summary(for: outcome, metrics: metrics, statistic: statistic),
            metrics: metrics,
            workloadMismatches: mismatches,
            limitations: limitations
        )
    }

    static func compareMetric(
        baseline: MetricStatistics,
        current: MetricStatistics?,
        statistic: StatisticKind,
        tolerance: ComparisonTolerance
    ) -> MetricComparison {
        guard let current else {
            return MetricComparison(
                metricID: baseline.metricID,
                statistic: statistic,
                outcome: .missingEvidence,
                unit: baseline.unit,
                baselineValue: baseline.value(of: statistic),
                baselineSampleCount: baseline.sampleCount,
                limitations: ["The current run collected no observation of this metric at all."]
            )
        }
        var limitations: [String] = []
        if current.unit != baseline.unit || current.method != baseline.method || current.scope != baseline.scope {
            var fields: [String] = []
            if current.unit != baseline.unit { fields.append("unit (\(baseline.unit.rawValue) → \(current.unit.rawValue))") }
            if current.method != baseline.method { fields.append("measurement method (\(baseline.method.rawValue) → \(current.method.rawValue))") }
            if current.scope != baseline.scope { fields.append("measurement scope (\(baseline.scope.rawValue) → \(current.scope.rawValue))") }
            return MetricComparison(
                metricID: baseline.metricID,
                statistic: statistic,
                outcome: .incomparable,
                unit: baseline.unit,
                baselineValue: baseline.value(of: statistic),
                currentValue: current.value(of: statistic),
                baselineSampleCount: baseline.sampleCount,
                currentSampleCount: current.sampleCount,
                limitations: ["These are not two measurements of the same quantity: \(fields.joined(separator: "; "))."]
            )
        }
        guard baseline.sampleCount > 0, current.sampleCount > 0,
              let baselineValue = baseline.value(of: statistic),
              let currentValue = current.value(of: statistic) else {
            return MetricComparison(
                metricID: baseline.metricID,
                statistic: statistic,
                outcome: .missingEvidence,
                unit: baseline.unit,
                baselineValue: baseline.value(of: statistic),
                currentValue: current.value(of: statistic),
                baselineSampleCount: baseline.sampleCount,
                currentSampleCount: current.sampleCount,
                limitations: ["One side has no usable sample of \(baseline.metricID) under the \(statistic.rawValue) statistic, so no difference can be stated."]
            )
        }

        let difference = currentValue - baselineValue
        let relative: Double? = baselineValue == 0 ? nil : difference / baselineValue
        if baselineValue == 0 {
            limitations.append("The baseline value is zero, so a relative difference is undefined and only the absolute difference is reported.")
        }
        let threshold = tolerance.threshold(baselineValue: baselineValue)
        let noise = [baseline.noiseFloor, current.noiseFloor].compactMap { $0 }.max()
        if noise == nil {
            limitations.append("Neither side has a usable spread, so the difference could not be checked against measurement noise.")
        }

        var outcome: ComparisonOutcome
        if let threshold, abs(difference) <= threshold {
            outcome = .withinTolerance
        } else if let noise, abs(difference) <= noise {
            outcome = .inconclusive
            limitations.append("The difference is no larger than the measured spread, so it cannot be told apart from run-to-run variation.")
        } else {
            let preference = MetricCatalogue.descriptor(baseline.metricID)?.preference ?? .neither
            switch preference {
            case .lowerIsBetter:
                outcome = difference < 0 ? .improvement : .regression
            case .higherIsBetter:
                outcome = difference > 0 ? .improvement : .regression
            case .neither:
                outcome = .inconclusive
                limitations.append("This metric has no better direction, so a change in it is a signal to investigate rather than an improvement or a regression.")
            }
        }
        if current.sampleCount < 2 || baseline.sampleCount < 2 {
            limitations.append("A side with fewer than two samples has no spread; this comparison rests on \(baseline.sampleCount) baseline and \(current.sampleCount) current samples.")
        }

        return MetricComparison(
            metricID: baseline.metricID,
            statistic: statistic,
            outcome: outcome,
            unit: baseline.unit,
            baselineValue: baselineValue,
            currentValue: currentValue,
            absoluteDifference: difference,
            relativeDifference: relative,
            baselineSampleCount: baseline.sampleCount,
            currentSampleCount: current.sampleCount,
            noiseFloor: noise,
            toleranceThreshold: threshold,
            limitations: limitations + baseline.limitations.map { "baseline: \($0)" } + current.limitations.map { "current: \($0)" }
        )
    }

    /// The benchmark's verdict is the worst of its metrics', and an
    /// improvement needs every metric to be an improvement or inside the
    /// tolerance, with at least one improvement among them.
    static func benchmarkOutcome(from metrics: [MetricComparison]) -> ComparisonOutcome {
        guard !metrics.isEmpty else { return .missingEvidence }
        if metrics.contains(where: { $0.outcome == .regression }) { return .regression }
        if metrics.contains(where: { $0.outcome == .incomparable }) { return .incomparable }
        if metrics.contains(where: { $0.outcome == .missingEvidence }) { return .missingEvidence }
        if metrics.contains(where: { $0.outcome == .improvement }) { return .improvement }
        if metrics.contains(where: { $0.outcome == .inconclusive }) { return .inconclusive }
        return .withinTolerance
    }

    static func summary(for outcome: ComparisonOutcome, metrics: [MetricComparison], statistic: StatisticKind) -> String {
        let leading = metrics.first { $0.outcome == outcome } ?? metrics.first
        guard let leading, let baseline = leading.baselineValue, let current = leading.currentValue else {
            switch outcome {
            case .missingEvidence: return "Evidence is missing on at least one side, so no difference is stated."
            case .incomparable: return "These two runs are not comparable."
            default: return "No metric carried a value on both sides."
            }
        }
        let change = leading.relativeDifference.map { String(format: "%+.1f%%", $0 * 100) } ?? "an undefined relative change"
        let detail = "\(leading.metricID) \(statistic.rawValue) \(format(baseline, unit: leading.unit)) → \(format(current, unit: leading.unit)) (\(change))"
        switch outcome {
        case .improvement: return "Improvement: \(detail)."
        case .regression: return "Regression: \(detail)."
        case .withinTolerance: return "Within tolerance: \(detail)."
        case .inconclusive: return "Inconclusive: \(detail); the difference is not larger than the measured spread."
        case .incomparable: return "Incomparable: \(detail) were not measured the same way."
        case .missingEvidence: return "Missing evidence: \(detail)."
        }
    }

    /// Display rounding only. Raw observations keep full precision in the
    /// evidence, and every statistic is computed from those.
    public static func format(_ value: Double, unit: MeasurementUnit?) -> String {
        switch unit {
        case .seconds:
            if value < 1 { return String(format: "%.3f ms", value * 1000) }
            return String(format: "%.4f s", value)
        case .bytes:
            if value >= 1_048_576 { return String(format: "%.2f MiB", value / 1_048_576) }
            if value >= 1024 { return String(format: "%.1f KiB", value / 1024) }
            return String(format: "%.0f B", value)
        case .fraction:
            return String(format: "%.4f", value)
        case .count, .blocks512, .none:
            // A count below one is still a real quantity: a noise floor of
            // 0.55 page faults rounded to "1" made a regression against a
            // difference of 1 read as a contradiction.
            if value != 0, abs(value) < 1 { return String(format: "%.2f", value) }
            return String(format: "%.0f", value)
        }
    }
}
