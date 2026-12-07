import ApexCore
import Foundation

/// Where a trace's events came from, and therefore what they can establish.
///
/// APEX never instruments a running application, so it never produces a
/// `recorded` trace itself. `recorded` is a claim a producer makes about its
/// own output; reading that claim out of a document does not authenticate it,
/// which is why a trace read from a file carries `imported` as its effective
/// provenance and keeps the claim separately.
public enum TraceProvenance: String, Codable, Sendable, CaseIterable {
    /// Emitted by instrumentation inside a running application.
    case recorded
    /// Read out of a document APEX did not produce.
    case imported
    /// Constructed by a generator, including `apex experience synthesize`.
    case synthetic
    /// Reconstructed from something that was not an event stream, such as a log.
    case inferred

    /// True only for events a running application emitted. Nothing else
    /// describes runtime behaviour, whatever else it describes correctly.
    public var describesRuntimeBehaviour: Bool { self == .recorded }

    /// Ordered weakest to strongest, so a contract can require a floor.
    public var strength: Int {
        switch self {
        case .synthetic: return 0
        case .inferred: return 1
        case .imported: return 2
        case .recorded: return 3
        }
    }
}

/// What a clock is, so two timestamps are never ordered without grounds.
public enum ClockKind: String, Codable, Sendable, CaseIterable {
    /// Never goes backwards and is unaffected by wall-clock adjustment, such as
    /// `CLOCK_MONOTONIC`, `mach_absolute_time` or `System.nanoTime`.
    case monotonic
    /// Monotonic and includes time the device was suspended, such as
    /// `CLOCK_BOOTTIME` or `SystemClock.elapsedRealtimeNanos`.
    case boottime
    /// Wall-clock. Can step forwards or backwards, so an interval taken from it
    /// is not a duration anybody should trust.
    case wallClock = "wall_clock"
    /// The producer did not say.
    case unspecified

    /// Only a clock that cannot step backwards supports a derived duration.
    public var supportsDurations: Bool {
        self == .monotonic || self == .boottime
    }
}

/// One clock a scenario's events are timestamped on.
///
/// A scenario may declare more than one: a media pipeline legitimately
/// timestamps on the player's own clock. Events on two different clocks are
/// never ordered against each other.
public struct ClockDeclaration: Codable, Sendable, Equatable {
    public var id: String
    public var kind: ClockKind
    /// What the producer says the epoch is, for a reader. APEX treats every
    /// timestamp as an offset in nanoseconds on this clock and nothing more.
    public var epochDescription: String?

    public init(id: String, kind: ClockKind, epochDescription: String? = nil) {
        self.id = id
        self.kind = kind
        self.epochDescription = epochDescription
    }
}

/// What part of the system an event is about, for filtering and for reports.
public enum EventCategory: String, Codable, Sendable, CaseIterable {
    case interaction
    case operation
    case resource
    case haptic
    case motion
    case image
    case playback
    case visibility
    case accessibility
    case authorization
    /// Retries, deadlines, timeouts and the persistence of a record. One
    /// category over eight event kinds rather than three: separate logging,
    /// recovery and storage vocabularies would be three things to keep in step
    /// for no gain.
    case reliability
    /// Requests, responses, redirects, connections, caches, streams and
    /// queues. Added in round 11; a reader of an older trace sees none of
    /// them, which is an absence of evidence rather than an absence of
    /// network activity.
    case network
}

/// The event vocabulary. Closed, versioned and exhaustive: an unknown value
/// fails the decode rather than being carried as an opaque string, because a
/// verifier cannot evaluate a contract over an event kind it does not know.
public enum InteractionEventKind: String, Codable, Sendable, CaseIterable {
    case interactionStarted = "interaction.started"
    case interactionUpdated = "interaction.updated"
    case interactionCommitted = "interaction.committed"
    case interactionCancelled = "interaction.cancelled"

    case operationStarted = "operation.started"
    case operationSuperseded = "operation.superseded"
    case operationCompleted = "operation.completed"
    case operationFailed = "operation.failed"
    case operationCancelled = "operation.cancelled"

