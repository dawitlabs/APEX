import ApexCore
import Foundation

/// What the owner declares about retrying a family of operations.
///
/// ## APEX ships no retry count and no backoff curve
///
/// There is no default maximum, no default base delay, no jitter factor and no
/// recommended deadline, for the same reason there is no touch-target minimum
/// and no frame budget: the right number depends on what the operation costs,
/// what the user is waiting for and what the dependency can take, and a number
/// APEX invented would be quoted as though it had been derived. Everything
/// here is nil or false until the owner states it.
///
/// ## What it judges, and what it cannot
///
/// A declared policy against the events a producer recorded. It does not read
/// the retry code, so it cannot establish that the code implements the policy
/// — only that the attempts actually recorded are consistent with it. An
/// operation that silently gave up emits nothing, which is precisely why
/// ``maximumAttempts`` is checked together with a terminal event rather than
/// on its own.
public struct RetryPolicy: Codable, Sendable, Equatable {
    /// Attempts above this are a violation. The attempt number is read from
    /// the events rather than counted from repetitions, because a trace
    /// truncated by a byte budget has fewer repetitions than the producer
    /// emitted.
    public var maximumAttempts: Int?
    /// Failure categories this operation may be retried after. A retry
    /// following any other category is a violation: retrying an
    /// `invalid_input` sends the same wrong input again, and retrying a
    /// `permission_denied` without the authorization having changed is a loop.
    ///
    /// Empty means the owner has not said, and no retry is judged against the
    /// category — stated in the report rather than read as "anything goes".
    public var retryableFailures: [FailureCategory]
    /// Successive gaps between a failure and the retry after it must not
    /// shrink. The weakest honest form of "there is a backoff": it holds for
    /// exponential, linear and jittered schedules alike, and APEX prescribes
    /// none of them.
    ///
    /// Jitter that subtracts can legitimately shrink one gap, which is what
    /// ``backoffToleranceNanoseconds`` is for.
    public var requireNonDecreasingBackoff: Bool
    /// How much a gap may shrink before `requireNonDecreasingBackoff` is
    /// violated. A schedule with full jitter declares its own jitter window
    /// here; one with none declares zero.
    public var backoffToleranceNanoseconds: Int64?
    /// Every retry must wait at least this long after the failure it follows.
    /// An immediate retry of a timeout is how one slow dependency becomes a
    /// thundering herd.
    public var minimumBackoffNanoseconds: Int64?
    /// Every attempt must carry an idempotency key, so a duplicate side
    /// effect can be recognised at all. Without one, two completions are two
    /// completions and nothing establishes whether the effect happened twice.
    public var requireIdempotencyKey: Bool
    /// Two completions sharing an idempotency key are a duplicate side
    /// effect. Distinct from `allowDuplicateCompletion`, which is about the
    /// operation's own lifecycle: a retried operation may legitimately
    /// complete twice at the transport layer and must still have applied its
    /// effect once.
    public var forbidDuplicateSideEffects: Bool

    public init(
        maximumAttempts: Int? = nil,
        retryableFailures: [FailureCategory] = [],
        requireNonDecreasingBackoff: Bool = false,
        backoffToleranceNanoseconds: Int64? = nil,
        minimumBackoffNanoseconds: Int64? = nil,
        requireIdempotencyKey: Bool = false,
        forbidDuplicateSideEffects: Bool = false
    ) {
        self.maximumAttempts = maximumAttempts
        self.retryableFailures = retryableFailures
        self.requireNonDecreasingBackoff = requireNonDecreasingBackoff
        self.backoffToleranceNanoseconds = backoffToleranceNanoseconds
        self.minimumBackoffNanoseconds = minimumBackoffNanoseconds
        self.requireIdempotencyKey = requireIdempotencyKey
        self.forbidDuplicateSideEffects = forbidDuplicateSideEffects
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maximumAttempts: try container.decodeIfPresent(Int.self, forKey: .maximumAttempts),
            retryableFailures: try container.decodeIfPresent([FailureCategory].self, forKey: .retryableFailures) ?? [],
            requireNonDecreasingBackoff: try container.decodeIfPresent(Bool.self, forKey: .requireNonDecreasingBackoff) ?? false,
            backoffToleranceNanoseconds: try container.decodeIfPresent(Int64.self, forKey: .backoffToleranceNanoseconds),
            minimumBackoffNanoseconds: try container.decodeIfPresent(Int64.self, forKey: .minimumBackoffNanoseconds),
            requireIdempotencyKey: try container.decodeIfPresent(Bool.self, forKey: .requireIdempotencyKey) ?? false,
            forbidDuplicateSideEffects: try container.decodeIfPresent(Bool.self, forKey: .forbidDuplicateSideEffects) ?? false
        )
    }

    public var isConfigured: Bool {
        maximumAttempts != nil || !retryableFailures.isEmpty || requireNonDecreasingBackoff
            || minimumBackoffNanoseconds != nil || requireIdempotencyKey || forbidDuplicateSideEffects
    }

    public func validated(contractID: String) throws -> RetryPolicy {
        if let attempts = maximumAttempts, attempts < 1 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': maximumAttempts is \(attempts). Attempts count from 1, so a maximum below it would refuse the first try"
            )
        }
        for value in [backoffToleranceNanoseconds, minimumBackoffNanoseconds].compactMap({ $0 }) where value < 0 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': a backoff figure cannot be negative"
            )
        }
        if requireNonDecreasingBackoff == false, backoffToleranceNanoseconds != nil {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': backoffToleranceNanoseconds is declared without requireNonDecreasingBackoff, so nothing would ever consult it"
            )
        }
        if forbidDuplicateSideEffects, !requireIdempotencyKey {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': forbidDuplicateSideEffects needs requireIdempotencyKey. Two completions with no key are not evidence of one side effect, so the invariant could never decide"
            )
        }
        return self
    }
}

