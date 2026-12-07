import ApexCore
import ApexPerformance
import Foundation

/// A half-open interval on one clock, in nanoseconds.
struct ClockInterval: Sendable, Equatable {
    var start: Int64
    var end: Int64

    var nanoseconds: Int64 { max(0, end - start) }

    /// Merges overlapping and touching intervals, so a nested or repeated pair
    /// is counted once. Double-counting buffering is the specific defect this
    /// prevents.
    static func merged(_ intervals: [ClockInterval]) -> [ClockInterval] {
        guard !intervals.isEmpty else { return [] }
        let sorted = intervals.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }
        var result: [ClockInterval] = [sorted[0]]
        for interval in sorted.dropFirst() {
            let last = result[result.count - 1]
            if interval.start <= last.end {
                result[result.count - 1] = ClockInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                result.append(interval)
            }
        }
        return result
    }

    static func total(_ intervals: [ClockInterval]) -> Int64 {
        ClockInterval.merged(intervals).reduce(Int64(0)) { $0 + $1.nanoseconds }
    }

    func clipped(to bounds: ClockInterval) -> ClockInterval? {
        let start = max(start, bounds.start)
        let end = min(end, bounds.end)
        guard end > start else { return nil }
        return ClockInterval(start: start, end: end)
    }
}

/// A set of events that belong to one subject, with the clock domains they came
/// from.
struct EventGroup: Sendable {
    var subject: String
    var events: [InteractionEvent]
    var clockIDs: Set<String>

    var isSingleClockDomain: Bool { clockIDs.count == 1 }
    var clockID: String? { clockIDs.count == 1 ? clockIDs.first : nil }

    func first(_ kind: InteractionEventKind) -> InteractionEvent? {
        events.first { $0.kind == kind }
    }

    func all(_ kinds: Set<InteractionEventKind>) -> [InteractionEvent] {
        events.filter { kinds.contains($0.kind) }
    }

    func count(_ kind: InteractionEventKind) -> Int {
        events.reduce(0) { $0 + ($1.kind == kind ? 1 : 0) }
    }
}

/// Groups a scenario's events by subject, once, in deterministic order.
///
/// Built once per scenario and shared by the verifier and the measurement
/// derivation, because walking the events twice is how one event gets counted
/// twice.
struct ScenarioIndex: Sendable {
    let scenario: InteractionScenario
    let orderedEvents: [InteractionEvent]
    let interactions: [EventGroup]
    let operations: [EventGroup]
    let resources: [EventGroup]
    /// Durable records, grouped by the record id a persistence event names.
    let records: [EventGroup]
    /// Grants, revocations and uses, grouped by the scope they name.
    let authorizations: [EventGroup]
    /// Cache events, grouped by the digest of the key they name. Grouped here
    /// rather than in the network verifier so that the verifier and the metric
    /// derivation read one grouping, for the same reason every other subject
    /// is grouped once.
    let cacheKeys: [EventGroup]
    /// Events with no subject identity at all, such as visibility changes.
    let unattributed: [InteractionEvent]
    let clockKinds: [String: ClockKind]

    init(scenario: InteractionScenario) {
        self.scenario = scenario
        var kinds: [String: ClockKind] = [:]
        for clock in scenario.clocks { kinds[clock.id] = clock.kind }
        clockKinds = kinds

        // One canonical order for reporting: clock domain, then time inside it.
        // Events from two domains are never interleaved, because nothing
        // establishes an ordering between two clocks.
        var ordered: [InteractionEvent] = []
        for bucket in scenario.eventsByClock() {
            ordered += bucket.events
        }
        orderedEvents = ordered

        interactions = ScenarioIndex.group(ordered) { $0.interactionID }
        operations = ScenarioIndex.group(ordered) { $0.operationID }
        resources = ScenarioIndex.group(ordered) { $0.resourceID }
        records = ScenarioIndex.group(ordered) { $0.recordID }
        authorizations = ScenarioIndex.group(ordered) { $0.authorizationScope }
        cacheKeys = ScenarioIndex.group(ordered) { $0.attributes?.network?.cacheKeyDigest }
        unattributed = ordered.filter {
            $0.interactionID == nil && $0.operationID == nil && $0.resourceID == nil
        }
    }

    private static func group(
        _ events: [InteractionEvent],
        by key: (InteractionEvent) -> String?
    ) -> [EventGroup] {
        var buckets: [String: [InteractionEvent]] = [:]
        var order: [String] = []
        for event in events {
            guard let subject = key(event) else { continue }
            if buckets[subject] == nil { order.append(subject) }
            buckets[subject, default: []].append(event)
        }
        return order.sorted().map { subject in
            let group = buckets[subject] ?? []
            return EventGroup(
                subject: subject,
                events: group,
                clockIDs: Set(group.map(\.clockID))
            )
        }
    }

    func clockSupportsDurations(_ clockID: String) -> Bool {
        (clockKinds[clockID] ?? .unspecified).supportsDurations
    }

