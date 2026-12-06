import ApexCore
import ApexPerformance
import Foundation

/// Renders benchmark evidence, comparisons and budget outcomes.
///
/// Rendering identical stored evidence twice produces identical text: nothing
/// here reads a clock, a path or the environment. Values are rounded for
/// display only, and the raw observations in the record keep their full
/// precision.
public struct BenchmarkRenderer: Sendable {
    public let style: ReportRenderer.Style

    public init(style: ReportRenderer.Style) {
        self.style = style
    }

    public static func label(for outcome: BenchmarkOutcome) -> String {
        switch outcome {
        case .measured: return "MEASURED"
        case .partiallyMeasured: return "PARTIAL"
        case .failed: return "FAILED"
        case .notExecuted: return "NOT RUN"
        case .unsupported: return "UNSUPPORTED"
        case .infrastructureError: return "APEX ERROR"
        }
    }

    public static func label(for outcome: ComparisonOutcome) -> String {
        switch outcome {
        case .improvement: return "IMPROVED"
        case .regression: return "REGRESSED"
        case .withinTolerance: return "WITHIN TOLERANCE"
        case .inconclusive: return "INCONCLUSIVE"
        case .incomparable: return "INCOMPARABLE"
        case .missingEvidence: return "MISSING EVIDENCE"
        }
    }

    public static func label(for outcome: BudgetOutcome) -> String {
        switch outcome {
        case .satisfied: return "SATISFIED"
        case .violated: return "VIOLATED"
        case .notSatisfiedMissingEvidence: return "MISSING EVIDENCE"
        case .environmentMismatch: return "ENVIRONMENT MISMATCH"
        }
    }

    // MARK: a run

    public func terminal(_ run: BenchmarkRun) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(run.apexVersion) — benchmark evidence")
        lines.append("Project:  \(run.projectName) (\(run.projectRoot))")
        lines.append("Run:      \(run.runID) at \(FindingsRenderer.timestamp(run.generatedAt))")
        lines.append("Source:   \(run.source.rawValue)\(run.externalTool.map { " — \($0.name)\($0.version.map { v in " \(v)" } ?? "")" } ?? "")")
        lines.append("")
        lines += environmentLines(run.environment)
        lines.append("")

        lines.append("Benchmarks (\(run.results.count))")
        if run.results.isEmpty {
            lines.append("  none")
        }
        for result in run.results {
            lines.append("  \(Self.label(for: result.outcome).padded(to: 12)) \(result.benchmarkID)")
            lines.append("    \(result.summary)")
            lines.append("    workload:   \(result.workload.digest) v\(result.workload.workloadVersion), \(result.workload.buildConfiguration.rawValue)")
            if let command = result.command {
                lines.append("    command:    \(command.executable) \(command.arguments.joined(separator: " "))")
            }
            lines.append("    iterations: \(result.completedWarmupIterations)/\(result.requestedWarmupIterations) warmup, \(result.completedMeasuredIterations)/\(result.requestedMeasuredIterations) measured, \(result.failedMeasuredIterations) failed")
            for statistics in result.statistics.sorted(by: { $0.metricID < $1.metricID }) {
                lines.append("    \(statistics.metricID.padded(to: 26)) \(statisticsLine(statistics))")
                if style.verbose {
                    for limitation in statistics.limitations {
                        lines.append("      - \(limitation)")
                    }
                }
            }
            if !result.missingRequiredMetrics.isEmpty {
                lines.append("    required metrics with no usable sample: \(result.missingRequiredMetrics.joined(separator: ", "))")
            }
            for iteration in result.iterations where !iteration.outcome.isSuccess {
                lines.append("    \(iteration.role.rawValue) \(iteration.index): \(iteration.outcome.rawValue)\(iteration.note.map { " — \($0)" } ?? "")")
            }
            for artifact in result.artifacts {
                lines.append("    artifact:   \(artifact.path) (\(artifact.byteCount ?? 0) bytes)")
            }
            for limitation in result.limitations {
                lines.append("    ! \(limitation)")
            }
            lines.append("")
        }

