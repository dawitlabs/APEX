import ApexCore
import Foundation

/// How a piece of evidence reached APEX. The distinction the whole module
/// turns on.
///
/// An imported report is somebody's account of a run APEX did not watch. It is
/// not forged by default and it is not authenticated either: nothing signs it,
/// nothing proves which machine produced it, and a text file saying "1,284
/// tests passed" is a text file. A policy that requires locally executed
/// evidence is therefore a different policy from one that accepts an import,
/// and the two are never silently interchangeable.
public enum EvidenceProvenance: String, Codable, Sendable, CaseIterable {
    /// APEX ran the tool itself on this host, in this run or a recorded one.
    case localExecution = "local_execution"
    /// A document APEX read. Unauthenticated: no signature, no attestation, no
    /// proof of which machine produced it.
    case imported
    /// The owner stated it in a configuration file. Not a measurement.
    case declared

    public var isLocallyExecuted: Bool { self == .localExecution }

    public var limitation: String {
        switch self {
        case .localExecution:
            return "APEX ran this tool itself and recorded its exit status, output and duration."
        case .imported:
            return "This reached APEX as a document. It carries no signature and no attestation, so it establishes what the document claims and not that any run produced it."
        case .declared:
            return "The owner declared this. It is a statement of intent, not a measurement."
        }
    }
}

/// The platform a release candidate targets. `portable` is for evidence that
/// is not platform-specific, such as an architecture audit.
public enum CertificationPlatform: String, Codable, Sendable, CaseIterable {
    case apple
    case android
    case portable

