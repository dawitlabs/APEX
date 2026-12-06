import ApexCore
import ApexSentinel
import Foundation

/// Renders an audit report.
///
/// Suppressed and baselined findings are shown, counted and never dropped. A
/// report that silently omits what it hid cannot be audited, and the whole
/// point of a baseline is to make an accepted finding visible rather than
/// invisible.
public struct FindingsRenderer: Sendable {
    public let style: ReportRenderer.Style

    public init(style: ReportRenderer.Style) {
        self.style = style
    }

    public static func label(for severity: FindingSeverity) -> String {
        switch severity {
        case .critical: return "CRITICAL"
        case .high: return "HIGH"
        case .medium: return "MEDIUM"
        case .low: return "LOW"
        case .informational: return "INFO"
        }
    }

    public static func label(for outcome: RuleOutcome) -> String {
        switch outcome {
        case .findings: return "FINDINGS"
        case .passed: return "CLEAN"
        case .notApplicable: return "N/A"
        case .unsupported: return "UNSUPPORTED"
        case .skipped: return "SKIP"
        case .notExecuted: return "NOT RUN"
        case .inconclusive: return "INCONCLUSIVE"
        case .infrastructureError: return "APEX ERROR"
        }
    }

    // MARK: Terminal

    public func terminal(_ report: AuditReport, verbose: Bool = false) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(report.apexVersion) — policy audit")
        lines.append("Project:  \(report.projectName) (\(report.projectRoot))")
        lines.append("Run:      \(report.runID) at \(Self.timestamp(report.generatedAt))")
        lines.append("Policy:   \(report.policyID)")
        if let revision = report.sourceRevision {
            lines.append("Revision: \(revision)")
        }
        lines.append("Status:   \(statusLine(report))")
        lines.append("")

        let new = report.newFindings
        let suppressed = report.suppressedFindings

        lines.append("Findings")
        if report.findings.isEmpty {
            lines.append("  none recorded")
        } else {
            for severity in FindingSeverity.allCases {
                let all = report.findings(severity: severity)
                guard !all.isEmpty else { continue }
                let gating = all.filter { !$0.isSuppressed && report.newFindingFingerprints.contains($0.fingerprint) }
                let held = all.count - gating.count
                let held_suffix: TerminalLine = held > 0
                    ? "  (\(gating.count) new, \(held) accepted or suppressed)"
                    : ""
                lines.append("  \(Self.label(for: severity).padded(to: 13))\(all.count)" + held_suffix)
            }
        }
        lines.append("")

        if !new.isEmpty {
            lines.append("New findings")
            for finding in new {
                lines.append(contentsOf: Self.detail(finding, indent: "  ", verbose: verbose))
            }
            lines.append("")
        }

        if !suppressed.isEmpty {
            lines.append("Accepted and suppressed (\(suppressed.count), still reported)")
            for finding in suppressed {
                let kind = finding.suppression?.kind == .baselined ? "baselined" : "suppressed"
                lines.append("  \(Self.label(for: finding.severity).padded(to: 10))\(finding.ruleID)  \(finding.location.path)\(Self.lineSuffix(finding))  [\(kind)]")
                if verbose, let reason = finding.suppression?.reason {
                    lines.append("      reason: \(reason)")
                }
            }
            lines.append("")
        }

        lines.append("Rules")
        let interesting = verbose ? report.evaluations : report.evaluations.filter { $0.outcome != .notApplicable }
        if interesting.isEmpty {
            lines.append("  no rule was applicable to this project")
        }
        for evaluation in interesting {
            let scope = evaluation.componentID.map { " [\($0)]" } ?? ""
            lines.append("  \(Self.label(for: evaluation.outcome).padded(to: 14))\(evaluation.ruleID)\(scope)")
            lines.append("      \(evaluation.summary)")
            if evaluation.outcome.establishesAbsence, evaluation.inspectedFileCount > 0 {
                lines.append("      inspected \(evaluation.inspectedFileCount) file\(evaluation.inspectedFileCount == 1 ? "" : "s")")
            }
        }
        let notApplicable = report.evaluations.count - interesting.count
        if notApplicable > 0 {
            lines.append("  \(notApplicable) rule\(notApplicable == 1 ? "" : "s") had nothing in scope to inspect; run with --verbose to list them.")
        }
        lines.append("")

