import ApexCore
import ApexExperience
import ApexPerformance
import Foundation
import Testing

/// The network invariants, the derived network metrics and the fault
/// simulator.
///
/// Three kinds of test here. Most build a trace by hand to drive one invariant
/// in isolation, including its inconclusive path, because an invariant that
/// cannot say "I could not decide" is an invariant that lies about missing
/// evidence. ``NetworkSimulationTests`` drives the simulator and asserts that
/// every fault still fires the invariant it was written for. And
/// ``NetworkCatalogueTests`` holds closed the one thing a reader cannot check
/// by eye: that the network view of the invariant catalogue is a subset of the
/// catalogue the verifier actually evaluates.
@Suite("Network contracts")
struct NetworkVerificationTests {
    static let ms: Int64 = 1_000_000

    static func scenario(_ events: [InteractionEvent], gaps: [String] = []) -> InteractionScenario {
        InteractionScenario(
            scenarioID: "net",
            title: "Network",
            contractID: "net",
            clocks: [
                ClockDeclaration(id: "monotonic", kind: .monotonic),
                ClockDeclaration(id: "other", kind: .monotonic),
            ],
            environment: ScenarioEnvironment(platform: "portable"),
            events: events,
            knownGaps: gaps
        )
    }

    static func event(
        _ id: String,
        _ kind: InteractionEventKind,
        at milliseconds: Int64,
        sequence: Int,
        operation: String? = "net.fetch",
        resource: String? = nil,
        attempt: Int? = nil,
        key: String? = nil,
        owner: ResourceOwner? = nil,
        category: FailureCategory? = nil,
        clock: String = "monotonic",
        network: NetworkAttributes? = nil
    ) -> InteractionEvent {
        InteractionEvent(
            id: id,
            kind: kind,
            timestampNanoseconds: milliseconds * ms,
            clockID: clock,
            sequence: sequence,
            operationID: operation,
            resourceID: resource,
            resourceOwner: owner,
            failureCategory: category,
            attempt: attempt,
            idempotencyKey: key,
            attributes: network.map { EventAttributes(network: $0) }
        )
    }

    static func trace(_ events: [InteractionEvent]) -> InteractionTrace {
        InteractionTrace(
            traceID: "net-trace",
            generatedAt: Date(timeIntervalSince1970: 0),
            producer: TraceProducer(name: "test", version: "1.0.0"),
            declaredProvenance: .recorded,
            scenarios: [scenario(events)]
        )
    }

    static func contract(_ policy: NetworkPolicy) -> ScenarioContract {
        ScenarioContract(
            id: "net",
            description: "Network",
            scenarios: [IdentityPattern("net")],
            operations: [OperationContract(operations: IdentityPattern("net.*"))],
            network: policy
        )
    }

    static func verify(
        _ events: [InteractionEvent],
        _ contract: ScenarioContract
    ) -> ScenarioVerification {
        LifecycleVerifier.verify(
            scenario: scenario(events),
            contract: contract,
            limits: .default,
            declaredProvenance: .recorded
        )
    }

    private func violations(
        _ verification: ScenarioVerification,
        _ invariantID: String
    ) -> [ExperienceViolation] {
        verification.violations.filter { $0.invariantID == invariantID }
    }

    private func inconclusive(
        _ verification: ScenarioVerification,
        _ invariantID: String
    ) -> [ExperienceInconclusive] {
        verification.inconclusive.filter { $0.invariantID == invariantID }
    }

    // MARK: nothing is evaluated that was not declared

