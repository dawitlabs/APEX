import Foundation

/// What was actually checked about a piece of evidence, as distinct from where
/// it came from.
///
/// `EvidenceProvenance` answers "who produced this". This answers "what did
/// APEX establish about it", and the two are independent: a report APEX read
/// from a file is `imported` by provenance for ever, and can still rise from
/// `producer_asserted` to `integrity_checked` once its bytes have been hashed
/// against an expected digest the candidate declared.
///
/// The ladder exists because Round 09 left one rung doing the work of seven: a
/// JSON file named on the command line was labelled `local_execution`, the
/// strongest claim in the model, for a document nothing had checked. Seven
/// cases make that sentence impossible to write by accident.
///
/// **`authenticated` is never produced by this build.** It is declared so that
/// a policy can refuse everything weaker today — a refusal is a real answer —
/// and so that adding signature verification later is a new producer rather
/// than a new vocabulary. APEX holds no keys, verifies no signatures, and
/// ships no in-toto, SLSA or Sigstore support
/// ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
public enum EvidenceTrust: String, Codable, Sendable, CaseIterable {
    /// Authored by hand or generated as a fixture. It demonstrates a shape and
    /// establishes nothing about any run.
    case synthetic
    /// The producer stated it and nothing was checked. The weakest rung that
    /// is not a fixture, and the rung every unvalidated document starts on.
    case producerAsserted = "producer_asserted"
    /// APEX read it as a document and its identity fields correspond to what
    /// was expected. The bytes were not hashed against a declared digest.
    case imported
    /// APEX recomputed the digest of the evidence's own bytes and it equals a
    /// digest declared independently of the document. This establishes that
    /// the document has not changed since the declaration was made. It
    /// establishes nothing about who produced it.
    case integrityChecked = "integrity_checked"
    /// APEX recomputed the judged value itself from the subject, rather than
    /// reading anybody's record of it — an artifact's SHA-256, for instance.
    case locallyRecomputed = "locally_recomputed"
    /// APEX ran the engine in this process, in this invocation, against this
    /// project. No document sat between the run and the verdict.
    case locallyExecuted = "locally_executed"
    /// A signature over the evidence by a key whose holder is known.
    /// **Never produced here.**
    case authenticated

    /// Increasing order of what was established. Used only for comparison
    /// against a policy's declared minimum; it is not a score and nothing
    /// aggregates it.
    public var strength: Int {
        switch self {
        case .synthetic: return 0
        case .producerAsserted: return 1
        case .imported: return 2
        case .integrityChecked: return 3
        case .locallyRecomputed: return 4
        case .locallyExecuted: return 5
        case .authenticated: return 6
        }
    }

    /// The highest rung a document read from a path can reach, whatever the
    /// document claims about itself. A file cannot assert that APEX ran it.
    public static let ceilingForReadDocument = EvidenceTrust.integrityChecked

    /// Trust this build is able to establish at all. A policy may require
    /// `authenticated`; nothing will ever satisfy it here, which is a refusal
    /// rather than a silent pass.
    public static let producible: [EvidenceTrust] = [
        .synthetic, .producerAsserted, .imported, .integrityChecked, .locallyRecomputed, .locallyExecuted,
    ]

    public var limitation: String {
        switch self {
        case .synthetic:
            return "Trust 'synthetic': this evidence was authored rather than measured. It demonstrates the shape of a record and establishes nothing about any run."
        case .producerAsserted:
            return "Trust 'producer_asserted': every field here is the producer's claim. Nothing in it was checked, and a timestamp a producer supplied is a claim like the rest."
        case .imported:
            return "Trust 'imported': APEX read this as a document and checked that its identity fields correspond to what was expected. The bytes were not hashed against an independently declared digest, so a modified payload with correct identity fields would read the same."
        case .integrityChecked:
            return "Trust 'integrity_checked': the document's bytes hash to a digest declared outside it, so it has not changed since that declaration. This establishes correspondence, never the authenticity of the producer: whoever supplied the digest could have computed it over bytes they also supplied."
        case .locallyRecomputed:
            return "Trust 'locally_recomputed': APEX computed this value from the subject itself rather than reading a record of it."
        case .locallyExecuted:
            return "Trust 'locally_executed': APEX ran the engine in this invocation. No document sat between the run and the verdict."
        case .authenticated:
            return "Trust 'authenticated': this build produces no authenticated evidence — APEX holds no keys and verifies no signatures. A requirement for this trust level cannot be satisfied here, which is the correct outcome rather than a limitation to route around."
        }
    }

