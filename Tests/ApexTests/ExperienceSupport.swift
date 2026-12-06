import ApexCore
import ApexExperience
import Foundation

/// Builds traces through the recorder the module ships, not through hand-written
/// JSON. Every fixture these helpers produce is therefore produced by code that
/// runs in the suite, which is the only way a producer can be said to work.
enum ExperienceFixtures {
    static let epoch = Date(timeIntervalSince1970: 0)

    static func environment(
        platform: String = "ios",
        reducedMotion: Bool = false,
        refreshHz: Double? = 120
    ) -> ScenarioEnvironment {
        ScenarioEnvironment(
            platform: platform,
            platformVersion: "18.2",
            deviceClass: "phone",
            buildMode: "release",
            displayRefreshHz: refreshHz,
            reducedMotionEnabled: reducedMotion,
            dynamicTextScale: 1.0,
            notes: ["A test fixture. No device was involved."]
        )
    }

    static func producer(name: String = "test-producer") -> TraceProducer {
        TraceProducer(name: name, version: "1.0.0", notes: ["Built by the test suite."])
    }

    static func owner(_ identifier: String, scope: ResourceOwnerScope = .session) -> ResourceOwner {
        ResourceOwner(scope: scope, identifier: identifier)
    }

    /// Opens a recorder with one scenario already begun.
    static func recorder(
        scenarioID: String = "fixture.scenario",
        contractID: String? = "fixture",
        traceID: String = "fixture-trace",
        provenance: TraceProvenance = .recorded,
        clocks: [ClockDeclaration] = [ClockDeclaration(id: "monotonic", kind: .monotonic)],
        environment: ScenarioEnvironment = ExperienceFixtures.environment(),
        knownGaps: [String] = []
    ) -> TraceRecorder {
        var recorder = TraceRecorder(
            traceID: traceID,
            producer: producer(),
            declaredProvenance: provenance
        )
        recorder.beginScenario(
            id: scenarioID,
            title: "A fixture scenario",
            contractID: contractID,
            clocks: clocks,
            environment: environment,
            knownGaps: knownGaps
        )
        return recorder
    }

    static func trace(_ recorder: inout TraceRecorder) -> InteractionTrace {
        recorder.finish(generatedAt: epoch)
    }

    /// One scenario, recorded through the recorder and verified against a
    /// contract, in one call: the shape nearly every invariant test needs.
    static func verify(
        contract: ScenarioContract?,
        scenarioID: String = "fixture.scenario",
        clocks: [ClockDeclaration] = [ClockDeclaration(id: "monotonic", kind: .monotonic)],
        environment: ScenarioEnvironment = ExperienceFixtures.environment(),
        provenance: TraceProvenance = .recorded,
        knownGaps: [String] = [],
        limits: TraceLimits = .default,
        record: (inout TraceRecorder) -> Void
    ) -> ScenarioVerification {
        var recorder = recorder(
            scenarioID: scenarioID,
            contractID: contract?.id,
            provenance: provenance,
            clocks: clocks,
            environment: environment,
            knownGaps: knownGaps
        )
        record(&recorder)
        let built = trace(&recorder)
        return LifecycleVerifier.verify(
            scenario: built.scenarios[0],
            contract: contract,
            limits: limits,
            declaredProvenance: provenance
        )
    }

    static func contract(
        id: String = "fixture",
        scenarios: [String] = ["fixture.*"],
        requireInteractionTerminalEvent: Bool = false,
        operations: [OperationContract] = [],
        resources: [ResourceContract] = [],
        haptics: HapticPolicy = HapticPolicy(),
        motion: MotionPolicy = MotionPolicy(),
        images: ImagePolicy = ImagePolicy(),
        playback: PlaybackPolicy = PlaybackPolicy(),
        authorization: AuthorizationPolicy = AuthorizationPolicy(),
        requiredDeclaredProvenance: TraceProvenance? = nil,
        requiredMetrics: [String] = []
    ) -> ScenarioContract {
        ScenarioContract(
            id: id,
            description: "A contract written by the test suite",
            scenarios: scenarios.map { IdentityPattern($0) },
            requireInteractionTerminalEvent: requireInteractionTerminalEvent,
            operations: operations,
            resources: resources,
            haptics: haptics,
            motion: motion,
            images: images,
            playback: playback,
            authorization: authorization,
            requiredDeclaredProvenance: requiredDeclaredProvenance,
            requiredMetrics: requiredMetrics
        )
    }

    /// A clean interaction: started, one operation, feedback, commit.
    static func recordCleanInteraction(_ recorder: inout TraceRecorder) {
        recorder.record(.interactionStarted, at: 0, interactionID: "tap", phase: .began)
        recorder.record(.hapticRequested, at: 1_000_000, interactionID: "tap")
        recorder.record(
            .hapticEmitted,
            at: 3_000_000,
            interactionID: "tap",
            attributes: EventAttributes(
                hapticSemantic: .selection,
                hapticCapabilityPresent: true,
                hapticUserPreferenceEnabled: true
            )
        )
        recorder.record(.operationStarted, at: 4_000_000, interactionID: "tap", operationID: "work", generation: 1)
        recorder.record(
            .operationCompleted,
            at: 20_000_000,
            interactionID: "tap",
            operationID: "work",
            generation: 1,
            phase: .ended
        )
        recorder.record(.interactionCommitted, at: 22_000_000, interactionID: "tap", phase: .ended)
    }
}
