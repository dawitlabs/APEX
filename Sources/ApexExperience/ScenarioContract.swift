import ApexCore
import Foundation

/// Who owns an operation's result when a newer one starts.
///
/// There is no default: a great many operations are legitimately concurrent,
/// and silently applying latest-intent to all of them would report correct code
/// as broken. A contract states which semantics the operation actually has.
public enum OwnershipPolicy: String, Codable, Sendable, CaseIterable {
    /// Only the newest generation may write state. An older generation
    /// completing afterwards is a stale completion.
    case latestIntent = "latest_intent"
    /// Several may run and complete in any order, and all of them may write.
    case concurrent
    /// The owner has not said, so APEX evaluates no ownership invariant and
    /// reports that it did not.
    case unspecified
}

/// Matches an operation or resource id. Either exact, or a prefix written with
/// one trailing `*`. No regular expressions: a policy a reader cannot
/// evaluate by eye is a policy nobody audits.
public struct IdentityPattern: Codable, Sendable, Equatable {
    public var pattern: String

    public init(_ pattern: String) { self.pattern = pattern }

    public init(from decoder: Decoder) throws {
        pattern = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(pattern)
    }

    public func matches(_ candidate: String) -> Bool {
        guard pattern.hasSuffix("*") else { return pattern == candidate }
        let prefix = String(pattern.dropLast())
        return candidate.hasPrefix(prefix)
    }

    public func validated() throws -> IdentityPattern {
        guard !pattern.isEmpty else {
            throw ApexError.configurationInvalid(reason: "an identity pattern cannot be empty")
        }
        let starCount = pattern.filter { $0 == "*" }.count
        guard starCount == 0 || (starCount == 1 && pattern.hasSuffix("*")) else {
            throw ApexError.configurationInvalid(
                reason: "identity pattern '\(pattern)': a '*' is allowed only as the last character"
            )
        }
        return self
    }
}

/// What the owner declares about one family of operations.
public struct OperationContract: Codable, Sendable, Equatable {
    public var operations: IdentityPattern
    public var ownership: OwnershipPolicy
    /// Every started operation must reach a terminal event inside the scenario.
    public var requireTerminalEvent: Bool
    /// Some pipelines legitimately deliver a result after a cancellation and
    /// discard it themselves. Off by default: a completion after cancellation
    /// is the defect this exists to find.
    public var allowCompletionAfterCancellation: Bool
    /// More than one completion for one operation id.
    public var allowDuplicateCompletion: Bool
    /// How this family of operations may be retried. Declares nothing by
    /// default, and a policy that declares nothing is evaluated against
    /// nothing.
    public var retry: RetryPolicy
    /// Whether the deadlines the events carry are enforced.
    public var deadline: DeadlinePolicy

    public init(
        operations: IdentityPattern,
        ownership: OwnershipPolicy = .unspecified,
        requireTerminalEvent: Bool = false,
        allowCompletionAfterCancellation: Bool = false,
        allowDuplicateCompletion: Bool = false,
        retry: RetryPolicy = RetryPolicy(),
        deadline: DeadlinePolicy = DeadlinePolicy()
    ) {
        self.operations = operations
        self.ownership = ownership
        self.requireTerminalEvent = requireTerminalEvent
        self.allowCompletionAfterCancellation = allowCompletionAfterCancellation
        self.allowDuplicateCompletion = allowDuplicateCompletion
        self.retry = retry
        self.deadline = deadline
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        operations = try container.decode(IdentityPattern.self, forKey: .operations)
        ownership = try container.decodeIfPresent(OwnershipPolicy.self, forKey: .ownership) ?? .unspecified
        requireTerminalEvent = try container.decodeIfPresent(Bool.self, forKey: .requireTerminalEvent) ?? false
        allowCompletionAfterCancellation = try container.decodeIfPresent(
            Bool.self, forKey: .allowCompletionAfterCancellation
        ) ?? false
        allowDuplicateCompletion = try container.decodeIfPresent(Bool.self, forKey: .allowDuplicateCompletion) ?? false
        retry = try container.decodeIfPresent(RetryPolicy.self, forKey: .retry) ?? RetryPolicy()
        deadline = try container.decodeIfPresent(DeadlinePolicy.self, forKey: .deadline) ?? DeadlinePolicy()
    }
}

