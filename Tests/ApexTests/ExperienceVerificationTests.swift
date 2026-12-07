import ApexCore
import ApexExperience
import ApexPerformance
import Foundation
import Testing

@Suite("Lifecycle invariants")
struct LifecycleInvariantTests {
    private func ids(_ verification: ScenarioVerification) -> [String] {
        verification.violations.map(\.invariantID)
    }

    @Test("A scenario no contract claims establishes nothing, and is not reported as a pass")
    func noContract() {
        let verification = ExperienceFixtures.verify(contract: nil) { recorder in
            ExperienceFixtures.recordCleanInteraction(&recorder)
        }
        #expect(verification.outcome == .notApplicable)
        #expect(verification.outcome.withholdsAssurance)
        #expect(verification.evaluatedInvariants.isEmpty)
    }

    @Test("A contract that declares no invariant could never fail, and the verifier says so")
    func emptyContract() {
        let verification = ExperienceFixtures.verify(contract: ExperienceFixtures.contract()) { recorder in
            ExperienceFixtures.recordCleanInteraction(&recorder)
        }
        #expect(verification.outcome == .noInvariantDeclared)
        #expect(verification.outcome.withholdsAssurance)
    }

    @Test("A clean interaction against a full contract is verified")
    func cleanInteraction() {
        let contract = ExperienceFixtures.contract(
            requireInteractionTerminalEvent: true,
            operations: [OperationContract(
                operations: IdentityPattern("work"),
                ownership: .latestIntent,
                requireTerminalEvent: true
            )],
            haptics: HapticPolicy(
                forbidDuplicatePerInteraction: true,
                forbidAfterCancellation: true,
                forbidAgainstUserPreference: true
            )
        )
        let verification = ExperienceFixtures.verify(contract: contract) { recorder in
            ExperienceFixtures.recordCleanInteraction(&recorder)
        }
        #expect(verification.outcome == .verified)
        #expect(verification.violations.isEmpty)
        #expect(verification.evaluatedInvariants.contains("lifecycle.commit-after-cancellation"))
    }

    @Test("A cancelled interaction that commits is a critical violation")
    func commitAfterCancellation() {
        let contract = ExperienceFixtures.contract(requireInteractionTerminalEvent: true)
        let verification = ExperienceFixtures.verify(contract: contract) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.interactionCancelled, at: 10, interactionID: "tap", phase: .cancelled)
            recorder.record(.interactionCommitted, at: 20, interactionID: "tap", phase: .ended)
        }
        #expect(ids(verification).contains("lifecycle.commit-after-cancellation"))
        #expect(
            verification.violations
                .first { $0.invariantID == "lifecycle.commit-after-cancellation" }?.severity == .critical
        )
    }

    @Test("An interaction that starts and never terminates is a violation when the contract requires one")
    func interactionTerminalMissing() {
        let required = ExperienceFixtures.contract(requireInteractionTerminalEvent: true)
        let withRequirement = ExperienceFixtures.verify(contract: required) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
        }
        #expect(ids(withRequirement).contains("lifecycle.interaction-terminal-missing"))

        // The same events, no requirement declared: nothing is claimed.
        let optional = ExperienceFixtures.contract(
            operations: [OperationContract(operations: IdentityPattern("*"), ownership: .concurrent)]
        )
        let withoutRequirement = ExperienceFixtures.verify(contract: optional) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
        }
        #expect(!ids(withoutRequirement).contains("lifecycle.interaction-terminal-missing"))
    }

    @Test("A superseded generation completing is a violation only where latest-intent is declared")
    func staleGeneration() {
        func record(_ recorder: inout TraceRecorder) {
            recorder.record(.operationStarted, at: 0, operationID: "load-1", generation: 1)
            recorder.record(.operationStarted, at: 10, operationID: "load-2", generation: 2)
            recorder.record(.operationCompleted, at: 20, operationID: "load-1", generation: 1)
        }
        let latestIntent = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(operations: [
                OperationContract(operations: IdentityPattern("load-*"), ownership: .latestIntent),
            ]),
            record: record
        )
        #expect(ids(latestIntent).contains("ownership.stale-generation"))

        // A pipeline where every result is wanted does not have stale results.
        let concurrent = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(operations: [
                OperationContract(operations: IdentityPattern("load-*"), ownership: .concurrent),
            ]),
            record: record
        )
        #expect(!ids(concurrent).contains("ownership.stale-generation"))
        #expect(!concurrent.evaluatedInvariants.contains("ownership.stale-generation"))
    }

    @Test("A completion after the interaction was cancelled is a violation, unless the contract allows it")
    func completionAfterCancellation() {
        func record(_ recorder: inout TraceRecorder) {
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.operationStarted, at: 5, interactionID: "tap", operationID: "work", generation: 1)
            recorder.record(.interactionCancelled, at: 10, interactionID: "tap", phase: .cancelled)
            recorder.record(
                .operationCompleted, at: 20, interactionID: "tap", operationID: "work", generation: 1
            )
        }
        let forbidden = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(operations: [
                OperationContract(operations: IdentityPattern("work"), ownership: .latestIntent),
            ]),
            record: record
        )
        #expect(ids(forbidden).contains("lifecycle.completion-after-cancellation"))

        let allowed = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(operations: [
                OperationContract(
                    operations: IdentityPattern("work"),
                    ownership: .latestIntent,
                    allowCompletionAfterCancellation: true
                ),
            ]),
            record: record
        )
        #expect(!ids(allowed).contains("lifecycle.completion-after-cancellation"))
    }

    @Test("Two completions of one operation are a violation, unless the contract allows duplicates")
    func duplicateCompletion() {
        func record(_ recorder: inout TraceRecorder) {
            recorder.record(.operationStarted, at: 0, operationID: "work", generation: 1)
            recorder.record(.operationCompleted, at: 10, operationID: "work", generation: 1)
            recorder.record(.operationCompleted, at: 20, operationID: "work", generation: 1)
        }
        let forbidden = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(operations: [
                OperationContract(operations: IdentityPattern("work"), ownership: .latestIntent),
            ]),
            record: record
        )
        #expect(ids(forbidden).contains("lifecycle.duplicate-completion"))

        let allowed = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(operations: [
                OperationContract(
                    operations: IdentityPattern("work"),
                    ownership: .latestIntent,
                    allowDuplicateCompletion: true
                ),
            ]),
            record: record
        )
        #expect(!ids(allowed).contains("lifecycle.duplicate-completion"))
    }

    @Test("Two commits of one interaction are a violation")
    func duplicateCommit() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(requireInteractionTerminalEvent: true)
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.interactionCommitted, at: 10, interactionID: "tap")
            recorder.record(.interactionCommitted, at: 20, interactionID: "tap")
        }
        #expect(ids(verification).contains("lifecycle.duplicate-commit"))
    }

    @Test("An operation that returns to active after a terminal event is a violation")
    func terminalReentry() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(operations: [
                OperationContract(operations: IdentityPattern("work"), ownership: .latestIntent),
            ])
        ) { recorder in
            recorder.record(.operationStarted, at: 0, operationID: "work", generation: 1)
            recorder.record(.operationCompleted, at: 10, operationID: "work", generation: 1)
            recorder.record(.operationStarted, at: 20, operationID: "work", generation: 1)
        }
        #expect(ids(verification).contains("lifecycle.terminal-reentry"))
    }

    @Test("Two holders of an exclusive resource is a violation; without the declaration it is not")
    func exclusiveOverlap() {
        func record(_ recorder: inout TraceRecorder) {
            recorder.record(
                .resourceAcquired, at: 0, resourceID: "decoder",
                resourceOwner: ExperienceFixtures.owner("a")
            )
            recorder.record(
                .resourceAcquired, at: 10, resourceID: "decoder",
                resourceOwner: ExperienceFixtures.owner("b")
            )
        }
        let exclusive = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(resources: [
                ResourceContract(resources: IdentityPattern("decoder"), exclusive: true),
            ]),
            record: record
        )
        #expect(ids(exclusive).contains("ownership.exclusive-overlap"))

        // Two decoders, two audio players and a shared read-only cache are all
        // legitimate, so overlap is only a defect where the owner says it is.
        let shared = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(resources: [
                ResourceContract(resources: IdentityPattern("decoder"), requireReleaseWithinScenario: true),
            ]),
            record: record
        )
        #expect(!ids(shared).contains("ownership.exclusive-overlap"))
    }

    @Test("A resource acquired and never released is a violation when release is required")
    func releaseMissing() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(resources: [
                ResourceContract(resources: IdentityPattern("decoder"), requireReleaseWithinScenario: true),
            ])
        ) { recorder in
            recorder.record(
                .resourceAcquired, at: 0, resourceID: "decoder",
                resourceOwner: ExperienceFixtures.owner("a")
            )
        }
        #expect(ids(verification).contains("ownership.release-missing"))
    }

    @Test("A transfer satisfies the release requirement, because the resource left the holder")
    func transferSatisfiesRelease() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(resources: [
                ResourceContract(resources: IdentityPattern("decoder"), requireReleaseWithinScenario: true),
            ])
        ) { recorder in
            recorder.record(
                .resourceAcquired, at: 0, resourceID: "decoder",
                resourceOwner: ExperienceFixtures.owner("a")
            )
            recorder.record(
                .resourceTransferred, at: 10, resourceID: "decoder",
                resourceOwner: ExperienceFixtures.owner("b")
            )
        }
        #expect(!ids(verification).contains("ownership.release-missing"))
    }

    @Test("An owner change with no transfer between is a violation where the scope is declared")
    func ownerChangeWithoutTransfer() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(resources: [
                ResourceContract(resources: IdentityPattern("cache"), ownerScope: .account),
            ])
        ) { recorder in
            recorder.record(
                .resourceAcquired, at: 0, resourceID: "cache",
                resourceOwner: ExperienceFixtures.owner("one", scope: .account)
            )
            recorder.record(
                .resourceReleased, at: 10, resourceID: "cache",
                resourceOwner: ExperienceFixtures.owner("two", scope: .account)
            )
        }
        #expect(ids(verification).contains("ownership.owner-change-without-transfer"))
    }

    @Test("No owner identifier is inconclusive, never proof that one owner held the resource")
    func absentOwnerIsInconclusive() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(resources: [
                ResourceContract(resources: IdentityPattern("cache"), ownerScope: .account),
            ])
        ) { recorder in
            recorder.record(.resourceAcquired, at: 0, resourceID: "cache")
            recorder.record(.resourceReleased, at: 10, resourceID: "cache")
        }
        #expect(!ids(verification).contains("ownership.owner-change-without-transfer"))
        #expect(verification.inconclusive.contains { $0.invariantID == "ownership.owner-change-without-transfer" })
        #expect(verification.outcome == .inconclusive)
    }

    @Test("An interaction whose events span two clock domains yields no order, only inconclusive")
    func clockDomainsAreNeverOrdered() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(requireInteractionTerminalEvent: true),
            clocks: [
                ClockDeclaration(id: "ui", kind: .monotonic),
                ClockDeclaration(id: "player", kind: .monotonic),
            ]
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, clockID: "ui", interactionID: "tap")
            recorder.record(.interactionCancelled, at: 10_000, clockID: "ui", interactionID: "tap")
            recorder.record(.interactionCommitted, at: 1, clockID: "player", interactionID: "tap")
        }
        #expect(!ids(verification).contains("lifecycle.commit-after-cancellation"))
        let undecided = verification.inconclusive
            .first { $0.invariantID == "lifecycle.commit-after-cancellation" }
        #expect(undecided != nil)
        #expect(undecided?.reason.contains("clock domain") == true)
    }

    @Test("A structurally defective trace establishes nothing about behaviour")
    func defectiveEvidence() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(requireInteractionTerminalEvent: true)
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, id: "same", interactionID: "tap")
            recorder.record(.interactionCommitted, at: 10, id: "same", interactionID: "tap")
        }
        #expect(verification.outcome == .evidenceDefective)
        #expect(verification.outcome.withholdsAssurance)
    }
}

