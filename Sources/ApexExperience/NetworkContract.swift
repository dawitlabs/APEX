import ApexCore
import Foundation

// What an owner declares about the network behaviour of one scenario.
//
// APEX ships no networking number. Not a timeout, not a retry ceiling, not a
// backoff curve, not a heartbeat interval, not a redirect limit, not a queue
// bound and not a freshness lifetime — for the same reason it ships no
// touch-target minimum and no frame budget. The right figure depends on what
// the request costs, what the user is waiting for and what the dependency can
// take, and a figure APEX invented would be quoted as though it had been
// derived. Every field below is nil or false until the owner states it, and an
// invariant nobody declared is never evaluated, which is not a pass.

/// What the owner declares about HTTP method and status semantics.
public struct HTTPSemanticsPolicy: Codable, Sendable, Equatable {
    /// Every attempt at a method whose effect may be applied twice — `POST`
    /// and `PATCH` — must carry an idempotency key.
    ///
    /// Narrower than ``RetryPolicy/requireIdempotencyKey``, which asks it of
    /// every attempt of an operation whatever the method. A feed refresh is a
    /// `GET` and needs no key; the payment beside it does, and a product that
    /// declares the broad form on everything ends up turning it off.
    public var requireIdempotencyKeyForUnsafeMethods: Bool
    /// Status classes an attempt may be retried after. A retry following any
    /// other class is a violation: repeating a request the server answered
    /// `400` sends the same wrong request again.
    ///
    /// Empty means the owner has not said, and no retry is judged against the
    /// status — reported rather than read as "anything goes".
    /// `HTTPStatusClass.mayAnswerDifferentlyUnretried` is advisory and never
    /// decides this, because a `409` is retryable on a collaborative document
    /// and not on a payment.
    public var retryableStatuses: [HTTPStatusClass]
    /// Every request must carry a correlation identifier, so one user's report
    /// can be joined to the server's own record of it.
    public var requireCorrelationID: Bool
    /// Methods this scenario is allowed to send at all. A mobile client that
    /// suddenly sends `DELETE` from a feed screen is worth a verdict.
    ///
    /// Empty means the owner has not restricted it.
    public var allowedMethods: [HTTPMethod]

    public init(
        requireIdempotencyKeyForUnsafeMethods: Bool = false,
        retryableStatuses: [HTTPStatusClass] = [],
        requireCorrelationID: Bool = false,
        allowedMethods: [HTTPMethod] = []
    ) {
        self.requireIdempotencyKeyForUnsafeMethods = requireIdempotencyKeyForUnsafeMethods
        self.retryableStatuses = retryableStatuses
        self.requireCorrelationID = requireCorrelationID
        self.allowedMethods = allowedMethods
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            requireIdempotencyKeyForUnsafeMethods: try container.decodeIfPresent(
                Bool.self, forKey: .requireIdempotencyKeyForUnsafeMethods) ?? false,
            retryableStatuses: try container.decodeIfPresent([HTTPStatusClass].self, forKey: .retryableStatuses) ?? [],
            requireCorrelationID: try container.decodeIfPresent(Bool.self, forKey: .requireCorrelationID) ?? false,
            allowedMethods: try container.decodeIfPresent([HTTPMethod].self, forKey: .allowedMethods) ?? []
        )
    }

    public var isConfigured: Bool {
        requireIdempotencyKeyForUnsafeMethods || !retryableStatuses.isEmpty
            || requireCorrelationID || !allowedMethods.isEmpty
    }
}

