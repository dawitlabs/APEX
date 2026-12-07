import ApexCore
import ApexSentinel
import Foundation

/// Whether a piece of evidence describes the tree as it is now.
///
/// The question a coding agent gets wrong is "is this current?", and the
/// temptation is to answer it from the path: the evidence is in this
/// repository's `.apex/evidence`, so it must describe this repository. It
/// describes the revision it was taken at. Nothing else.
public enum EvidenceFreshness: String, Codable, Sendable, CaseIterable {
    /// The evidence records the revision the working tree is checked out at.
    case current
    /// The evidence records a different revision. It is still evidence, about
    /// a different tree.
    case staleRevision = "stale_revision"
    /// The evidence records no revision, or the working tree has none, so
    /// whether it is current cannot be established either way.
    case revisionUnknown = "revision_unknown"
    /// No evidence of this kind exists.
    case absent

    public var isCurrent: Bool { self == .current }

    public var explanation: String {
        switch self {
        case .current: return "recorded at the revision this tree is checked out at"
        case .staleRevision: return "recorded at a different revision; re-run it before relying on it"
        case .revisionUnknown: return "no revision recorded on one side, so currency is not established"
        case .absent: return "never recorded"
        }
    }
}

public struct EvidenceReference: Codable, Sendable, Equatable {
    /// `verification`, `audit`, `performance_baseline`, `checkpoint`.
    public var kind: String
    /// Relative to the project root, or absent when the evidence is derived
    /// rather than stored.
    public var path: String?
    public var runID: String?
    public var recordedAt: Date?
    public var sourceRevision: String?
    public var freshness: EvidenceFreshness

    public init(
        kind: String,
        path: String? = nil,
        runID: String? = nil,
        recordedAt: Date? = nil,
        sourceRevision: String? = nil,
        freshness: EvidenceFreshness
    ) {
        self.kind = kind
        self.path = path
        self.runID = runID
        self.recordedAt = recordedAt
        self.sourceRevision = sourceRevision
        self.freshness = freshness
    }
}

public struct ComponentDigest: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var path: String
    public var classification: String
    public var ecosystem: String?
    public var languages: [String]
    public var productionSources: Int
    public var testSources: Int

    public init(_ component: ProjectComponent) {
        id = component.id
        name = AgentText.sanitize(component.name)
        path = AgentText.sanitize(component.relativePath)
        classification = component.classification.rawValue
        ecosystem = component.ecosystem?.rawValue
        languages = component.languages.map(\.rawValue).sorted()
        productionSources = component.sourceCounts.production
        testSources = component.sourceCounts.test
    }
}

public struct CheckDigest: Codable, Sendable, Equatable {
    public var checkID: String
    public var outcome: String
    public var summary: String
    public var componentID: String?
    public var testsExecuted: Int?
    public var testsFailed: Int?
    public var errorDiagnostics: Int

    public init(_ check: CheckEvidence) {
        checkID = check.checkID
        outcome = check.outcome.rawValue
        summary = AgentText.sanitize(check.summary)
        componentID = check.componentID
        testsExecuted = check.testCounts?.executed
        testsFailed = check.testCounts?.failed
        errorDiagnostics = check.errorDiagnostics.count
    }
}

public struct FindingDigest: Codable, Sendable, Equatable {
    public var ruleID: String
    public var severity: String
    public var category: String
    public var evidenceQuality: String
    public var path: String
    public var line: Int?
    public var message: String
    public var remediation: String
    public var fingerprint: String
    public var suppressed: Bool

    public init(_ finding: Finding) {
        ruleID = finding.ruleID
        severity = finding.severity.rawValue
        category = finding.category.rawValue
        evidenceQuality = finding.evidenceQuality.rawValue
        path = AgentText.sanitize(finding.location.path)
        line = finding.location.line
        message = AgentText.sanitize(finding.message)
        remediation = AgentText.sanitize(finding.remediation)
        fingerprint = finding.fingerprint
        suppressed = finding.isSuppressed
    }
}

/// A rule that ran and established nothing, kept because "no finding" is the
/// identical shape on the wire and a reader cannot tell the two apart.
public struct IncompleteRuleDigest: Codable, Sendable, Equatable {
    public var ruleID: String
    public var outcome: String
    public var summary: String

    public init(ruleID: String, outcome: String, summary: String) {
        self.ruleID = ruleID
        self.outcome = outcome
        self.summary = AgentText.sanitize(summary)
    }
}

/// Something left out of the document, and the command that retrieves it.
///
/// A context that silently dropped a section would be worse than a larger one:
/// the reader cannot ask for what it does not know is missing.
public struct ContextOmission: Codable, Sendable, Equatable {
    public var section: String
    public var omitted: Int
    public var reason: String
    public var retrieveWith: String

    public init(section: String, omitted: Int, reason: String, retrieveWith: String) {
        self.section = section
        self.omitted = omitted
        self.reason = reason
        self.retrieveWith = retrieveWith
    }
}

/// Which part of the picture a caller asked for.
public enum ContextFocus: String, Codable, Sendable, CaseIterable {
    case all
    case inventory
    case verification
    case findings
    case performance
    case release

