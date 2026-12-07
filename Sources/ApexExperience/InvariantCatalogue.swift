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
