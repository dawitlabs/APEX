import ApexCore
import Foundation

/// Evaluates the network invariants over one scenario.
///
/// Kept beside ``LifecycleVerifier`` and ``ReliabilityVerifier`` for the same
/// reason as those: it reads the same ``ScenarioIndex``, so no event is walked
/// twice and no request is counted twice.
///
/// Every invariant here is opt-in. A contract that declares no network policy
/// produces no verdict at all, and `evaluatedInvariants` is recorded beside
/// the violations precisely so that absence of a finding cannot be read as a
/// pass.
///
/// Two conventions run through the whole file. **A missing field is
/// inconclusive, never compliant**: a producer that did not record whether a
/// connection was encrypted has established nothing about it, and reaching the
/// same verdict as a product that recorded TLS would make the invariant
/// worthless. And **an interval is only ever measured inside one clock
/// domain**, because two clocks have no established ordering, so a pairing
/// across them would produce a duration nobody measured.
extension LifecycleVerifier {
    static func evaluateNetwork(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        let policy = contract.network
        guard policy.isConfigured else { return }

        for group in index.operations {
            evaluateHTTPSemantics(&state, group: group, policy: policy.http)
            evaluateTimeouts(&state, group: group, policy: policy.timeouts)
            evaluateAmplification(&state, group: group, policy: policy.amplification)
        }
        evaluateCircuit(&state, index: index, policy: policy.amplification)
        for group in index.cacheKeys {
            evaluateCache(&state, group: group, policy: policy.cache)
        }
        evaluateCoalescing(&state, index: index, policy: policy.cache)
        for group in index.resources {
            evaluateStream(&state, group: group, policy: policy.streams)
        }
        evaluateQueue(&state, index: index, policy: policy.queue)
        evaluateTransportSecurity(&state, index: index, policy: policy.security)
    }

    // MARK: HTTP semantics

    private static func evaluateHTTPSemantics(
        _ state: inout Evaluation,
        group: EventGroup,
        policy: HTTPSemanticsPolicy
    ) {
        guard policy.isConfigured else { return }
        let sends = group.all([.requestSent])
        let responses = group.all([.responseReceived])
        guard !sends.isEmpty || !responses.isEmpty else { return }

        if policy.requireIdempotencyKeyForUnsafeMethods {
            let descriptor = InvariantCatalogue.unsafeMethodRetriedUnkeyed
            state.evaluated(descriptor)
            let unsafeSends = sends.filter { event in
                guard let method = event.attributes?.network?.method else { return false }
                return method.requiresIdempotencyKeyToRetrySafely
            }
            // One send of an unsafe method is not a repeat. The defect is a
            // repeat with nothing to recognise it by, so the second send is
            // what makes this decidable at all.
            if unsafeSends.count > 1 {
                let keyed = unsafeSends.filter { $0.idempotencyKey != nil }
                if keyed.isEmpty {
                    let methods = Set(unsafeSends.compactMap { $0.attributes?.network?.method?.rawValue })
                    state.violate(
                        descriptor,
                        subject: group.subject,
                        detail: "operation '\(group.subject)' sent \(unsafeSends.count) \(methods.sorted().joined(separator: "/")) attempt(s) and none carries an idempotency key",
                        eventIDs: unsafeSends.map(\.id)
                    )
                } else if keyed.count < unsafeSends.count {
                    state.violate(
                        descriptor,
                        subject: group.subject,
                        detail: "\(unsafeSends.count - keyed.count) of \(unsafeSends.count) unsafe-method attempt(s) of operation '\(group.subject)' carry no idempotency key",
                        eventIDs: unsafeSends.filter { $0.idempotencyKey == nil }.map(\.id)
                    )
                }
            }
        }

        if !policy.retryableStatuses.isEmpty {
            let descriptor = InvariantCatalogue.retryAfterNonRetryableStatus
            state.evaluated(descriptor)
            let allowed = Set(policy.retryableStatuses)
            let redirects = group.all([.redirectFollowed])
            for send in sends {
                guard let previous = previousEvent(before: send, in: responses) else { continue }
                // A send that follows a redirect is a continuation of the same
                // attempt, not a retry of it, so the 3xx that caused it is not
                // a status anybody chose to retry. Without this the invariant
                // reports every redirect-following client as retrying a
                // non-retryable status.
                let followsRedirect = redirects.contains { redirect in
                    redirect.clockID == send.clockID
                        && redirect.sequence > previous.sequence
                        && redirect.sequence < send.sequence
                }
                if followsRedirect { continue }
                guard let statusClass = previous.attributes?.network?.statusClass else {
                    state.undecided(
                        descriptor,
                        subject: group.subject,
                        reason: "the response before one retry of '\(group.subject)' carries no status, so it cannot be judged against the \(allowed.count) retryable class(es) the contract names"
                    )
                    continue
                }
                guard !allowed.contains(statusClass) else { continue }
                let names = policy.retryableStatuses.map(\.rawValue).sorted().joined(separator: ", ")
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' was retried after a '\(statusClass.rawValue)' response, and the contract retries only \(names)",
                    eventIDs: [previous.id, send.id]
                )
            }
        }

