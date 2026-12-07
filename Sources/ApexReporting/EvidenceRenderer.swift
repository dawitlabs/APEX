import ApexCertification
import ApexCore
import Foundation

/// Renders evidence envelopes and the correspondence judgement over them.
///
/// Every value here comes out of a JSON document somebody else wrote — a
/// project name, a branch, a producer string, a path — so it goes through
/// ``TerminalLine`` and ``MarkdownLine`` like every other untrusted value in
/// APEX. A report file is as attacker-adjacent as an artifact: it arrives as a
/// path on a command line and nothing has authenticated it.
public struct EvidenceRenderer: Sendable {
    public let style: ReportRenderer.Style

    public init(style: ReportRenderer.Style) {
        self.style = style
    }

    private func colored(_ text: String, _ code: String) -> TerminalLine {
        TerminalLine.styled(text, code, color: style.color)
    }

    private func styled(_ outcome: CorrespondenceOutcome) -> TerminalLine {
        switch outcome {
        case .matched: return colored("MATCH", "32")
        case .mismatched: return colored("MISMATCH", "31")
        case .indeterminate: return colored("INDETERMINATE", "33")
        case .notApplicable: return colored("n/a", "90")
        }
    }

    private func envelopeRows(_ envelope: EvidenceEnvelope) -> [TerminalLine] {
        var lines: [TerminalLine] = []
        lines.append("Kind:      \(envelope.evidenceKind ?? "not stated")")
        lines.append("Producer:  \(envelope.producer ?? "not stated") \(envelope.producerVersion ?? "")")
        lines.append("Evidence:  \(envelope.evidenceID ?? "no identity recorded")")
        lines.append("Project:   \(envelope.project ?? "not stated")\(envelope.component.map { " / \($0)" } ?? "")")
        lines.append("Revision:  \(envelope.sourceRevision ?? "not stated")\(envelope.branch.map { " (\($0))" } ?? "")")
        lines.append("Tree:      \(envelope.workingTree.rawValue)")
        lines.append("Policy:    \(envelope.policyID ?? "not stated")")
        lines.append("Config:    \(envelope.configurationID ?? "not stated")")
        if let workload = envelope.workloadID { lines.append("Workload:  \(workload)") }
        if let artifact = envelope.artifactPath { lines.append("Artifact:  \(artifact)") }
        lines.append("Recorded:  \(envelope.recordedAt.map { FindingsRenderer.timestamp($0) } ?? "not stated")  (the producer's claim)")
        lines.append("Run:       \(envelope.completion.rawValue)")
        lines.append("Claimed:   \(envelope.trust?.rawValue ?? "no trust level claimed")")
        lines.append("Host:      \(envelope.environment ?? "not stated")")
        if let inputs = envelope.inputs {
            lines.append("Inputs:    \(inputs.combinedDigest ?? "no digest")")
            lines.append("           \(inputs.fileCount) file(s), \(inputs.totalByteCount) bytes\(inputs.truncated ? ", TRUNCATED" : "")")
            lines.append("           scope: \(inputs.scope.joined(separator: ", "))")
            for note in inputs.excluded.prefix(4) { lines.append("           excluded: \(note)") }
            for note in inputs.refused.prefix(4) { lines.append("           refused:  \(note)") }
        } else {
            lines.append("Inputs:    no input identity recorded")
        }
        return lines
    }

    // MARK: inspection

    public func terminal(_ inspection: EvidenceInspection) -> String {
        var lines: [TerminalLine] = []
        lines.append(colored("\(Apex.name) \(inspection.apexVersion) — evidence envelope", "1"))
        lines.append("Report:    \(inspection.path)")
        lines.append("")
        lines += envelopeRows(inspection.envelope)
        lines.append("")
        lines.append(colored("Limitations", "1"))
        for note in inspection.limitations { lines.append("  - \(note)") }
        return lines.joinedDocument()
    }

