import ApexCore
import ApexDesign
import ApexSentinel
import Foundation

/// Renders design-system inspections, token resolutions, design audits, export
/// previews, visual comparisons and human reviews.
///
/// Rendering the same stored evidence twice produces identical text: nothing
/// here reads a clock, a path or the environment.
public struct DesignRenderer: Sendable {
    public let style: ReportRenderer.Style

    public init(style: ReportRenderer.Style) {
        self.style = style
    }

    public static func label(for outcome: RuleOutcome) -> String {
        switch outcome {
        case .passed: return "PASSED"
        case .findings: return "FINDINGS"
        case .notApplicable: return "NOT APPLICABLE"
        case .unsupported: return "UNSUPPORTED"
        case .skipped: return "SKIPPED"
        case .notExecuted: return "NOT EXECUTED"
        case .inconclusive: return "INCONCLUSIVE"
        case .infrastructureError: return "APEX ERROR"
        }
    }

    public static func label(for outcome: ResolutionOutcome) -> String {
        switch outcome {
        case .complete: return "COMPLETE"
        case .partial: return "PARTIAL"
        case .failed: return "FAILED"
        case .empty: return "EMPTY"
        }
    }

    public static func label(for outcome: VisualComparisonOutcome) -> String {
        switch outcome {
        case .identical: return "IDENTICAL BYTES"
        case .differs: return "BYTES DIFFER"
        case .notComparedNoDigest: return "NOT COMPARED"
        case .incompatible: return "NOT COMPARABLE"
        case .pixelComparisonUnsupported: return "PIXELS UNSUPPORTED"
        }
    }

    /// Styling is applied to sanitized text: `TerminalLine.styled` runs the
    /// value through `SafeText.plain` before wrapping it in ANSI, and emits no
    /// ANSI at all when colour is off.
    private func colored(_ text: String, _ code: String) -> TerminalLine {
        TerminalLine.styled(text, code, color: style.color)
    }

    private func styled(_ outcome: RuleOutcome) -> TerminalLine {
        let text = Self.label(for: outcome)
        switch outcome {
        case .passed: return colored(text, "32")
        case .findings, .infrastructureError: return colored(text, "31")
        case .inconclusive, .notExecuted: return colored(text, "33")
        case .notApplicable, .unsupported, .skipped: return colored(text, "90")
        }
    }

    private func styled(_ outcome: VisualComparisonOutcome) -> TerminalLine {
        let text = Self.label(for: outcome)
        switch outcome {
        case .identical: return colored(text, "32")
        case .differs: return colored(text, "33")
        case .incompatible: return colored(text, "31")
        case .notComparedNoDigest, .pixelComparisonUnsupported: return colored(text, "90")
        }
    }

    private func marker(_ kind: DesignObservationKind) -> TerminalLine {
        kind == .defect ? colored("x", "31") : colored("-", "33")
    }

    // MARK: inspection

    /// What the project declares and what this build can evaluate, without
    /// judging any of it.
    public func terminal(inspection document: DesignSystemDocument, resolution: TokenResolution) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — design system")
        lines.append("System:     \(document.name) \(document.version) (\(document.id))")
        if let brand = document.brand {
            lines.append("Brand:      \(brand.name), \(brand.protectedTokens.count) protected token(s)")
        }
        lines.append("Platforms:  \(document.platforms.isEmpty ? "none declared" : document.platforms.map(\.label).joined(separator: ", "))")
        lines.append("Documents:  \(document.tokenFiles.isEmpty ? "none declared" : document.tokenFiles.joined(separator: ", "))")
        lines.append("")
        lines.append("Tokens:     \(resolution.tokens.count) resolved of \(resolution.declaredCount) declared — \(Self.label(for: resolution.outcome))")
        lines.append("            \(resolution.literalCount) literal, \(resolution.aliasCount) through an alias")
        let byType = Dictionary(grouping: resolution.tokens, by: \.type)
        for type in DesignTokenType.allCases {
            let count = byType[type]?.count ?? 0
            guard count > 0 else { continue }
            lines.append("            \(type.rawValue.padded(to: 14))\(count)")
        }
        lines.append("")
        lines.append("Themes:     \(document.themes.isEmpty ? "none" : document.themes.map { "\($0.id) (\($0.appearance.rawValue), \($0.overrides.count) override(s))" }.joined(separator: ", "))")
        lines.append("Contracts:  \(document.typography.count) typography, \(document.colorPairs.count) colour pair(s), \(document.components.count) component(s), \(document.icons.count) icon(s), \(document.flows.count) flow(s), \(document.motion.count) motion")
        lines.append("Layout:     \(document.layout.rhythms.count) rhythm(s), \(document.layout.touchTargets.count) touch target(s), \(document.layout.requiredInsetTokens.count) required inset token(s)")
        lines.append("Evidence:   \(document.visualEvidence.isEmpty ? "none declared" : document.visualEvidence.joined(separator: ", "))")

