import ApexCore
import ApexExperience
import ApexPerformance
import Foundation

/// Renders interaction-trace verifications, accessibility evaluations and the
/// declared contract catalogue.
///
/// Rendering identical stored evidence twice produces identical text: nothing
/// here reads a clock, a path or the environment.
public struct ExperienceRenderer: Sendable {
    public let style: ReportRenderer.Style

    public init(style: ReportRenderer.Style) {
        self.style = style
    }

    public static func label(for outcome: ScenarioOutcome) -> String {
        switch outcome {
        case .verified: return "VERIFIED"
        case .violations: return "VIOLATIONS"
        case .inconclusive: return "INCONCLUSIVE"
        case .notApplicable: return "NO CONTRACT"
        case .noInvariantDeclared: return "NO INVARIANT"
        case .evidenceDefective: return "EVIDENCE DEFECTIVE"
        }
    }

    public static func label(for outcome: AccessibilityOutcome) -> String {
        switch outcome {
        case .satisfied: return "SATISFIED"
        case .violated: return "VIOLATED"
        case .unsupportedInput: return "NOT EVALUABLE"
        case .requiresNativeVerification: return "NEEDS A DEVICE"
        }
    }

    /// Styling is applied to sanitized text: `TerminalLine.styled` runs the
    /// value through `SafeText.plain` before wrapping it in ANSI, and emits no
    /// ANSI at all when colour is off.
    private func colored(_ text: String, _ code: String) -> TerminalLine {
        TerminalLine.styled(text, code, color: style.color)
    }

    private func styled(_ outcome: ScenarioOutcome) -> TerminalLine {
        let text = Self.label(for: outcome)
        switch outcome {
        case .verified: return colored(text, "32")
        case .violations, .evidenceDefective: return colored(text, "31")
        case .inconclusive: return colored(text, "33")
        case .notApplicable, .noInvariantDeclared: return colored(text, "90")
        }
    }

    private func styled(_ outcome: AccessibilityOutcome) -> TerminalLine {
        let text = Self.label(for: outcome)
        switch outcome {
        case .satisfied: return colored(text, "32")
        case .violated: return colored(text, "31")
        case .unsupportedInput: return colored(text, "33")
        case .requiresNativeVerification: return colored(text, "90")
        }
    }

    // MARK: a verification

    public func terminal(_ verification: TraceVerification) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — interaction trace verification")
        lines.append("Trace:      \(verification.traceID) (schema \(verification.schemaVersion))")
        lines.append("Producer:   \(verification.producer.name)\(verification.producer.version.map { " \($0)" } ?? "")")
        if let path = verification.producer.artifactPath {
            let size = verification.producer.artifactByteCount.map { " (\($0) bytes)" } ?? ""
            lines.append("Document:   \(path)\(size)")
        }
        if let digest = verification.producer.artifactDigestFNV1a {
            lines.append("Digest:     fnv1a:\(digest)")
        }
        lines.append("Provenance: \(verification.effectiveProvenance.rawValue) — the producer declared '\(verification.declaredProvenance.rawValue)'")
        if let suitePath = verification.suitePath {
            lines.append("Contracts:  \(suitePath)")
        }
        lines.append("")

        let outcomes = verification.scenarios.map(\.outcome)
        let composition = ScenarioOutcome.allCases.compactMap { outcome -> String? in
            let count = outcomes.filter { $0 == outcome }.count
            return count == 0 ? nil : "\(count) \(Self.label(for: outcome).lowercased())"
        }.joined(separator: ", ")
        lines.append("\(verification.scenarios.count) scenario run(s), \(verification.totalEventCount) event(s): \(composition)")
        lines.append("")