    case resourceAcquired = "resource.acquired"
    case resourceReleased = "resource.released"
    case resourceTransferred = "resource.transferred"

    case hapticRequested = "haptic.requested"
    case hapticEmitted = "haptic.emitted"
    case hapticCancelled = "haptic.cancelled"

    case animationStarted = "animation.started"
    case animationInterrupted = "animation.interrupted"
    case animationCompleted = "animation.completed"
    case animationCancelled = "animation.cancelled"

    case imageRequested = "image.requested"
    case imageCacheHit = "image.cache.hit"
    case imageCacheMiss = "image.cache.miss"
    case imageCacheAdmitted = "image.cache.admitted"
    case imageCacheEvicted = "image.cache.evicted"
    case imageDecoded = "image.decoded"
    case imageDisplayReady = "image.display.ready"

    case playbackRequested = "playback.requested"
    case playbackItemPrepared = "playback.item.prepared"
    case playbackReady = "playback.ready"
    case playbackStarted = "playback.started"
    case playbackPaused = "playback.paused"
    case playbackResumed = "playback.resumed"
    case playbackStalled = "playback.stalled"
    case playbackBufferingStarted = "playback.buffering.started"
    case playbackBufferingEnded = "playback.buffering.ended"
    case playbackCompleted = "playback.completed"
    case playbackItemReplaced = "playback.item.replaced"

    case visibilityChanged = "visibility.changed"

    case accessibilityPreferenceObserved = "accessibility.preference"
    case accessibilityAlternativeOffered = "accessibility.alternative"
    case accessibilityFocusMoved = "accessibility.focus"

    case authorizationGranted = "authorization.granted"
    case authorizationRevoked = "authorization.revoked"
    case authorizationUsed = "authorization.used"

    /// The operation ran past a deadline the producer was holding it to.
    /// Terminal, and separate from `operation.failed` because the remedy
    /// differs: a timeout is a budget decision, a failure is an answer.
    case operationTimedOut = "operation.timed_out"
    /// A further attempt at the same operation begins. Carries `attempt`, so
    /// the number of tries is read rather than inferred from repetition.
    case operationRetried = "operation.retried"

    /// A durable write begins. Carries `recordID`.
    case persistenceBegan = "persistence.began"
    /// The write is durable as far as the producer can tell.
    case persistenceCommitted = "persistence.committed"
    /// The write stopped before committing: the process ended, the device lost
    /// power, the transaction rolled back. A record that was never committed
    /// is a record that is not there.
    case persistenceInterrupted = "persistence.interrupted"
    /// State was written down so work could resume after an interruption.
    case checkpointRecorded = "checkpoint.recorded"
    /// A checkpoint was read back and work resumed from it.
    case checkpointRestored = "checkpoint.restored"

    /// One request actually left the client. Distinct from
    /// `operation.started`, which is the logical operation: an operation with
    /// a retry policy emits one `operation.started` and several
    /// `request.sent`, and the distance between those two counts is the
    /// amplification nobody notices until a dependency is slow.
    case requestSent = "request.sent"
    /// A response was received for the attempt. Carries the status; an
    /// attempt that never reached a response emits no event of this kind
    /// rather than one with status zero.
    case responseReceived = "response.received"
    /// The client followed a redirect. The one event that can show a
    /// credential being handed to another origin.
    case redirectFollowed = "redirect.followed"
    /// A new connection was established, which is where the producer records
    /// what it believes protected it.
    case connectionEstablished = "connection.established"
    /// An existing connection was reused rather than established.
    case connectionReused = "connection.reused"
    /// A connection was closed, by either end.
    case connectionClosed = "connection.closed"

    /// The cache answered, inside its freshness lifetime.
    case cacheHit = "cache.hit"
    /// The cache had nothing for the key.
    case cacheMiss = "cache.miss"
    /// A conditional request was answered "unchanged", so the cached entry was
    /// reused without transferring the body again.
    case cacheRevalidated = "cache.revalidated"
    /// The cache answered past the entry's freshness lifetime. Legitimate when
    /// it is a deliberate offline or stale-while-revalidate policy, and a
    /// stale read when it is not, which is why a contract decides.
    case cacheStaleServed = "cache.stale.served"
    /// An entry was written into the cache.
    case cacheStored = "cache.stored"