@Suite("Haptic, motion and image invariants")
struct FeedbackInvariantTests {
    private func ids(_ verification: ScenarioVerification) -> [String] {
        verification.violations.map(\.invariantID)
    }

    @Test("Feedback after a cancellation is a violation")
    func hapticAfterCancellation() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(haptics: HapticPolicy(forbidAfterCancellation: true))
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.interactionCancelled, at: 10, interactionID: "tap", phase: .cancelled)
            recorder.record(
                .hapticEmitted, at: 20, interactionID: "tap",
                attributes: EventAttributes(hapticSemantic: .success)
            )
        }
        #expect(ids(verification).contains("haptic.after-cancellation"))
    }

    @Test("Two pieces of feedback for one interaction are a violation where duplicates are forbidden")
    func duplicateHaptic() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(
                haptics: HapticPolicy(forbidDuplicatePerInteraction: true)
            )
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(
                .hapticEmitted, at: 10, interactionID: "tap",
                attributes: EventAttributes(hapticSemantic: .selection)
            )
            recorder.record(
                .hapticEmitted, at: 20, interactionID: "tap",
                attributes: EventAttributes(hapticSemantic: .success)
            )
        }
        #expect(ids(verification).contains("haptic.duplicate-feedback"))
    }

    @Test("Feedback emitted against the user's recorded preference is a violation")
    func hapticAgainstPreference() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(
                haptics: HapticPolicy(forbidAgainstUserPreference: true)
            )
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(
                .hapticEmitted, at: 10, interactionID: "tap",
                attributes: EventAttributes(
                    hapticSemantic: .success,
                    hapticUserPreferenceEnabled: false
                )
            )
        }
        #expect(ids(verification).contains("haptic.against-user-preference"))
    }

    @Test("A haptic violation states that an emitted event is not proof an actuator fired")
    func hapticEventIsNotAnActuator() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(haptics: HapticPolicy(forbidAfterCancellation: true))
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.interactionCancelled, at: 10, interactionID: "tap", phase: .cancelled)
            recorder.record(
                .hapticEmitted, at: 20, interactionID: "tap",
                attributes: EventAttributes(hapticSemantic: .success)
            )
        }
        let violation = verification.violations.first { $0.invariantID == "haptic.after-cancellation" }
        #expect(violation?.limitations.contains { $0.contains("not proof of physical output") } == true)
    }

    @Test("An animation that starts and never terminates is a violation where a terminal event is required")
    func animationTerminalMissing() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(motion: MotionPolicy(requireTerminalEvent: true))
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.animationStarted, at: 10, interactionID: "tap")
        }
        #expect(ids(verification).contains("motion.animation-terminal-missing"))
    }

    @Test("An animation under reduced motion with no alternative is a violation")
    func reducedMotionAlternativeMissing() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(
                motion: MotionPolicy(requireReducedMotionAlternative: true)
            ),
            environment: ExperienceFixtures.environment(reducedMotion: true)
        ) { recorder in
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.animationStarted, at: 10, interactionID: "tap")
            recorder.record(.animationCompleted, at: 300, interactionID: "tap")
        }
        #expect(ids(verification).contains("motion.reduced-motion-alternative-missing"))
    }

    @Test("Reduced motion recorded as off makes the requirement hold; unrecorded makes it inconclusive")
    func reducedMotionPreference() {
        func record(_ recorder: inout TraceRecorder) {
            recorder.record(.interactionStarted, at: 0, interactionID: "tap")
            recorder.record(.animationStarted, at: 10, interactionID: "tap")
            recorder.record(.animationCompleted, at: 300, interactionID: "tap")
        }
        let contract = ExperienceFixtures.contract(
            motion: MotionPolicy(requireReducedMotionAlternative: true)
        )
        let off = ExperienceFixtures.verify(
            contract: contract,
            environment: ExperienceFixtures.environment(reducedMotion: false),
            record: record
        )
        #expect(off.violations.isEmpty)
        #expect(off.evaluatedInvariants.contains("motion.reduced-motion-alternative-missing"))

        // Nothing recorded whether the preference was on, so nothing is
        // established either way.
        var unknown = ExperienceFixtures.environment()
        unknown.reducedMotionEnabled = nil
        let undecided = ExperienceFixtures.verify(
            contract: contract,
            environment: unknown,
            record: record
        )
        #expect(undecided.violations.isEmpty)
        #expect(
            undecided.inconclusive
                .contains { $0.invariantID == "motion.reduced-motion-alternative-missing" }
        )
        #expect(undecided.outcome == .inconclusive)
    }

    @Test("A decode above the declared pixel ceiling is a violation")
    func decodeAbovePolicy() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(images: ImagePolicy(maximumDecodedPixels: 1000))
        ) { recorder in
            recorder.record(
                .imageDecoded, at: 0, operationID: "img",
                attributes: EventAttributes(decodedWidth: 100, decodedHeight: 100)
            )
        }
        #expect(ids(verification).contains("image.decoded-above-policy"))
    }

    @Test("A decode larger than the size requested is a violation")
    func decodeAboveRequested() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(
                images: ImagePolicy(forbidDecodeAboveRequestedSize: true)
            )
        ) { recorder in
            recorder.record(
                .imageRequested, at: 0, operationID: "img",
                attributes: EventAttributes(requestedWidth: 100, requestedHeight: 100)
            )
            recorder.record(
                .imageDecoded, at: 10, operationID: "img",
                attributes: EventAttributes(decodedWidth: 4000, decodedHeight: 3000)
            )
        }
        #expect(ids(verification).contains("image.decode-above-requested-size"))
    }

    @Test("A cache admission above the declared cost ceiling is a violation")
    func cacheCostAbovePolicy() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(
                images: ImagePolicy(maximumAdmittedCacheCostBytes: 1024)
            )
        ) { recorder in
            recorder.record(
                .imageCacheAdmitted, at: 0, operationID: "img",
                attributes: EventAttributes(cacheCostBytes: 1_048_576)
            )
        }
        let violation = verification.violations.first { $0.invariantID == "image.cache-cost-above-policy" }
        #expect(violation != nil)
        // A cache cost ceiling is not a process memory figure, and the
        // violation has to say so or a reader will treat it as one.
        #expect(violation?.limitations.contains { $0.contains("process") } == true)
    }

    @Test("A decoded-bytes estimate is kept apart from a measurement, and never used as one")
    func estimatesAreSeparate() {
        var recorder = ExperienceFixtures.recorder()
        recorder.record(
            .imageDecoded, at: 0, operationID: "img",
            attributes: EventAttributes(decodedWidth: 10, decodedHeight: 10, decodedBytesEstimated: 400)
        )
        let trace = ExperienceFixtures.trace(&recorder)
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: nil)
        let measured = observations.first { $0.metricID == ExperienceMetricCatalogue.imageDecodedBytes.id }
        let estimated = observations
            .first { $0.metricID == ExperienceMetricCatalogue.imageDecodedBytesEstimated.id }
        #expect(measured?.value == nil)
        #expect(estimated?.value == 400)
        #expect(estimated?.provenance == .estimated)
    }
}

