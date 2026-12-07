import ApexCore
import Foundation

/// A clock that only ever moves because something told it to.
///
/// Every timestamp in a simulated trace comes from here, so no simulation ever
/// reads the host's clock and two runs on two machines produce byte-identical
/// bytes. That is the whole point: a fault scenario nobody can reproduce is an
/// anecdote, and a test whose timing depends on the machine it runs on is the
/// flake this type exists to avoid.
public struct VirtualClock: Sendable {
    public private(set) var now: Int64

    public init(origin: Int64 = 0) { now = origin }

    public mutating func advance(by nanoseconds: Int64) -> Int64 {
        now += max(0, nanoseconds)
        return now
    }
}

/// A reproducible sequence for shaping a fault scenario.
///
/// A 64-bit linear congruential generator with Knuth's MMIX constants, the
/// same one ``SyntheticTraceGenerator`` uses. Not a good source of randomness
/// and not meant to be: `SystemRandomNumberGenerator` does not promise two
/// machines the same sequence, and that promise is the only property wanted
/// here.
public struct SeededSequence: Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    }

    public mutating func next(upperBound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        guard upperBound > 0 else { return 0 }
        return Int((state >> 33) % UInt64(upperBound))
    }

    /// A jittered interval in `[base, base + spread)`.
    public mutating func interval(base: Int64, spread: Int64) -> Int64 {
        guard spread > 0 else { return base }
        return base + Int64(next(upperBound: Int(spread)))
    }
}

/// What a scripted transport does to one attempt.
///
/// A script rather than a fake HTTP client: the simulator writes the events a
/// real client would have written, which is the only thing APEX ever judges.
/// Nothing here opens a socket, and adding something that did would make the
/// simulation's determinism depend on a network.
public enum TransportStep: Sendable, Equatable {
    /// The attempt was answered.
    case respond(status: Int, bytes: Int)
    /// The attempt failed with a classified failure and no response.
    case fail(FailureCategory)
    /// The attempt ran past its deadline.
    case timeout
    /// The server answered and the answer never arrived — a duplicate
    /// delivery with a lost response, which is the case idempotency exists
    /// for. The client records a failure; the effect happened anyway.
    case lostResponse
    /// The attempt was redirected.
    case redirect(toScheme: String, crossOrigin: Bool, credentialForwarded: Bool, depth: Int)
}

/// The adversarial network scenarios the simulator can produce.
///
/// Each one exists because it is a defect that is hard to reach in a test and
/// easy to ship: every case below has a matching invariant, and a simulated
/// trace is how that invariant is made to fire on purpose. The `clean` case is
/// the negative control — a gate that has never been seen to pass on good
/// evidence is as untrustworthy as one that has never been seen to fail.
public enum NetworkFault: String, Sendable, CaseIterable {
    /// Well-behaved traffic. Violates nothing, and proves the contract does
    /// not simply fail everything.
    case clean
    /// Attempts far beyond any sane ceiling, backoff that shrinks.
    case retryStorm = "retry-storm"
    /// The operation is cancelled and the retry fires anyway, because the
    /// sleep returned and nothing consulted the cancelled state.
    case cancellationDuringBackoff = "cancellation-during-backoff"
    /// Two unkeyed `POST` attempts with the first response lost: the server
    /// applied the effect twice and the client cannot tell.
    case duplicateRequestLostResponse = "duplicate-request-lost-response"
    /// An entry served long past its freshness lifetime, never revalidated.
    case staleCache = "stale-cache"
    /// One cache key read under two accounts. The invisible one.
    case crossUserCache = "cross-user-cache"
    /// A stream that resumes at a position it already delivered.
    case outOfOrderStream = "out-of-order-stream"
    /// Reconnections that get faster after every drop.
    case reconnectLoop = "reconnect-loop"
    /// A bounded queue filled past capacity with nothing recorded leaving it,
    /// then a drop with no reason.
    case queueOverflow = "queue-overflow"
    /// A redirect to another origin carrying the client's credential, and a
    /// downgrade to cleartext on the way.
    case redirectCredentialLeak = "redirect-credential-leak"
    /// Requests keep going to a destination that has failed repeatedly, with
    /// no circuit ever opening, and recovery afterwards.
    case partitionAndRecovery = "partition-and-recovery"

