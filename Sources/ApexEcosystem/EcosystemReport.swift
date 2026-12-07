import ApexCore
import ApexDiscovery
import ApexSentinel
import Foundation

/// What evaluating one declaration against the detection established.
///
/// Eight outcomes, and only one of them is a pass. The two that exist purely so
/// that nothing can be rounded up are `unknown_capability` and `inconclusive`:
/// the first is a capability this build has no descriptor for, the second is a
/// required capability APEX did not find in a scope it could not read in full.
public enum CapabilityRequirementOutcome: String, Codable, Sendable, CaseIterable {
    /// Required, and evidence at the demanded level was observed.
    case satisfied
    /// Required, and nothing in scope mentioned it.
    case evidenceMissing = "evidence_missing"
    /// Required with `requireConfigurationEvidence`, and only a source
    /// declaration was found.
    case configurationEvidenceMissing = "configuration_evidence_missing"
    /// Prohibited, and evidence of it was observed.
    case prohibitedPresent = "prohibited_present"
    /// Prohibited, and nothing in scope mentioned it.
    case prohibitedAbsent = "prohibited_absent"
    case optionalPresent = "optional_present"
    case optionalAbsent = "optional_absent"
    /// The declaration names a capability this build has no descriptor for, so
    /// APEX cannot look for it. It stays unknown.
    case unknownCapability = "unknown_capability"
    /// Required, not found, and a document in scope could not be read, so
    /// absence is not established.
    case inconclusive

    /// Only this one is a pass. Everything else either failed or established
    /// nothing.
    public var establishesCompliance: Bool { self == .satisfied }

    /// Outcomes that fail `apex ecosystem validate`.
    public var failsGate: Bool {
        switch self {
        case .evidenceMissing, .configurationEvidenceMissing, .prohibitedPresent,
             .unknownCapability, .inconclusive:
            return true
        case .satisfied, .prohibitedAbsent, .optionalPresent, .optionalAbsent:
            return false
        }
    }

    /// Outcomes where APEX did not reach a verdict at all, as distinct from
    /// reaching an adverse one.
    public var isIndeterminate: Bool {
        self == .unknownCapability || self == .inconclusive
    }
}

public struct CapabilityRequirementEvaluation: Codable, Sendable, Equatable {
    public var capabilityID: String
    public var title: String?
    public var platform: CapabilityPlatform?
    public var requirement: CapabilityRequirement
    public var outcome: CapabilityRequirementOutcome
    public var summary: String
    /// Levels actually observed, strongest statement first in the catalogue's
    /// own order. Empty means nothing was observed.
    public var observedLevels: [CapabilityEvidenceLevel]
    public var observationCount: Int
    public var rationale: String?
    public var limitations: [String]

    public init(
        capabilityID: String,
        title: String? = nil,
        platform: CapabilityPlatform? = nil,
        requirement: CapabilityRequirement,
        outcome: CapabilityRequirementOutcome,
        summary: String,
        observedLevels: [CapabilityEvidenceLevel] = [],
        observationCount: Int = 0,
        rationale: String? = nil,
        limitations: [String] = []
    ) {
        self.capabilityID = capabilityID
        self.title = title
        self.platform = platform
        self.requirement = requirement
        self.outcome = outcome
        self.summary = summary
        self.observedLevels = observedLevels
        self.observationCount = observationCount
        self.rationale = rationale
        self.limitations = limitations
    }
}

/// One `apex ecosystem` run: what was detected, and what the policy makes of it.
public struct EcosystemReport: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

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
    public var projectName: String
    public var componentID: String?
    /// Where the policy came from, or nil when the project declares none.
    public var policyPath: String?
    public var detection: CapabilityDetection
    public var evaluations: [CapabilityRequirementEvaluation]
    public var gateFailures: [String]
    public var limitations: [String]

    public init(
        schemaVersion: Int = EcosystemReport.currentSchemaVersion,
        projectName: String,
        componentID: String? = nil,
        policyPath: String? = nil,
        detection: CapabilityDetection,
        evaluations: [CapabilityRequirementEvaluation] = [],
        gateFailures: [String] = [],
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.projectName = projectName
        self.componentID = componentID
        self.policyPath = policyPath
        self.detection = detection
        self.evaluations = evaluations
        self.gateFailures = gateFailures
        self.limitations = limitations
    }

    /// Zero only when every declaration reached a verdict and none of them
    /// failed. A project with no policy exits 2 from `validate`, because there
    /// is nothing to validate; `inspect` exits 0, because detecting is not
    /// judging.
    public var exitCode: ApexExitCode {
        gateFailures.isEmpty ? .success : .verificationFailed
    }

    public var indeterminateCount: Int {
        evaluations.filter(\.outcome.isIndeterminate).count
    }

    public var satisfiedCount: Int {
        evaluations.filter { $0.outcome == .satisfied }.count
    }
}