    /// The playback sessions in the scenario, keyed by the operation or
    /// interaction the producer attached playback events to.
    var playbackSubjects: [EventGroup] {
        let playbackKinds: Set<InteractionEventKind> = [
            .playbackRequested, .playbackItemPrepared, .playbackReady, .playbackStarted,
            .playbackPaused, .playbackResumed, .playbackStalled, .playbackBufferingStarted,
            .playbackBufferingEnded, .playbackCompleted, .playbackItemReplaced,
        ]
        let candidates = operations.isEmpty ? interactions : operations
        return candidates.filter { group in
            group.events.contains { playbackKinds.contains($0.kind) }
        }
    }
}

/// Derives the interaction metrics from one scenario's events.
///
/// Every number here is the distance between two events somebody else recorded.
/// Where an event the definition needs is absent, the observation is
/// `unavailable` and says which event was missing: a measurement nobody took is
/// never written down as zero.
public enum ScenarioMeasurement {
    /// How several subjects in one scenario become one number.
    ///
    /// Latency metrics report the worst subject, which is what a budget on a
    /// scenario should hold: a screen where one image of twelve took four
    /// seconds is a screen that took four seconds. Counters sum. The detail on
    /// each observation names how many subjects contributed.
    public static func derive(
        scenario: InteractionScenario,
        contract: ScenarioContract?
    ) -> [MetricObservation] {
        let index = ScenarioIndex(scenario: scenario)
        var observations: [MetricObservation] = []

        observations.append(interactionResponse(index))
        observations.append(interactionCommit(index))
        observations.append(counter(
            descriptor: ExperienceMetricCatalogue.interactionInterruptionCount,
            total: index.orderedEvents.reduce(0) { $0 + ($1.kind == .animationInterrupted ? 1 : 0) }
        ))
        observations.append(staleCompletions(index, contract: contract))
        observations.append(worstInterval(
            index,
            descriptor: ExperienceMetricCatalogue.motionTransitionDuration,
            groups: index.interactions + index.operations,
            from: .animationStarted,
            to: .animationCompleted
        ))
        observations.append(worstInterval(
            index,
            descriptor: ExperienceMetricCatalogue.hapticEmissionLatency,
            groups: index.interactions,
            from: .hapticRequested,
            to: .hapticEmitted
        ))
        observations.append(worstInterval(
            index,
            descriptor: ExperienceMetricCatalogue.imageReadinessLatency,
            groups: index.operations.isEmpty ? index.interactions : index.operations,
            from: .imageRequested,
            to: .imageDisplayReady
        ))
        observations.append(worstInterval(
            index,
            descriptor: ExperienceMetricCatalogue.imageDecodeDuration,
            groups: index.operations.isEmpty ? index.interactions : index.operations,
            from: .imageRequested,
            to: .imageDecoded
        ))
        observations.append(imageDecodedBytes(index))
        observations.append(imageDecodedBytesEstimated(index))
        observations.append(imageCacheAdmittedCost(index))
        observations += playback(index)
        observations += reliability(index)
        observations += network(index)
        return observations
    }

    // MARK: network

    /// Request counts, the latency distribution, the amplification and cache
    /// ratios, and the counters a network reading reports.
    ///
    /// Two rules run through all of it. **A ratio's denominator is validated**,
    /// so a ratio over no observations is `unavailable` with the reason named
    /// rather than 1.0 or 0.0. And **a latency pair is only ever formed inside
    /// one clock domain**: a request on one clock and a response on another
    /// have no established interval between them, and pairing them would
    /// produce a duration nobody measured.
    private static func network(_ index: ScenarioIndex) -> [MetricObservation] {
        var observations: [MetricObservation] = []
        let events = index.orderedEvents

        let sends = events.filter { $0.kind == .requestSent }
        let responses = events.filter { $0.kind == .responseReceived }
        observations.append(counter(descriptor: ExperienceMetricCatalogue.networkRequestCount, total: sends.count))

        observations += requestLatency(index)

        let sendingOperations = index.operations.filter { $0.count(.requestSent) > 0 }
        observations.append(amplification(sends: sends.count, operations: sendingOperations.count))

        let hits = events.reduce(0) { $0 + ($1.kind == .cacheHit ? 1 : 0) }
        let revalidated = events.reduce(0) { $0 + ($1.kind == .cacheRevalidated ? 1 : 0) }
        let stale = events.reduce(0) { $0 + ($1.kind == .cacheStaleServed ? 1 : 0) }
        let misses = events.reduce(0) { $0 + ($1.kind == .cacheMiss ? 1 : 0) }
        observations.append(cacheHitRatio(hits: hits, revalidated: revalidated, stale: stale, misses: misses))
        observations.append(counter(descriptor: ExperienceMetricCatalogue.networkStaleServeCount, total: stale))

        observations.append(counter(
            descriptor: ExperienceMetricCatalogue.networkReconnectCount,
            total: events.reduce(0) { $0 + ($1.kind == .streamReconnected ? 1 : 0) }
        ))
        observations.append(counter(
            descriptor: ExperienceMetricCatalogue.networkQueueDropCount,
            total: events.reduce(0) { $0 + ($1.kind == .queueDropped ? 1 : 0) }
        ))

        observations.append(responseBytes(responses))
        observations.append(bandwidthEstimate(events))
        return observations
    }