    public static func parse(_ raw: String) throws -> NetworkFault {
        let normalized = raw.lowercased().replacingOccurrences(of: "_", with: "-")
        guard let fault = NetworkFault(rawValue: normalized) else {
            let names = NetworkFault.allCases.map(\.rawValue).joined(separator: ", ")
            throw ApexError.invalidArgument("unknown fault '\(raw)'. Available: \(names)")
        }
        return fault
    }

    /// The invariant this fault is built to violate, or nil for `clean`.
    ///
    /// Declared rather than discovered, so the test that runs every fault can
    /// assert that each one still fires the invariant it was written for. A
    /// simulator whose scenarios have quietly stopped reproducing their defect
    /// is worse than none, because it reads as evidence.
    public var targetInvariantID: String? {
        switch self {
        case .clean: return nil
        case .retryStorm: return InvariantCatalogue.requestsAbovePolicy.id
        case .cancellationDuringBackoff: return InvariantCatalogue.cancellationNotPropagated.id
        case .duplicateRequestLostResponse: return InvariantCatalogue.unsafeMethodRetriedUnkeyed.id
        case .staleCache: return InvariantCatalogue.cacheStaleBeyondLifetime.id
        case .crossUserCache: return InvariantCatalogue.cacheOwnerMismatch.id
        case .outOfOrderStream: return InvariantCatalogue.streamOffsetRegression.id
        case .reconnectLoop: return InvariantCatalogue.reconnectBackoffDecreasing.id
        case .queueOverflow: return InvariantCatalogue.queueOverflowUnaccounted.id
        case .redirectCredentialLeak: return InvariantCatalogue.credentialForwardedAcrossOrigin.id
        case .partitionAndRecovery: return InvariantCatalogue.circuitNotOpened.id
        }
    }

    public var summary: String {
        switch self {
        case .clean: return "well-behaved traffic that violates nothing"
        case .retryStorm: return "attempts past the ceiling with backoff that shrinks"
        case .cancellationDuringBackoff: return "a retry fired after the operation was cancelled"
        case .duplicateRequestLostResponse: return "two unkeyed POST attempts with the first response lost"
        case .staleCache: return "an entry served past its freshness lifetime and never revalidated"
        case .crossUserCache: return "one cache key read under two accounts"
        case .outOfOrderStream: return "a stream resumed at a position it had already delivered"
        case .reconnectLoop: return "reconnections that get faster after every drop"
        case .queueOverflow: return "a bounded queue filled past capacity, then an unexplained drop"
        case .redirectCredentialLeak: return "a cross-origin redirect carrying the credential, downgraded to cleartext"
        case .partitionAndRecovery: return "repeated failures with no circuit opening, then recovery"
        }
    }
}

/// Builds a deterministic network trace, with or without a named fault.
///
/// ## What a simulated trace establishes
///
/// That APEX's own invariants fire on the events a defect produces, and that
/// they do not fire on the events a correct client produces. **Nothing else.**
/// A simulated trace is not evidence about any application: it declares
/// provenance `synthetic`, every contract requiring `recorded` refuses it, and
/// the limitations it carries say so in its own bytes. APEX opened no socket
/// to produce it.
public enum NetworkSimulator {
    public static let defaultContractID = "network.simulated"
    public static let scenarioID = "network.simulated"
    /// The producer the simulator claims to be. A digest, not a key: the value
    /// is a constant so that the bytes are reproducible.
    private static let cacheKey = "sha256:3f1c0a"
    private static let otherCacheKey = "sha256:9bd411"

