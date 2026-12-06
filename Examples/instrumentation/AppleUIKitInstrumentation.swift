// UNCOMPILED AND UNEXECUTED on the host that produced this repository.
//
// There is no Xcode, no iOS SDK and no simulator here; see
// Documentation/decisions/0006-containerized-toolchain.md and
// Documentation/decisions/0010-kotlin-toolchain-strategy.md. This file has
// never been built, so it may not compile as written. It is a reference sketch
// of where each trace event belongs in UIKit, AVFoundation and CoreHaptics
// callbacks, which is the part worth copying; the recorder itself is portable
// Swift and is exercised in Tests/ApexTests/PortableProducerExample.swift.
//
// Nothing here is a device measurement. A haptic event is a request the
// application recorded, a readiness callback is a callback, and neither is
// evidence that an actuator moved or a frame was displayed.

#if canImport(UIKit)
import ApexExperience
import AVFoundation
import CoreHaptics
import UIKit

/// Where each event belongs in a gesture's own state machine.
///
/// The recogniser's `state` is the source of truth, and translating it is
/// mechanical. The part that is not mechanical: one `interactionID` per
/// gesture, stable across every update. A fresh id per update makes every
/// gesture look like one that started and never terminated.
final class GestureInstrumentation {
    private var recorder: TraceRecorder
    private var activeInteraction: String?

    init(recorder: TraceRecorder) {
        self.recorder = recorder
    }

    /// `CLOCK_UPTIME_RAW` is monotonic and does not advance while the device is
    /// asleep, which is what a `ClockDeclaration(kind: .monotonic)` promises.
    /// `Date()` is not: it steps when the clock is corrected, which is why a
    /// `wall_clock` domain yields no durations at all.
    private func now() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }

    @objc func handle(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            let id = UUID().uuidString
            activeInteraction = id
            recorder.record(.interactionStarted, at: now(), interactionID: id, phase: .began)
        case .changed:
            guard let id = activeInteraction else { return }
            recorder.record(.interactionUpdated, at: now(), interactionID: id, phase: .changed)
        case .ended:
            guard let id = activeInteraction else { return }
            recorder.record(.interactionCommitted, at: now(), interactionID: id, phase: .ended)
            activeInteraction = nil
        case .cancelled, .failed:
            guard let id = activeInteraction else { return }
            // Record cancellation as cancellation. A contract that treats it as
            // failure reports ordinary use as defective.
            recorder.record(.interactionCancelled, at: now(), interactionID: id, phase: .cancelled)
            activeInteraction = nil
        case .possible, .recognized:
            break
        @unknown default:
            break
        }
    }

    /// Two recognisers competing for one gesture is visible only if the
    /// resource they both want is recorded. Declare it `exclusive` and
    /// `ownership.exclusive-overlap` reports the overlap.
    func recordOwnershipClaim(resource: String, owner: String) {
        recorder.record(
            .resourceAcquired,
            at: now(),
            resourceID: resource,
            resourceOwner: ResourceOwner(scope: .component, identifier: owner)
        )
    }
}

/// Haptics: both halves, and the preference on the event.
///
/// `forbidAgainstUserPreference` reads `hapticUserPreferenceEnabled` from the
/// event. Recording the request even when the preference suppresses the
/// emission is what makes that verifiable — a trace with neither event proves
/// nothing either way.
extension GestureInstrumentation {
    func recordFeedback(
        semantic: HapticSemantic,
        engine: CHHapticEngine?,
        preferenceEnabled: Bool,
        interactionID: String
    ) {
        recorder.record(.hapticRequested, at: now(), interactionID: interactionID)
        guard preferenceEnabled, engine != nil else { return }
        recorder.record(
            .hapticEmitted,
            at: now(),
            interactionID: interactionID,
            attributes: EventAttributes(
                hapticSemantic: semantic,
                // CHHapticEngine.capabilitiesForHardware() is the honest source.
                // A device with no actuator is a fact about the hardware, not a
                // policy breach, and the invariant does not fire on it.
                hapticCapabilityPresent: CHHapticEngine.capabilitiesForHardware().supportsHaptics,
                hapticUserPreferenceEnabled: preferenceEnabled
            )
        )
    }
}