        if !report.incompleteEvaluations.isEmpty {
            lines.append("Incomplete analysis")
            lines.append("  These rules did not establish that their defect is absent.")
            // One rule evaluated over forty components yields forty identical
            // lines, which buries the one that differs.
            for group in Self.collapsed(report.incompleteEvaluations) {
                let repeats = group.count > 1 ? "  (\(group.count) components)" : ""
                lines.append("  \(Self.label(for: group.outcome).padded(to: 14))\(group.ruleID) — \(group.summary)\(repeats)")
            }
            lines.append("")
        }

        if !report.resolvedBaselineEntries.isEmpty {
            lines.append("Resolved since the baseline (\(report.resolvedBaselineEntries.count))")
            for entry in report.resolvedBaselineEntries.prefix(verbose ? .max : 10) {
                lines.append("  \(entry.ruleID)  \(entry.path)")
            }
            lines.append("")
        }
        if !report.unverifiedBaselineEntries.isEmpty {
            lines.append("Baseline entries not verified this run (\(report.unverifiedBaselineEntries.count))")
            lines.append("  Their rule did not complete, so their absence is not evidence of a fix.")
            for entry in report.unverifiedBaselineEntries.prefix(verbose ? .max : 10) {
                lines.append("  \(entry.ruleID)  \(entry.path)")
            }
            lines.append("")
        }
        if !report.baselineIncompatibilities.isEmpty {
            lines.append("Baseline not applied")
            for reason in report.baselineIncompatibilities {
                lines.append("  - \(reason)")
            }
            lines.append("  Every finding is reported as new until the baseline is retaken.")
            lines.append("")
        }

        if !report.gateFailures.isEmpty {
            lines.append("Why this audit did not pass")
            for failure in report.gateFailures {
                lines.append("  - \(failure)")
            }
            lines.append("")
        }

        let limitationCount = report.limitations.count + report.evaluations.reduce(0) { $0 + $1.limitations.count }
        if verbose {
            if !report.limitations.isEmpty {
                lines.append("Analysis limitations")
                for limitation in report.limitations {
                    lines.append("  - \(limitation)")
                }
                lines.append("")
            }
        } else if limitationCount > 0 {
            lines.append("\(limitationCount) recorded limitations are hidden; run with --verbose or read the JSON report.")
            lines.append("")
        }

