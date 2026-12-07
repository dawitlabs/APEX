import ApexCore
import Foundation

/// One lifecycle invariant: what it checks, what the owner must declare before
/// it runs, and what a violation does not establish.
///
/// Declared rather than described, for the same reason a Sentinel rule is: the
/// catalogue `apex experience contracts` prints is generated from this, so
/// documentation cannot drift from what the verifier evaluates.
public struct InvariantDescriptor: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var description: String
    /// What has to be declared in `.apex/experience.json` for this invariant to
    /// be evaluated at all.
    public var requires: String
    public var defaultSeverity: FindingSeverity
    public var limitations: [String]

    public init(
        id: String,
        title: String,
        description: String,
        requires: String,
        defaultSeverity: FindingSeverity,
        limitations: [String] = []
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.requires = requires
        self.defaultSeverity = defaultSeverity
        self.limitations = limitations
    }
}

public enum InvariantCatalogue {
    private static let traceLimitation =
        "Established from events the application emitted. It is evidence of what the application recorded, not of what the framework, the operating system or the hardware did."

    public static let interactionTerminalMissing = InvariantDescriptor(
        id: "lifecycle.interaction-terminal-missing",
        title: "An interaction started and never committed or cancelled",
        description: "Every interaction.started must be followed by interaction.committed or interaction.cancelled inside the scenario.",
        requires: "requireInteractionTerminalEvent",
        defaultSeverity: .high,
        limitations: [
            traceLimitation,
            "A scenario that was cut short before the interaction finished produces this too. That is why the producer's knownGaps are reported beside it.",
        ]
    )

    public static let duplicateCommit = InvariantDescriptor(
        id: "lifecycle.duplicate-commit",
        title: "One interaction committed more than once",
        description: "Two interaction.committed events for one interactionID. A duplicate completion that produces a duplicate commit is the defect this finds.",
        requires: "requireInteractionTerminalEvent",
        defaultSeverity: .high,
        limitations: [traceLimitation]
    )

    public static let commitAfterCancellation = InvariantDescriptor(
        id: "lifecycle.commit-after-cancellation",
        title: "A cancelled interaction committed afterwards",
        description: "An interaction.committed event after interaction.cancelled for the same interactionID.",
        requires: "requireInteractionTerminalEvent",
        defaultSeverity: .critical,
        limitations: [traceLimitation]
    )

    public static let operationTerminalMissing = InvariantDescriptor(
        id: "lifecycle.operation-terminal-missing",
        title: "An operation started and never finished",
        description: "An operation.started with no operation.completed, operation.failed or operation.cancelled inside the scenario.",
        requires: "an operation contract with requireTerminalEvent",
        defaultSeverity: .medium,
        limitations: [
            traceLimitation,
            "An operation still legitimately in flight when the recording stopped is indistinguishable from one that never finished.",
        ]
    )

    public static let terminalReentry = InvariantDescriptor(
        id: "lifecycle.terminal-reentry",
        title: "A finished operation became active again",
        description: "An operation.started or operation.superseded for an operationID that had already reached a terminal event. A retry is a new operation; reusing a terminal id loses the distinction.",
        requires: "an operation contract matching the operation",
        defaultSeverity: .high,
        limitations: [traceLimitation]
    )

    public static let duplicateCompletion = InvariantDescriptor(
        id: "lifecycle.duplicate-completion",
        title: "One operation completed more than once",
        description: "Two operation.completed events for one operationID.",
        requires: "an operation contract matching the operation, without allowDuplicateCompletion",
        defaultSeverity: .high,
        limitations: [traceLimitation]
    )

    public static let completionAfterCancellation = InvariantDescriptor(
        id: "lifecycle.completion-after-cancellation",
        title: "A cancelled operation completed afterwards",
        description: "An operation.completed after operation.cancelled for the same operationID. Some pipelines deliver and discard a late result deliberately, which is what allowCompletionAfterCancellation is for.",
        requires: "an operation contract matching the operation, without allowCompletionAfterCancellation",
        defaultSeverity: .critical,
        limitations: [
            traceLimitation,
            "A completion recorded after a cancellation is not by itself proof that the result was applied. It is proof that the application's own pipeline did not stop.",
        ]
    )

    public static let staleGeneration = InvariantDescriptor(
        id: "ownership.stale-generation",
        title: "A superseded generation completed",
        description: "Under latest-intent ownership, an operation.completed whose generation is older than a generation already started before it.",
        requires: "an operation contract with ownership latest_intent, and a generation on the events",
        defaultSeverity: .high,
        limitations: [
            traceLimitation,
            "Evaluated only where the contract declares latest-intent. Operations that legitimately run concurrently contribute nothing, which is why the policy is explicit rather than assumed.",
            "A stale completion is not automatically a stale write: whether the result reached state depends on code this trace does not describe.",
        ]
    )

    public static let exclusiveOverlap = InvariantDescriptor(
        id: "ownership.exclusive-overlap",
        title: "Two holders of an exclusive resource overlapped",
        description: "A resource.acquired for a resource a contract declares exclusive, while an earlier acquisition had not been released or transferred.",
        requires: "a resource contract with exclusive",
        defaultSeverity: .high,
        limitations: [
            traceLimitation,
            "Exclusivity is opt-in because sharing is often correct: audio mixing, several decoders and a read-only cache are all legitimate overlaps.",
        ]
    )

