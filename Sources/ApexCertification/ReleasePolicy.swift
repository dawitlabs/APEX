import ApexCore
import Foundation

/// How far along the release this evidence is meant to carry.
///
/// Four stages, because the evidence a developer needs to keep working is not
/// the evidence a production release needs, and collapsing them is how a
/// development pass gets mistaken for a certification. A stage is declared in
/// the policy and named in every report: `apex certify gate --stage
/// development` passing says nothing whatsoever about production.
public enum ReleaseStage: String, Codable, Sendable, CaseIterable, Comparable {
    /// A developer's own loop. Usually: it compiles and the unit tests ran.
    case development
    /// A build going to a small group of testers: TestFlight internal, an
    /// internal Play track.
    case internalTesting = "internal_testing"
    /// A candidate for release, with the evidence a release needs, before the
    /// decision to ship it.
    case releaseCandidate = "release_candidate"
    /// The build that goes to the public.
    case production

    /// Declaration order, which is also the order of increasing evidence. It
    /// does **not** mean a production policy automatically includes a
    /// development one: each stage states its own requirements, because a
    /// stage that inherits silently is a stage nobody can read.
    public var rank: Int {
        switch self {
        case .development: return 0
        case .internalTesting: return 1
        case .releaseCandidate: return 2
        case .production: return 3
        }
    }

    public static func < (lhs: ReleaseStage, rhs: ReleaseStage) -> Bool { lhs.rank < rhs.rank }