    public static func make(
        fault: NetworkFault,
        seed: UInt64,
        generatedAt: Date,
        traceID: String? = nil,
        contractID: String? = NetworkSimulator.defaultContractID
    ) -> InteractionTrace {
        var recorder = TraceRecorder(
            traceID: traceID ?? "network-\(fault.rawValue)",
            producer: TraceProducer(
                name: "apex network simulate",
                version: Apex.version,
                notes: [
                    "Generated by APEX from a virtual clock and a seeded sequence. No socket was opened, no name resolved and no request sent.",
                    "These events describe no application. They exercise the network invariants and the derivation.",
                ]
            ),
            declaredProvenance: .synthetic
        )
        var clock = VirtualClock()
        var sequence = SeededSequence(seed: seed)

        recorder.beginScenario(
            id: scenarioID,
            title: "Simulated network scenario: \(fault.summary)",
            contractID: contractID,
            clocks: [ClockDeclaration(id: "monotonic", kind: .monotonic, epochDescription: "a virtual origin at zero")],
            environment: ScenarioEnvironment(
                platform: "portable",
                buildMode: "simulated",
                notes: ["Simulated. No device, no network and no server were involved."]
            ),
            notes: ["fault \(fault.rawValue), seed \(seed)"]
        )

        switch fault {
        case .clean:
            emitHealthyRequest(&recorder, &clock, &sequence)
            emitHealthyCache(&recorder, &clock, &sequence)
            emitHealthyStream(&recorder, &clock, &sequence)
            emitHealthyQueue(&recorder, &clock, &sequence)
        case .retryStorm:
            emitRetryStorm(&recorder, &clock, &sequence)
        case .cancellationDuringBackoff:
            emitCancellationDuringBackoff(&recorder, &clock, &sequence)
        case .duplicateRequestLostResponse:
            emitDuplicateRequest(&recorder, &clock, &sequence)
        case .staleCache:
            emitStaleCache(&recorder, &clock, &sequence)
        case .crossUserCache:
            emitCrossUserCache(&recorder, &clock, &sequence)
        case .outOfOrderStream:
            emitOutOfOrderStream(&recorder, &clock, &sequence)
        case .reconnectLoop:
            emitReconnectLoop(&recorder, &clock, &sequence)
        case .queueOverflow:
            emitQueueOverflow(&recorder, &clock, &sequence)
        case .redirectCredentialLeak:
            emitRedirectLeak(&recorder, &clock, &sequence)
        case .partitionAndRecovery:
            emitPartitionAndRecovery(&recorder, &clock, &sequence)
        }

        recorder.endScenario()
        var limitations = [
            "Simulated. These events were generated by APEX from a virtual clock and a seeded sequence; no socket was opened and no request was sent.",
            "Generated from seed \(seed), so the same fault and the same seed produce the same bytes.",
            "A simulation establishes that APEX's invariants fire on these events. It establishes nothing about any application, server or network.",
        ]
        if let target = fault.targetInvariantID {
            limitations.append("Built to violate '\(target)'. A clean verdict on this trace would be a defect in APEX, not a pass.")
        }
        return recorder.finish(generatedAt: generatedAt, limitations: limitations)
    }

    // MARK: healthy traffic

    private static func emitHealthyRequest(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let operation = "load-feed"
        recorder.record(
            .operationStarted,
            at: clock.advance(by: sequence.interval(base: 1_000_000, spread: 400_000)),
            operationID: operation,
            phase: .began,
            deadlineNanoseconds: 5_000_000_000
        )
        recorder.record(
            .connectionEstablished,
            at: clock.advance(by: sequence.interval(base: 8_000_000, spread: 4_000_000)),
            operationID: operation,
            attributes: network(scheme: "https", security: .tls, tls: "TLS1.3", endpoint: "/v1/feed")
        )
        recorder.record(
            .requestSent,
            at: clock.advance(by: sequence.interval(base: 1_000_000, spread: 500_000)),
            operationID: operation,
            attempt: 1,
            attributes: network(
                method: .get,
                scheme: "https",
                security: .tls,
                endpoint: "/v1/feed",
                correlation: "corr-1",
                requestBytes: 320
            )
        )
        recorder.record(
            .responseReceived,
            at: clock.advance(by: sequence.interval(base: 40_000_000, spread: 30_000_000)),
            operationID: operation,
            attributes: network(
                status: 200,
                scheme: "https",
                security: .tls,
                endpoint: "/v1/feed",
                correlation: "corr-1",
                responseBytes: 18_400,
                bandwidth: 12_000_000
            )
        )
        recorder.record(
            .operationCompleted,
            at: clock.advance(by: sequence.interval(base: 500_000, spread: 200_000)),
            operationID: operation,
            phase: .ended
        )
    }

    private static func emitHealthyCache(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let owner = ResourceOwner(scope: .account, identifier: "account-1")
        recorder.record(
            .cacheMiss,
            at: clock.advance(by: sequence.interval(base: 2_000_000, spread: 1_000_000)),
            resourceOwner: owner,
            attributes: network(endpoint: "/v1/feed", cacheKey: cacheKey, disposition: .absent)
        )
        recorder.record(
            .cacheStored,
            at: clock.advance(by: sequence.interval(base: 1_000_000, spread: 500_000)),
            resourceOwner: owner,
            attributes: network(
                endpoint: "/v1/feed",
                cacheKey: cacheKey,
                entityTag: true,
                freshness: 60_000_000_000
            )
        )
        recorder.record(
            .cacheHit,
            at: clock.advance(by: sequence.interval(base: 5_000_000_000, spread: 1_000_000_000)),
            resourceOwner: owner,
            attributes: network(
                endpoint: "/v1/feed",
                cacheKey: cacheKey,
                disposition: .fresh,
                freshness: 60_000_000_000,
                age: 5_200_000_000
            )
        )
    }

