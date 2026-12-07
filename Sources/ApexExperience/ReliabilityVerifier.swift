import ApexCore
import Foundation

/// Evaluates the retry, deadline and persistence invariants over one scenario.
///
/// Kept beside ``LifecycleVerifier`` rather than inside it because the file was
/// already the largest in the module, and split by subject rather than by
/// layer: this reads the same ``ScenarioIndex`` the lifecycle evaluation reads,
/// so no event is walked twice and no event is counted twice.
///
/// Every invariant here is opt-in, and a contract that declares none produces
/// no verdict. Absence of a finding is not a pass, which is why
/// `evaluatedInvariants` is recorded alongside the violations.
extension LifecycleVerifier {
    static func evaluateReliability(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        for group in index.operations {
            guard let operationContract = contract.operationContract(for: group.subject) else { continue }
            evaluateRetries(&state, group: group, contract: operationContract)
            evaluateDeadline(&state, group: group, contract: operationContract)
        }
        evaluateDuplicateSideEffects(&state, index: index, contract: contract)
        for group in index.records {
            guard let recordContract = contract.recordContract(for: group.subject) else { continue }
            evaluatePersistence(&state, group: group, contract: recordContract)
        }
    }

    // MARK: retries

    private static func evaluateRetries(
        _ state: inout Evaluation,
        group: EventGroup,
        contract: OperationContract
    ) {
        let policy = contract.retry
        guard policy.isConfigured else { return }

        let retries = group.all([.operationRetried])
        let failures = group.all([.operationFailed, .operationTimedOut])
        // The outcome of a retried operation is the terminal event after its
        // last attempt. The failure *before* a retry is terminal for the
        // lifecycle and is not the operation's outcome, which is why this is
        // not `first { isOperationTerminal }`: that would read every retried
        // operation as having reported one.
        let lastAttempt = (retries + group.all([.operationStarted]))
            .max { lhs, rhs in
                if lhs.timestampNanoseconds != rhs.timestampNanoseconds {
                    return lhs.timestampNanoseconds < rhs.timestampNanoseconds
                }
                return lhs.sequence < rhs.sequence
            }
        let outcomeAfterLastAttempt = group.events.first { event in
            guard event.kind.isOperationTerminal else { return false }
            // No start and no retry in this group: the terminal event is all
            // there is, and it is the outcome. An operation whose only
            // recorded event is its completion has reported one.
            guard let lastAttempt else { return true }
            guard event.clockID == lastAttempt.clockID else { return false }
            return event.sequence > lastAttempt.sequence
        }

        if let maximum = policy.maximumAttempts {
            let budget = InvariantCatalogue.retryBudgetExceeded
            state.evaluated(budget)
            // The attempt number is read, never counted from repetitions: a
            // trace truncated by a byte budget holds fewer of those than the
            // producer emitted, and counting them would under-report.
            let attempts = group.events.compactMap(\.attempt)
            if let highest = attempts.max(), highest > maximum {
                let offenders = group.events.filter { ($0.attempt ?? 0) > maximum }
                state.violate(
                    budget,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' recorded attempt \(highest) and the contract allows \(maximum)",
                    eventIDs: offenders.map(\.id)
                )
            }

            let silent = InvariantCatalogue.retryExhaustedSilently
            state.evaluated(silent)
            if attempts.isEmpty, !retries.isEmpty {
                state.undecided(
                    silent,
                    subject: group.subject,
                    reason: "the operation records \(retries.count) retry event(s) and none carries an attempt, so nothing establishes whether the budget was spent"
                )
            } else if let highest = attempts.max(), highest >= maximum, outcomeAfterLastAttempt == nil {
                state.violate(
                    silent,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' reached attempt \(highest) of \(maximum) and the scenario records no completion, failure, cancellation or timeout",
                    eventIDs: group.events.map(\.id)
                )
            }
        }

        if !policy.retryableFailures.isEmpty {
            let descriptor = InvariantCatalogue.retryAfterNonRetryableFailure
            state.evaluated(descriptor)
            for retry in retries {
                guard let precedingFailure = previousEvent(before: retry, in: failures) else { continue }
                guard let category = precedingFailure.failureCategory else {
                    state.undecided(
                        descriptor,
                        subject: group.subject,
                        reason: "the failure before \(retry.kind.rawValue) carries no failureCategory, so it cannot be judged against the \(policy.retryableFailures.count) retryable category(ies) the contract names"
                    )
                    continue
                }
                guard !policy.retryableFailures.contains(category) else { continue }
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' was retried after a '\(category.rawValue)' failure, and the contract retries only \(policy.retryableFailures.map(\.rawValue).sorted().joined(separator: ", "))",
                    eventIDs: [precedingFailure.id, retry.id]
                )
            }
        }

