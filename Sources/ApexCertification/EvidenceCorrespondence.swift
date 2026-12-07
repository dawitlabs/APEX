import ApexCore
import Foundation

/// One identity field a requirement can insist corresponds.
///
/// `payload` is here for symmetry of reporting and is not a field of the
/// envelope: a document cannot carry a digest of itself, so the expected value
/// is declared in the candidate's `referencedEvidence` and recomputed from the
/// file by the caller.
public enum EvidenceIdentityField: String, Codable, Sendable, CaseIterable {
    case project
    case component
    case sourceRevision = "source_revision"
    case inputs
    case configuration
    case policy
    case artifact
    case workload
    case payload
    case completion

    /// Fields no requirement has to declare, because evidence that fails them
    /// describes a different subject or has been altered, and no stage has a
    /// legitimate reading of either.
    public static let alwaysBinding: [EvidenceIdentityField] = [.project, .payload]

    public var question: String {
        switch self {
        case .project: return "is this evidence about this project"
        case .component: return "is this evidence about this component"
        case .sourceRevision: return "was it produced from this revision"
        case .inputs: return "was it produced from these exact input files"
        case .configuration: return "was it produced under this configuration"
        case .policy: return "was it produced under this policy"
        case .artifact: return "is it about this artifact"
        case .workload: return "did it measure this workload"
        case .payload: return "are these the bytes the candidate declared"
        case .completion: return "did the run that produced it finish"
        }
    }

    public static func parse(_ raw: String) throws -> EvidenceIdentityField {
        let normalized = raw.lowercased().replacingOccurrences(of: "-", with: "_")
        guard let value = EvidenceIdentityField(rawValue: normalized) else {
            throw ApexError.invalidArgument(
                "unknown evidence identity field '\(raw)'. Available: \(allCases.map(\.rawValue).sorted().joined(separator: ", "))"
            )
        }
        return value
    }
}

/// What comparing one identity field established.
///
/// `indeterminate` is the case that carries the weight. One side of a
/// comparison being absent is not agreement and not disagreement, and
/// collapsing it into either is how a report with no identity at all came to
/// satisfy a gate.
public enum CorrespondenceOutcome: String, Codable, Sendable, CaseIterable {
    case matched
    case mismatched
    /// One side carries no value, or the value cannot be compared — a
    /// truncated input identity, for instance.
    case indeterminate
    /// The expectation declares nothing to compare against, so the question
    /// was not asked.
    case notApplicable = "not_applicable"

    public var establishesCorrespondence: Bool { self == .matched }
}

/// Why a field reached its outcome, as a value rather than as a sentence.
///
/// `detail` is written for a person reading a report and is free to be
/// reworded. This is what a test, a gate or another tool compares, so that
/// improving a diagnostic cannot change a judgement and rewording one cannot
/// break a caller.
public enum CorrespondenceReason: String, Codable, Sendable, CaseIterable {
    /// The values were compared and are the same.
    case valueMatched = "value_matched"
    /// The values were compared and differ.
    case valueDiffers = "value_differs"
    /// Nothing was declared for what is being certified, so the question was
    /// never asked.
    case expectationAbsent = "expectation_absent"
    /// The evidence carries no value for this field.
    case evidenceAbsent = "evidence_absent"
    /// An input identity could not be computed at all, on one side or both.
    case inputsUnavailable = "inputs_unavailable"
    /// An input inventory reached its bound, so it is a sample of the inputs
    /// and not a snapshot of them.
    case inputsTruncated = "inputs_truncated"
    /// The producer states the run did not finish.
    case runIncomplete = "run_incomplete"
    /// The producer does not say whether the run finished.
    case completionUnstated = "completion_unstated"

    /// Whether this reason can accompany a `matched` outcome. Every other
    /// reason means the comparison did not establish correspondence, which is
    /// the property a gate depends on.
    public var canEstablishCorrespondence: Bool { self == .valueMatched }
}