        for scenario in verification.scenarios {
            lines.append("\(styled(scenario.outcome))  \(scenario.scenarioID) — \(scenario.title)")
            lines.append("    \(scenario.summary)")
            lines.append("    events \(scenario.eventCount) · clocks \(scenario.clockIDs.isEmpty ? "none" : scenario.clockIDs.joined(separator: ", "))\(scenario.contractID.map { " · contract \($0)" } ?? "")")
            if !scenario.evaluatedInvariants.isEmpty {
                lines.append("    evaluated: \(scenario.evaluatedInvariants.joined(separator: ", "))")
            }
            for violation in scenario.violations {
                lines.append("    \(colored("✗", "31")) \(violation.severity.rawValue) \(violation.invariantID) [\(violation.subject)]")
                lines.append("      \(violation.detail)")
                if !violation.eventIDs.isEmpty {
                    lines.append("      events: \(violation.eventIDs.joined(separator: ", "))")
                }
                if style.verbose {
                    for limitation in violation.limitations {
                        lines.append("      - \(limitation)")
                    }
                }
            }
            for undecided in scenario.inconclusive {
                lines.append("    \(colored("?", "33")) \(undecided.invariantID)\(undecided.subject.map { " [\($0)]" } ?? "")")
                lines.append("      \(undecided.reason)")
            }
            for defect in scenario.structuralDefects {
                let marker = defect.code == .producerDeclaredGap ? colored("!", "33") : colored("✗", "31")
                lines.append("    \(marker) \(defect.code.rawValue)\(defect.eventID.map { " [\($0)]" } ?? "")")
                lines.append("      \(defect.detail)")
            }
            if !scenario.missingRequiredMetrics.isEmpty {
                lines.append("    missing required measurement(s): \(scenario.missingRequiredMetrics.joined(separator: ", "))")
            }
            if style.verbose {
                lines += measurementLines(scenario.measurements, indent: "    ")
            }
            lines.append("")
        }