/// What the owner declares about the time one logical operation may spend
/// across every attempt, and about cancellation.
///
/// Separate from ``DeadlinePolicy``, which is about an instant a single
/// operation's events declare. A timeout budget is about the whole sequence:
/// an operation can honour a per-attempt deadline five times over and still
/// have kept the user waiting for a minute.
public struct TimeoutBudgetPolicy: Codable, Sendable, Equatable {
    /// From the first `request.sent` to the operation's terminal event, across
    /// every attempt and every backoff between them.
    public var totalBudgetNanoseconds: Int64?
    /// After `operation.cancelled`, no further `request.sent` for the same
    /// operation. A cancellation that does not reach the transport is a
    /// cancellation the user watched fail.
    ///
    /// This is the invariant that catches cancellation during backoff: the
    /// sleep returns, the retry fires, and nothing consulted the cancelled
    /// flag.
    public var requireCancellationPropagation: Bool
    /// After `operation.cancelled`, no `response.received` either. Weaker
    /// evidence than a sent request — a response already in flight can
    /// legitimately arrive — so it is a separate opt-in rather than part of
    /// the one above.
    public var forbidResponseAfterCancellation: Bool

    public init(
        totalBudgetNanoseconds: Int64? = nil,
        requireCancellationPropagation: Bool = false,
        forbidResponseAfterCancellation: Bool = false
    ) {
        self.totalBudgetNanoseconds = totalBudgetNanoseconds
        self.requireCancellationPropagation = requireCancellationPropagation
        self.forbidResponseAfterCancellation = forbidResponseAfterCancellation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            totalBudgetNanoseconds: try container.decodeIfPresent(Int64.self, forKey: .totalBudgetNanoseconds),
            requireCancellationPropagation: try container.decodeIfPresent(
                Bool.self, forKey: .requireCancellationPropagation) ?? false,
            forbidResponseAfterCancellation: try container.decodeIfPresent(
                Bool.self, forKey: .forbidResponseAfterCancellation) ?? false
        )
    }

    public var isConfigured: Bool {
        totalBudgetNanoseconds != nil || requireCancellationPropagation || forbidResponseAfterCancellation
    }

    public func validated(contractID: String) throws -> TimeoutBudgetPolicy {
        if let budget = totalBudgetNanoseconds, budget < 1 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': totalBudgetNanoseconds is \(budget). A budget of zero would refuse every operation"
            )
        }
        return self
    }
}

/// What the owner declares about how much traffic one logical operation, or
/// one failing destination, may generate.
///
/// Retry amplification is the failure mode where every client's retry policy
/// is individually reasonable and the dependency receives several times the
/// traffic it was already failing to serve. It is decidable from a trace
/// because `request.sent` and `operation.started` are separate events.
public struct RetryAmplificationPolicy: Codable, Sendable, Equatable {
    /// Requests actually sent for one logical operation. A retry ceiling of
    /// three attempts and a redirect chain of five is nine requests, and this
    /// is the figure a dependency feels.
    public var maximumRequestsPerOperation: Int?
    /// After this many consecutive recorded failures without an intervening
    /// success, the client must record `circuit.opened`.
    ///
    /// APEX supplies no number, and it checks only that the client stopped —
    /// not that a circuit breaker exists in the code, which it does not read.
    public var circuitBreakerAfterConsecutiveFailures: Int?
    /// While a circuit is open, no `request.sent`. A breaker that opens and
    /// keeps sending is a log line.
    public var forbidRequestsWhileCircuitOpen: Bool