public struct FieldCorrespondence: Codable, Sendable, Equatable {
    public var field: EvidenceIdentityField
    public var outcome: CorrespondenceOutcome
    /// Why, as a value. Assert on this rather than on `detail`.
    public var reason: CorrespondenceReason
    /// The values, redacted to what is safe to print: a digest, a revision, a
    /// project name. Never a path outside the project and never file contents.
    public var expected: String?
    public var found: String?
    /// The sentence a person reads. Reworded freely; never compared.
    public var detail: String

    public init(
        field: EvidenceIdentityField,
        outcome: CorrespondenceOutcome,
        reason: CorrespondenceReason,
        expected: String? = nil,
        found: String? = nil,
        detail: String
    ) {
        self.field = field
        self.outcome = outcome
        self.reason = reason
        self.expected = expected
        self.found = found
        self.detail = detail
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let outcome = try container.decode(CorrespondenceOutcome.self, forKey: .outcome)
        self.init(
            field: try container.decode(EvidenceIdentityField.self, forKey: .field),
            outcome: outcome,
            // A record written before reasons existed carries none. It is
            // inferred from the outcome rather than defaulted to a match,
            // because defaulting to `value_matched` would let an old document
            // claim a correspondence nobody established.
            reason: try container.decodeIfPresent(CorrespondenceReason.self, forKey: .reason)
                ?? (outcome == .matched ? .valueMatched : .evidenceAbsent),
            expected: try container.decodeIfPresent(String.self, forKey: .expected),
            found: try container.decodeIfPresent(String.self, forKey: .found),
            detail: try container.decode(String.self, forKey: .detail)
        )
    }
}

/// What the thing being certified actually is, so evidence can be compared
/// with it.
///
/// Filled in by the caller from the release candidate, the project
/// configuration and values the caller computed. Every field is optional, and
/// an absent expectation makes its comparison `not_applicable` rather than
/// passing it: APEX cannot establish correspondence with something nobody
/// stated.
public struct EvidenceExpectation: Codable, Sendable, Equatable {
    public var project: String?
    public var component: String?
    public var sourceRevision: String?
    public var workingTree: WorkingTreeState
    public var inputs: InputIdentity?
    public var configurationID: String?
    public var policyID: String?
    public var artifactDigest: String?
    public var workloadID: String?
    /// SHA-256 the candidate declared for this report, from
    /// `referencedEvidence`. Declared outside the document, which is what
    /// makes comparing it meaningful.
    public var declaredPayloadDigest: String?

    public init(
        project: String? = nil,
        component: String? = nil,
        sourceRevision: String? = nil,
        workingTree: WorkingTreeState = .unknown,
        inputs: InputIdentity? = nil,
        configurationID: String? = nil,
        policyID: String? = nil,
        artifactDigest: String? = nil,
        workloadID: String? = nil,
        declaredPayloadDigest: String? = nil
    ) {
        self.project = project
        self.component = component
        self.sourceRevision = sourceRevision
        self.workingTree = workingTree
        self.inputs = inputs
        self.configurationID = configurationID
        self.policyID = policyID
        self.artifactDigest = artifactDigest
        self.workloadID = workloadID
        self.declaredPayloadDigest = declaredPayloadDigest
    }
}

/// One external report, judged against what is being certified.
public struct EvidenceAssessment: Codable, Sendable, Equatable {
    /// `audit`, `design`, `performance`, `accessibility`, `capability`.
    public var kind: String
    /// The path the caller named, as the caller named it.
    public var path: String
    public var envelope: EvidenceEnvelope
    /// The trust the producer claimed, where it claimed one.
    public var declaredTrust: EvidenceTrust?
    /// The trust the reader itself established. Never above
    /// ``EvidenceTrust/ceilingForReadDocument``: a file cannot assert that
    /// APEX ran it.
    public var effectiveTrust: EvidenceTrust
    /// True when the producer claimed more than the import boundary permits.
    /// Recorded rather than silently corrected, because a producer that
    /// overstates its own provenance is worth seeing.
    public var overstatedTrust: Bool
    /// True when the report carries no envelope at all: written by an APEX
    /// older than the envelope, or by a producer that does not write one.
    /// Distinct from a sparse envelope, because the remedy differs —
    /// regenerate the report, against fill the fields in.
    public var legacy: Bool
    public var fields: [FieldCorrespondence]
    public var limitations: [String]