/// What the owner declares about one family of resources.
public struct ResourceContract: Codable, Sendable, Equatable {
    public var resources: IdentityPattern
    /// At most one holder at a time. Audio mixing, several decoders and shared
    /// read-only caches are all legitimate, so this is opt-in.
    public var exclusive: Bool
    /// Acquired inside the scenario means released inside the scenario.
    public var requireReleaseWithinScenario: Bool
    /// The scope the resource is partitioned by. When `account` or `session`,
    /// a holder changing without a transfer event is a violation.
    public var ownerScope: ResourceOwnerScope?

    public init(
        resources: IdentityPattern,
        exclusive: Bool = false,
        requireReleaseWithinScenario: Bool = false,
        ownerScope: ResourceOwnerScope? = nil
    ) {
        self.resources = resources
        self.exclusive = exclusive
        self.requireReleaseWithinScenario = requireReleaseWithinScenario
        self.ownerScope = ownerScope
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        resources = try container.decode(IdentityPattern.self, forKey: .resources)
        exclusive = try container.decodeIfPresent(Bool.self, forKey: .exclusive) ?? false
        requireReleaseWithinScenario = try container.decodeIfPresent(
            Bool.self, forKey: .requireReleaseWithinScenario
        ) ?? false
        ownerScope = try container.decodeIfPresent(ResourceOwnerScope.self, forKey: .ownerScope)
    }
}

/// Image policies, which are policies about the application's own numbers and
/// never about process memory.
public struct ImagePolicy: Codable, Sendable, Equatable {
    /// Decoded width times height. Pixels, not bytes.
    public var maximumDecodedPixels: Int?
    /// What the cache may charge one admitted entry, in the bytes the producer
    /// reports. This is a cache accounting limit; it is not a memory limit and
    /// APEX never describes it as one.
    public var maximumAdmittedCacheCostBytes: Int?
    /// A decode larger than the requested size in both dimensions is wasted
    /// work the producer could have avoided.
    public var forbidDecodeAboveRequestedSize: Bool

    public init(
        maximumDecodedPixels: Int? = nil,
        maximumAdmittedCacheCostBytes: Int? = nil,
        forbidDecodeAboveRequestedSize: Bool = false
    ) {
        self.maximumDecodedPixels = maximumDecodedPixels
        self.maximumAdmittedCacheCostBytes = maximumAdmittedCacheCostBytes
        self.forbidDecodeAboveRequestedSize = forbidDecodeAboveRequestedSize
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        maximumDecodedPixels = try container.decodeIfPresent(Int.self, forKey: .maximumDecodedPixels)
        maximumAdmittedCacheCostBytes = try container.decodeIfPresent(
            Int.self, forKey: .maximumAdmittedCacheCostBytes
        )
        forbidDecodeAboveRequestedSize = try container.decodeIfPresent(
            Bool.self, forKey: .forbidDecodeAboveRequestedSize
        ) ?? false
    }

    public var isConfigured: Bool {
        maximumDecodedPixels != nil || maximumAdmittedCacheCostBytes != nil || forbidDecodeAboveRequestedSize
    }
}

/// Feedback policies. All about declared, observable behaviour: an emitted
/// event is the application's claim that it asked for feedback, and APEX never
/// treats it as proof that an actuator moved.
public struct HapticPolicy: Codable, Sendable, Equatable {
    /// More than one emission inside one interaction.
    public var forbidDuplicatePerInteraction: Bool
    /// An emission after the interaction it belongs to was cancelled.
    public var forbidAfterCancellation: Bool
    /// An emission where the producer recorded that the user has feedback off.
    public var forbidAgainstUserPreference: Bool