    public init(
        maximumRequestsPerOperation: Int? = nil,
        circuitBreakerAfterConsecutiveFailures: Int? = nil,
        forbidRequestsWhileCircuitOpen: Bool = false
    ) {
        self.maximumRequestsPerOperation = maximumRequestsPerOperation
        self.circuitBreakerAfterConsecutiveFailures = circuitBreakerAfterConsecutiveFailures
        self.forbidRequestsWhileCircuitOpen = forbidRequestsWhileCircuitOpen
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maximumRequestsPerOperation: try container.decodeIfPresent(
                Int.self, forKey: .maximumRequestsPerOperation),
            circuitBreakerAfterConsecutiveFailures: try container.decodeIfPresent(
                Int.self, forKey: .circuitBreakerAfterConsecutiveFailures),
            forbidRequestsWhileCircuitOpen: try container.decodeIfPresent(
                Bool.self, forKey: .forbidRequestsWhileCircuitOpen) ?? false
        )
    }

    public var isConfigured: Bool {
        maximumRequestsPerOperation != nil || circuitBreakerAfterConsecutiveFailures != nil
            || forbidRequestsWhileCircuitOpen
    }

    public func validated(contractID: String) throws -> RetryAmplificationPolicy {
        if let maximum = maximumRequestsPerOperation, maximum < 1 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': maximumRequestsPerOperation is \(maximum). One request is the first try, so a maximum below it would refuse every operation"
            )
        }
        if let threshold = circuitBreakerAfterConsecutiveFailures, threshold < 1 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': circuitBreakerAfterConsecutiveFailures is \(threshold). A threshold below one would demand the circuit be open before anything failed"
            )
        }
        return self
    }
}

/// What the owner declares about the response cache.
///
/// The invariant that matters most here is ``ownerScope``: a cache keyed
/// without the account is how one user is served another user's data, and it
/// is invisible in every test run by one user.
public struct NetworkCachePolicy: Codable, Sendable, Equatable {
    /// An entry served past its freshness lifetime is a violation.
    ///
    /// Opt-in because serving stale on purpose is a feature — offline reads
    /// and stale-while-revalidate both do it — and a product that has chosen
    /// that should not be told it has a defect.
    public var forbidStaleBeyondFreshnessLifetime: Bool
    /// A stale entry that was served must be followed by a revalidation of the
    /// same key: a `cache.revalidated`, or a conditional `request.sent`.
    /// Stale-while-revalidate without the revalidate is a cache that never
    /// updates.
    public var requireRevalidationAfterStaleServe: Bool
    /// The scope cache entries are partitioned by. When `account` or
    /// `session`, one cache key observed under two owners with no transfer
    /// between them is a violation, and it is the highest-severity verdict in
    /// this policy.
    public var ownerScope: ResourceOwnerScope?
    /// Two concurrent attempts for one cache key must be coalesced: the second
    /// carries `coalesced: true` rather than sending its own request.
    public var requireCoalescing: Bool

    public init(
        forbidStaleBeyondFreshnessLifetime: Bool = false,
        requireRevalidationAfterStaleServe: Bool = false,
        ownerScope: ResourceOwnerScope? = nil,
        requireCoalescing: Bool = false
    ) {
        self.forbidStaleBeyondFreshnessLifetime = forbidStaleBeyondFreshnessLifetime
        self.requireRevalidationAfterStaleServe = requireRevalidationAfterStaleServe
        self.ownerScope = ownerScope
        self.requireCoalescing = requireCoalescing
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            forbidStaleBeyondFreshnessLifetime: try container.decodeIfPresent(
                Bool.self, forKey: .forbidStaleBeyondFreshnessLifetime) ?? false,
            requireRevalidationAfterStaleServe: try container.decodeIfPresent(
                Bool.self, forKey: .requireRevalidationAfterStaleServe) ?? false,
            ownerScope: try container.decodeIfPresent(ResourceOwnerScope.self, forKey: .ownerScope),
            requireCoalescing: try container.decodeIfPresent(Bool.self, forKey: .requireCoalescing) ?? false
        )
    }

    public var isConfigured: Bool {
        forbidStaleBeyondFreshnessLifetime || requireRevalidationAfterStaleServe
            || ownerScope != nil || requireCoalescing
    }
}

