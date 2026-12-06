# Motion policy

APEX ships no animation duration. Not 200 ms, not 300 ms, not a spring
constant, and no rule that a frame over 16.67 ms was dropped — refresh rates
vary, and a figure that is right on a 60 Hz phone is wrong on a 120 Hz one.

A motion declaration is a project's own statement, checked against itself.

```json
{
  "id": "sheet-present",
  "durationToken": "motion.duration.sheet",
  "easingToken": "motion.easing.decelerate",
  "maximumNominalMilliseconds": 400,
  "respectsReducedMotion": true,
  "measuredScenarioID": "checkout.sheet-present"
}
```

## What is checked

| Defect | Means |
| --- | --- |
| `durationToken` does not resolve, or is not a `duration` | Named with the type it actually is |
| `easingToken` does not resolve, or is not a `cubicBezier` | Named with the type it actually is |
| The duration exceeds `maximumNominalMilliseconds` | Reported with both figures |

## Nominal, not measured

Every figure here is **nominal**: the duration a token declares, not the time
an animation took. The limitation is attached to the finding itself:

```
x defect medium [sheet-present]
  declares a nominal 400 ms, over its own 200 ms maximum
  Nominal, not measured: this is the number in the token, not the time an
  animation took on a device. A measured figure comes from an ApexExperience
  trace.
```

A declared 200 ms animation on a loaded main thread takes longer, and APEX has
no device, no display and no frame data
([ADR 0015](../decisions/0015-host-process-measurement-boundary.md)). What a
transition actually cost is a question for an interaction trace;
`measuredScenarioID` is how a declaration points at the
`ApexExperience` scenario that measures it, so a reader can find the real
number rather than infer one from here.

## Reduced motion

`respectsReducedMotion` absent is an **observation**, not a defect:

```
- observation low [sheet-present]
  does not say whether it is suppressed under reduced motion
  Either way this is a declaration. Whether the built application honours the
  setting needs the application.
```

Declaring `true` is a claim APEX records and cannot verify: whether the code
reads `UIAccessibility.isReduceMotionEnabled` or
`Settings.Global.TRANSITION_ANIMATION_SCALE` is a property of code that is not
being read here. It is in [accessibility.md](accessibility.md) among the
workflows only a device can settle.

## Easing

A `cubicBezier` is checked for well-formedness only: four numbers, x
coordinates within 0–1, y free to overshoot so an anticipation or a bounce
curve is expressible. There is no rule that a given curve is right for a given
transition, and there are no spring constants anywhere in APEX — a spring is
specified differently on each platform (stiffness and damping, response and
damping fraction, duration and bounce) and the conversions are not exact.

## What motion policy does not establish

- That anything animates.
- That an animation is smooth, or that a frame was displayed.
- That reduced motion is honoured.
- That a duration is the right duration. The maximum is the project's own.