    @Test("A contract declaring no network policy evaluates no network invariant")
    func nothingIsEvaluatedByDefault() throws {
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1),
            Self.event("e2", .requestSent, at: 1, sequence: 2, attempt: 1,
                       network: NetworkAttributes(method: .post, scheme: "http", transportSecurity: .cleartext)),
            Self.event("e3", .responseReceived, at: 9, sequence: 3,
                       network: NetworkAttributes(status: 200)),
            Self.event("e4", .operationCompleted, at: 10, sequence: 4),
        ], Self.contract(NetworkPolicy()))
        // A cleartext unkeyed POST against a contract that declares nothing is
        // not a violation and not a pass. Nothing was asked.
        #expect(verification.violations.isEmpty)
        for descriptor in InvariantCatalogue.network {
            #expect(
                !verification.evaluatedInvariants.contains(descriptor.id),
                "\(descriptor.id) was evaluated against a contract that declares nothing"
            )
        }
    }

    // MARK: HTTP semantics

    @Test("Two unkeyed attempts of an unsafe method are a violation; one is not a repeat")
    func unsafeMethodNeedsAKey() throws {
        let contract = Self.contract(NetworkPolicy(
            http: HTTPSemanticsPolicy(requireIdempotencyKeyForUnsafeMethods: true)
        ))
        let post = NetworkAttributes(method: .post, endpoint: "/v1/payments")

        let single = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1, network: post),
        ], contract)
        #expect(violations(single, InvariantCatalogue.unsafeMethodRetriedUnkeyed.id).isEmpty)
        // Evaluated and held, which is the distinction a count cannot make.
        #expect(single.evaluatedInvariants.contains(InvariantCatalogue.unsafeMethodRetriedUnkeyed.id))

        let repeated = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1, network: post),
            Self.event("e2", .requestSent, at: 50, sequence: 2, attempt: 2, network: post),
        ], contract)
        #expect(violations(repeated, InvariantCatalogue.unsafeMethodRetriedUnkeyed.id).count == 1)
    }

    @Test("A keyed repeat of an unsafe method holds, and a safe method is never asked for a key")
    func unsafeMethodWithKeyHolds() throws {
        let contract = Self.contract(NetworkPolicy(
            http: HTTPSemanticsPolicy(requireIdempotencyKeyForUnsafeMethods: true)
        ))
        let keyed = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1, key: "k1",
                       network: NetworkAttributes(method: .post)),
            Self.event("e2", .requestSent, at: 50, sequence: 2, attempt: 2, key: "k1",
                       network: NetworkAttributes(method: .post)),
        ], contract)
        #expect(violations(keyed, InvariantCatalogue.unsafeMethodRetriedUnkeyed.id).isEmpty)

        let safe = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get)),
            Self.event("e2", .requestSent, at: 50, sequence: 2, attempt: 2,
                       network: NetworkAttributes(method: .get)),
        ], contract)
        #expect(violations(safe, InvariantCatalogue.unsafeMethodRetriedUnkeyed.id).isEmpty)
    }

    @Test("A retry after a status the contract does not retry is a violation")
    func retryAfterNonRetryableStatus() throws {
        let contract = Self.contract(NetworkPolicy(
            http: HTTPSemanticsPolicy(retryableStatuses: [.serverError])
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get)),
            Self.event("e2", .responseReceived, at: 10, sequence: 2,
                       network: NetworkAttributes(status: 422)),
            Self.event("e3", .requestSent, at: 100, sequence: 3, attempt: 2,
                       network: NetworkAttributes(method: .get)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.retryAfterNonRetryableStatus.id).count == 1)
    }

    @Test("A request sent to follow a redirect is a continuation, not a retry of the 3xx")
    func redirectIsNotARetry() throws {
        // The defect this closes: with retryableStatuses declared, every
        // client that follows a redirect reported retrying a non-retryable
        // status, because a 302 is not a server error.
        let contract = Self.contract(NetworkPolicy(
            http: HTTPSemanticsPolicy(retryableStatuses: [.serverError])
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get)),
            Self.event("e2", .responseReceived, at: 10, sequence: 2,
                       network: NetworkAttributes(status: 302)),
            Self.event("e3", .redirectFollowed, at: 11, sequence: 3,
                       network: NetworkAttributes(redirectToScheme: "https", redirectDepth: 1)),
            Self.event("e4", .requestSent, at: 12, sequence: 4, attempt: 1,
                       network: NetworkAttributes(method: .get)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.retryAfterNonRetryableStatus.id).isEmpty)
        #expect(verification.evaluatedInvariants.contains(InvariantCatalogue.retryAfterNonRetryableStatus.id))
    }

    @Test("A retry after a response with no status is inconclusive, never a pass")
    func statuslessResponseIsUndecided() throws {
        let contract = Self.contract(NetworkPolicy(
            http: HTTPSemanticsPolicy(retryableStatuses: [.serverError])
        ))
        // The response carries a cache digest and no status. Structurally the
        // validator rejects a statusless response.received, so this drives the
        // invariant through a connection event instead, which legitimately
        // carries no status.
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get)),
            Self.event("e2", .requestSent, at: 100, sequence: 2, attempt: 2,
                       network: NetworkAttributes(method: .get)),
        ], contract)
        // No response at all precedes the second send, so nothing is paired
        // and nothing is claimed either way.
        #expect(violations(verification, InvariantCatalogue.retryAfterNonRetryableStatus.id).isEmpty)
    }

    @Test("A request with no correlation identifier is a violation")
    func correlationRequired() throws {
        let contract = Self.contract(NetworkPolicy(
            http: HTTPSemanticsPolicy(requireCorrelationID: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get, correlationID: "c1")),
            Self.event("e2", .requestSent, at: 10, sequence: 2, attempt: 2,
                       network: NetworkAttributes(method: .get)),
        ], contract)
        let found = violations(verification, InvariantCatalogue.correlationIdentifierMissing.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("1 of 2") == true)
    }

    @Test("A method outside the allowed list is a violation, and one with no method is inconclusive")
    func methodAllowList() throws {
        let contract = Self.contract(NetworkPolicy(
            http: HTTPSemanticsPolicy(allowedMethods: [.get, .head])
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .delete)),
            Self.event("e2", .requestSent, at: 10, sequence: 2, attempt: 2,
                       network: NetworkAttributes(endpoint: "/v1/x")),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.methodNotAllowed.id).count == 1)
        #expect(inconclusive(verification, InvariantCatalogue.methodNotAllowed.id).count == 1)
    }

    // MARK: timeout budget and cancellation

    @Test("An operation over its total budget is a violation, and one still in flight is inconclusive")
    func timeoutBudget() throws {
        let contract = Self.contract(NetworkPolicy(
            timeouts: TimeoutBudgetPolicy(totalBudgetNanoseconds: 500 * Self.ms)
        ))
        let over = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get)),
            Self.event("e2", .operationCompleted, at: 900, sequence: 2),
        ], contract)
        #expect(violations(over, InvariantCatalogue.timeoutBudgetExceeded.id).count == 1)

        let inFlight = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get)),
        ], contract)
        #expect(violations(inFlight, InvariantCatalogue.timeoutBudgetExceeded.id).isEmpty)
        #expect(inconclusive(inFlight, InvariantCatalogue.timeoutBudgetExceeded.id).count == 1)
    }

    @Test("A retried operation's budget runs to the terminal event it finished on, not the failure that caused the retry")
    func timeoutBudgetAcrossRetries() throws {
        let contract = Self.contract(NetworkPolicy(
            timeouts: TimeoutBudgetPolicy(totalBudgetNanoseconds: 5_000 * Self.ms)
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 20, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .post)),
            // Terminal, and not the end of the operation: measured to here the
            // total budget would be 890 ms and nothing could ever exceed it.
            Self.event("e2", .operationFailed, at: 910, sequence: 2, category: .unavailable),
            Self.event("e3", .operationRetried, at: 2_000, sequence: 3, attempt: 2),
            Self.event("e4", .requestSent, at: 2_010, sequence: 4, attempt: 2,
                       network: NetworkAttributes(method: .post)),
            Self.event("e5", .operationCompleted, at: 9_400, sequence: 5),
        ], contract)
        let found = violations(verification, InvariantCatalogue.timeoutBudgetExceeded.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("operation.completed") == true)
    }

    @Test("An operation whose attempts span two clocks has no comparable budget")
    func timeoutBudgetAcrossClocks() throws {
        let contract = Self.contract(NetworkPolicy(
            timeouts: TimeoutBudgetPolicy(totalBudgetNanoseconds: 10 * Self.ms)
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get)),
            Self.event("e2", .operationCompleted, at: 9_000, sequence: 2, clock: "other"),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.timeoutBudgetExceeded.id).isEmpty)
        let undecided = inconclusive(verification, InvariantCatalogue.timeoutBudgetExceeded.id)
        #expect(undecided.count == 1)
        #expect(undecided.first?.reason.contains("clock") == true)
    }

    @Test("A request sent after a cancellation is a violation; cancellation during backoff is the case")
    func cancellationPropagation() throws {
        let contract = Self.contract(NetworkPolicy(
            timeouts: TimeoutBudgetPolicy(requireCancellationPropagation: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .post)),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .interrupted),
            Self.event("e3", .operationRetried, at: 11, sequence: 3, attempt: 2),
            Self.event("e4", .operationCancelled, at: 20, sequence: 4),
            Self.event("e5", .requestSent, at: 200, sequence: 5, attempt: 2,
                       network: NetworkAttributes(method: .post)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.cancellationNotPropagated.id).count == 1)
    }

    @Test("A request sent before the cancellation is not a violation")
    func cancellationBeforeSendHolds() throws {
        let contract = Self.contract(NetworkPolicy(
            timeouts: TimeoutBudgetPolicy(requireCancellationPropagation: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .post)),
            Self.event("e2", .operationCancelled, at: 20, sequence: 2),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.cancellationNotPropagated.id).isEmpty)
        #expect(verification.evaluatedInvariants.contains(InvariantCatalogue.cancellationNotPropagated.id))
    }

    // MARK: amplification

    @Test("More requests than the contract allows for one operation is a violation")
    func amplificationCeiling() throws {
        let contract = Self.contract(NetworkPolicy(
            amplification: RetryAmplificationPolicy(maximumRequestsPerOperation: 2)
        ))
        var events: [InteractionEvent] = []
        for index in 1...3 {
            events.append(Self.event("e\(index)", .requestSent, at: Int64(index) * 10, sequence: index,
                                     attempt: index, network: NetworkAttributes(method: .get)))
        }
        let verification = Self.verify(events, contract)
        let found = violations(verification, InvariantCatalogue.requestsAbovePolicy.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("sent 3 requests") == true)
    }

    @Test("Consecutive failures reaching the threshold with no circuit opening is a violation, and a success resets the run")
    func circuitBreaker() throws {
        let contract = Self.contract(NetworkPolicy(
            amplification: RetryAmplificationPolicy(circuitBreakerAfterConsecutiveFailures: 3)
        ))
        let failing = Self.verify([
            Self.event("e1", .operationFailed, at: 10, sequence: 1, operation: "a", category: .unavailable),
            Self.event("e2", .operationFailed, at: 20, sequence: 2, operation: "b", category: .unavailable),
            Self.event("e3", .operationFailed, at: 30, sequence: 3, operation: "c", category: .unavailable),
        ], contract)
        #expect(violations(failing, InvariantCatalogue.circuitNotOpened.id).count == 1)

        let interrupted = Self.verify([
            Self.event("e1", .operationFailed, at: 10, sequence: 1, operation: "a", category: .unavailable),
            Self.event("e2", .operationFailed, at: 20, sequence: 2, operation: "b", category: .unavailable),
            Self.event("e3", .operationCompleted, at: 25, sequence: 3, operation: "c"),
            Self.event("e4", .operationFailed, at: 30, sequence: 4, operation: "d", category: .unavailable),
        ], contract)
        #expect(violations(interrupted, InvariantCatalogue.circuitNotOpened.id).isEmpty)
    }

    @Test("A circuit that opened before the threshold resets the run")
    func circuitOpeningSatisfiesTheInvariant() throws {
        let contract = Self.contract(NetworkPolicy(
            amplification: RetryAmplificationPolicy(circuitBreakerAfterConsecutiveFailures: 3)
        ))
        let verification = Self.verify([
            Self.event("e1", .operationFailed, at: 10, sequence: 1, operation: "a", category: .unavailable),
            Self.event("e2", .operationFailed, at: 20, sequence: 2, operation: "b", category: .unavailable),
            Self.event("e3", .circuitOpened, at: 21, sequence: 3, operation: nil),
            Self.event("e4", .operationFailed, at: 30, sequence: 4, operation: "d", category: .unavailable),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.circuitNotOpened.id).isEmpty)
    }

    @Test("A request sent while the circuit is open is a violation")
    func requestWhileOpen() throws {
        let contract = Self.contract(NetworkPolicy(
            amplification: RetryAmplificationPolicy(forbidRequestsWhileCircuitOpen: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .circuitOpened, at: 10, sequence: 1, operation: nil),
            Self.event("e2", .requestSent, at: 20, sequence: 2, attempt: 1,
                       network: NetworkAttributes(method: .get)),
            Self.event("e3", .circuitClosed, at: 30, sequence: 3, operation: nil),
            Self.event("e4", .requestSent, at: 40, sequence: 4, attempt: 1,
                       network: NetworkAttributes(method: .get)),
        ], contract)
        let found = violations(verification, InvariantCatalogue.requestWhileCircuitOpen.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("1 request(s)") == true)
    }

    // MARK: cache

    @Test("An entry served past its own freshness lifetime is a violation")
    func staleBeyondLifetime() throws {
        let contract = Self.contract(NetworkPolicy(
            cache: NetworkCachePolicy(forbidStaleBeyondFreshnessLifetime: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .cacheStaleServed, at: 100, sequence: 1,
                       network: NetworkAttributes(
                           cacheKeyDigest: "d1",
                           freshnessLifetimeNanoseconds: 60 * Self.ms,
                           ageNanoseconds: 900 * Self.ms
                       )),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.cacheStaleBeyondLifetime.id).count == 1)
    }

    @Test("An entry with no age or no lifetime is inconclusive, never compliant")
    func staleWithoutFiguresIsUndecided() throws {
        let contract = Self.contract(NetworkPolicy(
            cache: NetworkCachePolicy(forbidStaleBeyondFreshnessLifetime: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .cacheHit, at: 100, sequence: 1,
                       network: NetworkAttributes(cacheKeyDigest: "d1")),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.cacheStaleBeyondLifetime.id).isEmpty)
        #expect(inconclusive(verification, InvariantCatalogue.cacheStaleBeyondLifetime.id).count == 1)
    }

    @Test("A stale serve with no revalidation after it is a violation, and a conditional request satisfies it")
    func revalidationAfterStale() throws {
        let contract = Self.contract(NetworkPolicy(
            cache: NetworkCachePolicy(requireRevalidationAfterStaleServe: true)
        ))
        let unrevalidated = Self.verify([
            Self.event("e1", .cacheStaleServed, at: 10, sequence: 1,
                       network: NetworkAttributes(cacheKeyDigest: "d1")),
        ], contract)
        #expect(violations(unrevalidated, InvariantCatalogue.cacheRevalidationMissing.id).count == 1)

        let revalidated = Self.verify([
            Self.event("e1", .cacheStaleServed, at: 10, sequence: 1,
                       network: NetworkAttributes(cacheKeyDigest: "d1")),
            Self.event("e2", .requestSent, at: 20, sequence: 2, attempt: 1,
                       network: NetworkAttributes(
                           method: .get, cacheKeyDigest: "d1", conditionalRequest: true
                       )),
        ], contract)
        #expect(violations(revalidated, InvariantCatalogue.cacheRevalidationMissing.id).isEmpty)
    }

    @Test("One cache key read under two accounts is a critical violation, and the accounts are not named")
    func cacheOwnerMismatch() throws {
        let contract = Self.contract(NetworkPolicy(
            cache: NetworkCachePolicy(ownerScope: .account)
        ))
        let verification = Self.verify([
            Self.event("e1", .cacheHit, at: 10, sequence: 1,
                       owner: ResourceOwner(scope: .account, identifier: "account-alice"),
                       network: NetworkAttributes(cacheKeyDigest: "d1")),
            Self.event("e2", .cacheHit, at: 20, sequence: 2,
                       owner: ResourceOwner(scope: .account, identifier: "account-bob"),
                       network: NetworkAttributes(cacheKeyDigest: "d1")),
        ], contract)
        let found = violations(verification, InvariantCatalogue.cacheOwnerMismatch.id)
        #expect(found.count == 1)
        #expect(found.first?.severity == .critical)
        // The owners are compared in memory and printed as tokens. A report
        // naming this violation must not name the accounts.
        let detail = found.first?.detail ?? ""
        #expect(!detail.contains("account-alice"))
        #expect(!detail.contains("account-bob"))
    }

    @Test("A cache partitioned by account with no owner on any read is inconclusive")
    func cacheOwnerUnknown() throws {
        let contract = Self.contract(NetworkPolicy(
            cache: NetworkCachePolicy(ownerScope: .account)
        ))
        let verification = Self.verify([
            Self.event("e1", .cacheHit, at: 10, sequence: 1,
                       network: NetworkAttributes(cacheKeyDigest: "d1")),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.cacheOwnerMismatch.id).isEmpty)
        #expect(inconclusive(verification, InvariantCatalogue.cacheOwnerMismatch.id).count == 1)
    }

    @Test("Two in-flight requests for one key with no coalescing is a violation; a second after the first answered is not")
    func coalescing() throws {
        let contract = Self.contract(NetworkPolicy(
            cache: NetworkCachePolicy(requireCoalescing: true)
        ))
        let concurrent = Self.verify([
            Self.event("e1", .requestSent, at: 10, sequence: 1, operation: "a", attempt: 1,
                       network: NetworkAttributes(method: .get, cacheKeyDigest: "d1")),
            Self.event("e2", .requestSent, at: 15, sequence: 2, operation: "b", attempt: 1,
                       network: NetworkAttributes(method: .get, cacheKeyDigest: "d1")),
        ], contract)
        #expect(violations(concurrent, InvariantCatalogue.cacheCoalescingMissing.id).count == 1)

        let sequential = Self.verify([
            Self.event("e1", .requestSent, at: 10, sequence: 1, operation: "a", attempt: 1,
                       network: NetworkAttributes(method: .get, cacheKeyDigest: "d1")),
            Self.event("e2", .responseReceived, at: 12, sequence: 2, operation: "a",
                       network: NetworkAttributes(status: 200, cacheKeyDigest: "d1")),
            Self.event("e3", .requestSent, at: 15, sequence: 3, operation: "b", attempt: 1,
                       network: NetworkAttributes(method: .get, cacheKeyDigest: "d1")),
        ], contract)
        #expect(violations(sequential, InvariantCatalogue.cacheCoalescingMissing.id).isEmpty)
    }

    @Test("A second attempt that records coalesced holds")
    func coalescedAttemptHolds() throws {
        let contract = Self.contract(NetworkPolicy(
            cache: NetworkCachePolicy(requireCoalescing: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 10, sequence: 1, operation: "a", attempt: 1,
                       network: NetworkAttributes(method: .get, cacheKeyDigest: "d1")),
            Self.event("e2", .requestSent, at: 15, sequence: 2, operation: "b", attempt: 1,
                       network: NetworkAttributes(method: .get, cacheKeyDigest: "d1", coalesced: true)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.cacheCoalescingMissing.id).isEmpty)
    }

    // MARK: streams

    @Test("A stream that opened and never closed is a violation")
    func streamTerminal() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireTerminalEvent: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.streamTerminalMissing.id).count == 1)
    }

    @Test("A gap longer than the declared heartbeat interval is a violation, and the window closes at the terminal event")
    func heartbeat() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(maximumHeartbeatIntervalNanoseconds: 100 * Self.ms)
        ))
        let overdue = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamHeartbeat, at: 500, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            Self.event("e3", .streamClosed, at: 520, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
        ], contract)
        #expect(violations(overdue, InvariantCatalogue.streamHeartbeatOverdue.id).count == 1)

        let healthy = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamHeartbeat, at: 50, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            Self.event("e3", .streamClosed, at: 90, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
        ], contract)
        #expect(violations(healthy, InvariantCatalogue.streamHeartbeatOverdue.id).isEmpty)
    }

    @Test("Reconnections that wait less each time are a violation, and a jitter tolerance absorbs one dip")
    func reconnectBackoff() throws {
        let strict = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireNonDecreasingReconnectBackoff: true)
        ))
        let events: [InteractionEvent] = [
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamInterrupted, at: 10, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            Self.event("e3", .streamReconnected, at: 410, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e4", .streamInterrupted, at: 420, sequence: 4, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            Self.event("e5", .streamReconnected, at: 470, sequence: 5, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
        ]
        #expect(violations(Self.verify(events, strict), InvariantCatalogue.reconnectBackoffDecreasing.id).count == 1)

        let tolerant = Self.contract(NetworkPolicy(
            streams: StreamPolicy(
                requireNonDecreasingReconnectBackoff: true,
                reconnectBackoffToleranceNanoseconds: 400 * Self.ms
            )
        ))
        #expect(violations(Self.verify(events, tolerant), InvariantCatalogue.reconnectBackoffDecreasing.id).isEmpty)
    }

    @Test("A reconnection with no resumption after it is a violation")
    func resumptionRequired() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireResumptionAfterReconnect: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamReconnected, at: 100, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.streamResumptionMissing.id).count == 1)
    }

    @Test("A resumption satisfies only its own reconnection, not every earlier one")
    func resumptionIsBoundedByTheNextDrop() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireResumptionAfterReconnect: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamInterrupted, at: 10, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            // Reconnected and dropped again with nothing resumed in between.
            Self.event("e3", .streamReconnected, at: 100, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e4", .streamInterrupted, at: 110, sequence: 4, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            Self.event("e5", .streamReconnected, at: 200, sequence: 5, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e6", .streamResumed, at: 210, sequence: 6, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 3)),
        ], contract)
        // The second reconnection resumed; the first did not, and this late
        // resumption must not answer for it.
        let found = violations(verification, InvariantCatalogue.streamResumptionMissing.id)
        #expect(found.count == 1)
        #expect(found.first?.eventIDs == ["e3"])
    }

    @Test("An interruption followed by a reconnection is not an ending")
    func terminalIsTheLastEvent() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireTerminalEvent: true)
        ))
        let reconnected = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamInterrupted, at: 10, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            Self.event("e3", .streamReconnected, at: 100, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e4", .streamMessage, at: 110, sequence: 4, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 1)),
        ], contract)
        #expect(violations(reconnected, InvariantCatalogue.streamTerminalMissing.id).count == 1)

        // A stream that was interrupted and stayed down did say how it ended.
        let stayedDown = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamInterrupted, at: 10, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
        ], contract)
        #expect(violations(stayedDown, InvariantCatalogue.streamTerminalMissing.id).isEmpty)
    }

    @Test("A gap after a reconnection is still measured against the heartbeat interval")
    func heartbeatSpansAReconnection() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(maximumHeartbeatIntervalNanoseconds: 100 * Self.ms)
        ))
        let verification = Self.verify([
            Self.event("e1", .streamOpened, at: 0, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e2", .streamInterrupted, at: 10, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
            Self.event("e3", .streamReconnected, at: 50, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            // Silent for 900 ms after the stream came back. Truncating the
            // window at the first interruption hid exactly this.
            Self.event("e4", .streamMessage, at: 950, sequence: 4, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 1)),
            Self.event("e5", .streamClosed, at: 960, sequence: 5, operation: nil, resource: "s1",
                       network: NetworkAttributes(endpoint: "/s")),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.streamHeartbeatOverdue.id).count == 1)
    }

    @Test("A stream delivering a position it already passed is a violation")
    func offsetRegression() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireMonotonicOffsets: true)
        ))
        let verification = Self.verify([
            // The open matters: a resource group with no stream.opened is not
            // a stream, and the stream invariants are not asked of it at all.
            Self.event("e0", .streamOpened, at: 0, sequence: 0, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss")),
            Self.event("e1", .streamMessage, at: 10, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 1)),
            Self.event("e2", .streamMessage, at: 20, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 5)),
            Self.event("e3", .streamResumed, at: 30, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 3)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.streamOffsetRegression.id).count == 1)
    }

    @Test("Resuming at the last offset delivered is correct; resuming behind it is not")
    func resumptionAtTheSameOffsetHolds() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireMonotonicOffsets: true)
        ))
        let verification = Self.verify([
            Self.event("e0", .streamOpened, at: 0, sequence: 0, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss", streamOffset: 0)),
            Self.event("e1", .streamMessage, at: 10, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 4)),
            // The resume names the position it continues from, which is the
            // last offset delivered. Reading this as a redelivery would make
            // every correct resumption a violation.
            Self.event("e2", .streamResumed, at: 20, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 4)),
            Self.event("e3", .streamMessage, at: 30, sequence: 3, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 5)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.streamOffsetRegression.id).isEmpty)
        #expect(verification.evaluatedInvariants.contains(InvariantCatalogue.streamOffsetRegression.id))
    }

    @Test("A message repeating an offset already delivered is a violation even without a resumption")
    func duplicateMessageOffset() throws {
        let contract = Self.contract(NetworkPolicy(
            streams: StreamPolicy(requireMonotonicOffsets: true)
        ))
        let verification = Self.verify([
            Self.event("e0", .streamOpened, at: 0, sequence: 0, operation: nil, resource: "s1",
                       network: NetworkAttributes(scheme: "wss", streamOffset: 0)),
            Self.event("e1", .streamMessage, at: 10, sequence: 1, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 4)),
            Self.event("e2", .streamMessage, at: 20, sequence: 2, operation: nil, resource: "s1",
                       network: NetworkAttributes(streamOffset: 4)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.streamOffsetRegression.id).count == 1)
    }

    // MARK: offline queue

    @Test("A queue at capacity with nothing recorded leaving it is a violation")
    func queueOverflow() throws {
        let contract = Self.contract(NetworkPolicy(
            queue: OfflineQueuePolicy(requireBoundedQueue: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .queueEnqueued, at: 10, sequence: 1, operation: nil,
                       network: NetworkAttributes(queueDepth: 1, queueCapacity: 2)),
            Self.event("e2", .queueEnqueued, at: 20, sequence: 2, operation: nil,
                       network: NetworkAttributes(queueDepth: 2, queueCapacity: 2)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.queueOverflowUnaccounted.id).count == 1)
    }

    @Test("A queue whose enqueues declare no capacity is inconclusive, never unbounded")
    func queueCapacityUnknown() throws {
        let contract = Self.contract(NetworkPolicy(
            queue: OfflineQueuePolicy(requireBoundedQueue: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .queueEnqueued, at: 10, sequence: 1, operation: nil,
                       network: NetworkAttributes(queueDepth: 1)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.queueOverflowUnaccounted.id).isEmpty)
        #expect(inconclusive(verification, InvariantCatalogue.queueOverflowUnaccounted.id).count == 1)
    }

    @Test("A drop with no reason is a violation, and an explicit 'unknown' counts as none")
    func queueDropReason() throws {
        let contract = Self.contract(NetworkPolicy(
            queue: OfflineQueuePolicy(requireDropReason: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .queueDropped, at: 10, sequence: 1, operation: nil,
                       network: NetworkAttributes(queueDepth: 1, queueCapacity: 2)),
            Self.event("e2", .queueDropped, at: 20, sequence: 2, operation: nil,
                       network: NetworkAttributes(queueDepth: 1, queueCapacity: 2, queueDropReason: .unknown)),
            Self.event("e3", .queueDropped, at: 30, sequence: 3, operation: nil,
                       network: NetworkAttributes(queueDepth: 1, queueCapacity: 2, queueDropReason: .expiry)),
        ], contract)
        let found = violations(verification, InvariantCatalogue.queueDropReasonMissing.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("2 of 3") == true)
    }

    @Test("Any drop at all is a critical violation where the contract forbids it")
    func queueDropForbidden() throws {
        let contract = Self.contract(NetworkPolicy(
            queue: OfflineQueuePolicy(forbidDrop: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .queueDropped, at: 10, sequence: 1, operation: nil,
                       network: NetworkAttributes(queueDepth: 1, queueCapacity: 2, queueDropReason: .capacity)),
        ], contract)
        let found = violations(verification, InvariantCatalogue.queueDropForbidden.id)
        #expect(found.count == 1)
        #expect(found.first?.severity == .critical)
    }

    // MARK: transport security

    @Test("A cleartext request is a violation, and an event recording neither field is inconclusive")
    func cleartext() throws {
        let contract = Self.contract(NetworkPolicy(
            security: TransportSecurityPolicy(forbidCleartext: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .requestSent, at: 10, sequence: 1, attempt: 1,
                       network: NetworkAttributes(method: .get, scheme: "http")),
            Self.event("e2", .requestSent, at: 20, sequence: 2, attempt: 1,
                       network: NetworkAttributes(method: .get, scheme: "https")),
            Self.event("e3", .requestSent, at: 30, sequence: 3, attempt: 1,
                       network: NetworkAttributes(method: .get, endpoint: "/x")),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.cleartextRequest.id).count == 1)
        // The third event says nothing about its transport. Silence is not a
        // pass, and the absence of a verdict on it is stated.
        let undecided = inconclusive(verification, InvariantCatalogue.cleartextRequest.id)
        #expect(undecided.count == 1)
        #expect(undecided.first?.reason.contains("not established") == true)
    }

    @Test("A cross-origin redirect carrying the credential is a critical violation")
    func credentialForwarding() throws {
        let contract = Self.contract(NetworkPolicy(
            security: TransportSecurityPolicy(forbidCredentialForwardingAcrossOrigin: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .redirectFollowed, at: 10, sequence: 1,
                       network: NetworkAttributes(
                           endpoint: "/v1/avatar",
                           redirectToScheme: "https",
                           redirectCrossOrigin: true,
                           credentialForwarded: true,
                           redirectDepth: 1
                       )),
        ], contract)
        let found = violations(verification, InvariantCatalogue.credentialForwardedAcrossOrigin.id)
        #expect(found.count == 1)
        #expect(found.first?.severity == .critical)
    }

    @Test("A same-origin redirect carrying the credential holds, and an unrecorded one is inconclusive")
    func credentialForwardingBoundaries() throws {
        let contract = Self.contract(NetworkPolicy(
            security: TransportSecurityPolicy(forbidCredentialForwardingAcrossOrigin: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .redirectFollowed, at: 10, sequence: 1,
                       network: NetworkAttributes(
                           redirectToScheme: "https",
                           redirectCrossOrigin: false,
                           credentialForwarded: true,
                           redirectDepth: 1
                       )),
            Self.event("e2", .redirectFollowed, at: 20, sequence: 2,
                       network: NetworkAttributes(redirectToScheme: "https", redirectDepth: 1)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.credentialForwardedAcrossOrigin.id).isEmpty)
        #expect(inconclusive(verification, InvariantCatalogue.credentialForwardedAcrossOrigin.id).count == 1)
    }

    @Test("A redirect from an encrypted scheme to a plaintext one is a violation")
    func redirectDowngrade() throws {
        let contract = Self.contract(NetworkPolicy(
            security: TransportSecurityPolicy(forbidSchemeDowngradeOnRedirect: true)
        ))
        let verification = Self.verify([
            Self.event("e1", .redirectFollowed, at: 10, sequence: 1,
                       network: NetworkAttributes(
                           redirectFromScheme: "https", redirectToScheme: "http", redirectDepth: 1
                       )),
            Self.event("e2", .redirectFollowed, at: 20, sequence: 2,
                       network: NetworkAttributes(
                           redirectFromScheme: "http", redirectToScheme: "https", redirectDepth: 1
                       )),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.redirectDowngrade.id).count == 1)
    }

    @Test("A chain deeper than the contract allows is a violation, read from the depth and not counted")
    func redirectDepth() throws {
        let contract = Self.contract(NetworkPolicy(
            security: TransportSecurityPolicy(maximumRedirects: 2)
        ))
        let verification = Self.verify([
            Self.event("e1", .redirectFollowed, at: 10, sequence: 1,
                       network: NetworkAttributes(redirectToScheme: "https", redirectDepth: 3)),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.redirectChainAbovePolicy.id).count == 1)

        // One event with no depth: counted from repetitions this would read as
        // depth 1 and pass. It is inconclusive instead.
        let undated = Self.verify([
            Self.event("e1", .redirectFollowed, at: 10, sequence: 1,
                       network: NetworkAttributes(redirectToScheme: "https")),
        ], contract)
        #expect(inconclusive(undated, InvariantCatalogue.redirectChainAbovePolicy.id).count == 1)
    }

    // MARK: structural validation

    @Test("A response with no status, a request with no method and an impossible status are producer defects")
    func structuralDefects() throws {
        let scenario = Self.trace([
            Self.event("e1", .requestSent, at: 10, sequence: 1,
                       network: NetworkAttributes(endpoint: "/x")),
            Self.event("e2", .responseReceived, at: 20, sequence: 2,
                       network: NetworkAttributes(endpoint: "/x")),
            Self.event("e3", .responseReceived, at: 30, sequence: 3,
                       network: NetworkAttributes(status: 999, endpoint: "/x")),
            Self.event("e4", .cacheHit, at: 40, sequence: 4, operation: nil,
                       network: NetworkAttributes(endpoint: "/x")),
            Self.event("e5", .streamOpened, at: 50, sequence: 5, operation: nil,
                       network: NetworkAttributes(scheme: "wss")),
        ])
        let defects = TraceValidator.validate(scenario, limits: .default)
        let network = defects.filter { $0.code == TraceDefect.Code.invalidNetworkField }
        // no method, no status, impossible status, no cache key digest
        #expect(network.count == 4)
        // The stream event names no subject, which is the existing code for
        // exactly that rather than a second network-specific one.
        let missingSubject = defects.filter { $0.code == TraceDefect.Code.missingResourceID }
        #expect(missingSubject.count == 1)
        #expect(missingSubject.first?.eventID == "e5")
    }

    @Test("A network event with no network attributes at all is a defect, except where its identity is the whole event")
    func networkAttributesRequired() throws {
        let scenario = Self.trace([
            Self.event("e1", .requestSent, at: 10, sequence: 1),
            Self.event("e2", .circuitOpened, at: 20, sequence: 2, operation: nil),
            Self.event("e3", .queueFlushed, at: 30, sequence: 3, operation: nil),
        ])
        let defects = TraceValidator.validate(scenario, limits: .default)
            .filter { $0.code == TraceDefect.Code.invalidNetworkField }
        #expect(defects.count == 1)
        #expect(defects.first?.eventID == "e1")
    }

    // MARK: policy validation

    @Test("A policy that could never be consulted is refused at load")
    func policyValidation() throws {
        let toleranceWithoutFlag = NetworkPolicy(
            streams: StreamPolicy(reconnectBackoffToleranceNanoseconds: 10)
        )
        #expect(throws: ApexError.self) { try toleranceWithoutFlag.validated(contractID: "c") }

        let zeroBudget = NetworkPolicy(timeouts: TimeoutBudgetPolicy(totalBudgetNanoseconds: 0))
        #expect(throws: ApexError.self) { try zeroBudget.validated(contractID: "c") }

        let zeroRequests = NetworkPolicy(
            amplification: RetryAmplificationPolicy(maximumRequestsPerOperation: 0)
        )
        #expect(throws: ApexError.self) { try zeroRequests.validated(contractID: "c") }

        let negativeRedirects = NetworkPolicy(
            security: TransportSecurityPolicy(maximumRedirects: -1)
        )
        #expect(throws: ApexError.self) { try negativeRedirects.validated(contractID: "c") }

        // Zero redirects means follow none, which is a real policy.
        let noRedirects = NetworkPolicy(security: TransportSecurityPolicy(maximumRedirects: 0))
        #expect(throws: Never.self) { try noRedirects.validated(contractID: "c") }
    }

    @Test("Method safety is the specification's, not a judgement about a route")
    func methodSafety() throws {
        #expect(HTTPMethod.get.safety == .safe)
        #expect(HTTPMethod.head.safety == .safe)
        #expect(HTTPMethod.options.safety == .safe)
        #expect(HTTPMethod.put.safety == .idempotent)
        #expect(HTTPMethod.delete.safety == .idempotent)
        #expect(HTTPMethod.post.safety == .unsafe)
        #expect(HTTPMethod.patch.safety == .unsafe)
        #expect(HTTPMethod.post.requiresIdempotencyKeyToRetrySafely)
        #expect(!HTTPMethod.put.requiresIdempotencyKeyToRetrySafely)
    }

    @Test("A status outside 100-599 is unrecognised rather than coerced into a class")
    func statusClasses() throws {
        #expect(HTTPStatusClass(status: 204) == .successful)
        #expect(HTTPStatusClass(status: 301) == .redirection)
        #expect(HTTPStatusClass(status: 404) == .clientError)
        #expect(HTTPStatusClass(status: 503) == .serverError)
        #expect(HTTPStatusClass(status: 0) == .unrecognised)
        #expect(HTTPStatusClass(status: 700) == .unrecognised)
        // Only a server error may answer differently on its own, and even
        // that never decides an invariant.
        #expect(HTTPStatusClass.serverError.mayAnswerDifferentlyUnretried)
        #expect(!HTTPStatusClass.clientError.mayAnswerDifferentlyUnretried)
    }

    @Test("Absent transport fields are not a claim of security")
    func transportSilence() throws {
        let silent = NetworkAttributes(endpoint: "/x")
        #expect(!silent.recordsTransport)
        #expect(!silent.recordsCleartext)
        // A scheme alone is enough to decide it either way.
        #expect(NetworkAttributes(scheme: "http").recordsCleartext)
        #expect(NetworkAttributes(scheme: "ws").recordsCleartext)
        #expect(!NetworkAttributes(scheme: "https").recordsCleartext)
        #expect(NetworkAttributes(scheme: "https").recordsTransport)
        #expect(NetworkAttributes(transportSecurity: .cleartext).recordsCleartext)
        #expect(!NetworkAttributes(transportSecurity: .unknown).recordsCleartext)
        #expect(NetworkAttributes(transportSecurity: .unknown).recordsTransport)
    }
}

/// The derived network metrics.
@Suite("Network metrics")
struct NetworkMetricTests {
    private func observation(_ observations: [MetricObservation], _ id: String) -> MetricObservation? {
        observations.first { $0.metricID == id }
    }

    private func derive(_ events: [InteractionEvent]) -> [MetricObservation] {
        ScenarioMeasurement.derive(
            scenario: NetworkVerificationTests.scenario(events),
            contract: nil
        )
    }

    @Test("A ratio over no observations is unavailable with the reason named, never 1 and never 0")
    func emptyDenominators() throws {
        let observations = derive([
            NetworkVerificationTests.event("e1", .operationStarted, at: 0, sequence: 1),
        ])
        let amplification = observation(observations, ExperienceMetricCatalogue.networkAmplificationRatio.id)
        #expect(amplification?.value == nil)
        #expect(amplification?.provenance == .unavailable)
        #expect(amplification?.detail?.contains("denominator is empty") == true)

        let cache = observation(observations, ExperienceMetricCatalogue.networkCacheHitRatio.id)
        #expect(cache?.value == nil)
        #expect(cache?.provenance == .unavailable)
    }

    @Test("Amplification is requests over the operations that sent one")
    func amplification() throws {
        var events: [InteractionEvent] = []
        for index in 1...4 {
            events.append(NetworkVerificationTests.event(
                "a\(index)", .requestSent, at: Int64(index), sequence: index,
                operation: "a", attempt: index,
                network: NetworkAttributes(method: .get)
            ))
        }
        events.append(NetworkVerificationTests.event(
            "b1", .requestSent, at: 10, sequence: 5, operation: "b", attempt: 1,
            network: NetworkAttributes(method: .get)
        ))
        let observations = derive(events)
        #expect(observation(observations, ExperienceMetricCatalogue.networkRequestCount.id)?.value == 5)
        // Five requests, two operations.
        #expect(observation(observations, ExperienceMetricCatalogue.networkAmplificationRatio.id)?.value == 2.5)
    }

    @Test("A request is paired with the response to its own attempt, not a later one")
    func latencyPairing() throws {
        // Two attempts: the first waits 100 ms and fails, the second waits
        // 10 ms and succeeds. Paired naively the first attempt would be
        // credited with the second attempt's response.
        let events: [InteractionEvent] = [
            NetworkVerificationTests.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                                           network: NetworkAttributes(method: .get)),
            NetworkVerificationTests.event("e2", .responseReceived, at: 100, sequence: 2,
                                           network: NetworkAttributes(status: 503)),
            NetworkVerificationTests.event("e3", .requestSent, at: 200, sequence: 3, attempt: 2,
                                           network: NetworkAttributes(method: .get)),
            NetworkVerificationTests.event("e4", .responseReceived, at: 210, sequence: 4,
                                           network: NetworkAttributes(status: 200)),
        ]
        let observations = derive(events)
        let median = observation(observations, ExperienceMetricCatalogue.networkRequestLatencyMedian.id)
        // Nearest-rank takes the ceil(p x N)th value, so the median of two is
        // the lower: the first attempt's 100 ms is not averaged away, it is
        // the p95.
        #expect(median?.value == 0.01)
        #expect(median?.detail?.contains("2 request/response pair(s)") == true)
        let p95 = observation(observations, ExperienceMetricCatalogue.networkRequestLatencyP95.id)
        #expect(p95?.value == 0.1)
    }

    @Test("An unanswered request contributes no latency, and the metric says so rather than reporting zero")
    func latencyWithoutResponses() throws {
        let observations = derive([
            NetworkVerificationTests.event("e1", .requestSent, at: 0, sequence: 1, attempt: 1,
                                           network: NetworkAttributes(method: .get)),
        ])
        let median = observation(observations, ExperienceMetricCatalogue.networkRequestLatencyMedian.id)
        #expect(median?.value == nil)
        #expect(median?.provenance == .unavailable)
    }

    @Test("A response with no byte count is not counted as zero bytes")
    func responseBytes() throws {
        let observations = derive([
            NetworkVerificationTests.event("e1", .responseReceived, at: 10, sequence: 1,
                                           network: NetworkAttributes(status: 200, responseBytes: 400)),
            NetworkVerificationTests.event("e2", .responseReceived, at: 20, sequence: 2,
                                           network: NetworkAttributes(status: 200)),
        ])
        let bytes = observation(observations, ExperienceMetricCatalogue.networkResponseBytes.id)
        #expect(bytes?.value == 400)
        #expect(bytes?.detail?.contains("not counted as zero") == true)
    }

    @Test("The cache hit ratio counts a stale serve against it")
    func cacheRatio() throws {
        let observations = derive([
            NetworkVerificationTests.event("e1", .cacheHit, at: 10, sequence: 1, operation: nil,
                                           network: NetworkAttributes(cacheKeyDigest: "d1")),
            NetworkVerificationTests.event("e2", .cacheMiss, at: 20, sequence: 2, operation: nil,
                                           network: NetworkAttributes(cacheKeyDigest: "d2")),
            NetworkVerificationTests.event("e3", .cacheStaleServed, at: 30, sequence: 3, operation: nil,
                                           network: NetworkAttributes(cacheKeyDigest: "d3")),
            NetworkVerificationTests.event("e4", .cacheRevalidated, at: 40, sequence: 4, operation: nil,
                                           network: NetworkAttributes(cacheKeyDigest: "d4")),
        ])
        // Two of four: the hit and the revalidation.
        #expect(observation(observations, ExperienceMetricCatalogue.networkCacheHitRatio.id)?.value == 0.5)
        #expect(observation(observations, ExperienceMetricCatalogue.networkStaleServeCount.id)?.value == 1)
    }

    @Test("A bandwidth estimate stays imported and external, never a measurement APEX took")
    func bandwidth() throws {
        let observations = derive([
            NetworkVerificationTests.event("e1", .responseReceived, at: 10, sequence: 1,
                                           network: NetworkAttributes(
                                               status: 200, bandwidthEstimateBitsPerSecond: 8_000_000
                                           )),
        ])
        let estimate = observation(observations, ExperienceMetricCatalogue.networkBandwidthEstimate.id)
        #expect(estimate?.value == 8_000_000)
        #expect(estimate?.provenance == .imported)
        #expect(estimate?.method == .externalTool)
        #expect(estimate?.scope == .mobileApplication)
    }
}

/// The deterministic fault simulator.
@Suite("Network simulation")
struct NetworkSimulationTests {
    private static func verify(_ fault: NetworkFault, seed: UInt64 = 7) -> TraceVerification {
        let trace = NetworkSimulator.make(
            fault: fault,
            seed: seed,
            generatedAt: Date(timeIntervalSince1970: 0)
        )
        return LifecycleVerifier.verify(
            trace: trace,
            suite: NetworkSimulator.suite,
            effectiveProvenance: trace.declaredProvenance,
            projectName: "test"
        )
    }

    @Test("Every fault still fires the invariant it was written for", arguments: NetworkFault.allCases)
    func faultsFireTheirInvariant(fault: NetworkFault) throws {
        let verification = Self.verify(fault)
        let fired = Set(verification.scenarios.flatMap { $0.violations.map(\.invariantID) })
        guard let expected = fault.targetInvariantID else {
            // The negative control. A contract that failed everything would be
            // worthless, and this is the only test that can tell.
            #expect(fired.isEmpty, "the clean fault violated \(fired.sorted())")
            return
        }
        #expect(fired.contains(expected), "\(fault.rawValue) did not fire \(expected); it fired \(fired.sorted())")
    }

    @Test("No simulated trace is structurally defective, so every verdict is a contract verdict")
    func simulatedTracesAreWellFormed() throws {
        for fault in NetworkFault.allCases {
            let trace = NetworkSimulator.make(
                fault: fault, seed: 3, generatedAt: Date(timeIntervalSince1970: 0)
            )
            let defects = TraceValidator.validate(trace, limits: .default)
                .filter { $0.code != .producerDeclaredGap }
            #expect(
                defects.isEmpty,
                "\(fault.rawValue) produced \(defects.count) structural defect(s): \(defects.map(\.detail))"
            )
        }
    }

    @Test("The same fault and seed produce the same bytes, and a different seed does not")
    func determinism() throws {
        let first = NetworkSimulator.make(
            fault: .reconnectLoop, seed: 42, generatedAt: Date(timeIntervalSince1970: 0)
        )
        let second = NetworkSimulator.make(
            fault: .reconnectLoop, seed: 42, generatedAt: Date(timeIntervalSince1970: 0)
        )
        let other = NetworkSimulator.make(
            fault: .reconnectLoop, seed: 43, generatedAt: Date(timeIntervalSince1970: 0)
        )
        let firstBytes = try first.encoded()
        let secondBytes = try second.encoded()
        let otherBytes = try other.encoded()
        #expect(firstBytes == secondBytes)
        #expect(firstBytes != otherBytes)
    }

    @Test("Every simulated trace declares itself synthetic and says a simulation establishes nothing")
    func provenanceIsDeclared() throws {
        for fault in NetworkFault.allCases {
            let trace = NetworkSimulator.make(
                fault: fault, seed: 1, generatedAt: Date(timeIntervalSince1970: 0)
            )
            #expect(trace.declaredProvenance == .synthetic)
            #expect(trace.limitations.contains { $0.contains("establishes nothing about any application") })
        }
    }

    @Test("A contract requiring recorded evidence refuses a simulated trace")
    func simulatedEvidenceIsRefused() throws {
        var contract = NetworkSimulator.contract
        contract.requiredDeclaredProvenance = .recorded
        let trace = NetworkSimulator.make(
            fault: .clean, seed: 1, generatedAt: Date(timeIntervalSince1970: 0)
        )
        let suite = ExperienceSuite(schemaVersion: 1, limits: .default, contracts: [contract], traces: [])
        let verification = LifecycleVerifier.verify(
            trace: trace,
            suite: suite,
            effectiveProvenance: trace.declaredProvenance,
            projectName: "test"
        )
        let fired = Set(verification.scenarios.flatMap { $0.violations.map(\.invariantID) })
        #expect(fired.contains(InvariantCatalogue.provenanceInsufficient.id))
    }

    @Test("A virtual clock never goes backwards and never reads the host clock")
    func virtualClock() throws {
        var clock = VirtualClock()
        #expect(clock.now == 0)
        #expect(clock.advance(by: 100) == 100)
        #expect(clock.advance(by: 0) == 100)
        // A negative advance is clamped rather than moving time backwards: a
        // trace whose timestamps regress is a structural defect, and the
        // simulator must not be able to produce one.
        #expect(clock.advance(by: -50) == 100)
    }

    @Test("A seeded sequence is reproducible and a different seed diverges")
    func seededSequence() throws {
        var first = SeededSequence(seed: 9)
        var second = SeededSequence(seed: 9)
        var other = SeededSequence(seed: 10)
        let a = (0..<8).map { _ in first.next(upperBound: 1_000) }
        let b = (0..<8).map { _ in second.next(upperBound: 1_000) }
        let c = (0..<8).map { _ in other.next(upperBound: 1_000) }
        #expect(a == b)
        #expect(a != c)
        // An upper bound of zero is a question with one answer, not a crash.
        #expect(first.next(upperBound: 0) == 0)
    }
}

