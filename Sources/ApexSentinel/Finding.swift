import ApexCore
import Foundation

/// What kind of statement the finding is. This is not a confidence score; each
/// case has a documented meaning and a rule declares which one it produces.
public enum FindingCategory: String, Codable, Sendable, CaseIterable {
    /// The inspected input is wrong on its own terms: a malformed file, a
    /// checksum that cannot be a checksum, a cycle in a declared graph.
    case confirmedDefect = "confirmed_defect"
    /// The input is valid and breaks a rule the owner configured. Without that
    /// configuration there would be no finding.
    case policyViolation = "policy_violation"
    /// The input shows something that is usually wrong but can be deliberate,
    /// such as an exported Android component.
    case potentialRisk = "potential_risk"
    /// A fact worth surfacing that APEX does not judge.
    case configurationObservation = "configuration_observation"
}

/// How the finding was established. Replaces a numeric confidence score, which
/// would invite arithmetic on values that are not measurements.
public enum EvidenceQuality: String, Codable, Sendable, CaseIterable {
    /// Read from a structured format with a real parser: XML, JSON, or a
    /// key-value properties file. The value is what the file says.
    case structured
    /// Read from source code with the comment- and string-aware lexer. The
    /// token is in the file's code, not in a comment or a string, but nothing
    /// is known about types, conditional compilation branches or reachability.
    case lexical
    /// Derived from several structured inputs, such as a graph built from
    /// declared layers and observed imports.
    case derived
    /// Stated by the project's own configuration.
    case declared
}

/// Where a finding is, always relative to the project root.
public struct FindingLocation: Codable, Sendable, Equatable {
    /// Relative to the project root. Never absolute, never machine-specific.
    public var path: String
    /// 1-based. Present only where it was actually determined.
    public var line: Int?
    /// 1-based. Present only where it was actually determined.
    public var column: Int?
    /// For a structured document, the path to the node, such as
    /// `manifest/application@android:debuggable`.
    public var locator: String?

    public init(path: String, line: Int? = nil, column: Int? = nil, locator: String? = nil) {
        self.path = path
        self.line = line
        self.column = column
        self.locator = locator
    }
}

/// Why a finding is not counted against the gate.
public struct SuppressionStatus: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// Matched a suppression entry in the policy.
        case suppressed
        /// Present in the accepted baseline.
        case baselined
    }

    public var kind: Kind
    public var reason: String
    public var issueReference: String?
    public var expiresOn: Date?
    public var approvedBy: String?

    public init(
        kind: Kind,
        reason: String,
        issueReference: String? = nil,
        expiresOn: Date? = nil,
        approvedBy: String? = nil
    ) {
        self.kind = kind
        self.reason = reason
        self.issueReference = issueReference
        self.expiresOn = expiresOn
        self.approvedBy = approvedBy
    }
}

/// One thing a rule found, at one place.
public struct Finding: Codable, Sendable, Equatable {
    public var ruleID: String
    public var ruleVersion: Int
    public var componentID: String?
    public var ecosystem: String?
    public var category: FindingCategory
    public var severity: FindingSeverity
    public var evidenceQuality: EvidenceQuality
    public var location: FindingLocation
    /// The text that triggered the finding, already redacted. Never the raw
    /// bytes of a secret.
    public var evidence: String?
    public var message: String
    public var remediation: String
    /// What this finding does not establish. Carried per finding, not per rule,
    /// because the same rule can be more or less certain about two files.
    public var limitations: [String]
    /// Stable across runs and machines for the same finding. See
    /// `FindingFingerprint` for what makes it move.
    public var fingerprint: String
    public var suppression: SuppressionStatus?
    /// The policy this finding was evaluated under, so a report cannot be read
    /// against the wrong policy.
    public var policyID: String?

    public init(
        ruleID: String,
        ruleVersion: Int,
        componentID: String? = nil,
        ecosystem: String? = nil,
        category: FindingCategory,
        severity: FindingSeverity,
        evidenceQuality: EvidenceQuality,
        location: FindingLocation,
        evidence: String? = nil,
        message: String,
        remediation: String,
        limitations: [String] = [],
        fingerprint: String = "",
        suppression: SuppressionStatus? = nil,
        policyID: String? = nil
    ) {
        self.ruleID = ruleID
        self.ruleVersion = ruleVersion
        self.componentID = componentID
        self.ecosystem = ecosystem
        self.category = category
        self.severity = severity
        self.evidenceQuality = evidenceQuality
        self.location = location
        self.evidence = evidence
        self.message = message
        self.remediation = remediation
        self.limitations = limitations
        self.fingerprint = fingerprint
        self.suppression = suppression
        self.policyID = policyID
    }

    public var isSuppressed: Bool { suppression != nil }

    /// Deterministic order: worst severity first, then by rule, path, line,
    /// column and fingerprint, so two runs of the same project produce byte
    /// -identical reports.
    public static func ordered(_ findings: [Finding]) -> [Finding] {
        findings.sorted { lhs, rhs in
            if lhs.severity.rank != rhs.severity.rank { return lhs.severity.rank < rhs.severity.rank }
            if lhs.ruleID != rhs.ruleID { return lhs.ruleID < rhs.ruleID }
            if lhs.location.path != rhs.location.path { return lhs.location.path < rhs.location.path }
            if (lhs.location.line ?? 0) != (rhs.location.line ?? 0) {
                return (lhs.location.line ?? 0) < (rhs.location.line ?? 0)
            }
            if (lhs.location.column ?? 0) != (rhs.location.column ?? 0) {
                return (lhs.location.column ?? 0) < (rhs.location.column ?? 0)
            }
            return lhs.fingerprint < rhs.fingerprint
        }
    }
}