    public static let releaseMissing = InvariantDescriptor(
        id: "ownership.release-missing",
        title: "A resource was acquired and never released",
        description: "A resource.acquired with no resource.released or resource.transferred for it inside the scenario.",
        requires: "a resource contract with requireReleaseWithinScenario",
        defaultSeverity: .medium,
        limitations: [
            traceLimitation,
            "The scenario boundary is the producer's. A resource released after the recording stopped looks identical to one that leaked.",
        ]
    )

    public static let ownerChangeWithoutTransfer = InvariantDescriptor(
        id: "ownership.owner-change-without-transfer",
        title: "A scoped resource changed owner without a transfer",
        description: "Two events for one resource carry different owners, with no resource.transferred between them, where the contract scopes the resource to an account or a session.",
        requires: "a resource contract with ownerScope account or session, and an owner identifier on the events",
        defaultSeverity: .critical,
        limitations: [
            traceLimitation,
            "An event with no owner identifier is not evidence that the resource was shared: the invariant reports inconclusive for that resource rather than a violation.",
            "Identifiers are compared in memory and printed only as a stable token, so a report does not carry account identifiers.",
        ]
    )

    public static let hapticDuplicate = InvariantDescriptor(
        id: "haptic.duplicate-feedback",
        title: "One interaction emitted feedback more than once",
        description: "Two haptic.emitted events inside one interaction.",
        requires: "haptics.forbidDuplicatePerInteraction",
        defaultSeverity: .medium,
        limitations: [
            "An emitted event is the application's record that it asked for feedback. It is not evidence that an actuator fired, and this says nothing about how the feedback felt or how strong it was.",
        ]
    )

    public static let hapticAfterCancellation = InvariantDescriptor(
        id: "haptic.after-cancellation",
        title: "Feedback was emitted after the interaction was cancelled",
        description: "A haptic.emitted after interaction.cancelled for the same interaction.",
        requires: "haptics.forbidAfterCancellation",
        defaultSeverity: .high,
        limitations: [
            "An emitted event is a request the application recorded, not proof of physical output.",
        ]
    )

    public static let hapticAgainstPreference = InvariantDescriptor(
        id: "haptic.against-user-preference",
        title: "Feedback was emitted with the user's preference off",
        description: "A haptic.emitted whose own attributes record hapticUserPreferenceEnabled as false.",
        requires: "haptics.forbidAgainstUserPreference, and the preference recorded on the event",
        defaultSeverity: .high,
        limitations: [
            "Read from the event's own attribute. A device with no actuator is a different matter and is never reported here: absence of capability is not a policy breach.",
        ]
    )

    public static let reducedMotionAlternativeMissing = InvariantDescriptor(
        id: "motion.reduced-motion-alternative-missing",
        title: "An animation ran with reduced motion on and no alternative recorded",
        description: "An animation.started while the scenario records reduced motion as enabled, with no accessibility.alternative event for the same interaction.",
        requires: "motion.requireReducedMotionAlternative, and reducedMotionEnabled recorded in the scenario's environment",
        defaultSeverity: .high,
        limitations: [
            "Reports what the application recorded about its own behaviour. It does not establish what moved on screen, and APEX has run no assistive technology.",
            "Where the environment does not record the preference, the invariant is inconclusive rather than satisfied.",
        ]
    )

    public static let animationTerminalMissing = InvariantDescriptor(
        id: "motion.animation-terminal-missing",
        title: "An animation started and never finished",
        description: "More animation.started events than terminal animation events for one subject.",
        requires: "motion.requireTerminalEvent",
        defaultSeverity: .low,
        limitations: [
            "Animations are grouped by operationID where the producer set one, and otherwise by interactionID. Two unrelated animations on one interaction with no operation id are counted together.",
        ]
    )

    public static let decodedAbovePolicy = InvariantDescriptor(
        id: "image.decoded-above-policy",
        title: "A decode exceeded the declared pixel ceiling",
        description: "An image.decoded whose decodedWidth times decodedHeight is above images.maximumDecodedPixels.",
        requires: "images.maximumDecodedPixels, and both decoded dimensions on the event",
        defaultSeverity: .medium,
        limitations: [
            "Pixels, not bytes. The decoded storage depends on the pixel format, which the event does not state.",
        ]
    )

    public static let cacheCostAbovePolicy = InvariantDescriptor(
        id: "image.cache-cost-above-policy",
        title: "An admitted cache entry exceeded the declared cost ceiling",
        description: "An image.cache.admitted whose cacheCostBytes is above images.maximumAdmittedCacheCostBytes.",
        requires: "images.maximumAdmittedCacheCostBytes, and cacheCostBytes on the event",
        defaultSeverity: .low,
        limitations: [
            "This is the application's own cache accounting. A configured cache limit is not a process-memory limit and APEX never reports it as one.",
        ]
    )

    public static let decodeAboveRequestedSize = InvariantDescriptor(
        id: "image.decode-above-requested-size",
        title: "A decode was larger than the size requested",
        description: "An image.decoded larger than the requested size in both dimensions, which is work the producer could have avoided.",
        requires: "images.forbidDecodeAboveRequestedSize, with requested and decoded dimensions on the events",
        defaultSeverity: .low,
        limitations: [
            "Both dimensions must exceed the request. A decode larger in one dimension can be a correct aspect-preserving result.",
        ]
    )

