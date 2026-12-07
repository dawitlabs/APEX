import ApexCore
import ApexEcosystem
import Foundation

/// Renders capability inventories, policy evaluations and model validations.
///
/// Rendering identical stored evidence twice produces identical text: nothing
/// here reads a clock, a path or the environment. Every Markdown path uses
/// `MarkdownLine`, so a capability rationale or a model id out of the inspected
/// project cannot introduce structure.
public struct EcosystemRenderer: Sendable {
    public let style: ReportRenderer.Style

    public init(style: ReportRenderer.Style) {
        self.style = style
    }

    public static func label(for outcome: CapabilityRequirementOutcome) -> String {
        switch outcome {
        case .satisfied: return "SATISFIED"
        case .evidenceMissing: return "NO EVIDENCE"
        case .configurationEvidenceMissing: return "SOURCE ONLY"
        case .prohibitedPresent: return "PROHIBITED"
        case .prohibitedAbsent: return "ABSENT"
        case .optionalPresent: return "PRESENT"
        case .optionalAbsent: return "NOT USED"
        case .unknownCapability: return "UNKNOWN"
        case .inconclusive: return "INCONCLUSIVE"
        }
    }

    /// Styling is applied to sanitized text: `TerminalLine.styled` runs the
    /// value through `SafeText.plain` before wrapping it in ANSI, and emits no
    /// ANSI at all when colour is off.
    private func colored(_ text: String, _ code: String) -> TerminalLine {
        TerminalLine.styled(text, code, color: style.color)
    }

    private func styled(_ outcome: CapabilityRequirementOutcome) -> TerminalLine {
        let text = Self.label(for: outcome)
        switch outcome {
        case .satisfied, .prohibitedAbsent: return colored(text, "32")
        case .evidenceMissing, .configurationEvidenceMissing, .prohibitedPresent:
            return colored(text, "31")
        case .unknownCapability, .inconclusive: return colored(text, "33")
        case .optionalPresent, .optionalAbsent: return colored(text, "90")
        }
    }

    // MARK: the catalogue

    public func terminal(catalogue: [CapabilityDescriptor]) -> String {
        var lines: [TerminalLine] = []
        for platform in CapabilityPlatform.allCases {
            let descriptors = catalogue.filter { $0.platform == platform }
            guard !descriptors.isEmpty else { continue }
            lines.append("\(platform.title) (\(descriptors.count))")
            lines.append("")
            for descriptor in descriptors {
                lines.append("  \(descriptor.id)")
                lines.append("    \(descriptor.title)")
                lines.append("    \(descriptor.purpose)")
                let signals = descriptor.signals
                    .map { signal in
                        let base = "\(signal.kind.title) '\(signal.value)'"
                        guard !signal.requiredArrayMembers.isEmpty else { return base }
                        return base + " containing \(signal.requiredArrayMembers.map { "'\($0)'" }.joined(separator: " or "))"
                    }
                    .joined(separator: ", ")
                lines.append("    detects: \(signals.isEmpty ? "nothing" : signals)")
                lines.append("    reaches: \(descriptor.reachableLevels.map(\.rawValue).joined(separator: ", "))")
                if !descriptor.requiredEntitlements.isEmpty {
                    lines.append("    entitlements: \(descriptor.requiredEntitlements.joined(separator: ", "))")
                }
                if !descriptor.requiredPermissions.isEmpty {
                    lines.append("    authorization: \(descriptor.requiredPermissions.joined(separator: ", "))")
                }
                if style.verbose {
                    for risk in descriptor.lifecycleRisks { lines.append("    lifecycle: \(risk)") }
                    for risk in descriptor.privacyRisks { lines.append("    privacy: \(risk)") }
                    for step in descriptor.verificationRequirements { lines.append("    verify: \(step)") }
                    for limit in descriptor.cannotEstablish { lines.append("    - \(limit)") }
                    for reference in descriptor.references { lines.append("    see: \(reference)") }
                }
                lines.append("")
            }
        }
        lines.append(
            "Listing a capability does not detect it. 'apex ecosystem inspect' reads the project; 'apex ecosystem validate' judges it against \(CapabilityPolicy.defaultRelativePath)."
        )
        return lines.joinedDocument()
    }