/// What the owner declares about a long-lived stream: a WebSocket, a
/// server-sent event source, a subscription.
public struct StreamPolicy: Codable, Sendable, Equatable {
    /// An open stream must record a heartbeat at least this often. The gap
    /// APEX measures is between consecutive recorded events on the stream, so
    /// a product whose heartbeat is implicit in its message traffic declares
    /// the interval it actually expects rather than the protocol's.
    public var maximumHeartbeatIntervalNanoseconds: Int64?
    /// Successive gaps between an interruption and the reconnection after it
    /// must not shrink. The weakest honest form of "reconnection backs off",
    /// and the one that catches a reconnection loop hammering a server that
    /// has just failed.
    public var requireNonDecreasingReconnectBackoff: Bool
    /// How much a reconnection gap may shrink before the invariant above is
    /// violated, for a schedule with jitter.
    public var reconnectBackoffToleranceNanoseconds: Int64?
    /// A reconnection must be followed by `stream.resumed`. A stream that
    /// reconnects and starts from the beginning replays everything, and one
    /// that reconnects and starts from now loses whatever arrived in between.
    public var requireResumptionAfterReconnect: Bool
    /// Offsets delivered on one stream must not go backwards. The duplicate
    /// and out-of-order delivery invariant.
    public var requireMonotonicOffsets: Bool
    /// A stream that opened must record a close or an interruption inside the
    /// scenario, so a silence is never read as a healthy connection.
    public var requireTerminalEvent: Bool

    public init(
        maximumHeartbeatIntervalNanoseconds: Int64? = nil,
        requireNonDecreasingReconnectBackoff: Bool = false,
        reconnectBackoffToleranceNanoseconds: Int64? = nil,
        requireResumptionAfterReconnect: Bool = false,
        requireMonotonicOffsets: Bool = false,
        requireTerminalEvent: Bool = false
    ) {
        self.maximumHeartbeatIntervalNanoseconds = maximumHeartbeatIntervalNanoseconds
        self.requireNonDecreasingReconnectBackoff = requireNonDecreasingReconnectBackoff
        self.reconnectBackoffToleranceNanoseconds = reconnectBackoffToleranceNanoseconds
        self.requireResumptionAfterReconnect = requireResumptionAfterReconnect
        self.requireMonotonicOffsets = requireMonotonicOffsets
        self.requireTerminalEvent = requireTerminalEvent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maximumHeartbeatIntervalNanoseconds: try container.decodeIfPresent(
                Int64.self, forKey: .maximumHeartbeatIntervalNanoseconds),
            requireNonDecreasingReconnectBackoff: try container.decodeIfPresent(
                Bool.self, forKey: .requireNonDecreasingReconnectBackoff) ?? false,
            reconnectBackoffToleranceNanoseconds: try container.decodeIfPresent(
                Int64.self, forKey: .reconnectBackoffToleranceNanoseconds),
            requireResumptionAfterReconnect: try container.decodeIfPresent(
                Bool.self, forKey: .requireResumptionAfterReconnect) ?? false,
            requireMonotonicOffsets: try container.decodeIfPresent(
                Bool.self, forKey: .requireMonotonicOffsets) ?? false,
            requireTerminalEvent: try container.decodeIfPresent(Bool.self, forKey: .requireTerminalEvent) ?? false
        )
    }

    public var isConfigured: Bool {
        maximumHeartbeatIntervalNanoseconds != nil || requireNonDecreasingReconnectBackoff
            || requireResumptionAfterReconnect || requireMonotonicOffsets || requireTerminalEvent
    }

    public func validated(contractID: String) throws -> StreamPolicy {
        if let interval = maximumHeartbeatIntervalNanoseconds, interval < 1 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': maximumHeartbeatIntervalNanoseconds is \(interval). An interval of zero would demand a heartbeat at every instant"
            )
        }
        if let tolerance = reconnectBackoffToleranceNanoseconds, tolerance < 0 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': reconnectBackoffToleranceNanoseconds cannot be negative"
            )
        }
        if reconnectBackoffToleranceNanoseconds != nil, !requireNonDecreasingReconnectBackoff {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': reconnectBackoffToleranceNanoseconds is declared without requireNonDecreasingReconnectBackoff, so nothing would ever consult it"
            )
        }
        return self
    }
}