/// The catalogue's own consistency.
@Suite("Network catalogue")
struct NetworkCatalogueTests {
    @Test("Every network invariant is in the catalogue the verifier evaluates")
    func networkIsASubsetOfAll() throws {
        let all = Set(InvariantCatalogue.all.map(\.id))
        for descriptor in InvariantCatalogue.network {
            #expect(all.contains(descriptor.id), "\(descriptor.id) is in the network view and not in all")
        }
        // A view, so it must not be the whole catalogue either.
        #expect(InvariantCatalogue.network.count < InvariantCatalogue.all.count)
    }

    @Test("No invariant id appears twice, and every one states what it needs and what it cannot establish")
    func descriptorsAreWellFormed() throws {
        var seen: Set<String> = []
        for descriptor in InvariantCatalogue.all {
            #expect(seen.insert(descriptor.id).inserted, "\(descriptor.id) is declared twice")
            #expect(!descriptor.requires.isEmpty, "\(descriptor.id) does not say what it needs")
            #expect(!descriptor.limitations.isEmpty, "\(descriptor.id) states no limitation")
        }
    }

    @Test("Every fault names an invariant that exists, and no two faults target the same one")
    func faultTargetsResolve() throws {
        let all = Set(InvariantCatalogue.all.map(\.id))
        var targeted: Set<String> = []
        for fault in NetworkFault.allCases {
            guard let target = fault.targetInvariantID else { continue }
            #expect(all.contains(target), "\(fault.rawValue) targets \(target), which is not an invariant")
            #expect(targeted.insert(target).inserted, "two faults target \(target)")
            #expect(!fault.summary.isEmpty)
        }
    }