    /// The median and 95th percentile of every request paired with the
    /// response that answered it.
    ///
    /// A request is paired with the first response for the same operation,
    /// later on the same clock, and before the next request of that operation:
    /// without that last condition a retried operation's first request would
    /// be paired with the response to its third attempt, which is a latency
    /// nobody waited.
    private static func requestLatency(_ index: ScenarioIndex) -> [MetricObservation] {
        let median = ExperienceMetricCatalogue.networkRequestLatencyMedian
        let p95 = ExperienceMetricCatalogue.networkRequestLatencyP95
        var intervals: [Int64] = []
        var crossedClocks = 0

        for group in index.operations {
            let sends = group.all([.requestSent]).sorted(by: LifecycleVerifier.earlier)
            guard !sends.isEmpty else { continue }
            let responses = group.all([.responseReceived])
            for position in sends.indices {
                let send = sends[position]
                let nextSend = position + 1 < sends.count ? sends[position + 1] : nil
                let answer = responses.first { candidate in
                    guard candidate.clockID == send.clockID else { return false }
                    guard candidate.sequence > send.sequence else { return false }
                    guard let nextSend, nextSend.clockID == send.clockID else { return true }
                    return candidate.sequence < nextSend.sequence
                }
                guard let answer else {
                    if responses.contains(where: { $0.clockID != send.clockID && $0.sequence > send.sequence }) {
                        crossedClocks += 1
                    }
                    continue
                }
                let interval = answer.timestampNanoseconds - send.timestampNanoseconds
                guard interval >= 0 else { continue }
                intervals.append(interval)
            }
        }

        guard !intervals.isEmpty else {
            let reason = crossedClocks > 0
                ? "no request is paired with a response on its own clock domain; \(crossedClocks) response(s) sit on another, so the interval between them is not a duration APEX can compare"
                : "the scenario records no request.sent answered by a response.received, so there is no interval to summarise"
            return [
                MetricObservation.absent(descriptor: median, provenance: .unavailable, detail: reason),
                MetricObservation.absent(descriptor: p95, provenance: .unavailable, detail: reason),
            ]
        }

        let sorted = intervals.sorted()
        var detail = "over \(sorted.count) request/response pair(s), nearest-rank with no interpolation"
        if crossedClocks > 0 {
            detail += "; \(crossedClocks) further response(s) were left out because they sit on another clock domain"
        }
        return [
            percentile(descriptor: median, sorted: sorted, fraction: 0.5, detail: detail),
            percentile(descriptor: p95, sorted: sorted, fraction: 0.95, detail: detail),
        ]
    }