    private static func emitHealthyStream(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let stream = "stream-activity"
        recorder.record(
            .streamOpened,
            at: clock.advance(by: sequence.interval(base: 3_000_000, spread: 1_000_000)),
            resourceID: stream,
            attributes: network(scheme: "wss", security: .tls, endpoint: "/v1/activity")
        )
        var offset: Int64 = 1
        for _ in 0..<3 {
            recorder.record(
                .streamHeartbeat,
                at: clock.advance(by: sequence.interval(base: 10_000_000_000, spread: 2_000_000_000)),
                resourceID: stream,
                attributes: network(endpoint: "/v1/activity")
            )
            recorder.record(
                .streamMessage,
                at: clock.advance(by: sequence.interval(base: 400_000_000, spread: 200_000_000)),
                resourceID: stream,
                attributes: network(endpoint: "/v1/activity", offset: offset)
            )
            offset += 1
        }
        recorder.record(
            .streamClosed,
            at: clock.advance(by: sequence.interval(base: 2_000_000, spread: 1_000_000)),
            resourceID: stream,
            attributes: network(endpoint: "/v1/activity")
        )
    }

    private static func emitHealthyQueue(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        for depth in 1...3 {
            recorder.record(
                .queueEnqueued,
                at: clock.advance(by: sequence.interval(base: 1_000_000, spread: 500_000)),
                attributes: network(endpoint: "/v1/activities", queueDepth: depth, queueCapacity: 50)
            )
        }
        recorder.record(
            .queueFlushed,
            at: clock.advance(by: sequence.interval(base: 20_000_000, spread: 10_000_000)),
            attributes: network(endpoint: "/v1/activities", queueDepth: 0, queueCapacity: 50)
        )
    }

    // MARK: faults

    private static func emitRetryStorm(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let operation = "sync-activities"
        recorder.record(
            .operationStarted,
            at: clock.advance(by: 1_000_000),
            operationID: operation,
            phase: .began
        )
        // Six attempts against a ceiling of three, and the gap before each
        // retry shorter than the one before it, which is the shape a retry
        // loop with no backoff actually has.
        var backoff: Int64 = 2_000_000_000
        for attempt in 1...6 {
            recorder.record(
                .requestSent,
                at: clock.advance(by: attempt == 1 ? 1_000_000 : backoff),
                operationID: operation,
                attempt: attempt,
                attributes: network(
                    method: .get,
                    scheme: "https",
                    security: .tls,
                    endpoint: "/v1/activities",
                    correlation: "corr-storm-\(attempt)"
                )
            )
            recorder.record(
                .responseReceived,
                at: clock.advance(by: sequence.interval(base: 30_000_000, spread: 10_000_000)),
                operationID: operation,
                attributes: network(
                    status: 503,
                    scheme: "https",
                    security: .tls,
                    endpoint: "/v1/activities",
                    correlation: "corr-storm-\(attempt)"
                )
            )
            if attempt < 6 {
                recorder.record(
                    .operationFailed,
                    at: clock.advance(by: 500_000),
                    operationID: operation,
                    failureReason: "the dependency answered 503",
                    failureCategory: .unavailable
                )
                recorder.record(
                    .operationRetried,
                    at: clock.advance(by: 200_000),
                    operationID: operation,
                    attempt: attempt + 1
                )
                backoff = max(100_000_000, backoff / 2)
            }
        }
        recorder.record(
            .operationFailed,
            at: clock.advance(by: 1_000_000),
            operationID: operation,
            phase: .failed,
            failureReason: "every attempt was refused",
            failureCategory: .exhausted
        )
    }