    public static func parse(_ raw: String) throws -> ContextFocus {
        guard let focus = ContextFocus(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown focus '\(raw)'. Available: \(ContextFocus.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return focus
    }

    public func includes(_ section: ContextFocus) -> Bool { self == .all || self == section }
}

/// What APEX established about one project, compact enough to hand to a coding
/// agent and explicit about what it does not establish.
///
/// Three properties matter more than the fields. **Every number here was read
/// out of stored evidence or counted during this walk; none is estimated.**
/// **Every piece of stored evidence carries its own freshness**, so an old test
/// result cannot be read as a current one. And **when something is left out,
/// the document says so and names the command that retrieves it.**
public struct AgentContext: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]

    public var schemaVersion: Int
    public var apexVersion: String
    public var generatedAt: Date
    public var focus: ContextFocus

    public var projectName: String
    /// Always relative. A context document names no absolute path: it is
    /// written to be pasted into a conversation.
    public var projectRoot: String
    public var sourceRevision: String?
    public var branch: String?

    public var ecosystems: [String]
    public var components: [ComponentDigest]
    public var componentCount: Int
    public var productionSourceCount: Int
    public var testSourceCount: Int
    public var sourceCountsByLanguage: [String: Int]
    public var manifests: [String]
    public var inventoryTruncated: Bool

    public var evidence: [EvidenceReference]

    public var verificationFreshness: EvidenceFreshness
    public var verificationStatus: String?
    public var checks: [CheckDigest]

    public var auditPolicyID: String?
    public var gateFailures: [String]
    public var findingCountsBySeverity: [String: Int]
    public var findings: [FindingDigest]
    public var incompleteRules: [IncompleteRuleDigest]
    public var rulesEvaluated: Int
    public var rulesEstablishingAbsence: Int

    public var performanceBaselines: [String]
    public var performanceBudgets: [String]

    public var releaseStagesDeclared: [String]
    public var releaseBlockers: [String]

    public var checkpointObjective: String?
    public var ownerDecisions: [String]

    public var limitations: [String]
    public var omissions: [ContextOmission]

    /// Measured, not predicted: the byte and character counts of this document
    /// as `ApexJSON` encodes it. A token count is deliberately absent — APEX
    /// ships no tokenizer and would be guessing
    /// ([ADR 0024](Documentation/decisions/0024-agent-context-engine.md)).
    public var byteCount: Int
    public var characterCount: Int
    public var byteBudget: Int

    public init(
        schemaVersion: Int = AgentContext.currentSchemaVersion,
        apexVersion: String = Apex.version,
        generatedAt: Date,
        focus: ContextFocus,
        projectName: String,
        projectRoot: String,
        sourceRevision: String?,
        branch: String?,
        ecosystems: [String],
        components: [ComponentDigest],
        componentCount: Int,
        productionSourceCount: Int,
        testSourceCount: Int,
        sourceCountsByLanguage: [String: Int],
        manifests: [String],
        inventoryTruncated: Bool,
        evidence: [EvidenceReference],
        verificationFreshness: EvidenceFreshness,
        verificationStatus: String?,
        checks: [CheckDigest],
        auditPolicyID: String?,
        gateFailures: [String],
        findingCountsBySeverity: [String: Int],
        findings: [FindingDigest],
        incompleteRules: [IncompleteRuleDigest],
        rulesEvaluated: Int,
        rulesEstablishingAbsence: Int,
        performanceBaselines: [String],
        performanceBudgets: [String],
        releaseStagesDeclared: [String],
        releaseBlockers: [String],
        checkpointObjective: String?,
        ownerDecisions: [String],
        limitations: [String],
        omissions: [ContextOmission] = [],
        byteCount: Int = 0,
        characterCount: Int = 0,
        byteBudget: Int
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.generatedAt = generatedAt
        self.focus = focus
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.sourceRevision = sourceRevision
        self.branch = branch
        self.ecosystems = ecosystems
        self.components = components
        self.componentCount = componentCount
        self.productionSourceCount = productionSourceCount
        self.testSourceCount = testSourceCount
        self.sourceCountsByLanguage = sourceCountsByLanguage
        self.manifests = manifests
        self.inventoryTruncated = inventoryTruncated
        self.evidence = evidence
        self.verificationFreshness = verificationFreshness
        self.verificationStatus = verificationStatus
        self.checks = checks
        self.auditPolicyID = auditPolicyID
        self.gateFailures = gateFailures
        self.findingCountsBySeverity = findingCountsBySeverity
        self.findings = findings
        self.incompleteRules = incompleteRules
        self.rulesEvaluated = rulesEvaluated
        self.rulesEstablishingAbsence = rulesEstablishingAbsence
        self.performanceBaselines = performanceBaselines
        self.performanceBudgets = performanceBudgets
        self.releaseStagesDeclared = releaseStagesDeclared
        self.releaseBlockers = releaseBlockers
        self.checkpointObjective = checkpointObjective
        self.ownerDecisions = ownerDecisions
        self.limitations = limitations
        self.omissions = omissions
        self.byteCount = byteCount
        self.characterCount = characterCount
        self.byteBudget = byteBudget
    }

    /// Findings a compact document may never drop.
    ///
    /// A budget is a presentation concern and a critical finding is not. The
    /// trimming order below exists so that this property holds whatever the
    /// budget is: when even the criticals exceed it, the document goes over
    /// budget and says so.
    public static let undroppableSeverities: Set<FindingSeverity> = [.critical, .high]

    public func encoded() throws -> Data { try ApexJSON.encoder().encode(self) }

    public static func decode(from data: Data) throws -> AgentContext {
        struct Probe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(Probe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "the context document is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(AgentContext.self, from: data)
    }
}
