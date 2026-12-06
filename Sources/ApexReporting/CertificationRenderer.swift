import ApexCertification
import ApexCore
import Foundation

/// Renders artifact inspections, certification gates and native verification
/// plans.
///
/// Rendering identical stored evidence twice produces identical text: nothing
/// here reads a clock, a path or the environment. Every value out of an
/// artifact — an entry name, a bundle identifier, an ABI directory — goes
/// through ``MarkdownLine`` or ``TerminalLine``, which matters more here than
/// anywhere else in APEX: an archive entry name is chosen by whoever built the
/// artifact, and an artifact is the most attacker-adjacent input the tool
/// reads.
public struct CertificationRenderer: Sendable {
    public let style: ReportRenderer.Style

    public init(style: ReportRenderer.Style) {
        self.style = style
    }

    private func colored(_ text: String, _ code: String) -> TerminalLine {
        TerminalLine.styled(text, code, color: style.color)
    }

    private func styled(_ outcome: CertificationOutcome) -> TerminalLine {
        switch outcome {
        case .passed: return colored(outcome.label, "32")
        case .failed: return colored(outcome.label, "31")
        case .incomplete, .inconclusive: return colored(outcome.label, "33")
        case .waived: return colored(outcome.label, "35")
        case .unsupported, .notExecuted: return colored(outcome.label, "90")
        }
    }

    private func padding(_ text: String, to width: Int) -> TerminalLine {
        TerminalLine(raw: String(repeating: " ", count: max(1, width - text.count)))
    }

    // MARK: artifact inspection

    public func terminal(_ inspection: ArtifactInspection) -> String {
        var lines: [TerminalLine] = []
        let artifact = inspection.artifact
        lines.append(colored("\(Apex.name) \(inspection.apexVersion) — artifact inspection", "1"))
        lines.append("Artifact: \(artifact.path) [\(artifact.kind.rawValue)]")
        lines.append("Bytes:    \(artifact.byteCount.map { "\($0)" } ?? "not read")")
        lines.append("SHA-256:  \(artifact.digest.state.rawValue)\(artifact.digest.backend.map { " via \($0)" } ?? "")")
        if let computed = artifact.digest.computed { lines.append("          \(computed)") }
        if let identity = artifact.identity {
            lines.append("Identity: \(identity.identifier)")
            lines.append("          version \(identity.marketingVersion ?? "not read") (build \(identity.buildVersion ?? "not read"))")
        } else {
            lines.append("Identity: not read from the artifact")
        }
        if !artifact.architectures.isEmpty {
            lines.append("Arch:     \(artifact.architectures.joined(separator: ", "))")
            lines.append("Platform: \(artifact.executablePlatform ?? "not declared in the artifact, so not established")")
        }
        lines.append("")

        if let refusal = inspection.refusal {
            lines.append(colored("Refused", "1"))
            lines.append("  \(refusal)")
            lines.append("")
        }

        if let archive = artifact.archive {
            lines.append(colored("Archive", "1"))
            lines.append("  entries:              \(archive.entries.count)")
            lines.append("  declared uncompressed: \(archive.declaredUncompressedBytes) bytes")
            if archive.findings.isEmpty {
                lines.append("  no archive defect was found")
            }
            for finding in archive.findings {
                let marker = finding.defect.refusesExtraction ? colored("unsafe", "31") : colored("note", "33")
                lines.append("  \(marker) [\(finding.defect.rawValue)]\(finding.entry.map { " \($0)" } ?? "")")
                lines.append("    \(finding.detail)")
            }
            lines.append("")
        }

        if !artifact.embeddedFrameworks.isEmpty {
            lines.append(colored("Embedded frameworks (\(artifact.embeddedFrameworks.count))", "1"))
            for framework in artifact.embeddedFrameworks { lines.append("  \(framework)") }
            lines.append("")
        }
        if !artifact.extensions.isEmpty {
            lines.append(colored("Extensions and components (\(artifact.extensions.count))", "1"))
            for item in artifact.extensions { lines.append("  \(item)") }
            lines.append("")
        }

        if let signature = inspection.signature {
            lines.append(colored("Signature", "1"))
            lines.append("  state:        \(signature.state.rawValue)")
            lines.append("  identity:     \(signature.signingIdentity ?? "not observed")")
            lines.append("  permissions:  \(signature.permissions.isEmpty ? "none read" : signature.permissions.joined(separator: ", ")) (\(signature.permissionSource.rawValue))")
            lines.append("  profile:      \(signature.provisioningProfilePresent ? "present" : "absent"), \(signature.provisioningProfileInspected ? "inspected" : "not inspected")")
            lines.append("  distribution: \(signature.distributionEligibility.rawValue)")
            for observation in signature.observations { lines.append("  - \(observation)") }
            for embedded in signature.embedded {
                lines.append("  \(embedded.path): \(embedded.state.rawValue)")
            }
            lines.append("")
        }

        if let composition = inspection.runtimeComposition {
            lines.append(colored("Runtime composition", "1"))
            lines.append("  declared: \(composition.declared.rawValue)")
            lines.append("  verdict:  \(composition.verdict.rawValue)")
            for signal in composition.signals {
                lines.append("  signal:   \(signal.name) [\(signal.kind.rawValue)] consistent with \(signal.suggests.rawValue)")
            }
            if !composition.unexpectedFrameworks.isEmpty {
                lines.append("  unexpected: \(composition.unexpectedFrameworks.joined(separator: ", "))")
            }
            lines.append("")
        }

        if !artifact.observations.isEmpty {
            lines.append(colored("Observations", "1"))
            for observation in artifact.observations { lines.append("  - \(observation)") }
            lines.append("")
        }

        lines.append(colored("Limitations", "1"))
        for limitation in orderedLimitations(inspection) { lines.append("  - \(limitation)") }
        return lines.joinedDocument()
    }