    public init(
        kind: String,
        path: String,
        envelope: EvidenceEnvelope,
        declaredTrust: EvidenceTrust? = nil,
        effectiveTrust: EvidenceTrust,
        overstatedTrust: Bool = false,
        legacy: Bool = false,
        fields: [FieldCorrespondence] = [],
        limitations: [String] = []
    ) {
        self.kind = kind
        self.path = path
        self.envelope = envelope
        self.declaredTrust = declaredTrust
        self.effectiveTrust = effectiveTrust
        self.overstatedTrust = overstatedTrust
        self.legacy = legacy
        self.fields = fields
        self.limitations = limitations
    }

    public func correspondence(_ field: EvidenceIdentityField) -> FieldCorrespondence? {
        fields.first { $0.field == field }
    }

    public var mismatchedFields: [EvidenceIdentityField] {
        fields.filter { $0.outcome == .mismatched }.map(\.field)
    }

    /// Mismatches no stage has a legitimate reading of: the evidence is about
    /// another project, or its bytes are not the bytes the candidate declared.
    public var bindingMismatches: [FieldCorrespondence] {
        fields.filter { $0.outcome == .mismatched && EvidenceIdentityField.alwaysBinding.contains($0.field) }
    }
}

/// Compares a piece of evidence with what is being certified.
///
/// ## What a match establishes, and what it does not
///
/// That the evidence's identity fields are the ones expected, and — where a
/// digest was declared outside the document and recomputed from the file —
/// that the bytes have not changed since. **Not that the producer is who it
/// says it is.** There is no signature anywhere in this path: whoever supplied
/// the digest could have computed it over bytes they also supplied, and an
/// unsigned JSON document holding hashes is not trustworthy for holding them
/// ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
///
/// ## Why filesystem modification time is used nowhere here
///
/// Copying a file sets its modification time to now, so a stale report
/// becomes a fresh one by being copied. Freshness is taken from the
/// envelope's own `recordedAt`, which is the producer's claim and is labelled
/// as one. The file's modification time remains in use only where the
/// candidate itself declares `maximumEvidenceAgeHours` against a report whose
/// envelope carries no timestamp — and there the result is `incomplete`, not a
/// pass.
public enum EvidenceCorrespondence {
    /// Judges one report. Pure: every value it needs was computed by the
    /// caller, which is what keeps this module unable to spawn anything.
    ///
    /// - Parameter observedPayloadDigest: the SHA-256 the caller recomputed
    ///   from the report file. Nil where no hashing backend was available,
    ///   which makes the `payload` comparison `indeterminate` rather than a
    ///   pass.
    public static func assess(
        kind: String,
        path: String,
        envelope: EvidenceEnvelope,
        observedPayloadDigest: String?,
        expectation: EvidenceExpectation
    ) -> EvidenceAssessment {
        var fields: [FieldCorrespondence] = []
        var limitations: [String] = []
        let legacy = envelope.isEmpty

        func compare(
            _ field: EvidenceIdentityField,
            expected: String?,
            found: String?,
            absentExpectation: String,
            absentFound: String
        ) {
            guard let expected, !expected.isEmpty else {
                fields.append(FieldCorrespondence(
                    field: field, outcome: .notApplicable, reason: .expectationAbsent,
                    found: found, detail: absentExpectation
                ))
                return
            }
            guard let found, !found.isEmpty else {
                fields.append(FieldCorrespondence(
                    field: field, outcome: .indeterminate, reason: .evidenceAbsent,
                    expected: expected, detail: absentFound
                ))
                return
            }
            let matched = expected == found
            fields.append(FieldCorrespondence(
                field: field,
                outcome: matched ? .matched : .mismatched,
                reason: matched ? .valueMatched : .valueDiffers,
                expected: expected,
                found: found,
                detail: matched
                    ? "the evidence names \(found), which is what is being certified"
                    : "the evidence names \(found) and what is being certified is \(expected)"
            ))
        }

        compare(
            .project,
            expected: expectation.project,
            found: envelope.project,
            absentExpectation: "this project has no name in its own configuration, so there was nothing to compare the evidence's project against",
            absentFound: "the evidence names no project, so it cannot be shown to be about this one"
        )
        compare(
            .component,
            expected: expectation.component,
            found: envelope.component,
            absentExpectation: "the certification is not scoped to one component",
            absentFound: "the evidence names no component, so its scope within the project is unknown"
        )
        compare(
            .sourceRevision,
            expected: expectation.sourceRevision,
            found: envelope.sourceRevision,
            absentExpectation: "nothing being certified states a source revision",
            absentFound: "the evidence names no source revision, so the revision it describes is unknown"
        )
        compare(
            .configuration,
            expected: expectation.configurationID,
            found: envelope.configurationID,
            absentExpectation: "no configuration identity was supplied to compare against",
            absentFound: "the evidence names no configuration, so the settings it ran under are unknown"
        )
        compare(
            .policy,
            expected: expectation.policyID,
            found: envelope.policyID,
            absentExpectation: "no policy identity was supplied to compare against",
            absentFound: "the evidence names no policy, so the rules it evaluated are unknown"
        )
        compare(
            .artifact,
            expected: expectation.artifactDigest,
            found: envelope.artifactDigest,
            absentExpectation: "the candidate declares no artifact digest for this evidence to be about",
            absentFound: "the evidence names no artifact, so it cannot be tied to the one being certified"
        )
        compare(
            .workload,
            expected: expectation.workloadID,
            found: envelope.workloadID,
            absentExpectation: "no workload identity was supplied to compare against",
            absentFound: "the evidence names no workload, so what it measured is unknown"
        )
        compare(
            .payload,
            expected: expectation.declaredPayloadDigest,
            found: observedPayloadDigest,
            absentExpectation: "the candidate's referencedEvidence declares no digest for '\(kind)', so the report's bytes were recomputed and compared with nothing",
            absentFound: "the report's bytes were not hashed on this host, so they could not be compared with the declared digest"
        )

        fields.append(inputsCorrespondence(expected: expectation.inputs, found: envelope.inputs))
        fields.append(completionCorrespondence(envelope.completion))

        // The working tree is a fact rather than a comparison, and it is
        // reported through the inputs field's detail where it matters: a dirty
        // tree is legitimate for development and makes the revision an
        // incomplete account of the inputs.
        if envelope.workingTree == .dirty {
            limitations.append(
                "The evidence was produced from a tree with uncommitted changes, so its revision does not identify the inputs it ran over. Only the input identity can, and a requirement that needs it must declare 'inputs' in requiredEvidenceIdentity."
            )
        }
        if envelope.workingTree == .unknown, !legacy {
            limitations.append(
                "The evidence does not say whether its tree was clean, so nothing establishes that its revision accounts for the inputs it ran over."
            )
        }
        if let note = envelope.inputs?.limitation { limitations.append(note) }
        // A newer schema is read as far as it is understood rather than
        // refused: the fields this build knows are still the producer's own
        // account of them. What it cannot do is promise the newer fields were
        // not the ones that mattered.
        if envelope.schemaVersion > EvidenceEnvelope.currentSchemaVersion {
            limitations.append(
                "The evidence declares schema version \(envelope.schemaVersion) and this build understands \(EvidenceEnvelope.currentSchemaVersion). The fields above were read; any identity the newer schema adds was not, so a requirement it would have bound is unenforced here."
            )
        }
        if legacy {
            limitations.append(
                "This report is legacy: it carries no evidence envelope, so it establishes what it claims and nothing about which project, revision or inputs produced it. Regenerate it with this version of APEX to bind it to its inputs; APEX does not fill the fields in from the project reading the report, because that would make every report correspond to whatever it was compared against."
            )
        }

        let declaredTrust = envelope.trust
        let effective = effectiveTrust(declared: declaredTrust, fields: fields, legacy: legacy)
        let overstated = (declaredTrust?.strength ?? 0) > effective.strength
        if overstated, let declaredTrust {
            limitations.append(
                "The report claims trust '\(declaredTrust.rawValue)' and this reader established '\(effective.rawValue)'. A document read from a path cannot carry a claim that APEX executed it: the strongest level reachable this way is '\(EvidenceTrust.ceilingForReadDocument.rawValue)'."
            )
        }
        limitations.append(effective.limitation)

        return EvidenceAssessment(
            kind: kind,
            path: path,
            envelope: envelope,
            declaredTrust: declaredTrust,
            effectiveTrust: effective,
            overstatedTrust: overstated,
            legacy: legacy,
            fields: fields,
            limitations: limitations
        )
    }

