import ApexCore
import Foundation

/// One accepted finding, as recorded in a baseline file.
///
/// The path and the message are stored for a human reading the file; only
/// `ruleID` and `fingerprint` are matched against, so rewording a rule's
/// message does not orphan the entry.
public struct BaselineEntry: Codable, Equatable, Sendable {
    public var ruleID: String
    public var ruleVersion: Int
    public var fingerprint: String
    public var path: String
    public var severity: FindingSeverity
    public var message: String
    public var componentID: String?
    /// Why this was accepted, when the person creating the baseline said.
    public var note: String?

    public init(
        ruleID: String,
        ruleVersion: Int,
        fingerprint: String,
        path: String,
        severity: FindingSeverity,
        message: String,
        componentID: String? = nil,
        note: String? = nil
    ) {
        self.ruleID = ruleID
        self.ruleVersion = ruleVersion
        self.fingerprint = fingerprint
        self.path = path
        self.severity = severity
        self.message = message
        self.componentID = componentID
        self.note = note
    }

    public init(finding: Finding, note: String? = nil) {
        self.init(
            ruleID: finding.ruleID,
            ruleVersion: finding.ruleVersion,
            fingerprint: finding.fingerprint,
            path: finding.location.path,
            severity: finding.severity,
            message: finding.message,
            componentID: finding.componentID,
            note: note
        )
    }

    /// Matching is on the pair, never the fingerprint alone, so a hash
    /// collision would have to happen between two findings of one rule.
    var key: String { ruleID + "\u{0}" + fingerprint }
}

/// A set of findings a project has decided to accept for now.
///
/// Creating one is always an explicit act. Nothing in `apex audit` writes this
/// file: an audit that quietly added its own findings to the baseline would
/// make the gate permanently green and would be indistinguishable from a tool
/// that works.
public struct SentinelBaseline: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]

    public var schemaVersion: Int
    public var apexVersion: String
    public var createdAt: Date
    public var projectName: String
    /// Identity of the policy in force when the baseline was taken. A baseline
    /// taken under a different policy covers a different set of findings, which
    /// is reported rather than assumed away.
    public var policyID: String
    /// Version of every rule that contributed, so a rule whose meaning changed
    /// can be told from one that did not.
    public var ruleVersions: [String: Int]
    /// Rules that were enabled when the baseline was taken. A rule absent here
    /// but enabled now has never been baselined, so all of its findings are
    /// genuinely new.
    public var rulesCovered: [String]
    public var entries: [BaselineEntry]
    /// Why this baseline exists.
    public var note: String?

    public init(
        schemaVersion: Int = SentinelBaseline.currentSchemaVersion,
        apexVersion: String = Apex.version,
        createdAt: Date,
        projectName: String,
        policyID: String,
        ruleVersions: [String: Int],
        rulesCovered: [String],
        entries: [BaselineEntry],
        note: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.createdAt = createdAt
        self.projectName = projectName
        self.policyID = policyID
        self.ruleVersions = ruleVersions
        self.rulesCovered = rulesCovered
        self.entries = entries
        self.note = note
    }

    public static func decode(from data: Data) throws -> SentinelBaseline {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "baseline file is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(SentinelBaseline.self, from: data)
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }

    /// Entries ordered the way findings are, so the file is stable across runs
    /// and a diff of two baselines is readable.
    public var orderedEntries: [BaselineEntry] {
        entries.sorted { lhs, rhs in
            if lhs.ruleID != rhs.ruleID { return lhs.ruleID < rhs.ruleID }
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            return lhs.fingerprint < rhs.fingerprint
        }
    }
}

/// Why a baseline cannot simply be applied to this run.
public enum BaselineIncompatibility: Equatable, Sendable, CustomStringConvertible {
    case differentProject(baseline: String, current: String)
    case differentPolicy(baseline: String, current: String)
    case ruleVersionChanged(ruleID: String, baseline: Int, current: Int)