    public static let playbackExclusiveOverlap = InvariantDescriptor(
        id: "playback.exclusive-overlap",
        title: "Two playback sessions overlapped",
        description: "A playback.started for one session while another had started and not completed or been replaced.",
        requires: "playback.exclusivePlayback",
        defaultSeverity: .high,
        limitations: [
            "A session ends at playback.completed or playback.item.replaced. A pause does not end it, because a paused player still holds its resources.",
        ]
    )

    public static let playbackStaleReadiness = InvariantDescriptor(
        id: "playback.stale-readiness",
        title: "A superseded readiness callback started playback",
        description: "A playback.ready for a generation older than the newest playback.requested, followed by a playback.started for the same operation.",
        requires: "playback.forbidStaleReadiness, and a generation on the events",
        defaultSeverity: .critical,
        limitations: [
            "A stale readiness callback that is followed by no start is correct behaviour and is never reported.",
            "A readiness callback is not evidence that a video frame was displayed.",
        ]
    )

    public static let playbackRetainedWhileHidden = InvariantDescriptor(
        id: "playback.resource-retained-while-hidden",
        title: "A playback resource was held after the view became hidden",
        description: "A resource acquired for playback with no release after a visibility.changed to hidden or backgrounded.",
        requires: "playback.requireReleaseWhenHidden, with resource events in the scenario",
        defaultSeverity: .medium,
        limitations: [
            "Holding a decoder while backgrounded is sometimes deliberate, which is why this is opt-in.",
            "Where the scenario records no resource events at all, the invariant is inconclusive rather than satisfied.",
        ]
    )

    public static let provenanceInsufficient = InvariantDescriptor(
        id: "evidence.provenance-insufficient",
        title: "The evidence is weaker than the contract requires",
        description: "The trace's declared provenance is below the contract's requiredDeclaredProvenance.",
        requires: "requiredDeclaredProvenance",
        defaultSeverity: .high,
        limitations: [
            "APEX reads the producer's claim. Reading it does not authenticate it: a document saying 'recorded' is a claim by whoever wrote the document.",
        ]
    )

    public static let requiredMetricMissing = InvariantDescriptor(
        id: "evidence.required-metric-missing",
        title: "A required measurement is absent",
        description: "A metric the contract requires was not derivable from the scenario's events, because an event the definition needs is missing.",
        requires: "requiredMetrics",
        defaultSeverity: .high,
        limitations: [
            "A missing measurement is never recorded as zero. This invariant exists so that an incomplete recording cannot pass a gate on the strength of having no bad numbers in it.",
        ]
    )

    public static let authorizationUseWithoutGrant = InvariantDescriptor(
        id: "authorization.use-without-grant",
        title: "An authorization was used with no grant recorded",
        description: "An authorization.used for a scope with no earlier authorization.granted in the scenario. A deep link reaching a protected screen with no session, and a notification action committing protected state with none, are the same defect.",
        requires: "authorization.requireGrantBeforeUse, and authorization events carrying authorizationScope",
        defaultSeverity: .critical,
        limitations: [
            traceLimitation,
            "Established within one scenario. A grant from an earlier session that the producer did not record in this trace reads as missing, which is why a scenario that begins mid-session should record the grant it starts with.",
            "This is the application's own account of what it was allowed to do. It does not establish what the operating system had actually granted.",
        ]
    )

    public static let authorizationUseAfterRevocation = InvariantDescriptor(
        id: "authorization.use-after-revocation",
        title: "A revoked authorization was used afterwards",
        description: "An authorization.used after authorization.revoked for the same scope. Consent withdrawn and then spent is the defect this finds.",
        requires: "authorization.forbidUseAfterRevocation, and both events on one clock domain",
        defaultSeverity: .critical,
        limitations: [
            traceLimitation,
            "Where the grant, the revocation and the use do not share a clock domain, the invariant is inconclusive rather than satisfied: nothing establishes an ordering between two clocks.",
            "A revocation the application never observed cannot appear here. Absence of this finding is not evidence that the application noticed a withdrawal.",
        ]
    )

    public static let authorizationOwnerMismatch = InvariantDescriptor(
        id: "authorization.grant-owner-mismatch",
        title: "One account's authorization was spent on another account's behalf",
        description: "An authorization.used whose resourceOwner is not the owner the grant named. A notification for one account routing another account to private data, and a sync writing under the wrong account after a switch, are both this.",
        requires: "authorization.requireGrantOwnerMatch, and a resourceOwner on both the grant and the use",
        defaultSeverity: .critical,
        limitations: [
            traceLimitation,
            "The owner identifiers are compared and hashed, never printed. Two identifiers that differ are reported as differing; APEX does not know which one is correct.",
            "An owner the producer claimed. Nothing here independently authenticates it, so a trace that labels every event with the same account satisfies this clause by construction.",
        ]
    )

    // MARK: reliability

    private static let declaredPolicyLimitation =
        "Evaluated against the retry policy the owner declared, over the attempts the producer recorded. It does not read the retry code, so it establishes that the recorded attempts are consistent with the policy, never that the code implements it."

