// A portable interaction producer: no platform SDK, no dependency, no network.
//
// This file lives in the test target on purpose. It is the worked example
// Examples/instrumentation/README.md points at, and keeping it here is the only
// way the claim that it compiles and runs can be true — `PortableProducerTests`
// at the bottom drives it end to end and verifies the trace it writes.
//
// Copy it into your own target, or write your own: the trace format is
// documented in Documentation/experience/interaction-evidence.md and emitting
// it needs nothing but a JSON encoder.

import ApexCore
import ApexExperience
import Foundation
import Testing

/// Records one checkout interaction and writes it where `apex experience
/// validate --file` can read it.
///
/// Three things in here are decisions rather than boilerplate, and they are
/// the three worth copying:
///
/// 1. The clock is declared, by kind. A monotonic clock is the only kind that
///    yields durations, and claiming it for one that steps backwards produces a
///    reported ordering violation rather than a quiet wrong answer.
/// 2. Every operation carries a `generation`. Without it, latest-intent
///    ownership is inconclusive rather than verified: two operations starting
///    in some order does not establish that the second superseded the first.
/// 3. The terminal event is recorded on every path, cancellation included. An
///    interaction that started and never terminated looks like a defect,
///    because usually it is one.
struct CheckoutInstrumentation {
    private var recorder: TraceRecorder
    private let origin = DispatchTime.now().uptimeNanoseconds

    init() {
        recorder = TraceRecorder(
            traceID: "checkout-\(UUID().uuidString)",
            producer: TraceProducer(
                name: "example-portable-instrumentation",
                version: "1.0.0",
                notes: ["Records the checkout scenario only."]
            ),
            // The application watched itself, so this is a recording. APEX will
            // still reason with 'imported', because it read a file.
            declaredProvenance: .recorded
        )
    }

    /// Nanoseconds since this producer started. Monotonic, so differences are
    /// durations; the origin is arbitrary, which is what `epochDescription`
    /// says.
    private func now() -> Int64 {
        Int64(DispatchTime.now().uptimeNanoseconds - origin)
    }

    mutating func begin() {
        recorder.beginScenario(
            id: "checkout.tap-to-commit",
            title: "Tap Pay through to a committed charge",
            contractID: "checkout",
            clocks: [ClockDeclaration(
                id: "monotonic",
                kind: .monotonic,
                epochDescription: "this producer's start, an arbitrary origin"
            )],
            environment: ScenarioEnvironment(
                platform: "portable",
                deviceClass: "unspecified",
                buildMode: "debug",
                // Recorded as nil rather than guessed: a figure APEX invents is
                // worse than a gap it reports.
                displayRefreshHz: nil,
                reducedMotionEnabled: nil
            )
        )
    }

    mutating func tapped() {
        recorder.record(.interactionStarted, at: now(), interactionID: "tap-pay", phase: .began)
    }

    mutating func feedback(semantic: HapticSemantic, enabled: Bool, capable: Bool) {
        recorder.record(.hapticRequested, at: now(), interactionID: "tap-pay")
        // Emit only if the user's preference allows it, and record the
        // preference on the event either way: the contract's
        // forbidAgainstUserPreference reads it from here.
        guard enabled else { return }
        recorder.record(
            .hapticEmitted,
            at: now(),
            interactionID: "tap-pay",
            attributes: EventAttributes(
                hapticSemantic: semantic,
                hapticCapabilityPresent: capable,
                hapticUserPreferenceEnabled: enabled
            )
        )
    }

    mutating func chargeStarted(generation: Int) {
        recorder.record(
            .operationStarted,
            at: now(),
            interactionID: "tap-pay",
            operationID: "charge-\(generation)",
            generation: generation
        )
        recorder.record(
            .resourceAcquired,
            at: now(),
            resourceID: "payment-sheet",
            resourceOwner: ResourceOwner(scope: .session, identifier: sessionIdentifier)
        )
    }

    mutating func chargeFinished(generation: Int, failure: String?) {
        recorder.record(
            failure == nil ? .operationCompleted : .operationFailed,
            at: now(),
            interactionID: "tap-pay",
            operationID: "charge-\(generation)",
            generation: generation,
            phase: .ended,
            failureReason: failure
        )
        recorder.record(
            .resourceReleased,
            at: now(),
            resourceID: "payment-sheet",
            resourceOwner: ResourceOwner(scope: .session, identifier: sessionIdentifier)
        )
    }

    /// Call on every path out of the interaction, cancellation included.
    mutating func finished(committed: Bool) {
        recorder.record(
            committed ? .interactionCommitted : .interactionCancelled,
            at: now(),
            interactionID: "tap-pay",
            phase: committed ? .ended : .cancelled
        )
    }

    /// Encodes once, at the end. The per-event cost of recording is an array
    /// append; the encode is the expensive part, and it belongs off the
    /// interaction path. See Documentation/experience/instrumentation.md for
    /// what that cost was measured to be.
    mutating func write(to url: URL, gaps: [String] = []) throws {
        recorder.endScenario()
        let trace = recorder.finish(
            generatedAt: Date(),
            limitations: gaps.isEmpty
                ? []
                : ["This recording is incomplete: \(gaps.joined(separator: "; "))."]
        )
        try trace.encoded().write(to: url, options: .atomic)
    }

