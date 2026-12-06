import ApexCore
import Foundation

/// Decoding for the hand-authored halves of the evidence model.
///
/// A release candidate is a document somebody writes, by hand or from a CI
/// script, so every field that has a sensible empty value has to be optional
/// on the way in. Swift's synthesized `init(from:)` makes a non-optional
/// `[String]` required, which turns an omitted `"limitations": []` into a
/// decoding failure naming a key the author never heard of — and that is what
/// happened the first time this fixture was read.
///
/// These initializers are the additive-evolution rule of
/// [ADR 0009](../../Documentation/decisions/0009-evidence-schema-versioning.md)
/// applied to this model: a reader tolerates an absent collection, and a field
/// that genuinely cannot be defaulted stays required so that its absence is an
/// error rather than a guess. Nothing here invents a value with meaning: an
/// absent `provenance` is `declared`, which is the weakest of the three, and
/// an absent outcome is `not_executed` rather than `passed`.
public extension SourceRevisionEvidence {
    enum CodingKeys: String, CodingKey {
        case revision, branch, dirty, provenance, dependencyLockDigests
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            revision: try container.decodeIfPresent(String.self, forKey: .revision),
            branch: try container.decodeIfPresent(String.self, forKey: .branch),
            dirty: try container.decodeIfPresent(Bool.self, forKey: .dirty),
            provenance: try container.decodeIfPresent(EvidenceProvenance.self, forKey: .provenance) ?? .declared,
            dependencyLockDigests: try container.decodeIfPresent([String: String].self, forKey: .dependencyLockDigests) ?? [:]
        )
    }
}

public extension BuildEvidence {
    enum CodingKeys: String, CodingKey {
        case provenance, buildSystem, configuration, target, toolchain, outcome
        case startedAt, durationSeconds, producedArtifactDigest, diagnostics, limitations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            provenance: try container.decodeIfPresent(EvidenceProvenance.self, forKey: .provenance) ?? .declared,
            buildSystem: try container.decode(String.self, forKey: .buildSystem),
            configuration: try container.decodeIfPresent(String.self, forKey: .configuration),
            target: try container.decodeIfPresent(String.self, forKey: .target),
            toolchain: try container.decodeIfPresent(ToolchainIdentity.self, forKey: .toolchain),
            // An absent outcome is not a pass. It is nobody having said.
            outcome: try container.decodeIfPresent(CheckOutcome.self, forKey: .outcome) ?? .notExecuted,
            startedAt: try container.decodeIfPresent(Date.self, forKey: .startedAt),
            durationSeconds: try container.decodeIfPresent(Double.self, forKey: .durationSeconds),
            producedArtifactDigest: try container.decodeIfPresent(String.self, forKey: .producedArtifactDigest),
            diagnostics: try container.decodeIfPresent([Diagnostic].self, forKey: .diagnostics) ?? [],
            limitations: try container.decodeIfPresent([String].self, forKey: .limitations) ?? []
        )
    }
}

public extension CertificationTestEvidence {
    enum CodingKeys: String, CodingKey {
        case provenance, framework, source, executed, passed, failed, skipped
        case destination, sourceRevision, artifactDigest, recordedAt, limitations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            provenance: try container.decodeIfPresent(EvidenceProvenance.self, forKey: .provenance) ?? .declared,
            framework: try container.decode(String.self, forKey: .framework),
            source: try container.decode(String.self, forKey: .source),
            // Every count stays optional: an absent executed count is unknown,
            // which is an outcome of its own and never zero.
            executed: try container.decodeIfPresent(Int.self, forKey: .executed),
            passed: try container.decodeIfPresent(Int.self, forKey: .passed),
            failed: try container.decodeIfPresent(Int.self, forKey: .failed),
            skipped: try container.decodeIfPresent(Int.self, forKey: .skipped),
            destination: try container.decodeIfPresent(String.self, forKey: .destination),
            sourceRevision: try container.decodeIfPresent(String.self, forKey: .sourceRevision),
            artifactDigest: try container.decodeIfPresent(String.self, forKey: .artifactDigest),
            recordedAt: try container.decodeIfPresent(Date.self, forKey: .recordedAt),
            limitations: try container.decodeIfPresent([String].self, forKey: .limitations) ?? []
        )
    }
}

public extension ArtifactEvidence {
    enum CodingKeys: String, CodingKey {
        case kind, path, byteCount, digest, identity, archive
        case embeddedFrameworks, extensions, architectures, executablePlatform
        case observations, limitations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try container.decodeIfPresent(ArtifactKind.self, forKey: .kind) ?? .other,
            path: try container.decode(String.self, forKey: .path),
            byteCount: try container.decodeIfPresent(Int.self, forKey: .byteCount),
            // An absent digest is absent, not a digest of nothing.
            digest: try container.decodeIfPresent(ArtifactDigest.self, forKey: .digest) ?? .absent(),
            identity: try container.decodeIfPresent(ApplicationIdentity.self, forKey: .identity),
            archive: try container.decodeIfPresent(ArchiveInventory.self, forKey: .archive),
            embeddedFrameworks: try container.decodeIfPresent([String].self, forKey: .embeddedFrameworks) ?? [],
            extensions: try container.decodeIfPresent([String].self, forKey: .extensions) ?? [],
            architectures: try container.decodeIfPresent([String].self, forKey: .architectures) ?? [],
            executablePlatform: try container.decodeIfPresent(String.self, forKey: .executablePlatform),
            observations: try container.decodeIfPresent([String].self, forKey: .observations) ?? [],
            limitations: try container.decodeIfPresent([String].self, forKey: .limitations) ?? []
        )
    }
}