    public init(
        forbidDuplicatePerInteraction: Bool = false,
        forbidAfterCancellation: Bool = false,
        forbidAgainstUserPreference: Bool = false
    ) {
        self.forbidDuplicatePerInteraction = forbidDuplicatePerInteraction
        self.forbidAfterCancellation = forbidAfterCancellation
        self.forbidAgainstUserPreference = forbidAgainstUserPreference
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        forbidDuplicatePerInteraction = try container.decodeIfPresent(
            Bool.self, forKey: .forbidDuplicatePerInteraction
        ) ?? false
        forbidAfterCancellation = try container.decodeIfPresent(Bool.self, forKey: .forbidAfterCancellation) ?? false
        forbidAgainstUserPreference = try container.decodeIfPresent(
            Bool.self, forKey: .forbidAgainstUserPreference
        ) ?? false
    }

    public var isConfigured: Bool {
        forbidDuplicatePerInteraction || forbidAfterCancellation || forbidAgainstUserPreference
    }
}

/// Motion policies.
public struct MotionPolicy: Codable, Sendable, Equatable {
    /// When the scenario's environment records reduced motion as on, every
    /// animation must be accompanied by an `accessibility.alternative` event
    /// for the same interaction.
    public var requireReducedMotionAlternative: Bool
    /// An animation that started must reach a terminal event.
    public var requireTerminalEvent: Bool

    public init(requireReducedMotionAlternative: Bool = false, requireTerminalEvent: Bool = false) {
        self.requireReducedMotionAlternative = requireReducedMotionAlternative
        self.requireTerminalEvent = requireTerminalEvent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requireReducedMotionAlternative = try container.decodeIfPresent(
            Bool.self, forKey: .requireReducedMotionAlternative
        ) ?? false
        requireTerminalEvent = try container.decodeIfPresent(Bool.self, forKey: .requireTerminalEvent) ?? false
    }

    public var isConfigured: Bool { requireReducedMotionAlternative || requireTerminalEvent }
}

/// Playback policies.
public struct PlaybackPolicy: Codable, Sendable, Equatable {
    /// At most one playback session may be started at a time.
    public var exclusivePlayback: Bool
    /// A readiness callback for a generation older than the newest requested
    /// playback must not start playback.
    public var forbidStaleReadiness: Bool
    /// When visibility changes to hidden or backgrounded, the session's
    /// resources must be released inside the scenario.
    public var requireReleaseWhenHidden: Bool

    public init(
        exclusivePlayback: Bool = false,
        forbidStaleReadiness: Bool = false,
        requireReleaseWhenHidden: Bool = false
    ) {
        self.exclusivePlayback = exclusivePlayback
        self.forbidStaleReadiness = forbidStaleReadiness
        self.requireReleaseWhenHidden = requireReleaseWhenHidden
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exclusivePlayback = try container.decodeIfPresent(Bool.self, forKey: .exclusivePlayback) ?? false
        forbidStaleReadiness = try container.decodeIfPresent(Bool.self, forKey: .forbidStaleReadiness) ?? false
        requireReleaseWhenHidden = try container.decodeIfPresent(Bool.self, forKey: .requireReleaseWhenHidden) ?? false
    }

    public var isConfigured: Bool { exclusivePlayback || forbidStaleReadiness || requireReleaseWhenHidden }
}

/// One contract: what the owner says must hold for a named set of scenarios.
///
/// Every invariant is opt-in. A contract that declares nothing produces no
/// verdict, and the verifier says so rather than reporting a pass.
public struct ScenarioContract: Codable, Sendable, Equatable {
    public var id: String
    public var description: String
    /// Scenario ids this contract judges. A pattern, so a family of scenarios
    /// can share one contract.
    public var scenarios: [IdentityPattern]
    /// Every interaction that started must commit or be cancelled.
    public var requireInteractionTerminalEvent: Bool
    public var operations: [OperationContract]
    public var resources: [ResourceContract]
    /// Durable records this contract judges. Separate from `resources`, which
    /// is about exclusive holding and ownership transfer inside a session: a
    /// record outlives the scenario that wrote it, which is the whole reason
    /// an interrupted write matters.
    public var records: [PersistenceContract]
    public var haptics: HapticPolicy
    public var motion: MotionPolicy
    public var images: ImagePolicy
    public var playback: PlaybackPolicy
    public var authorization: AuthorizationPolicy
    /// What this scenario's requests, caches, streams and queues must do.
    /// Scenario-scoped like `images` and `playback`; a request's retry,
    /// backoff and deadline live on its operation contract, because in this
    /// format a request is an operation.
    public var network: NetworkPolicy
    /// The weakest provenance the producer may claim. A synthetic trace against
    /// a contract requiring `recorded` is reported as insufficient evidence,
    /// not as a pass.
    public var requiredDeclaredProvenance: TraceProvenance?
    /// Metric ids every matching scenario must yield. A scenario missing one is
    /// partially measured, and a budget on that metric cannot be satisfied.
    public var requiredMetrics: [String]