    public static let retryBudgetExceeded = InvariantDescriptor(
        id: "reliability.retry-budget-exceeded",
        title: "An operation was retried more times than the policy allows",
        description: "An operation.retried, or a terminal event, carrying an attempt above the contract's maximumAttempts.",
        requires: "an operation contract with retry.maximumAttempts",
        defaultSeverity: .medium,
        limitations: [traceLimitation, declaredPolicyLimitation]
    )

    public static let retryExhaustedSilently = InvariantDescriptor(
        id: "reliability.retry-exhausted-silently",
        title: "An operation spent its retry budget and never reported an outcome",
        description: "The last attempt reached maximumAttempts and the scenario records no completion, failure, cancellation or timeout for the operation. The work stopped and nothing says so, which is the failure mode a retry loop creates.",
        requires: "an operation contract with retry.maximumAttempts",
        defaultSeverity: .high,
        limitations: [
            traceLimitation,
            "An operation still legitimately in flight when the recording stopped produces this too, which is why the producer's knownGaps are reported beside it.",
        ]
    )

    public static let retryAfterNonRetryableFailure = InvariantDescriptor(
        id: "reliability.retry-after-non-retryable-failure",
        title: "An operation was retried after a failure the policy says is not retryable",
        description: "An operation.retried following an operation.failed whose failureCategory is not in the contract's retryableFailures. Retrying an invalid_input sends the same wrong input again; retrying a permission_denied with nothing else changed is a loop.",
        requires: "an operation contract with retry.retryableFailures",
        defaultSeverity: .medium,
        limitations: [
            traceLimitation,
            declaredPolicyLimitation,
            "A failure the producer did not classify cannot be judged against the list, and is reported as inconclusive rather than as a violation.",
        ]
    )

    public static let backoffDecreasing = InvariantDescriptor(
        id: "reliability.backoff-decreasing",
        title: "Successive retries waited less than the ones before them",
        description: "The gap between a failure and the retry after it shrank by more than the declared jitter tolerance. The weakest honest form of 'there is a backoff': it holds for exponential, linear and jittered schedules alike.",
        requires: "an operation contract with retry.requireNonDecreasingBackoff",
        defaultSeverity: .low,
        limitations: [
            traceLimitation,
            "Measured between two events on one clock domain. Retries spanning two clocks are reported as inconclusive, because nothing establishes an ordering between two clocks.",
        ]
    )

    public static let backoffBelowMinimum = InvariantDescriptor(
        id: "reliability.backoff-below-minimum",
        title: "A retry followed its failure sooner than the policy allows",
        description: "The gap between an operation.failed and the operation.retried after it is below the contract's minimumBackoffNanoseconds. An immediate retry of a timeout is how one slow dependency becomes a thundering herd.",
        requires: "an operation contract with retry.minimumBackoffNanoseconds",
        defaultSeverity: .medium,
        limitations: [traceLimitation, declaredPolicyLimitation]
    )

    public static let idempotencyKeyMissing = InvariantDescriptor(
        id: "reliability.idempotency-key-missing",
        title: "A retried operation carried no idempotency key",
        description: "An operation the contract says must carry an idempotency key has attempts without one. Without a key, two completions are two completions and nothing establishes whether the side effect happened twice.",
        requires: "an operation contract with retry.requireIdempotencyKey",
        defaultSeverity: .high,
        limitations: [
            traceLimitation,
            "A key establishes that the producer intended the effect to happen once. It does not establish that the receiving system honoured it: that is the receiver's property and APEX reads nothing of the receiver.",
        ]
    )

    public static let duplicateSideEffect = InvariantDescriptor(
        id: "reliability.duplicate-side-effect",
        title: "Two completions shared one idempotency key",
        description: "Two operation.completed events carrying the same idempotency key. The key exists to make the effect happen once; two completions under it are two chances for it to have happened twice.",
        requires: "an operation contract with retry.forbidDuplicateSideEffects",
        defaultSeverity: .critical,
        limitations: [
            traceLimitation,
            "Keys are compared, never printed: a producer that derives one from a payment reference would otherwise have put that reference in the report.",
        ]
    )

    public static let deadlineExceeded = InvariantDescriptor(
        id: "reliability.deadline-exceeded",
        title: "An operation finished after the deadline it declared",
        description: "A terminal event whose timestamp is past the deadlineNanoseconds the operation's own events carry, on the same clock.",
        requires: "an operation contract with deadline.enforceDeclaredDeadline",
        defaultSeverity: .medium,
        limitations: [
            traceLimitation,
            "APEX supplies no deadline. It reads the one the producer put on the event, and reports inconclusive where there is none.",
        ]
    )

    public static let deadlinePassedWithoutTimeout = InvariantDescriptor(
        id: "reliability.deadline-passed-without-timeout",
        title: "An operation ran past its deadline and completed anyway",
        description: "An operation.completed past the declared deadline with no operation.timed_out recorded. A product that honours its own deadline stops; one that completes late has a deadline nothing enforces.",
        requires: "an operation contract with deadline.requireTimeoutEventPastDeadline",
        defaultSeverity: .medium,
        limitations: [traceLimitation]
    )