        if !run.limitations.isEmpty {
            lines.append("What this run does not establish")
            for limitation in run.limitations {
                lines.append("  - \(limitation)")
            }
        }
        return lines.joinedDocument()
    }

    func statisticsLine(_ statistics: MetricStatistics) -> String {
        guard statistics.sampleCount > 0 else {
            let absent = statistics.absentSampleCounts.sorted { $0.key < $1.key }
                .map { "\($0.value) \($0.key)" }.joined(separator: ", ")
            return "no usable sample (\(absent.isEmpty ? "\(statistics.rejectedSampleCount) rejected" : absent))"
        }
        func value(_ number: Double?) -> String {
            number.map { PerformanceComparator.format($0, unit: statistics.unit) } ?? "-"
        }
        var text = "n=\(statistics.sampleCount) median \(value(statistics.median)) mean \(value(statistics.mean)) min \(value(statistics.minimum)) max \(value(statistics.maximum))"
        if let variation = statistics.coefficientOfVariation {
            text += String(format: " cv %.1f%%", variation * 100)
        }
        if statistics.rejectedSampleCount > 0 {
            text += " (\(statistics.rejectedSampleCount) rejected)"
        }
        return text
    }

    func environmentLines(_ environment: EnvironmentIdentity) -> [TerminalLine] {
        var lines: [TerminalLine] = ["Environment"]
        lines.append("  os:           \(environment.operatingSystem)\(environment.operatingSystemVersion.map { " — \($0)" } ?? "")")
        lines.append("  kernel:       \(environment.kernelRelease ?? "unknown")")
        lines.append("  architecture: \(environment.architecture)")
        lines.append("  cpu:          \(environment.cpuModel ?? "unknown") × \(environment.logicalCPUCount.map(String.init) ?? "unknown")")
        lines.append("  memory:       \(environment.memoryTotalBytes.map { PerformanceComparator.format(Double($0), unit: .bytes) } ?? "unknown")")
        if environment.containerLimitsObserved {
            let memory = environment.containerMemoryLimitBytes.map { PerformanceComparator.format(Double($0), unit: .bytes) } ?? "unlimited"
            let cpu = environment.containerCPUQuotaCores.map { String(format: "%.2f cores", $0) } ?? "unlimited"
            lines.append("  cgroup:       memory \(memory), cpu \(cpu)")
        } else {
            lines.append("  cgroup:       not observable")
        }
        lines.append("  toolchain:    \(environment.toolchain?.versionDescription ?? "not recorded")")
        lines.append("  build:        \(environment.buildConfiguration.rawValue)")
        lines.append("  revision:     \(environment.sourceRevision ?? "unknown")")
        lines.append("  load (1m):    \(environment.loadAverage1m.map { String(format: "%.2f", $0) } ?? "unknown")")
        lines.append("  tool:         \(environment.measurementTool)")
        for note in environment.notes {
            lines.append("  note: \(note)")
        }
        return lines
    }

    public func markdown(_ run: BenchmarkRun) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# Benchmark evidence — \(run.projectName)")
        lines.append("")
        lines.append("| Field | Value |")
        lines.append("| --- | --- |")
        lines.append("| APEX | \(run.apexVersion) |")
        lines.append("| Run | `\(run.runID)` |")
        lines.append("| Generated | \(FindingsRenderer.timestamp(run.generatedAt)) |")
        lines.append("| Source | \(run.source.rawValue) |")
        lines.append("| Operating system | \(run.environment.operatingSystem) \(run.environment.kernelRelease ?? "") |")
        lines.append("| Architecture | \(run.environment.architecture) |")
        lines.append("| CPU | \(run.environment.cpuModel ?? "unknown") × \(run.environment.logicalCPUCount.map(String.init) ?? "unknown") |")
        lines.append("| Build configuration | \(run.environment.buildConfiguration.rawValue) |")
        lines.append("| Revision | \(run.environment.sourceRevision ?? "unknown") |")
        lines.append("| Load (1m) | \(run.environment.loadAverage1m.map { String(format: "%.2f", $0) } ?? "unknown") |")
        lines.append("")

        for result in run.results {
            lines.append("## \(result.benchmarkID) — \(Self.label(for: result.outcome))")
            lines.append("")
            lines.append("\(result.summary)")
            lines.append("")
            if !result.description.isEmpty {
                lines.append("\(result.description)")
                lines.append("")
            }
            lines.append("| Metric | Unit | Scope | Method | n | Median | Mean | Min | Max |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- |")
            for statistics in result.statistics.sorted(by: { $0.metricID < $1.metricID }) {
                func value(_ number: Double?) -> String {
                    number.map { PerformanceComparator.format($0, unit: statistics.unit) } ?? "—"
                }
                lines.append("| `\(statistics.metricID)` | \(statistics.unit.rawValue) | \(statistics.scope.rawValue) | \(statistics.method.rawValue) | \(statistics.sampleCount) | \(value(statistics.median)) | \(value(statistics.mean)) | \(value(statistics.minimum)) | \(value(statistics.maximum)) |")
            }
            lines.append("")
            let limitations = result.limitations + result.statistics.flatMap(\.limitations)
            if !limitations.isEmpty {
                lines.append("### What this does not establish")
                lines.append("")
                for limitation in limitations {
                    lines.append("- \(limitation)")
                }
                lines.append("")
            }
        }
        if !run.limitations.isEmpty {
            lines.append("## Run limitations")
            lines.append("")
            for limitation in run.limitations {
                lines.append("- \(limitation)")
            }
            lines.append("")
        }
        return lines.joinedDocument()
    }

    public func render(_ run: BenchmarkRun, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(run)
        case .json: return try ApexJSON.string(run)
        case .markdown: return markdown(run)
        }
    }

    // MARK: a comparison

    public func terminal(_ comparison: PerformanceComparison) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — benchmark comparison")
        lines.append("Baseline: \(comparison.baselineRunID)")
        lines.append("Current:  \(comparison.currentRunID)")
        lines.append("Statistic: \(comparison.statistic.rawValue); tolerance: \(toleranceText(comparison.tolerance))")
        lines.append("")
        for benchmark in comparison.benchmarks {
            lines.append("  \(Self.label(for: benchmark.outcome).padded(to: 18)) \(benchmark.benchmarkID)")
            lines.append("    \(benchmark.summary)")
            for metric in benchmark.metrics {
                lines.append("    \(Self.label(for: metric.outcome).padded(to: 18)) \(metric.metricID.padded(to: 26)) \(metricLine(metric))")
                if style.verbose {
                    for limitation in metric.limitations {
                        lines.append("      - \(limitation)")
                    }
                }
            }
            for limitation in benchmark.limitations {
                lines.append("    ! \(limitation)")
            }
            lines.append("")
        }
        if !comparison.benchmarksMissingFromCurrent.isEmpty {
            lines.append("Coverage lost")
            for id in comparison.benchmarksMissingFromCurrent {
                lines.append("  \(id): measured in the baseline, not measured here")
            }
            lines.append("")
        }
        if !comparison.benchmarksNewInCurrent.isEmpty {
            lines.append("New, with no baseline")
            for id in comparison.benchmarksNewInCurrent {
                lines.append("  \(id)")
            }
            lines.append("")
        }
        if !comparison.limitations.isEmpty {
            lines.append("What this comparison does not establish")
            for limitation in comparison.limitations {
                lines.append("  - \(limitation)")
            }
        }
        return lines.joinedDocument()
    }

    func metricLine(_ metric: MetricComparison) -> String {
        func value(_ number: Double?) -> String {
            number.map { PerformanceComparator.format($0, unit: metric.unit) } ?? "—"
        }
        var text = "\(value(metric.baselineValue)) → \(value(metric.currentValue))"
        if let relative = metric.relativeDifference {
            text += String(format: " (%+.1f%%)", relative * 100)
        } else if let absolute = metric.absoluteDifference {
            text += " (\(value(absolute)) absolute; relative undefined)"
        }
        text += " n=\(metric.baselineSampleCount)/\(metric.currentSampleCount)"
        if let noise = metric.noiseFloor {
            text += " noise ±\(value(noise))"
        }
        return text
    }

    func toleranceText(_ tolerance: ComparisonTolerance) -> String {
        var parts: [String] = []
        if let relative = tolerance.relative { parts.append(String(format: "%.1f%% of the baseline", relative * 100)) }
        if let absolute = tolerance.absolute { parts.append("\(absolute) absolute") }
        return parts.isEmpty ? "none stated" : parts.joined(separator: " or ")
    }

    public func markdown(_ comparison: PerformanceComparison) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# Benchmark comparison")
        lines.append("")
        lines.append("Baseline `\(comparison.baselineRunID)` → current `\(comparison.currentRunID)`, on the \(comparison.statistic.rawValue), tolerance \(toleranceText(comparison.tolerance)).")
        lines.append("")
        lines.append("| Benchmark | Metric | Verdict | Baseline | Current | Change | n |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- |")
        for benchmark in comparison.benchmarks {
            for metric in benchmark.metrics {
                func value(_ number: Double?) -> String {
                    number.map { PerformanceComparator.format($0, unit: metric.unit) } ?? "—"
                }
                let change = metric.relativeDifference.map { String(format: "%+.1f%%", $0 * 100) } ?? "undefined"
                lines.append("| `\(benchmark.benchmarkID)` | `\(metric.metricID)` | \(Self.label(for: metric.outcome)) | \(value(metric.baselineValue)) | \(value(metric.currentValue)) | \(change) | \(metric.baselineSampleCount)/\(metric.currentSampleCount) |")
            }
        }
        lines.append("")
        let limitations = comparison.limitations + comparison.benchmarks.flatMap(\.limitations)
        if !limitations.isEmpty {
            lines.append("## What this does not establish")
            lines.append("")
            for limitation in limitations {
                lines.append("- \(limitation)")
            }
            lines.append("")
        }
        return lines.joinedDocument()
    }

    public func render(_ comparison: PerformanceComparison, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(comparison)
        case .json: return try ApexJSON.string(comparison)
        case .markdown: return markdown(comparison)
        }
    }

    // MARK: budgets

    public func terminal(_ report: BudgetReport) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — performance budgets")
        lines.append("Run:      \(report.runID)")
        lines.append("Baseline: \(report.baselineRunID ?? "none")")
        lines.append("")
        if report.evaluations.isEmpty {
            lines.append("No budget was evaluated. A gate with no budget is not a gate.")
            return lines.joinedDocument()
        }
        for evaluation in report.evaluations {
            lines.append("  \(Self.label(for: evaluation.outcome).padded(to: 20)) \(evaluation.budgetID)\(evaluation.failureBehavior == .warn ? " (warn only)" : "")")
            lines.append("    \(evaluation.benchmarkID) · \(evaluation.metricID) · \(evaluation.statistic.rawValue)")
            lines.append("    \(evaluation.summary)")
            if style.verbose {
                for limitation in evaluation.limitations {
                    lines.append("      - \(limitation)")
                }
            }
        }
        lines.append("")
        let gating = report.evaluations.filter(\.gates)
        lines.append(gating.isEmpty
            ? "All \(report.evaluations.count) budget(s) that gate are satisfied."
            : "\(gating.count) of \(report.evaluations.count) budget(s) failed the gate: \(gating.map(\.budgetID).joined(separator: ", ")).")
        if !report.limitations.isEmpty {
            lines.append("")
            for limitation in report.limitations {
                lines.append("  - \(limitation)")
            }
        }
        return lines.joinedDocument()
    }

    public func markdown(_ report: BudgetReport) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# Performance budgets")
        lines.append("")
        lines.append("| Budget | Benchmark | Metric | Statistic | Outcome | Observed | Threshold |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- |")
        for evaluation in report.evaluations {
            func value(_ number: Double?) -> String {
                number.map { PerformanceComparator.format($0, unit: evaluation.unit) } ?? "—"
            }
            lines.append("| `\(evaluation.budgetID)` | `\(evaluation.benchmarkID)` | `\(evaluation.metricID)` | \(evaluation.statistic.rawValue) | \(Self.label(for: evaluation.outcome)) | \(value(evaluation.observedValue)) | \(value(evaluation.threshold)) |")
        }
        lines.append("")
        for evaluation in report.evaluations where !evaluation.outcome.isSatisfied {
            lines.append("- **\(evaluation.budgetID)**: \(evaluation.summary)")
        }
        lines.append("")
        return lines.joinedDocument()
    }

    public func render(_ report: BudgetReport, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(report)
        case .json: return try ApexJSON.string(report)
        case .markdown: return markdown(report)
        }
    }
}