    public init(
        id: String,
        description: String,
        scenarios: [IdentityPattern],
        requireInteractionTerminalEvent: Bool = false,
        operations: [OperationContract] = [],
        resources: [ResourceContract] = [],
        records: [PersistenceContract] = [],
        haptics: HapticPolicy = HapticPolicy(),
        motion: MotionPolicy = MotionPolicy(),
        images: ImagePolicy = ImagePolicy(),
        playback: PlaybackPolicy = PlaybackPolicy(),
        authorization: AuthorizationPolicy = AuthorizationPolicy(),
        network: NetworkPolicy = NetworkPolicy(),
        requiredDeclaredProvenance: TraceProvenance? = nil,
        requiredMetrics: [String] = []
    ) {
        self.id = id
        self.description = description
        self.scenarios = scenarios
        self.requireInteractionTerminalEvent = requireInteractionTerminalEvent
        self.operations = operations
        self.resources = resources
        self.records = records
        self.haptics = haptics
        self.motion = motion
        self.images = images
        self.playback = playback
        self.authorization = authorization
        self.network = network
        self.requiredDeclaredProvenance = requiredDeclaredProvenance
        self.requiredMetrics = requiredMetrics
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        description = try container.decode(String.self, forKey: .description)
        scenarios = try container.decode([IdentityPattern].self, forKey: .scenarios)
        requireInteractionTerminalEvent = try container.decodeIfPresent(
            Bool.self, forKey: .requireInteractionTerminalEvent
        ) ?? false
        operations = try container.decodeIfPresent([OperationContract].self, forKey: .operations) ?? []
        resources = try container.decodeIfPresent([ResourceContract].self, forKey: .resources) ?? []
        records = try container.decodeIfPresent([PersistenceContract].self, forKey: .records) ?? []
        haptics = try container.decodeIfPresent(HapticPolicy.self, forKey: .haptics) ?? HapticPolicy()
        motion = try container.decodeIfPresent(MotionPolicy.self, forKey: .motion) ?? MotionPolicy()
        images = try container.decodeIfPresent(ImagePolicy.self, forKey: .images) ?? ImagePolicy()
        playback = try container.decodeIfPresent(PlaybackPolicy.self, forKey: .playback) ?? PlaybackPolicy()
        authorization = try container.decodeIfPresent(
            AuthorizationPolicy.self, forKey: .authorization
        ) ?? AuthorizationPolicy()
        network = try container.decodeIfPresent(NetworkPolicy.self, forKey: .network) ?? NetworkPolicy()
        requiredDeclaredProvenance = try container.decodeIfPresent(
            TraceProvenance.self, forKey: .requiredDeclaredProvenance
        )
        requiredMetrics = try container.decodeIfPresent([String].self, forKey: .requiredMetrics) ?? []
    }

    public func applies(to scenarioID: String) -> Bool {
        scenarios.contains { $0.matches(scenarioID) }
    }

