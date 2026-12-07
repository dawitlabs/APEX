import ApexCore
import ApexPerformance
import Foundation

/// The metrics APEX derives from an interaction trace, and nothing else.
///
/// These are kept apart from `MetricCatalogue.all`, which is the host-process
/// catalogue a benchmark collects. A trace-derived interval is not a host
/// measurement: APEX did not take it, it describes whatever the producer's
/// clock described, and the only thing it establishes is the distance between
/// two events somebody else recorded.
///
/// Every descriptor here states that, because the failure this file exists to
/// prevent is a reader taking `media.readiness.latency` for the time until a
/// video frame appeared on a screen.
public enum ExperienceMetricCatalogue {
    private static let traceLimitation =
        "Derived from two events in a trace APEX did not record. It is the interval between those events on the producer's clock, and nothing more."
    private static let notPixels =
        "An event is not a pixel. This does not establish that anything was displayed, composited or seen."

    public static let interactionResponseLatency = MetricDescriptor(
        id: "interaction.response.latency",
        title: "Interaction start to first recorded response",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            traceLimitation,
            "The response is the first interaction.updated, interaction.committed or animation.started recorded for the same interaction.",
            notPixels,
        ]
    )

    public static let interactionCommitLatency = MetricDescriptor(
        id: "interaction.commit.latency",
        title: "Interaction start to commit",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [traceLimitation, "Absent for an interaction that was cancelled, which is not a slow commit."]
    )

    public static let interactionInterruptionCount = MetricDescriptor(
        id: "interaction.interruption.count",
        title: "Recorded animation interruptions",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            "Counts animation.interrupted events. An interruption is usually the right behaviour when the user acts again, so a change here is a signal rather than a verdict.",
        ]
    )

    public static let staleCompletionCount = MetricDescriptor(
        id: "operation.stale-completion.count",
        title: "Completions of a superseded generation",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Counted only for operations a contract declares as latest-intent. An operation legitimately running concurrently contributes nothing here.",
        ]
    )

    public static let motionTransitionDuration = MetricDescriptor(
        id: "motion.transition.duration",
        title: "Animation start to completion",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            traceLimitation,
            "A short transition is not a smooth one. This says nothing about frame pacing, hitches or what was drawn.",
        ]
    )

    public static let hapticEmissionLatency = MetricDescriptor(
        id: "haptic.emission.latency",
        title: "Feedback request to recorded emission",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            traceLimitation,
            "An emission event is the application's record that it asked for feedback. It is not evidence that a hardware actuator fired, and nothing here describes how the feedback felt.",
        ]
    )

    public static let imageReadinessLatency = MetricDescriptor(
        id: "image.readiness.latency",
        title: "Image request to display readiness",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [traceLimitation, notPixels]
    )

    public static let imageDecodeDuration = MetricDescriptor(
        id: "image.decode.duration",
        title: "Image request to decode completion",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            traceLimitation,
            "Includes any network or disk wait between the request and the decode, because a trace does not separate them unless the producer emitted events for each.",
        ]
    )

    public static let imageDecodedBytes = MetricDescriptor(
        id: "image.decoded.bytes",
        title: "Decoded storage the producer measured",
        unit: .bytes,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Reported by the producer, from decodedBytesMeasured. A modelled figure is never admitted here: see image.decoded.bytes.estimated.",
            "This is one decode's storage as the producer counted it. It is not the process's resident set and not the application's memory use.",
        ]
    )

    public static let imageDecodedBytesEstimated = MetricDescriptor(
        id: "image.decoded.bytes.estimated",
        title: "Decoded storage the producer modelled",
        unit: .bytes,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Modelled, not measured: the observation's provenance is 'estimated' and it is excluded from every statistical summary.",
            "A compressed file's size is not its decoded size. Whatever assumption produced this number is the producer's, and APEX does not know it.",
        ]
    )

    public static let imageCacheAdmittedCost = MetricDescriptor(
        id: "image.cache.admitted.cost",
        title: "Cache cost admitted",
        unit: .bytes,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            "What the application's own cache charged the entry. A configured cache limit is not a process-memory limit, and this number is not an allocation.",
        ]
    )

    public static let mediaReadinessLatency = MetricDescriptor(
        id: "media.readiness.latency",
        title: "Playback request to recorded readiness",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            traceLimitation,
            "Readiness is a callback the player made. It is not evidence that a video frame was decoded, composited or physically displayed.",
        ]
    )

    public static let mediaPlaybackLatency = MetricDescriptor(
        id: "media.playback.latency",
        title: "Playback request to playback start",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [traceLimitation, notPixels]
    )

    public static let mediaInitialBufferingDuration = MetricDescriptor(
        id: "media.buffering.initial.duration",
        title: "Buffering before playback first started",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "The union of buffering intervals that ended at or before the first playback.started. Overlapping intervals are merged, so a nested pair is counted once.",
            "Initial buffering and rebuffering are different measurements and are never summed into one figure.",
        ]
    )

    public static let mediaRebufferingDuration = MetricDescriptor(
        id: "media.buffering.rebuffer.duration",
        title: "Buffering after playback first started",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "The union of buffering intervals that began after the first playback.started, clipped to the session. Overlapping intervals are merged.",
            "A buffering interval with no end event inside the scenario is not counted and makes this metric unavailable rather than smaller.",
        ]
    )

    public static let mediaStallCount = MetricDescriptor(
        id: "media.stall.count",
        title: "Recorded playback stalls",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: ["Counts playback.stalled events. A stall the producer did not emit is not counted and cannot be."]
    )

    public static let mediaSessionDuration = MetricDescriptor(
        id: "media.session.duration",
        title: "Playback session duration",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            "First playback.started to playback.completed, or to the last event in the scenario when the session did not complete.",
            "Wall-clock on the producer's clock, so it includes pauses and rebuffering. It is not media time and not watch time.",
        ]
    )

    public static let mediaRebufferingRatio = MetricDescriptor(
        id: "media.rebuffering.ratio",
        title: "Rebuffering ratio",
        unit: .fraction,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Numerator: media.buffering.rebuffer.duration. Denominator: that duration plus the time playback was actually playing, which is the session duration minus rebuffering and minus every paused interval.",
            "Initial buffering is in neither term: it happened before the session existed.",
            "Unavailable, never zero, unless every event the two terms need is present: a request, a first start, a matched end for every buffering and pause interval, and a session end.",
        ]
    )

    // MARK: reliability
    //
    // There is no reliability *objective* here, and there will not be one.
    // "99.9% of syncs succeed" is a product decision about one product's
    // users, and a figure APEX invented would be quoted as though it had been
    // derived. These are the measurements; the target is a budget the owner
    // declares, judged by the same budget engine as everything else.

    private static let denominatorLimitation =
        "Unavailable, never zero, when the denominator is empty. A ratio over no observations is not 100% and not 0%: it is a question the trace cannot answer."

    public static let operationAttemptCount = MetricDescriptor(
        id: "operation.attempt.count",
        title: "Recorded attempts",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            "Counts operation.started plus operation.retried. An operation retried inside a dependency's own client, with no event recorded for it, contributes one attempt here and the trace cannot know otherwise.",
        ]
    )

    public static let operationRetryCount = MetricDescriptor(
        id: "operation.retry.count",
        title: "Recorded retries",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Counts operation.retried events. Fewer retries is not better in itself: an operation that gave up on the first failure records none.",
        ]
    )

    public static let operationTimeoutCount = MetricDescriptor(
        id: "operation.timeout.count",
        title: "Recorded timeouts",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Counts operation.timed_out events, which are the producer's own account of a deadline it was holding the work to. APEX supplies no deadline.",
        ]
    )

    public static let operationSuccessRatio = MetricDescriptor(
        id: "operation.success.ratio",
        title: "Operations that completed, of those that finished",
        unit: .fraction,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .higherIsBetter,
        limitations: [
            "Numerator: operations with an operation.completed. Denominator: operations with any terminal event — completed, failed, cancelled or timed out.",
            "An operation still in flight when the recording stopped is in neither term. Counting it as a failure would make a truncated trace look like an outage, and counting it as a success would hide one.",
            "A cancellation is in the denominator and not the numerator. A user who changed their mind is not a failure of the product, which is why this number is read beside operation.cancellation.ratio rather than alone.",
            denominatorLimitation,
        ]
    )

    public static let operationCancellationRatio = MetricDescriptor(
        id: "operation.cancellation.ratio",
        title: "Operations the user or system stopped, of those that finished",
        unit: .fraction,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            "Numerator: operations with an operation.cancelled. Same denominator as operation.success.ratio, so the two are read together: a low success ratio with a high cancellation ratio is a product people interrupt, not a product that fails.",
            "Deliberately has no preferred direction. Cancellation is the correct outcome of a user changing their mind, and a product that cannot be interrupted is worse, not better.",
            denominatorLimitation,
        ]
    )

    public static let persistenceDurabilityRatio = MetricDescriptor(
        id: "persistence.commit.ratio",
        title: "Durable writes that committed, of those that finished",
        unit: .fraction,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .higherIsBetter,
        limitations: [
            "Numerator: records with a persistence.committed. Denominator: records with a commit or an interruption. A write still in progress is in neither.",
            "A commit event is the producer saying it believes the write is durable. APEX reads no filesystem, no journal and no device, so this establishes nothing about whether the bytes would survive power loss.",
            denominatorLimitation,
        ]
    )

    public static let recoveryLatency = MetricDescriptor(
        id: "persistence.recovery.latency",
        title: "Interruption to recovery",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            traceLimitation,
            "From persistence.interrupted to the checkpoint.restored or persistence.committed that followed it for the same record. Absent for an interruption nobody recovered from, which is a violation rather than a slow recovery.",
        ]
    )

    // MARK: network

    private static let notAServerMeasurement =
        "Derived from events the client recorded about its own requests. APEX sent nothing and observed no server, so this is not a server-side latency, a throughput figure or a service level."

    public static let networkRequestCount = MetricDescriptor(
        id: "network.request.count",
        title: "Requests the client recorded sending",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            "Counts request.sent events, which is attempts that left the client rather than logical operations. A trace a byte budget truncated holds fewer of them than the producer emitted.",
            notAServerMeasurement,
        ]
    )

    public static let networkRequestLatencyMedian = MetricDescriptor(
        id: "network.request.latency.median",
        title: "Median request to response interval",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            traceLimitation,
            "The nearest-rank median over every request paired with the response after it on one clock. An attempt that never reached a response contributes nothing, so a scenario of timeouts has a flattering median.",
            notAServerMeasurement,
        ]
    )

    public static let networkRequestLatencyP95 = MetricDescriptor(
        id: "network.request.latency.p95",
        title: "95th percentile request to response interval",
        unit: .seconds,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            traceLimitation,
            "Nearest-rank, with no interpolation, so with fewer than twenty pairs it is the slowest one. Reported anyway, with the pair count in its detail, because hiding it would make a thin sample look like an absent one.",
            notAServerMeasurement,
        ]
    )

    public static let networkAmplificationRatio = MetricDescriptor(
        id: "network.retry.amplification.ratio",
        title: "Requests sent per logical operation",
        unit: .fraction,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Requests divided by the operations that sent at least one. One is the floor; three means the dependency received three times the traffic the product thinks it asked for.",
            "An operation that sent nothing is in neither term. An empty denominator is unavailable with the reason named, never 1.",
            notAServerMeasurement,
        ]
    )

    public static let networkCacheHitRatio = MetricDescriptor(
        id: "network.cache.hit.ratio",
        title: "Cache reads answered from cache",
        unit: .fraction,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .higherIsBetter,
        limitations: [
            "Hits and revalidations over hits, revalidations, stale serves and misses. A high ratio is not a correct cache: a cache keyed without the account has an excellent hit ratio.",
            "An empty denominator is unavailable with the reason named, never 0.",
        ]
    )

    public static let networkStaleServeCount = MetricDescriptor(
        id: "network.cache.stale-serve.count",
        title: "Cache reads answered past the freshness lifetime",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .neither,
        limitations: [
            "Serving stale is a feature in an offline-first product and a defect in a product that believes its cache is fresh, so this is a signal rather than a verdict.",
        ]
    )

    public static let networkReconnectCount = MetricDescriptor(
        id: "network.stream.reconnect.count",
        title: "Stream reconnections the client recorded",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Counts stream.reconnected events. It says nothing about why the stream dropped, which is usually the network rather than the application.",
        ]
    )

    public static let networkQueueDropCount = MetricDescriptor(
        id: "network.queue.drop.count",
        title: "Queued entries the client recorded dropping",
        unit: .count,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Counts queue.dropped events. A drop the producer did not record is invisible, so zero here is not evidence that nothing was lost.",
        ]
    )

    public static let networkResponseBytes = MetricDescriptor(
        id: "network.response.bytes",
        title: "Response bytes the client recorded receiving",
        unit: .bytes,
        method: .traceDerived,
        scope: .interactionTrace,
        preference: .lowerIsBetter,
        limitations: [
            "Summed from responseBytes on response.received. It is the producer's own figure for the body it received, not bytes on the wire: it excludes headers, framing and whatever compression saved.",
            notAServerMeasurement,
        ]
    )

    public static let networkBandwidthEstimate = MetricDescriptor(
        id: "network.bandwidth.estimate",
        title: "The client's own bandwidth estimate",
        unit: .count,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .higherIsBetter,
        limitations: [
            "Imported: the producer's estimate, in bits per second, recorded as a count because APEX has no rate unit and will not invent a conversion.",
            "Not a measurement APEX took and never comparable with a host-process figure. How the producer estimated it is the producer's business, and two producers' estimates are not comparable with each other either.",
        ]
    )

    /// Interaction, motion, haptics, images and media playback: the metrics
    /// `Documentation/experience/measurement.md` tabulates, every one the
    /// interval between two recorded events or a ratio of two of those.
    public static let interaction: [MetricDescriptor] = [
        interactionResponseLatency,
        interactionCommitLatency,
        interactionInterruptionCount,
        staleCompletionCount,
        motionTransitionDuration,
        hapticEmissionLatency,
        imageReadinessLatency,
        imageDecodeDuration,
        imageDecodedBytes,
        imageDecodedBytesEstimated,
        imageCacheAdmittedCost,
        mediaReadinessLatency,
        mediaPlaybackLatency,
        mediaInitialBufferingDuration,
        mediaRebufferingDuration,
        mediaStallCount,
        mediaSessionDuration,
        mediaRebufferingRatio,
    ]

    /// Round 10's reliability metrics. `Documentation/reliability/limitations.md`.
    public static let reliability: [MetricDescriptor] = [
        operationAttemptCount,
        operationRetryCount,
        operationTimeoutCount,
        operationSuccessRatio,
        operationCancellationRatio,
        persistenceDurabilityRatio,
        recoveryLatency,
    ]

    /// Round 11's networking metrics. `Documentation/network/limitations.md`.
    /// One of them, `network.bandwidth.estimate`, is the producer's own figure
    /// rather than anything APEX derived, which is why no sentence here says
    /// every metric comes from two events.
    public static let network: [MetricDescriptor] = [
        networkRequestCount,
        networkRequestLatencyMedian,
        networkRequestLatencyP95,
        networkAmplificationRatio,
        networkCacheHitRatio,
        networkStaleServeCount,
        networkReconnectCount,
        networkQueueDropCount,
        networkResponseBytes,
        networkBandwidthEstimate,
    ]

    /// Composed rather than re-listed. Before Round 12 this was the only
    /// listing, and each subset was re-enumerated by hand in the CLI, which is
    /// how three rounds of documentation came to state one subset's count as
    /// the whole catalogue's.
    public static let all: [MetricDescriptor] = interaction + reliability + network

    public static let identifiers: Set<String> = Set(all.map(\.id))

    public static func descriptor(_ id: String) -> MetricDescriptor? {
        all.first { $0.id == id }
    }
}