    public static func parse(_ raw: String) throws -> ReleaseStage {
        let normalized = raw.lowercased().replacingOccurrences(of: "-", with: "_")
        guard let value = ReleaseStage(rawValue: normalized) else {
            throw ApexError.invalidArgument(
                "unknown release stage '\(raw)'. Available: \(allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return value
    }

    /// The sentence a report prints so a passing gate cannot be read as more
    /// than it is.
    public var assuranceStatement: String {
        switch self {
        case .development:
            return "A development gate establishes that a developer's own loop is intact. It is not a release decision and says nothing about any later stage."
        case .internalTesting:
            return "An internal-testing gate establishes the evidence a build going to named testers needs. It is not a production certification."
        case .releaseCandidate:
            return "A release-candidate gate establishes the evidence this policy requires before the decision to ship. The decision is still a person's."
        case .production:
            return "A production gate establishes that every requirement this policy declares mandatory for production was met by evidence APEX could read. It is not approval by Apple or Google, and APEX grants no approval of any kind."
        }
    }
}

/// What a policy can require. Each case is a distinct question with a distinct
/// kind of evidence behind it.
///
/// APEX ships no default set. There is no "recommended production policy" and
/// no preset per application type, for the same reason there is no capability
/// profile: what a product must prove before it ships is the product owner's
/// to state, and a default would be APEX deciding it for them.
public enum ReleaseRequirementID: String, Codable, Sendable, CaseIterable {
    /// The native build ran and succeeded.
    case nativeCompilation = "native_compilation"
    /// Native tests ran and the executed count is positive. Zero never
    /// satisfies this, and an unknown count never satisfies it either.
    case nativeTestsExecuted = "native_tests_executed"
    /// No test in the evidence reports a failure.
    case noFailedTests = "no_failed_tests"
    /// Tests ran on a physical device rather than a simulator or emulator.
    case physicalDeviceTesting = "physical_device_testing"
    /// Named Sentinel rules reported no findings.
    case securityRules = "security_rules"
    /// Named design checks passed.
    case designChecks = "design_checks"
    /// The performance budget report passed.
    case performanceBudgets = "performance_budgets"
    /// Accessibility evidence exists and passed.
    case accessibilityEvidence = "accessibility_evidence"
    /// Native capability evidence exists for the named capabilities.
    case nativeIntegrationEvidence = "native_integration_evidence"
    /// The artifact's SHA-256 was recomputed and matches the expected one.
    case artifactDigestVerified = "artifact_digest_verified"
    /// The artifact's identifier is the expected one.
    case applicationIdentifier = "application_identifier"
    /// The artifact's marketing version is the expected one.
    case applicationVersion = "application_version"
    /// The artifact's signature was cryptographically verified.
    case signatureVerified = "signature_verified"
    /// Named entitlements or permissions are present, and no others.
    case declaredPermissions = "declared_permissions"
    /// The artifact's runtime composition is the expected one.
    case runtimeComposition = "runtime_composition"
    /// The artifact that was inspected is the artifact the build produced.
    case artifactCorrespondence = "artifact_correspondence"
    /// The evidence's revision is the candidate's revision, and the tree was
    /// clean.
    case sourceCorrespondence = "source_correspondence"
    /// Every waiver in force is unexpired and names an approver.
    case waiversReviewed = "waivers_reviewed"

    /// What `expectedValue` means for this requirement, where it means
    /// anything. A policy declaring one without a value is refused at load.
    public var needsExpectedValue: Bool {
        switch self {
        case .applicationIdentifier, .applicationVersion, .runtimeComposition,
             .artifactDigestVerified:
            return true
        default:
            return false
        }
    }

    /// Requirements satisfied by a report the caller names on the command
    /// line rather than by a field of the candidate.
    ///
    /// These are the ones evidence substitution reaches: the gate runs none of
    /// the engines behind them, so the only thing standing between a release
    /// and somebody else's clean report is the identity comparison. The
    /// evidence-identity and trust declarations apply to exactly this set, and
    /// declaring them anywhere else is refused at load rather than ignored.
    public var readsExternalReport: Bool {
        switch self {
        case .securityRules, .designChecks, .performanceBudgets,
             .accessibilityEvidence, .nativeIntegrationEvidence:
            return true
        default:
            return false
        }
    }

    /// Requirements whose evidence only a native toolchain can produce. On a
    /// host with no such toolchain these are `unsupported`, which fails a
    /// mandatory gate: that is the whole point of the outcome.
    public var needsNativeToolchain: Bool {
        switch self {
        case .nativeCompilation, .nativeTestsExecuted, .noFailedTests,
             .physicalDeviceTesting, .signatureVerified:
            return true
        default:
            return false
        }
    }

    public static func parse(_ raw: String) throws -> ReleaseRequirementID {
        let normalized = raw.lowercased().replacingOccurrences(of: "-", with: "_")
        guard let value = ReleaseRequirementID(rawValue: normalized) else {
            throw ApexError.invalidArgument(
                "unknown release requirement '\(raw)'. Available: \(allCases.map(\.rawValue).sorted().joined(separator: ", "))"
            )
        }
        return value
    }
}

/// One requirement, as the owner declared it.
public struct ReleaseRequirement: Codable, Sendable, Equatable {
    public var requirement: ReleaseRequirementID
    /// A mandatory requirement whose evidence is missing fails the gate.
    /// An advisory one is reported and does not.
    public var mandatory: Bool
    /// Why the product needs it. Required for a mandatory requirement: a gate
    /// nobody can explain is a gate nobody maintains.
    public var rationale: String?
    /// The identifier, version, digest or composition expected, where the
    /// requirement takes one.
    public var expectedValue: String?
    /// Named rules, checks, capabilities or permissions, where the requirement
    /// takes a list.
    public var values: [String]
    /// Imported evidence does not satisfy this requirement: it must have been
    /// executed locally and recorded by APEX.
    public var requireLocalExecution: Bool
    /// Evidence older than this fails, so a build from last month cannot carry
    /// a release today. Nil means age is not checked, which is stated in the
    /// report rather than implied.
    public var maximumEvidenceAgeHours: Int?
    /// Identity fields that must **match** for this requirement's external
    /// evidence, over and above the two that always bind.
    ///
    /// `project` and `payload` need no declaration: evidence about another
    /// project, or whose bytes are not the bytes the candidate declared, is
    /// refused at every stage because no stage has a legitimate reading of it.
    /// The rest are opt-in because a dirty tree and a changed revision are
    /// ordinary during development, and a gate that refused them would be
    /// worked around rather than used. Declare `source_revision` and `inputs`
    /// for a release stage; declare `policy` where the rules the producer
    /// evaluated are part of the claim.
    public var requiredEvidenceIdentity: [EvidenceIdentityField]
    /// The weakest trust level this requirement's evidence may carry.
    ///
    /// Nil is not "any": a mandatory requirement defaults to
    /// ``EvidenceTrust/imported``, which is the level a reader can establish
    /// only by finding the evidence's identity corresponds. An advisory
    /// requirement defaults to no floor and reports what it found.
    /// `authenticated` is declarable and nothing here will satisfy it, which
    /// is a refusal rather than a pass.
    public var minimumEvidenceTrust: EvidenceTrust?

    public init(
        requirement: ReleaseRequirementID,
        mandatory: Bool = true,
        rationale: String? = nil,
        expectedValue: String? = nil,
        values: [String] = [],
        requireLocalExecution: Bool = false,
        maximumEvidenceAgeHours: Int? = nil,
        requiredEvidenceIdentity: [EvidenceIdentityField] = [],
        minimumEvidenceTrust: EvidenceTrust? = nil
    ) {
        self.requirement = requirement
        self.mandatory = mandatory
        self.rationale = rationale
        self.expectedValue = expectedValue
        self.values = values
        self.requireLocalExecution = requireLocalExecution
        self.maximumEvidenceAgeHours = maximumEvidenceAgeHours
        self.requiredEvidenceIdentity = requiredEvidenceIdentity
        self.minimumEvidenceTrust = minimumEvidenceTrust
    }

    /// The trust floor actually in force: the declared one, or `imported` for
    /// a mandatory requirement that declares none. A mandatory gate enforcing
    /// no trust level at all is how a report nothing had checked came to
    /// satisfy one.
    public var effectiveMinimumTrust: EvidenceTrust? {
        if let minimumEvidenceTrust { return minimumEvidenceTrust }
        return mandatory ? .imported : nil
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requirement = try container.decode(ReleaseRequirementID.self, forKey: .requirement)
        mandatory = try container.decodeIfPresent(Bool.self, forKey: .mandatory) ?? true
        rationale = try container.decodeIfPresent(String.self, forKey: .rationale)
        expectedValue = try container.decodeIfPresent(String.self, forKey: .expectedValue)
        values = try container.decodeIfPresent([String].self, forKey: .values) ?? []
        requireLocalExecution = try container.decodeIfPresent(Bool.self, forKey: .requireLocalExecution) ?? false
        maximumEvidenceAgeHours = try container.decodeIfPresent(Int.self, forKey: .maximumEvidenceAgeHours)
        requiredEvidenceIdentity = try container.decodeIfPresent([EvidenceIdentityField].self, forKey: .requiredEvidenceIdentity) ?? []
        minimumEvidenceTrust = try container.decodeIfPresent(EvidenceTrust.self, forKey: .minimumEvidenceTrust)
    }
}

/// One stage's requirements and the exceptions in force for it.
public struct StagePolicy: Codable, Sendable, Equatable {
    public var requirements: [ReleaseRequirement]
    public var waivers: [Waiver]

    public init(requirements: [ReleaseRequirement] = [], waivers: [Waiver] = []) {
        self.requirements = requirements
        self.waivers = waivers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requirements = try container.decodeIfPresent([ReleaseRequirement].self, forKey: .requirements) ?? []
        waivers = try container.decodeIfPresent([Waiver].self, forKey: .waivers) ?? []
    }
}

/// `.apex/release.json`: what each stage requires before a build may carry it.
///
/// A separate document from `.apex/config.json`, for the reason every other
/// APEX policy document is separate: it is owned by whoever owns the release,
/// and a project that does not release anything should not carry an empty
/// section for it.
public struct ReleasePolicy: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/release.json"

    public var schemaVersion: Int
    /// Keyed by ``ReleaseStage`` raw value. A stage with no entry has no
    /// policy, and gating it is a usage error rather than a pass.
    public var stages: [String: StagePolicy]

    public init(schemaVersion: Int = ReleasePolicy.currentSchemaVersion, stages: [String: StagePolicy] = [:]) {
        self.schemaVersion = schemaVersion
        self.stages = stages
    }

    public func policy(for stage: ReleaseStage) -> StagePolicy? { stages[stage.rawValue] }

    public func validated() throws -> ReleasePolicy {
        for (name, stage) in stages {
            guard ReleaseStage(rawValue: name) != nil else {
                throw ApexError.configurationInvalid(
                    reason: "\(Self.defaultRelativePath): '\(name)' is not a release stage. Available: \(ReleaseStage.allCases.map(\.rawValue).joined(separator: ", "))"
                )
            }
            var seen: Set<ReleaseRequirementID> = []
            for requirement in stage.requirements {
                guard seen.insert(requirement.requirement).inserted else {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' declares '\(requirement.requirement.rawValue)' twice"
                    )
                }
                if requirement.mandatory, requirement.rationale?.isEmpty ?? true {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' requirement '\(requirement.requirement.rawValue)' is mandatory and needs a rationale. A gate nobody can explain is a gate nobody maintains"
                    )
                }
                if requirement.requirement.needsExpectedValue, requirement.expectedValue?.isEmpty ?? true {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' requirement '\(requirement.requirement.rawValue)' needs an expectedValue, because there is nothing to compare against without one"
                    )
                }
                if !requirement.requirement.readsExternalReport {
                    if !requirement.requiredEvidenceIdentity.isEmpty {
                        throw ApexError.configurationInvalid(
                            reason: "\(Self.defaultRelativePath): stage '\(name)' requirement '\(requirement.requirement.rawValue)' declares requiredEvidenceIdentity, which applies only to a requirement satisfied by a report the caller names. This one is judged from the candidate's own fields, so the declaration would have no effect"
                        )
                    }
                    if requirement.minimumEvidenceTrust != nil {
                        throw ApexError.configurationInvalid(
                            reason: "\(Self.defaultRelativePath): stage '\(name)' requirement '\(requirement.requirement.rawValue)' declares minimumEvidenceTrust, which applies only to a requirement satisfied by a report the caller names. Use requireLocalExecution for evidence carried in the candidate"
                        )
                    }
                }
                if requirement.requiredEvidenceIdentity.contains(where: { EvidenceIdentityField.alwaysBinding.contains($0) }) {
                    let named = requirement.requiredEvidenceIdentity
                        .filter { EvidenceIdentityField.alwaysBinding.contains($0) }
                        .map(\.rawValue).sorted().joined(separator: ", ")
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' requirement '\(requirement.requirement.rawValue)' declares \(named) in requiredEvidenceIdentity. \(named) binds at every stage and needs no declaration; listing it reads as though the others were optional by comparison"
                    )
                }
                if let hours = requirement.maximumEvidenceAgeHours, hours <= 0 {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' requirement '\(requirement.requirement.rawValue)' declares maximumEvidenceAgeHours \(hours), which would reject every piece of evidence"
                    )
                }
            }
            for waiver in stage.waivers {
                guard ReleaseRequirementID(rawValue: waiver.requirement) != nil else {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' waives '\(waiver.requirement)', which is not a release requirement"
                    )
                }
                if waiver.approvedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' waives '\(waiver.requirement)' with no approvedBy. An exception nobody signed is not an exception"
                    )
                }
                if waiver.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' waives '\(waiver.requirement)' with no rationale"
                    )
                }
                // A waiver for a requirement the stage does not declare does
                // nothing, which is worse than an error: whoever wrote it
                // believes an exception is in force.
                guard seen.contains(where: { $0.rawValue == waiver.requirement }) else {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' waives '\(waiver.requirement)', which it does not require. A waiver with nothing to waive reads as an exception that is in force and is not"
                    )
                }
                if !waiver.stages.contains(where: { $0.rawValue == name }) {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): stage '\(name)' declares a waiver for '\(waiver.requirement)' whose own stages are \(waiver.stages.map(\.rawValue).joined(separator: ", ")), so it never applies where it is declared"
                    )
                }
            }
        }
        return self
    }

    public static func decode(from data: Data) throws -> ReleasePolicy {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(
                reason: "\(defaultRelativePath) is not valid APEX JSON (expected an object with schemaVersion)"
            )
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        let policy: ReleasePolicy
        do {
            policy = try ApexJSON.decoder().decode(ReleasePolicy.self, from: data)
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(
                reason: "\(defaultRelativePath) is malformed: \(DecodingDiagnostic.describe(error))"
            )
        }
        return try policy.validated()
    }

    public func encoded() throws -> Data { try ApexJSON.encoder().encode(self) }

    public static func load(
        projectRoot: URL,
        relativePath: String = ReleasePolicy.defaultRelativePath
    ) throws -> ReleasePolicy? {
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
}