    private static func inputsCorrespondence(expected: InputIdentity?, found: InputIdentity?) -> FieldCorrespondence {
        guard let expected else {
            return FieldCorrespondence(
                field: .inputs, outcome: .notApplicable, reason: .expectationAbsent,
                detail: "no input identity was computed for what is being certified, so there was nothing to compare against"
            )
        }
        guard let found else {
            return FieldCorrespondence(
                field: .inputs, outcome: .indeterminate, reason: .evidenceAbsent,
                expected: expected.combinedDigest,
                detail: "the evidence carries no input identity, so the files it ran over are unknown"
            )
        }
        guard expected.isComparable, found.isComparable else {
            let offending = expected.isComparable ? found : expected
            let why = !expected.isComparable
                ? (expected.limitation ?? "the current input identity cannot be compared")
                : (found.limitation ?? "the evidence's input identity cannot be compared")
            // Truncated and absent are different facts: one says the walk hit
            // its bound, the other that it never ran. A caller deciding
            // whether to retry needs to tell them apart.
            let reason: CorrespondenceReason = offending.truncated ? .inputsTruncated : .inputsUnavailable
            return FieldCorrespondence(
                field: .inputs, outcome: .indeterminate, reason: reason,
                expected: expected.combinedDigest, found: found.combinedDigest, detail: why
            )
        }
        guard expected.combinedDigest == found.combinedDigest else {
            let differing = expected.differingPaths(from: found)
            let named = differing.isEmpty
                ? "neither record carries per-file digests, so the files that differ cannot be named"
                : "\(differing.count) file(s) differ, beginning with \(differing.prefix(5).joined(separator: ", "))"
            return FieldCorrespondence(
                field: .inputs, outcome: .mismatched, reason: .valueDiffers,
                expected: expected.combinedDigest, found: found.combinedDigest,
                detail: "the evidence ran over different inputs: \(named)"
            )
        }
        return FieldCorrespondence(
            field: .inputs, outcome: .matched, reason: .valueMatched,
            expected: expected.combinedDigest, found: found.combinedDigest,
            detail: "the evidence ran over the same \(found.fileCount) input file(s), by digest"
        )
    }