    private static func emitCancellationDuringBackoff(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let operation = "upload-photo"
        recorder.record(.operationStarted, at: clock.advance(by: 1_000_000), operationID: operation, phase: .began)
        recorder.record(
            .requestSent,
            at: clock.advance(by: 2_000_000),
            operationID: operation,
            attempt: 1,
            idempotencyKey: "idem-upload-1",
            attributes: network(
                method: .post, scheme: "https", security: .tls,
                endpoint: "/v1/photos", correlation: "corr-up-1", requestBytes: 2_400_000
            )
        )
        recorder.record(
            .operationFailed,
            at: clock.advance(by: sequence.interval(base: 900_000_000, spread: 100_000_000)),
            operationID: operation,
            failureReason: "the connection dropped mid-body",
            failureCategory: .interrupted
        )
        recorder.record(
            .operationRetried,
            at: clock.advance(by: 1_000_000),
            operationID: operation,
            attempt: 2
        )
        // The user leaves the screen. The backoff is still sleeping.
        recorder.record(
            .operationCancelled,
            at: clock.advance(by: 300_000_000),
            operationID: operation,
            phase: .cancelled,
            failureReason: "the user dismissed the upload"
        )
        // The sleep returns and nothing consulted the cancelled state.
        recorder.record(
            .requestSent,
            at: clock.advance(by: 1_700_000_000),
            operationID: operation,
            attempt: 2,
            idempotencyKey: "idem-upload-1",
            attributes: network(
                method: .post, scheme: "https", security: .tls,
                endpoint: "/v1/photos", correlation: "corr-up-2", requestBytes: 2_400_000
            )
        )
        recorder.record(
            .responseReceived,
            at: clock.advance(by: sequence.interval(base: 1_200_000_000, spread: 400_000_000)),
            operationID: operation,
            attributes: network(
                status: 201, scheme: "https", security: .tls,
                endpoint: "/v1/photos", correlation: "corr-up-2", responseBytes: 240
            )
        )
    }

    private static func emitDuplicateRequest(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let operation = "record-payment"
        recorder.record(.operationStarted, at: clock.advance(by: 1_000_000), operationID: operation, phase: .began)
        // Two POST attempts, neither carrying a key. The first response was
        // lost on the way back, so the client believes nothing happened.
        for attempt in 1...2 {
            recorder.record(
                .requestSent,
                at: clock.advance(by: attempt == 1 ? 2_000_000 : 3_000_000_000),
                operationID: operation,
                attempt: attempt,
                attributes: network(
                    method: .post, scheme: "https", security: .tls,
                    endpoint: "/v1/payments", correlation: "corr-pay-\(attempt)", requestBytes: 512
                )
            )
            if attempt == 1 {
                recorder.record(
                    .operationFailed,
                    at: clock.advance(by: sequence.interval(base: 30_000_000_000, spread: 2_000_000_000)),
                    operationID: operation,
                    failureReason: "no response arrived before the socket closed; the server may or may not have applied it",
                    failureCategory: .timeout
                )
                recorder.record(
                    .operationRetried,
                    at: clock.advance(by: 1_000_000),
                    operationID: operation,
                    attempt: 2
                )
            }
        }
        recorder.record(
            .responseReceived,
            at: clock.advance(by: sequence.interval(base: 400_000_000, spread: 100_000_000)),
            operationID: operation,
            attributes: network(
                status: 201, scheme: "https", security: .tls,
                endpoint: "/v1/payments", correlation: "corr-pay-2", responseBytes: 180
            )
        )
        recorder.record(
            .operationCompleted,
            at: clock.advance(by: 1_000_000),
            operationID: operation,
            phase: .ended
        )
    }

    private static func emitStaleCache(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let owner = ResourceOwner(scope: .account, identifier: "account-1")
        recorder.record(
            .cacheStored,
            at: clock.advance(by: 1_000_000),
            resourceOwner: owner,
            attributes: network(
                endpoint: "/v1/profile", cacheKey: cacheKey,
                entityTag: true, freshness: 60_000_000_000
            )
        )
        // Served nearly three hours after a sixty-second lifetime, and nothing
        // revalidates it afterwards.
        recorder.record(
            .cacheStaleServed,
            at: clock.advance(by: sequence.interval(base: 10_000_000_000_000, spread: 1_000_000_000)),
            resourceOwner: owner,
            attributes: network(
                endpoint: "/v1/profile", cacheKey: cacheKey, disposition: .stale,
                freshness: 60_000_000_000, age: 10_000_000_000_000
            )
        )
    }