/// What the owner declares about work queued while offline.
public struct OfflineQueuePolicy: Codable, Sendable, Equatable {
    /// An enqueue recorded at or beyond the capacity the events themselves
    /// declare must be accompanied by a drop. An unbounded queue on a device
    /// is a memory leak with a sync feature attached, and a queue that
    /// silently discards is lost work.
    ///
    /// APEX supplies no capacity: it reads `queueCapacity` from the events,
    /// and reports `inconclusive` where there is none.
    public var requireBoundedQueue: Bool
    /// Every `queue.dropped` must carry a `queueDropReason`. Work that
    /// disappeared for no recorded reason cannot be explained to the user
    /// whose work it was.
    public var requireDropReason: Bool
    /// No entry may be dropped at all. For a queue whose contents are the
    /// user's own unsynchronised work.
    public var forbidDrop: Bool

    public init(
        requireBoundedQueue: Bool = false,
        requireDropReason: Bool = false,
        forbidDrop: Bool = false
    ) {
        self.requireBoundedQueue = requireBoundedQueue
        self.requireDropReason = requireDropReason
        self.forbidDrop = forbidDrop
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            requireBoundedQueue: try container.decodeIfPresent(Bool.self, forKey: .requireBoundedQueue) ?? false,
            requireDropReason: try container.decodeIfPresent(Bool.self, forKey: .requireDropReason) ?? false,
            forbidDrop: try container.decodeIfPresent(Bool.self, forKey: .forbidDrop) ?? false
        )
    }

    public var isConfigured: Bool { requireBoundedQueue || requireDropReason || forbidDrop }
}

/// What the owner declares about transport security and redirect handling.
///
/// This judges events, not source text. The static counterpart already ships
/// and is not duplicated here: `apple.ats-arbitrary-loads`,
/// `android.cleartext-traffic` and `android.network-security-cleartext` read
/// the platform configuration that permits cleartext, and
/// `supply.credential-in-url` reads a credential committed into one. What a
/// trace adds is the request that actually went out.
public struct TransportSecurityPolicy: Codable, Sendable, Equatable {
    /// No request may be recorded on a cleartext transport.
    ///
    /// An event that records neither `transportSecurity` nor a scheme is
    /// `inconclusive`, never compliant: a producer that omits the field has
    /// established nothing about the connection.
    public var forbidCleartext: Bool
    /// A redirect may not carry the client's credential to another origin.
    /// The highest-severity verdict here: a credential handed to a host the
    /// user never authenticated to is a credential disclosed.
    public var forbidCredentialForwardingAcrossOrigin: Bool
    /// A redirect may not move from an encrypted scheme to a plaintext one.
    public var forbidSchemeDowngradeOnRedirect: Bool
    /// Redirects followed for one attempt. A chain nobody bounded is a
    /// request amplifier and, with a cooperating server, a loop.
    public var maximumRedirects: Int?

    public init(
        forbidCleartext: Bool = false,
        forbidCredentialForwardingAcrossOrigin: Bool = false,
        forbidSchemeDowngradeOnRedirect: Bool = false,
        maximumRedirects: Int? = nil
    ) {
        self.forbidCleartext = forbidCleartext
        self.forbidCredentialForwardingAcrossOrigin = forbidCredentialForwardingAcrossOrigin
        self.forbidSchemeDowngradeOnRedirect = forbidSchemeDowngradeOnRedirect
        self.maximumRedirects = maximumRedirects
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            forbidCleartext: try container.decodeIfPresent(Bool.self, forKey: .forbidCleartext) ?? false,
            forbidCredentialForwardingAcrossOrigin: try container.decodeIfPresent(
                Bool.self, forKey: .forbidCredentialForwardingAcrossOrigin) ?? false,
            forbidSchemeDowngradeOnRedirect: try container.decodeIfPresent(
                Bool.self, forKey: .forbidSchemeDowngradeOnRedirect) ?? false,
            maximumRedirects: try container.decodeIfPresent(Int.self, forKey: .maximumRedirects)
        )
    }

    public var isConfigured: Bool {
        forbidCleartext || forbidCredentialForwardingAcrossOrigin
            || forbidSchemeDowngradeOnRedirect || maximumRedirects != nil
    }

    public func validated(contractID: String) throws -> TransportSecurityPolicy {
        if let maximum = maximumRedirects, maximum < 0 {
            throw ApexError.configurationInvalid(
                reason: "scenario contract '\(contractID)': maximumRedirects is \(maximum). Zero means follow none, and a negative number means nothing"
            )
        }
        return self
    }
}

