import ApexCore
import ApexDiscovery
import Foundation

/// What changed between two checks that cover the same thing.
public enum EvidenceChangeKind: String, Codable, Sendable, CaseIterable {
    /// Assurance was lost: a check that passed no longer does.
    case regression
    /// Assurance was gained: a check that did not pass now does.
    case improvement
    /// The check still fails, or still does not run.
    case unchangedAdverse = "unchanged_adverse"
    case unchangedPassing = "unchanged_passing"
    /// The check exists in only one of the two runs.
    case checkAdded = "check_added"
    case checkRemoved = "check_removed"
    /// Comparable, but what was verified is not the same.
    case scopeChanged = "scope_changed"
    /// Not comparable at all, such as a different toolchain under the same id.
    case incomparable
}

public struct EvidenceChange: Codable, Sendable, Equatable {
    public var checkID: String
    public var componentID: String?
    public var kind: EvidenceChangeKind
    public var baselineOutcome: String?
    public var currentOutcome: String?
    public var detail: String

    public init(
        checkID: String,
        componentID: String?,
        kind: EvidenceChangeKind,
        baselineOutcome: String?,
        currentOutcome: String?,
        detail: String
    ) {
        self.checkID = checkID
        self.componentID = componentID
        self.kind = kind
        self.baselineOutcome = baselineOutcome
        self.currentOutcome = currentOutcome
        self.detail = detail
    }

    public var scopeDescription: String {
        componentID.map { "\(checkID) [\($0)]" } ?? checkID
    }
}

/// The verdict for a whole comparison.
public enum DiffVerdict: String, Codable, Sendable {
    case regressed
    case improved
    case unchanged
    /// Comparable in part, but coverage or scope moved, so better and worse
    /// cannot be weighed against each other.
    case scopeChanged = "scope_changed"
    case incomparable
}

public struct EvidenceComparison: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var verdict: String
    public var baselineRunID: String
    public var currentRunID: String
    public var baselineGeneratedAt: Date
    public var currentGeneratedAt: Date
    public var changes: [EvidenceChange]
    public var notes: [String]

    public init(
        schemaVersion: Int = EvidenceComparison.currentSchemaVersion,
        verdict: String,
        baselineRunID: String,
        currentRunID: String,
        baselineGeneratedAt: Date,
        currentGeneratedAt: Date,
        changes: [EvidenceChange],
        notes: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.verdict = verdict
        self.baselineRunID = baselineRunID
        self.currentRunID = currentRunID
        self.baselineGeneratedAt = baselineGeneratedAt
        self.currentGeneratedAt = currentGeneratedAt
        self.changes = changes
        self.notes = notes
    }

    public var regressions: [EvidenceChange] { changes.filter { $0.kind == .regression } }
    public var improvements: [EvidenceChange] { changes.filter { $0.kind == .improvement } }

    /// A regression, or evidence that cannot be compared, is a failure. A
    /// coverage change on its own is not called an improvement.
    public var exitCode: ApexExitCode {
        switch verdict {
        case DiffVerdict.regressed.rawValue: return .verificationFailed
        case DiffVerdict.incomparable.rawValue: return .usageError
        default: return .success
        }
    }
}