    /// Whatever the application already uses. APEX never needs to understand
    /// it — only whether two of them are the same — and it never reaches a
    /// report: every owner is printed as a token of a hash of the scope and
    /// this value together.
    private var sessionIdentifier: String { "session-\(ProcessInfo.processInfo.processIdentifier)" }
}

@Suite("The portable producer example")
struct PortableProducerTests {
    /// Drives the example through a committed checkout and verifies the trace
    /// it writes against the contract that example is written for. If the
    /// example drifts from the format, this fails.
    @Test("A committed checkout is recorded and verifies clean")
    func committedCheckout() throws {
        let directory = try TemporaryDirectory()
        let url = directory.url.appendingPathComponent("checkout.json")

        var instrumentation = CheckoutInstrumentation()
        instrumentation.begin()
        instrumentation.tapped()
        instrumentation.feedback(semantic: .selection, enabled: true, capable: true)
        instrumentation.chargeStarted(generation: 1)
        instrumentation.chargeFinished(generation: 1, failure: nil)
        instrumentation.finished(committed: true)
        try instrumentation.write(to: url)

        let imported = try TraceImport.load(
            fileURL: url,
            limits: .default,
            portableArtifactPath: "checkout.json"
        )
        #expect(imported.trace.declaredProvenance == .recorded)
        #expect(imported.effectiveProvenance == .imported)
        #expect(imported.trace.scenarios.count == 1)

        let contract = ScenarioContract(
            id: "checkout",
            description: "What the example is written against",
            scenarios: [IdentityPattern("checkout.*")],
            requireInteractionTerminalEvent: true,
            operations: [OperationContract(
                operations: IdentityPattern("charge-*"),
                ownership: .latestIntent,
                requireTerminalEvent: true
            )],
            resources: [ResourceContract(
                resources: IdentityPattern("payment-sheet"),
                exclusive: true,
                requireReleaseWithinScenario: true,
                ownerScope: .session
            )],
            haptics: HapticPolicy(
                forbidDuplicatePerInteraction: true,
                forbidAfterCancellation: true,
                forbidAgainstUserPreference: true
            ),
            requiredDeclaredProvenance: .recorded,
            requiredMetrics: [ExperienceMetricCatalogue.interactionCommitLatency.id]
        )
        let verification = LifecycleVerifier.verify(
            trace: imported.trace,
            suite: ExperienceSuite(contracts: [contract], traces: ["checkout.json"]),
            effectiveProvenance: imported.effectiveProvenance
        )
        #expect(verification.scenarios[0].outcome == .verified)
        #expect(verification.exitCode == .success)
        #expect(verification.scenarios[0].missingRequiredMetrics.isEmpty)
    }

    @Test("A cancelled checkout records the cancellation and commits nothing")
    func cancelledCheckout() throws {
        let directory = try TemporaryDirectory()
        let url = directory.url.appendingPathComponent("cancelled.json")

        var instrumentation = CheckoutInstrumentation()
        instrumentation.begin()
        instrumentation.tapped()
        instrumentation.chargeStarted(generation: 1)
        instrumentation.chargeFinished(generation: 1, failure: "declined")
        instrumentation.finished(committed: false)
        try instrumentation.write(to: url)

        let imported = try TraceImport.load(
            fileURL: url, limits: .default, portableArtifactPath: "cancelled.json"
        )
        let kinds = imported.trace.scenarios[0].events.map(\.kind)
        #expect(kinds.contains(.interactionCancelled))
        #expect(!kinds.contains(.interactionCommitted))
        #expect(kinds.contains(.operationFailed))
        #expect(TraceValidator.validate(imported.trace).isEmpty)
    }

    @Test("Recording feedback against the user's preference emits nothing")
    func preferenceIsRespected() throws {
        let directory = try TemporaryDirectory()
        let url = directory.url.appendingPathComponent("no-haptics.json")

        var instrumentation = CheckoutInstrumentation()
        instrumentation.begin()
        instrumentation.tapped()
        instrumentation.feedback(semantic: .success, enabled: false, capable: true)
        instrumentation.finished(committed: true)
        try instrumentation.write(to: url)

        let imported = try TraceImport.load(
            fileURL: url, limits: .default, portableArtifactPath: "no-haptics.json"
        )
        let kinds = imported.trace.scenarios[0].events.map(\.kind)
        #expect(kinds.contains(.hapticRequested))
        #expect(!kinds.contains(.hapticEmitted))
    }

    @Test("A declared gap is carried into the trace's limitations")
    func declaredGap() throws {
        let directory = try TemporaryDirectory()
        let url = directory.url.appendingPathComponent("gap.json")

        var instrumentation = CheckoutInstrumentation()
        instrumentation.begin()
        instrumentation.tapped()
        try instrumentation.write(to: url, gaps: ["the app was backgrounded mid-charge"])

        let imported = try TraceImport.load(
            fileURL: url, limits: .default, portableArtifactPath: "gap.json"
        )
        #expect(imported.trace.limitations.contains { $0.contains("backgrounded mid-charge") })
    }
}