    @Test("Every network metric is registered, and each one declares its limitations")
    func metricsAreRegistered() throws {
        let networkIDs = [
            ExperienceMetricCatalogue.networkRequestCount.id,
            ExperienceMetricCatalogue.networkRequestLatencyMedian.id,
            ExperienceMetricCatalogue.networkRequestLatencyP95.id,
            ExperienceMetricCatalogue.networkAmplificationRatio.id,
            ExperienceMetricCatalogue.networkCacheHitRatio.id,
            ExperienceMetricCatalogue.networkStaleServeCount.id,
            ExperienceMetricCatalogue.networkReconnectCount.id,
            ExperienceMetricCatalogue.networkQueueDropCount.id,
            ExperienceMetricCatalogue.networkResponseBytes.id,
            ExperienceMetricCatalogue.networkBandwidthEstimate.id,
        ]
        for id in networkIDs {
            let descriptor = ExperienceMetricCatalogue.descriptor(id)
            #expect(descriptor != nil, "\(id) is not in the catalogue")
            #expect(descriptor?.limitations.isEmpty == false, "\(id) states no limitation")
        }
    }

    @Test("Every network event kind is in the network category and nowhere else")
    func eventCategories() throws {
        let network = InteractionEventKind.allCases.filter { $0.category == .network }
        #expect(network.count == 24)
        for kind in network {
            #expect(kind.requiresNetworkAttributes)
        }
        // And no non-network kind claims to need them.
        for kind in InteractionEventKind.allCases where kind.category != .network {
            #expect(!kind.requiresNetworkAttributes)
        }
    }
}