    public func markdown(_ inspection: EvidenceInspection) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX evidence envelope")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Report | `\(inspection.path)` |")
        lines.append("| Kind | \(inspection.envelope.evidenceKind ?? "not stated") |")
        lines.append("| Project | \(inspection.envelope.project ?? "not stated") |")
        lines.append("| Revision | `\(inspection.envelope.sourceRevision ?? "not stated")` |")
        lines.append("| Working tree | \(inspection.envelope.workingTree.rawValue) |")
        lines.append("| Run | \(inspection.envelope.completion.rawValue) |")
        lines.append("| Claimed trust | \(inspection.envelope.trust?.rawValue ?? "none") |")
        lines.append("| Inputs | `\(inspection.envelope.inputs?.combinedDigest ?? "no digest")` |")
        lines.append("")
        lines.append("## Limitations")
        lines.append("")
        for note in inspection.limitations { lines.append("- \(note)") }
        return lines.joinedDocument()
    }

    // MARK: assessment

    public func terminal(_ assessment: EvidenceAssessment) -> String {
        var lines: [TerminalLine] = []
        lines.append(colored("\(Apex.name) \(Apex.version) — evidence correspondence", "1"))
        lines.append("Report:    \(assessment.path)")
        let verdict = assessment.bindingMismatches.isEmpty
            ? colored("corresponds", "32")
            : colored("DOES NOT CORRESPOND", "31")
        lines.append("Verdict:   \(verdict)")
        lines.append("Trust:     \(assessment.effectiveTrust.rawValue) (established here)")
        if let declared = assessment.declaredTrust, assessment.overstatedTrust {
            lines.append("           the report claims \(declared.rawValue), which a document read from a path cannot establish")
        }
        if assessment.legacy {
            lines.append("           this report carries no envelope: it is legacy evidence")
        }
        lines.append("")
        lines += envelopeRows(assessment.envelope)
        lines.append("")
        lines.append(colored("Identity", "1"))
        let width = 16
        for field in assessment.fields {
            let label = field.field.rawValue
            lines.append("  \(styled(field.outcome))\(padding(field.outcome.rawValue, to: width))\(label)")
            lines.append("      \(field.detail)")
        }
        lines.append("")
        lines.append(colored("Limitations", "1"))
        for note in assessment.limitations { lines.append("  - \(note)") }
        return lines.joinedDocument()
    }

    private func padding(_ text: String, to width: Int) -> TerminalLine {
        TerminalLine(raw: String(repeating: " ", count: max(1, width - text.count)))
    }

    public func markdown(_ assessment: EvidenceAssessment) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX evidence correspondence")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Report | `\(assessment.path)` |")
        lines.append("| Kind | \(assessment.kind) |")
        lines.append("| Corresponds | \(assessment.bindingMismatches.isEmpty ? "yes" : "NO") |")
        lines.append("| Trust established | \(assessment.effectiveTrust.rawValue) |")
        lines.append("| Trust claimed | \(assessment.declaredTrust?.rawValue ?? "none") |")
        lines.append("| Legacy | \(assessment.legacy ? "yes" : "no") |")
        lines.append("")
        lines.append("| Field | Outcome | Expected | Found |")
        lines.append("| --- | --- | --- | --- |")
        for field in assessment.fields {
            lines.append("| \(field.field.rawValue) | \(field.outcome.rawValue) | `\(field.expected ?? "—")` | `\(field.found ?? "—")` |")
        }
        lines.append("")
        lines.append("## Limitations")
        lines.append("")
        for note in assessment.limitations { lines.append("- \(note)") }
        return lines.joinedDocument()
    }

    // MARK: dispatch

    public func render(_ inspection: EvidenceInspection, as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(inspection)
        case .markdown: return markdown(inspection)
        case .terminal: return terminal(inspection)
        }
    }

    public func render(_ assessment: EvidenceAssessment, as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(assessment)
        case .markdown: return markdown(assessment)
        case .terminal: return terminal(assessment)
        }
    }
}