    /// A long-lived stream — WebSocket, server-sent events, a gRPC stream —
    /// was opened. Carries `resourceID`, so the resource contracts already in
    /// the format govern its exclusivity and its ownership.
    case streamOpened = "stream.opened"
    /// A keep-alive was observed in either direction. The event a silent
    /// half-open connection does not produce.
    case streamHeartbeat = "stream.heartbeat"
    /// A message was delivered on the stream. Carries `streamOffset` where
    /// the producer has one, which is what makes ordering decidable.
    case streamMessage = "stream.message"
    /// The stream dropped without being closed by the application.
    case streamInterrupted = "stream.interrupted"
    /// A new connection for the same logical stream was established.
    case streamReconnected = "stream.reconnected"
    /// Delivery resumed from a position rather than from the beginning.
    case streamResumed = "stream.resumed"
    /// The application closed the stream.
    case streamClosed = "stream.closed"

    /// Work was queued because it could not be sent now.
    case queueEnqueued = "queue.enqueued"
    /// A queued entry left the queue without being sent. Work that
    /// disappeared, which is why the reason is read rather than assumed.
    case queueDropped = "queue.dropped"
    /// A queued entry was sent.
    case queueFlushed = "queue.flushed"

    /// The client stopped sending to a destination it judged to be failing.
    case circuitOpened = "circuit.opened"
    /// The client resumed sending to it.
    case circuitClosed = "circuit.closed"
    /// The client refused its own work rather than send it. Load shedding, as
    /// the client records it.
    case requestShed = "request.shed"

    public var category: EventCategory {
        switch self {
        case .interactionStarted, .interactionUpdated, .interactionCommitted, .interactionCancelled:
            return .interaction
        case .operationStarted, .operationSuperseded, .operationCompleted, .operationFailed, .operationCancelled:
            return .operation
        case .resourceAcquired, .resourceReleased, .resourceTransferred:
            return .resource
        case .hapticRequested, .hapticEmitted, .hapticCancelled:
            return .haptic
        case .animationStarted, .animationInterrupted, .animationCompleted, .animationCancelled:
            return .motion
        case .imageRequested, .imageCacheHit, .imageCacheMiss, .imageCacheAdmitted,
             .imageCacheEvicted, .imageDecoded, .imageDisplayReady:
            return .image
        case .playbackRequested, .playbackItemPrepared, .playbackReady, .playbackStarted,
             .playbackPaused, .playbackResumed, .playbackStalled, .playbackBufferingStarted,
             .playbackBufferingEnded, .playbackCompleted, .playbackItemReplaced:
            return .playback
        case .visibilityChanged:
            return .visibility
        case .accessibilityPreferenceObserved, .accessibilityAlternativeOffered, .accessibilityFocusMoved:
            return .accessibility
        case .authorizationGranted, .authorizationRevoked, .authorizationUsed:
            return .authorization
        case .operationTimedOut, .operationRetried, .persistenceBegan, .persistenceCommitted,
             .persistenceInterrupted, .checkpointRecorded, .checkpointRestored:
            return .reliability
        case .requestSent, .responseReceived, .redirectFollowed, .connectionEstablished,
             .connectionReused, .connectionClosed, .cacheHit, .cacheMiss, .cacheRevalidated,
             .cacheStaleServed, .cacheStored, .streamOpened, .streamHeartbeat, .streamMessage,
             .streamInterrupted, .streamReconnected, .streamResumed, .streamClosed,
             .queueEnqueued, .queueDropped, .queueFlushed, .circuitOpened, .circuitClosed,
             .requestShed:
            return .network
        }
    }

    /// Events that require a `NetworkAttributes` to mean anything.
    ///
    /// A `request.sent` with no method and no endpoint names no request, and a
    /// `response.received` with no status reports no response: the structural
    /// validator rejects both rather than letting an invariant decide over a
    /// blank. Which field each kind needs is decided by the validator, which
    /// names the omission in the producer's own vocabulary.
    public var requiresNetworkAttributes: Bool {
        switch category {
        case .network: return true
        case .interaction, .operation, .resource, .haptic, .motion, .image, .playback,
             .visibility, .accessibility, .authorization, .reliability:
            return false
        }
    }