    public func markdown(catalogue: [CapabilityDescriptor]) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX platform capability catalogue")
        lines.append("")
        lines.append("\(catalogue.count) capabilities. Every one is detected by reading files, so every observation stops at a source or configuration declaration.")
        lines.append("")
        for platform in CapabilityPlatform.allCases {
            let descriptors = catalogue.filter { $0.platform == platform }
            guard !descriptors.isEmpty else { continue }
            lines.append("## \(platform.title)")
            lines.append("")
            lines.append("| Capability | Detected from | Reaches |")
            lines.append("| --- | --- | --- |")
            for descriptor in descriptors {
                // Assembled as structure on purpose, so each value inside it
                // is escaped here rather than by the interpolation.
                let signals = descriptor.signals
                    .map { "\(SafeText.markdown($0.kind.title)) `\(SafeText.markdown($0.value))`" }
                    .joined(separator: ", ")
                lines.append(
                    "| `\(descriptor.id)` | \(raw: signals.isEmpty ? "_nothing_" : signals) | \(descriptor.reachableLevels.map(\.rawValue).joined(separator: ", ")) |"
                )
            }
            lines.append("")
        }
        return lines.joinedDocument()
    }

    // MARK: a detection and its policy verdict

    public func terminal(_ report: EcosystemReport) -> String {
        var lines: [TerminalLine] = []
        lines.append("Capability inventory — \(report.projectName)\(report.componentID.map { " [\($0)]" } ?? "")")
        lines.append("")

        let detected = report.detection.capabilityIDs
        if detected.isEmpty {
            lines.append("  no catalogued capability is declared in the \(report.detection.sourceFileCount) source file(s) and \(report.detection.configurationFileCount) configuration document(s) in scope")
        }
        for capabilityID in detected {
            let observations = report.detection.observations(for: capabilityID)
            let levels = observations.map(\.level.rawValue)
            var ordered: [String] = []
            for level in levels where !ordered.contains(level) { ordered.append(level) }
            lines.append("  \(capabilityID)  [\(ordered.joined(separator: ", "))]")
            for observation in observations {
                let location = observation.line.map { "\(observation.path):\($0)" } ?? observation.path
                lines.append("      \(location) — \(observation.detail)")
            }
        }
        lines.append("")

        if report.evaluations.isEmpty {
            lines.append("No \(CapabilityPolicy.defaultRelativePath), so nothing was judged.")
        } else {
            lines.append("Policy — \(report.policyPath ?? CapabilityPolicy.defaultRelativePath)")
            lines.append("")
            for evaluation in report.evaluations {
                let width = Self.label(for: evaluation.outcome).count
                let pad = String(repeating: " ", count: max(0, 14 - width))
                lines.append("  \(styled(evaluation.outcome))\(raw: pad)  \(evaluation.capabilityID) (\(evaluation.requirement.rawValue))")
                lines.append("      \(evaluation.summary)")
                if let rationale = evaluation.rationale, style.verbose {
                    lines.append("      rationale: \(rationale)")
                }
            }
            lines.append("")
            lines.append("\(report.satisfiedCount) satisfied, \(report.gateFailures.count) failing, \(report.indeterminateCount) that established nothing.")
        }

        if !report.detection.unreadable.isEmpty {
            lines.append("")
            lines.append("Could not read (\(report.detection.unreadable.count))")
            for failure in report.detection.unreadable {
                lines.append("  \(failure.path) \(failure.reason)")
            }
        }

        lines.append("")
        for limitation in report.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    public func markdown(_ report: EcosystemReport) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX capability inventory")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Project | \(report.projectName) |")
        if let componentID = report.componentID {
            lines.append("| Component | `\(componentID)` |")
        }
        if let policyPath = report.policyPath {
            lines.append("| Policy | `\(policyPath)` |")
        } else {
            lines.append("| Policy | _none declared_ |")
        }
        lines.append("| Capabilities observed | \(report.detection.capabilityIDs.count) |")
        lines.append("| Observations | \(report.detection.observations.count) |")
        lines.append("| Source files in scope | \(report.detection.sourceFileCount) |")
        lines.append("| Configuration documents in scope | \(report.detection.configurationFileCount) |")
        lines.append("| Documents unreadable | \(report.detection.unreadable.count) |")
        lines.append("")

        if !report.evaluations.isEmpty {
            lines.append("## Declared requirements")
            lines.append("")
            lines.append("| Capability | Requirement | Outcome | Observations |")
            lines.append("| --- | --- | --- | --- |")
            for evaluation in report.evaluations {
                lines.append(
                    "| `\(evaluation.capabilityID)` | \(evaluation.requirement.rawValue) | \(Self.label(for: evaluation.outcome)) | \(evaluation.observationCount) |"
                )
            }
            lines.append("")
        }

        if !report.gateFailures.isEmpty {
            lines.append("## Why this did not pass")
            lines.append("")
            for failure in report.gateFailures {
                lines.append("- \(failure)")
            }
            lines.append("")
            let rationales = report.evaluations.filter { $0.rationale != nil && $0.outcome.failsGate }
            if !rationales.isEmpty {
                lines.append("Why each was declared:")
                lines.append("")
                for evaluation in rationales {
                    lines.append("- `\(evaluation.capabilityID)`: \(evaluation.rationale)")
                }
                lines.append("")
            }
        }

        if !report.detection.observations.isEmpty {
            lines.append("## Observations")
            lines.append("")
            lines.append("| Capability | Level | Where | What |")
            lines.append("| --- | --- | --- | --- |")
            for observation in report.detection.observations {
                let location = observation.line.map { "\(observation.path):\($0)" } ?? observation.path
                lines.append(
                    "| `\(observation.capabilityID)` | \(observation.level.rawValue) | `\(location)` | \(observation.detail) |"
                )
            }
            lines.append("")
        }

        lines.append("## What this does not establish")
        lines.append("")
        for limitation in report.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    // MARK: declared models

    public func terminal(_ validation: IntelligenceValidation) -> String {
        var lines: [TerminalLine] = []
        lines.append("On-device intelligence — \(validation.projectName) (\(validation.suitePath))")
        lines.append("")
        for model in validation.models {
            lines.append("  \(model.modelID)  \(model.version)  [\(model.format.rawValue)]")
            lines.append("      artifact: \(model.artifactPath)")
            let declared = model.declaredByteCount.map { "\($0)" } ?? "not declared"
            let observed = model.observedByteCount.map { "\($0)" } ?? "not read"
            lines.append("      bytes: declared \(declared), on disk \(observed)")
            if let digest = model.digest {
                lines.append("      sha256: \(digest.state.rawValue)\(digest.backend.map { " via \($0)" } ?? "")")
                if let computed = digest.computed { lines.append("        computed \(computed)") }
                if let claimed = digest.declared, digest.state != .matched {
                    lines.append("        declared \(claimed)")
                }
                if let detail = digest.detail { lines.append("        \(detail)") }
            }
            if !model.declaredMetrics.isEmpty {
                lines.append("      metrics: \(model.declaredMetrics.joined(separator: ", "))")
            }
            for problem in model.defects {
                lines.append("      \(colored("defect", "31")) \(problem.severity.rawValue) [\(problem.code.rawValue)]")
                lines.append("        \(problem.message)")
            }
            for problem in model.incompleteness {
                lines.append("      \(colored("not checked", "33")) [\(problem.code.rawValue)]")
                lines.append("        \(problem.message)")
            }
            lines.append("")
        }
        lines.append("\(validation.defectCount) defect(s), \(validation.incompletenessCount) detail(s) APEX could not check, across \(validation.models.count) declared model(s).")
        lines.append("")
        for limitation in validation.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    public func markdown(_ validation: IntelligenceValidation) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX on-device intelligence")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Project | \(validation.projectName) |")
        lines.append("| Document | `\(validation.suitePath)` |")
        lines.append("| Models | \(validation.models.count) |")
        lines.append("| Defects | \(validation.defectCount) |")
        lines.append("| Not checked | \(validation.incompletenessCount) |")
        lines.append("")
        lines.append("| Model | Version | Format | Declared bytes | On disk | SHA-256 | Defects |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- |")
        for model in validation.models {
            lines.append(
                "| `\(model.modelID)` | \(model.version) | \(model.format.rawValue) | \(model.declaredByteCount.map { "\($0)" } ?? "—") | \(model.observedByteCount.map { "\($0)" } ?? "—") | \(model.digest?.state.rawValue ?? "absent") | \(model.defects.count) |"
            )
        }
        lines.append("")
        let problems = validation.models.flatMap(\.problems)
        if !problems.isEmpty {
            lines.append("## Problems")
            lines.append("")
            lines.append("| Model | Code | Severity | Checked | Detail |")
            lines.append("| --- | --- | --- | --- | --- |")
            for problem in problems {
                lines.append(
                    "| `\(problem.modelID)` | \(problem.code.rawValue) | \(problem.severity.rawValue) | \(problem.code.isIncompleteness ? "not checked" : "checked") | \(problem.message) |"
                )
            }
            lines.append("")
        }
        lines.append("## What this does not establish")
        lines.append("")
        for limitation in validation.limitations {
            lines.append("- \(limitation)")
        }
        return lines.joinedDocument()
    }

    // MARK: format dispatch

    public func render(catalogue: [CapabilityDescriptor], as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(catalogue)
        case .markdown: return markdown(catalogue: catalogue)
        case .terminal: return terminal(catalogue: catalogue)
        }
    }

    public func render(_ report: EcosystemReport, as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(report)
        case .markdown: return markdown(report)
        case .terminal: return terminal(report)
        }
    }

    public func render(_ validation: IntelligenceValidation, as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(validation)
        case .markdown: return markdown(validation)
        case .terminal: return terminal(validation)
        }
    }
}