    private static func completionCorrespondence(_ completion: EvidenceCompletion) -> FieldCorrespondence {
        switch completion {
        case .complete:
            return FieldCorrespondence(
                field: .completion, outcome: .matched, reason: .valueMatched,
                expected: "complete", found: "complete",
                detail: "the producer states the run finished"
            )
        case .partial, .aborted:
            return FieldCorrespondence(
                field: .completion, outcome: .mismatched, reason: .runIncomplete,
                expected: "complete", found: completion.rawValue,
                detail: "the run that produced this evidence did not finish, so the work it did not do established nothing"
            )
        case .unknown:
            return FieldCorrespondence(
                field: .completion, outcome: .indeterminate, reason: .completionUnstated,
                expected: "complete",
                detail: "the producer does not say whether the run finished, which is not the same as saying it did"
            )
        }
    }

    /// What the reader itself established, which is not what the document
    /// claims.
    ///
    /// The floor is `producer_asserted`: a document whose identity nothing
    /// could be compared against is a set of claims. Identity that corresponds
    /// raises it to `imported`; bytes that hash to an independently declared
    /// digest raise it to `integrity_checked`, which is the ceiling for
    /// anything read from a path. A producer that declares itself `synthetic`
    /// is believed downwards and stays there, because a fixture does not become
    /// a measurement by having correct fields.
    static func effectiveTrust(
        declared: EvidenceTrust?,
        fields: [FieldCorrespondence],
        legacy: Bool
    ) -> EvidenceTrust {
        if declared == .synthetic { return .synthetic }
        guard !legacy else { return .producerAsserted }
        // Only an *identity* mismatch collapses trust. Completion is not an
        // identity: a run that stopped early is still evidence about this
        // project, this revision and these inputs, and whether its
        // incompleteness blocks a requirement is that requirement's business.
        // Folding it in here made the reference application's own audit —
        // partial because one policy rule had no evidence to read — drop to
        // producer_asserted and fail a mandatory gate about four unrelated
        // rules that had all run clean.
        let mismatched = fields.contains { $0.outcome == .mismatched && $0.field != .completion }
        let projectMatched = fields.first { $0.field == .project }?.outcome == .matched
        guard !mismatched, projectMatched else { return .producerAsserted }
        let payloadMatched = fields.first { $0.field == .payload }?.outcome == .matched
        return min(payloadMatched ? .integrityChecked : .imported, EvidenceTrust.ceilingForReadDocument)
    }
}

