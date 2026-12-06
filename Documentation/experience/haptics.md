# Haptics

## What an event establishes

A `haptic.requested` is the application deciding to give feedback. A
`haptic.emitted` is the application telling the platform to. **Neither is proof
that an actuator moved.** APEX has no device, and every haptic invariant carries
that limitation into the report.

What can be verified is the decision: whether feedback was given at a moment
the contract forbids.

## What there is no score for

There is no haptic strength score, no "intensity budget", no number rating a
project's feedback. Three reasons:

1. **Hardware differs.** A Taptic Engine, a linear resonant actuator and an
   eccentric rotating mass produce different sensations from the same API call.
   A number APEX could compute would describe none of them.
2. **Semantics are not a scale.** A selection tick and a failure buzz are not
   two points on one axis. Collapsing them loses the only thing that matters.
3. **Taste is the product's.** Whether a list should tick on every row is a
   design decision, and a tool that scores it is wrong about somebody.

`HapticSemantic` is therefore a label — `selection`, `impact`, `notification`,
`success`, `warning`, `failure`, `custom` — recorded so a contract can reason
about *which* feedback was given, never *how strong* it was.

## The three contracts

```json
"haptics": {
  "forbidDuplicatePerInteraction": true,
  "forbidAfterCancellation": true,
  "forbidAgainstUserPreference": true
}
```

**`forbidDuplicatePerInteraction`** — two pieces of feedback for one
interaction. The common cause is two layers both responding to the same tap: a
custom control and a system gesture recogniser, or a view model and its view.
It is `medium`, because it is a polish defect rather than a correctness one.

**`forbidAfterCancellation`** — feedback emitted after the interaction was
cancelled. Usually a success tick for something that did not happen, which is
worse than no feedback: it tells the user the opposite of the truth.

**`forbidAgainstUserPreference`** — feedback emitted with
`hapticUserPreferenceEnabled` recorded as `false` on the event itself. Read
from the event's attribute, not guessed.

A device with no actuator is a different matter and is never reported here.
`hapticCapabilityPresent: false` is a fact about the hardware, not a policy
breach, and the invariant does not fire on it.

## Instrumenting

Record both halves. `requested` and `emitted` together give
`haptic.emission.latency`, which is the one haptic number APEX derives — and
it is the latency of the application's own two events, not of anything
physical.

```swift
recorder.record(.hapticRequested, at: now(), interactionID: "tap-pay")
feedback.impactOccurred()
recorder.record(
    .hapticEmitted,
    at: now(),
    interactionID: "tap-pay",
    attributes: EventAttributes(
        hapticSemantic: .selection,
        hapticCapabilityPresent: supportsHaptics,
        hapticUserPreferenceEnabled: settings.hapticsOn,
        audioCoordinated: false
    )
)
```

`audioCoordinated` records whether the feedback was meant to land with a sound.
Nothing verifies the coordination — that would need both outputs observed — but
a contract can at least see which events claimed it.

## Apple and Android notes

The native examples in `Examples/instrumentation/` show where the two events go
on each platform. Neither is compiled or executed on this host: there is no
Xcode, no Android SDK and no JVM here. See
[ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md).