/// Playback, where the buffering definitions live or die.
///
/// `media.buffering.initial.duration` counts intervals ending at or before the
/// first `playback.started`; `media.buffering.rebuffer.duration` counts those
/// beginning after it. Getting the buffering events onto both sides of
/// `playback.started` is therefore the whole job. See
/// Documentation/experience/media-playback.md.
final class PlaybackInstrumentation {
    private var recorder: TraceRecorder
    private var observations: [NSKeyValueObservation] = []
    private var buffering = false
    private let generation: Int

    init(recorder: TraceRecorder, generation: Int) {
        self.recorder = recorder
        self.generation = generation
    }

    private func now() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }

    func observe(player: AVPlayer, item: AVPlayerItem, resourceID: String) {
        recorder.record(
            .playbackRequested, at: now(), resourceID: resourceID, generation: generation
        )

        observations.append(item.observe(\.isPlaybackBufferEmpty) { [weak self] item, _ in
            guard let self, item.isPlaybackBufferEmpty, !self.buffering else { return }
            self.buffering = true
            self.recorder.record(
                .playbackBufferingStarted, at: self.now(), resourceID: resourceID
            )
        })

        observations.append(item.observe(\.isPlaybackLikelyToKeepUp) { [weak self] item, _ in
            guard let self, item.isPlaybackLikelyToKeepUp, self.buffering else { return }
            self.buffering = false
            self.recorder.record(
                .playbackBufferingEnded, at: self.now(), resourceID: resourceID
            )
        })

        observations.append(item.observe(\.status) { [weak self] item, _ in
            guard let self, item.status == .readyToPlay else { return }
            // This is a callback, not a displayed frame. The metric derived from
            // it says so, and so does every report that prints it.
            self.recorder.record(
                .playbackReady, at: self.now(), resourceID: resourceID, generation: self.generation
            )
        })

        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // Without this event there is no session duration and no
            // rebuffering ratio: the denominator would be a truncated session,
            // and APEX reports both as unavailable rather than guessing.
            self.recorder.record(
                .playbackCompleted, at: self.now(), resourceID: resourceID, phase: .ended
            )
        }
    }

    /// Call when the player actually begins presenting. This is the event that
    /// divides initial buffering from rebuffering, so emitting it late moves
    /// time from one figure into the other.
    func recordStarted(resourceID: String) {
        recorder.record(
            .playbackStarted, at: now(), resourceID: resourceID, generation: generation
        )
    }

    /// Backgrounding. `requireReleaseWhenHidden` reads this, and the release
    /// that should follow it.
    func recordHidden(resourceID: String) {
        recorder.record(
            .visibilityChanged,
            at: now(),
            resourceID: resourceID,
            attributes: EventAttributes(visibility: .backgrounded)
        )
    }
}

/// Images, where the one figure that matters is the decoded size.
///
/// A 180 KiB JPEG at 4032x3024 is 48.7 MiB decoded. Recording `encodedBytes`
/// alone produces a number that reassures and tells you nothing;
/// see Documentation/experience/images.md.
func recordDecode(
    recorder: inout TraceRecorder,
    operationID: String,
    requested: CGSize,
    source: CGSize,
    decoded: CGSize,
    encodedBytes: Int,
    at timestamp: Int64
) {
    recorder.record(
        .imageDecoded,
        at: timestamp,
        operationID: operationID,
        attributes: EventAttributes(
            requestedWidth: Int(requested.width),
            requestedHeight: Int(requested.height),
            sourceWidth: Int(source.width),
            sourceHeight: Int(source.height),
            decodedWidth: Int(decoded.width),
            decodedHeight: Int(decoded.height),
            // An estimate, so it lands in image.decoded.bytes.estimated with
            // provenance 'estimated' and is excluded from every statistic. Only
            // record decodedBytesMeasured if you actually measured it.
            decodedBytesEstimated: Int(decoded.width * decoded.height) * 4,
            encodedBytes: encodedBytes
        )
    )
}
#endif