    public static let persistenceTerminalMissing = InvariantDescriptor(
        id: "persistence.terminal-missing",
        title: "A durable write began and neither committed nor was interrupted",
        description: "A persistence.began with no persistence.committed and no persistence.interrupted for the same recordID. Neither event is a silence, and silence is the state a reader would otherwise have to guess about.",
        requires: "a record contract with requireTerminalEvent",
        defaultSeverity: .high,
        limitations: [
            traceLimitation,
            "A commit event is the producer saying it believes the write is durable. APEX runs on no device and reads no filesystem journal, so it establishes nothing about whether the bytes would survive power loss.",
        ]
    )

    public static let persistenceUnrecovered = InvariantDescriptor(
        id: "persistence.interruption-unrecovered",
        title: "An interrupted write was never recovered",
        description: "A persistence.interrupted with no checkpoint.restored and no later persistence.committed for the same record. An interruption nobody recovered from is lost work.",
        requires: "a record contract with requireRecoveryAfterInterruption",
        defaultSeverity: .high,
        limitations: [traceLimitation]
    )

    public static let persistenceDuplicateCommit = InvariantDescriptor(
        id: "persistence.duplicate-commit",
        title: "One record committed more than once",
        description: "Two persistence.committed events for one recordID. Products that version records legitimately commit the same id repeatedly, which is why the contract has to ask for this.",
        requires: "a record contract with forbidDuplicateCommits",
        defaultSeverity: .high,
        limitations: [traceLimitation]
    )

    public static let persistenceOwnerMismatch = InvariantDescriptor(
        id: "persistence.owner-mismatch",
        title: "One record was written under two owners",
        description: "A record committed under one account or session and committed again under another, with no transfer between them. That is one user's data reached under another's identity.",
        requires: "a record contract with ownerScope account or session",
        defaultSeverity: .critical,
        limitations: [
            traceLimitation,
            "Owner identifiers are compared in memory and printed only as a stable token, so a report naming this violation does not name the accounts.",
        ]
    )


    // MARK: network

    private static let networkLimitation =
        "Established from events the application emitted about its own requests. APEX opened no socket, sent no request and observed no server, so this is the client's account of what it did."
    private static let notTheServer =
        "Nothing here establishes what the server received, what it stored or what it returned to anybody else."

    public static let unsafeMethodRetriedUnkeyed = InvariantDescriptor(
        id: "http.unsafe-method-retried-unkeyed",
        title: "A method whose effect may repeat was retried with no idempotency key",
        description: "An attempt carrying POST or PATCH was retried, and no attempt of that operation carries an idempotencyKey. Repeating one of those is specified to be able to apply the effect again, so without a key nothing lets the server recognise the second one.",
        requires: "network.http.requireIdempotencyKeyForUnsafeMethods",
        defaultSeverity: .critical,
        limitations: [
            networkLimitation,
            "A key present is not a key honoured. Whether the server deduplicated on it is the server's behaviour, which APEX does not read.",
            notTheServer,
        ]
    )