        if policy.requireIdempotencyKey {
            let descriptor = InvariantCatalogue.idempotencyKeyMissing
            state.evaluated(descriptor)
            let attemptEvents = group.all([.operationStarted, .operationRetried])
            let unkeyed = attemptEvents.filter { $0.idempotencyKey == nil }
            if !unkeyed.isEmpty, !attemptEvents.isEmpty {
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "\(unkeyed.count) of \(attemptEvents.count) attempt(s) of operation '\(group.subject)' carry no idempotency key",
                    eventIDs: unkeyed.map(\.id)
                )
            }
        }

        evaluateBackoff(&state, group: group, policy: policy, retries: retries, failures: failures)
    }

    /// Both backoff invariants, which share the same pairing of a failure with
    /// the retry that followed it.
    private static func evaluateBackoff(
        _ state: inout Evaluation,
        group: EventGroup,
        policy: RetryPolicy,
        retries: [InteractionEvent],
        failures: [InteractionEvent]
    ) {
        guard policy.requireNonDecreasingBackoff || policy.minimumBackoffNanoseconds != nil else { return }
        let decreasing = InvariantCatalogue.backoffDecreasing
        let belowMinimum = InvariantCatalogue.backoffBelowMinimum
        if policy.requireNonDecreasingBackoff { state.evaluated(decreasing) }
        if policy.minimumBackoffNanoseconds != nil { state.evaluated(belowMinimum) }

        var gaps: [(gap: Int64, failure: InteractionEvent, retry: InteractionEvent)] = []
        var crossedClocks = false
        for retry in retries {
            if let sameClock = previousEvent(before: retry, in: failures) {
                gaps.append((retry.timestampNanoseconds - sameClock.timestampNanoseconds, sameClock, retry))
                continue
            }
            // No failure precedes it on its own clock. If one precedes it by
            // sequence on another, the interval between them is not a
            // duration APEX can compare, and that is reported rather than
            // silently dropped.
            if failures.contains(where: { $0.sequence < retry.sequence && $0.clockID != retry.clockID }) {
                crossedClocks = true
            }
        }

        if crossedClocks {
            let reason = "at least one retry and the failure before it are on different clock domains, so the interval between them is not a duration APEX can compare"
            if policy.requireNonDecreasingBackoff {
                state.undecided(decreasing, subject: group.subject, reason: reason)
            }
            if policy.minimumBackoffNanoseconds != nil {
                state.undecided(belowMinimum, subject: group.subject, reason: reason)
            }
        }

        if let minimum = policy.minimumBackoffNanoseconds {
            for entry in gaps where entry.gap < minimum {
                state.violate(
                    belowMinimum,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' was retried \(entry.gap) ns after the failure before it, below the \(minimum) ns the contract declares",
                    eventIDs: [entry.failure.id, entry.retry.id]
                )
            }
        }

        if policy.requireNonDecreasingBackoff, gaps.count > 1 {
            let tolerance = policy.backoffToleranceNanoseconds ?? 0
            for index in 1..<gaps.count {
                let previous = gaps[index - 1]
                let current = gaps[index]
                guard current.gap < previous.gap - tolerance else { continue }
                state.violate(
                    decreasing,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' waited \(current.gap) ns before one retry and \(previous.gap) ns before the one before it, a drop of \(previous.gap - current.gap) ns against a declared jitter tolerance of \(tolerance) ns",
                    eventIDs: [previous.retry.id, current.retry.id]
                )
            }
        }
    }

    /// Duplicate side effects are evaluated across the whole scenario, not
    /// inside one operation group: a retry that the product models as a new
    /// operation id carries the same idempotency key, and that pairing is the
    /// commoner one of the two.
    private static func evaluateDuplicateSideEffects(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        let governed = contract.operations.filter { $0.retry.forbidDuplicateSideEffects }
        guard !governed.isEmpty else { return }
        let descriptor = InvariantCatalogue.duplicateSideEffect
        state.evaluated(descriptor)

        var byKey: [String: [InteractionEvent]] = [:]
        for event in index.orderedEvents {
            guard event.kind == .operationCompleted,
                  let key = event.idempotencyKey,
                  let operationID = event.operationID,
                  let operationContract = contract.operationContract(for: operationID),
                  operationContract.retry.forbidDuplicateSideEffects else { continue }
            byKey[key, default: []].append(event)
        }
        for key in byKey.keys.sorted() {
            let events = byKey[key]!
            guard events.count > 1 else { continue }
            state.violate(
                descriptor,
                subject: ExperienceRedaction.idempotencyToken(key),
                detail: "\(events.count) completions share one idempotency key, across operation(s) \(Set(events.compactMap(\.operationID)).sorted().joined(separator: ", "))",
                eventIDs: events.map(\.id)
            )
        }
    }

    // MARK: deadlines

    private static func evaluateDeadline(
        _ state: inout Evaluation,
        group: EventGroup,
        contract: OperationContract
    ) {
        let policy = contract.deadline
        guard policy.isConfigured else { return }
        let exceeded = InvariantCatalogue.deadlineExceeded
        let withoutTimeout = InvariantCatalogue.deadlinePassedWithoutTimeout
        if policy.enforceDeclaredDeadline { state.evaluated(exceeded) }
        if policy.requireTimeoutEventPastDeadline { state.evaluated(withoutTimeout) }

        // The deadline is whatever the producer put on the operation's events,
        // on that event's own clock. APEX supplies none, so an operation with
        // no deadline anywhere is inconclusive rather than compliant.
        let declared = group.events.compactMap { event -> (clockID: String, deadline: Int64)? in
            guard let deadline = event.deadlineNanoseconds else { return nil }
            return (event.clockID, deadline)
        }
        guard let first = declared.first else {
            let reason = "no event for operation '\(group.subject)' carries a deadlineNanoseconds, and APEX supplies no deadline of its own"
            if policy.enforceDeclaredDeadline { state.undecided(exceeded, subject: group.subject, reason: reason) }
            if policy.requireTimeoutEventPastDeadline {
                state.undecided(withoutTimeout, subject: group.subject, reason: reason)
            }
            return
        }
        guard Set(declared.map(\.clockID)).count == 1 else {
            let reason = "the operation's deadlines are declared on \(Set(declared.map(\.clockID)).count) clock domains, so no single instant can be compared against its terminal event"
            if policy.enforceDeclaredDeadline { state.undecided(exceeded, subject: group.subject, reason: reason) }
            if policy.requireTimeoutEventPastDeadline {
                state.undecided(withoutTimeout, subject: group.subject, reason: reason)
            }
            return
        }

        let late = group.events.filter {
            $0.kind.isOperationTerminal && $0.clockID == first.clockID && $0.timestampNanoseconds > first.deadline
        }
        if policy.enforceDeclaredDeadline, let offender = late.first {
            state.violate(
                exceeded,
                subject: group.subject,
                detail: "operation '\(group.subject)' recorded \(offender.kind.rawValue) at \(offender.timestampNanoseconds) ns, past the \(first.deadline) ns deadline its own events declare",
                eventIDs: [offender.id]
            )
        }
        if policy.requireTimeoutEventPastDeadline {
            let completedLate = late.filter { $0.kind == .operationCompleted }
            let timedOut = group.first(.operationTimedOut)
            if let offender = completedLate.first, timedOut == nil {
                state.violate(
                    withoutTimeout,
                    subject: group.subject,
                    detail: "operation '\(group.subject)' completed \(offender.timestampNanoseconds - first.deadline) ns past its declared deadline and recorded no operation.timed_out, so the deadline stopped nothing",
                    eventIDs: [offender.id]
                )
            }
        }
    }

    // MARK: persistence

    private static func evaluatePersistence(
        _ state: inout Evaluation,
        group: EventGroup,
        contract: PersistenceContract
    ) {
        guard contract.isConfigured else { return }
        let began = group.all([.persistenceBegan])
        let committed = group.all([.persistenceCommitted])
        let interrupted = group.all([.persistenceInterrupted])

        if contract.requireTerminalEvent {
            let descriptor = InvariantCatalogue.persistenceTerminalMissing
            state.evaluated(descriptor)
            if !began.isEmpty, committed.isEmpty, interrupted.isEmpty {
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "record '\(group.subject)' began a durable write and the scenario records neither a commit nor an interruption",
                    eventIDs: began.map(\.id)
                )
            }
        }

        if contract.requireRecoveryAfterInterruption {
            let descriptor = InvariantCatalogue.persistenceUnrecovered
            state.evaluated(descriptor)
            for interruption in interrupted {
                guard interruption.clockID == group.clockID ?? interruption.clockID else { continue }
                let recovered = group.events.contains { event in
                    guard event.clockID == interruption.clockID,
                          event.timestampNanoseconds > interruption.timestampNanoseconds else { return false }
                    return event.kind == .checkpointRestored || event.kind == .persistenceCommitted
                }
                guard !recovered else { continue }
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "record '\(group.subject)' was interrupted and the scenario records no checkpoint.restored and no later commit of it",
                    eventIDs: [interruption.id]
                )
            }
        }

        if contract.forbidDuplicateCommits {
            let descriptor = InvariantCatalogue.persistenceDuplicateCommit
            state.evaluated(descriptor)
            if committed.count > 1 {
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "record '\(group.subject)' recorded \(committed.count) commits",
                    eventIDs: committed.map(\.id)
                )
            }
        }

        guard let scope = contract.ownerScope, scope == .account || scope == .session else { return }
        let descriptor = InvariantCatalogue.persistenceOwnerMismatch
        state.evaluated(descriptor)
        let owners = committed.compactMap(\.resourceOwner).filter { $0.scope == scope }
        let identifiers = Set(owners.compactMap(\.identifier))
        if identifiers.isEmpty, !committed.isEmpty {
            state.undecided(
                descriptor,
                subject: group.subject,
                reason: "the contract partitions this record by \(scope.rawValue) and no commit carries a resourceOwner identifier, so nothing establishes who it was written for"
            )
            return
        }
        guard identifiers.count > 1 else { return }
        let transferred = group.events.contains { $0.kind == .resourceTransferred }
        guard !transferred else { return }
        state.violate(
            descriptor,
            subject: group.subject,
            detail: "record '\(group.subject)' was committed under \(identifiers.count) different \(scope.rawValue) owners (\(owners.map { ExperienceRedaction.ownerToken($0) }.sorted().joined(separator: ", "))) with no transfer between them",
            eventIDs: committed.map(\.id)
        )
    }

    // MARK: helpers

    /// The latest event in `candidates` that precedes `event` in the same
    /// clock domain.
    ///
    /// Clock domain rather than sequence number: the sequence orders a
    /// producer's emissions, and two clocks have no established ordering, so
    /// pairing across them would produce an interval nobody measured.
    static func previousEvent(
        before event: InteractionEvent,
        in candidates: [InteractionEvent]
    ) -> InteractionEvent? {
        candidates
            .filter { $0.clockID == event.clockID && $0.timestampNanoseconds <= event.timestampNanoseconds && $0.id != event.id }
            .max { lhs, rhs in
                if lhs.timestampNanoseconds != rhs.timestampNanoseconds {
                    return lhs.timestampNanoseconds < rhs.timestampNanoseconds
                }
                return lhs.sequence < rhs.sequence
            }
    }
}