    /// Terminal for the stream it names.
    public var isStreamTerminal: Bool {
        self == .streamClosed || self == .streamInterrupted
    }

    /// Events that require an `interactionID` to mean anything.
    public var requiresInteractionID: Bool {
        switch self {
        case .interactionStarted, .interactionUpdated, .interactionCommitted, .interactionCancelled:
            return true
        default:
            return false
        }
    }

    /// Events that require an `operationID`.
    public var requiresOperationID: Bool {
        switch self {
        case .operationStarted, .operationSuperseded, .operationCompleted, .operationFailed,
             .operationCancelled, .operationTimedOut, .operationRetried:
            return true
        default:
            return false
        }
    }

    /// Events that require an `authorizationScope`. A grant, a revocation or a
    /// use that does not say what it was for establishes nothing.
    public var requiresAuthorizationScope: Bool {
        switch self {
        case .authorizationGranted, .authorizationRevoked, .authorizationUsed:
            return true
        default:
            return false
        }
    }

    /// Events that require a `resourceID`.
    ///
    /// The stream kinds are here rather than under a network-specific code
    /// because the defect is identical: the event names no subject, so nothing
    /// establishes which stream or resource it belongs to.
    public var requiresResourceID: Bool {
        switch self {
        case .resourceAcquired, .resourceReleased, .resourceTransferred,
             .streamOpened, .streamHeartbeat, .streamMessage, .streamInterrupted,
             .streamReconnected, .streamResumed, .streamClosed:
            return true
        default:
            return false
        }
    }

    /// Terminal for the operation it names: after one of these the operation is
    /// finished, and a later active event for the same id is a defect.
    public var isOperationTerminal: Bool {
        switch self {
        case .operationCompleted, .operationFailed, .operationCancelled, .operationTimedOut:
            return true
        default:
            return false
        }
    }

    /// Events that require a `recordID`: a durable write nobody can name is a
    /// write nothing can be established about.
    public var requiresRecordID: Bool {
        switch self {
        case .persistenceBegan, .persistenceCommitted, .persistenceInterrupted:
            return true
        default:
            return false
        }
    }

    /// Terminal for the interaction it names.
    public var isInteractionTerminal: Bool {
        self == .interactionCommitted || self == .interactionCancelled
    }
}

/// What a semantic feedback event means to the application, not how strong it
/// felt. There is deliberately no intensity scale: two devices given the same
/// semantic produce different physical output, and no portable number
/// describes both.
public enum HapticSemantic: String, Codable, Sendable, CaseIterable {
    case selection
    case confirmation
    case success
    case warning
    case error
    case gestureThreshold = "gesture_threshold"
    /// Repeated feedback within one continuous interaction, such as a ratchet.
    case repeated
}

/// What a resource belongs to. The identifier itself is never written into a
/// portable report: see `ExperienceRedaction`.
public enum ResourceOwnerScope: String, Codable, Sendable, CaseIterable {
    case account
    case session
    case shared
    case temporary
}

public struct ResourceOwner: Codable, Sendable, Equatable {
    public var scope: ResourceOwnerScope
    /// The account or session identifier, as the producer wrote it. Treated as
    /// personal data: it is compared and hashed, never printed.
    public var identifier: String?

    public init(scope: ResourceOwnerScope, identifier: String? = nil) {
        self.scope = scope
        self.identifier = identifier
    }
}

public enum LifecyclePhase: String, Codable, Sendable, CaseIterable {
    case began
    case changed
    case ended
    case cancelled
    case failed
}