/// Compares two evidence bundles, check by check and component by component.
///
/// The comparison is strictly like-for-like. Two checks are compared only when
/// their id *and* their component id match; anything else is an added, removed
/// or rescoped check and is reported as such. Fewer failures are never called
/// an improvement when the checks that used to find them stopped running: a
/// check that disappeared, or that went from `passed` to `skipped`,
/// `unsupported`, `not_executed` or `inconclusive`, is a regression.
public enum EvidenceDiff {
    public static func compare(baseline: RunRecord, current: RunRecord) -> EvidenceComparison {
        var changes: [EvidenceChange] = []
        var notes: [String] = []

        if baseline.evidence.schemaVersion != current.evidence.schemaVersion {
            notes.append("Evidence schema versions differ (\(baseline.evidence.schemaVersion) vs \(current.evidence.schemaVersion)). Both are supported by this APEX, so the comparison proceeded; a field absent from the older schema is reported as unknown, never as zero.")
        }
        if baseline.evidence.projectName != current.evidence.projectName {
            return EvidenceComparison(
                verdict: DiffVerdict.incomparable.rawValue,
                baselineRunID: baseline.evidence.runID,
                currentRunID: current.evidence.runID,
                baselineGeneratedAt: baseline.evidence.generatedAt,
                currentGeneratedAt: current.evidence.generatedAt,
                changes: [],
                notes: notes + [
                    "The two records describe different projects: '\(baseline.evidence.projectName)' and '\(current.evidence.projectName)'. Unrelated applications are not compared."
                ]
            )
        }
        if baseline.evidence.hostPlatform != current.evidence.hostPlatform
            || baseline.evidence.hostArchitecture != current.evidence.hostArchitecture {
            notes.append("The two runs were made on different hosts (\(baseline.evidence.hostPlatform) \(baseline.evidence.hostArchitecture) vs \(current.evidence.hostPlatform) \(current.evidence.hostArchitecture)). An outcome that changed with the host is not a change in the project.")
        }

        let baselineComponents = Set((baseline.evidence.inventory?.components ?? []).map(\.id))
        let currentComponents = Set((current.evidence.inventory?.components ?? []).map(\.id))
        for removed in baselineComponents.subtracting(currentComponents).sorted() {
            notes.append("Component '\(removed)' was in the baseline and is not in the current run. Its checks are reported as removed, not as fixed.")
        }
        for added in currentComponents.subtracting(baselineComponents).sorted() {
            notes.append("Component '\(added)' is new in the current run.")
        }

        var baselineByKey: [String: CheckEvidence] = [:]
        for check in baseline.evidence.checks { baselineByKey[key(check)] = check }
        var currentByKey: [String: CheckEvidence] = [:]
        for check in current.evidence.checks { currentByKey[key(check)] = check }

        for key in Set(baselineByKey.keys).union(currentByKey.keys).sorted() {
            let before = baselineByKey[key]
            let after = currentByKey[key]
            switch (before, after) {
            case (let before?, let after?):
                changes.append(contentsOf: compare(before: before, after: after))
            case (let before?, nil):
                changes.append(EvidenceChange(
                    checkID: before.checkID,
                    componentID: before.componentID,
                    kind: .checkRemoved,
                    baselineOutcome: before.outcome.rawValue,
                    currentOutcome: nil,
                    detail: before.outcome.isPassing
                        ? "a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement"
                        : "a check present in the baseline is absent from the current run"
                ))
            case (nil, let after?):
                changes.append(EvidenceChange(
                    checkID: after.checkID,
                    componentID: after.componentID,
                    kind: .checkAdded,
                    baselineOutcome: nil,
                    currentOutcome: after.outcome.rawValue,
                    detail: "a check not present in the baseline ran in the current run"
                ))
            case (nil, nil):
                continue
            }
        }

        changes.sort { lhs, rhs in
            if lhs.kind != rhs.kind { return severity(lhs.kind) < severity(rhs.kind) }
            return lhs.scopeDescription < rhs.scopeDescription
        }

        let verdict: DiffVerdict
        if changes.contains(where: { $0.kind == .incomparable }) {
            verdict = .incomparable
        } else if changes.contains(where: { $0.kind == .regression })
            || changes.contains(where: { $0.kind == .checkRemoved && $0.baselineOutcome == CheckOutcome.passed.rawValue }) {
            verdict = .regressed
        } else if changes.contains(where: { $0.kind == .scopeChanged }) {
            verdict = .scopeChanged
        } else if changes.contains(where: { $0.kind == .improvement }) {
            verdict = .improved
        } else {
            verdict = .unchanged
        }

        notes.append("A smaller failure count is not an improvement when the checks that reported those failures stopped running.")
        notes.append("A smaller executed-test count is reported as a coverage change, not a regression: tests are sometimes deleted on purpose.")

        return EvidenceComparison(
            verdict: verdict.rawValue,
            baselineRunID: baseline.evidence.runID,
            currentRunID: current.evidence.runID,
            baselineGeneratedAt: baseline.evidence.generatedAt,
            currentGeneratedAt: current.evidence.generatedAt,
            changes: changes,
            notes: notes
        )
    }

    /// Stable identity of a check's scope. Two checks are only ever compared
    /// when both parts match.
    static func key(_ check: CheckEvidence) -> String {
        "\(check.checkID)|\(check.componentID ?? "")"
    }

    static func severity(_ kind: EvidenceChangeKind) -> Int {
        switch kind {
        case .incomparable: return 0
        case .regression: return 1
        case .checkRemoved: return 2
        case .scopeChanged: return 3
        case .unchangedAdverse: return 4
        case .improvement: return 5
        case .checkAdded: return 6
        case .unchangedPassing: return 7
        }
    }