        let errors = resolution.diagnostics.filter(\.isError)
        if !errors.isEmpty {
            lines.append("")
            lines.append("\(errors.count) diagnostic(s):")
            for diagnostic in errors.prefix(style.verbose ? errors.count : 10) {
                lines.append("  \(colored("x", "31")) \(diagnostic.code.rawValue) \(diagnostic.tokenID ?? diagnostic.pointer)")
                lines.append("    \(diagnostic.message)")
            }
            if !style.verbose, errors.count > 10 {
                lines.append("  ... \(errors.count - 10) more; run with --verbose")
            }
        }
        lines.append("")
        lines.append("Nothing here is a judgement about the design. This is what the project declares and what APEX could resolve from it.")
        return lines.joinedDocument()
    }

    // MARK: resolution

    public func terminal(_ resolution: TokenResolution) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — token resolution")
        lines.append("Outcome:  \(Self.label(for: resolution.outcome))")
        if let theme = resolution.theme {
            lines.append("Theme:    \(theme)\(resolution.platform.map { " / \($0.rawValue)" } ?? "")")
        }
        lines.append("Resolved: \(resolution.tokens.count) of \(resolution.declaredCount)")
        lines.append("")
        for token in resolution.tokens {
            lines.append("  \(token.id)")
            lines.append("    \(token.type.rawValue)  \(token.value.display)")
            if !token.referenceChain.isEmpty {
                lines.append("    via \(token.referenceChain.joined(separator: " -> "))")
            }
            if style.verbose {
                var provenance = token.provenance.source + token.provenance.pointer
                if let theme = token.provenance.theme { provenance += "  theme \(theme)" }
                if let platform = token.provenance.platform { provenance += "  platform \(platform.rawValue)" }
                lines.append("    \(provenance)")
            }
        }
        let errors = resolution.diagnostics.filter(\.isError)
        if !errors.isEmpty {
            lines.append("")
            lines.append("\(errors.count) token(s) did not resolve:")
            for diagnostic in errors {
                lines.append("  \(colored("x", "31")) \(diagnostic.tokenID ?? diagnostic.pointer)  [\(diagnostic.code.rawValue)]")
                lines.append("    \(diagnostic.message)")
            }
        }
        lines.append("")
        if resolution.outcome == .complete {
            lines.append("Every declared reference resolved. A resolved value is what the documents say, not what the application renders.")
        } else {
            lines.append("This resolution is incomplete. A token listed above as unresolved has no value: APEX substituted no default for it.")
        }
        return lines.joinedDocument()
    }

    // MARK: audit

    public func terminal(_ report: DesignAuditReport) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — design audit")
        lines.append("System:   \(report.systemName) \(report.systemVersion) (\(report.systemID))")
        lines.append("Tokens:   \(report.resolution.resolvedCount) of \(report.resolution.declaredCount) resolved — \(Self.label(for: report.resolution.outcome))")
        for theme in report.themeResolutions {
            lines.append("          theme \(theme.theme ?? "?"): \(theme.resolvedCount) of \(theme.declaredCount) — \(Self.label(for: theme.outcome))")
        }
        lines.append("")
        for evaluation in report.evaluations {
            lines.append("\(styled(evaluation.outcome))  \(evaluation.check.rawValue) — \(evaluation.check.title)")
            lines.append("    \(evaluation.summary)")
            for observation in evaluation.observations {
                lines.append("    \(marker(observation.kind)) \(observation.kind.rawValue) \(observation.severity.rawValue) [\(observation.subject)]")
                lines.append("      \(observation.message)")
                if let evidence = observation.evidence {
                    lines.append("      \(evidence)")
                }
                if style.verbose {
                    for limitation in observation.limitations {
                        lines.append("      - \(limitation)")
                    }
                }
            }
            if style.verbose {
                for limitation in evaluation.limitations {
                    lines.append("    - \(limitation)")
                }
            }
        }
        lines.append("")
        lines.append("\(report.defects.count) defect(s), \(report.observations.count) observation(s), \(report.incomplete.count) check(s) that established nothing.")
        if !report.incomplete.isEmpty {
            lines.append("Established nothing: \(report.incomplete.map { "\($0.check.rawValue) (\(Self.label(for: $0.outcome).lowercased()))" }.joined(separator: ", "))")
        }
        lines.append("")
        for limitation in report.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    public func markdown(_ report: DesignAuditReport) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# Design audit — \(report.systemName) \(report.systemVersion)")
        lines.append("")
        lines.append("| Check | Outcome | Inspected | Defects | Observations |")
        lines.append("| --- | --- | --- | --- | --- |")
        for evaluation in report.evaluations {
            let observations = evaluation.observations.count - evaluation.defects.count
            lines.append("| `\(evaluation.check.rawValue)` | \(Self.label(for: evaluation.outcome)) | \(evaluation.inspectedCount) | \(evaluation.defects.count) | \(observations) |")
        }
        lines.append("")
        lines.append("Tokens: \(report.resolution.resolvedCount) of \(report.resolution.declaredCount) resolved (\(Self.label(for: report.resolution.outcome))).")
        lines.append("")
        if !report.defects.isEmpty {
            lines.append("## Defects")
            lines.append("")
            for observation in report.defects {
                lines.append("- **\(observation.subject)** (`\(observation.check.rawValue)`, \(observation.severity.rawValue)): \(observation.message)")
            }
            lines.append("")
        }
        if !report.observations.isEmpty {
            lines.append("## Observations")
            lines.append("")
            lines.append("These are notes about declared policy, not defects.")
            lines.append("")
            for observation in report.observations {
                lines.append("- **\(observation.subject)** (`\(observation.check.rawValue)`): \(observation.message)")
            }
            lines.append("")
        }
        lines.append("## What this report is not")
        lines.append("")
        for limitation in report.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    // MARK: export

    public func terminal(_ files: [ExportedFile], write: ExportWriteResult?) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — design token export")
        lines.append("")
        for file in files {
            lines.append("  \(file.target.rawValue.padded(to: 10))\(file.fileName)")
            lines.append("    \(file.tokenCount) token(s), \(file.contents.count) byte(s)\(file.target.isCompiledByThisBuild ? "" : ", never compiled on this host")")
            for exclusion in file.exclusions {
                lines.append("    \(colored("-", "33")) excluded \(exclusion.tokenID): \(exclusion.reason)")
            }
            if style.verbose {
                for limitation in file.limitations {
                    lines.append("    - \(limitation)")
                }
            }
        }
        if let write {
            lines.append("")
            if write.previewOnly {
                lines.append("Preview only. Nothing was written. These paths would be written:")
            } else {
                lines.append("Written:")
            }
            for path in write.written {
                lines.append("  \(path)")
            }
            if write.written.isEmpty {
                lines.append("  (none)")
            }
            for refusal in write.refused {
                lines.append("  \(colored("x", "31")) \(refusal.describe)")
            }
        }
        lines.append("")
        let uncompiled = files.filter { !$0.target.isCompiledByThisBuild }.map { $0.target.rawValue }
        if !uncompiled.isEmpty {
            lines.append("Never compiled on this host: \(uncompiled.joined(separator: ", ")). Compile the output in the target project before relying on it.")
        }
        return lines.joinedDocument()
    }

    // MARK: visual comparison

    public func terminal(_ report: VisualComparisonReport) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — visual evidence comparison")
        lines.append("")
        for comparison in report.comparisons {
            lines.append("\(styled(comparison.outcome))  \(comparison.baselineID)")
            lines.append("    \(comparison.summary)")
            for reason in comparison.reasons {
                lines.append("    - \(reason.rawValue): \(reason.explanation)")
            }
        }
        if report.comparisons.isEmpty {
            lines.append("No capture id appears in both records.")
        }
        if !report.missingFromCandidate.isEmpty {
            lines.append("")
            lines.append("In the baseline and not the candidate: \(report.missingFromCandidate.joined(separator: ", "))")
        }
        if !report.addedInCandidate.isEmpty {
            lines.append("New in the candidate: \(report.addedInCandidate.joined(separator: ", "))")
        }
        lines.append("")
        lines.append("\(report.comparisons.count) pair(s): \(report.differing.count) differ, \(report.incompatible.count) not comparable, \(report.uncompared.count) established nothing.")
        lines.append("")
        for limitation in report.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    // MARK: review

    public func terminal(_ review: DesignReview) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — design review")
        lines.append("Review:   \(review.id)")
        lines.append("Subject:  \(review.subject)")
        lines.append("Reviewer: \(review.reviewer) on \(review.reviewedAt)\(review.revision.map { ", revision \($0)" } ?? "")")
        lines.append("Decision: \(review.decision.rawValue)")
        if let summary = review.summary {
            lines.append("")
            lines.append("\(summary)")
        }
        lines.append("")
        for observation in review.observations {
            lines.append("  \(observation.verdict.rawValue.padded(to: 24))\(observation.dimension.rawValue)")
            lines.append("    \(observation.observation)")
            if let rationale = observation.rationale {
                lines.append("    why: \(rationale)")
            }
            if let recommendation = observation.recommendation {
                lines.append("    do:  \(recommendation)")
            }
            if !observation.evidence.isEmpty {
                lines.append("    evidence: \(observation.evidence.joined(separator: ", "))")
            }
        }
        let unassessed = review.unassessedDimensions
        if !unassessed.isEmpty {
            lines.append("")
            lines.append("Not assessed: \(unassessed.map(\.rawValue).joined(separator: ", ")). A dimension nobody judged is not approved.")
        }
        lines.append("")
        lines.append("These are one reviewer's judgements. There is no score here, and APEX derives none: \(review.changesRequired.count) dimension(s) need changes.")
        return lines.joinedDocument()
    }

    public func terminal(_ comparison: ReviewComparison) -> String {
        var lines: [TerminalLine] = []
        lines.append("\(Apex.name) \(Apex.version) — design review comparison")
        lines.append("Subject: \(comparison.subject)")
        lines.append("Before:  \(comparison.beforeID)")
        lines.append("After:   \(comparison.afterID)")
        lines.append("")
        for change in comparison.changes {
            let before = change.before?.rawValue ?? "not assessed"
            let after = change.after?.rawValue ?? "not assessed"
            lines.append("  \(change.dimension.rawValue.padded(to: 26))\(before) -> \(after)")
        }
        if comparison.changes.isEmpty {
            lines.append("  no verdict changed")
        }
        if !comparison.unchanged.isEmpty {
            lines.append("")
            lines.append("Unchanged: \(comparison.unchanged.map(\.rawValue).joined(separator: ", "))")
        }
        lines.append("")
        for limitation in comparison.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    // MARK: dispatch

    public func render(_ report: DesignAuditReport, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(report)
        case .json: return try ApexJSON.string(report)
        case .markdown: return markdown(report)
        }
    }

    public func render(_ resolution: TokenResolution, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal, .markdown: return terminal(resolution)
        case .json: return try ApexJSON.string(resolution)
        }
    }

    public func render(_ report: VisualComparisonReport, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal, .markdown: return terminal(report)
        case .json: return try ApexJSON.string(report)
        }
    }

    public func render(_ review: DesignReview, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal, .markdown: return terminal(review)
        case .json: return try ApexJSON.string(review)
        }
    }

    public func render(_ comparison: ReviewComparison, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal, .markdown: return terminal(comparison)
        case .json: return try ApexJSON.string(comparison)
        }
    }
}