/// What kind of failure a producer is reporting.
///
/// A classification, not a severity and not a retry decision. Whether a
/// category may be retried is the owner's to declare in a ``RetryPolicy``,
/// because the same category is retryable in one product and not in another: a
/// `conflict` on a collaborative document is retryable after a merge, and a
/// `conflict` on a payment is not.
///
/// `unknown` exists so a producer that cannot classify a failure says so. It
/// is never inferred — not from an error message, not from an exit status, not
/// from a timeout's duration — and a contract that declares retryable
/// categories treats `unknown` as not among them unless it is listed.
public enum FailureCategory: String, Codable, Sendable, CaseIterable {
    /// A deadline the producer was holding the work to elapsed.
    case timeout
    /// Something the work depended on was not reachable.
    case unavailable
    /// The caller is not allowed, and asking again changes nothing until the
    /// authorization does.
    case permissionDenied = "permission_denied"
    /// What the work addressed is not there.
    case notFound = "not_found"
    /// The work addressed something that changed underneath it.
    case conflict
    /// The input was wrong. Retrying the same input repeats the same answer.
    case invalidInput = "invalid_input"
    /// The work was stopped from outside: the process ended, the user left,
    /// the system reclaimed it.
    case interrupted
    /// A quota, a rate limit or a budget was spent.
    case exhausted
    /// A defect in the producer itself.
    case internalError = "internal_error"
    /// The producer did not classify it. Not a category of failure: an absence
    /// of classification.
    case unknown

    /// Whether retrying the identical request could plausibly answer
    /// differently *on its own*, with nothing else changing.
    ///
    /// Advisory, and used only to explain a finding — never to decide one. The
    /// contract's declared list is what the verifier evaluates, because this
    /// property cannot know that a product refreshes a token between attempts
    /// or merges before retrying a conflict.
    public var changesWithoutIntervention: Bool {
        switch self {
        case .timeout, .unavailable, .conflict, .interrupted, .exhausted, .internalError:
            return true
        case .permissionDenied, .notFound, .invalidInput, .unknown:
            return false
        }
    }
}

public enum VisibilityState: String, Codable, Sendable, CaseIterable {
    case visible
    case hidden
    case backgrounded
}

/// The numbers an event legitimately carries.
///
/// A closed set of named, typed fields rather than free-form JSON: a verifier
/// that reads `attributes["limit"]` cannot state what it checked, and arbitrary
/// values out of an untrusted document are a liability rather than evidence.
public struct EventAttributes: Codable, Sendable, Equatable {
    public var requestedWidth: Int?
    public var requestedHeight: Int?
    public var sourceWidth: Int?
    public var sourceHeight: Int?
    public var decodedWidth: Int?
    public var decodedHeight: Int?
    /// Decoded storage the producer measured. Bytes.
    public var decodedBytesMeasured: Int?
    /// Decoded storage the producer modelled. Kept apart from the measured
    /// field on purpose, and never folded into it.
    public var decodedBytesEstimated: Int?
    /// What the cache charged this entry, in whatever the cache counts. Bytes.
    public var cacheCostBytes: Int?
    /// Compressed size on the wire or on disk. Bytes. Not decoded memory.
    public var encodedBytes: Int?
    public var hapticSemantic: HapticSemantic?
    /// The producer says this device can actuate the requested feedback.
    public var hapticCapabilityPresent: Bool?
    /// The producer says the user has feedback enabled.
    public var hapticUserPreferenceEnabled: Bool?
    /// The producer says this feedback was coordinated with audio.
    public var audioCoordinated: Bool?
    public var reducedMotionEnabled: Bool?
    /// The display's expected frame interval at the time of the event, in
    /// nanoseconds. Read from the event, never assumed to be 60 or 120 Hz.
    public var expectedFrameIntervalNanoseconds: Int64?
    /// One frame's measured duration, in nanoseconds, from a trusted source.
    public var frameDurationNanoseconds: Int64?
    /// Generation of the state this event would write, where it differs from
    /// the operation's own generation.
    public var targetGeneration: Int?
    /// The request, response, cache, stream and queue fields of a network
    /// event. Nested rather than flattened: fifteen more properties here
    /// would make every image event carry network fields it never sets.
    public var network: NetworkAttributes?