    public var description: String {
        switch self {
        case .differentProject(let baseline, let current):
            return "the baseline was taken for project '\(baseline)' and this is '\(current)'"
        case .differentPolicy(let baseline, let current):
            return "the policy changed since the baseline was taken (\(baseline) → \(current)), so it covers a different set of findings"
        case .ruleVersionChanged(let ruleID, let baseline, let current):
            return "rule '\(ruleID)' is at version \(current) and the baseline recorded version \(baseline), so its fingerprints may have moved"
        }
    }
}

/// What a baseline said about the findings of one run.
public struct BaselineComparison: Sendable {
    /// Findings not in the baseline. These are what a gate acts on.
    public var new: [Finding] = []
    /// Findings present in the baseline, kept visible rather than deleted.
    public var accepted: [Finding] = []
    /// Baseline entries with no matching finding: either fixed, or no longer
    /// reported because the rule stopped running. The two are told apart by
    /// `resolvedButRuleIncomplete`.
    public var resolved: [BaselineEntry] = []
    /// Entries whose rule did not complete this run, so their disappearance is
    /// not evidence of a fix.
    public var unverified: [BaselineEntry] = []
    /// Reasons the baseline does not apply cleanly.
    public var incompatibilities: [BaselineIncompatibility] = []

    public var isCompatible: Bool { incompatibilities.isEmpty }
}

public enum BaselineComparator {
    /// Applies a baseline to a run's findings.
    ///
    /// An incompatible baseline is **not** applied: every finding is reported
    /// as new and the incompatibility is reported with it. Accepting it anyway
    /// would be the one behaviour that silently turns a changed policy into a
    /// green run.
    public static func compare(
        findings: [Finding],
        baseline: SentinelBaseline,
        projectName: String,
        policyID: String,
        rulesThatCompleted: Set<String>,
        currentRuleVersions: [String: Int]
    ) -> BaselineComparison {
        var comparison = BaselineComparison()

        if baseline.projectName != projectName {
            comparison.incompatibilities.append(.differentProject(baseline: baseline.projectName, current: projectName))
        }
        if baseline.policyID != policyID {
            comparison.incompatibilities.append(.differentPolicy(baseline: baseline.policyID, current: policyID))
        }
        for (ruleID, recorded) in baseline.ruleVersions.sorted(by: { $0.key < $1.key }) {
            guard let current = currentRuleVersions[ruleID], current != recorded else { continue }
            comparison.incompatibilities.append(.ruleVersionChanged(ruleID: ruleID, baseline: recorded, current: current))
        }

        guard comparison.isCompatible else {
            comparison.new = Finding.ordered(findings)
            comparison.unverified = baseline.orderedEntries
            return comparison
        }

        let accepted = Dictionary(baseline.entries.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var matched: Set<String> = []

        for finding in findings {
            let key = finding.ruleID + "\u{0}" + finding.fingerprint
            guard let entry = accepted[key] else {
                comparison.new.append(finding)
                continue
            }
            matched.insert(key)
            var copy = finding
            copy.suppression = SuppressionStatus(
                kind: .baselined,
                reason: entry.note ?? "accepted in the baseline recorded \(SentinelBaseline.dateDescription(entry: baseline))"
            )
            comparison.accepted.append(copy)
        }

        for entry in baseline.orderedEntries where !matched.contains(entry.key) {
            if rulesThatCompleted.contains(entry.ruleID) {
                comparison.resolved.append(entry)
            } else {
                comparison.unverified.append(entry)
            }
        }

        comparison.new = Finding.ordered(comparison.new)
        comparison.accepted = Finding.ordered(comparison.accepted)
        return comparison
    }
}

extension SentinelBaseline {
    static func dateDescription(entry baseline: SentinelBaseline) -> String {
        Suppression.dateFormatter.string(from: baseline.createdAt)
    }
}