    public static func parse(_ raw: String) throws -> EvidenceTrust {
        let normalized = raw.lowercased().replacingOccurrences(of: "-", with: "_")
        guard let value = EvidenceTrust(rawValue: normalized) else {
            throw ApexError.invalidArgument(
                "unknown evidence trust level '\(raw)'. Available: \(allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return value
    }
}

/// Whether the tree the evidence was produced from had uncommitted changes.
///
/// `unknown` is a third state on purpose. A dirty tree is perfectly valid for
/// development verification, so this is not a verdict; it is the fact a
/// requirement may or may not care about, and absence of the fact is never
/// read as `clean`.
public enum WorkingTreeState: String, Codable, Sendable, CaseIterable {
    case clean
    case dirty
    case unknown
}

/// Whether the run that produced the evidence finished.
///
/// An incomplete run presented as a complete one is the quietest way to pass a
/// gate: the half of the suite that would have failed simply is not in the
/// document. `unknown` is separate from `complete` for that reason.
public enum EvidenceCompletion: String, Codable, Sendable, CaseIterable {
    /// The producer ran everything it set out to run.
    case complete
    /// Some of the work was not done, and the producer said so.
    case partial
    /// The run ended before it finished.
    case aborted
    /// The producer said nothing either way.
    case unknown

    /// Only `complete` lets a mandatory requirement through. `unknown` does
    /// not, because a run nobody vouched for is not a run that finished.
    public var establishesCompleteRun: Bool { self == .complete }
}

/// The identity of the inputs a verification result actually depended on.
///
/// ## Why a revision is not enough
///
/// A git revision identifies the committed tree. It says nothing about the
/// uncommitted edit, the untracked file or the generated input that was on
/// disk when the tool ran — and those are exactly the inputs a developer is
/// iterating on. An audit produced before an edit and read after it describes
/// a tree that no longer exists, and the revision is identical in both.
///
/// ## What is included, exactly
///
/// Only what the producer listed in ``scope``, hashed file by file. There is
/// no walk of the whole filesystem and no attempt at completeness: a digest
/// over an unstated set of files is a number nobody can reproduce. Where the
/// bound in ``fileCount`` was reached, ``truncated`` is true and the record is
/// **not** a snapshot of the inputs — it is a sample of them, and no
/// requirement treats it as the former.
///
/// ## What is excluded, always
///
/// Whatever the project's own exclusions exclude, plus every path the redactor
/// refuses. No file's *contents* are recorded anywhere: a digest is 32 bytes
/// and reveals nothing about the bytes it covers, which is what makes it safe
/// to put a lockfile or a configuration file in here. A path named in
/// ``refused`` was deliberately not hashed and the reason is recorded.
public struct InputIdentity: Codable, Sendable, Equatable {
    /// SHA-256 over the canonical manifest: one `<digest>  <relative path>`
    /// line per file, paths sorted, exactly what `sha256sum` prints. Nil when
    /// no hashing backend was available, which is not a digest of nothing.
    public var combinedDigest: String?
    /// How many files went into the manifest.
    public var fileCount: Int
    public var totalByteCount: Int
    /// The patterns or directories the producer declared as the input set, in
    /// the order declared. A reader reproduces the digest from this.
    public var scope: [String]
    /// Patterns deliberately left out, so the gap in the inventory is stated
    /// rather than discovered.
    public var excluded: [String]
    /// Paths inside the scope that were not hashed, each with its reason.
    public var refused: [String]
    /// True when the file bound was reached. A truncated identity is a sample,
    /// never a snapshot, and it cannot establish that the inputs are unchanged.
    public var truncated: Bool
    /// Why there is no digest, where there is none.
    public var unavailableReason: String?
    /// Relative path to SHA-256, so a mismatch can name the files that
    /// differ rather than only that something did. Empty is legitimate: the
    /// combined digest alone answers "same inputs or not".
    public var fileDigests: [String: String]

    public init(
        combinedDigest: String? = nil,
        fileCount: Int = 0,
        totalByteCount: Int = 0,
        scope: [String] = [],
        excluded: [String] = [],
        refused: [String] = [],
        truncated: Bool = false,
        unavailableReason: String? = nil,
        fileDigests: [String: String] = [:]
    ) {
        self.combinedDigest = combinedDigest
        self.fileCount = fileCount
        self.totalByteCount = totalByteCount
        self.scope = scope
        self.excluded = excluded
        self.refused = refused
        self.truncated = truncated
        self.unavailableReason = unavailableReason
        self.fileDigests = fileDigests
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            combinedDigest: try container.decodeIfPresent(String.self, forKey: .combinedDigest),
            fileCount: try container.decodeIfPresent(Int.self, forKey: .fileCount) ?? 0,
            totalByteCount: try container.decodeIfPresent(Int.self, forKey: .totalByteCount) ?? 0,
            scope: try container.decodeIfPresent([String].self, forKey: .scope) ?? [],
            excluded: try container.decodeIfPresent([String].self, forKey: .excluded) ?? [],
            refused: try container.decodeIfPresent([String].self, forKey: .refused) ?? [],
            truncated: try container.decodeIfPresent(Bool.self, forKey: .truncated) ?? false,
            unavailableReason: try container.decodeIfPresent(String.self, forKey: .unavailableReason),
            fileDigests: try container.decodeIfPresent([String: String].self, forKey: .fileDigests) ?? [:]
        )
    }

    /// Whether this identity can be compared with another at all. A truncated
    /// or digest-less record cannot: comparing it would answer a question it
    /// does not hold the information to answer.
    public var isComparable: Bool { combinedDigest != nil && !truncated }

    /// The sentence a report prints beside a truncated or absent identity.
    public var limitation: String? {
        if let unavailableReason { return "The input identity is absent: \(unavailableReason). Nothing here establishes that the inputs are unchanged." }
        if truncated {
            return "The input inventory reached its bound at \(fileCount) files, so it is a sample of the inputs and not a snapshot of them. It cannot establish that the inputs are unchanged."
        }
        return nil
    }

    /// Relative paths whose digest differs, plus those present on one side
    /// only. Empty when both sides carry no per-file digests, which is why the
    /// combined digest is what decides correspondence.
    public func differingPaths(from other: InputIdentity) -> [String] {
        var differing: Set<String> = []
        for (path, digest) in fileDigests where other.fileDigests[path] != digest {
            differing.insert(path)
        }
        for (path, digest) in other.fileDigests where fileDigests[path] != digest {
            differing.insert(path)
        }
        return differing.sorted()
    }
}

/// The identity fields a piece of evidence carries, so that what it describes
/// can be compared with what is being certified.
///
/// ## There is no payload digest field here
///
/// A document cannot carry a digest of itself, so the expected digest of a
/// report is declared *outside* it — in the release candidate's
/// `referencedEvidence` — and recomputed from the file. A `payloadDigest`
/// field in the envelope would be either a digest of everything except itself,
/// which nobody can reproduce with `sha256sum`, or a field the producer fills
/// in with whatever it likes.
///
/// ## Every field is optional and absence is never substituted
///
/// A field the producer did not record stays nil and the comparison for it is
/// `indeterminate`. It is never filled in from the project doing the reading:
/// that would make every report correspond to whatever it was compared
/// against, which is the defect this type exists to close.
public struct EvidenceEnvelope: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    /// This envelope's own schema version, independent of the report's.
    public var schemaVersion: Int
    /// What this evidence is *about*, as one token: derived from the kind, the
    /// project, the revision, the policy and the input digest.
    ///
    /// Deliberately **not** a nonce. Two runs over an unchanged project
    /// produce the same evidence identity because they are evidence about the
    /// same state, and that is what makes an APEX report byte-identical across
    /// runs apart from its recorded time — the property every deterministic
    /// documentation capture in this repository depends on. A UUID here would
    /// have broken it, which is how this field was found out.
    ///
    /// Two *different* productions of the same evidence are told apart by
    /// ``recordedAt``, which is the producer's claim about when, and by the
    /// payload digest, which is computed from the bytes.
    public var evidenceID: String?
    /// What kind of evidence this is: `audit`, `design`, `performance`,
    /// `accessibility`, `capability`. A free string rather than an enumeration
    /// so a producer APEX does not know about can still be read.
    public var evidenceKind: String?
    /// The program that produced it.
    public var producer: String?
    public var producerVersion: String?
    /// The project it describes, as that project's own configuration names it.
    public var project: String?
    /// The component inside the project, where the evidence is scoped to one.
    public var component: String?
    public var sourceRevision: String?
    public var branch: String?
    public var workingTree: WorkingTreeState
    public var inputs: InputIdentity?
    /// Digest of the configuration document in force.
    public var configurationID: String?
    /// Digest or identity of the policy the producer evaluated.
    public var policyID: String?
    /// The workload a measurement ran, where the evidence is a measurement.
    public var workloadID: String?
    /// The artifact the evidence is about, where it is about one.
    public var artifactPath: String?
    public var artifactDigest: String?
    /// When the work this evidence records actually happened, as the producer
    /// recorded it. **A producer's timestamp is a claim.** Filesystem
    /// modification time is not used as a substitute anywhere: copying a file
    /// updates it, so it would make a stale report look fresh.
    public var recordedAt: Date?
    public var completion: EvidenceCompletion
    /// The host the producer ran on, as one line.
    public var environment: String?
    /// The trust level the producer claims. A claim: the reader clamps it to
    /// what the import boundary permits and records both.
    public var trust: EvidenceTrust?