    public init(
        requestedWidth: Int? = nil,
        requestedHeight: Int? = nil,
        sourceWidth: Int? = nil,
        sourceHeight: Int? = nil,
        decodedWidth: Int? = nil,
        decodedHeight: Int? = nil,
        decodedBytesMeasured: Int? = nil,
        decodedBytesEstimated: Int? = nil,
        cacheCostBytes: Int? = nil,
        encodedBytes: Int? = nil,
        hapticSemantic: HapticSemantic? = nil,
        hapticCapabilityPresent: Bool? = nil,
        hapticUserPreferenceEnabled: Bool? = nil,
        audioCoordinated: Bool? = nil,
        reducedMotionEnabled: Bool? = nil,
        expectedFrameIntervalNanoseconds: Int64? = nil,
        frameDurationNanoseconds: Int64? = nil,
        targetGeneration: Int? = nil,
        network: NetworkAttributes? = nil
    ) {
        self.requestedWidth = requestedWidth
        self.requestedHeight = requestedHeight
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
        self.decodedWidth = decodedWidth
        self.decodedHeight = decodedHeight
        self.decodedBytesMeasured = decodedBytesMeasured
        self.decodedBytesEstimated = decodedBytesEstimated
        self.cacheCostBytes = cacheCostBytes
        self.encodedBytes = encodedBytes
        self.hapticSemantic = hapticSemantic
        self.hapticCapabilityPresent = hapticCapabilityPresent
        self.hapticUserPreferenceEnabled = hapticUserPreferenceEnabled
        self.audioCoordinated = audioCoordinated
        self.reducedMotionEnabled = reducedMotionEnabled
        self.expectedFrameIntervalNanoseconds = expectedFrameIntervalNanoseconds
        self.frameDurationNanoseconds = frameDurationNanoseconds
        self.targetGeneration = targetGeneration
        self.network = network
    }

    /// Decoded pixels, where both dimensions are present.
    public var decodedPixels: Int? {
        guard let width = decodedWidth, let height = decodedHeight else { return nil }
        return width * height
    }
}

/// One event. Most fields are absent on most events: an event declares the
/// identities its kind needs and nothing more.
public struct InteractionEvent: Codable, Sendable, Equatable {
    /// Unique within its scenario. Duplicate ids are a structural defect, not a
    /// reason to drop one silently.
    public var id: String
    public var kind: InteractionEventKind
    /// Nanoseconds on `clockID`. An offset, not a date.
    public var timestampNanoseconds: Int64
    public var clockID: String
    /// The producer's emission order. Breaks a timestamp tie deterministically
    /// without inventing an ordering between two clocks.
    public var sequence: Int
    public var interactionID: String?
    public var operationID: String?
    /// Latest-intent generation; higher is newer. Absent where the operation
    /// declares no latest-intent semantics.
    public var generation: Int?
    public var resourceID: String?
    public var resourceOwner: ResourceOwner?
    /// What a grant, a revocation or a use was for: `health.read.workouts`,
    /// `notifications`, `route:account-settings`. The producer's own vocabulary,
    /// because no portable list of authorizations exists across platforms.
    ///
    /// A declared scope, never an identifier. Who the authorization belongs to
    /// is `resourceOwner`, which is hashed before it reaches a report; a scope
    /// is printed as written, so a producer that puts an account id in one has
    /// put it in the report.
    public var authorizationScope: String?
    public var phase: LifecyclePhase?
    public var visibility: VisibilityState?
    public var failureReason: String?
    /// How the producer classified the failure this event reports. Absent on
    /// an event that is not a failure, and absent on a failure the producer
    /// did not classify — which is `nil` rather than ``FailureCategory/unknown``,
    /// so "the producer said unknown" and "the producer said nothing" stay
    /// different facts.
    public var failureCategory: FailureCategory?
    /// Which attempt this is, counting from 1. Carried on
    /// `operation.retried` and on the terminal event of a retried operation,
    /// so the number of tries is read rather than counted from repetitions
    /// that may have been dropped by a byte budget.
    public var attempt: Int?
    /// The deadline in force for this operation, on this event's own clock and
    /// in the same units as ``timestampNanoseconds``.
    ///
    /// An absolute instant on that clock, not a duration: a duration would
    /// need a start event to be meaningful, and the start event is exactly
    /// what a truncated trace loses.
    public var deadlineNanoseconds: Int64?
    /// The durable record a persistence event is about.
    public var recordID: String?
    /// The key the producer used to make a side effect happen at most once.
    ///
    /// Compared, never printed: a producer that derives one from a payment
    /// reference or an account id would otherwise put it in a report. It is
    /// hashed by `ExperienceRedaction` for the same reason a resource owner
    /// is.
    public var idempotencyKey: String?
    public var attributes: EventAttributes?
    public var note: String?

