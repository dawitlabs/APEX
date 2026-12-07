import ApexCore
import Foundation

/// One rule's evaluation, at one scope.
public struct RuleEvaluation: Codable, Equatable, Sendable {
    public var ruleID: String
    public var ruleVersion: Int
    public var title: String
    public var category: String
    public var scope: RuleScope
    /// nil for a project-scoped rule.
    public var componentID: String?
    public var ecosystem: String?
    public var outcome: RuleOutcome
    public var summary: String
    /// The rule's declared limitations plus anything this run added.
    public var limitations: [String]
    /// How many files the rule actually inspected. The number that makes a
    /// pass meaningful: a rule that inspected nothing has established nothing.
    public var inspectedFileCount: Int
    public var findingCount: Int

    public init(
        ruleID: String,
        ruleVersion: Int,
        title: String,
        category: String,
        scope: RuleScope,
        componentID: String?,
        ecosystem: String?,
        outcome: RuleOutcome,
        summary: String,
        limitations: [String],
        inspectedFileCount: Int,
        findingCount: Int
    ) {
        self.ruleID = ruleID
        self.ruleVersion = ruleVersion
        self.title = title
        self.category = category
        self.scope = scope
        self.componentID = componentID
        self.ecosystem = ecosystem
        self.outcome = outcome
        self.summary = summary
        self.limitations = limitations
        self.inspectedFileCount = inspectedFileCount
        self.findingCount = findingCount
    }
}

/// What the audit cost, measured rather than estimated.
public struct AuditResourceUsage: Codable, Equatable, Sendable {
    public var durationSeconds: Double
    public var filesRead: Int
    public var bytesRead: Int
    public var ruleEvaluations: Int
    public var sourceFilesInScope: Int
    /// True when a read limit stopped the audit short, which makes every
    /// absence of findings inconclusive.
    public var readBudgetExhausted: Bool

    public init(
        durationSeconds: Double,
        filesRead: Int,
        bytesRead: Int,
        ruleEvaluations: Int,
        sourceFilesInScope: Int,
        readBudgetExhausted: Bool
    ) {
        self.durationSeconds = durationSeconds
        self.filesRead = filesRead
        self.bytesRead = bytesRead
        self.ruleEvaluations = ruleEvaluations
        self.sourceFilesInScope = sourceFilesInScope
        self.readBudgetExhausted = readBudgetExhausted
    }
}

/// Why the audit did not pass, as a list rather than a single reason.
public enum GateFailure: Equatable, Sendable, CustomStringConvertible {
    case findingsAtOrAboveThreshold(count: Int, threshold: FailureThreshold)
    case mandatoryRuleIncomplete(ruleID: String, outcome: RuleOutcome)
    case baselineRequiredButMissing(path: String)
    case baselineIncompatible(reason: String)
    case infrastructureError(ruleID: String, detail: String)

    public var description: String {
        switch self {
        case .findingsAtOrAboveThreshold(let count, let threshold):
            return "\(count) new finding\(count == 1 ? "" : "s") at or above the '\(threshold.rawValue)' threshold"
        case .mandatoryRuleIncomplete(let ruleID, let outcome):
            let why = outcome == .notApplicable
                ? "it found nothing in this project to inspect, and policy declares it mandatory here"
                : "it established nothing"
            return "mandatory rule '\(ruleID)' is '\(outcome.rawValue)': \(why)"
        case .baselineRequiredButMissing(let path):
            return "a baseline is required by policy and none exists at \(path)"
        case .baselineIncompatible(let reason):
            return "the baseline does not apply: \(reason)"
        case .infrastructureError(let ruleID, let detail):
            return "rule '\(ruleID)' failed inside APEX: \(detail)"
        }
    }

    /// An APEX failure is exit 3; everything else here is a policy failure.
    var isInfrastructure: Bool {
        if case .infrastructureError = self { return true }
        return false
    }
}