    /// Nearest-rank percentile, which needs no interpolation and therefore
    /// invents no value that was not observed.
    private static func percentile(
        descriptor: MetricDescriptor,
        sorted: [Int64],
        fraction: Double,
        detail: String
    ) -> MetricObservation {
        let rank = Int((fraction * Double(sorted.count)).rounded(.up))
        let index = min(max(rank - 1, 0), sorted.count - 1)
        let seconds = Double(sorted[index]) / 1_000_000_000
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .derived,
            value: seconds,
            detail: detail
        )
    }

    private static func amplification(sends: Int, operations: Int) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.networkAmplificationRatio
        guard operations > 0 else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "no operation in the scenario recorded sending a request, so the denominator is empty and the ratio is not 1"
            )
        }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .derived,
            value: Double(sends) / Double(operations),
            detail: "\(sends) request(s) across \(operations) operation(s) that sent at least one"
        )
    }

    private static func cacheHitRatio(
        hits: Int,
        revalidated: Int,
        stale: Int,
        misses: Int
    ) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.networkCacheHitRatio
        let denominator = hits + revalidated + stale + misses
        guard denominator > 0 else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "the scenario records no cache lookup at all, so the denominator is empty and the ratio is not 0"
            )
        }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .derived,
            value: Double(hits + revalidated) / Double(denominator),
            detail: "\(hits) hit(s) and \(revalidated) revalidation(s) of \(denominator) lookup(s); \(stale) stale serve(s) count against it"
        )
    }

    private static func responseBytes(_ responses: [InteractionEvent]) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.networkResponseBytes
        let reported = responses.compactMap { $0.attributes?.network?.responseBytes }
        guard !reported.isEmpty else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: responses.isEmpty
                    ? "the scenario records no response.received"
                    : "none of the \(responses.count) response(s) carries responseBytes, and an unreported size is not zero bytes"
            )
        }
        let total = reported.reduce(0, +)
        var detail = "summed over \(reported.count) response(s)"
        if reported.count < responses.count {
            detail += "; \(responses.count - reported.count) further response(s) carry no responseBytes and are not counted as zero"
        }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .derived,
            value: Double(total),
            detail: detail
        )
    }

    /// The producer's own bandwidth estimate, as a median over however many it
    /// recorded.
    ///
    /// A median rather than the last or the best one: the last is whatever the
    /// recording happened to stop after, and the best is the most flattering.
    /// It stays `imported` and `external_tool` throughout, because APEX
    /// measured no throughput and two producers' estimates are not comparable
    /// with each other either.
    private static func bandwidthEstimate(_ events: [InteractionEvent]) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.networkBandwidthEstimate
        let estimates = events.compactMap { $0.attributes?.network?.bandwidthEstimateBitsPerSecond }.sorted()
        guard !estimates.isEmpty else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "no event carries bandwidthEstimateBitsPerSecond; APEX estimates no bandwidth of its own"
            )
        }
        let index = (estimates.count - 1) / 2
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: Double(estimates[index]),
            detail: "the producer's own estimate in bits per second, median of \(estimates.count) recorded value(s)"
        )
    }

    // MARK: reliability

    /// Attempt and outcome counters, the two outcome ratios and the recovery
    /// interval.
    ///
    /// The ratios' denominators are validated rather than assumed: an
    /// operation with no terminal event is in neither term, and an empty
    /// denominator makes the metric `unavailable` with the reason named. A
    /// ratio over nothing is not 100%.
    private static func reliability(_ index: ScenarioIndex) -> [MetricObservation] {
        var observations: [MetricObservation] = []
        let events = index.orderedEvents

        observations.append(counter(
            descriptor: ExperienceMetricCatalogue.operationAttemptCount,
            total: events.reduce(0) { $0 + (($1.kind == .operationStarted || $1.kind == .operationRetried) ? 1 : 0) }
        ))
        observations.append(counter(
            descriptor: ExperienceMetricCatalogue.operationRetryCount,
            total: events.reduce(0) { $0 + ($1.kind == .operationRetried ? 1 : 0) }
        ))
        observations.append(counter(
            descriptor: ExperienceMetricCatalogue.operationTimeoutCount,
            total: events.reduce(0) { $0 + ($1.kind == .operationTimedOut ? 1 : 0) }
        ))

        let finished = index.operations.filter { group in
            group.events.contains { $0.kind.isOperationTerminal }
        }
        let completed = finished.filter { $0.count(.operationCompleted) > 0 }.count
        let cancelled = finished.filter { $0.count(.operationCancelled) > 0 }.count
        let inFlight = index.operations.count - finished.count
        observations.append(ratio(
            descriptor: ExperienceMetricCatalogue.operationSuccessRatio,
            numerator: completed,
            denominator: finished.count,
            subject: "operation",
            inFlight: inFlight
        ))
        observations.append(ratio(
            descriptor: ExperienceMetricCatalogue.operationCancellationRatio,
            numerator: cancelled,
            denominator: finished.count,
            subject: "operation",
            inFlight: inFlight
        ))

        let settled = index.records.filter { group in
            group.count(.persistenceCommitted) > 0 || group.count(.persistenceInterrupted) > 0
        }
        observations.append(ratio(
            descriptor: ExperienceMetricCatalogue.persistenceDurabilityRatio,
            numerator: settled.filter { $0.count(.persistenceCommitted) > 0 }.count,
            denominator: settled.count,
            subject: "record",
            inFlight: index.records.count - settled.count
        ))
        observations.append(recoveryLatency(index))
        return observations
    }

    /// A ratio, or `unavailable` naming the empty denominator.
    private static func ratio(
        descriptor: MetricDescriptor,
        numerator: Int,
        denominator: Int,
        subject: String,
        inFlight: Int
    ) -> MetricObservation {
        guard denominator > 0 else {
            let unfinished = inFlight > 0
                ? "\(inFlight) \(subject)(s) are recorded and none reached a terminal event, so the denominator is empty"
                : "the scenario records no \(subject) that reached a terminal event, so the denominator is empty"
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: unfinished
            )
        }
        var detail = "\(numerator) of \(denominator) \(subject)(s) that reached a terminal event"
        if inFlight > 0 {
            detail += "; \(inFlight) still in flight when the recording stopped and in neither term"
        }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: Double(numerator) / Double(denominator),
            detail: detail
        )
    }

    private static func recoveryLatency(_ index: ScenarioIndex) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.recoveryLatency
        var worst: Int64?
        var contributing = 0
        var unrecovered = 0

        for group in index.records {
            for interruption in group.all([.persistenceInterrupted]) {
                contributing += 1
                let recovery = group.events
                    .filter {
                        $0.clockID == interruption.clockID
                            && $0.timestampNanoseconds >= interruption.timestampNanoseconds
                            && ($0.kind == .checkpointRestored || $0.kind == .persistenceCommitted)
                    }
                    .min { $0.timestampNanoseconds < $1.timestampNanoseconds }
                guard let recovery else {
                    unrecovered += 1
                    continue
                }
                let elapsed = recovery.timestampNanoseconds - interruption.timestampNanoseconds
                if worst == nil || elapsed > worst! { worst = elapsed }
            }
        }

        guard let worst else {
            let reason = contributing == 0
                ? "the scenario records no persistence.interrupted, so there is no recovery to measure"
                : "\(unrecovered) interruption(s) were never followed by a checkpoint.restored or a later commit, which is a violation rather than a slow recovery"
            return MetricObservation.absent(descriptor: descriptor, provenance: .unavailable, detail: reason)
        }
        var detail = "worst of \(contributing - unrecovered) recovered interruption(s)"
        if unrecovered > 0 { detail += "; \(unrecovered) never recovered and are excluded" }
        return seconds(descriptor: descriptor, nanoseconds: worst, detail: detail)
    }

    // MARK: interaction

    private static func interactionResponse(_ index: ScenarioIndex) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.interactionResponseLatency
        let responseKinds: Set<InteractionEventKind> = [
            .interactionUpdated, .interactionCommitted, .animationStarted,
        ]
        var worst: Double?
        var contributing = 0
        var missing = 0
        var crossDomain = 0
        var nonMonotonic = 0

        for group in index.interactions {
            guard let start = group.first(.interactionStarted) else { continue }
            contributing += 1
            guard group.isSingleClockDomain else {
                crossDomain += 1
                continue
            }
            guard index.clockSupportsDurations(start.clockID) else {
                nonMonotonic += 1
                continue
            }
            let responses = group.events.filter {
                responseKinds.contains($0.kind) && $0.timestampNanoseconds >= start.timestampNanoseconds
            }
            guard let response = responses.first else {
                missing += 1
                continue
            }
            let seconds = Double(response.timestampNanoseconds - start.timestampNanoseconds) / 1_000_000_000
            worst = max(worst ?? seconds, seconds)
        }

        return aggregate(
            descriptor: descriptor,
            value: worst,
            contributing: contributing,
            missing: missing,
            crossDomain: crossDomain,
            nonMonotonic: nonMonotonic,
            subjectLabel: "interaction",
            missingDescription: "no interaction.updated, interaction.committed or animation.started was recorded after the start"
        )
    }

    private static func interactionCommit(_ index: ScenarioIndex) -> MetricObservation {
        worstInterval(
            index,
            descriptor: ExperienceMetricCatalogue.interactionCommitLatency,
            groups: index.interactions,
            from: .interactionStarted,
            to: .interactionCommitted
        )
    }

    private static func staleCompletions(
        _ index: ScenarioIndex,
        contract: ScenarioContract?
    ) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.staleCompletionCount
        guard let contract else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "no contract applies, so no operation declares latest-intent ownership and nothing can be stale"
            )
        }
        let latestIntent = contract.operations.filter { $0.ownership == .latestIntent }
        guard !latestIntent.isEmpty else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "the contract declares no latest-intent operation, so a completion cannot be stale"
            )
        }
        let stale = LifecycleVerifier.staleCompletionEvents(index: index, contract: contract)
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: Double(stale.count),
            detail: "counted over \(latestIntent.count) latest-intent operation contract(s)"
        )
    }

    // MARK: images

    private static func imageDecodedBytes(_ index: ScenarioIndex) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.imageDecodedBytes
        let values = index.orderedEvents.compactMap { event -> Int? in
            guard event.kind == .imageDecoded else { return nil }
            return event.attributes?.decodedBytesMeasured
        }
        guard let worst = values.max() else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "no image.decoded event carried decodedBytesMeasured"
            )
        }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: Double(worst),
            detail: "largest of \(values.count) measured decode(s)"
        )
    }

    private static func imageDecodedBytesEstimated(_ index: ScenarioIndex) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.imageDecodedBytesEstimated
        let values = index.orderedEvents.compactMap { event -> Int? in
            guard event.kind == .imageDecoded else { return nil }
            return event.attributes?.decodedBytesEstimated
        }
        guard let worst = values.max() else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "no image.decoded event carried decodedBytesEstimated"
            )
        }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .estimated,
            value: Double(worst),
            detail: "largest of \(values.count) modelled decode(s); excluded from every statistical summary because it was not measured"
        )
    }

    private static func imageCacheAdmittedCost(_ index: ScenarioIndex) -> MetricObservation {
        let descriptor = ExperienceMetricCatalogue.imageCacheAdmittedCost
        let values = index.orderedEvents.compactMap { event -> Int? in
            guard event.kind == .imageCacheAdmitted else { return nil }
            return event.attributes?.cacheCostBytes
        }
        guard let worst = values.max() else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "no image.cache.admitted event carried cacheCostBytes"
            )
        }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: Double(worst),
            detail: "largest of \(values.count) admitted entry cost(s), as the application's cache counted them"
        )
    }

    // MARK: playback

    private static func playback(_ index: ScenarioIndex) -> [MetricObservation] {
        let sessions = index.playbackSubjects
        var observations: [MetricObservation] = []

        observations.append(worstInterval(
            index,
            descriptor: ExperienceMetricCatalogue.mediaReadinessLatency,
            groups: sessions,
            from: .playbackRequested,
            to: .playbackReady
        ))
        observations.append(worstInterval(
            index,
            descriptor: ExperienceMetricCatalogue.mediaPlaybackLatency,
            groups: sessions,
            from: .playbackRequested,
            to: .playbackStarted
        ))
        observations.append(counter(
            descriptor: ExperienceMetricCatalogue.mediaStallCount,
            total: index.orderedEvents.reduce(0) { $0 + ($1.kind == .playbackStalled ? 1 : 0) }
        ))

        guard sessions.count == 1, let session = sessions.first else {
            let reason = sessions.isEmpty
                ? "the scenario records no playback session"
                : "the scenario records \(sessions.count) playback sessions; buffering and a session ratio are defined for one session at a time and are not summed across sessions"
            observations.append(MetricObservation.absent(
                descriptor: ExperienceMetricCatalogue.mediaInitialBufferingDuration,
                provenance: .unavailable, detail: reason
            ))
            observations.append(MetricObservation.absent(
                descriptor: ExperienceMetricCatalogue.mediaRebufferingDuration,
                provenance: .unavailable, detail: reason
            ))
            observations.append(MetricObservation.absent(
                descriptor: ExperienceMetricCatalogue.mediaSessionDuration,
                provenance: .unavailable, detail: reason
            ))
            observations.append(MetricObservation.absent(
                descriptor: ExperienceMetricCatalogue.mediaRebufferingRatio,
                provenance: .unavailable, detail: reason
            ))
            return observations
        }

        observations += sessionMeasurements(index: index, session: session)
        return observations
    }

    private static func sessionMeasurements(
        index: ScenarioIndex,
        session: EventGroup
    ) -> [MetricObservation] {
        let initial = ExperienceMetricCatalogue.mediaInitialBufferingDuration
        let rebuffer = ExperienceMetricCatalogue.mediaRebufferingDuration
        let duration = ExperienceMetricCatalogue.mediaSessionDuration
        let ratio = ExperienceMetricCatalogue.mediaRebufferingRatio

        guard session.isSingleClockDomain, let clockID = session.clockID else {
            let reason = "the session's events span \(session.clockIDs.count) clock domains, and APEX does not order two clocks against each other"
            return [initial, rebuffer, duration, ratio].map {
                MetricObservation.absent(descriptor: $0, provenance: .unavailable, detail: reason)
            }
        }
        guard index.clockSupportsDurations(clockID) else {
            let reason = "clock '\(clockID)' is declared \((index.clockKinds[clockID] ?? .unspecified).rawValue), which can step backwards, so no interval taken from it is a duration"
            return [initial, rebuffer, duration, ratio].map {
                MetricObservation.absent(descriptor: $0, provenance: .unsupported, detail: reason)
            }
        }

        guard let firstStart = session.first(.playbackStarted) else {
            let reason = "the session records no playback.started, so there is no session to measure and no boundary between initial buffering and rebuffering"
            return [initial, rebuffer, duration, ratio].map {
                MetricObservation.absent(descriptor: $0, provenance: .unavailable, detail: reason)
            }
        }
        let startedAt = firstStart.timestampNanoseconds
        let completion = session.first(.playbackCompleted)
        let lastEventAt = session.events.map(\.timestampNanoseconds).max() ?? startedAt
        let endsAt = completion?.timestampNanoseconds ?? lastEventAt

        let buffering = pairedIntervals(
            session.events,
            opening: .playbackBufferingStarted,
            closing: .playbackBufferingEnded,
            fallbackEnd: nil
        )
        let pauses = pairedIntervals(
            session.events,
            opening: .playbackPaused,
            closing: .playbackResumed,
            fallbackEnd: completion != nil ? endsAt : nil
        )

        // Initial buffering is what ended at or before the first start;
        // rebuffering is what began after it. An interval that straddles the
        // boundary is split at the start, so neither figure borrows from the
        // other.
        var initialIntervals: [ClockInterval] = []
        var rebufferIntervals: [ClockInterval] = []
        for interval in buffering.intervals {
            if interval.end <= startedAt {
                initialIntervals.append(interval)
                continue
            }
            if interval.start >= startedAt {
                rebufferIntervals.append(interval)
                continue
            }
            initialIntervals.append(ClockInterval(start: interval.start, end: startedAt))
            rebufferIntervals.append(ClockInterval(start: startedAt, end: interval.end))
        }

        let sessionBounds = ClockInterval(start: startedAt, end: endsAt)
        let clippedRebuffer = rebufferIntervals.compactMap { $0.clipped(to: sessionBounds) }
        let clippedPauses = pauses.intervals.compactMap { $0.clipped(to: sessionBounds) }

        var observations: [MetricObservation] = []

        if buffering.unmatchedClosings > 0 {
            observations.append(MetricObservation.absent(
                descriptor: rebuffer,
                provenance: .unavailable,
                detail: "\(buffering.unmatchedClosings) playback.buffering.ended event(s) have no matching playback.buffering.started, so the events do not describe intervals APEX can total"
            ))
            return observations + [
                MetricObservation.absent(
                    descriptor: initial,
                    provenance: .unavailable,
                    detail: "the buffering events in this scenario do not pair"
                ),
                MetricObservation.absent(
                    descriptor: duration,
                    provenance: .unavailable,
                    detail: "the buffering events in this scenario do not pair"
                ),
                MetricObservation.absent(
                    descriptor: ratio,
                    provenance: .unavailable,
                    detail: "the buffering events in this scenario do not pair"
                ),
            ]
        }
        if buffering.unmatchedOpenings > 0 {
            let detail = "\(buffering.unmatchedOpenings) playback.buffering.started event(s) have no matching playback.buffering.ended inside the scenario. An unterminated interval is not counted, and counting the rest would report a smaller figure than the truth"
            observations.append(MetricObservation.absent(descriptor: initial, provenance: .unavailable, detail: detail))
            observations.append(MetricObservation.absent(descriptor: rebuffer, provenance: .unavailable, detail: detail))
        } else {
            observations.append(seconds(
                descriptor: initial,
                nanoseconds: ClockInterval.total(initialIntervals),
                detail: "\(ClockInterval.merged(initialIntervals).count) merged interval(s) ending at or before the first playback.started"
            ))
            observations.append(seconds(
                descriptor: rebuffer,
                nanoseconds: ClockInterval.total(clippedRebuffer),
                detail: "\(ClockInterval.merged(clippedRebuffer).count) merged interval(s) after the first playback.started, clipped to the session"
            ))
        }

        observations.append(seconds(
            descriptor: duration,
            nanoseconds: sessionBounds.nanoseconds,
            detail: completion != nil
                ? "first playback.started to playback.completed"
                : "first playback.started to the last event in the scenario; the session did not complete"
        ))

        observations.append(rebufferingRatio(
            descriptor: ratio,
            sessionBounds: sessionBounds,
            rebuffer: clippedRebuffer,
            pauses: clippedPauses,
            hasRequest: session.first(.playbackRequested) != nil,
            completed: completion != nil,
            unmatchedBuffering: buffering.unmatchedOpenings,
            unmatchedPauses: pauses.unmatchedOpenings
        ))
        return observations
    }

    private static func rebufferingRatio(
        descriptor: MetricDescriptor,
        sessionBounds: ClockInterval,
        rebuffer: [ClockInterval],
        pauses: [ClockInterval],
        hasRequest: Bool,
        completed: Bool,
        unmatchedBuffering: Int,
        unmatchedPauses: Int
    ) -> MetricObservation {
        var missing: [String] = []
        if !hasRequest { missing.append("a playback.requested") }
        if !completed { missing.append("a playback.completed") }
        if unmatchedBuffering > 0 {
            missing.append("\(unmatchedBuffering) matched playback.buffering.ended event(s)")
        }
        if unmatchedPauses > 0 {
            missing.append("\(unmatchedPauses) matched playback.resumed event(s)")
        }
        guard missing.isEmpty else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "the ratio needs every event in both of its terms, and the scenario is missing \(missing.joined(separator: ", "))"
            )
        }

        let rebufferNanoseconds = ClockInterval.total(rebuffer)
        let notPlaying = ClockInterval.total(rebuffer + pauses)
        let playingNanoseconds = max(0, sessionBounds.nanoseconds - notPlaying)
        let denominator = rebufferNanoseconds + playingNanoseconds
        guard denominator > 0 else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "the session neither played nor rebuffered for any measurable time, so the ratio has a zero denominator and is undefined rather than zero"
            )
        }
        let value = Double(rebufferNanoseconds) / Double(denominator)
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: value,
            detail: "rebuffering \(nanosecondsText(rebufferNanoseconds)) over rebuffering plus playing \(nanosecondsText(denominator)); paused time \(nanosecondsText(ClockInterval.total(pauses))) is in neither term"
        )
    }

    // MARK: helpers

    struct PairedIntervals {
        var intervals: [ClockInterval]
        var unmatchedOpenings: Int
        /// A close with nothing open. Reported rather than dropped: it means
        /// the producer's events do not describe what it thinks they describe.
        var unmatchedClosings: Int = 0
    }

    /// Pairs each opening event with the next closing event after it.
    ///
    /// An opening with no closing is counted, never silently closed at the end
    /// of the scenario: a buffering interval that never ended is missing
    /// evidence, and guessing its end would report a duration nobody measured.
    /// A `fallbackEnd` is supplied only where the semantics genuinely allow it,
    /// as a pause does when the session ended while still paused.
    static func pairedIntervals(
        _ events: [InteractionEvent],
        opening: InteractionEventKind,
        closing: InteractionEventKind,
        fallbackEnd: Int64?
    ) -> PairedIntervals {
        // Openings nest: a producer that reports buffering starting twice
        // before it ends is describing one interval, and the interval ends at
        // the matching close. Taking the first close instead would end it early
        // and report less buffering than the events describe, which is the one
        // direction this number must never be wrong in.
        var intervals: [ClockInterval] = []
        var unmatchedOpenings = 0
        var unmatchedClosings = 0
        var depth = 0
        var openAt: Int64?
        for event in events {
            if event.kind == opening {
                if depth == 0 { openAt = event.timestampNanoseconds }
                depth += 1
                continue
            }
            if event.kind == closing {
                guard depth > 0 else {
                    unmatchedClosings += 1
                    continue
                }
                depth -= 1
                if depth == 0, let start = openAt {
                    intervals.append(ClockInterval(start: start, end: event.timestampNanoseconds))
                    openAt = nil
                }
            }
        }
        if let start = openAt {
            if let fallbackEnd, fallbackEnd >= start {
                intervals.append(ClockInterval(start: start, end: fallbackEnd))
            } else {
                unmatchedOpenings += depth
            }
        }
        return PairedIntervals(
            intervals: intervals,
            unmatchedOpenings: unmatchedOpenings,
            unmatchedClosings: unmatchedClosings
        )
    }

    private static func nanosecondsText(_ value: Int64) -> String {
        String(format: "%.6fs", Double(value) / 1_000_000_000)
    }

    private static func seconds(
        descriptor: MetricDescriptor,
        nanoseconds: Int64,
        detail: String
    ) -> MetricObservation {
        MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: Double(nanoseconds) / 1_000_000_000,
            detail: detail
        )
    }

    private static func counter(descriptor: MetricDescriptor, total: Int) -> MetricObservation {
        MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: Double(total),
            detail: "counted from the scenario's own events"
        )
    }

    /// The worst interval between two event kinds, over every subject that has
    /// the opening event.
    static func worstInterval(
        _ index: ScenarioIndex,
        descriptor: MetricDescriptor,
        groups: [EventGroup],
        from opening: InteractionEventKind,
        to closing: InteractionEventKind
    ) -> MetricObservation {
        var worst: Double?
        var contributing = 0
        var missing = 0
        var crossDomain = 0
        var nonMonotonic = 0

        for group in groups {
            guard let start = group.first(opening) else { continue }
            contributing += 1
            guard group.isSingleClockDomain else {
                crossDomain += 1
                continue
            }
            guard index.clockSupportsDurations(start.clockID) else {
                nonMonotonic += 1
                continue
            }
            let candidates = group.events.filter {
                $0.kind == closing && $0.timestampNanoseconds >= start.timestampNanoseconds
            }
            guard let end = candidates.first else {
                missing += 1
                continue
            }
            let value = Double(end.timestampNanoseconds - start.timestampNanoseconds) / 1_000_000_000
            worst = max(worst ?? value, value)
        }

        return aggregate(
            descriptor: descriptor,
            value: worst,
            contributing: contributing,
            missing: missing,
            crossDomain: crossDomain,
            nonMonotonic: nonMonotonic,
            subjectLabel: "subject",
            missingDescription: "no \(closing.rawValue) was recorded after the \(opening.rawValue)"
        )
    }

    private static func aggregate(
        descriptor: MetricDescriptor,
        value: Double?,
        contributing: Int,
        missing: Int,
        crossDomain: Int,
        nonMonotonic: Int,
        subjectLabel: String,
        missingDescription: String
    ) -> MetricObservation {
        guard contributing > 0 else {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "no \(subjectLabel) in this scenario recorded the event this metric starts from"
            )
        }
        if nonMonotonic == contributing {
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unsupported,
                detail: "every contributing \(subjectLabel) is timestamped on a clock that can step backwards, so no interval from it is a duration"
            )
        }
        guard let value else {
            var reasons: [String] = []
            if missing > 0 { reasons.append("\(missing) where \(missingDescription)") }
            if crossDomain > 0 {
                reasons.append("\(crossDomain) whose events span more than one clock domain")
            }
            if nonMonotonic > 0 {
                reasons.append("\(nonMonotonic) on a clock that can step backwards")
            }
            return MetricObservation.absent(
                descriptor: descriptor,
                provenance: .unavailable,
                detail: "\(contributing) \(subjectLabel)(s) started but none yielded a value: \(reasons.joined(separator: ", "))"
            )
        }
        var detail = "worst of \(contributing - missing - crossDomain - nonMonotonic) measurable \(subjectLabel)(s)"
        if missing > 0 { detail += "; \(missing) incomplete and excluded" }
        if crossDomain > 0 { detail += "; \(crossDomain) excluded for spanning clock domains" }
        if nonMonotonic > 0 { detail += "; \(nonMonotonic) excluded for a non-monotonic clock" }
        return MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: .imported,
            value: value,
            detail: detail
        )
    }
}