    public func markdown(_ inspection: ArtifactInspection) -> String {
        var lines: [MarkdownLine] = []
        let artifact = inspection.artifact
        lines.append("# APEX artifact inspection")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Artifact | `\(artifact.path)` |")
        lines.append("| Kind | \(artifact.kind.rawValue) |")
        lines.append("| Bytes | \(artifact.byteCount.map { "\($0)" } ?? "not read") |")
        lines.append("| SHA-256 | \(artifact.digest.state.rawValue)\(artifact.digest.computed.map { " `\($0)`" } ?? "") |")
        lines.append("| Identifier | \(artifact.identity?.identifier ?? "not read") |")
        lines.append("| Version | \(artifact.identity?.marketingVersion ?? "not read") |")
        lines.append("| Architectures | \(artifact.architectures.isEmpty ? "not read" : artifact.architectures.joined(separator: ", ")) |")
        lines.append("| Target platform | \(artifact.executablePlatform ?? "not established") |")
        lines.append("")
        if let refusal = inspection.refusal {
            lines.append("## Refused")
            lines.append("")
            lines.append("\(refusal)")
            lines.append("")
        }
        if let archive = artifact.archive, !archive.findings.isEmpty {
            lines.append("## Archive findings")
            lines.append("")
            lines.append("| Defect | Entry | Unsafe to extract | Detail |")
            lines.append("| --- | --- | --- | --- |")
            for finding in archive.findings {
                lines.append("| `\(finding.defect.rawValue)` | \(finding.entry.map { "`\($0)`" } ?? "—") | \(finding.defect.refusesExtraction ? "yes" : "no") | \(finding.detail) |")
            }
            lines.append("")
        }
        if !artifact.observations.isEmpty {
            lines.append("## Observations")
            lines.append("")
            for observation in artifact.observations { lines.append("- \(observation)") }
            lines.append("")
        }
        lines.append("## Limitations")
        lines.append("")
        for limitation in orderedLimitations(inspection) { lines.append("- \(limitation)") }
        return lines.joinedDocument()
    }