    private static func emitCrossUserCache(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        recorder.record(
            .cacheStored,
            at: clock.advance(by: 1_000_000),
            resourceOwner: ResourceOwner(scope: .account, identifier: "account-1"),
            attributes: network(endpoint: "/v1/profile", cacheKey: cacheKey, freshness: 600_000_000_000)
        )
        recorder.record(
            .cacheHit,
            at: clock.advance(by: sequence.interval(base: 1_000_000_000, spread: 200_000_000)),
            resourceOwner: ResourceOwner(scope: .account, identifier: "account-1"),
            attributes: network(
                endpoint: "/v1/profile", cacheKey: cacheKey, disposition: .fresh,
                freshness: 600_000_000_000, age: 1_000_000_000
            )
        )
        // A different account signs in and the cache key did not include it.
        recorder.record(
            .cacheHit,
            at: clock.advance(by: sequence.interval(base: 4_000_000_000, spread: 500_000_000)),
            resourceOwner: ResourceOwner(scope: .account, identifier: "account-2"),
            attributes: network(
                endpoint: "/v1/profile", cacheKey: cacheKey, disposition: .fresh,
                freshness: 600_000_000_000, age: 5_000_000_000
            )
        )
    }

    private static func emitOutOfOrderStream(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let stream = "stream-activity"
        recorder.record(
            .streamOpened,
            at: clock.advance(by: 1_000_000),
            resourceID: stream,
            attributes: network(scheme: "wss", security: .tls, endpoint: "/v1/activity")
        )
        for offset in Int64(1)...Int64(4) {
            recorder.record(
                .streamMessage,
                at: clock.advance(by: sequence.interval(base: 500_000_000, spread: 200_000_000)),
                resourceID: stream,
                attributes: network(endpoint: "/v1/activity", offset: offset)
            )
        }
        recorder.record(
            .streamInterrupted,
            at: clock.advance(by: 100_000_000),
            resourceID: stream,
            failureReason: "the socket closed without a close frame",
            failureCategory: .interrupted,
            attributes: network(endpoint: "/v1/activity")
        )
        recorder.record(
            .streamReconnected,
            at: clock.advance(by: 1_000_000_000),
            resourceID: stream,
            attributes: network(scheme: "wss", security: .tls, endpoint: "/v1/activity")
        )
        // Resumed from a position already delivered: everything from 2 onwards
        // arrives a second time.
        recorder.record(
            .streamResumed,
            at: clock.advance(by: 50_000_000),
            resourceID: stream,
            attributes: network(endpoint: "/v1/activity", offset: 2)
        )
        recorder.record(
            .streamClosed,
            at: clock.advance(by: sequence.interval(base: 400_000_000, spread: 100_000_000)),
            resourceID: stream,
            attributes: network(endpoint: "/v1/activity")
        )
    }

    private static func emitReconnectLoop(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let stream = "stream-activity"
        recorder.record(
            .streamOpened,
            at: clock.advance(by: 1_000_000),
            resourceID: stream,
            attributes: network(scheme: "wss", security: .tls, endpoint: "/v1/activity")
        )
        var wait: Int64 = 4_000_000_000
        for round in 1...4 {
            recorder.record(
                .streamInterrupted,
                at: clock.advance(by: sequence.interval(base: 200_000_000, spread: 100_000_000)),
                resourceID: stream,
                failureReason: "the server closed the connection",
                failureCategory: .unavailable,
                attributes: network(endpoint: "/v1/activity")
            )
            recorder.record(
                .streamReconnected,
                at: clock.advance(by: wait),
                resourceID: stream,
                attributes: network(scheme: "wss", security: .tls, endpoint: "/v1/activity")
            )
            recorder.record(
                .streamResumed,
                at: clock.advance(by: 20_000_000),
                resourceID: stream,
                attributes: network(endpoint: "/v1/activity", offset: Int64(round))
            )
            // Each reconnection waits less than the one before it.
            wait = max(50_000_000, wait / 4)
        }
        recorder.record(
            .streamClosed,
            at: clock.advance(by: 10_000_000),
            resourceID: stream,
            attributes: network(endpoint: "/v1/activity")
        )
    }

    private static func emitQueueOverflow(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        for depth in 1...7 {
            recorder.record(
                .queueEnqueued,
                at: clock.advance(by: sequence.interval(base: 2_000_000, spread: 1_000_000)),
                attributes: network(endpoint: "/v1/activities", queueDepth: depth, queueCapacity: 8)
            )
        }
        // One entry disappears with no reason attached.
        recorder.record(
            .queueDropped,
            at: clock.advance(by: sequence.interval(base: 60_000_000_000, spread: 5_000_000_000)),
            attributes: network(endpoint: "/v1/activities", queueDepth: 7, queueCapacity: 8)
        )
        // Then it fills to capacity and nothing at all is recorded leaving it,
        // which is the unaccounted overflow. The drop above comes first on
        // purpose: an enqueue followed by a drop is a queue that coped, and a
        // scenario that relieved its own overflow would not reach this
        // invariant at all.
        for depth in 7...8 {
            recorder.record(
                .queueEnqueued,
                at: clock.advance(by: sequence.interval(base: 2_000_000, spread: 1_000_000)),
                attributes: network(endpoint: "/v1/activities", queueDepth: depth, queueCapacity: 8)
            )
        }
    }

