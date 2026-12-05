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

    public static let all: [MetricDescriptor] = [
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

    public static let identifiers: Set<String> = Set(all.map(\.id))

    public static func descriptor(_ id: String) -> MetricDescriptor? {
        all.first { $0.id == id }
    }
}