@Suite("Playback invariants and derived media metrics")
struct PlaybackVerificationTests {
    private func ids(_ verification: ScenarioVerification) -> [String] {
        verification.violations.map(\.invariantID)
    }

    private func recordSession(
        _ recorder: inout TraceRecorder,
        rebuffers: [(start: Int64, end: Int64)] = [],
        completeAt: Int64? = 10_000_000_000
    ) {
        recorder.record(.playbackRequested, at: 0, operationID: "p", generation: 1)
        recorder.record(.playbackBufferingStarted, at: 1_000_000, operationID: "p")
        recorder.record(.playbackBufferingEnded, at: 401_000_000, operationID: "p")
        recorder.record(.playbackReady, at: 410_000_000, operationID: "p", generation: 1)
        recorder.record(.playbackStarted, at: 420_000_000, operationID: "p", generation: 1)
        for window in rebuffers {
            recorder.record(.playbackBufferingStarted, at: window.start, operationID: "p")
            recorder.record(.playbackBufferingEnded, at: window.end, operationID: "p")
        }
        if let completeAt {
            recorder.record(.playbackCompleted, at: completeAt, operationID: "p")
        }
    }

    @Test("Initial buffering and rebuffering are separate figures, never one total")
    func initialBufferingIsNotRebuffering() {
        var recorder = ExperienceFixtures.recorder()
        recordSession(
            &recorder,
            rebuffers: [(start: 2_420_000_000, end: 3_420_000_000)]
        )
        let trace = ExperienceFixtures.trace(&recorder)
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: nil)
        let initial = observations
            .first { $0.metricID == ExperienceMetricCatalogue.mediaInitialBufferingDuration.id }
        let rebuffer = observations
            .first { $0.metricID == ExperienceMetricCatalogue.mediaRebufferingDuration.id }
        #expect(initial?.value == 0.4)
        #expect(rebuffer?.value == 1.0)
    }

    @Test("Overlapping buffering intervals are merged, so the total cannot exceed the wall time")
    func overlappingIntervalsAreNotDoubleCounted() {
        var recorder = ExperienceFixtures.recorder()
        recorder.record(.playbackRequested, at: 0, operationID: "p", generation: 1)
        recorder.record(.playbackBufferingStarted, at: 0, operationID: "p")
        recorder.record(.playbackBufferingEnded, at: 100_000_000, operationID: "p")
        recorder.record(.playbackReady, at: 100_000_000, operationID: "p", generation: 1)
        recorder.record(.playbackStarted, at: 100_000_000, operationID: "p", generation: 1)
        // Two overlapping windows: 1.0s-2.0s and 1.5s-2.5s. Summed they are
        // 2.0s; the union they actually cover is 1.5s.
        recorder.record(.playbackBufferingStarted, at: 1_000_000_000, operationID: "p")
        recorder.record(.playbackBufferingStarted, at: 1_500_000_000, operationID: "p")
        recorder.record(.playbackBufferingEnded, at: 2_000_000_000, operationID: "p")
        recorder.record(.playbackBufferingEnded, at: 2_500_000_000, operationID: "p")
        recorder.record(.playbackCompleted, at: 5_000_000_000, operationID: "p")
        let trace = ExperienceFixtures.trace(&recorder)
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: nil)
        let rebuffer = observations
            .first { $0.metricID == ExperienceMetricCatalogue.mediaRebufferingDuration.id }
        #expect(rebuffer?.value == 1.5)
    }

    @Test("The rebuffering ratio divides rebuffering by the session it was measured over")
    func rebufferingRatio() {
        var recorder = ExperienceFixtures.recorder()
        // Started at 0.42s, completed at 10.42s: a 10s session, with 1s of
        // rebuffering inside it.
        recordSession(
            &recorder,
            rebuffers: [(start: 2_420_000_000, end: 3_420_000_000)],
            completeAt: 10_420_000_000
        )
        let trace = ExperienceFixtures.trace(&recorder)
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: nil)
        let session = observations.first { $0.metricID == ExperienceMetricCatalogue.mediaSessionDuration.id }
        let ratio = observations.first { $0.metricID == ExperienceMetricCatalogue.mediaRebufferingRatio.id }
        #expect(session?.value == 10.0)
        #expect(ratio?.value == 0.1)
    }

    @Test("A pause overlapping a rebuffer is counted once, so the ratio is not inflated")
    func pauseOverlappingRebufferIsCountedOnce() {
        var recorder = ExperienceFixtures.recorder()
        recorder.record(.playbackRequested, at: 0, operationID: "p", generation: 1)
        recorder.record(.playbackBufferingStarted, at: 0, operationID: "p")
        recorder.record(.playbackBufferingEnded, at: 1_000_000_000, operationID: "p")
        recorder.record(.playbackReady, at: 1_000_000_000, operationID: "p", generation: 1)
        recorder.record(.playbackStarted, at: 1_000_000_000, operationID: "p", generation: 1)
        // Rebuffering from 3s to 5s, and paused from 4s to 6s: two seconds
        // each, overlapping by one. Three seconds of the session were not
        // playing, not four.
        recorder.record(.playbackBufferingStarted, at: 3_000_000_000, operationID: "p")
        recorder.record(.playbackPaused, at: 4_000_000_000, operationID: "p")
        recorder.record(.playbackBufferingEnded, at: 5_000_000_000, operationID: "p")
        recorder.record(.playbackResumed, at: 6_000_000_000, operationID: "p")
        recorder.record(.playbackCompleted, at: 11_000_000_000, operationID: "p")
        let trace = ExperienceFixtures.trace(&recorder)
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: nil)
        let rebuffer = observations
            .first { $0.metricID == ExperienceMetricCatalogue.mediaRebufferingDuration.id }
        let ratio = observations.first { $0.metricID == ExperienceMetricCatalogue.mediaRebufferingRatio.id }
        #expect(rebuffer?.value == 2.0)
        // A ten-second session, three seconds of it not playing: seven playing
        // plus two rebuffering is a nine-second denominator. Summing the
        // overlap instead would give eight, and a ratio of 0.25.
        #expect(abs((ratio?.value ?? 0) - 2.0 / 9.0) < 1e-12)
    }

    @Test("A session with no completion yields no ratio, never a ratio over a truncated denominator")
    func ratioNeedsItsDenominator() {
        var recorder = ExperienceFixtures.recorder()
        recordSession(
            &recorder,
            rebuffers: [(start: 2_420_000_000, end: 3_420_000_000)],
            completeAt: nil
        )
        let trace = ExperienceFixtures.trace(&recorder)
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: nil)
        let ratio = observations.first { $0.metricID == ExperienceMetricCatalogue.mediaRebufferingRatio.id }
        #expect(ratio?.value == nil)
        #expect(ratio?.provenance == .unavailable)
        #expect(ratio?.detail?.isEmpty == false)
    }

    @Test("Playback latency is measured to the started event, and readiness is reported separately")
    func readinessIsNotAFrame() {
        var recorder = ExperienceFixtures.recorder()
        recordSession(&recorder)
        let trace = ExperienceFixtures.trace(&recorder)
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: nil)
        let readiness = observations.first { $0.metricID == ExperienceMetricCatalogue.mediaReadinessLatency.id }
        let latency = observations.first { $0.metricID == ExperienceMetricCatalogue.mediaPlaybackLatency.id }
        #expect(readiness?.value == 0.41)
        #expect(latency?.value == 0.42)
        #expect(
            ExperienceMetricCatalogue.mediaReadinessLatency.limitations
                .contains { $0.contains("displayed") }
        )
    }

    @Test("A superseded readiness callback starting playback is a critical violation")
    func staleReadiness() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(playback: PlaybackPolicy(forbidStaleReadiness: true))
        ) { recorder in
            recorder.record(.playbackRequested, at: 0, operationID: "first", generation: 1)
            recorder.record(.playbackRequested, at: 10, operationID: "second", generation: 2)
            recorder.record(.playbackReady, at: 100, operationID: "first", generation: 1)
            recorder.record(.playbackStarted, at: 110, operationID: "first", generation: 1)
        }
        #expect(ids(verification).contains("playback.stale-readiness"))
        #expect(
            verification.violations.first { $0.invariantID == "playback.stale-readiness" }?.severity == .critical
        )
    }

    @Test("Two playback sessions at once is a violation where the contract declares exclusivity")
    func exclusivePlayback() {
        func record(_ recorder: inout TraceRecorder) {
            recorder.record(.playbackStarted, at: 0, operationID: "a", generation: 1)
            recorder.record(.playbackStarted, at: 10, operationID: "b", generation: 2)
        }
        let exclusive = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(playback: PlaybackPolicy(exclusivePlayback: true)),
            record: record
        )
        #expect(ids(exclusive).contains("playback.exclusive-overlap"))

        // Mixing is legitimate: a video with a sound effect over it is two
        // sessions on purpose.
        let mixed = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(playback: PlaybackPolicy(forbidStaleReadiness: true)),
            record: record
        )
        #expect(!ids(mixed).contains("playback.exclusive-overlap"))
    }

    @Test("A session's resource still held while hidden is a violation where release is required")
    func resourceRetainedWhileHidden() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(playback: PlaybackPolicy(requireReleaseWhenHidden: true))
        ) { recorder in
            recorder.record(
                .resourceAcquired, at: 0, resourceID: "decoder",
                resourceOwner: ExperienceFixtures.owner("a")
            )
            recorder.record(.playbackStarted, at: 10, operationID: "p", generation: 1)
            recorder.record(.visibilityChanged, at: 20, visibility: .hidden)
        }
        #expect(ids(verification).contains("playback.resource-retained-while-hidden"))
    }
}