/// Everything one `apex audit` established.
public struct AuditReport: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]

    public var schemaVersion: Int
    /// Where this report came from: project, revision, inputs, policy, the
    /// producer and whether the run finished.
    ///
    /// Written by the CLI after the engine has produced the report, because
    /// the identity of the inputs needs a SHA-256 and no engine here may spawn
    /// the tool that computes one. Absent on a report written by an APEX older
    /// than this field, and a reader classifies that as legacy evidence rather
    /// than filling the fields in from whatever it is being compared against
    /// ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
    public var evidence: EvidenceEnvelope?
    public var apexVersion: String
    public var runID: String
    public var generatedAt: Date
    public var projectName: String
    public var projectRoot: String
    public var policyID: String
    public var sourceRevision: String?
    public var evaluations: [RuleEvaluation]
    /// Every finding, including suppressed and baselined ones. They are kept in
    /// the report on purpose: a structured report that omits what it hid is not
    /// auditable.
    public var findings: [Finding]
    /// Fingerprints of findings not present in the baseline.
    public var newFindingFingerprints: [String]
    /// Baseline entries with no matching finding this run.
    public var resolvedBaselineEntries: [BaselineEntry]
    /// Baseline entries whose rule did not complete, so their absence proves
    /// nothing.
    public var unverifiedBaselineEntries: [BaselineEntry]
    public var baselineIncompatibilities: [String]
    public var resources: AuditResourceUsage
    /// Limitations that apply to the whole audit rather than one rule.
    public var limitations: [String]
    public var gateFailures: [String]

    public init(
        schemaVersion: Int = AuditReport.currentSchemaVersion,
        apexVersion: String = Apex.version,
        runID: String,
        generatedAt: Date,
        projectName: String,
        projectRoot: String,
        policyID: String,
        sourceRevision: String? = nil,
        evaluations: [RuleEvaluation],
        findings: [Finding],
        newFindingFingerprints: [String] = [],
        resolvedBaselineEntries: [BaselineEntry] = [],
        unverifiedBaselineEntries: [BaselineEntry] = [],
        baselineIncompatibilities: [String] = [],
        resources: AuditResourceUsage,
        limitations: [String] = [],
        gateFailures: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.runID = runID
        self.generatedAt = generatedAt
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.policyID = policyID
        self.sourceRevision = sourceRevision
        self.evaluations = evaluations
        self.findings = findings
        self.newFindingFingerprints = newFindingFingerprints
        self.resolvedBaselineEntries = resolvedBaselineEntries
        self.unverifiedBaselineEntries = unverifiedBaselineEntries
        self.baselineIncompatibilities = baselineIncompatibilities
        self.resources = resources
        self.limitations = limitations
        self.gateFailures = gateFailures
    }

    public var newFindings: [Finding] {
        let keys = Set(newFindingFingerprints)
        return findings.filter { keys.contains($0.fingerprint) && !$0.isSuppressed }
    }

    public var suppressedFindings: [Finding] { findings.filter(\.isSuppressed) }

    public func findings(severity: FindingSeverity) -> [Finding] {
        findings.filter { $0.severity == severity }
    }

    /// Rules that ran to completion, whether or not they found anything.
    public var completedRuleIDs: Set<String> {
        Set(evaluations.filter { !$0.outcome.isIncomplete }.map(\.ruleID))
    }

    /// Rules stopped by the environment or by APEX itself, rather than by the
    /// policy.
    ///
    /// Distinct from ``incompleteEvaluations``, which includes `skipped`: a
    /// rule the policy never enabled, or whose subject the project does not
    /// declare, is the policy working as written and does not make the run
    /// unfinished. A rule the host could not support, one nobody ran, one that
    /// could not decide and one that failed inside APEX do — the finding each
    /// would have reported is simply absent, which is what
    /// ``EvidenceCompletion/partial`` records.
    public var environmentallyStoppedEvaluations: [RuleEvaluation] {
        evaluations.filter {
            switch $0.outcome {
            case .unsupported, .notExecuted, .inconclusive, .infrastructureError: return true
            case .passed, .findings, .notApplicable, .skipped: return false
            }
        }
    }

    /// Rules that could not complete. Reported separately from passes, because
    /// an audit that did not finish is not a clean audit.
    public var incompleteEvaluations: [RuleEvaluation] {
        evaluations.filter(\.outcome.isIncomplete)
    }

    public var passed: Bool { gateFailures.isEmpty }

    public var exitCode: ApexExitCode {
        if evaluations.contains(where: { $0.outcome == .infrastructureError }) { return .infrastructureError }
        return gateFailures.isEmpty ? .success : .verificationFailed
    }

    public static func decode(from data: Data) throws -> AuditReport {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "audit report is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(AuditReport.self, from: data)
    }

    public func encoded() throws -> Data { try ApexJSON.encoder().encode(self) }
}
