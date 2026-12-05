import ApexCore
import Foundation

/// The statistics a budget or a comparison may be stated against.
public enum StatisticKind: String, Codable, Sendable, CaseIterable {
    case minimum
    case maximum
    case mean
    case median
    case standardDeviation = "standard_deviation"
    case medianAbsoluteDeviation = "median_absolute_deviation"
    case p75
    case p90
    case p95
    case p99

    public static func parse(_ raw: String) throws -> StatisticKind {
        guard let kind = StatisticKind(rawValue: raw) else {
            throw ApexError.invalidArgument(
                "unknown statistic '\(raw)'. Available: " + StatisticKind.allCases.map(\.rawValue).joined(separator: ", ")
            )
        }
        return kind
    }

    /// The fraction a percentile kind stands for, or `nil` for the others.
    public var percentile: Double? {
        switch self {
        case .p75: return 0.75
        case .p90: return 0.90
        case .p95: return 0.95
        case .p99: return 0.99
        default: return nil
        }
    }
}

/// A descriptive summary of the measured samples of one metric.
///
/// Raw observations are never replaced by this: every iteration stays in the
/// evidence, and a summary is recomputed from them rather than trusted.
public struct MetricStatistics: Codable, Sendable, Equatable {
    public var metricID: String
    public var unit: MeasurementUnit
    public var method: MeasurementMethod
    public var scope: MeasurementScope
    /// Samples admitted to the summary.
    public var sampleCount: Int
    /// Samples that arrived and were rejected as invalid. Never silently dropped.
    public var rejectedSampleCount: Int
    /// Iterations where the metric had no value at all, by reason.
    public var absentSampleCounts: [String: Int]
    public var minimum: Double?
    public var maximum: Double?
    public var mean: Double?
    public var median: Double?
    public var standardDeviation: Double?
    public var medianAbsoluteDeviation: Double?
    public var p75: Double?
    public var p90: Double?
    public var p95: Double?
    public var p99: Double?
    /// Standard deviation divided by the mean. `nil` when the mean is zero.
    public var coefficientOfVariation: Double?
    public var limitations: [String]

    public init(
        metricID: String,
        unit: MeasurementUnit,
        method: MeasurementMethod,
        scope: MeasurementScope,
        sampleCount: Int,
        rejectedSampleCount: Int = 0,
        absentSampleCounts: [String: Int] = [:],
        minimum: Double? = nil,
        maximum: Double? = nil,
        mean: Double? = nil,
        median: Double? = nil,
        standardDeviation: Double? = nil,
        medianAbsoluteDeviation: Double? = nil,
        p75: Double? = nil,
        p90: Double? = nil,
        p95: Double? = nil,
        p99: Double? = nil,
        coefficientOfVariation: Double? = nil,
        limitations: [String] = []
    ) {
        self.metricID = metricID
        self.unit = unit
        self.method = method
        self.scope = scope
        self.sampleCount = sampleCount
        self.rejectedSampleCount = rejectedSampleCount
        self.absentSampleCounts = absentSampleCounts
        self.minimum = minimum
        self.maximum = maximum
        self.mean = mean
        self.median = median
        self.standardDeviation = standardDeviation
        self.medianAbsoluteDeviation = medianAbsoluteDeviation
        self.p75 = p75
        self.p90 = p90
        self.p95 = p95
        self.p99 = p99
        self.coefficientOfVariation = coefficientOfVariation
        self.limitations = limitations
    }

    public func value(of kind: StatisticKind) -> Double? {
        switch kind {
        case .minimum: return minimum
        case .maximum: return maximum
        case .mean: return mean
        case .median: return median
        case .standardDeviation: return standardDeviation
        case .medianAbsoluteDeviation: return medianAbsoluteDeviation
        case .p75: return p75
        case .p90: return p90
        case .p95: return p95
        case .p99: return p99
        }
    }

    /// The spread a difference has to clear before it is called a change.
    ///
    /// `1.4826 * MAD` is the consistency-corrected robust estimator of the
    /// standard deviation for normally distributed data; the sample standard
    /// deviation is the fallback when MAD is zero, which happens whenever more
    /// than half the samples are identical.
    public var noiseFloor: Double? {
        if let mad = medianAbsoluteDeviation, mad > 0 { return 1.4826 * mad }
        if let deviation = standardDeviation, deviation > 0 { return deviation }
        return nil
    }
}

/// Descriptive statistics, computed the same way every time.
///
/// Every definition here is stated rather than implied, because a comparison
/// between a median computed two ways is not a comparison:
///
/// - **Standard deviation** is the *sample* standard deviation, with Bessel's
///   correction (divided by `n - 1`). It is `nil` for fewer than two samples,
///   never zero.
/// - **Median** of an even number of samples is the mean of the two middle
///   values.
/// - **Percentiles** use linear interpolation between closest ranks on the
///   sorted sample — the method commonly labelled R-7, and the one
///   spreadsheets call `PERCENTILE.INC`: for fraction `p` and `n` samples the
///   rank is `h = (n - 1) * p`, and the value is
///   `x[floor(h)] + (h - floor(h)) * (x[floor(h) + 1] - x[floor(h)])`.
/// - **Median absolute deviation** is `median(|x - median(x)|)`, with no scale
///   factor applied to the stored value.
///
/// Nothing here performs an inference test. A difference is never labelled
/// statistically significant, because with the sample sizes a local benchmark
/// suite produces that label would mean less than the numbers it hides.
public enum DescriptiveStatistics {
    /// Tail percentiles need enough samples for the tail to contain one.
    /// Below these counts the value is still reported, with a limitation, so
    /// nobody reads an interpolation between the top two samples as a p99.
    public static let minimumSamplesForP95 = 20
    public static let minimumSamplesForP99 = 100