        lines.append("Limitations")
        for limitation in verification.limitations {
            lines.append("  - \(limitation)")
        }
        return lines.joinedDocument()
    }

    /// Every observation, including the absent ones and the reason they are
    /// absent. A metric nobody could derive is printed as unavailable, never
    /// omitted and never shown as zero.
    public func measurementLines(_ observations: [MetricObservation], indent: String) -> [TerminalLine] {
        guard !observations.isEmpty else { return ["\(indent)no measurement was derivable from these events"] }
        var lines: [TerminalLine] = ["\(indent)measurements"]
        for observation in observations.sorted(by: { $0.metricID < $1.metricID }) {
            let value = observation.value.map { PerformanceComparator.format($0, unit: observation.unit) } ?? "—"
            lines.append("\(indent)  \(observation.metricID.padded(to: 38))\(value.padded(to: 16))\(observation.provenance.rawValue)")
            if let detail = observation.detail {
                lines.append("\(indent)    \(detail)")
            }
        }
        return lines
    }

    public func markdown(_ verification: TraceVerification) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# Interaction trace verification")
        lines.append("")
        lines.append("| Field | Value |")
        lines.append("| --- | --- |")
        lines.append("| Trace | `\(verification.traceID)` |")
        lines.append("| Schema | \(verification.schemaVersion) |")
        lines.append("| Producer | \(verification.producer.name)\(verification.producer.version.map { " \($0)" } ?? "") |")
        lines.append("| Effective provenance | `\(verification.effectiveProvenance.rawValue)` |")
        lines.append("| Declared provenance | `\(verification.declaredProvenance.rawValue)` |")
        lines.append("| Scenario runs | \(verification.scenarios.count) |")
        lines.append("| Events | \(verification.totalEventCount) |")
        lines.append("")
        lines.append("| Scenario | Outcome | Events | Contract | Violations | Inconclusive |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for scenario in verification.scenarios {
            lines.append("| `\(scenario.scenarioID)` | \(Self.label(for: scenario.outcome)) | \(scenario.eventCount) | \(scenario.contractID.map { "`\($0)`" } ?? "none") | \(scenario.violations.count) | \(scenario.inconclusive.count) |")
        }
        lines.append("")

        let violations = verification.allViolations
        if violations.isEmpty {
            lines.append("No declared invariant was broken in the runs recorded here.")
        } else {
            lines.append("## Violations")
            lines.append("")
            for violation in violations {
                lines.append("### \(violation.invariantID) — \(violation.scenarioID)")
                lines.append("")
                lines.append("- **Severity:** \(violation.severity.rawValue)")
                lines.append("- **Subject:** `\(violation.subject)`")
                lines.append("- **Detail:** \(violation.detail)")
                if !violation.eventIDs.isEmpty {
                    lines.append("- **Events:** \(violation.eventIDs.map { "`\($0)`" }.joined(separator: ", "))")
                }
                for limitation in violation.limitations {
                    lines.append("- *Limitation:* \(limitation)")
                }
                lines.append("")
            }
        }
        lines.append("")
        lines.append("## What this does not establish")
        lines.append("")
        for limitation in verification.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    public func render(_ verification: TraceVerification, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(verification)
        case .markdown: return markdown(verification)
        case .json: return try ApexJSON.string(verification)
        }
    }

    // MARK: inspection

    /// What the trace holds, without judging it. `validate` reports contract
    /// outcomes; this reports shape and provenance.
    public func terminal(inspection verification: TraceVerification) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — interaction trace")
        lines.append("Trace:      \(verification.traceID) (schema \(verification.schemaVersion))")
        lines.append("Producer:   \(verification.producer.name)\(verification.producer.version.map { " \($0)" } ?? "")")
        if let path = verification.producer.artifactPath {
            let size = verification.producer.artifactByteCount.map { " (\($0) bytes)" } ?? ""
            lines.append("Document:   \(path)\(size)")
        }
        if let digest = verification.producer.artifactDigestFNV1a {
            lines.append("Digest:     fnv1a:\(digest)")
        }
        lines.append("Provenance: \(verification.effectiveProvenance.rawValue) — the producer declared '\(verification.declaredProvenance.rawValue)'")
        lines.append("")
        for scenario in verification.scenarios {
            lines.append("\(scenario.scenarioID) — \(scenario.title)")
            lines.append("  events \(scenario.eventCount) · clocks \(scenario.clockIDs.isEmpty ? "none" : scenario.clockIDs.joined(separator: ", "))\(scenario.contractID.map { " · contract \($0)" } ?? " · no contract claims it")")
            lines += measurementLines(scenario.measurements, indent: "  ")
            if !scenario.structuralDefects.isEmpty {
                lines.append("  structural defects")
                for defect in scenario.structuralDefects {
                    lines.append("    \(defect.code.rawValue): \(defect.detail)")
                }
            }
            lines.append("")
        }
        lines.append("Limitations")
        for limitation in verification.limitations {
            lines.append("  - \(limitation)")
        }
        return lines.joinedDocument()
    }

    public func render(inspection verification: TraceVerification, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(inspection: verification)
        case .markdown: return markdown(verification)
        case .json: return try ApexJSON.string(verification)
        }
    }

    // MARK: accessibility

    public func terminal(_ report: AccessibilityReport) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — accessibility policy evidence")
        lines.append("")
        guard !report.evaluations.isEmpty else {
            lines.append("No accessibility requirement is declared in \(ExperienceSuite.defaultRelativePath).")
            lines.append("")
            lines.append("Nothing was evaluated, so nothing was established. Declare colour pairs, touch")
            lines.append("targets and the native workflows this project relies on, and they will be")
            lines.append("reported here — the native ones as unexecuted, because APEX cannot run them.")
            return lines.joinedDocument()
        }
        let counts = AccessibilityOutcome.allCases.compactMap { outcome -> String? in
            let count = report.evaluations.filter { $0.outcome == outcome }.count
            return count == 0 ? nil : "\(count) \(Self.label(for: outcome).lowercased())"
        }.joined(separator: ", ")
        lines.append("\(report.evaluations.count) requirement(s): \(counts)")
        lines.append("")
        for evaluation in report.evaluations {
            lines.append("\(styled(evaluation.outcome))  \(evaluation.requirementID) [\(evaluation.kind)]")
            lines.append("    \(evaluation.summary)")
            lines.append("    against: \(evaluation.standardReference)")
            if style.verbose {
                for limitation in evaluation.limitations {
                    lines.append("    - \(limitation)")
                }
            }
        }
        lines.append("")
        lines.append("Limitations")
        for limitation in report.limitations {
            lines.append("  - \(limitation)")
        }
        return lines.joinedDocument()
    }

    public func markdown(_ report: AccessibilityReport) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# Accessibility policy evidence")
        lines.append("")
        lines.append("| Requirement | Kind | Outcome | Observed | Threshold | Standard |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for evaluation in report.evaluations {
            let observed = evaluation.observedValue.map { String(format: "%.2f", $0) } ?? "—"
            let threshold = evaluation.threshold.map { String(format: "%.2f", $0) } ?? "—"
            lines.append("| `\(evaluation.requirementID)` | \(evaluation.kind) | \(Self.label(for: evaluation.outcome)) | \(observed) | \(threshold) | \(evaluation.standardReference) |")
        }
        lines.append("")
        lines.append("## What this does not establish")
        lines.append("")
        for limitation in report.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    public func render(_ report: AccessibilityReport, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(report)
        case .markdown: return markdown(report)
        case .json: return try ApexJSON.string(report)
        }
    }
}