    private static func emitRedirectLeak(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        let operation = "fetch-avatar"
        recorder.record(.operationStarted, at: clock.advance(by: 1_000_000), operationID: operation, phase: .began)
        recorder.record(
            .requestSent,
            at: clock.advance(by: 2_000_000),
            operationID: operation,
            attempt: 1,
            attributes: network(
                method: .get, scheme: "https", security: .tls,
                endpoint: "/v1/avatar", correlation: "corr-av-1"
            )
        )
        recorder.record(
            .responseReceived,
            at: clock.advance(by: sequence.interval(base: 60_000_000, spread: 20_000_000)),
            operationID: operation,
            attributes: network(
                status: 302, scheme: "https", security: .tls,
                endpoint: "/v1/avatar", correlation: "corr-av-1"
            )
        )
        // Another origin, the credential goes with it, and the scheme drops.
        recorder.record(
            .redirectFollowed,
            at: clock.advance(by: 3_000_000),
            operationID: operation,
            attributes: EventAttributes(network: NetworkAttributes(
                endpoint: "/v1/avatar",
                correlationID: "corr-av-1",
                redirectFromScheme: "https",
                redirectToScheme: "http",
                redirectCrossOrigin: true,
                credentialForwarded: true,
                redirectDepth: 1
            ))
        )
        recorder.record(
            .requestSent,
            at: clock.advance(by: 2_000_000),
            operationID: operation,
            attempt: 1,
            attributes: network(
                method: .get, scheme: "http", security: .cleartext,
                endpoint: "/v1/avatar", correlation: "corr-av-1"
            )
        )
        recorder.record(
            .responseReceived,
            at: clock.advance(by: sequence.interval(base: 80_000_000, spread: 20_000_000)),
            operationID: operation,
            attributes: network(
                status: 200, scheme: "http", security: .cleartext,
                endpoint: "/v1/avatar", correlation: "corr-av-1", responseBytes: 8_200
            )
        )
        recorder.record(
            .operationCompleted,
            at: clock.advance(by: 1_000_000),
            operationID: operation,
            phase: .ended
        )
    }

    private static func emitPartitionAndRecovery(
        _ recorder: inout TraceRecorder,
        _ clock: inout VirtualClock,
        _ sequence: inout SeededSequence
    ) {
        // Five operations in a row fail against a partitioned dependency, and
        // the client never stops. Then the partition heals.
        for round in 1...5 {
            let operation = "sync-\(round)"
            recorder.record(
                .operationStarted,
                at: clock.advance(by: 1_000_000),
                operationID: operation,
                phase: .began
            )
            recorder.record(
                .requestSent,
                at: clock.advance(by: 2_000_000),
                operationID: operation,
                attempt: 1,
                attributes: network(
                    method: .get, scheme: "https", security: .tls,
                    endpoint: "/v1/activities", correlation: "corr-part-\(round)"
                )
            )
            recorder.record(
                .operationFailed,
                at: clock.advance(by: sequence.interval(base: 10_000_000_000, spread: 2_000_000_000)),
                operationID: operation,
                phase: .failed,
                failureReason: "the host was unreachable",
                failureCategory: .unavailable
            )
        }
        let recovered = "sync-6"
        recorder.record(
            .operationStarted,
            at: clock.advance(by: 30_000_000_000),
            operationID: recovered,
            phase: .began
        )
        recorder.record(
            .requestSent,
            at: clock.advance(by: 2_000_000),
            operationID: recovered,
            attempt: 1,
            attributes: network(
                method: .get, scheme: "https", security: .tls,
                endpoint: "/v1/activities", correlation: "corr-part-6"
            )
        )
        recorder.record(
            .responseReceived,
            at: clock.advance(by: sequence.interval(base: 50_000_000, spread: 20_000_000)),
            operationID: recovered,
            attributes: network(
                status: 200, scheme: "https", security: .tls,
                endpoint: "/v1/activities", correlation: "corr-part-6", responseBytes: 4_100
            )
        )
        recorder.record(
            .operationCompleted,
            at: clock.advance(by: 1_000_000),
            operationID: recovered,
            phase: .ended
        )
    }

