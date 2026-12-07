import ApexCore
import ApexExperience
import Foundation
import Testing

/// The retry, deadline and persistence invariants.
///
/// Two kinds of test here, and the difference matters. Most build a trace by
/// hand to exercise one invariant in isolation. The last suite,
/// ``DurableWriteRecoveryTests``, does real work: it writes a file, interrupts
/// the write, recovers it, and records what happened with ``TraceRecorder``.
/// That one is the only test in this file whose events describe something that
/// actually occurred, and even it establishes nothing about durability under
/// power loss — see
/// [Documentation/reliability/limitations.md](Documentation/reliability/limitations.md).
@Suite("Reliability contracts")
struct ReliabilityVerificationTests {
    static let ms: Int64 = 1_000_000

    static func scenario(_ events: [InteractionEvent], gaps: [String] = []) -> InteractionScenario {
        InteractionScenario(
            scenarioID: "sync",
            title: "Sync",
            contractID: "sync",
            clocks: [ClockDeclaration(id: "monotonic", kind: .monotonic)],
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
        operation: String? = "sync.upload",
        record: String? = nil,
        attempt: Int? = nil,
        deadline: Int64? = nil,
        category: FailureCategory? = nil,
        key: String? = nil,
        owner: ResourceOwner? = nil,
        clock: String = "monotonic"
    ) -> InteractionEvent {
        InteractionEvent(
            id: id, kind: kind, timestampNanoseconds: milliseconds * ms,
            clockID: clock, sequence: sequence,
            operationID: operation, resourceOwner: owner,
            failureCategory: category, attempt: attempt,
            deadlineNanoseconds: deadline.map { $0 * ms },
            recordID: record, idempotencyKey: key
        )
    }

    static func contract(
        retry: RetryPolicy = RetryPolicy(),
        deadline: DeadlinePolicy = DeadlinePolicy(),
        records: [PersistenceContract] = []
    ) -> ScenarioContract {
        ScenarioContract(
            id: "sync",
            description: "Sync",
            scenarios: [IdentityPattern("sync")],
            operations: [OperationContract(
                operations: IdentityPattern("sync.*"),
                retry: retry,
                deadline: deadline
            )],
            records: records
        )
    }

    static func verify(
        _ events: [InteractionEvent],
        _ contract: ScenarioContract,
        gaps: [String] = []
    ) -> ScenarioVerification {
        LifecycleVerifier.verify(
            scenario: scenario(events, gaps: gaps),
            contract: contract,
            limits: .default,
            declaredProvenance: .recorded
        )
    }

    private func violations(_ verification: ScenarioVerification, _ invariantID: String) -> [ExperienceViolation] {
        verification.violations.filter { $0.invariantID == invariantID }
    }

    // MARK: nothing is evaluated that was not declared

    @Test("A contract declaring no retry policy evaluates no retry invariant")
    func nothingIsEvaluatedByDefault() throws {
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .timeout),
            Self.event("e3", .operationRetried, at: 11, sequence: 3, attempt: 99),
            Self.event("e4", .operationCompleted, at: 20, sequence: 4),
        ], Self.contract())
        // Attempt 99 against no declared maximum is not a violation and not a
        // pass: the invariant was never evaluated, and absence of a finding is
        // not evidence of correctness.
        #expect(verification.violations.isEmpty)
        for descriptor in InvariantCatalogue.reliability {
            #expect(
                !verification.evaluatedInvariants.contains(descriptor.id),
                "\(descriptor.id) was evaluated against a contract that declares nothing"
            )
        }
    }

    // MARK: retry budget

    @Test("An attempt above the declared maximum is a violation, read from the attempt and not counted")
    func retryBudget() throws {
        let contract = Self.contract(retry: RetryPolicy(maximumAttempts: 3))
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .timeout),
            Self.event("e3", .operationRetried, at: 50, sequence: 3, attempt: 4),
            Self.event("e4", .operationCompleted, at: 60, sequence: 4, attempt: 4),
        ], contract)
        let found = violations(verification, InvariantCatalogue.retryBudgetExceeded.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("attempt 4") == true)
        #expect(found.first?.detail.contains("allows 3") == true)
    }

    @Test("A retry budget spent with no terminal event is reported, not read as a success")
    func retryExhaustedSilently() throws {
        let contract = Self.contract(retry: RetryPolicy(maximumAttempts: 2))
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .unavailable),
            Self.event("e3", .operationRetried, at: 50, sequence: 3, attempt: 2),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.retryExhaustedSilently.id).count == 1)
    }

    @Test("An operation whose only recorded event is its outcome has reported one")
    func terminalWithoutAnAttemptEventIsAnOutcome() throws {
        // A late response applied under a new operation id records a
        // completion and nothing else. Reading that as "spent its budget and
        // said nothing" was a defect the demonstration fixture exposed.
        let verification = Self.verify([
            Self.event("e1", .operationCompleted, at: 10, sequence: 1, attempt: 3),
        ], Self.contract(retry: RetryPolicy(maximumAttempts: 3)))
        #expect(violations(verification, InvariantCatalogue.retryExhaustedSilently.id).isEmpty)
        #expect(verification.evaluatedInvariants.contains(InvariantCatalogue.retryExhaustedSilently.id))
    }

    @Test("A retry carrying no attempt leaves the budget undecided rather than satisfied")
    func retryWithNoAttemptIsUndecided() throws {
        // The trace validator calls this a defect in the producer. The
        // verifier does not get to assume the budget was respected because
        // the number is missing.
        let events = [
            Self.event("e1", .operationStarted, at: 0, sequence: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .timeout),
            Self.event("e3", .operationRetried, at: 50, sequence: 3),
        ]
        let verification = Self.verify(events, Self.contract(retry: RetryPolicy(maximumAttempts: 2)))
        #expect(violations(verification, InvariantCatalogue.retryBudgetExceeded.id).isEmpty)
        #expect(verification.inconclusive.contains { $0.invariantID == InvariantCatalogue.retryExhaustedSilently.id })
        let defects = TraceValidator.validate(InteractionTrace(
            traceID: "t", generatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            producer: TraceProducer(name: "test", version: "1"),
            declaredProvenance: .recorded, scenarios: [Self.scenario(events)]
        ))
        #expect(defects.contains { $0.code == TraceDefect.Code.invalidReliabilityField && $0.eventID == "e3" })
    }

    // MARK: retryable categories

    @Test("A retry after a category the contract excludes is a violation")
    func nonRetryableFailure() throws {
        let contract = Self.contract(retry: RetryPolicy(retryableFailures: [.timeout, .unavailable]))
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .invalidInput),
            Self.event("e3", .operationRetried, at: 50, sequence: 3, attempt: 2),
        ], contract)
        let found = violations(verification, InvariantCatalogue.retryAfterNonRetryableFailure.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("invalid_input") == true)
    }

    @Test("An unclassified failure is inconclusive, because the list cannot judge what has no category")
    func unclassifiedFailureIsInconclusive() throws {
        let contract = Self.contract(retry: RetryPolicy(retryableFailures: [.timeout]))
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2),
            Self.event("e3", .operationRetried, at: 50, sequence: 3, attempt: 2),
        ], contract)
        #expect(violations(verification, InvariantCatalogue.retryAfterNonRetryableFailure.id).isEmpty)
        #expect(verification.inconclusive.contains {
            $0.invariantID == InvariantCatalogue.retryAfterNonRetryableFailure.id
        })
    }

    @Test("A category's advisory retryability never decides a finding; the contract does")
    func contractDecidesNotTheCategory() throws {
        // `conflict` changes without intervention, so the advisory property is
        // true. A contract that excludes it still refuses the retry: a
        // conflict on a payment is not retryable however a general rule reads.
        #expect(FailureCategory.conflict.changesWithoutIntervention)
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .conflict),
            Self.event("e3", .operationRetried, at: 50, sequence: 3, attempt: 2),
        ], Self.contract(retry: RetryPolicy(retryableFailures: [.timeout])))
        #expect(violations(verification, InvariantCatalogue.retryAfterNonRetryableFailure.id).count == 1)
    }

    // MARK: backoff

    @Test("A shrinking gap between retries is a violation, and jitter tolerance is honoured")
    func backoffDecreasing() throws {
        let events = [
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .timeout),
            Self.event("e3", .operationRetried, at: 110, sequence: 3, attempt: 2),
            Self.event("e4", .operationFailed, at: 120, sequence: 4, category: .timeout),
            Self.event("e5", .operationRetried, at: 150, sequence: 5, attempt: 3),
        ]
        // 100 ms then 30 ms: a drop of 70 ms.
        let strict = Self.verify(events, Self.contract(retry: RetryPolicy(requireNonDecreasingBackoff: true)))
        #expect(violations(strict, InvariantCatalogue.backoffDecreasing.id).count == 1)

        let tolerant = Self.verify(events, Self.contract(retry: RetryPolicy(
            requireNonDecreasingBackoff: true, backoffToleranceNanoseconds: 100 * Self.ms
        )))
        #expect(violations(tolerant, InvariantCatalogue.backoffDecreasing.id).isEmpty)
    }

    @Test("An immediate retry is below a declared minimum backoff")
    func backoffBelowMinimum() throws {
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .unavailable),
            Self.event("e3", .operationRetried, at: 10, sequence: 3, attempt: 2),
        ], Self.contract(retry: RetryPolicy(minimumBackoffNanoseconds: 50 * Self.ms)))
        #expect(violations(verification, InvariantCatalogue.backoffBelowMinimum.id).count == 1)
    }

    @Test("Two clock domains make a backoff inconclusive rather than a computed interval")
    func backoffAcrossClocks() throws {
        var scenario = Self.scenario([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .timeout),
            Self.event("e3", .operationRetried, at: 50, sequence: 3, attempt: 2, clock: "wall"),
        ])
        scenario.clocks.append(ClockDeclaration(id: "wall", kind: .wallClock))
        let verification = LifecycleVerifier.verify(
            scenario: scenario,
            contract: Self.contract(retry: RetryPolicy(minimumBackoffNanoseconds: 500 * Self.ms)),
            limits: .default,
            declaredProvenance: .recorded
        )
        #expect(violations(verification, InvariantCatalogue.backoffBelowMinimum.id).isEmpty)
        #expect(verification.inconclusive.contains {
            $0.invariantID == InvariantCatalogue.backoffBelowMinimum.id
        })
    }

    // MARK: idempotency

    @Test("An attempt with no idempotency key is a violation when the contract requires one")
    func missingIdempotencyKey() throws {
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1, key: "order-7"),
            Self.event("e2", .operationFailed, at: 10, sequence: 2, category: .timeout),
            Self.event("e3", .operationRetried, at: 50, sequence: 3, attempt: 2),
        ], Self.contract(retry: RetryPolicy(requireIdempotencyKey: true)))
        let found = violations(verification, InvariantCatalogue.idempotencyKeyMissing.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("1 of 2") == true)
    }

    @Test("Two completions under one key are a duplicate side effect, and the key is never printed")
    func duplicateSideEffect() throws {
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1, key: "order-7"),
            Self.event("e2", .operationCompleted, at: 10, sequence: 2, attempt: 1, key: "order-7"),
            Self.event("e3", .operationCompleted, at: 60, sequence: 3, attempt: 2, key: "order-7"),
        ], Self.contract(retry: RetryPolicy(requireIdempotencyKey: true, forbidDuplicateSideEffects: true)))
        let found = violations(verification, InvariantCatalogue.duplicateSideEffect.id)
        #expect(found.count == 1)
        #expect(found.first?.severity == .critical)
        // A product that derives a key from a payment reference must not get
        // that reference printed into a report.
        #expect(found.first?.subject.contains("order-7") == false)
        #expect(found.first?.subject.hasPrefix("key:") == true)
    }

    @Test("Forbidding duplicate side effects without requiring a key is refused at load")
    func duplicateWithoutKeyIsRefused() throws {
        #expect(throws: ApexError.self) {
            try Self.contract(retry: RetryPolicy(forbidDuplicateSideEffects: true)).validated()
        }
    }

    @Test("Redacting a trace removes idempotency keys and says the invariant can no longer be evaluated")
    func redactionRemovesKeys() throws {
        let trace = InteractionTrace(
            traceID: "t", generatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            producer: TraceProducer(name: "test", version: "1"),
            declaredProvenance: .recorded,
            scenarios: [Self.scenario([
                Self.event("e1", .operationCompleted, at: 10, sequence: 1, key: "order-7"),
            ])]
        )
        let redacted = ExperienceRedaction.redacted(trace)
        #expect(redacted.scenarios[0].events[0].idempotencyKey == nil)
        #expect(redacted.limitations.contains { $0.contains("Idempotency keys were removed") })
    }

    // MARK: deadlines

    @Test("A terminal event past the deadline the events declare is a violation")
    func deadlineExceeded() throws {
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, deadline: 100),
            Self.event("e2", .operationCompleted, at: 140, sequence: 2),
        ], Self.contract(deadline: DeadlinePolicy(enforceDeclaredDeadline: true)))
        let found = violations(verification, InvariantCatalogue.deadlineExceeded.id)
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("deadline") == true)
    }

    @Test("No declared deadline is inconclusive: APEX supplies none of its own")
    func noDeclaredDeadline() throws {
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1),
            Self.event("e2", .operationCompleted, at: 40_000, sequence: 2),
        ], Self.contract(deadline: DeadlinePolicy(enforceDeclaredDeadline: true)))
        #expect(verification.violations.isEmpty)
        #expect(verification.inconclusive.contains { $0.invariantID == InvariantCatalogue.deadlineExceeded.id })
    }

    @Test("Completing past a deadline with no timeout recorded is a deadline nothing enforces")
    func deadlinePassedWithoutTimeout() throws {
        let contract = Self.contract(deadline: DeadlinePolicy(requireTimeoutEventPastDeadline: true))
        let late = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, deadline: 100),
            Self.event("e2", .operationCompleted, at: 140, sequence: 2),
        ], contract)
        #expect(violations(late, InvariantCatalogue.deadlinePassedWithoutTimeout.id).count == 1)

        let honoured = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1, deadline: 100),
            Self.event("e2", .operationTimedOut, at: 101, sequence: 2),
        ], contract)
        #expect(violations(honoured, InvariantCatalogue.deadlinePassedWithoutTimeout.id).isEmpty)
    }

    @Test("A timeout is terminal, so work after it is a lifecycle defect")
    func timeoutIsTerminal() throws {
        #expect(InteractionEventKind.operationTimedOut.isOperationTerminal)
        let verification = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1),
            Self.event("e2", .operationTimedOut, at: 100, sequence: 2),
            Self.event("e3", .operationCompleted, at: 140, sequence: 3),
        ], ScenarioContract(
            id: "sync",
            description: "Sync",
            scenarios: [IdentityPattern("sync")],
            operations: [OperationContract(
                operations: IdentityPattern("sync.*"), requireTerminalEvent: true
            )]
        ))
        #expect(violations(verification, InvariantCatalogue.terminalReentry.id).count == 1)
        // And a retry between them is the legitimate case, so it is not one.
        let retried = Self.verify([
            Self.event("e1", .operationStarted, at: 0, sequence: 1),
            Self.event("e2", .operationFailed, at: 100, sequence: 2, category: .timeout),
            Self.event("e3", .operationRetried, at: 200, sequence: 3, attempt: 2),
            Self.event("e4", .operationCompleted, at: 240, sequence: 4),
        ], ScenarioContract(
            id: "sync",
            description: "Sync",
            scenarios: [IdentityPattern("sync")],
            operations: [OperationContract(
                operations: IdentityPattern("sync.*"), requireTerminalEvent: true
            )]
        ))
        #expect(violations(retried, InvariantCatalogue.terminalReentry.id).isEmpty)
    }

    // MARK: persistence

    static func recordContract(
        terminal: Bool = false,
        recovery: Bool = false,
        duplicates: Bool = false,
        owner: ResourceOwnerScope? = nil
    ) -> ScenarioContract {
        ScenarioContract(
            id: "sync",
            description: "Sync",
            scenarios: [IdentityPattern("sync")],
            records: [PersistenceContract(
                records: IdentityPattern("activity-*"),
                requireTerminalEvent: terminal,
                requireRecoveryAfterInterruption: recovery,
                forbidDuplicateCommits: duplicates,
                ownerScope: owner
            )]
        )
    }

    @Test("A write that began and neither committed nor was interrupted is a violation")
    func persistenceTerminalMissing() throws {
        let verification = Self.verify([
            Self.event("e1", .persistenceBegan, at: 0, sequence: 1, operation: nil, record: "activity-1"),
        ], Self.recordContract(terminal: true))
        #expect(violations(verification, InvariantCatalogue.persistenceTerminalMissing.id).count == 1)
    }

    @Test("An interruption nobody recovered from is a violation; one followed by a commit is not")
    func persistenceRecovery() throws {
        let unrecovered = Self.verify([
            Self.event("e1", .persistenceBegan, at: 0, sequence: 1, operation: nil, record: "activity-1"),
            Self.event("e2", .persistenceInterrupted, at: 10, sequence: 2, operation: nil, record: "activity-1"),
        ], Self.recordContract(recovery: true))
        #expect(violations(unrecovered, InvariantCatalogue.persistenceUnrecovered.id).count == 1)

        let recovered = Self.verify([
            Self.event("e1", .persistenceBegan, at: 0, sequence: 1, operation: nil, record: "activity-1"),
            Self.event("e2", .persistenceInterrupted, at: 10, sequence: 2, operation: nil, record: "activity-1"),
            Self.event("e3", .checkpointRestored, at: 20, sequence: 3, operation: nil, record: "activity-1"),
            Self.event("e4", .persistenceCommitted, at: 30, sequence: 4, operation: nil, record: "activity-1"),
        ], Self.recordContract(recovery: true))
        #expect(violations(recovered, InvariantCatalogue.persistenceUnrecovered.id).isEmpty)
    }

    @Test("One record committed under two accounts is critical, and neither account is printed")
    func persistenceOwnerMismatch() throws {
        let verification = Self.verify([
            Self.event(
                "e1", .persistenceCommitted, at: 10, sequence: 1, operation: nil, record: "activity-1",
                owner: ResourceOwner(scope: .account, identifier: "user-a@example.com")
            ),
            Self.event(
                "e2", .persistenceCommitted, at: 20, sequence: 2, operation: nil, record: "activity-1",
                owner: ResourceOwner(scope: .account, identifier: "user-b@example.com")
            ),
        ], Self.recordContract(owner: .account))
        let found = violations(verification, InvariantCatalogue.persistenceOwnerMismatch.id)
        #expect(found.count == 1)
        #expect(found.first?.severity == .critical)
        #expect(found.first?.detail.contains("example.com") == false)
    }

    @Test("A persistence event with no recordID is a structural defect")
    func persistenceWithoutRecordID() throws {
        let defects = TraceValidator.validate(InteractionTrace(
            traceID: "t", generatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            producer: TraceProducer(name: "test", version: "1"),
            declaredProvenance: .recorded,
            scenarios: [Self.scenario([
                Self.event("e1", .persistenceCommitted, at: 10, sequence: 1, operation: nil),
            ])]
        ))
        #expect(defects.contains { $0.code == TraceDefect.Code.missingRecordID })
    }

    // MARK: metrics

    @Test("A ratio over an empty denominator is unavailable with the reason named, never zero")
    func emptyDenominator() throws {
        let observations = ScenarioMeasurement.derive(
            scenario: Self.scenario([
                Self.event("e1", .operationStarted, at: 0, sequence: 1, attempt: 1),
            ]),
            contract: nil
        )
        let success = try #require(
            observations.first { $0.metricID == ExperienceMetricCatalogue.operationSuccessRatio.id }
        )
        #expect(success.value == nil)
        #expect(success.provenance == .unavailable)
        #expect(success.detail?.contains("denominator is empty") == true)
        #expect(success.detail?.contains("none reached a terminal event") == true)
    }

    @Test("An operation still in flight is in neither term of the ratio, and the count says so")
    func inFlightExcluded() throws {
        let observations = ScenarioMeasurement.derive(
            scenario: Self.scenario([
                Self.event("e1", .operationStarted, at: 0, sequence: 1, operation: "sync.a"),
                Self.event("e2", .operationCompleted, at: 10, sequence: 2, operation: "sync.a"),
                Self.event("e3", .operationStarted, at: 20, sequence: 3, operation: "sync.b"),
            ]),
            contract: nil
        )
        let success = try #require(
            observations.first { $0.metricID == ExperienceMetricCatalogue.operationSuccessRatio.id }
        )
        // One of one that finished, not one of two.
        #expect(success.value == 1.0)
        #expect(success.detail?.contains("1 still in flight") == true)
    }

    @Test("Success and cancellation ratios share a denominator, so a cancelled operation is not a failure")
    func cancellationIsNotFailure() throws {
        let observations = ScenarioMeasurement.derive(
            scenario: Self.scenario([
                Self.event("e1", .operationStarted, at: 0, sequence: 1, operation: "sync.a"),
                Self.event("e2", .operationCompleted, at: 10, sequence: 2, operation: "sync.a"),
                Self.event("e3", .operationStarted, at: 20, sequence: 3, operation: "sync.b"),
                Self.event("e4", .operationCancelled, at: 30, sequence: 4, operation: "sync.b"),
            ]),
            contract: nil
        )
        func value(_ id: String) throws -> Double {
            try #require(observations.first { $0.metricID == id }?.value)
        }
        #expect(try value(ExperienceMetricCatalogue.operationSuccessRatio.id) == 0.5)
        #expect(try value(ExperienceMetricCatalogue.operationCancellationRatio.id) == 0.5)
        // And the cancellation ratio has no preferred direction, so no budget
        // reads it as a regression.
        #expect(ExperienceMetricCatalogue.operationCancellationRatio.preference == .neither)
    }

    @Test("Every reliability metric is trace derived, and none can be compared with a host measurement")
    func everyMetricIsTraceDerived() throws {
        let ids: Set<String> = [
            ExperienceMetricCatalogue.operationAttemptCount.id,
            ExperienceMetricCatalogue.operationRetryCount.id,
            ExperienceMetricCatalogue.operationTimeoutCount.id,
            ExperienceMetricCatalogue.operationSuccessRatio.id,
            ExperienceMetricCatalogue.operationCancellationRatio.id,
            ExperienceMetricCatalogue.persistenceDurabilityRatio.id,
            ExperienceMetricCatalogue.recoveryLatency.id,
        ]
        for descriptor in ExperienceMetricCatalogue.all where ids.contains(descriptor.id) {
            #expect(descriptor.method == .traceDerived, "\(descriptor.id)")
            #expect(descriptor.scope == .interactionTrace, "\(descriptor.id)")
            #expect(!descriptor.limitations.isEmpty, "\(descriptor.id)")
        }
        #expect(ids.isSubset(of: ExperienceMetricCatalogue.identifiers))
    }

    @Test("Every reliability invariant is registered and states its limitations")
    func everyInvariantIsRegistered() throws {
        #expect(InvariantCatalogue.reliability.count == 13)
        for descriptor in InvariantCatalogue.reliability {
            #expect(InvariantCatalogue.descriptor(descriptor.id) != nil, "\(descriptor.id) is not in all")
            #expect(!descriptor.limitations.isEmpty, "\(descriptor.id) states no limitation")
            #expect(!descriptor.requires.isEmpty, "\(descriptor.id) does not say what it needs")
        }
    }
}
