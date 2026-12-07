import ApexCore
import Foundation

/// Builds a trace in memory, one event at a time.
///
/// This is not an SDK and nothing in a target application has to link it. It
/// exists so that APEX's own fixtures are produced by running code rather than
/// written by hand, and so that `apex experience synthesize` has something to
/// call. A producer in another language writes the same JSON; the format is the
/// contract, not this type.
///
/// It is a value type and keeps no clock: the caller supplies every timestamp,
/// which is what makes a recorded fixture reproducible.
public struct TraceRecorder: Sendable {
    public private(set) var traceID: String
    public private(set) var producer: TraceProducer
    public private(set) var declaredProvenance: TraceProvenance
    private var scenarios: [InteractionScenario] = []
    private var current: InteractionScenario?
    private var sequence = 0

    public init(
        traceID: String,
        producer: TraceProducer,
        declaredProvenance: TraceProvenance
    ) {
        self.traceID = traceID
        self.producer = producer
        self.declaredProvenance = declaredProvenance
    }

    /// Opens a scenario. Any scenario already open is closed first.
    public mutating func beginScenario(
        id: String,
        title: String,
        contractID: String? = nil,
        clocks: [ClockDeclaration] = [ClockDeclaration(id: "monotonic", kind: .monotonic)],
        environment: ScenarioEnvironment,
        knownGaps: [String] = [],
        notes: [String] = []
    ) {
        endScenario()
        sequence = 0
        current = InteractionScenario(
            scenarioID: id,
            title: title,
            contractID: contractID,
            clocks: clocks,
            environment: environment,
            events: [],
            knownGaps: knownGaps,
            notes: notes
        )
    }

    /// Appends an event to the open scenario, assigning the next sequence
    /// number. Calling it with no scenario open is a no-op rather than a trap:
    /// a producer that loses its scenario should lose events visibly, and the
    /// resulting trace reports fewer events than the caller emitted.
    @discardableResult
    public mutating func record(
        _ kind: InteractionEventKind,
        at timestampNanoseconds: Int64,
        clockID: String = "monotonic",
        id: String? = nil,
        interactionID: String? = nil,
        operationID: String? = nil,
        generation: Int? = nil,
        resourceID: String? = nil,
        resourceOwner: ResourceOwner? = nil,
        authorizationScope: String? = nil,
        phase: LifecyclePhase? = nil,
        visibility: VisibilityState? = nil,
        failureReason: String? = nil,
        failureCategory: FailureCategory? = nil,
        attempt: Int? = nil,
        deadlineNanoseconds: Int64? = nil,
        recordID: String? = nil,
        idempotencyKey: String? = nil,
        attributes: EventAttributes? = nil,
        note: String? = nil
    ) -> String? {
        guard var scenario = current else { return nil }
        sequence += 1
        let eventID = id ?? "\(scenario.scenarioID)-e\(sequence)"
        scenario.events.append(InteractionEvent(
            id: eventID,
            kind: kind,
            timestampNanoseconds: timestampNanoseconds,
            clockID: clockID,
            sequence: sequence,
            interactionID: interactionID,
            operationID: operationID,
            generation: generation,
            resourceID: resourceID,
            resourceOwner: resourceOwner,
            authorizationScope: authorizationScope,
            phase: phase,
            visibility: visibility,
            failureReason: failureReason,
            failureCategory: failureCategory,
            attempt: attempt,
            deadlineNanoseconds: deadlineNanoseconds,
            recordID: recordID,
            idempotencyKey: idempotencyKey,
            attributes: attributes,
            note: note
        ))
        current = scenario
        return eventID
    }

    public mutating func endScenario() {
        guard let scenario = current else { return }
        scenarios.append(scenario)
        current = nil
    }

    public mutating func finish(generatedAt: Date, limitations: [String] = []) -> InteractionTrace {
        endScenario()
        return InteractionTrace(
            traceID: traceID,
            generatedAt: generatedAt,
            producer: producer,
            declaredProvenance: declaredProvenance,
            scenarios: scenarios,
            limitations: limitations
        )
    }
}

/// Generates a synthetic trace of a stated size and shape.
///
/// Deterministic from its seed, with its own small generator rather than
/// Foundation's: two runs on two machines must produce byte-identical
/// fixtures, and `SystemRandomNumberGenerator` does not promise that.
///
/// Nothing it produces is a recording. Every trace it writes declares
/// provenance `synthetic`, and a contract that requires stronger evidence
/// refuses it.
public enum SyntheticTraceGenerator {
    /// A 64-bit linear congruential generator, constants from Knuth's MMIX. Not
    /// a good source of randomness and not meant to be: it is a reproducible
    /// sequence for shaping fixtures.
    struct Sequence {
        private var state: UInt64

        init(seed: UInt64) { state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407 }

        mutating func next(upperBound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            guard upperBound > 0 else { return 0 }
            return Int((state >> 33) % UInt64(upperBound))
        }
    }

    public static let defaultContractID = "synthetic"