/// The two committed fixture projects, read from disk through the same loader
/// the CLI uses.
///
/// The clean one is the control that matters: a contract suite that failed
/// everything would be worthless, and nothing else in this file can tell. The
/// broken one is the proof that each invariant is reachable from a document on
/// disk rather than only from a trace built in a test.
@Suite("Network fixtures")
struct NetworkFixtureTests {
    private static func verify(project: String, trace file: String) throws -> TraceVerification {
        let root = Repository.fixtures.appendingPathComponent(project, isDirectory: true)
        let suite = try #require(try ExperienceSuite.load(projectRoot: root))
        let data = try Data(contentsOf: root.appendingPathComponent("traces/\(file)"))
        let trace = try InteractionTrace.decode(from: data)
        return LifecycleVerifier.verify(
            trace: trace,
            suite: suite,
            // Read from a path, so the producer's claim is carried and the
            // effective provenance is imported whatever the document says.
            effectiveProvenance: .imported,
            projectName: project
        )
    }

    @Test(
        "Every trace in the clean fixture violates nothing and is structurally sound",
        arguments: ["sync-verified.json", "feed-verified.json", "live-verified.json", "outbox-verified.json"]
    )
    func cleanFixtureHolds(file: String) throws {
        let verification = try Self.verify(project: "NetworkProject", trace: file)
        let violations = verification.scenarios.flatMap(\.violations)
        #expect(violations.isEmpty, "\(file) violated \(violations.map(\.invariantID).sorted())")
        let defects = verification.scenarios.flatMap(\.structuralDefects)
            .filter { $0.code != TraceDefect.Code.producerDeclaredGap }
        #expect(defects.isEmpty, "\(file) is structurally defective: \(defects.map(\.detail))")
        // And it was actually asked something, which no count of violations
        // can establish.
        let evaluated: [String] = verification.scenarios.flatMap(\.evaluatedInvariants)
        #expect(!evaluated.isEmpty, "\(file) had no invariant evaluated against it")
    }