    public init(
        id: String,
        kind: InteractionEventKind,
        timestampNanoseconds: Int64,
        clockID: String,
        sequence: Int,
        interactionID: String? = nil,
        operationID: String? = nil,
        generation: Int? = nil,
        resourceID: String? = nil,
        resourceOwner: ResourceOwner? = nil,
        authorizationScope: String? = nil,
        phase: LifecyclePhase? = nil,
        visibility: VisibilityState? = nil,
        failureReason: String? = nil,
        failureCategory: FailureCategory? = nil,
        attempt: Int? = nil,
        deadlineNanoseconds: Int64? = nil,
        recordID: String? = nil,
        idempotencyKey: String? = nil,
        attributes: EventAttributes? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.timestampNanoseconds = timestampNanoseconds
        self.clockID = clockID
        self.sequence = sequence
        self.interactionID = interactionID
        self.operationID = operationID
        self.generation = generation
        self.resourceID = resourceID
        self.resourceOwner = resourceOwner
        self.authorizationScope = authorizationScope
        self.phase = phase
        self.visibility = visibility
        self.failureReason = failureReason
        self.failureCategory = failureCategory
        self.attempt = attempt
        self.deadlineNanoseconds = deadlineNanoseconds
        self.recordID = recordID
        self.idempotencyKey = idempotencyKey
        self.attributes = attributes
        self.note = note
    }

    /// Deterministic order within one clock domain: timestamp, then the
    /// producer's sequence, then the id. Two events at the same nanosecond
    /// therefore always sort the same way, on every machine and every run.
    public static func orderedWithinClock(_ events: [InteractionEvent]) -> [InteractionEvent] {
        events.sorted { lhs, rhs in
            if lhs.timestampNanoseconds != rhs.timestampNanoseconds {
                return lhs.timestampNanoseconds < rhs.timestampNanoseconds
            }
            if lhs.sequence != rhs.sequence { return lhs.sequence < rhs.sequence }
            return lhs.id < rhs.id
        }
    }
}

/// The conditions a scenario was captured under. No device identifier, no
/// hostname, no user name: a trace is meant to be attachable to a public issue.
public struct ScenarioEnvironment: Codable, Sendable, Equatable {
    /// `ios`, `android`, `portable`, or whatever the producer calls it. A free
    /// string because APEX makes no claim about it.
    public var platform: String
    public var platformVersion: String?
    /// A class of device, such as `phone` or `tablet`. Never a serial number.
    public var deviceClass: String?
    public var buildMode: String?
    /// The display's refresh rate, where the producer knew it. APEX never
    /// assumes one.
    public var displayRefreshHz: Double?
    public var reducedMotionEnabled: Bool?
    /// The user's text-size multiplier, where the producer read it.
    public var dynamicTextScale: Double?
    public var notes: [String]

    public init(
        platform: String,
        platformVersion: String? = nil,
        deviceClass: String? = nil,
        buildMode: String? = nil,
        displayRefreshHz: Double? = nil,
        reducedMotionEnabled: Bool? = nil,
        dynamicTextScale: Double? = nil,
        notes: [String] = []
    ) {
        self.platform = platform
        self.platformVersion = platformVersion
        self.deviceClass = deviceClass
        self.buildMode = buildMode
        self.displayRefreshHz = displayRefreshHz
        self.reducedMotionEnabled = reducedMotionEnabled
        self.dynamicTextScale = dynamicTextScale
        self.notes = notes
    }
}