public extension SignatureEvidence {
    enum CodingKeys: String, CodingKey {
        case provenance, state, signingIdentity, permissions, permissionSource
        case provisioningProfilePresent, provisioningProfileInspected
        case distributionEligibility, eligibilityScope, embedded, observations, limitations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            provenance: try container.decodeIfPresent(EvidenceProvenance.self, forKey: .provenance) ?? .declared,
            // An absent state is not "unsigned": nobody looked.
            state: try container.decodeIfPresent(SignatureState.self, forKey: .state) ?? .verificationUnavailable,
            signingIdentity: try container.decodeIfPresent(String.self, forKey: .signingIdentity),
            permissions: try container.decodeIfPresent([String].self, forKey: .permissions) ?? [],
            permissionSource: try container.decodeIfPresent(PermissionSource.self, forKey: .permissionSource) ?? .notRead,
            provisioningProfilePresent: try container.decodeIfPresent(Bool.self, forKey: .provisioningProfilePresent) ?? false,
            provisioningProfileInspected: try container.decodeIfPresent(Bool.self, forKey: .provisioningProfileInspected) ?? false,
            distributionEligibility: try container.decodeIfPresent(DistributionEligibility.self, forKey: .distributionEligibility) ?? .unknown,
            eligibilityScope: try container.decodeIfPresent([String].self, forKey: .eligibilityScope) ?? [],
            embedded: try container.decodeIfPresent([EmbeddedSignature].self, forKey: .embedded) ?? [],
            observations: try container.decodeIfPresent([String].self, forKey: .observations) ?? [],
            limitations: try container.decodeIfPresent([String].self, forKey: .limitations) ?? []
        )
    }
}

public extension RuntimeCompositionEvidence {
    enum CodingKeys: String, CodingKey {
        case declared, verdict, signals, approvedFrameworks, unexpectedFrameworks, limitations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            declared: try container.decodeIfPresent(RuntimeComposition.self, forKey: .declared) ?? .unspecified,
            verdict: try container.decodeIfPresent(CompositionVerdict.self, forKey: .verdict) ?? .notDeclared,
            signals: try container.decodeIfPresent([RuntimeSignal].self, forKey: .signals) ?? [],
            approvedFrameworks: try container.decodeIfPresent([String].self, forKey: .approvedFrameworks) ?? [],
            unexpectedFrameworks: try container.decodeIfPresent([String].self, forKey: .unexpectedFrameworks) ?? [],
            limitations: try container.decodeIfPresent([String].self, forKey: .limitations) ?? []
        )
    }
}

public extension ArchiveInventory {
    enum CodingKeys: String, CodingKey {
        case path, byteCount, entries, findings, unreadable, limitations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            path: try container.decode(String.self, forKey: .path),
            byteCount: try container.decodeIfPresent(Int.self, forKey: .byteCount) ?? 0,
            entries: try container.decodeIfPresent([ArchiveEntry].self, forKey: .entries) ?? [],
            findings: try container.decodeIfPresent([ArchiveFinding].self, forKey: .findings) ?? [],
            // An inventory with no entries and no statement either way was not
            // read, so saying so is the safe default.
            unreadable: try container.decodeIfPresent(Bool.self, forKey: .unreadable) ?? true,
            limitations: try container.decodeIfPresent([String].self, forKey: .limitations) ?? []
        )
    }
}

public extension Waiver {
    enum CodingKeys: String, CodingKey {
        case requirement, rationale, approvedBy, expiresAt, stages
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Nothing here is defaulted. A waiver with no approver, no reason, no
        // expiry or no stage is the one document in this model that must not be
        // accepted in a partial form: each missing field is a scope somebody
        // would otherwise read as unlimited.
        self.init(
            requirement: try container.decode(String.self, forKey: .requirement),
            rationale: try container.decode(String.self, forKey: .rationale),
            approvedBy: try container.decode(String.self, forKey: .approvedBy),
            expiresAt: try container.decode(Date.self, forKey: .expiresAt),
            stages: try container.decode([ReleaseStage].self, forKey: .stages)
        )
    }
}

public extension ReleaseCandidate {
    enum CodingKeys: String, CodingKey {
        case schemaVersion, apexVersion, generatedAt, candidateID, stage, platform
        case application, source, build, tests, artifacts, signature
        case runtimeComposition, referencedEvidence, waivers, notes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ReleaseCandidate.currentSchemaVersion,
            apexVersion: try container.decodeIfPresent(String.self, forKey: .apexVersion) ?? Apex.version,
            generatedAt: try container.decode(Date.self, forKey: .generatedAt),
            candidateID: try container.decode(String.self, forKey: .candidateID),
            stage: try container.decode(ReleaseStage.self, forKey: .stage),
            platform: try container.decode(CertificationPlatform.self, forKey: .platform),
            application: try container.decode(ApplicationIdentity.self, forKey: .application),
            source: try container.decodeIfPresent(SourceRevisionEvidence.self, forKey: .source) ?? SourceRevisionEvidence(),
            build: try container.decodeIfPresent(BuildEvidence.self, forKey: .build),
            tests: try container.decodeIfPresent([CertificationTestEvidence].self, forKey: .tests) ?? [],
            artifacts: try container.decodeIfPresent([ArtifactEvidence].self, forKey: .artifacts) ?? [],
            signature: try container.decodeIfPresent(SignatureEvidence.self, forKey: .signature),
            runtimeComposition: try container.decodeIfPresent(RuntimeCompositionEvidence.self, forKey: .runtimeComposition),
            referencedEvidence: try container.decodeIfPresent([String: String].self, forKey: .referencedEvidence) ?? [:],
            waivers: try container.decodeIfPresent([Waiver].self, forKey: .waivers) ?? [],
            notes: try container.decodeIfPresent([String].self, forKey: .notes) ?? []
        )
    }
}