    public static func parse(_ raw: String) throws -> CertificationPlatform {
        guard let value = CertificationPlatform(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown platform '\(raw)'. Available: \(allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return value
    }
}

/// What the application says it is. Every field is a declaration or something
/// read out of an artifact, and the gate compares the two rather than trusting
/// either alone.
public struct ApplicationIdentity: Codable, Sendable, Equatable {
    /// `com.example.app` on Apple, the application id on Android.
    public var identifier: String
    public var name: String?
    /// `CFBundleShortVersionString`, or `versionName`.
    public var marketingVersion: String?
    /// `CFBundleVersion`, or `versionCode`.
    public var buildVersion: String?

    public init(
        identifier: String,
        name: String? = nil,
        marketingVersion: String? = nil,
        buildVersion: String? = nil
    ) {
        self.identifier = identifier
        self.name = name
        self.marketingVersion = marketingVersion
        self.buildVersion = buildVersion
    }
}

/// The revision the candidate claims to be, and whether the tree was clean.
///
/// A dirty tree is not a defect by itself. It means the artifact cannot be
/// attributed to the revision, which is a different and usually worse problem,
/// and it is why `dirty` is a field rather than a warning.
public struct SourceRevisionEvidence: Codable, Sendable, Equatable {
    public var revision: String?
    public var branch: String?
    /// True where uncommitted changes were present when the evidence was
    /// recorded. Nil where nobody looked.
    public var dirty: Bool?
    public var provenance: EvidenceProvenance
    /// Lockfile identities, so a dependency change is visible without
    /// resolving anything.
    public var dependencyLockDigests: [String: String]

    public init(
        revision: String? = nil,
        branch: String? = nil,
        dirty: Bool? = nil,
        provenance: EvidenceProvenance = .declared,
        dependencyLockDigests: [String: String] = [:]
    ) {
        self.revision = revision
        self.branch = branch
        self.dirty = dirty
        self.provenance = provenance
        self.dependencyLockDigests = dependencyLockDigests
    }
}

/// How the artifact was built, as far as anything established it.
public struct BuildEvidence: Codable, Sendable, Equatable {
    public var provenance: EvidenceProvenance
    /// `xcodebuild`, `gradle`, `swift build`. The identity of the command, not
    /// the command line: a command line carries absolute paths.
    public var buildSystem: String
    public var configuration: String?
    /// The Xcode scheme, or the Gradle variant.
    public var target: String?
    public var toolchain: ToolchainIdentity?
    /// The outcome APEX records, not the tool's exit code. A build nobody ran
    /// is `notExecuted`, never `passed`.
    public var outcome: CheckOutcome
    public var startedAt: Date?
    public var durationSeconds: Double?
    /// The digest of the artifact this build produced, where the build
    /// evidence names one. This is how "the artifact that was built" is kept
    /// distinct from "the artifact that was inspected".
    public var producedArtifactDigest: String?
    public var diagnostics: [Diagnostic]
    public var limitations: [String]

    public init(
        provenance: EvidenceProvenance,
        buildSystem: String,
        configuration: String? = nil,
        target: String? = nil,
        toolchain: ToolchainIdentity? = nil,
        outcome: CheckOutcome,
        startedAt: Date? = nil,
        durationSeconds: Double? = nil,
        producedArtifactDigest: String? = nil,
        diagnostics: [Diagnostic] = [],
        limitations: [String] = []
    ) {
        self.provenance = provenance
        self.buildSystem = buildSystem
        self.configuration = configuration
        self.target = target
        self.toolchain = toolchain
        self.outcome = outcome
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
        self.producedArtifactDigest = producedArtifactDigest
        self.diagnostics = diagnostics
        self.limitations = limitations
    }
}

/// One test run's counts, and which artifact and revision they belong to.
///
/// `executed` is nil where the count is genuinely unknown, which is not zero,
/// and zero is not a pass: `satisfiesNonzeroExecution` is false for both.
public struct CertificationTestEvidence: Codable, Sendable, Equatable {
    public var provenance: EvidenceProvenance
    /// `xctest`, `swift-testing`, `junit`, `instrumentation`.
    public var framework: String
    /// How APEX got the counts: a result bundle, a JUnit XML file, the
    /// runner's own structured output.
    public var source: String
    public var executed: Int?
    public var passed: Int?
    public var failed: Int?
    public var skipped: Int?
    /// Where the tests ran: a simulator identifier, a device model, "host".
    public var destination: String?
    /// The revision the tests ran against, so a count cannot be carried over
    /// from a different commit without the gate noticing.
    public var sourceRevision: String?
    /// The artifact the tests exercised, where there was one.
    public var artifactDigest: String?
    public var recordedAt: Date?
    public var limitations: [String]

    public init(
        provenance: EvidenceProvenance,
        framework: String,
        source: String,
        executed: Int? = nil,
        passed: Int? = nil,
        failed: Int? = nil,
        skipped: Int? = nil,
        destination: String? = nil,
        sourceRevision: String? = nil,
        artifactDigest: String? = nil,
        recordedAt: Date? = nil,
        limitations: [String] = []
    ) {
        self.provenance = provenance
        self.framework = framework
        self.source = source
        self.executed = executed
        self.passed = passed
        self.failed = failed
        self.skipped = skipped
        self.destination = destination
        self.sourceRevision = sourceRevision
        self.artifactDigest = artifactDigest
        self.recordedAt = recordedAt
        self.limitations = limitations
    }

    /// A gate requiring tests to have run needs a positive executed count that
    /// somebody actually reported. Unknown and zero both fail.
    public var satisfiesNonzeroExecution: Bool {
        guard let executed else { return false }
        return executed > 0
    }

    public var hasFailures: Bool { (failed ?? 0) > 0 }

    /// A run reporting no executed count establishes nothing about whether
    /// tests ran, which is different from establishing that none did.
    public var executionIsUnknown: Bool { executed == nil }
}

/// What kind of file was inspected.
public enum ArtifactKind: String, Codable, Sendable, CaseIterable {
    case ipa
    case xcarchive
    case applicationBundle = "application_bundle"
    case apk
    case androidAppBundle = "android_app_bundle"
    case machO = "mach_o"
    case elf
    case other

    public static func infer(path: String) -> ArtifactKind {
        switch (path as NSString).pathExtension.lowercased() {
        case "ipa": return .ipa
        case "xcarchive": return .xcarchive
        case "app": return .applicationBundle
        case "apk": return .apk
        case "aab": return .androidAppBundle
        default: return .other
        }
    }
}

/// An artifact APEX inspected, with what it read and what it could not.
///
/// The digest is the identity: build evidence names the digest it produced and
/// an inspection names the digest it read, so "the artifact that was built" and
/// "the artifact that was inspected" are comparable rather than assumed equal.
public struct ArtifactEvidence: Codable, Sendable, Equatable {
    public var kind: ArtifactKind
    /// Project-relative or, for an artifact outside the project, the file name
    /// alone. Never an absolute path: those carry a home directory.
    public var path: String
    public var byteCount: Int?
    public var digest: ArtifactDigest
    public var identity: ApplicationIdentity?
    /// What the archive's central directory said, where the artifact is one.
    public var archive: ArchiveInventory?
    /// Embedded frameworks, by bundle-relative path.
    public var embeddedFrameworks: [String]
    /// Application extensions or Android components.
    public var extensions: [String]
    /// ABIs or architectures, as read. Never translated into a platform.
    public var architectures: [String]
    /// What APEX read about the executable's target platform, where the
    /// evidence allows it. Nil is the common and honest answer.
    public var executablePlatform: String?
    public var observations: [String]
    public var limitations: [String]

    public init(
        kind: ArtifactKind,
        path: String,
        byteCount: Int? = nil,
        digest: ArtifactDigest,
        identity: ApplicationIdentity? = nil,
        archive: ArchiveInventory? = nil,
        embeddedFrameworks: [String] = [],
        extensions: [String] = [],
        architectures: [String] = [],
        executablePlatform: String? = nil,
        observations: [String] = [],
        limitations: [String] = []
    ) {
        self.kind = kind
        self.path = path
        self.byteCount = byteCount
        self.digest = digest
        self.identity = identity
        self.archive = archive
        self.embeddedFrameworks = embeddedFrameworks
        self.extensions = extensions
        self.architectures = architectures
        self.executablePlatform = executablePlatform
        self.observations = observations
        self.limitations = limitations
    }
}

/// An exception the owner has signed off, in writing, with an end date.
///
/// A waiver never turns a failed check into a passing one. It records that a
/// named person accepted a named failure until a named date, and the check
/// stays failed in every report. What a waiver changes is the gate's exit
/// status, and only for the requirement it names.
public struct Waiver: Codable, Sendable, Equatable {
    /// The requirement this waives. One requirement, never a wildcard.
    public var requirement: String
    /// Why, in the owner's words.
    public var rationale: String
    /// Who accepted it. A name or a team, so the report can say who to ask.
    public var approvedBy: String
    /// After this instant the waiver does not apply and the requirement fails.
    public var expiresAt: Date
    /// The release stages it applies to. Empty means the stage it is declared
    /// under, which is how a development waiver is kept out of production.
    public var stages: [ReleaseStage]

    public init(
        requirement: String,
        rationale: String,
        approvedBy: String,
        expiresAt: Date,
        stages: [ReleaseStage] = []
    ) {
        self.requirement = requirement
        self.rationale = rationale
        self.approvedBy = approvedBy
        self.expiresAt = expiresAt
        self.stages = stages
    }

    public func applies(at instant: Date, stage: ReleaseStage) -> Bool {
        guard instant < expiresAt else { return false }
        return stages.isEmpty || stages.contains(stage)
    }
}

/// A release candidate, as a document.
///
/// Versioned additively, like every other APEX schema
/// ([ADR 0009](Documentation/decisions/0009-additive-schema-versioning.md)):
/// every field added after version 1 is optional, so an older document decodes.
public struct ReleaseCandidate: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/release-candidate.json"

    public var schemaVersion: Int
    public var apexVersion: String
    public var generatedAt: Date
    /// What this candidate is called. A version string, a build number, a tag.
    public var candidateID: String
    public var stage: ReleaseStage
    public var platform: CertificationPlatform
    public var application: ApplicationIdentity
    public var source: SourceRevisionEvidence
    public var build: BuildEvidence?
    public var tests: [CertificationTestEvidence]
    public var artifacts: [ArtifactEvidence]
    public var signature: SignatureEvidence?
    public var runtimeComposition: RuntimeCompositionEvidence?
    /// Paths to the evidence documents the other APEX engines produced, so the
    /// gate can say which file it read rather than restating its contents.
    public var referencedEvidence: [String: String]
    public var waivers: [Waiver]
    public var notes: [String]

    public init(
        schemaVersion: Int = ReleaseCandidate.currentSchemaVersion,
        apexVersion: String = Apex.version,
        generatedAt: Date,
        candidateID: String,
        stage: ReleaseStage,
        platform: CertificationPlatform,
        application: ApplicationIdentity,
        source: SourceRevisionEvidence = SourceRevisionEvidence(),
        build: BuildEvidence? = nil,
        tests: [CertificationTestEvidence] = [],
        artifacts: [ArtifactEvidence] = [],
        signature: SignatureEvidence? = nil,
        runtimeComposition: RuntimeCompositionEvidence? = nil,
        referencedEvidence: [String: String] = [:],
        waivers: [Waiver] = [],
        notes: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.generatedAt = generatedAt
        self.candidateID = candidateID
        self.stage = stage
        self.platform = platform
        self.application = application
        self.source = source
        self.build = build
        self.tests = tests
        self.artifacts = artifacts
        self.signature = signature
        self.runtimeComposition = runtimeComposition
        self.referencedEvidence = referencedEvidence
        self.waivers = waivers
        self.notes = notes
    }

    public static func decode(from data: Data) throws -> ReleaseCandidate {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(
                reason: "the release candidate is not valid APEX JSON (expected an object with schemaVersion)"
            )
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        do {
            return try ApexJSON.decoder().decode(ReleaseCandidate.self, from: data)
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(
                reason: "the release candidate is malformed: \(DecodingDiagnostic.describe(error))"
            )
        }
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }

    public static func load(projectRoot: URL, relativePath: String = ReleaseCandidate.defaultRelativePath) throws -> ReleaseCandidate? {
        let url = projectRoot.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ApexError.unreadable(path: url.path, reason: error.localizedDescription)
        }
        return try decode(from: data)
    }

    /// The artifact a gate should judge: the one artifact, or the one whose
    /// digest matches what the build says it produced.
    public var primaryArtifact: ArtifactEvidence? {
        if let produced = build?.producedArtifactDigest,
           let matching = artifacts.first(where: { $0.digest.computed == produced }) {
            return matching
        }
        return artifacts.first
    }
}