/// What the owner declares about a family of durable records.
///
/// ## What a portable fixture can and cannot establish
///
/// These invariants are evaluated over events a producer recorded. They
/// establish that the application's own account of a write is internally
/// consistent: a write that began either committed or was reported
/// interrupted, an interruption was followed by a recovery, one record was
/// not committed twice, and a record was not written under one account and
/// read under another.
///
/// **They establish nothing about durability.** Whether the bytes survived
/// power loss depends on the filesystem, the journal mode, whether `fsync`
/// returned before the write was acknowledged and whether the device's write
/// cache honoured a barrier. APEX reads none of that, runs on no device, and
/// a `persistence.committed` event is the producer saying it believes the
/// write is durable
/// ([Documentation/reliability/limitations.md](Documentation/reliability/limitations.md)).
public struct PersistenceContract: Codable, Sendable, Equatable {
    public var records: IdentityPattern
    /// A write that began must reach `persistence.committed` or
    /// `persistence.interrupted` inside the scenario. Neither one is a
    /// silence, which is the state a reader would otherwise have to guess
    /// about.
    public var requireTerminalEvent: Bool
    /// An interrupted write must be followed by a `checkpoint.restored` or a
    /// later commit of the same record. An interruption nobody recovered from
    /// is lost work, and the trace is where that becomes visible.
    public var requireRecoveryAfterInterruption: Bool
    /// Two commits of one record id are a duplicate. Products that version
    /// records legitimately commit the same id repeatedly, which is why this
    /// is opt-in.
    public var forbidDuplicateCommits: Bool
    /// The scope records are partitioned by. When `account` or `session`, a
    /// record committed under one owner and committed again under another is
    /// a violation: that is one user's data reached under another's identity.
    public var ownerScope: ResourceOwnerScope?

    public init(
        records: IdentityPattern,
        requireTerminalEvent: Bool = false,
        requireRecoveryAfterInterruption: Bool = false,
        forbidDuplicateCommits: Bool = false,
        ownerScope: ResourceOwnerScope? = nil
    ) {
        self.records = records
        self.requireTerminalEvent = requireTerminalEvent
        self.requireRecoveryAfterInterruption = requireRecoveryAfterInterruption
        self.forbidDuplicateCommits = forbidDuplicateCommits
        self.ownerScope = ownerScope
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            records: try container.decode(IdentityPattern.self, forKey: .records),
            requireTerminalEvent: try container.decodeIfPresent(Bool.self, forKey: .requireTerminalEvent) ?? false,
            requireRecoveryAfterInterruption: try container.decodeIfPresent(Bool.self, forKey: .requireRecoveryAfterInterruption) ?? false,
            forbidDuplicateCommits: try container.decodeIfPresent(Bool.self, forKey: .forbidDuplicateCommits) ?? false,
            ownerScope: try container.decodeIfPresent(ResourceOwnerScope.self, forKey: .ownerScope)
        )
    }

    public var isConfigured: Bool {
        requireTerminalEvent || requireRecoveryAfterInterruption || forbidDuplicateCommits || ownerScope != nil
    }
}

/// Whether an operation must finish inside a deadline it declared.
///
/// Separate from ``RetryPolicy`` because the two answer different questions:
/// a deadline is about the whole operation's budget, a retry policy about how
/// the attempts inside it were spent. An operation can exhaust a sensible
/// retry policy without ever passing its deadline, and pass its deadline on
/// the first attempt.
public struct DeadlinePolicy: Codable, Sendable, Equatable {
    /// A terminal event after the deadline the events themselves declare is a
    /// violation. APEX supplies no deadline: it reads the one on the event,
    /// in that event's own clock domain, and reports `inconclusive` where
    /// there is none.
    public var enforceDeclaredDeadline: Bool
    /// An operation that ran past its deadline must record
    /// `operation.timed_out` rather than continuing to a completion. A product
    /// that honours its own deadline stops; one that completes 40 seconds late
    /// has a deadline nobody enforces.
    public var requireTimeoutEventPastDeadline: Bool

    public init(enforceDeclaredDeadline: Bool = false, requireTimeoutEventPastDeadline: Bool = false) {
        self.enforceDeclaredDeadline = enforceDeclaredDeadline
        self.requireTimeoutEventPastDeadline = requireTimeoutEventPastDeadline
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enforceDeclaredDeadline: try container.decodeIfPresent(Bool.self, forKey: .enforceDeclaredDeadline) ?? false,
            requireTimeoutEventPastDeadline: try container.decodeIfPresent(Bool.self, forKey: .requireTimeoutEventPastDeadline) ?? false
        )
    }

    public var isConfigured: Bool { enforceDeclaredDeadline || requireTimeoutEventPastDeadline }
}