@Suite("Evidence sufficiency")
struct EvidenceSufficiencyTests {
    @Test("A synthetic trace against a contract requiring a recording is insufficient evidence")
    func provenanceInsufficient() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(requiredDeclaredProvenance: .recorded),
            provenance: .synthetic
        ) { recorder in
            ExperienceFixtures.recordCleanInteraction(&recorder)
        }
        #expect(verification.violations.map(\.invariantID).contains("evidence.provenance-insufficient"))
    }

    @Test("A required metric the events cannot yield is a violation, never a zero")
    func requiredMetricMissing() {
        let verification = ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(
                requiredMetrics: [ExperienceMetricCatalogue.mediaRebufferingRatio.id]
            )
        ) { recorder in
            ExperienceFixtures.recordCleanInteraction(&recorder)
        }
        #expect(verification.violations.map(\.invariantID).contains("evidence.required-metric-missing"))
        #expect(verification.missingRequiredMetrics == [ExperienceMetricCatalogue.mediaRebufferingRatio.id])
        let observation = verification.measurements
            .first { $0.metricID == ExperienceMetricCatalogue.mediaRebufferingRatio.id }
        #expect(observation?.value == nil)
    }

    @Test("Every invariant in the catalogue has a title, a requirement and a stated limitation")
    func catalogueIsDocumented() {
        #expect(InvariantCatalogue.all.count >= 20)
        for descriptor in InvariantCatalogue.all {
            #expect(!descriptor.title.isEmpty)
            #expect(!descriptor.description.isEmpty)
            #expect(!descriptor.requires.isEmpty)
            #expect(!descriptor.limitations.isEmpty)
        }
    }

    @Test("Every invariant id is unique")
    func catalogueIDsAreUnique() {
        let ids = InvariantCatalogue.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test("Every invariant the verifier can report is in the catalogue")
    func everyReportedInvariantIsDocumented() {
        let documented = Set(InvariantCatalogue.all.map(\.id))
        let contract = ExperienceFixtures.contract(
            requireInteractionTerminalEvent: true,
            operations: [OperationContract(
                operations: IdentityPattern("*"), ownership: .latestIntent, requireTerminalEvent: true
            )],
            resources: [ResourceContract(
                resources: IdentityPattern("*"),
                exclusive: true,
                requireReleaseWithinScenario: true,
                ownerScope: .account
            )],
            haptics: HapticPolicy(
                forbidDuplicatePerInteraction: true,
                forbidAfterCancellation: true,
                forbidAgainstUserPreference: true
            ),
            motion: MotionPolicy(requireReducedMotionAlternative: true, requireTerminalEvent: true),
            images: ImagePolicy(
                maximumDecodedPixels: 1,
                maximumAdmittedCacheCostBytes: 1,
                forbidDecodeAboveRequestedSize: true
            ),
            playback: PlaybackPolicy(
                exclusivePlayback: true, forbidStaleReadiness: true, requireReleaseWhenHidden: true
            ),
            requiredDeclaredProvenance: .recorded,
            requiredMetrics: [ExperienceMetricCatalogue.mediaRebufferingRatio.id]
        )
        let verification = ExperienceFixtures.verify(
            contract: contract,
            environment: ExperienceFixtures.environment(reducedMotion: true)
        ) { recorder in
            ExperienceFixtures.recordCleanInteraction(&recorder)
        }
        for id in verification.evaluatedInvariants {
            #expect(documented.contains(id), "\(id) is evaluated and not documented")
        }
    }
}