    public static let retryAfterNonRetryableStatus = InvariantDescriptor(
        id: "http.retry-after-non-retryable-status",
        title: "An attempt was retried after a status the contract does not retry",
        description: "A request.sent followed a response.received whose status class is not in the contract's retryableStatuses. Repeating a request the server answered 400 sends the same wrong request again.",
        requires: "network.http.retryableStatuses",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "HTTPStatusClass.mayAnswerDifferentlyUnretried is advisory and does not decide this. The contract's list does, because a 409 is retryable on a collaborative document and not on a payment.",
        ]
    )

    public static let correlationIdentifierMissing = InvariantDescriptor(
        id: "http.correlation-missing",
        title: "A request carries no correlation identifier",
        description: "A request.sent with no correlationID. Without one, a user's report of a failure cannot be joined to the server's own record of it.",
        requires: "network.http.requireCorrelationID",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "An identifier present in the trace is not an identifier the server logged, and APEX never prints its value.",
        ]
    )

    public static let methodNotAllowed = InvariantDescriptor(
        id: "http.method-not-allowed",
        title: "A method the contract does not allow was sent",
        description: "A request.sent whose method is absent from the contract's allowedMethods. A screen that suddenly sends DELETE is worth a verdict even when the server refuses it.",
        requires: "network.http.allowedMethods",
        defaultSeverity: .high,
        limitations: [networkLimitation, notTheServer]
    )

    public static let timeoutBudgetExceeded = InvariantDescriptor(
        id: "timeout.budget-exceeded",
        title: "One operation spent more than its total budget across every attempt",
        description: "From the first request.sent to the operation's terminal event, across attempts and the backoff between them, exceeded totalBudgetNanoseconds. An operation can honour a per-attempt deadline five times over and still keep the user waiting.",
        requires: "network.timeouts.totalBudgetNanoseconds",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "Measured between two events on one clock domain. An operation whose attempts span two clocks is inconclusive rather than decided.",
            "The budget is the owner's figure. APEX ships none.",
        ]
    )

    public static let cancellationNotPropagated = InvariantDescriptor(
        id: "timeout.cancellation-not-propagated",
        title: "A request was sent after its operation was cancelled",
        description: "A request.sent for an operation that had already recorded operation.cancelled. This is the cancellation-during-backoff defect: the sleep returns, the retry fires, and nothing consulted the cancelled state.",
        requires: "network.timeouts.requireCancellationPropagation",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "Ordered inside one clock domain. A cancellation and a send on two clocks have no established ordering and are reported as inconclusive.",
        ]
    )

    public static let responseAfterCancellation = InvariantDescriptor(
        id: "timeout.response-after-cancellation",
        title: "A response arrived after its operation was cancelled",
        description: "A response.received for an operation that had recorded operation.cancelled. Weaker evidence than a sent request, because a response already in flight can legitimately arrive, which is why it is a separate opt-in.",
        requires: "network.timeouts.forbidResponseAfterCancellation",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "A response arriving is not a response acted on. Whether the client applied it is not established by this event.",
        ]
    )

    public static let requestsAbovePolicy = InvariantDescriptor(
        id: "amplification.requests-above-policy",
        title: "One operation sent more requests than the contract allows",
        description: "The count of request.sent for one operationID exceeded maximumRequestsPerOperation. A retry ceiling of three and a redirect chain of five is nine requests, and that is the figure the dependency feels.",
        requires: "network.amplification.maximumRequestsPerOperation",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "Counted from request.sent events. A trace a byte budget truncated holds fewer of them than the producer emitted, so this under-reports rather than over-reports.",
        ]
    )

    public static let circuitNotOpened = InvariantDescriptor(
        id: "amplification.circuit-not-opened",
        title: "Consecutive failures reached the threshold and the client kept sending",
        description: "The contract's circuitBreakerAfterConsecutiveFailures consecutive failures were recorded with no intervening success and no circuit.opened. Every client's retry policy being individually reasonable is how a failing dependency receives several times the traffic it was already failing to serve.",
        requires: "network.amplification.circuitBreakerAfterConsecutiveFailures",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "This checks that the client stopped, not that a circuit breaker exists in the code. APEX reads no source here.",
            "Consecutive is counted over the scenario's recorded failures in one clock domain, which is not necessarily every failure the client saw.",
        ]
    )

    public static let requestWhileCircuitOpen = InvariantDescriptor(
        id: "amplification.request-while-circuit-open",
        title: "A request was sent while the circuit was open",
        description: "A request.sent between circuit.opened and the circuit.closed after it. A breaker that opens and keeps sending is a log line.",
        requires: "network.amplification.forbidRequestsWhileCircuitOpen",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "A deliberate probe is the normal way a breaker decides to close again. A product that probes declares this invariant off, or records the probe as a half-open transition.",
        ]
    )

    public static let cacheStaleBeyondLifetime = InvariantDescriptor(
        id: "cache.stale-beyond-lifetime",
        title: "A cache entry was served past the freshness lifetime it declared",
        description: "A cache.stale.served or cache.hit whose ageNanoseconds exceeds its own freshnessLifetimeNanoseconds. Serving stale on purpose is a feature, which is why this is opt-in.",
        requires: "network.cache.forbidStaleBeyondFreshnessLifetime",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "Both figures come from the event. APEX ships no freshness lifetime and computes no expiry of its own.",
            "An entry served stale is not an entry the user saw as wrong. Whether staleness was visible is a product question.",
        ]
    )

    public static let cacheRevalidationMissing = InvariantDescriptor(
        id: "cache.revalidation-missing",
        title: "A stale entry was served and never revalidated",
        description: "A cache.stale.served with no later cache.revalidated and no conditional request.sent for the same cacheKeyDigest. Stale-while-revalidate without the revalidate is a cache that never updates.",
        requires: "network.cache.requireRevalidationAfterStaleServe",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "Bounded by the scenario. A revalidation the producer performed after the recording stopped is invisible here, which is why the producer's knownGaps are reported beside this.",
        ]
    )

    public static let cacheOwnerMismatch = InvariantDescriptor(
        id: "cache.owner-mismatch",
        title: "One cache entry was used under two owners",
        description: "One cacheKeyDigest read under one account or session and read again under another, with no transfer between them. A cache keyed without the account is how one user is served another user's data, and it is invisible in every test run by one user.",
        requires: "a network cache policy with ownerScope account or session",
        defaultSeverity: .critical,
        limitations: [
            networkLimitation,
            "Owner identifiers are compared in memory and printed only as a stable token, so a report naming this violation does not name the accounts.",
            "A shared key for genuinely public data is reported too. That is why the scope is declared per contract rather than assumed.",
        ]
    )

    public static let cacheCoalescingMissing = InvariantDescriptor(
        id: "cache.coalescing-missing",
        title: "Two concurrent attempts for one key each sent their own request",
        description: "Two request.sent events for one cacheKeyDigest overlapping between a first send and its response, with neither marked coalesced. The duplicate work a cache is supposed to prevent.",
        requires: "network.cache.requireCoalescing",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "Overlap is read from timestamps in one clock domain. Two sends the producer recorded on different clocks are reported as inconclusive rather than paired.",
        ]
    )

    public static let streamHeartbeatOverdue = InvariantDescriptor(
        id: "stream.heartbeat-overdue",
        title: "An open stream recorded nothing for longer than its heartbeat interval",
        description: "The gap between consecutive recorded events on one open stream exceeded maximumHeartbeatIntervalNanoseconds. The silence a half-open connection produces, which looks exactly like a quiet one.",
        requires: "network.streams.maximumHeartbeatIntervalNanoseconds",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "The interval is the owner's figure, not the protocol's. APEX ships none.",
            "A gap in the recording and a gap in the traffic are indistinguishable here. The producer's knownGaps are reported beside this.",
        ]
    )

    public static let reconnectBackoffDecreasing = InvariantDescriptor(
        id: "stream.reconnect-backoff-decreasing",
        title: "Successive reconnections waited less than the ones before them",
        description: "The gap from an interruption to the reconnection after it shrank, beyond the declared jitter tolerance. A reconnection loop hammering a server that has just failed.",
        requires: "network.streams.requireNonDecreasingReconnectBackoff",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "The weakest honest form of 'it backs off': it holds for exponential, linear and jittered schedules alike, and APEX prescribes none of them.",
            "Paired inside one clock domain; a reconnection and the interruption before it on two clocks are inconclusive.",
        ]
    )

    public static let streamResumptionMissing = InvariantDescriptor(
        id: "stream.resumption-missing",
        title: "A stream reconnected without resuming",
        description: "A stream.reconnected with no stream.resumed after it. A stream that reconnects and starts from the beginning replays everything; one that starts from now loses whatever arrived in between.",
        requires: "network.streams.requireResumptionAfterReconnect",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "A stream.resumed is the client's claim that it asked to resume from a position. Whether the server honoured the position is the server's behaviour.",
        ]
    )

    public static let streamOffsetRegression = InvariantDescriptor(
        id: "stream.offset-regression",
        title: "A stream delivered a position it had already passed",
        description: "A stream.message or stream.resumed whose streamOffset is at or below one already delivered on the same stream. Duplicate or out-of-order delivery, which after a resumption is the commonest form of it.",
        requires: "network.streams.requireMonotonicOffsets",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "A duplicate delivery is not a duplicate effect. Whether the client applied the message twice depends on its own deduplication, which this does not read.",
        ]
    )

    public static let streamTerminalMissing = InvariantDescriptor(
        id: "stream.terminal-missing",
        title: "A stream opened and neither closed nor dropped",
        description: "A stream.opened with no stream.closed and no stream.interrupted inside the scenario, so a silence is never read as a healthy connection.",
        requires: "network.streams.requireTerminalEvent",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "A scenario that was cut short while the stream was legitimately open produces this too, which is why the producer's knownGaps are reported beside it.",
        ]
    )

    public static let queueOverflowUnaccounted = InvariantDescriptor(
        id: "queue.overflow-unaccounted",
        title: "A queue was filled to its capacity and nothing was recorded leaving it",
        description: "A queue.enqueued whose queueDepth reached the queueCapacity the events declare, with no queue.dropped and no queue.flushed after it. An unbounded queue on a device is a memory leak with a sync feature attached.",
        requires: "network.queue.requireBoundedQueue",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "The capacity comes from the events. APEX supplies none, and an enqueue carrying no queueCapacity is inconclusive rather than unbounded.",
        ]
    )

    public static let queueDropReasonMissing = InvariantDescriptor(
        id: "queue.drop-reason-missing",
        title: "Work left the queue for no recorded reason",
        description: "A queue.dropped with no queueDropReason, or one recording 'unknown'. Work that disappeared cannot be explained to the user whose work it was.",
        requires: "network.queue.requireDropReason",
        defaultSeverity: .high,
        limitations: [
            networkLimitation,
            "A reason recorded is the producer's classification of its own drop, not an independent account of where the work went.",
        ]
    )

    public static let queueDropForbidden = InvariantDescriptor(
        id: "queue.drop-forbidden",
        title: "Work was dropped from a queue the contract allows no drops from",
        description: "Any queue.dropped at all, for a queue whose contents are the user's own unsynchronised work.",
        requires: "network.queue.forbidDrop",
        defaultSeverity: .critical,
        limitations: [
            networkLimitation,
            "A drop the producer did not record is invisible. Absence of this violation is not evidence that nothing was lost.",
        ]
    )

    public static let cleartextRequest = InvariantDescriptor(
        id: "transport.cleartext-request",
        title: "A request was recorded on a plaintext transport",
        description: "A request.sent, connection.established or stream.opened whose transportSecurity is cleartext, or whose scheme cannot be encrypted. The event-level counterpart to the platform configuration the static rules read.",
        requires: "network.security.forbidCleartext",
        defaultSeverity: .critical,
        limitations: [
            networkLimitation,
            "An event recording neither transportSecurity nor a scheme is inconclusive, never compliant: a producer that omits both has established nothing about the connection.",
            "A transportSecurity of tls is the producer's claim. APEX verified no certificate, no chain and no pinned key.",
        ]
    )

    public static let credentialForwardedAcrossOrigin = InvariantDescriptor(
        id: "transport.credential-forwarded-across-origin",
        title: "A redirect carried the client's credential to another origin",
        description: "A redirect.followed with credentialForwarded and redirectCrossOrigin both true. A credential handed to a host the user never authenticated to is a credential disclosed, and the redirect was chosen by whoever controls the first host.",
        requires: "network.security.forbidCredentialForwardingAcrossOrigin",
        defaultSeverity: .critical,
        limitations: [
            networkLimitation,
            "Both fields are the producer's judgement: APEX holds no host and cannot compare two origins it never saw. A client that does not record the fields reports nothing here, which is not a pass.",
            "The credential's value never enters a trace and is never printed.",
        ]
    )

    public static let redirectDowngrade = InvariantDescriptor(
        id: "transport.redirect-downgrade",
        title: "A redirect moved from an encrypted scheme to a plaintext one",
        description: "A redirect.followed whose redirectFromScheme is https or wss and whose redirectToScheme is http or ws.",
        requires: "network.security.forbidSchemeDowngradeOnRedirect",
        defaultSeverity: .critical,
        limitations: [
            networkLimitation,
            "A redirect with no redirectFromScheme recorded is inconclusive: a downgrade needs both ends to be decided.",
        ]
    )

    public static let redirectChainAbovePolicy = InvariantDescriptor(
        id: "transport.redirect-chain-above-policy",
        title: "An attempt followed more redirects than the contract allows",
        description: "A redirect.followed whose redirectDepth exceeds maximumRedirects. A chain nobody bounded is a request amplifier and, with a cooperating server, a loop.",
        requires: "network.security.maximumRedirects",
        defaultSeverity: .medium,
        limitations: [
            networkLimitation,
            "The depth is read from the event, never counted from repetitions, for the same reason an attempt number is: a truncated trace holds fewer events than the producer emitted.",
        ]
    )

    public static let all: [InvariantDescriptor] = [
        interactionTerminalMissing,
        duplicateCommit,
        commitAfterCancellation,
        operationTerminalMissing,
        terminalReentry,
        duplicateCompletion,
        completionAfterCancellation,
        staleGeneration,
        exclusiveOverlap,
        releaseMissing,
        ownerChangeWithoutTransfer,
        hapticDuplicate,
        hapticAfterCancellation,
        hapticAgainstPreference,
        reducedMotionAlternativeMissing,
        animationTerminalMissing,
        decodedAbovePolicy,
        cacheCostAbovePolicy,
        decodeAboveRequestedSize,
        playbackExclusiveOverlap,
        playbackStaleReadiness,
        playbackRetainedWhileHidden,
        authorizationUseWithoutGrant,
        authorizationUseAfterRevocation,
        authorizationOwnerMismatch,
        retryBudgetExceeded,
        retryExhaustedSilently,
        retryAfterNonRetryableFailure,
        backoffDecreasing,
        backoffBelowMinimum,
        idempotencyKeyMissing,
        duplicateSideEffect,
        deadlineExceeded,
        deadlinePassedWithoutTimeout,
        persistenceTerminalMissing,
        persistenceUnrecovered,
        persistenceDuplicateCommit,
        persistenceOwnerMismatch,
        provenanceInsufficient,
        requiredMetricMissing,
        unsafeMethodRetriedUnkeyed,
        retryAfterNonRetryableStatus,
        correlationIdentifierMissing,
        methodNotAllowed,
        timeoutBudgetExceeded,
        cancellationNotPropagated,
        responseAfterCancellation,
        requestsAbovePolicy,
        circuitNotOpened,
        requestWhileCircuitOpen,
        cacheStaleBeyondLifetime,
        cacheRevalidationMissing,
        cacheOwnerMismatch,
        cacheCoalescingMissing,
        streamHeartbeatOverdue,
        reconnectBackoffDecreasing,
        streamResumptionMissing,
        streamOffsetRegression,
        streamTerminalMissing,
        queueOverflowUnaccounted,
        queueDropReasonMissing,
        queueDropForbidden,
        cleartextRequest,
        credentialForwardedAcrossOrigin,
        redirectDowngrade,
        redirectChainAbovePolicy,
    ]

    /// The network invariants, for `apex network` to report on their own.
    ///
    /// A view over ``all``, not a second registry: an invariant in this list
    /// and not in that one would never be evaluated, and the test that asserts
    /// the two agree is what holds that closed.
    public static let network: [InvariantDescriptor] = [
        unsafeMethodRetriedUnkeyed, retryAfterNonRetryableStatus, correlationIdentifierMissing,
        methodNotAllowed,
        timeoutBudgetExceeded, cancellationNotPropagated, responseAfterCancellation,
        requestsAbovePolicy, circuitNotOpened, requestWhileCircuitOpen,
        cacheStaleBeyondLifetime, cacheRevalidationMissing, cacheOwnerMismatch,
        cacheCoalescingMissing,
        streamHeartbeatOverdue, reconnectBackoffDecreasing, streamResumptionMissing,
        streamOffsetRegression, streamTerminalMissing,
        queueOverflowUnaccounted, queueDropReasonMissing, queueDropForbidden,
        cleartextRequest, credentialForwardedAcrossOrigin, redirectDowngrade,
        redirectChainAbovePolicy,
    ]

    public static let reliability: [InvariantDescriptor] = [
        retryBudgetExceeded, retryExhaustedSilently, retryAfterNonRetryableFailure,
        backoffDecreasing, backoffBelowMinimum, idempotencyKeyMissing, duplicateSideEffect,
        deadlineExceeded, deadlinePassedWithoutTimeout,
        persistenceTerminalMissing, persistenceUnrecovered, persistenceDuplicateCommit,
        persistenceOwnerMismatch,
    ]

    public static func descriptor(_ id: String) -> InvariantDescriptor? {
        all.first { $0.id == id }
    }
}