    public init(
        schemaVersion: Int = EvidenceEnvelope.currentSchemaVersion,
        evidenceID: String? = nil,
        evidenceKind: String? = nil,
        producer: String? = nil,
        producerVersion: String? = nil,
        project: String? = nil,
        component: String? = nil,
        sourceRevision: String? = nil,
        branch: String? = nil,
        workingTree: WorkingTreeState = .unknown,
        inputs: InputIdentity? = nil,
        configurationID: String? = nil,
        policyID: String? = nil,
        workloadID: String? = nil,
        artifactPath: String? = nil,
        artifactDigest: String? = nil,
        recordedAt: Date? = nil,
        completion: EvidenceCompletion = .unknown,
        environment: String? = nil,
        trust: EvidenceTrust? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.evidenceID = evidenceID
        self.evidenceKind = evidenceKind
        self.producer = producer
        self.producerVersion = producerVersion
        self.project = project
        self.component = component
        self.sourceRevision = sourceRevision
        self.branch = branch
        self.workingTree = workingTree
        self.inputs = inputs
        self.configurationID = configurationID
        self.policyID = policyID
        self.workloadID = workloadID
        self.artifactPath = artifactPath
        self.artifactDigest = artifactDigest
        self.recordedAt = recordedAt
        self.completion = completion
        self.environment = environment
        self.trust = trust
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? EvidenceEnvelope.currentSchemaVersion,
            evidenceID: try container.decodeIfPresent(String.self, forKey: .evidenceID),
            evidenceKind: try container.decodeIfPresent(String.self, forKey: .evidenceKind),
            producer: try container.decodeIfPresent(String.self, forKey: .producer),
            producerVersion: try container.decodeIfPresent(String.self, forKey: .producerVersion),
            project: try container.decodeIfPresent(String.self, forKey: .project),
            component: try container.decodeIfPresent(String.self, forKey: .component),
            sourceRevision: try container.decodeIfPresent(String.self, forKey: .sourceRevision),
            branch: try container.decodeIfPresent(String.self, forKey: .branch),
            // An absent working-tree state is unknown, never clean.
            workingTree: try container.decodeIfPresent(WorkingTreeState.self, forKey: .workingTree) ?? .unknown,
            inputs: try container.decodeIfPresent(InputIdentity.self, forKey: .inputs),
            configurationID: try container.decodeIfPresent(String.self, forKey: .configurationID),
            policyID: try container.decodeIfPresent(String.self, forKey: .policyID),
            workloadID: try container.decodeIfPresent(String.self, forKey: .workloadID),
            artifactPath: try container.decodeIfPresent(String.self, forKey: .artifactPath),
            artifactDigest: try container.decodeIfPresent(String.self, forKey: .artifactDigest),
            recordedAt: try container.decodeIfPresent(Date.self, forKey: .recordedAt),
            // An absent completion status is unknown, never complete.
            completion: try container.decodeIfPresent(EvidenceCompletion.self, forKey: .completion) ?? .unknown,
            environment: try container.decodeIfPresent(String.self, forKey: .environment),
            trust: try container.decodeIfPresent(EvidenceTrust.self, forKey: .trust)
        )
    }

    /// True when the envelope carries nothing at all — a report written before
    /// envelopes existed. Told apart from an envelope that is present and
    /// sparse, because the remedy differs: regenerate, against fill in.
    public var isEmpty: Bool {
        evidenceID == nil && project == nil && sourceRevision == nil && producer == nil
            && inputs == nil && policyID == nil && recordedAt == nil && trust == nil
            && workingTree == .unknown && completion == .unknown
    }

    /// The key an envelope is written under, and read from, in every APEX
    /// report. One key, so one reader covers every report type.
    public static let reportKey = "evidence"
}