    // MARK: attribute construction

    /// One keyword-heavy builder rather than a `NetworkAttributes(...)` at
    /// every call site, because the emitters above are the file's content and
    /// twenty-seven-parameter initialisers would bury it.
    private static func network(
        method: HTTPMethod? = nil,
        status: Int? = nil,
        scheme: String? = nil,
        security: TransportSecurity? = nil,
        tls: String? = nil,
        endpoint: String? = nil,
        correlation: String? = nil,
        requestBytes: Int? = nil,
        responseBytes: Int? = nil,
        cacheKey: String? = nil,
        disposition: CacheDisposition? = nil,
        entityTag: Bool? = nil,
        freshness: Int64? = nil,
        age: Int64? = nil,
        offset: Int64? = nil,
        queueDepth: Int? = nil,
        queueCapacity: Int? = nil,
        dropReason: QueueDropReason? = nil,
        bandwidth: Int64? = nil
    ) -> EventAttributes {
        let attributes = NetworkAttributes(
            method: method,
            status: status,
            endpoint: endpoint,
            scheme: scheme,
            transportSecurity: security,
            tlsProtocolDescription: tls,
            correlationID: correlation,
            requestBytes: requestBytes,
            responseBytes: responseBytes,
            cacheKeyDigest: cacheKey,
            cacheDisposition: disposition,
            entityTagPresent: entityTag,
            freshnessLifetimeNanoseconds: freshness,
            ageNanoseconds: age,
            streamOffset: offset,
            queueDepth: queueDepth,
            queueCapacity: queueCapacity,
            queueDropReason: dropReason,
            bandwidthEstimateBitsPerSecond: bandwidth
        )
        return EventAttributes(network: attributes)
    }

    /// The contract the simulated traces are judged against.
    ///
    /// Shipped as a value rather than as a fixture file so that
    /// `apex network simulate` and the tests judge the same declarations, and
    /// so that no figure in it can drift from the scenarios that violate it.
    /// Every figure here is this contract's, for these simulated traces: APEX
    /// ships none of them for anybody's project.
    public static var contract: ScenarioContract {
        ScenarioContract(
            id: defaultContractID,
            description: "The contract APEX's own simulated network traces are judged against. Not a template: every figure in it belongs to these traces.",
            scenarios: [IdentityPattern(scenarioID)],
            operations: [
                OperationContract(
                    operations: IdentityPattern("*"),
                    requireTerminalEvent: true,
                    retry: RetryPolicy(
                        maximumAttempts: 3,
                        retryableFailures: [.timeout, .unavailable, .interrupted],
                        requireNonDecreasingBackoff: true,
                        backoffToleranceNanoseconds: 50_000_000
                    )
                ),
            ],
            network: NetworkPolicy(
                http: HTTPSemanticsPolicy(
                    requireIdempotencyKeyForUnsafeMethods: true,
                    retryableStatuses: [.serverError],
                    requireCorrelationID: true
                ),
                timeouts: TimeoutBudgetPolicy(
                    requireCancellationPropagation: true,
                    forbidResponseAfterCancellation: true
                ),
                amplification: RetryAmplificationPolicy(
                    maximumRequestsPerOperation: 3,
                    circuitBreakerAfterConsecutiveFailures: 4
                ),
                cache: NetworkCachePolicy(
                    forbidStaleBeyondFreshnessLifetime: true,
                    requireRevalidationAfterStaleServe: true,
                    ownerScope: .account
                ),
                streams: StreamPolicy(
                    maximumHeartbeatIntervalNanoseconds: 30_000_000_000,
                    requireNonDecreasingReconnectBackoff: true,
                    reconnectBackoffToleranceNanoseconds: 100_000_000,
                    requireResumptionAfterReconnect: true,
                    requireMonotonicOffsets: true,
                    requireTerminalEvent: true
                ),
                queue: OfflineQueuePolicy(
                    requireBoundedQueue: true,
                    requireDropReason: true
                ),
                security: TransportSecurityPolicy(
                    forbidCleartext: true,
                    forbidCredentialForwardingAcrossOrigin: true,
                    forbidSchemeDowngradeOnRedirect: true,
                    maximumRedirects: 3
                )
            )
        )
    }

    /// The suite that holds ``contract``, for a caller that wants to validate
    /// a simulated trace without a project on disk.
    public static var suite: ExperienceSuite {
        ExperienceSuite(schemaVersion: 1, limits: .default, contracts: [contract], traces: [])
    }
}