extension EvidenceTrust: Comparable {
    public static func < (lhs: EvidenceTrust, rhs: EvidenceTrust) -> Bool { lhs.strength < rhs.strength }
}

/// The kinds of report the caller can name on the command line.
///
/// One raw value per `--*-report` option, used as the key joining a
/// requirement to its ``EvidenceAssessment``. An enumeration rather than
/// free strings because a typo on either side would silently mean "no
/// assessment", which reads as "nothing to check".
public enum ExternalEvidenceKind: String, Codable, Sendable, CaseIterable {
    case audit
    case design
    case performance
    case accessibility
    case capability

    /// The command that produces it, named in every diagnostic so a reader
    /// who is missing one knows what to run.
    public var producingCommand: String {
        switch self {
        case .audit: return "apex audit --format json"
        case .design: return "apex design audit --json"
        case .performance: return "apex benchmark gate --json"
        case .accessibility: return "apex experience accessibility --json"
        case .capability: return "apex ecosystem validate --json"
        }
    }

    public var option: String { "--\(rawValue == "audit" ? "audit" : rawValue)-report" }
}

public extension ReleaseRequirementID {
    /// The report this requirement is satisfied by, where it is satisfied by
    /// one. Nil for every requirement judged from the candidate's own fields.
    var externalEvidenceKind: ExternalEvidenceKind? {
        switch self {
        case .securityRules: return .audit
        case .designChecks: return .design
        case .performanceBudgets: return .performance
        case .accessibilityEvidence: return .accessibility
        case .nativeIntegrationEvidence: return .capability
        default: return nil
        }
    }
}

/// What `apex evidence inspect` establishes about one report's own origin.
///
/// A description, never a verdict: the command exits 0 whatever it finds,
/// because listing what an envelope does and does not carry is the command
/// working. ``EvidenceAssessment`` is the judging half.
public struct EvidenceInspection: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var apexVersion: String
    public var generatedAt: Date
    /// The path as the caller named it.
    public var path: String
    public var envelope: EvidenceEnvelope
    /// Whether the report's own bytes were hashed in this invocation. False
    /// for `inspect`, which compares nothing.
    public var payloadDigestComputed: Bool
    public var limitations: [String]

    public init(
        schemaVersion: Int = EvidenceInspection.currentSchemaVersion,
        apexVersion: String = Apex.version,
        generatedAt: Date,
        path: String,
        envelope: EvidenceEnvelope,
        payloadDigestComputed: Bool,
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.generatedAt = generatedAt
        self.path = path
        self.envelope = envelope
        self.payloadDigestComputed = payloadDigestComputed
        self.limitations = limitations.isEmpty ? Self.standardLimitations(envelope) : limitations
    }

    static func standardLimitations(_ envelope: EvidenceEnvelope) -> [String] {
        var stated = [
            "An envelope is a set of fields the producer wrote. Inspecting it establishes what the producer claims, never that any run produced it: there is no signature anywhere in this path and APEX verifies none.",
            "Filesystem modification time is not reported as a creation time. Copying a file sets it to now, which would make a stale report look fresh.",
        ]
        if envelope.isEmpty {
            stated.append("This report carries no envelope at all, so it establishes what it found and nothing about the project, revision or inputs behind it.")
        }
        if let note = envelope.inputs?.limitation { stated.append(note) }
        return stated
    }
}