@Suite("Interaction metric catalogue")
struct ExperienceMetricCatalogueTests {
    /// The two labels a metric in this catalogue may carry.
    ///
    /// `trace_derived` / `interaction_trace` is a number APEX computed from
    /// two events. `external_tool` / `mobile_application` is a figure the
    /// producer computed and APEX only carried, which is how the intelligence
    /// catalogue labels all of its metrics and the only honest label for a
    /// producer's own bandwidth estimate: APEX did not derive it from any two
    /// events, so calling it trace-derived would be a lie about its origin.
    ///
    /// The guarantee this test exists for is in the name of
    /// ``observationsCannotBeMistaken``: that nothing here reads as a host
    /// measurement. That is asserted directly below rather than through the
    /// narrower proxy it used to be, because the proxy would have forced the
    /// bandwidth estimate to be mislabelled to pass.
    static let permittedMethods: Set<MeasurementMethod> = [.traceDerived, .externalTool]
    static let permittedScopes: Set<MeasurementScope> = [.interactionTrace, .mobileApplication]
    static let hostProcessScopes: Set<MeasurementScope> = [
        .apexProcess, .targetProcess, .targetProcessTree, .targetProcessTreePeak,
    ]

    /// The catalogue is partitioned, not counted with a floor. `count >= 15`
    /// stood here while the catalogue grew to 35, so it could not fail and did
    /// not: Round 10 recorded 25, five live documents went on saying eighteen,
    /// and `apex experience inspect --metrics` titled all 35 "Interaction".
    /// Exact figures with the partition asserted make the next addition choose
    /// a subset and update the documents that state its size.
    @Test("The catalogue is exactly its three subsets, with no metric in two of them and none in none")
    func cataloguePartition() {
        #expect(ExperienceMetricCatalogue.interaction.count == 18)
        #expect(ExperienceMetricCatalogue.reliability.count == 7)
        #expect(ExperienceMetricCatalogue.network.count == 10)
        #expect(ExperienceMetricCatalogue.all.count == 35)

        let interaction = Set(ExperienceMetricCatalogue.interaction.map(\.id))
        let reliability = Set(ExperienceMetricCatalogue.reliability.map(\.id))
        let network = Set(ExperienceMetricCatalogue.network.map(\.id))
        #expect(interaction.isDisjoint(with: reliability))
        #expect(interaction.isDisjoint(with: network))
        #expect(reliability.isDisjoint(with: network))
        #expect(interaction.union(reliability).union(network) == ExperienceMetricCatalogue.identifiers)
    }

    /// The same shape for the invariants, whose subset views predate the
    /// metrics' and whose total is stated in Documentation/architecture.
    @Test("The invariant catalogue's subsets account for every invariant exactly once")
    func invariantPartition() {
        #expect(InvariantCatalogue.reliability.count == 13)
        #expect(InvariantCatalogue.network.count == 26)
        #expect(InvariantCatalogue.all.count == 66)

        let reliability = Set(InvariantCatalogue.reliability.map(\.id))
        let network = Set(InvariantCatalogue.network.map(\.id))
        #expect(reliability.isDisjoint(with: network))
        #expect(reliability.isSubset(of: Set(InvariantCatalogue.all.map(\.id))))
        #expect(network.isSubset(of: Set(InvariantCatalogue.all.map(\.id))))
        #expect(InvariantCatalogue.all.count - reliability.count - network.count == 27)
    }

    @Test("Every descriptor is trace-derived or imported, never a host measurement, and states a limitation")
    func descriptorDiscipline() {
        for descriptor in ExperienceMetricCatalogue.all {
            #expect(
                Self.permittedMethods.contains(descriptor.method),
                "\(descriptor.id) claims method \(descriptor.method)"
            )
            #expect(
                Self.permittedScopes.contains(descriptor.scope),
                "\(descriptor.id) claims scope \(descriptor.scope)"
            )
            #expect(
                !Self.hostProcessScopes.contains(descriptor.scope),
                "\(descriptor.id) is scoped to a host process and would read as a measurement APEX took"
            )
            #expect(!descriptor.limitations.isEmpty, "\(descriptor.id) states no limitation")
            #expect(!descriptor.title.isEmpty)
        }
    }

    @Test("Only a figure the producer computed may be labelled imported, and it must say so")
    func importedMetricsNameTheirOrigin() {
        let imported = ExperienceMetricCatalogue.all.filter { $0.method == .externalTool }
        // One today: the producer's bandwidth estimate. Each one has to say in
        // its own limitations that APEX did not measure it, because that is
        // the sentence a reader would otherwise get wrong.
        for descriptor in imported {
            #expect(descriptor.scope == .mobileApplication, "\(descriptor.id) is imported and not app-scoped")
            #expect(
                descriptor.limitations.contains { $0.lowercased().contains("not a measurement apex took") },
                "\(descriptor.id) does not say APEX did not measure it"
            )
        }
    }

    @Test("Every metric id is unique and none collides with the host catalogue")
    func identifiersAreDistinct() {
        let ids = ExperienceMetricCatalogue.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(Set(ids).isDisjoint(with: Set(MetricCatalogue.identifiers)))
    }

    @Test("Registering the catalogue makes every id resolvable without changing the host catalogue")
    func registration() throws {
        let hostIdentifiers = MetricCatalogue.identifiers
        let hostDefaults = MetricCatalogue.defaultMetricIDs
        try MetricCatalogue.register(ExperienceMetricCatalogue.all)
        for descriptor in ExperienceMetricCatalogue.all {
            #expect(MetricCatalogue.descriptor(descriptor.id) == descriptor)
        }
        #expect(MetricCatalogue.identifiers == hostIdentifiers)
        #expect(MetricCatalogue.defaultMetricIDs == hostDefaults)
        // A benchmark collecting host metrics must not start collecting these.
        for descriptor in ExperienceMetricCatalogue.all {
            #expect(!MetricCatalogue.defaultMetricIDs.contains(descriptor.id))
        }
    }

    @Test("Registering the same catalogue twice is accepted; a different descriptor for one id is not")
    func registrationIsIdempotentButNotOverridable() throws {
        try MetricCatalogue.register(ExperienceMetricCatalogue.all)
        try MetricCatalogue.register(ExperienceMetricCatalogue.all)
        var impostor = ExperienceMetricCatalogue.interactionResponseLatency
        impostor.title = "Something else"
        #expect(throws: (any Error).self) {
            try MetricCatalogue.register([impostor])
        }
    }

    @Test("A host metric id cannot be re-registered from outside the host catalogue")
    func hostIdentifiersAreReserved() {
        var collision = ExperienceMetricCatalogue.interactionResponseLatency
        collision.id = MetricCatalogue.elapsedWallClock.id
        #expect(throws: (any Error).self) {
            try MetricCatalogue.register([collision])
        }
    }

    @Test("A budget can name an interaction metric once the catalogue is registered")
    func budgetsResolveInteractionMetrics() throws {
        try MetricCatalogue.register(ExperienceMetricCatalogue.all)
        let budget = PerformanceBudget(
            id: "checkout-commit",
            benchmark: "checkout.tap-to-commit",
            metric: ExperienceMetricCatalogue.interactionCommitLatency.id,
            unit: ExperienceMetricCatalogue.interactionCommitLatency.unit,
            statistic: .median,
            maximum: 500
        )
        #expect(throws: Never.self) { try budget.validated() }
    }

    @Test("A budget naming a unit the metric does not use is refused")
    func budgetUnitMustMatch() throws {
        try MetricCatalogue.register(ExperienceMetricCatalogue.all)
        let budget = PerformanceBudget(
            id: "checkout-commit",
            benchmark: "checkout.tap-to-commit",
            metric: ExperienceMetricCatalogue.interactionCommitLatency.id,
            unit: .bytes,
            statistic: .median,
            maximum: 500
        )
        #expect(throws: (any Error).self) { try budget.validated() }
    }
}