/// One run of one scenario.
///
/// A trace may hold the same `scenarioID` more than once: those are repeats of
/// the same scenario, and they become the iterations a statistic is computed
/// over.
public struct InteractionScenario: Codable, Sendable, Equatable {
    public var scenarioID: String
    public var title: String
    /// The contract this run is to be judged against. Absent means no contract
    /// applies, and the verifier reports `not_applicable` rather than a pass.
    public var contractID: String?
    public var clocks: [ClockDeclaration]
    public var environment: ScenarioEnvironment
    public var events: [InteractionEvent]
    /// Events the producer knows it did not record. Stated by the producer so
    /// an absence is not read as evidence that nothing happened.
    public var knownGaps: [String]
    public var notes: [String]

    public init(
        scenarioID: String,
        title: String,
        contractID: String? = nil,
        clocks: [ClockDeclaration],
        environment: ScenarioEnvironment,
        events: [InteractionEvent],
        knownGaps: [String] = [],
        notes: [String] = []
    ) {
        self.scenarioID = scenarioID
        self.title = title
        self.contractID = contractID
        self.clocks = clocks
        self.environment = environment
        self.events = events
        self.knownGaps = knownGaps
        self.notes = notes
    }

    public func clock(_ id: String) -> ClockDeclaration? {
        clocks.first { $0.id == id }
    }

    /// The distinct clock domains the events actually use.
    public var usedClockIDs: [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for event in events where seen.insert(event.clockID).inserted {
            ordered.append(event.clockID)
        }
        return ordered.sorted()
    }

    /// Events in deterministic order, grouped by clock domain and never
    /// interleaved across domains.
    public func eventsByClock() -> [(clockID: String, events: [InteractionEvent])] {
        var buckets: [String: [InteractionEvent]] = [:]
        for event in events {
            buckets[event.clockID, default: []].append(event)
        }
        return buckets.keys.sorted().map { clockID in
            (clockID, InteractionEvent.orderedWithinClock(buckets[clockID] ?? []))
        }
    }
}

/// What produced the trace. Not authenticated: a name is a claim.
public struct TraceProducer: Codable, Sendable, Equatable {
    public var name: String
    public var version: String?
    /// Where the document was read from, as a portable path.
    public var artifactPath: String?
    public var artifactByteCount: Int?
    /// FNV-1a 64-bit over the document's bytes. Detects an accidental change,
    /// not a deliberate one.
    public var artifactDigestFNV1a: String?
    public var notes: [String]

    public init(
        name: String,
        version: String? = nil,
        artifactPath: String? = nil,
        artifactByteCount: Int? = nil,
        artifactDigestFNV1a: String? = nil,
        notes: [String] = []
    ) {
        self.name = name
        self.version = version
        self.artifactPath = artifactPath
        self.artifactByteCount = artifactByteCount
        self.artifactDigestFNV1a = artifactDigestFNV1a
        self.notes = notes
    }
}

/// A versioned interaction trace, as persisted and as exchanged.
public struct InteractionTrace: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]

    public var schemaVersion: Int
    public var apexVersion: String
    public var traceID: String
    public var generatedAt: Date
    public var producer: TraceProducer
    /// What the producer claims these events are.
    public var declaredProvenance: TraceProvenance
    public var scenarios: [InteractionScenario]
    public var limitations: [String]

    public init(
        schemaVersion: Int = InteractionTrace.currentSchemaVersion,
        apexVersion: String = Apex.version,
        traceID: String,
        generatedAt: Date,
        producer: TraceProducer,
        declaredProvenance: TraceProvenance,
        scenarios: [InteractionScenario],
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.traceID = traceID
        self.generatedAt = generatedAt
        self.producer = producer
        self.declaredProvenance = declaredProvenance
        self.scenarios = scenarios
        self.limitations = limitations
    }

    public var totalEventCount: Int {
        scenarios.reduce(0) { $0 + $1.events.count }
    }

    public static func decode(from data: Data) throws -> InteractionTrace {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "the document is not a valid APEX interaction trace")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        do {
            return try ApexJSON.decoder().decode(InteractionTrace.self, from: data)
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(reason: "interaction trace is malformed: \(DecodingDiagnostic.describe(error))")
        }
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }
}