    private func orderedLimitations(_ inspection: ArtifactInspection) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for limitation in inspection.artifact.limitations
            + (inspection.signature?.limitations ?? [])
            + (inspection.runtimeComposition?.limitations ?? []) {
            if seen.insert(limitation).inserted { result.append(limitation) }
        }
        return result
    }

    // MARK: the gate

    public func terminal(_ report: CertificationReport) -> String {
        var lines: [TerminalLine] = []
        lines.append(colored("\(Apex.name) \(report.apexVersion) — release certification", "1"))
        lines.append("Project:   \(report.projectName)")
        lines.append("Candidate: \(report.candidateID)")
        lines.append("Stage:     \(report.stage.rawValue)")
        lines.append("Platform:  \(report.platform.rawValue)")
        lines.append("App:       \(report.application.identifier)\(report.application.marketingVersion.map { " \($0)" } ?? "")")
        lines.append("Policy:    \(report.policyPath)")
        let verdict = report.passed ? colored("PASSED", "32") : colored("FAILED", "31")
        lines.append("Verdict:   \(verdict)  (\(report.blockers.count) blocker(s), \(report.waived.count) waived, \(report.results.count) requirement(s))")
        lines.append("")

        lines.append(colored("Requirements", "1"))
        if report.results.isEmpty {
            lines.append("  none declared for this stage, so nothing was checked and the gate did not pass")
        }
        for result in report.results {
            let mandatory = result.mandatory ? "mandatory" : "advisory "
            lines.append("  \(styled(result.outcome))\(padding(result.outcome.label, to: 13))\(result.requirement.rawValue)  (\(mandatory))")
            lines.append("      \(result.summary)")
            if let provenance = result.provenance {
                lines.append("      evidence: \(provenance.rawValue)")
            }
            if let waived = result.waivedOutcome, let waiver = result.waiver {
                lines.append("      \(colored("waived", "35")) from \(waived.rawValue) by \(waiver.approvedBy), expires \(ISO8601DateFormatter().string(from: waiver.expiresAt))")
                lines.append("      because: \(waiver.rationale)")
            }
            if let rationale = result.rationale, style.verbose {
                lines.append("      required because: \(rationale)")
            }
            if style.verbose {
                for limitation in result.limitations { lines.append("      - \(limitation)") }
            }
        }
        lines.append("")

        if !report.inapplicableWaivers.isEmpty {
            lines.append(colored("Waivers not in force (\(report.inapplicableWaivers.count))", "1"))
            for waiver in report.inapplicableWaivers {
                lines.append("  \(waiver.requirement): expired \(ISO8601DateFormatter().string(from: waiver.expiresAt)) or declared for another stage")
            }
            lines.append("")
        }

        lines.append(colored("Limitations", "1"))
        for limitation in report.limitations { lines.append("  - \(limitation)") }
        lines.append("")
        lines.append("\(report.assuranceStatement)")
        return lines.joinedDocument()
    }

    public func markdown(_ report: CertificationReport) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX release certification")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Project | \(report.projectName) |")
        lines.append("| Candidate | \(report.candidateID) |")
        lines.append("| Stage | \(report.stage.rawValue) |")
        lines.append("| Platform | \(report.platform.rawValue) |")
        lines.append("| Application | `\(report.application.identifier)` |")
        lines.append("| Policy | `\(report.policyPath)` |")
        lines.append("| Verdict | \(report.passed ? "PASSED" : "FAILED") |")
        lines.append("| Blockers | \(report.blockers.count) |")
        lines.append("| Waived | \(report.waived.count) |")
        lines.append("")
        lines.append("| Requirement | Outcome | Mandatory | Evidence | Summary |")
        lines.append("| --- | --- | --- | --- | --- |")
        for result in report.results {
            lines.append(
                "| `\(result.requirement.rawValue)` | \(result.outcome.rawValue) | \(result.mandatory ? "yes" : "no") | \(result.provenance?.rawValue ?? "—") | \(result.summary) |"
            )
        }
        lines.append("")
        if !report.waived.isEmpty {
            lines.append("## Waived")
            lines.append("")
            lines.append("A waiver does not turn a failed check into a passing one. Each row records what the outcome would have been and who accepted it.")
            lines.append("")
            lines.append("| Requirement | Would have been | Approved by | Expires | Because |")
            lines.append("| --- | --- | --- | --- | --- |")
            for result in report.waived {
                lines.append(
                    "| `\(result.requirement.rawValue)` | \(result.waivedOutcome?.rawValue ?? "—") | \(result.waiver?.approvedBy ?? "—") | \(result.waiver.map { ISO8601DateFormatter().string(from: $0.expiresAt) } ?? "—") | \(result.waiver?.rationale ?? "—") |"
                )
            }
            lines.append("")
        }
        if !report.inapplicableWaivers.isEmpty {
            lines.append("## Waivers not in force")
            lines.append("")
            for waiver in report.inapplicableWaivers {
                lines.append("- `\(waiver.requirement)`: expires \(ISO8601DateFormatter().string(from: waiver.expiresAt)), approved by \(waiver.approvedBy)")
            }
            lines.append("")
        }
        lines.append("## Limitations")
        lines.append("")
        for limitation in report.limitations { lines.append("- \(limitation)") }
        lines.append("")
        lines.append("\(report.assuranceStatement)")
        return lines.joinedDocument()
    }

    // MARK: the plan

    public func terminal(_ plan: NativeVerificationPlan) -> String {
        var lines: [TerminalLine] = []
        lines.append(colored("\(Apex.name) \(plan.apexVersion) — native verification plan", "1"))
        lines.append("Project: \(plan.projectName)")
        lines.append("Host:    \(plan.hostPlatform)")
        lines.append("Steps:   \(plan.available.count) available here, \(plan.blocked.count) blocked")
        lines.append("")
        for platform in [CertificationPlatform.apple, .android, .portable] {
            let steps = plan.requirements.filter { $0.platform == platform }
            guard !steps.isEmpty else { continue }
            lines.append(colored(platform.rawValue, "1"))
            for step in steps {
                let marker = step.availableHere ? colored("available", "32") : colored("blocked  ", "31")
                lines.append("  \(marker) \(step.id)  \(step.title)")
                lines.append("      requires: \(step.requires)")
                if let blocker = step.blocker { lines.append("      blocker:  \(blocker)") }
                if let action = step.ownerAction { lines.append("      owner:    \(action)") }
                if let megabytes = step.estimatedDownloadMegabytes {
                    lines.append("      download: about \(megabytes) MB (estimate, not measured)")
                }
                if step.cost == .paidService { lines.append("      cost:     \(colored("paid service", "33"))") }
                if step.requiresPhysicalDevice { lines.append("      needs a physical device") }
                if step.requiresSigningMaterial { lines.append("      needs signing material the owner holds") }
                for command in step.commands { lines.append("      $ \(command)") }
            }
            lines.append("")
        }
        lines.append(colored("Limitations", "1"))
        for limitation in plan.limitations { lines.append("  - \(limitation)") }
        return lines.joinedDocument()
    }

    public func markdown(_ plan: NativeVerificationPlan) -> String {
        var lines: [MarkdownLine] = []
        lines.append("# APEX native verification plan")
        lines.append("")
        lines.append("| | |")
        lines.append("| --- | --- |")
        lines.append("| Project | \(plan.projectName) |")
        lines.append("| Host | \(plan.hostPlatform) |")
        lines.append("| Available here | \(plan.available.count) |")
        lines.append("| Blocked | \(plan.blocked.count) |")
        lines.append("")
        lines.append("| Step | Platform | Available | Cost | Requires | Blocker |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for step in plan.requirements {
            lines.append(
                "| `\(step.id)` | \(step.platform.rawValue) | \(step.availableHere ? "yes" : "no") | \(step.cost.rawValue) | \(step.requires) | \(step.blocker ?? "—") |"
            )
        }
        lines.append("")
        for step in plan.requirements where !step.commands.isEmpty {
            lines.append("### \(step.id)")
            lines.append("")
            if let action = step.ownerAction { lines.append("\(action)") ; lines.append("") }
            lines.append("```sh")
            for command in step.commands { lines.append("\(command)") }
            lines.append("```")
            lines.append("")
        }
        lines.append("## Limitations")
        lines.append("")
        for limitation in plan.limitations { lines.append("- \(limitation)") }
        return lines.joinedDocument()
    }

    // MARK: dispatch

    public func render(_ inspection: ArtifactInspection, as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(inspection)
        case .markdown: return markdown(inspection)
        case .terminal: return terminal(inspection)
        }
    }

    public func render(_ report: CertificationReport, as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(report)
        case .markdown: return markdown(report)
        case .terminal: return terminal(report)
        }
    }

    public func render(_ plan: NativeVerificationPlan, as format: ReportFormat) throws -> String {
        switch format {
        case .json: return try ApexJSON.string(plan)
        case .markdown: return markdown(plan)
        case .terminal: return terminal(plan)
        }
    }
}