@Suite("Derived measurements as a performance run")
struct ExperienceMeasurementExportTests {
    private func run(
        scenarios: Int = 2,
        contract: ScenarioContract? = ExperienceFixtures.contract()
    ) -> BenchmarkRun {
        var recorder = TraceRecorder(
            traceID: "export",
            producer: ExperienceFixtures.producer(),
            declaredProvenance: .recorded
        )
        for _ in 0..<scenarios {
            recorder.beginScenario(
                id: "fixture.scenario",
                title: "A fixture scenario",
                contractID: contract?.id,
                environment: ExperienceFixtures.environment()
            )
            ExperienceFixtures.recordCleanInteraction(&recorder)
        }
        let trace = recorder.finish(generatedAt: ExperienceFixtures.epoch)
        var suite = ExperienceSuite()
        if let contract { suite.contracts = [contract] }
        let verification = LifecycleVerifier.verify(
            trace: trace,
            suite: suite,
            effectiveProvenance: .imported
        )
        return ExperienceMeasurementExport.run(
            verification: verification,
            environment: PerformanceFixtures.environment(),
            projectName: "fixture",
            projectRoot: "<project>",
            runID: "run-1",
            generatedAt: ExperienceFixtures.epoch
        )
    }

    @Test("The run declares that APEX imported rather than measured")
    func sourceIsImported() {
        let exported = run()
        #expect(exported.source == .importedExternal)
        #expect(exported.limitations.contains { $0.contains("imported_external") })
    }

    @Test("One scenario run is one iteration, and the statistics describe those runs")
    func iterationsAreScenarioRuns() {
        let exported = run(scenarios: 3)
        #expect(exported.results.count == 1)
        #expect(exported.results[0].iterations.count == 3)
        #expect(exported.results[0].iterations.allSatisfy { $0.role == .measured })
    }

    @Test("No observation reads as a host measurement, whether APEX derived it or carried it")
    func observationsCannotBeMistaken() {
        let exported = run()
        for result in exported.results {
            for iteration in result.iterations {
                for observation in iteration.observations {
                    #expect(
                        ExperienceMetricCatalogueTests.permittedMethods.contains(observation.method),
                        "\(observation.metricID) claims method \(observation.method)"
                    )
                    #expect(
                        !ExperienceMetricCatalogueTests.hostProcessScopes.contains(observation.scope),
                        "\(observation.metricID) is scoped to a host process"
                    )
                }
            }
        }
    }

    @Test("A missing required metric makes the result partially measured, never measured")
    func missingRequiredMetric() {
        let exported = run(
            contract: ExperienceFixtures.contract(
                requiredMetrics: [ExperienceMetricCatalogue.mediaRebufferingRatio.id]
            )
        )
        #expect(exported.results[0].outcome == .partiallyMeasured)
        #expect(exported.exitCode != .success)
    }

    @Test("Exporting the same verification twice gives the same numbers")
    func deterministic() throws {
        let first = run()
        let second = run()
        #expect(first.results == second.results)
    }

    @Test("The workload identity changes when the trace's schema or the contract changes")
    func workloadIdentity() {
        let withContract = run(contract: ExperienceFixtures.contract(id: "a"))
        let withOther = run(contract: ExperienceFixtures.contract(id: "b"))
        #expect(withContract.results[0].workload.inputIdentity != withOther.results[0].workload.inputIdentity)
        #expect(withContract.results[0].workload.digest != withOther.results[0].workload.digest)
    }
}

@Suite("Experience Sentinel rules")
struct ExperienceSentinelRuleTests {
    private func writeProject(
        _ directory: TemporaryDirectory,
        suite: ExperienceSuite?,
        traces: [String: InteractionTrace] = [:]
    ) throws {
        try directory.write("// a source file so the project is not empty\n", to: "Sources/App/App.swift")
        for (path, trace) in traces {
            try directory.write(
                String(decoding: trace.encoded(), as: UTF8.self),
                to: path
            )
        }
        if let suite {
            try directory.write(
                String(decoding: ApexJSON.string(suite).utf8, as: UTF8.self),
                to: ExperienceSuite.defaultRelativePath
            )
        }
    }

    private func cleanTrace(contractID: String? = "checkout") -> InteractionTrace {
        var recorder = ExperienceFixtures.recorder(
            scenarioID: "checkout.tap",
            contractID: contractID,
            traceID: "clean"
        )
        ExperienceFixtures.recordCleanInteraction(&recorder)
        return ExperienceFixtures.trace(&recorder)
    }

    private var contract: ScenarioContract {
        ExperienceFixtures.contract(
            id: "checkout",
            scenarios: ["checkout.*"],
            requireInteractionTerminalEvent: true
        )
    }

    @Test("With no experience suite, both rules are not applicable rather than clean")
    func noSuite() throws {
        let directory = try TemporaryDirectory()
        try writeProject(directory, suite: nil)
        let report = try audit(directory)
        #expect(report.outcome("experience.lifecycle-violation") == .notApplicable)
        #expect(report.outcome("experience.evidence-incomplete") == .notApplicable)
    }

    @Test("Contracts declared with no trace to judge them is a finding, not a pass")
    func contractsWithoutEvidence() throws {
        let directory = try TemporaryDirectory()
        try writeProject(directory, suite: ExperienceSuite(contracts: [contract]))
        let report = try audit(directory)
        #expect(report.outcome("experience.evidence-incomplete") == .findings)
        #expect(report.outcome("experience.lifecycle-violation") == .notApplicable)
    }

    @Test("A clean trace against a real contract is clean on both rules")
    func cleanEvidence() throws {
        let directory = try TemporaryDirectory()
        try writeProject(
            directory,
            suite: ExperienceSuite(contracts: [contract], traces: ["traces/clean.json"]),
            traces: ["traces/clean.json": cleanTrace()]
        )
        let report = try audit(directory)
        #expect(report.outcome("experience.evidence-incomplete") == .passed)
        #expect(report.outcome("experience.lifecycle-violation") == .passed)
    }