    public static func percentile(_ fraction: Double, ofSorted sorted: [Double]) -> Double? {
        guard !sorted.isEmpty, fraction >= 0, fraction <= 1 else { return nil }
        if sorted.count == 1 { return sorted[0] }
        let rank = (Double(sorted.count) - 1) * fraction
        let lower = Int(rank.rounded(.down))
        let remainder = rank - Double(lower)
        if lower >= sorted.count - 1 { return sorted[sorted.count - 1] }
        return sorted[lower] + remainder * (sorted[lower + 1] - sorted[lower])
    }

    public static func median(ofSorted sorted: [Double]) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Summarizes the observations of one metric across a set of iterations.
    ///
    /// Observations that carry no value are counted by reason rather than
    /// treated as zero, and an invalid one is counted rather than discarded.
    public static func summarize(
        metricID: String,
        observations: [MetricObservation]
    ) -> MetricStatistics? {
        guard let first = observations.first else { return nil }
        var samples: [Double] = []
        var rejected = 0
        var absent: [String: Int] = [:]
        var unitMismatch = false
        var methodMismatch = false
        var scopeMismatch = false

        for observation in observations {
            if observation.unit != first.unit { unitMismatch = true }
            if observation.method != first.method { methodMismatch = true }
            if observation.scope != first.scope { scopeMismatch = true }
            switch observation.provenance {
            case .invalid:
                rejected += 1
            case _ where observation.provenance.isStatisticalSample:
                if let value = observation.value, value.isFinite {
                    samples.append(value)
                } else {
                    rejected += 1
                }
            default:
                absent[observation.provenance.rawValue, default: 0] += 1
            }
        }

        var limitations: [String] = []
        if unitMismatch || methodMismatch || scopeMismatch {
            let fields = [
                unitMismatch ? "unit" : nil,
                methodMismatch ? "measurement method" : nil,
                scopeMismatch ? "measurement scope" : nil,
            ].compactMap { $0 }
            limitations.append(
                "Observations of \(metricID) did not agree on \(fields.joined(separator: ", ")); the summary is reported under the first iteration's and must not be compared with another run."
            )
        }
        if rejected > 0 {
            limitations.append("\(rejected) sample\(rejected == 1 ? " was" : "s were") rejected as not a usable \(first.unit.rawValue) value and are excluded from every statistic here.")
        }
        for (reason, count) in absent.sorted(by: { $0.key < $1.key }) {
            limitations.append("\(count) iteration\(count == 1 ? "" : "s") produced no value for \(metricID): \(reason).")
        }

        guard !samples.isEmpty else {
            limitations.append("No usable sample of \(metricID) was collected, so this metric establishes nothing about this workload.")
            return MetricStatistics(
                metricID: metricID,
                unit: first.unit,
                method: first.method,
                scope: first.scope,
                sampleCount: 0,
                rejectedSampleCount: rejected,
                absentSampleCounts: absent,
                limitations: limitations
            )
        }

        let sorted = samples.sorted()
        let count = Double(samples.count)
        let total = samples.reduce(0, +)
        let mean = total / count
        let medianValue = median(ofSorted: sorted)

        var deviation: Double?
        if samples.count >= 2 {
            let sumOfSquares = samples.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
            deviation = (sumOfSquares / (count - 1)).squareRoot()
        } else {
            limitations.append("A single sample has no spread, so no standard deviation, deviation-based tolerance or variability indicator is reported for \(metricID).")
        }

        var mad: Double?
        if let medianValue {
            let absolute = samples.map { abs($0 - medianValue) }.sorted()
            mad = median(ofSorted: absolute)
        }

        let variation: Double? = {
            guard let deviation, mean != 0 else { return nil }
            return deviation / mean
        }()

        if samples.count < minimumSamplesForP95 {
            limitations.append("p95 and p99 are interpolated from \(samples.count) samples, which is fewer than the \(minimumSamplesForP95) a 95th percentile needs to contain a real observation; read them as the top of this sample, not as a tail estimate.")
        } else if samples.count < minimumSamplesForP99 {
            limitations.append("p99 is interpolated from \(samples.count) samples, fewer than the \(minimumSamplesForP99) a 99th percentile needs to contain a real observation.")
        }

        return MetricStatistics(
            metricID: metricID,
            unit: first.unit,
            method: first.method,
            scope: first.scope,
            sampleCount: samples.count,
            rejectedSampleCount: rejected,
            absentSampleCounts: absent,
            minimum: sorted.first,
            maximum: sorted.last,
            mean: mean,
            median: medianValue,
            standardDeviation: deviation,
            medianAbsoluteDeviation: mad,
            p75: percentile(0.75, ofSorted: sorted),
            p90: percentile(0.90, ofSorted: sorted),
            p95: percentile(0.95, ofSorted: sorted),
            p99: percentile(0.99, ofSorted: sorted),
            coefficientOfVariation: variation,
            limitations: limitations
        )
    }
}
