# Motion and animation

## What is verified

An animation's lifecycle, from the events the application emitted:
`animation.started`, `animation.completed`, `animation.interrupted`. From those,
two things:

- **`motion.animation-terminal-missing`** — an animation that started and never
  reached a terminal event. Usually a view torn down mid-transition, which
  leaves whatever the animation was driving in an intermediate state.
- **`motion.transition.duration`** — the worst `started`-to-`completed`
  interval in the scenario.

## What is not verified

**Displayed pixels.** `motion.transition.duration` is the distance between two
events the application recorded. If the animation stuttered, dropped frames, or
was composited late, those events do not know. The metric's limitation says so.

**Spring constants.** There are no shipped stiffness, damping or mass figures,
no "correct" duration, no recommended curve. A 300 ms ease-out is right for one
product and sluggish in another, and `UIView` springs, SwiftUI springs, Compose
springs and CSS easing are not the same parameterisation. A number APEX shipped
would be wrong somewhere and taken as authoritative everywhere.

What a contract *can* do is hold a duration with a budget — your figure, on your
scenario, derived from your own measurements. See
[measurement.md](measurement.md).

## Reduced motion

```json
"motion": { "requireReducedMotionAlternative": true, "requireTerminalEvent": true }
```

With `requireReducedMotionAlternative`, an interaction that started an animation
while reduced motion was on must also record an
`accessibility.alternative` event. A cross-fade instead of a slide, a cut
instead of a zoom: APEX does not check what the alternative was, only that the
application recorded offering one.

The preference is read from an `accessibility.preference` event's
`reducedMotionEnabled` attribute if there is one, otherwise from the scenario's
`environment.reducedMotionEnabled`. **With neither, the invariant is
inconclusive**, not satisfied. Assuming the preference was off would convert a
missing fact into a pass, and this is the invariant where that matters most:
reduced motion is on for a minority of users, so a trace recorded with it off
says nothing about them.

## Determinism

Every motion test in the suite is deterministic. A recorded trace is a list of
integers; verifying it involves no clock, no sleep and no timing. A test that
waits for an animation is a flaky test, and there are none here.

## Instrumenting

```swift
recorder.record(.animationStarted, at: now(), interactionID: "tap-pay")
UIView.animate(withDuration: 0.24, animations: body) { finished in
    recorder.record(
        finished ? .animationCompleted : .animationInterrupted,
        at: now(),
        interactionID: "tap-pay"
    )
}
```

The completion handler's `finished` flag is the one piece of information that
distinguishes a completed transition from an interrupted one, and it is lost if
you record `completed` unconditionally.