        if policy.requireCorrelationID {
            let descriptor = InvariantCatalogue.correlationIdentifierMissing
            state.evaluated(descriptor)
            let uncorrelated = sends.filter { $0.attributes?.network?.correlationID == nil }
            if !uncorrelated.isEmpty {
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "\(uncorrelated.count) of \(sends.count) request(s) of operation '\(group.subject)' carry no correlationID",
                    eventIDs: uncorrelated.map(\.id)
                )
            }
        }

        if !policy.allowedMethods.isEmpty {
            let descriptor = InvariantCatalogue.methodNotAllowed
            state.evaluated(descriptor)
            let allowed = Set(policy.allowedMethods)
            for send in sends {
                guard let method = send.attributes?.network?.method else {
                    state.undecided(
                        descriptor,
                        subject: group.subject,
                        reason: "a request.sent of '\(group.subject)' carries no method, so it cannot be judged against the allowed list"
                    )
                    continue
                }
                guard !allowed.contains(method) else { continue }
                let names = policy.allowedMethods.map(\.rawValue).sorted().joined(separator: ", ")
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' sent \(method.rawValue), and the contract allows only \(names)",
                    eventIDs: [send.id]
                )
            }
        }
    }

    // MARK: timeout budgets and cancellation

    private static func evaluateTimeouts(
        _ state: inout Evaluation,
        group: EventGroup,
        policy: TimeoutBudgetPolicy
    ) {
        guard policy.isConfigured else { return }
        let sends = group.all([.requestSent])
        let responses = group.all([.responseReceived])
        let cancellations = group.all([.operationCancelled])

        if let budget = policy.totalBudgetNanoseconds {
            let descriptor = InvariantCatalogue.timeoutBudgetExceeded
            state.evaluated(descriptor)
            evaluateTimeoutBudget(&state, group: group, sends: sends, budget: budget, descriptor: descriptor)
        }

        guard !cancellations.isEmpty else { return }

        if policy.requireCancellationPropagation {
            let descriptor = InvariantCatalogue.cancellationNotPropagated
            state.evaluated(descriptor)
            evaluateAfterCancellation(
                &state,
                group: group,
                cancellations: cancellations,
                candidates: sends,
                descriptor: descriptor,
                verb: "sent a request"
            )
        }

        if policy.forbidResponseAfterCancellation {
            let descriptor = InvariantCatalogue.responseAfterCancellation
            state.evaluated(descriptor)
            evaluateAfterCancellation(
                &state,
                group: group,
                cancellations: cancellations,
                candidates: responses,
                descriptor: descriptor,
                verb: "received a response"
            )
        }
    }

    private static func evaluateTimeoutBudget(
        _ state: inout Evaluation,
        group: EventGroup,
        sends: [InteractionEvent],
        budget: Int64,
        descriptor: InvariantDescriptor
    ) {
        guard let firstSend = sends.min(by: earlier) else {
            state.undecided(
                descriptor,
                subject: group.subject,
                reason: "operation '\(group.subject)' records no request.sent, so there is no first attempt for a budget to run from"
            )
            return
        }
        // The last terminal event, not the first: an operation that failed,
        // retried and then completed finished at the completion, and a budget
        // measured to the failure would be the first attempt's budget rather
        // than the total the contract declares.
        let terminals = group.events.filter { $0.kind.isOperationTerminal }
        guard let terminal = terminals.max(by: earlier) else {
            state.undecided(
                descriptor,
                subject: group.subject,
                reason: "operation '\(group.subject)' records no terminal event, so the time it spent is not established — an operation still in flight has not exceeded its budget and has not met it"
            )
            return
        }
        guard terminal.clockID == firstSend.clockID else {
            state.undecided(
                descriptor,
                subject: group.subject,
                reason: "operation '\(group.subject)' sent its first request on clock '\(firstSend.clockID)' and finished on '\(terminal.clockID)', so the interval between them is not a duration APEX can compare"
            )
            return
        }
        let spent = terminal.timestampNanoseconds - firstSend.timestampNanoseconds
        guard spent > budget else { return }
        state.violate(
            descriptor,
            subject: group.subject,
            detail: "operation '\(group.subject)' spent \(spent) ns from its first request to \(terminal.kind.rawValue), over the \(budget) ns the contract allows",
            eventIDs: [firstSend.id, terminal.id]
        )
    }

    /// The shared shape of both post-cancellation invariants: an event of a
    /// given kind, later than a cancellation, on the cancellation's own clock.
    private static func evaluateAfterCancellation(
        _ state: inout Evaluation,
        group: EventGroup,
        cancellations: [InteractionEvent],
        candidates: [InteractionEvent],
        descriptor: InvariantDescriptor,
        verb: String
    ) {
        for cancellation in cancellations {
            let crossClock = candidates.contains {
                $0.clockID != cancellation.clockID && $0.sequence > cancellation.sequence
            }
            if crossClock {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "an event of operation '\(group.subject)' follows its cancellation by sequence but sits on another clock domain, so nothing establishes that it happened afterwards"
                )
            }
            let offenders = candidates.filter { event in
                guard event.clockID == cancellation.clockID else { return false }
                if event.timestampNanoseconds != cancellation.timestampNanoseconds {
                    return event.timestampNanoseconds > cancellation.timestampNanoseconds
                }
                return event.sequence > cancellation.sequence
            }
            guard !offenders.isEmpty else { continue }
            state.violate(
                descriptor,
                subject: group.subject,
                detail: "operation '\(group.subject)' \(verb) \(offenders.count) time(s) after recording operation.cancelled",
                eventIDs: [cancellation.id] + offenders.map(\.id)
            )
        }
    }

    // MARK: retry amplification

    private static func evaluateAmplification(
        _ state: inout Evaluation,
        group: EventGroup,
        policy: RetryAmplificationPolicy
    ) {
        guard let maximum = policy.maximumRequestsPerOperation else { return }
        let descriptor = InvariantCatalogue.requestsAbovePolicy
        let sends = group.all([.requestSent])
        guard !sends.isEmpty else { return }
        state.evaluated(descriptor)
        guard sends.count > maximum else { return }
        state.violate(
            descriptor,
            subject: group.subject,
            detail: "operation '\(group.subject)' sent \(sends.count) requests and the contract allows \(maximum)",
            eventIDs: sends.map(\.id)
        )
    }

    /// Both circuit invariants, which are scenario-wide: a breaker protects a
    /// destination, and the operations behind it are several.
    private static func evaluateCircuit(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        policy: RetryAmplificationPolicy
    ) {
        let opened = index.orderedEvents.filter { $0.kind == .circuitOpened }

        if let threshold = policy.circuitBreakerAfterConsecutiveFailures {
            let descriptor = InvariantCatalogue.circuitNotOpened
            let relevant = index.orderedEvents.filter { event in
                switch event.kind {
                case .operationFailed, .operationTimedOut, .operationCompleted, .circuitOpened:
                    return true
                default:
                    return false
                }
            }
            if !relevant.isEmpty {
                state.evaluated(descriptor)
                var consecutive = 0
                var run: [InteractionEvent] = []
                var reported = false
                for event in relevant {
                    switch event.kind {
                    case .operationFailed, .operationTimedOut:
                        consecutive += 1
                        run.append(event)
                        if consecutive >= threshold, !reported {
                            state.violate(
                                descriptor,
                                subject: "circuit",
                                detail: "\(consecutive) consecutive failure(s) were recorded with no success and no circuit.opened, and the contract opens the circuit after \(threshold)",
                                eventIDs: run.map(\.id)
                            )
                            reported = true
                        }
                    case .operationCompleted, .circuitOpened:
                        consecutive = 0
                        run = []
                        reported = false
                    default:
                        continue
                    }
                }
            }
        }

        guard policy.forbidRequestsWhileCircuitOpen, !opened.isEmpty else { return }
        let descriptor = InvariantCatalogue.requestWhileCircuitOpen
        state.evaluated(descriptor)
        let sends = index.orderedEvents.filter { $0.kind == .requestSent }
        let closed = index.orderedEvents.filter { $0.kind == .circuitClosed }
        for opening in opened {
            // The window runs to the next close on the same clock, or to the
            // end of the scenario when nothing closed it.
            let closure = closed.first {
                $0.clockID == opening.clockID && $0.sequence > opening.sequence
            }
            let offenders = sends.filter { send in
                guard send.clockID == opening.clockID, send.sequence > opening.sequence else { return false }
                guard let closure else { return true }
                return send.sequence < closure.sequence
            }
            guard !offenders.isEmpty else { continue }
            state.violate(
                descriptor,
                subject: "circuit",
                detail: "\(offenders.count) request(s) were sent while the circuit was open",
                eventIDs: [opening.id] + offenders.map(\.id)
            )
        }
    }

    // MARK: cache

    private static func evaluateCache(
        _ state: inout Evaluation,
        group: EventGroup,
        policy: NetworkCachePolicy
    ) {
        guard policy.isConfigured else { return }
        let reads = group.all([.cacheHit, .cacheStaleServed, .cacheRevalidated])
        let staleServes = group.all([.cacheStaleServed])
        guard !reads.isEmpty || !staleServes.isEmpty else { return }
        // The digest is the group's subject, and a digest is not a secret.
        // The key it was computed from is never in the trace at all.
        let subject = group.subject

        if policy.forbidStaleBeyondFreshnessLifetime {
            let descriptor = InvariantCatalogue.cacheStaleBeyondLifetime
            state.evaluated(descriptor)
            var undecidedReported = false
            for read in group.all([.cacheHit, .cacheStaleServed]) {
                guard let network = read.attributes?.network else { continue }
                guard let age = network.ageNanoseconds,
                      let lifetime = network.freshnessLifetimeNanoseconds else {
                    if !undecidedReported {
                        state.undecided(
                            descriptor,
                            subject: subject,
                            reason: "a cache read of this entry records no ageNanoseconds, no freshnessLifetimeNanoseconds, or neither, and APEX supplies no freshness lifetime of its own"
                        )
                        undecidedReported = true
                    }
                    continue
                }
                guard age > lifetime else { continue }
                state.violate(
                    descriptor,
                    subject: subject,
                    detail: "a cache entry was served at age \(age) ns, past the \(lifetime) ns freshness lifetime its own event declares",
                    eventIDs: [read.id]
                )
            }
        }

        if policy.requireRevalidationAfterStaleServe, !staleServes.isEmpty {
            let descriptor = InvariantCatalogue.cacheRevalidationMissing
            state.evaluated(descriptor)
            for serve in staleServes {
                let revalidated = group.events.contains { event in
                    guard event.clockID == serve.clockID, event.sequence > serve.sequence else { return false }
                    if event.kind == .cacheRevalidated { return true }
                    guard event.kind == .requestSent else { return false }
                    return event.attributes?.network?.conditionalRequest == true
                }
                guard !revalidated else { continue }
                state.violate(
                    descriptor,
                    subject: subject,
                    detail: "a cache entry was served stale and the scenario records no revalidation and no conditional request for it afterwards",
                    eventIDs: [serve.id]
                )
            }
        }

        guard let scope = policy.ownerScope, scope == .account || scope == .session else { return }
        let descriptor = InvariantCatalogue.cacheOwnerMismatch
        state.evaluated(descriptor)
        let owners = reads.compactMap(\.resourceOwner).filter { $0.scope == scope }
        let identifiers = Set(owners.compactMap(\.identifier))
        if identifiers.isEmpty {
            state.undecided(
                descriptor,
                subject: subject,
                reason: "the contract partitions the cache by \(scope.rawValue) and no read of this entry carries a resourceOwner identifier, so nothing establishes who it was served to"
            )
            return
        }
        guard identifiers.count > 1 else { return }
        let transferred = group.events.contains { $0.kind == .resourceTransferred }
        guard !transferred else { return }
        let tokens = owners.map { ExperienceRedaction.ownerToken($0) }.sorted().joined(separator: ", ")
        state.violate(
            descriptor,
            subject: subject,
            detail: "one cache entry was read under \(identifiers.count) different \(scope.rawValue) owners (\(tokens)) with no transfer between them",
            eventIDs: reads.map(\.id)
        )
    }

    /// Coalescing is scenario-wide: the two attempts for one key are usually
    /// two different operations, which is exactly why neither of them noticed
    /// the other.
    private static func evaluateCoalescing(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        policy: NetworkCachePolicy
    ) {
        guard policy.requireCoalescing else { return }
        let descriptor = InvariantCatalogue.cacheCoalescingMissing
        var byKey: [String: [InteractionEvent]] = [:]
        for event in index.orderedEvents {
            guard event.kind == .requestSent,
                  let key = event.attributes?.network?.cacheKeyDigest else { continue }
            byKey[key, default: []].append(event)
        }
        let contested = byKey.filter { $0.value.count > 1 }
        guard !contested.isEmpty else { return }
        state.evaluated(descriptor)

        for key in contested.keys.sorted() {
            let sends = contested[key]!
            let clocks = Set(sends.map(\.clockID))
            if clocks.count > 1 {
                state.undecided(
                    descriptor,
                    subject: key,
                    reason: "the \(sends.count) requests for this key sit on \(clocks.count) clock domains, so nothing establishes that any two of them overlapped"
                )
                continue
            }
            let responses = index.orderedEvents.filter {
                $0.kind == .responseReceived && $0.attributes?.network?.cacheKeyDigest == key
            }
            let ordered = sends.sorted(by: earlier)
            for pairIndex in 1..<ordered.count {
                let first = ordered[pairIndex - 1]
                let second = ordered[pairIndex]
                if second.attributes?.network?.coalesced == true { continue }
                // In flight means the first send had no response before the
                // second one went out. A second request after the first
                // answered is a cache miss, not a failure to coalesce.
                let answered = responses.contains {
                    $0.clockID == first.clockID
                        && $0.sequence > first.sequence
                        && $0.sequence < second.sequence
                }
                guard !answered else { continue }
                state.violate(
                    descriptor,
                    subject: key,
                    detail: "two requests for one cache key were in flight together and neither records coalesced",
                    eventIDs: [first.id, second.id]
                )
            }
        }
    }

    // MARK: streams

    private static func evaluateStream(
        _ state: inout Evaluation,
        group: EventGroup,
        policy: StreamPolicy
    ) {
        guard policy.isConfigured else { return }
        let opens = group.all([.streamOpened])
        guard !opens.isEmpty else { return }
        let subject = group.subject

        if policy.requireTerminalEvent {
            let descriptor = InvariantCatalogue.streamTerminalMissing
            state.evaluated(descriptor)
            // The last event, not any event: an interruption followed by a
            // reconnection is not an ending, and a stream whose trace simply
            // stops has not said how it finished.
            let last = group.events.max(by: earlier)
            if let last, !last.kind.isStreamTerminal {
                state.violate(
                    descriptor,
                    subject: subject,
                    detail: "stream '\(subject)' opened and its last recorded event is \(last.kind.rawValue), so the scenario records neither stream.closed nor a final stream.interrupted",
                    eventIDs: [last.id]
                )
            }
        }

        if let interval = policy.maximumHeartbeatIntervalNanoseconds {
            evaluateHeartbeat(&state, group: group, interval: interval)
        }

        if policy.requireNonDecreasingReconnectBackoff {
            evaluateReconnectBackoff(&state, group: group, policy: policy)
        }

        if policy.requireResumptionAfterReconnect {
            let descriptor = InvariantCatalogue.streamResumptionMissing
            let reconnects = group.all([.streamReconnected])
            if !reconnects.isEmpty {
                state.evaluated(descriptor)
                for reconnect in reconnects {
                    // Bounded by the next drop or reconnection: without the
                    // bound, one resumption late in the stream would satisfy
                    // every reconnection before it, which is the opposite of
                    // what the contract asks.
                    let nextBreak = group.events
                        .filter {
                            $0.clockID == reconnect.clockID
                                && $0.sequence > reconnect.sequence
                                && ($0.kind == .streamReconnected || $0.kind.isStreamTerminal)
                        }
                        .min { $0.sequence < $1.sequence }
                    let deadline = nextBreak?.sequence ?? Int.max
                    let resumed = group.events.contains {
                        $0.kind == .streamResumed
                            && $0.clockID == reconnect.clockID
                            && $0.sequence > reconnect.sequence
                            && $0.sequence < deadline
                    }
                    guard !resumed else { continue }
                    state.violate(
                        descriptor,
                        subject: subject,
                        detail: "stream '\(subject)' reconnected and recorded no stream.resumed afterwards, so delivery restarted rather than continuing",
                        eventIDs: [reconnect.id]
                    )
                }
            }
        }

        guard policy.requireMonotonicOffsets else { return }
        let descriptor = InvariantCatalogue.streamOffsetRegression
        let positioned = group.all([.streamMessage, .streamResumed]).filter {
            $0.attributes?.network?.streamOffset != nil
        }
        guard positioned.count > 1 else { return }
        state.evaluated(descriptor)
        let ordered = positioned.sorted(by: earlier)
        var highest: Int64?
        for event in ordered {
            guard let offset = event.attributes?.network?.streamOffset else { continue }
            guard let previous = highest else {
                highest = offset
                continue
            }
            // A resumption names the position it is resuming from, so
            // resuming at the last offset delivered is the correct behaviour
            // and only going backwards redelivers anything. A message at an
            // offset already delivered is a duplicate whichever way it is
            // read.
            let regressed = event.kind == .streamResumed ? offset < previous : offset <= previous
            if regressed {
                state.violate(
                    descriptor,
                    subject: subject,
                    detail: "stream '\(subject)' recorded \(event.kind.rawValue) at offset \(offset) after having already delivered \(previous)",
                    eventIDs: [event.id]
                )
            } else {
                highest = max(previous, offset)
            }
        }
    }

    private static func evaluateHeartbeat(
        _ state: inout Evaluation,
        group: EventGroup,
        interval: Int64
    ) {
        let descriptor = InvariantCatalogue.streamHeartbeatOverdue
        state.evaluated(descriptor)
        guard let clockID = group.clockID else {
            state.undecided(
                descriptor,
                subject: group.subject,
                reason: "stream '\(group.subject)' records events on \(group.clockIDs.count) clock domains, so no gap between two of them is a duration APEX can compare"
            )
            return
        }
        // The window closes at the stream's terminal event. A gap between the
        // last heartbeat and the end of a scenario that was simply cut short
        // is not an overdue heartbeat, which is why only events up to a
        // recorded close or interruption are paired.
        let ordered = group.events
            .filter { $0.clockID == clockID }
            .sorted(by: earlier)
        guard let open = ordered.first(where: { $0.kind == .streamOpened }) else { return }
        guard let openIndex = ordered.firstIndex(where: { $0.id == open.id }) else { return }
        let events = Array(ordered[openIndex...])
        guard events.count > 1 else { return }
        for position in 1..<events.count {
            let previous = events[position - 1]
            let current = events[position]
            let gap = current.timestampNanoseconds - previous.timestampNanoseconds
            guard gap > interval else { continue }
            state.violate(
                descriptor,
                subject: group.subject,
                detail: "stream '\(group.subject)' recorded nothing for \(gap) ns between \(previous.kind.rawValue) and \(current.kind.rawValue), over the \(interval) ns the contract allows",
                eventIDs: [previous.id, current.id]
            )
        }
    }

    private static func evaluateReconnectBackoff(
        _ state: inout Evaluation,
        group: EventGroup,
        policy: StreamPolicy
    ) {
        let descriptor = InvariantCatalogue.reconnectBackoffDecreasing
        let reconnects = group.all([.streamReconnected])
        let interruptions = group.all([.streamInterrupted])
        guard !reconnects.isEmpty else { return }
        state.evaluated(descriptor)

        var gaps: [(gap: Int64, interruption: InteractionEvent, reconnect: InteractionEvent)] = []
        var crossedClocks = false
        for reconnect in reconnects {
            if let interruption = previousEvent(before: reconnect, in: interruptions) {
                let gap = reconnect.timestampNanoseconds - interruption.timestampNanoseconds
                gaps.append((gap, interruption, reconnect))
                continue
            }
            if interruptions.contains(where: { $0.sequence < reconnect.sequence && $0.clockID != reconnect.clockID }) {
                crossedClocks = true
            }
        }
        if crossedClocks {
            state.undecided(
                descriptor,
                subject: group.subject,
                reason: "at least one reconnection and the interruption before it are on different clock domains, so the interval between them is not a duration APEX can compare"
            )
        }
        guard gaps.count > 1 else { return }
        let tolerance = policy.reconnectBackoffToleranceNanoseconds ?? 0
        for position in 1..<gaps.count {
            let previous = gaps[position - 1]
            let current = gaps[position]
            guard current.gap < previous.gap - tolerance else { continue }
            state.violate(
                descriptor,
                subject: group.subject,
                detail: "stream '\(group.subject)' waited \(current.gap) ns before one reconnection and \(previous.gap) ns before the one before it, a drop of \(previous.gap - current.gap) ns against a declared jitter tolerance of \(tolerance) ns",
                eventIDs: [previous.reconnect.id, current.reconnect.id]
            )
        }
    }

    // MARK: offline queue

    private static func evaluateQueue(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        policy: OfflineQueuePolicy
    ) {
        guard policy.isConfigured else { return }
        let enqueues = index.orderedEvents.filter { $0.kind == .queueEnqueued }
        let drops = index.orderedEvents.filter { $0.kind == .queueDropped }
        guard !enqueues.isEmpty || !drops.isEmpty else { return }

        if policy.requireBoundedQueue, !enqueues.isEmpty {
            let descriptor = InvariantCatalogue.queueOverflowUnaccounted
            state.evaluated(descriptor)
            let unbounded = enqueues.filter { $0.attributes?.network?.queueCapacity == nil }
            if unbounded.count == enqueues.count {
                state.undecided(
                    descriptor,
                    subject: "queue",
                    reason: "no queue.enqueued carries a queueCapacity, and APEX supplies no bound of its own, so nothing establishes whether the queue is bounded"
                )
            } else {
                for enqueue in enqueues {
                    guard let network = enqueue.attributes?.network,
                          let depth = network.queueDepth,
                          let capacity = network.queueCapacity,
                          depth >= capacity else { continue }
                    let relieved = index.orderedEvents.contains { event in
                        guard event.clockID == enqueue.clockID, event.sequence > enqueue.sequence else { return false }
                        return event.kind == .queueDropped || event.kind == .queueFlushed
                    }
                    guard !relieved else { continue }
                    state.violate(
                        descriptor,
                        subject: "queue",
                        detail: "the queue reached depth \(depth) against a declared capacity of \(capacity) and nothing was recorded leaving it afterwards",
                        eventIDs: [enqueue.id]
                    )
                }
            }
        }

        if policy.requireDropReason, !drops.isEmpty {
            let descriptor = InvariantCatalogue.queueDropReasonMissing
            state.evaluated(descriptor)
            let unexplained = drops.filter { event in
                let reason = event.attributes?.network?.queueDropReason
                return reason == nil || reason == .unknown
            }
            if !unexplained.isEmpty {
                state.violate(
                    descriptor,
                    subject: "queue",
                    detail: "\(unexplained.count) of \(drops.count) drop(s) record no reason, so that work cannot be explained to the user whose work it was",
                    eventIDs: unexplained.map(\.id)
                )
            }
        }

        guard policy.forbidDrop else { return }
        let descriptor = InvariantCatalogue.queueDropForbidden
        state.evaluated(descriptor)
        guard !drops.isEmpty else { return }
        let reasons = Set(drops.compactMap { $0.attributes?.network?.queueDropReason?.rawValue })
        let described = reasons.isEmpty ? "no recorded reason" : reasons.sorted().joined(separator: ", ")
        state.violate(
            descriptor,
            subject: "queue",
            detail: "\(drops.count) entry(ies) were dropped from a queue the contract allows no drops from (\(described))",
            eventIDs: drops.map(\.id)
        )
    }

    // MARK: transport security

    private static func evaluateTransportSecurity(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        policy: TransportSecurityPolicy
    ) {
        guard policy.isConfigured else { return }

        if policy.forbidCleartext {
            let descriptor = InvariantCatalogue.cleartextRequest
            let carriers: Set<InteractionEventKind> = [.requestSent, .connectionEstablished, .streamOpened]
            let relevant = index.orderedEvents.filter { carriers.contains($0.kind) }
            if !relevant.isEmpty {
                state.evaluated(descriptor)
                var silent: [InteractionEvent] = []
                for event in relevant {
                    guard let network = event.attributes?.network else {
                        silent.append(event)
                        continue
                    }
                    guard network.recordsTransport else {
                        silent.append(event)
                        continue
                    }
                    guard network.recordsCleartext else { continue }
                    let endpoint = network.endpoint ?? event.operationID ?? event.id
                    state.violate(
                        descriptor,
                        subject: endpoint,
                        detail: "\(event.kind.rawValue) for '\(endpoint)' records a plaintext transport (\(network.transportSecurity?.rawValue ?? "scheme \(network.scheme ?? "unknown")"))",
                        eventIDs: [event.id]
                    )
                }
                if !silent.isEmpty {
                    state.undecided(
                        descriptor,
                        subject: "transport",
                        reason: "\(silent.count) of \(relevant.count) connection or request event(s) record neither transportSecurity nor a scheme, so the transport they used is not established and their absence from the violations above is not a pass"
                    )
                }
            }
        }

        let redirects = index.orderedEvents.filter { $0.kind == .redirectFollowed }
        guard !redirects.isEmpty else { return }

        if policy.forbidCredentialForwardingAcrossOrigin {
            let descriptor = InvariantCatalogue.credentialForwardedAcrossOrigin
            state.evaluated(descriptor)
            for redirect in redirects {
                guard let network = redirect.attributes?.network else { continue }
                guard let forwarded = network.credentialForwarded,
                      let crossOrigin = network.redirectCrossOrigin else {
                    state.undecided(
                        descriptor,
                        subject: network.endpoint ?? redirect.id,
                        reason: "the redirect records no credentialForwarded, no redirectCrossOrigin, or neither, and APEX holds no host so it cannot decide either from the event"
                    )
                    continue
                }
                guard forwarded, crossOrigin else { continue }
                state.violate(
                    descriptor,
                    subject: network.endpoint ?? redirect.id,
                    detail: "a redirect to another origin carried the client's credential, and the target was chosen by whoever controls the first host",
                    eventIDs: [redirect.id]
                )
            }
        }

        if policy.forbidSchemeDowngradeOnRedirect {
            let descriptor = InvariantCatalogue.redirectDowngrade
            state.evaluated(descriptor)
            let encrypted: Set<String> = ["https", "wss"]
            let plaintext: Set<String> = ["http", "ws"]
            for redirect in redirects {
                guard let network = redirect.attributes?.network else { continue }
                guard let from = network.redirectFromScheme, let to = network.redirectToScheme else {
                    state.undecided(
                        descriptor,
                        subject: network.endpoint ?? redirect.id,
                        reason: "the redirect does not record both schemes, and a downgrade needs both ends to be decided"
                    )
                    continue
                }
                guard encrypted.contains(from), plaintext.contains(to) else { continue }
                state.violate(
                    descriptor,
                    subject: network.endpoint ?? redirect.id,
                    detail: "a redirect moved from '\(from)' to '\(to)'",
                    eventIDs: [redirect.id]
                )
            }
        }

        guard let maximum = policy.maximumRedirects else { return }
        let descriptor = InvariantCatalogue.redirectChainAbovePolicy
        state.evaluated(descriptor)
        for redirect in redirects {
            guard let depth = redirect.attributes?.network?.redirectDepth else {
                state.undecided(
                    descriptor,
                    subject: redirect.attributes?.network?.endpoint ?? redirect.id,
                    reason: "the redirect carries no redirectDepth, and APEX counts no chain from repetitions because a truncated trace holds fewer events than the producer emitted"
                )
                continue
            }
            guard depth > maximum else { continue }
            state.violate(
                descriptor,
                subject: redirect.attributes?.network?.endpoint ?? redirect.id,
                detail: "an attempt followed redirect \(depth) and the contract allows \(maximum)",
                eventIDs: [redirect.id]
            )
        }
    }

    // MARK: ordering helpers

    /// Clock-domain-blind ordering, for events already known to share one.
    /// Pairing across two clocks is refused before this is ever called.
    static func earlier(_ lhs: InteractionEvent, _ rhs: InteractionEvent) -> Bool {
        if lhs.timestampNanoseconds != rhs.timestampNanoseconds {
            return lhs.timestampNanoseconds < rhs.timestampNanoseconds
        }
        return lhs.sequence < rhs.sequence
    }
}