/// Evaluates a capability policy against a detection.
///
/// Arithmetic over two documents. It reads no file of its own, which is what
/// lets the CLI and the Sentinel rule share one implementation and reach the
/// same verdict.
public enum CapabilityPolicyEvaluator {
    public static func evaluate(
        policy: CapabilityPolicy,
        detection: CapabilityDetection,
        catalogue: [CapabilityDescriptor] = CapabilityCatalogue.all
    ) -> [CapabilityRequirementEvaluation] {
        let byID = Dictionary(uniqueKeysWithValues: catalogue.map { ($0.id, $0) })

        return policy.declarations
            .sorted { $0.capability < $1.capability }
            .map { declaration in
                let observations = detection.observations(for: declaration.capability)
                let levels = observations.map(\.level)
                var orderedLevels: [CapabilityEvidenceLevel] = []
                for level in CapabilityEvidenceLevel.allCases
                where levels.contains(level) && !orderedLevels.contains(level) {
                    orderedLevels.append(level)
                }
                let descriptor = byID[declaration.capability]
                let limitations = descriptor?.cannotEstablish ?? []

                let outcome: CapabilityRequirementOutcome
                let summary: String

                if descriptor == nil {
                    outcome = .unknownCapability
                    summary = "this build of APEX has no descriptor for '\(declaration.capability)', so it looked for nothing and established nothing. Run 'apex ecosystem list' for the catalogue it does ship"
                } else {
                    switch declaration.requirement {
                    case .required:
                        if observations.isEmpty {
                            if detection.isIncomplete {
                                outcome = .inconclusive
                                summary = "required, and nothing in scope declares it — but \(detection.unreadable.count) document(s) could not be read, so its absence is not established"
                            } else {
                                outcome = .evidenceMissing
                                summary = "required, and nothing in the \(detection.sourceFileCount) source file(s) and \(detection.configurationFileCount) configuration document(s) in scope declares it"
                            }
                        } else if declaration.requireConfigurationEvidence,
                                  !orderedLevels.contains(.configurationDeclaration) {
                            outcome = .configurationEvidenceMissing
                            summary = "required with configuration evidence, and only a source declaration was found in \(observations.count) observation(s). A framework import is not a configured capability"
                        } else {
                            outcome = .satisfied
                            summary = "\(observations.count) observation(s) at \(orderedLevels.map(\.rawValue).joined(separator: ", "))"
                        }
                    case .prohibited:
                        if observations.isEmpty {
                            outcome = .prohibitedAbsent
                            summary = detection.isIncomplete
                                ? "prohibited, and nothing in the readable part of the scope declares it; \(detection.unreadable.count) document(s) could not be read"
                                : "prohibited, and nothing in scope declares it"
                        } else {
                            outcome = .prohibitedPresent
                            summary = "prohibited, and \(observations.count) observation(s) declare it at \(orderedLevels.map(\.rawValue).joined(separator: ", "))"
                        }
                    case .optional:
                        outcome = observations.isEmpty ? .optionalAbsent : .optionalPresent
                        summary = observations.isEmpty
                            ? "optional, and nothing in scope declares it"
                            : "optional, and \(observations.count) observation(s) declare it"
                    }
                }

                return CapabilityRequirementEvaluation(
                    capabilityID: declaration.capability,
                    title: descriptor?.title,
                    platform: descriptor?.platform,
                    requirement: declaration.requirement,
                    outcome: outcome,
                    summary: summary,
                    observedLevels: orderedLevels,
                    observationCount: observations.count,
                    rationale: declaration.rationale,
                    limitations: limitations
                )
            }
    }

    /// One line per failure, in the words `apex ecosystem validate` prints.
    public static func gateFailures(_ evaluations: [CapabilityRequirementEvaluation]) -> [String] {
        evaluations.filter(\.outcome.failsGate).map { evaluation in
            "\(evaluation.capabilityID): \(evaluation.outcome.rawValue) — \(evaluation.summary)"
        }
    }

    /// Builds the whole report, which is what both the CLI and the rule want.
    public static func report(
        projectName: String,
        componentID: String?,
        policy: CapabilityPolicy?,
        policyPath: String?,
        detection: CapabilityDetection,
        catalogue: [CapabilityDescriptor] = CapabilityCatalogue.all
    ) -> EcosystemReport {
        let evaluations = policy.map {
            evaluate(policy: $0, detection: detection, catalogue: catalogue)
        } ?? []
        var limitations = detection.limitations
        if policy == nil {
            limitations.append(
                "The project declares no \(CapabilityPolicy.defaultRelativePath), so nothing was judged. A detection with no policy is an inventory, never a pass."
            )
        }
        return EcosystemReport(
            projectName: projectName,
            componentID: componentID,
            policyPath: policyPath,
            detection: detection,
            evaluations: evaluations,
            gateFailures: gateFailures(evaluations),
            limitations: limitations
        )
    }
}