    /// A contract that asserts nothing. Reported rather than treated as a pass:
    /// an empty contract would make every scenario compliant.
    public var declaresNoInvariant: Bool {
        !requireInteractionTerminalEvent
            && operations.allSatisfy {
                $0.ownership == .unspecified && !$0.requireTerminalEvent
                    && !$0.retry.isConfigured && !$0.deadline.isConfigured
            }
            && resources.allSatisfy { !$0.exclusive && !$0.requireReleaseWithinScenario && $0.ownerScope == nil }
            && records.allSatisfy { !$0.isConfigured }
            && !haptics.isConfigured
            && !motion.isConfigured
            && !images.isConfigured
            && !playback.isConfigured
            && !authorization.isConfigured
            && !network.isConfigured
            && requiredDeclaredProvenance == nil
            && requiredMetrics.isEmpty
    }

    public func validated() throws -> ScenarioContract {
        guard !id.isEmpty else {
            throw ApexError.configurationInvalid(reason: "a scenario contract needs an id")
        }
        guard !description.isEmpty else {
            throw ApexError.configurationInvalid(reason: "scenario contract '\(id)' needs a description")
        }
        guard !scenarios.isEmpty else {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(id)' matches no scenario, so it could never be evaluated"
            )
        }
        var validated = self
        validated.scenarios = try scenarios.map { try $0.validated() }
        validated.operations = try operations.map { contract in
            var copy = contract
            copy.operations = try contract.operations.validated()
            copy.retry = try contract.retry.validated(contractID: id)
            return copy
        }
        validated.records = try records.map { contract in
            var copy = contract
            copy.records = try contract.records.validated()
            return copy
        }
        validated.resources = try resources.map { contract in
            var copy = contract
            copy.resources = try contract.resources.validated()
            return copy
        }
        validated.network = try network.validated(contractID: id)
        for metric in requiredMetrics where ExperienceMetricCatalogue.descriptor(metric) == nil {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(id)': '\(metric)' is not an interaction metric. Run 'apex experience contracts --metrics' for the catalogue"
            )
        }
        if let value = images.maximumDecodedPixels, value <= 0 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(id)': maximumDecodedPixels must be positive"
            )
        }
        if let value = images.maximumAdmittedCacheCostBytes, value <= 0 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(id)': maximumAdmittedCacheCostBytes must be positive"
            )
        }
        return validated
    }

    public func operationContract(for operationID: String) -> OperationContract? {
        operations.first { $0.operations.matches(operationID) }
    }

    /// The first contract whose pattern matches, so a specific pattern
    /// declared before a wildcard wins. The same rule as the operation and
    /// resource lookups.
    public func recordContract(for recordID: String) -> PersistenceContract? {
        records.first { $0.records.matches(recordID) }
    }

    public func resourceContract(for resourceID: String) -> ResourceContract? {
        resources.first { $0.resources.matches(resourceID) }
    }
}

/// What an authorization must satisfy before the application acts on it.
///
/// This is the one lifecycle predicate the earlier rounds could not express.
/// An operation contract says what may complete; this says what the
/// application was allowed to do at all, which is what a notification routing
/// to another account's data, a deep link reaching a protected screen without
/// a session, a health read after consent was withdrawn and an inference over
/// an input the user never consented to all have in common.
///
/// Every clause is off by default, for the same reason every other policy is:
/// absence of a finding is not a pass, and a contract that asserts nothing is
/// reported as asserting nothing.
public struct AuthorizationPolicy: Codable, Sendable, Equatable {
    /// An `authorization.used` for a scope with no earlier
    /// `authorization.granted` in the scenario.
    public var requireGrantBeforeUse: Bool
    /// A use after the scope was revoked.
    public var forbidUseAfterRevocation: Bool
    /// A use whose `resourceOwner` is not the owner the grant named. This is
    /// the account-isolation clause: it finds one account's authorization being
    /// spent on another account's behalf.
    public var requireGrantOwnerMatch: Bool

    public init(
        requireGrantBeforeUse: Bool = false,
        forbidUseAfterRevocation: Bool = false,
        requireGrantOwnerMatch: Bool = false
    ) {
        self.requireGrantBeforeUse = requireGrantBeforeUse
        self.forbidUseAfterRevocation = forbidUseAfterRevocation
        self.requireGrantOwnerMatch = requireGrantOwnerMatch
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requireGrantBeforeUse = try container.decodeIfPresent(
            Bool.self, forKey: .requireGrantBeforeUse
        ) ?? false
        forbidUseAfterRevocation = try container.decodeIfPresent(
            Bool.self, forKey: .forbidUseAfterRevocation
        ) ?? false
        requireGrantOwnerMatch = try container.decodeIfPresent(
            Bool.self, forKey: .requireGrantOwnerMatch
        ) ?? false
    }