    static func compare(before: CheckEvidence, after: CheckEvidence) -> [EvidenceChange] {
        var changes: [EvidenceChange] = []

        func change(_ kind: EvidenceChangeKind, _ detail: String) -> EvidenceChange {
            EvidenceChange(
                checkID: after.checkID,
                componentID: after.componentID,
                kind: kind,
                baselineOutcome: before.outcome.rawValue,
                currentOutcome: after.outcome.rawValue,
                detail: detail
            )
        }

        if before.checkVersion != after.checkVersion {
            changes.append(change(
                .incomparable,
                "the check's own definition changed (version \(before.checkVersion) to \(after.checkVersion)), so its two results do not mean the same thing"
            ))
            return changes
        }

        let beforeToolchain = before.toolchain?.versionDescription
        let afterToolchain = after.toolchain?.versionDescription
        if let beforeToolchain, let afterToolchain, beforeToolchain != afterToolchain {
            changes.append(change(
                .scopeChanged,
                "the toolchain changed from '\(beforeToolchain)' to '\(afterToolchain)'; an outcome that moved with it is not a change in the project"
            ))
        }

        if before.outcome != after.outcome {
            if before.outcome.isPassing {
                changes.append(change(
                    .regression,
                    after.outcome.isAdverse
                        ? "a passing check now fails"
                        : "a passing check now records '\(after.outcome.rawValue)', which establishes nothing; assurance was lost"
                ))
            } else if after.outcome.isPassing {
                changes.append(change(.improvement, "a check that did not pass now passes"))
            } else if !before.outcome.isAdverse, after.outcome.isAdverse {
                changes.append(change(.regression, "a check that established nothing now reports a defect"))
            } else {
                changes.append(change(
                    .scopeChanged,
                    "the outcome moved between two states that both withhold assurance ('\(before.outcome.rawValue)' to '\(after.outcome.rawValue)')"
                ))
            }
        } else if after.outcome.isPassing {
            changes.append(change(.unchangedPassing, "unchanged"))
        } else {
            changes.append(change(.unchangedAdverse, "unchanged; this check still establishes nothing or still reports a defect"))
        }

        // Test counts are compared only where both runs knew their count.
        let beforeExecuted = before.testCounts?.executed
        let afterExecuted = after.testCounts?.executed
        switch (beforeExecuted, afterExecuted) {
        case (let beforeCount?, let afterCount?) where afterCount < beforeCount:
            changes.append(change(
                .scopeChanged,
                "executed tests fell from \(beforeCount) to \(afterCount). That is a coverage change: tests are sometimes removed deliberately, so it is not called a regression on its own"
            ))
        case (let beforeCount?, nil) where beforeCount > 0:
            changes.append(change(
                .regression,
                "the baseline executed \(beforeCount) tests and the current run's count is unknown; an unknown count is not zero and is not a pass"
            ))
        default:
            break
        }

        let beforeAttempted = before.files?.attempted
        let afterAttempted = after.files?.attempted
        if let beforeAttempted, let afterAttempted, afterAttempted < beforeAttempted {
            changes.append(change(
                .scopeChanged,
                "files attempted fell from \(beforeAttempted) to \(afterAttempted); the check covered less of the project than it did before"
            ))
        }

        return changes
    }

    // MARK: Rendering

    public static func terminal(_ comparison: EvidenceComparison, color: Bool) -> String {
        func colored(_ text: String, _ code: String) -> TerminalLine {
            TerminalLine.styled(text, code, color: color)
        }
        func label(_ kind: EvidenceChangeKind) -> TerminalLine {
            switch kind {
            case .regression: return colored("REGRESSION  ", "31")
            case .checkRemoved: return colored("CHECK GONE  ", "31")
            case .incomparable: return colored("INCOMPARABLE", "31")
            case .scopeChanged: return colored("SCOPE       ", "33")
            case .unchangedAdverse: return colored("STILL BAD   ", "33")
            case .improvement: return colored("IMPROVED    ", "32")
            case .checkAdded: return colored("NEW CHECK   ", "32")
            case .unchangedPassing: return colored("UNCHANGED   ", "90")
            }
        }

        var lines: [TerminalLine] = []
        lines.append(colored("APEX evidence comparison", "1"))
        lines.append("Baseline: \(comparison.baselineRunID) at \(ISO8601DateFormatter().string(from: comparison.baselineGeneratedAt))")
        lines.append("Current:  \(comparison.currentRunID) at \(ISO8601DateFormatter().string(from: comparison.currentGeneratedAt))")
        let verdictColor: String
        switch comparison.verdict {
        case DiffVerdict.regressed.rawValue, DiffVerdict.incomparable.rawValue: verdictColor = "31"
        case DiffVerdict.improved.rawValue: verdictColor = "32"
        case DiffVerdict.scopeChanged.rawValue: verdictColor = "33"
        default: verdictColor = "90"
        }
        lines.append("Verdict:  \(colored(comparison.verdict.uppercased(), verdictColor))")
        lines.append("")

        if comparison.changes.isEmpty {
            lines.append("No comparable checks.")
        }
        for change in comparison.changes {
            let transition = [change.baselineOutcome ?? "absent", change.currentOutcome ?? "absent"].joined(separator: " → ")
            lines.append("  \(label(change.kind))  \(change.scopeDescription)")
            lines.append("      \(transition): \(change.detail)")
        }
        if !comparison.notes.isEmpty {
            lines.append("")
            lines.append(colored("Notes", "1"))
            for note in comparison.notes { lines.append("  - \(note)") }
        }
        return lines.joinedDocument()
    }

    public static func json(_ comparison: EvidenceComparison) throws -> String {
        try ApexJSON.string(comparison)
    }
}