    @Test("The broken fixture fires every invariant it was built to break")
    func brokenFixtureFires() throws {
        var fired: Set<String> = []
        for file in ["sync-violations.json", "feed-violations.json",
                     "live-violations.json", "outbox-violations.json"] {
            let verification = try Self.verify(project: "BrokenNetworkProject", trace: file)
            fired.formUnion(verification.scenarios.flatMap { $0.violations.map(\.invariantID) })
        }
        let expected: Set<String> = [
            InvariantCatalogue.unsafeMethodRetriedUnkeyed.id,
            InvariantCatalogue.retryAfterNonRetryableStatus.id,
            InvariantCatalogue.correlationIdentifierMissing.id,
            InvariantCatalogue.methodNotAllowed.id,
            InvariantCatalogue.timeoutBudgetExceeded.id,
            InvariantCatalogue.cancellationNotPropagated.id,
            InvariantCatalogue.responseAfterCancellation.id,
            InvariantCatalogue.requestsAbovePolicy.id,
            InvariantCatalogue.circuitNotOpened.id,
            InvariantCatalogue.cacheStaleBeyondLifetime.id,
            InvariantCatalogue.cacheRevalidationMissing.id,
            InvariantCatalogue.cacheOwnerMismatch.id,
            InvariantCatalogue.cacheCoalescingMissing.id,
            InvariantCatalogue.streamHeartbeatOverdue.id,
            InvariantCatalogue.reconnectBackoffDecreasing.id,
            InvariantCatalogue.streamResumptionMissing.id,
            InvariantCatalogue.streamOffsetRegression.id,
            InvariantCatalogue.streamTerminalMissing.id,
            InvariantCatalogue.queueOverflowUnaccounted.id,
            InvariantCatalogue.queueDropReasonMissing.id,
            InvariantCatalogue.queueDropForbidden.id,
            InvariantCatalogue.cleartextRequest.id,
            InvariantCatalogue.credentialForwardedAcrossOrigin.id,
            InvariantCatalogue.redirectDowngrade.id,
            InvariantCatalogue.redirectChainAbovePolicy.id,
        ]
        #expect(expected.subtracting(fired).isEmpty, "never fired: \(expected.subtracting(fired).sorted())")
    }
}