/// Everything a contract declares about one scenario's network behaviour.
///
/// Scenario-scoped and a single value, exactly like ``ImagePolicy`` and
/// ``PlaybackPolicy``, rather than an array keyed by endpoint. Per-request
/// nuance that genuinely differs by endpoint belongs on the operation
/// contract, whose retry and deadline policies already apply to a request:
/// in this format a request **is** an operation, which is what lets every
/// round-10 reliability invariant judge one without a second vocabulary.
public struct NetworkPolicy: Codable, Sendable, Equatable {
    public var http: HTTPSemanticsPolicy
    public var timeouts: TimeoutBudgetPolicy
    public var amplification: RetryAmplificationPolicy
    public var cache: NetworkCachePolicy
    public var streams: StreamPolicy
    public var queue: OfflineQueuePolicy
    public var security: TransportSecurityPolicy

    public init(
        http: HTTPSemanticsPolicy = HTTPSemanticsPolicy(),
        timeouts: TimeoutBudgetPolicy = TimeoutBudgetPolicy(),
        amplification: RetryAmplificationPolicy = RetryAmplificationPolicy(),
        cache: NetworkCachePolicy = NetworkCachePolicy(),
        streams: StreamPolicy = StreamPolicy(),
        queue: OfflineQueuePolicy = OfflineQueuePolicy(),
        security: TransportSecurityPolicy = TransportSecurityPolicy()
    ) {
        self.http = http
        self.timeouts = timeouts
        self.amplification = amplification
        self.cache = cache
        self.streams = streams
        self.queue = queue
        self.security = security
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            http: try container.decodeIfPresent(HTTPSemanticsPolicy.self, forKey: .http) ?? HTTPSemanticsPolicy(),
            timeouts: try container.decodeIfPresent(TimeoutBudgetPolicy.self, forKey: .timeouts) ?? TimeoutBudgetPolicy(),
            amplification: try container.decodeIfPresent(
                RetryAmplificationPolicy.self, forKey: .amplification) ?? RetryAmplificationPolicy(),
            cache: try container.decodeIfPresent(NetworkCachePolicy.self, forKey: .cache) ?? NetworkCachePolicy(),
            streams: try container.decodeIfPresent(StreamPolicy.self, forKey: .streams) ?? StreamPolicy(),
            queue: try container.decodeIfPresent(OfflineQueuePolicy.self, forKey: .queue) ?? OfflineQueuePolicy(),
            security: try container.decodeIfPresent(
                TransportSecurityPolicy.self, forKey: .security) ?? TransportSecurityPolicy()
        )
    }

    public var isConfigured: Bool {
        http.isConfigured || timeouts.isConfigured || amplification.isConfigured
            || cache.isConfigured || streams.isConfigured || queue.isConfigured || security.isConfigured
    }

    public func validated(contractID: String) throws -> NetworkPolicy {
        var copy = self
        copy.timeouts = try timeouts.validated(contractID: contractID)
        copy.amplification = try amplification.validated(contractID: contractID)
        copy.streams = try streams.validated(contractID: contractID)
        copy.security = try security.validated(contractID: contractID)
        return copy
    }
}