    @Test("A declared trace that is not there is a finding naming the path")
    func missingTrace() throws {
        let directory = try TemporaryDirectory()
        try writeProject(
            directory,
            suite: ExperienceSuite(contracts: [contract], traces: ["traces/absent.json"])
        )
        let report = try audit(directory)
        #expect(report.outcome("experience.evidence-incomplete") == .findings)
        #expect(report.findings(ruleID: "experience.evidence-incomplete").contains {
            $0.message.contains("could not be read")
        })
    }

    @Test("A lifecycle violation in a declared trace is a finding at the invariant's severity")
    func lifecycleViolation() throws {
        var recorder = ExperienceFixtures.recorder(
            scenarioID: "checkout.tap",
            contractID: "checkout",
            traceID: "broken"
        )
        recorder.record(.interactionStarted, at: 0, interactionID: "tap")
        recorder.record(.interactionCancelled, at: 10, interactionID: "tap", phase: .cancelled)
        recorder.record(.interactionCommitted, at: 20, interactionID: "tap", phase: .ended)
        let broken = ExperienceFixtures.trace(&recorder)

        let directory = try TemporaryDirectory()
        try writeProject(
            directory,
            suite: ExperienceSuite(contracts: [contract], traces: ["traces/broken.json"]),
            traces: ["traces/broken.json": broken]
        )
        let report = try audit(directory)
        #expect(report.outcome("experience.lifecycle-violation") == .findings)
        let findings = report.findings(ruleID: "experience.lifecycle-violation")
        #expect(findings.contains { $0.message.contains("lifecycle.commit-after-cancellation") })
        #expect(findings.contains { $0.severity == .critical })
    }

    @Test("A scenario no contract claims is a finding, so it cannot look like a pass")
    func unclaimedScenario() throws {
        let directory = try TemporaryDirectory()
        try writeProject(
            directory,
            suite: ExperienceSuite(contracts: [contract], traces: ["traces/other.json"]),
            traces: ["traces/other.json": cleanTrace(contractID: nil)]
        )
        // The scenario id does not match any contract pattern.
        var recorder = ExperienceFixtures.recorder(
            scenarioID: "settings.toggle",
            contractID: nil,
            traceID: "other"
        )
        ExperienceFixtures.recordCleanInteraction(&recorder)
        try directory.write(
            String(decoding: ExperienceFixtures.trace(&recorder).encoded(), as: UTF8.self),
            to: "traces/other.json"
        )
        let report = try audit(directory)
        #expect(report.outcome("experience.evidence-incomplete") == .findings)
        #expect(report.findings(ruleID: "experience.evidence-incomplete").contains {
            $0.message.contains("no contract")
        })
    }

    @Test("A synthetic trace where the contract requires a recording is a provenance finding")
    func provenanceTooWeak() throws {
        var recorder = ExperienceFixtures.recorder(
            scenarioID: "checkout.tap",
            contractID: "checkout",
            traceID: "synthetic",
            provenance: .synthetic
        )
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let synthetic = ExperienceFixtures.trace(&recorder)

        var requiring = contract
        requiring.requiredDeclaredProvenance = .recorded
        let directory = try TemporaryDirectory()
        try writeProject(
            directory,
            suite: ExperienceSuite(contracts: [requiring], traces: ["traces/synthetic.json"]),
            traces: ["traces/synthetic.json": synthetic]
        )
        let report = try audit(directory)
        #expect(report.findings(ruleID: "experience.evidence-incomplete").contains {
            $0.message.contains("recorded")
        })
    }

    @Test("An unparseable experience suite is inconclusive, never clean")
    func brokenSuite() throws {
        let directory = try TemporaryDirectory()
        try directory.write("// a source file\n", to: "Sources/App/App.swift")
        try directory.write("{ not json", to: ExperienceSuite.defaultRelativePath)
        let report = try audit(directory)
        #expect(report.outcome("experience.lifecycle-violation") == .inconclusive)
        #expect(report.outcome("experience.evidence-incomplete") == .inconclusive)
    }

    @Test("Both rules require configuration, so neither ever fires on a project that declares nothing")
    func requiresConfiguration() {
        #expect(InteractionLifecycleRule.descriptor.requiresConfiguration)
        #expect(InteractionEvidenceIntegrityRule.descriptor.requiresConfiguration)
        for rule in ExperienceSentinelRules.all {
            #expect(!type(of: rule).descriptor.limitations.isEmpty)
            #expect(!type(of: rule).descriptor.remediation.isEmpty)
            #expect(!type(of: rule).descriptor.requiredEvidence.isEmpty)
        }
    }

    @Test("Every rule this build ships is in the set the tests audit with")
    func everyShippedRuleIsAudited() {
        let audited = Set(testSentinel.rules.map { type(of: $0).descriptor.id })
        for set in shippedRuleSets {
            for rule in set {
                let id = type(of: rule).descriptor.id
                #expect(audited.contains(id), "\(id) ships and is not in testSentinel")
            }
        }
    }
}

/// Drives `apex experience` as a user and a CI system would. The unit tests
/// above cover the engine; these cover the contract the command surface makes.
@Suite("apex experience", .serialized, .enabled(if: CLI.binaryURL != nil))
struct ExperienceCLITests {
    private var project: String {
        Repository.fixtures.appendingPathComponent("InteractionProject").path
    }

    private func trace(_ name: String) -> String {
        Repository.fixtures
            .appendingPathComponent("InteractionProject/traces/\(name).json")
            .path
    }

    @Test("experience has its own help, and the root help lists it")
    func help() async throws {
        let root = try await CLI.run(["--help"])
        #expect(root.standardOutput.text.contains("experience"))

        let own = try await CLI.run(["experience", "--help"])
        #expect(own.exitCode == 0)
        #expect(own.standardOutput.text.contains("apex experience"))
        #expect(own.standardOutput.text.contains("USAGE"))
        #expect(own.standardOutput.text.contains("EXIT CODES"))
        for subcommand in ["contracts", "validate", "inspect", "measure", "accessibility", "synthesize"] {
            #expect(own.standardOutput.text.contains(subcommand))
        }
    }

