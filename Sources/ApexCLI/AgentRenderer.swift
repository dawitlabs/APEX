import ApexAgent
import ApexCore
import ApexReporting
import Foundation

/// Renders the agent layer's documents for a terminal.
///
/// It lives in the CLI rather than in `ApexReporting` because `ApexAgent`
/// already depends on `ApexReporting`, and the dependency cannot run both
/// ways. Everything here is built from ``TerminalLine``, so a value read out
/// of the inspected project cannot carry an escape sequence into the terminal.
enum AgentRenderer {
    static func context(_ document: AgentContext, verbose: Bool) -> String {
        var lines: [TerminalLine] = []
        lines.append("APEX engineering context — \(document.projectName)")
        lines.append("")
        lines.append("  revision         \(document.sourceRevision ?? "not recorded")")
        lines.append("  branch           \(document.branch ?? "not recorded")")
        lines.append("  focus            \(document.focus.rawValue)")
        lines.append("  size             \(document.byteCount) bytes, \(document.characterCount) characters, budget \(document.byteBudget)")
        lines.append("")

        lines.append("Inventory")
        lines.append("  ecosystems       \(document.ecosystems.isEmpty ? "none detected" : document.ecosystems.joined(separator: ", "))")
        lines.append("  components       \(document.componentCount)")
        lines.append("  sources          \(document.productionSourceCount) production, \(document.testSourceCount) test")
        if document.inventoryTruncated {
            lines.append("  TRUNCATED        the walk stopped at the configured file limit; this inventory is incomplete")
        }
        lines.append("")

        lines.append("Verification")
        lines.append("  stored run       \(document.verificationStatus ?? "none")")
        lines.append("  freshness        \(document.verificationFreshness.rawValue) — \(document.verificationFreshness.explanation)")
        for check in document.checks {
            lines.append("    \(check.checkID)  \(check.outcome)\(check.testsExecuted.map { " (\($0) tests executed)" } ?? "")")
        }
        lines.append("")

        lines.append("Audit")
        lines.append("  rules evaluated  \(document.rulesEvaluated), of which \(document.rulesEstablishingAbsence) established an absence")
        if document.findingCountsBySeverity.isEmpty {
            lines.append("  findings         none. Absence of a finding is not a pass: see the incomplete rules below.")
        } else {
            let summary = document.findingCountsBySeverity
                .sorted { $0.key < $1.key }
                .map { "\($0.value) \($0.key)" }
                .joined(separator: ", ")
            lines.append("  findings         \(summary)")
        }
        for failure in document.gateFailures {
            lines.append("  GATE             \(failure)")
        }
        for finding in document.findings.prefix(verbose ? 200 : 12) {
            lines.append("    \(finding.severity)  \(finding.ruleID)  \(finding.path)\(finding.line.map { ":\($0)" } ?? "")")
            lines.append("      \(finding.message)")
        }
        if !verbose, document.findings.count > 12 {
            lines.append("    … \(document.findings.count - 12) more; pass --verbose or --format json")
        }
        if verbose {
            for rule in document.incompleteRules {
                lines.append("    \(rule.outcome)  \(rule.ruleID): \(rule.summary)")
            }
        }
        lines.append("")

        if !document.performanceBudgets.isEmpty || !document.performanceBaselines.isEmpty {
            lines.append("Performance")
            for budget in document.performanceBudgets { lines.append("  budget           \(budget)") }
            for baseline in document.performanceBaselines { lines.append("  baseline         \(baseline)") }
            lines.append("")
        }

        if !document.releaseStagesDeclared.isEmpty {
            lines.append("Release")
            lines.append("  stages declared  \(document.releaseStagesDeclared.joined(separator: ", "))")
            for blocker in document.releaseBlockers { lines.append("  BLOCKER          \(blocker)") }
            lines.append("")
        }

        if let objective = document.checkpointObjective {
            lines.append("Checkpoint")
            lines.append("  objective        \(objective)")
            for decision in document.ownerDecisions { lines.append("  owner decided    \(decision)") }
            lines.append("")
        }

        if !document.omissions.isEmpty {
            lines.append("Omitted")
            for omission in document.omissions {
                lines.append("  \(omission.section): \(omission.omitted) — \(omission.reason)")
                lines.append("    retrieve with: \(omission.retrieveWith)")
            }
            lines.append("")
        }

        lines.append("Limitations")
        for limitation in document.limitations {
            lines.append("  - \(limitation)")
        }
        return lines.map(\.text).joined(separator: "\n")
    }

    static func checkpoint(_ checkpoint: Checkpoint) -> String {
        var lines: [TerminalLine] = []
        lines.append("APEX engineering checkpoint")
        lines.append("")
        lines.append("  recorded         \(checkpoint.recordedAt)")
        lines.append("  revision         \(checkpoint.sourceRevision ?? "not recorded")")
        lines.append("  branch           \(checkpoint.branch ?? "not recorded")")
        lines.append("  working tree     \(checkpoint.workingTreeNote)")
        lines.append("  objective        \(checkpoint.objective ?? "not stated")")
        lines.append("")
        section(&lines, "Completed", checkpoint.completed)
        section(&lines, "Verification executed", checkpoint.verificationExecuted)
        section(&lines, "Outstanding failures", checkpoint.outstandingFailures)
        section(&lines, "Unsupported here", checkpoint.unsupportedOperations)
        section(&lines, "Owner decisions", checkpoint.ownerDecisions)
        if let next = checkpoint.recommendedNextAction {
            lines.append("Recommended next action")
            lines.append("  \(next)")
            lines.append("  This is a recommendation to put to the owner, not an authorization to do it.")
            lines.append("")
        }
        section(&lines, "Limitations", checkpoint.limitations)
        return lines.map(\.text).joined(separator: "\n")
    }

    private static func section(_ lines: inout [TerminalLine], _ title: String, _ items: [String]) {
        guard !items.isEmpty else { return }
        lines.append("\(title) (\(items.count))")
        for item in items { lines.append("  - \(item)") }
        lines.append("")
    }

    static func plans(_ plans: [InstallPlan], dryRun: Bool, scope: InstallScope) -> String {
        var lines: [TerminalLine] = []
        lines.append("apex agent install — \(scope.rawValue) scope\(dryRun ? ", dry run" : "")")
        lines.append("")
        for plan in plans {
            lines.append("\(plan.client.displayName)")
            for change in plan.changes {
                let marker = change.action.isConflict ? "CONFLICT" : change.action.rawValue
                lines.append("  \(marker.padding(toLength: 22, withPad: " ", startingAt: 0)) \(change.label)")
                if let note = change.note {
                    lines.append("    \(note)")
                }
            }
            for command in plan.commands {
                lines.append("  run yourself:   \(command)")
            }
            for note in plan.notes {
                lines.append("  note:           \(note)")
            }
            lines.append("")
        }
        return lines.map(\.text).joined(separator: "\n")
    }

    static func planValue(_ plan: InstallPlan) -> JSONValue {
        .object([
            "client": .string(plan.client.rawValue),
            "scope": .string(plan.scope.rawValue),
            "idempotent": .bool(plan.isIdempotent),
            "changes": .array(plan.changes.map {
                .object([
                    "path": .string($0.label),
                    "action": .string($0.action.rawValue),
                    "kind": .string($0.kind),
                    "note": $0.note.map { JSONValue.string($0) } ?? .null,
                ])
            }),
            "commands": .strings(plan.commands),
            "notes": .strings(plan.notes),
        ])
    }
}
