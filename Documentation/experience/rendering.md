# Rendering and frames

## What APEX will say about frames

Only what a `frame.rendered` event carries. The event has two attributes:
`expectedFrameIntervalNanoseconds` and `frameDurationNanoseconds`, both from the
application's own frame callback.

There is no frame invariant and no shipped frame metric. That is not an
oversight.

## Why 16.67 ms is not the threshold

The 60 Hz figure is wrong on most current hardware, and wrong in both
directions:

| Device class | Refresh | Frame budget |
| --- | --- | --- |
| iPhone with ProMotion | 10–120 Hz, variable | 8.3 ms at 120 Hz, 100 ms at 10 Hz |
| iPhone without | 60 Hz | 16.67 ms |
| iPad Pro | 24–120 Hz, variable | varies |
| Android, many | 60, 90, 120 or 144 Hz | varies |
| Android, variable-rate | adaptive | varies per frame |

A tool that classifies every frame over 16.67 ms as missed will report a
correctly idling ProMotion display at 10 Hz as catastrophically broken, and will
pass a 120 Hz display dropping half its frames. The threshold is a property of
the frame, not of the platform, which is why the expected interval is recorded
per event rather than assumed.

`ScenarioEnvironment.displayRefreshHz` records the nominal rate, and it is a
nominal rate: on a variable-refresh display it is the ceiling, not what any
particular frame was given.

## Why no native trace is parsed

Instruments' `.trace` is an undocumented bundle format. Perfetto and systrace
are large, versioned protobuf schemas. A parser for any of them, written by
reading output rather than a specification, is subtly wrong in ways that produce
confident numbers — which is worse than producing none.

If you have one of those traces, convert it yourself and set the trace's
`producer` to the converter. The conversion is yours to validate, and the report
records who did it rather than implying APEX did.

## What to record instead

The lifecycle around the frames, which is where the actionable defects are:

- `image.decoded` with its sizes, because a 4032×3024 decode on the main thread
  is why the frame was late — see [images.md](images.md).
- `animation.started` / `animation.completed`, so a transition that never
  finished is visible.
- `operation.started` / `operation.completed` around the work the frame was
  waiting for.

A dropped frame is a symptom. The trace is better at recording the cause.

## If you do record frames

Set both attributes on every event. A `frame.rendered` carrying a duration and
no expected interval cannot be judged, and APEX will not supply the missing
number from the platform.

```swift
recorder.record(
    .frameRendered,
    at: now(),
    attributes: EventAttributes(
        expectedFrameIntervalNanoseconds: Int64(link.targetTimestamp.subtracting(link.timestamp) * 1e9),
        frameDurationNanoseconds: measured
    )
)
```

Recording every frame is expensive: at 120 Hz that is 120 events a second, and
the trace's 16 MiB default read limit is about 48 000 events. Sample, or record
frames only inside the scenario you are investigating.