    /// Builds `scenarios` runs of a mixed interaction, image and playback
    /// scenario, each with about `eventsPerScenario` events.
    public static func make(
        traceID: String,
        scenarios scenarioCount: Int,
        eventsPerScenario: Int,
        seed: UInt64,
        generatedAt: Date,
        scenarioID: String = "synthetic.mixed",
        contractID: String? = SyntheticTraceGenerator.defaultContractID
    ) -> InteractionTrace {
        var recorder = TraceRecorder(
            traceID: traceID,
            producer: TraceProducer(
                name: "apex experience synthesize",
                version: Apex.version,
                notes: ["Generated by APEX. These events describe no application: they exercise the verifier and the derivation."]
            ),
            declaredProvenance: .synthetic
        )
        var sequence = Sequence(seed: seed)

        for run in 1...max(1, scenarioCount) {
            recorder.beginScenario(
                id: scenarioID,
                title: "Synthetic mixed interaction, image and playback scenario",
                contractID: contractID,
                clocks: [ClockDeclaration(id: "monotonic", kind: .monotonic, epochDescription: "an arbitrary origin")],
                environment: ScenarioEnvironment(
                    platform: "portable",
                    buildMode: "synthetic",
                    reducedMotionEnabled: false,
                    notes: ["Synthetic. No device, no display and no application were involved."]
                ),
                notes: ["run \(run), seed \(seed)"]
            )

            var now: Int64 = 0
            var emitted = 0
            var cycle = 0
            let target = max(12, eventsPerScenario)

            while emitted < target {
                cycle += 1
                let interaction = "tap-\(cycle)"
                let operation = "load-\(cycle)"
                let resource = "decoder-\(cycle)"

                func advance() {
                    now += Int64(200_000 + sequence.next(upperBound: 4_000_000))
                }

                advance()
                recorder.record(.interactionStarted, at: now, interactionID: interaction, phase: .began)
                advance()
                recorder.record(.hapticRequested, at: now, interactionID: interaction,
                                attributes: EventAttributes(hapticSemantic: .selection))
                advance()
                recorder.record(.hapticEmitted, at: now, interactionID: interaction,
                                attributes: EventAttributes(
                                    hapticSemantic: .selection,
                                    hapticCapabilityPresent: true,
                                    hapticUserPreferenceEnabled: true
                                ))
                advance()
                recorder.record(.operationStarted, at: now, interactionID: interaction,
                                operationID: operation, generation: cycle)
                advance()
                recorder.record(.imageRequested, at: now, operationID: operation,
                                attributes: EventAttributes(requestedWidth: 320, requestedHeight: 240))
                advance()
                recorder.record(.imageCacheMiss, at: now, operationID: operation)
                advance()
                recorder.record(.resourceAcquired, at: now, resourceID: resource,
                                resourceOwner: ResourceOwner(scope: .session, identifier: "session-\(run)"))
                advance()
                recorder.record(.imageDecoded, at: now, operationID: operation,
                                attributes: EventAttributes(
                                    requestedWidth: 320,
                                    requestedHeight: 240,
                                    sourceWidth: 1_280,
                                    sourceHeight: 960,
                                    decodedWidth: 320,
                                    decodedHeight: 240,
                                    decodedBytesMeasured: 320 * 240 * 4,
                                    encodedBytes: 24_000
                                ))
                advance()
                recorder.record(.imageCacheAdmitted, at: now, operationID: operation,
                                attributes: EventAttributes(cacheCostBytes: 320 * 240 * 4))
                advance()
                recorder.record(.imageDisplayReady, at: now, operationID: operation)
                advance()
                recorder.record(.operationCompleted, at: now, interactionID: interaction,
                                operationID: operation, generation: cycle, phase: .ended)
                advance()
                recorder.record(.animationStarted, at: now, interactionID: interaction, operationID: operation)
                advance()
                recorder.record(.animationCompleted, at: now, interactionID: interaction, operationID: operation)
                advance()
                recorder.record(.resourceReleased, at: now, resourceID: resource,
                                resourceOwner: ResourceOwner(scope: .session, identifier: "session-\(run)"))
                advance()
                recorder.record(.interactionCommitted, at: now, interactionID: interaction, phase: .ended)
                emitted += 15
            }

            // One playback session per scenario, with a complete set of events,
            // so that the buffering and ratio definitions have something to
            // compute over.
            let playback = "playback-1"
            var now2 = now
            func step() { now2 += Int64(1_000_000 + sequence.next(upperBound: 20_000_000)) }
            step()
            recorder.record(.playbackRequested, at: now2, operationID: playback, generation: 1)
            step()
            recorder.record(.playbackBufferingStarted, at: now2, operationID: playback)
            step()
            recorder.record(.playbackItemPrepared, at: now2, operationID: playback)
            step()
            recorder.record(.playbackBufferingEnded, at: now2, operationID: playback)
            step()
            recorder.record(.playbackReady, at: now2, operationID: playback, generation: 1)
            step()
            recorder.record(.playbackStarted, at: now2, operationID: playback, generation: 1)
            step()
            recorder.record(.playbackBufferingStarted, at: now2, operationID: playback)
            step()
            recorder.record(.playbackStalled, at: now2, operationID: playback)
            step()
            recorder.record(.playbackBufferingEnded, at: now2, operationID: playback)
            step()
            recorder.record(.playbackPaused, at: now2, operationID: playback)
            step()
            recorder.record(.playbackResumed, at: now2, operationID: playback)
            step()
            recorder.record(.playbackCompleted, at: now2, operationID: playback)
            recorder.endScenario()
        }

        return recorder.finish(
            generatedAt: generatedAt,
            limitations: [
                "Synthetic. These events were generated by APEX and describe no application, no device and no user.",
                "Generated from seed \(seed), so the same arguments produce the same bytes.",
            ]
        )
    }
}