        lines.append("Cost")
        lines.append("  \(report.resources.ruleEvaluations) rule evaluations over \(report.resources.sourceFilesInScope) source files in scope")
        lines.append("  read \(report.resources.filesRead) file\(report.resources.filesRead == 1 ? "" : "s"), \(report.resources.bytesRead) bytes, in \(String(format: "%.2f", report.resources.durationSeconds))s")
        if report.resources.readBudgetExhausted {
            lines.append("  the read budget was exhausted, so coverage is incomplete")
        }
        return lines.joinedDocument()
    }

    private func statusLine(_ report: AuditReport) -> String {
        let new = report.newFindings.count
        let incomplete = report.incompleteEvaluations.count
        let clean = report.evaluations.filter { $0.outcome == .passed }.count
        var parts: [String] = []
        parts.append("\(new) new finding\(new == 1 ? "" : "s")")
        parts.append("\(clean) rule\(clean == 1 ? "" : "s") clean")
        if incomplete > 0 { parts.append("\(incomplete) incomplete") }
        let verdict = report.passed ? "PASSED" : (report.exitCode == .infrastructureError ? "APEX ERROR" : "FAILED")
        return "\(verdict)  (\(parts.joined(separator: ", ")))"
    }

    public static func detail(_ finding: Finding, indent: String, verbose: Bool) -> [TerminalLine] {
        var lines: [TerminalLine] = []
        lines.append("\(indent)\(label(for: finding.severity))  \(finding.ruleID)  \(finding.location.path)\(lineSuffix(finding))")
        lines.append("\(indent)    \(finding.message)")
        if let locator = finding.location.locator {
            lines.append("\(indent)    at: \(locator)")
        }
        if let evidence = finding.evidence {
            lines.append("\(indent)    evidence: \(evidence)")
        }
        lines.append("\(indent)    basis: \(finding.evidenceQuality.rawValue), \(finding.category.rawValue.replacingOccurrences(of: "_", with: " "))")
        lines.append("\(indent)    fix: \(finding.remediation)")
        if verbose {
            for limitation in finding.limitations {
                lines.append("\(indent)    note: \(limitation)")
            }
            lines.append("\(indent)    fingerprint: \(finding.fingerprint)")
        }
        return lines
    }

    public static func lineSuffix(_ finding: Finding) -> String {
        guard let line = finding.location.line else { return "" }
        guard let column = finding.location.column else { return ":\(line)" }
        return ":\(line):\(column)"
    }

    struct CollapsedEvaluation {
        var ruleID: String
        var outcome: RuleOutcome
        var summary: String
        var count: Int
    }

    /// Groups evaluations that say exactly the same thing, keeping first
    /// appearance order so the output stays deterministic.
    static func collapsed(_ evaluations: [RuleEvaluation]) -> [CollapsedEvaluation] {
        var order: [String] = []
        var groups: [String: CollapsedEvaluation] = [:]
        for evaluation in evaluations {
            let key = [evaluation.ruleID, evaluation.outcome.rawValue, evaluation.summary].joined(separator: "\u{0}")
            if groups[key] != nil {
                groups[key]?.count += 1
            } else {
                order.append(key)
                groups[key] = CollapsedEvaluation(
                    ruleID: evaluation.ruleID,
                    outcome: evaluation.outcome,
                    summary: evaluation.summary,
                    count: 1
                )
            }
        }
        return order.compactMap { groups[$0] }
    }

    public static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: Markdown

    public func markdown(_ report: AuditReport) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX policy audit")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Project | \(report.projectName) |")
        lines.append("| Run | `\(report.runID)` |")
        lines.append("| Generated | \(Self.timestamp(report.generatedAt)) |")
        lines.append("| Policy | `\(report.policyID)` |")
        if let revision = report.sourceRevision {
            lines.append("| Revision | `\(revision)` |")
        }
        lines.append("| Status | **\(report.passed ? "PASSED" : "FAILED")** |")
        lines.append("| New findings | \(report.newFindings.count) |")
        lines.append("| Accepted or suppressed | \(report.suppressedFindings.count) |")
        lines.append("| Rules clean | \(report.evaluations.filter { $0.outcome == .passed }.count) |")
        lines.append("| Rules incomplete | \(report.incompleteEvaluations.count) |")
        lines.append("")

        if !report.gateFailures.isEmpty {
            lines.append("## Why this audit did not pass")
            lines.append("")
            for failure in report.gateFailures {
                lines.append("- \(failure)")
            }
            lines.append("")
        }

        lines.append("## Findings by severity")
        lines.append("")
        lines.append("| Severity | Total | New | Accepted or suppressed |")
        lines.append("| --- | --- | --- | --- |")
        for severity in FindingSeverity.allCases {
            let all = report.findings(severity: severity)
            guard !all.isEmpty else { continue }
            let new = all.filter { !$0.isSuppressed && report.newFindingFingerprints.contains($0.fingerprint) }.count
            lines.append("| \(severity.rawValue) | \(all.count) | \(new) | \(all.count - new) |")
        }
        if report.findings.isEmpty {
            lines.append("| _none_ | 0 | 0 | 0 |")
        }
        lines.append("")

        let byComponent = Dictionary(grouping: report.findings) { $0.componentID ?? "(project)" }
        if byComponent.count > 1 {
            lines.append("## Findings by component")
            lines.append("")
            lines.append("| Component | Findings |")
            lines.append("| --- | --- |")
            for (component, findings) in byComponent.sorted(by: { $0.key < $1.key }) {
                lines.append("| `\(component)` | \(findings.count) |")
            }
            lines.append("")
        }

        if !report.newFindings.isEmpty {
            lines.append("## New findings")
            lines.append("")
            for finding in report.newFindings {
                lines.append("### `\(finding.ruleID)` — \(finding.location.path)\(Self.lineSuffix(finding))")
                lines.append("")
                lines.append("- **Severity**: \(finding.severity.rawValue)")
                lines.append("- **Category**: \(finding.category.rawValue.replacingOccurrences(of: "_", with: " "))")
                lines.append("- **Evidence quality**: \(finding.evidenceQuality.rawValue)")
                if let locator = finding.location.locator {
                    lines.append("- **At**: `\(locator)`")
                }
                if let evidence = finding.evidence {
                    lines.append("- **Evidence**: `\(evidence)`")
                }
                lines.append("- **Fingerprint**: `\(finding.fingerprint)`")
                lines.append("")
                lines.append("\(finding.message)")
                lines.append("")
                lines.append("**Remediation.** \(finding.remediation)")
                lines.append("")
                if !finding.limitations.isEmpty {
                    lines.append("**This finding does not establish:**")
                    lines.append("")
                    for limitation in finding.limitations {
                        lines.append("- \(limitation)")
                    }
                    lines.append("")
                }
            }
        }

        if !report.suppressedFindings.isEmpty {
            lines.append("## Accepted and suppressed findings")
            lines.append("")
            lines.append("These are reported rather than hidden. A structured report that omits what it suppressed cannot be audited.")
            lines.append("")
            lines.append("| Rule | Location | Severity | Held by | Reason |")
            lines.append("| --- | --- | --- | --- | --- |")
            for finding in report.suppressedFindings {
                let kind = finding.suppression?.kind == .baselined ? "baseline" : "suppression"
                let reason = finding.suppression?.reason ?? ""
                lines.append("| `\(finding.ruleID)` | `\(finding.location.path)\(Self.lineSuffix(finding))` | \(finding.severity.rawValue) | \(kind) | \(reason) |")
            }
            lines.append("")
        }

        lines.append("## Rules")
        lines.append("")
        lines.append("| Rule | Scope | Outcome | Files inspected | Findings |")
        lines.append("| --- | --- | --- | --- | --- |")
        for evaluation in report.evaluations {
            lines.append("| `\(evaluation.ruleID)` | \(evaluation.componentID ?? "project") | \(evaluation.outcome.rawValue) | \(evaluation.inspectedFileCount) | \(evaluation.findingCount) |")
        }
        lines.append("")

        if !report.incompleteEvaluations.isEmpty {
            lines.append("## Incomplete analysis")
            lines.append("")
            lines.append("Each of these established nothing about the defect it looks for.")
            lines.append("")
            for evaluation in report.incompleteEvaluations {
                lines.append("- `\(evaluation.ruleID)` — **\(evaluation.outcome.rawValue)**: \(evaluation.summary)")
            }
            lines.append("")
        }

        if !report.limitations.isEmpty {
            lines.append("## Analysis limitations")
            lines.append("")
            for limitation in report.limitations {
                lines.append("- \(limitation)")
            }
            lines.append("")
        }

        lines.append("## Cost")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Rule evaluations | \(report.resources.ruleEvaluations) |")
        lines.append("| Source files in scope | \(report.resources.sourceFilesInScope) |")
        lines.append("| Files read | \(report.resources.filesRead) |")
        lines.append("| Bytes read | \(report.resources.bytesRead) |")
        lines.append("| Duration | \(String(format: "%.2f", report.resources.durationSeconds))s |")
        lines.append("")
        return lines.joinedDocument()
    }

    // MARK: JSON

    public func json(_ report: AuditReport) throws -> String {
        String(decoding: try report.encoded(), as: UTF8.self)
    }

    public func render(_ report: AuditReport, as format: AuditFormat, verbose: Bool = false) throws -> String {
        switch format {
        case .terminal: return terminal(report, verbose: verbose)
        case .markdown: return markdown(report)
        case .json: return try json(report)
        case .sarif: return try SARIFRenderer.render(report)
        }
    }
}

/// Output formats for an audit. Separate from `ReportFormat` because SARIF
/// describes findings and has nothing to say about a verification run.
public enum AuditFormat: String, Sendable, CaseIterable {
    case terminal
    case json
    case markdown
    case sarif

    public static func parse(_ raw: String) throws -> AuditFormat {
        guard let format = AuditFormat(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown format '\(raw)'. Available: \(AuditFormat.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return format
    }
}