    @Test("An unknown option is a usage error, not a silently ignored flag")
    func unknownOption() async throws {
        let result = try await CLI.run(["experience", "contracts", project, "--frobnicate"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    @Test("A subcommand is required, as it is for every other APEX command that has them")
    func subcommandIsRequired() async throws {
        let bare = try await CLI.run(["experience"])
        #expect(bare.exitCode == ApexExitCode.usageError.rawValue)
        #expect(bare.standardError.text.contains("needs a subcommand"))

        let unknown = try await CLI.run(["experience", "frobnicate"])
        #expect(unknown.exitCode == ApexExitCode.usageError.rawValue)

        let contracts = try await CLI.run(["experience", "contracts", project])
        #expect(contracts.exitCode == 0)
        #expect(contracts.standardOutput.text.contains("Experience suite"))
    }

    @Test("contracts --invariants lists every invariant with what it needs")
    func invariants() async throws {
        let result = try await CLI.run(["experience", "contracts", "--invariants"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("lifecycle.commit-after-cancellation"))
        #expect(result.standardOutput.text.contains("needs:"))
        #expect(result.standardOutput.text.contains("opt-in"))
    }

    @Test("contracts --metrics lists every interaction metric and says none was measured by APEX")
    func metrics() async throws {
        let result = try await CLI.run(["experience", "contracts", "--metrics"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("interaction.commit.latency"))
        #expect(result.standardOutput.text.contains("trace_derived"))
        let everything = result.standardOutput.text + result.standardError.text
        #expect(everything.contains("None of these is a host-process, device or frame measurement"))
        // The catalogue is no longer all trace_derived, so the note must name
        // the one metric that is not rather than generalise over all 35.
        #expect(everything.contains("one, network.bandwidth.estimate, is external_tool"))
    }

    @Test("validate without --file is a usage error")
    func validateNeedsAFile() async throws {
        let result = try await CLI.run(["experience", "validate", project])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("--file"))
    }

    @Test("validate on a clean trace exits 0 and states the import boundary")
    func validateClean() async throws {
        let result = try await CLI.run([
            "experience", "validate", project, "--file", trace("checkout-verified"),
        ])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("VERIFIED"))
        #expect(result.standardOutput.text.contains("did not record these events"))
    }

    @Test("validate on a trace with violations exits 1 and names each invariant")
    func validateViolations() async throws {
        let result = try await CLI.run([
            "experience", "validate", project, "--file", trace("checkout-violations"),
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        for invariant in [
            "lifecycle.commit-after-cancellation",
            "ownership.exclusive-overlap",
            "ownership.stale-generation",
            "haptic.after-cancellation",
            "image.decoded-above-policy",
        ] {
            #expect(result.standardOutput.text.contains(invariant))
        }
    }

    @Test("A trace whose required measurement is missing exits 1 and says which one")
    func validateIncomplete() async throws {
        let result = try await CLI.run([
            "experience", "validate", project, "--file", trace("playback-incomplete"),
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("media.rebuffering.ratio"))
        #expect(result.standardOutput.text.contains("producer_declared_gap"))
    }

    @Test("A structurally defective trace reports its defects and establishes nothing")
    func validateDefective() async throws {
        let result = try await CLI.run([
            "experience", "validate", project, "--file", trace("structurally-defective"),
        ])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("EVIDENCE DEFECTIVE"))
        #expect(result.standardOutput.text.contains("duplicate_event_id"))
        #expect(result.standardOutput.text.contains("undeclared_clock"))
    }

    @Test("A trace from a later schema is a usage error naming the version")
    func validateUnsupportedSchema() async throws {
        let result = try await CLI.run([
            "experience", "validate", project, "--file", trace("unsupported-schema"),
        ])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("99"))
    }

    @Test("Events on two clocks are reported as inconclusive, never ordered")
    func validateClockDomains() async throws {
        let result = try await CLI.run([
            "experience", "validate", project, "--file", trace("clock-domain-split"),
        ])
        #expect(result.standardOutput.text.contains("clock domain"))
        #expect(!result.standardOutput.text.contains("was cancelled and then committed"))
    }

    @Test("A report carries no account identifier, in any format")
    func noAccountIdentifierLeaks() async throws {
        for format in ["terminal", "json", "markdown"] {
            let result = try await CLI.run([
                "experience", "validate", project,
                "--file", trace("account-owner-change"), "--format", format,
            ])
            #expect(!result.standardOutput.text.contains("account-a@example.test"))
            #expect(!result.standardOutput.text.contains("account-b@example.test"))
            #expect(result.standardOutput.text.contains("account:"))
        }
    }

    @Test("--redact drops ownership verdicts rather than reporting one without the owners")
    func redact() async throws {
        let result = try await CLI.run([
            "experience", "validate", project,
            "--file", trace("account-owner-change"), "--redact",
        ])
        #expect(!result.standardOutput.text.contains("with no resource.transferred between"))
        #expect(result.standardOutput.text.contains("--redact removed every owner identifier"))
        #expect(result.standardOutput.text.contains("absent identifier is not evidence"))
    }

    @Test("JSON output parses, and the schema and provenance are in it")
    func jsonOutput() async throws {
        let result = try await CLI.run([
            "experience", "validate", project,
            "--file", trace("checkout-verified"), "--format", "json",
        ])
        let data = Data(result.standardOutput.text.utf8)
        let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(decoded?["schemaVersion"] as? Int == 1)
        #expect(decoded?["effectiveProvenance"] as? String == "imported")
        #expect(decoded?["declaredProvenance"] as? String == "recorded")
    }

    @Test("Markdown output carries a limitations section")
    func markdownOutput() async throws {
        let result = try await CLI.run([
            "experience", "validate", project,
            "--file", trace("checkout-violations"), "--format", "markdown",
        ])
        #expect(result.standardOutput.text.contains("## Violations"))
        #expect(result.standardOutput.text.contains("## What this does not establish"))
    }

    @Test("inspect reports the trace without judging it, and exits 0 on a broken one")
    func inspect() async throws {
        let result = try await CLI.run([
            "experience", "inspect", project, "--file", trace("checkout-violations"),
        ])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("measurements"))
        #expect(!result.standardOutput.text.contains("VIOLATIONS"))
    }

    @Test("measure writes a performance run whose source is imported_external")
    func measure() async throws {
        let result = try await CLI.run([
            "experience", "measure", project,
            "--file", trace("checkout-verified"), "--no-save", "--format", "json",
        ])
        #expect(result.exitCode == 0)
        let decoded = try JSONSerialization.jsonObject(
            with: Data(result.standardOutput.text.utf8)
        ) as? [String: Any]
        #expect(decoded?["source"] as? String == "imported_external")
    }

    @Test("accessibility reports violations and the workflows APEX never ran")
    func accessibility() async throws {
        let result = try await CLI.run(["experience", "accessibility", project])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("NEEDS A DEVICE"))
        #expect(result.standardOutput.text.contains("ran no assistive technology"))
    }

    @Test("synthesize without --output is a usage error")
    func synthesizeNeedsOutput() async throws {
        let result = try await CLI.run(["experience", "synthesize"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    @Test("synthesize writes the same bytes for the same arguments")
    func synthesizeIsReproducible() async throws {
        let directory = try TemporaryDirectory()
        let first = directory.url.appendingPathComponent("a.json").path
        let second = directory.url.appendingPathComponent("b.json").path
        for path in [first, second] {
            let result = try await CLI.run([
                "experience", "synthesize", "--output", path,
                "--scenarios", "2", "--events", "40", "--seed", "11",
            ])
            #expect(result.exitCode == 0)
        }
        #expect(try Data(contentsOf: URL(fileURLWithPath: first))
            == Data(contentsOf: URL(fileURLWithPath: second)))
    }

    @Test("A non-numeric count is a usage error, not a silent default")
    func badCount() async throws {
        let directory = try TemporaryDirectory()
        let result = try await CLI.run([
            "experience", "synthesize",
            "--output", directory.url.appendingPathComponent("t.json").path,
            "--events", "many",
        ])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
    }

    @Test("A synthesized trace validates against a contract requiring only a recording as insufficient")
    func synthesizedTraceIsRefusedWhereRecordingIsRequired() async throws {
        let directory = try TemporaryDirectory()
        let path = directory.url.appendingPathComponent("t.json").path
        _ = try await CLI.run([
            "experience", "synthesize", "--output", path, "--scenarios", "1", "--events", "30",
        ])
        let result = try await CLI.run(["experience", "validate", project, "--file", path])
        #expect(result.standardOutput.text.contains("synthetic"))
    }

    @Test("audit reports both experience rules on the fixture project")
    func auditIncludesTheRules() async throws {
        let result = try await CLI.run(["audit", project, "--verbose"])
        #expect(result.exitCode == ApexExitCode.verificationFailed.rawValue)
        #expect(result.standardOutput.text.contains("experience.lifecycle-violation"))
        #expect(result.standardOutput.text.contains("experience.evidence-incomplete"))
    }

    @Test("rules lists the experience rules with their limitations")
    func rulesListing() async throws {
        let result = try await CLI.run(["rules", "list", "--verbose"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("experience.lifecycle-violation"))
        #expect(result.standardOutput.text.contains("experience.evidence-incomplete"))
    }
}

@Suite("apex benchmark gate --shared-only", .serialized, .enabled(if: CLI.binaryURL != nil))
struct SharedBudgetGateTests {
    @Test("With every budget declared machine-specific, --shared-only refuses rather than passing")
    func nothingPortableToEnforce() async throws {
        let result = try await CLI.run(["benchmark", "gate", Repository.root.path, "--shared-only"])
        #expect(result.exitCode == ApexExitCode.usageError.rawValue)
        #expect(result.standardError.text.contains("machine-specific"))
        #expect(result.standardError.text.contains("pass whatever happened"))
    }

    @Test("The flag is documented in the benchmark help")
    func documented() async throws {
        let result = try await CLI.run(["benchmark", "--help"])
        #expect(result.standardOutput.text.contains("--shared-only"))
        #expect(result.standardOutput.text.contains("machineSpecific"))
    }
}