    public var isConfigured: Bool {
        requireGrantBeforeUse || forbidUseAfterRevocation || requireGrantOwnerMatch
    }

    /// What a satisfied authorization policy does not establish. Stated on the
    /// policy rather than only in prose, because this is the clause most likely
    /// to be read as more than it is.
    public static let limitations = [
        "Evaluated over events the application emitted about its own authorization state. The operating system's actual grant is a separate thing APEX never reads, and an application that believes it is authorized when it is not emits a satisfying trace.",
        "A grant in the trace is not consent in the legal sense, and nothing here establishes that a user was asked, understood, or could withdraw.",
        "A trace reporting that an input stayed on the device is not independent proof that nothing was transmitted. Only an observer outside the application can establish that.",
    ]
}

/// `.apex/experience.json`: the contracts, the accessibility declarations, the
/// import bounds, and the traces the audit rule reads.
public struct ExperienceSuite: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/experience.json"

    public var schemaVersion: Int
    public var limits: TraceLimits
    public var contracts: [ScenarioContract]
    public var accessibility: AccessibilityPolicy
    /// Project-relative trace paths `apex audit` reads. Nothing outside the
    /// project root, and each one is read through the bounded reader.
    public var traces: [String]

    public init(
        schemaVersion: Int = ExperienceSuite.currentSchemaVersion,
        limits: TraceLimits = .default,
        contracts: [ScenarioContract] = [],
        accessibility: AccessibilityPolicy = AccessibilityPolicy(),
        traces: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.limits = limits
        self.contracts = contracts
        self.accessibility = accessibility
        self.traces = traces
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        limits = try container.decodeIfPresent(TraceLimits.self, forKey: .limits) ?? .default
        contracts = try container.decodeIfPresent([ScenarioContract].self, forKey: .contracts) ?? []
        accessibility = try container.decodeIfPresent(
            AccessibilityPolicy.self, forKey: .accessibility
        ) ?? AccessibilityPolicy()
        traces = try container.decodeIfPresent([String].self, forKey: .traces) ?? []
    }

    public func contract(id: String) -> ScenarioContract? {
        contracts.first { $0.id == id }
    }

    /// The contract that judges a scenario: the one the scenario names, or the
    /// first declared contract whose pattern matches it.
    public func contract(forScenario scenarioID: String, declared: String?) -> ScenarioContract? {
        if let declared { return contract(id: declared) }
        return contracts.first { $0.applies(to: scenarioID) }
    }

    public func validated() throws -> ExperienceSuite {
        guard Self.supportedSchemaVersions.contains(schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        var seen: Set<String> = []
        for contract in contracts where !seen.insert(contract.id).inserted {
            throw ApexError.configurationInvalid(reason: "two scenario contracts share the id '\(contract.id)'")
        }
        for path in traces {
            guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
                throw ApexError.configurationInvalid(
                    reason: "experience trace path '\(path)' must be relative to the project root and must not contain '..'"
                )
            }
        }
        var validated = self
        validated.limits = try limits.validated()
        validated.contracts = try contracts.map { try $0.validated() }
        validated.accessibility = try accessibility.validated()
        return validated
    }

    public static func decode(from data: Data) throws -> ExperienceSuite {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "\(defaultRelativePath) is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        let suite: ExperienceSuite
        do {
            suite = try ApexJSON.decoder().decode(ExperienceSuite.self, from: data)
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(
                reason: "\(defaultRelativePath) is malformed: \(DecodingDiagnostic.describe(error))"
            )
        }
        return try suite.validated()
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }

    public static func load(
        projectRoot: URL,
        relativePath: String = ExperienceSuite.defaultRelativePath
    ) throws -> ExperienceSuite? {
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
