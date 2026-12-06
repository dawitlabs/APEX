# Producing a trace

APEX ships no runtime library and your application links nothing. A producer is
a few dozen lines that append to an array and write JSON once.

## The portable producer

`Sources/ApexExperience/TraceRecorder.swift` is the one in this repository. It
is what every test fixture and every generated benchmark input is built with,
so it runs in the suite rather than being described:

```swift
var recorder = TraceRecorder(
    traceID: "checkout-\(UUID().uuidString)",
    producer: TraceProducer(name: "my-app-instrumentation", version: "1.0.0"),
    declaredProvenance: .recorded
)

recorder.beginScenario(
    id: "checkout.tap-to-commit",
    title: "Tap Pay through to a committed charge",
    contractID: "checkout",
    clocks: [ClockDeclaration(id: "monotonic", kind: .monotonic)],
    environment: ScenarioEnvironment(platform: "ios", displayRefreshHz: 120)
)

recorder.record(.interactionStarted, at: now(), interactionID: "tap-pay", phase: .began)
// ...
recorder.record(.interactionCommitted, at: now(), interactionID: "tap-pay", phase: .ended)

let trace = recorder.finish(generatedAt: Date())
try trace.encoded().write(to: url)
```

`record` assigns the next `sequence` and returns the event id. Called with no
scenario open it is a no-op returning `nil`: a producer that loses its scenario
loses events **visibly**, and the resulting trace reports fewer events than the
caller emitted rather than trapping in production.

`now()` is yours. On Apple, `clock_gettime_nsec_np(CLOCK_UPTIME_RAW)` or
`DispatchTime.now().uptimeNanoseconds`; on Android,
`System.nanoTime()`. Whatever you choose, declare its `kind` honestly — a
`wall_clock` domain yields no durations, which is correct, and claiming
`monotonic` for a clock that steps backwards produces an
`ordering_violation` rather than a quiet wrong answer.

## What the overhead was measured to be

**It is not described as negligible, because that was not measured.**

What was measured, on the machine in
[measurements.md](../performance/measurements.md): recording about 4 800 events
through `TraceRecorder`, encoding them to pretty-printed JSON with sorted keys,
and writing the 1.7 MiB result, takes **133.6 ms** against a process-startup
floor of **8.685 ms**. That is 125 ms of work, or about **26 µs an event**.

Three things about that figure:

1. **It is an upper bound on `record()`, and a loose one.** Most of the 125 ms
   is `JSONEncoder` and the file write, not the array append. APEX has not
   measured `record()` in isolation and does not claim a figure for it.
2. **An application does not pay the encode per event.** Recording into memory
   during a scenario and encoding once at the end moves the expensive part off
   the interaction path entirely.
3. **26 µs on a 2015 laptop core, in a container.** A current phone is faster;
   APEX has not measured one and will not guess by how much.

If that is too much for your hot path, record fewer kinds. The lifecycle
events — started, the operation, the terminal event — are tens per interaction.
`frame.rendered` at 120 Hz is not, and
[rendering.md](rendering.md) says so.

## Where the native examples are

The example producer is in the test target, and the two native sketches are in
`Examples/instrumentation/`:

| File | State |
| --- | --- |
| `Tests/ApexTests/PortableProducerExample.swift` | **Compiled and executed.** It is in the test target so that this claim is true: four tests drive it and verify the traces it writes |
| `AppleUIKitInstrumentation.swift` | **Uncompiled and unexecuted.** There is no Xcode, no iOS SDK and no simulator on this host |
| `AndroidComposeInstrumentation.kt` | **Uncompiled and unexecuted.** There is no `kotlinc`, no Gradle and no JVM on this host |

The second and third are reference sketches showing where each event belongs in
a platform's own callbacks. They have never been built. Treat them as
documentation with syntax highlighting, and
read [ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md) before
describing them as anything stronger.

## No SDK, no network, no telemetry

- Your application depends on nothing of APEX's.
- Nothing is transmitted anywhere. A trace is a file you choose to write and
  choose to hand to APEX.
- `ApexExperience` cannot spawn a process or open a socket; the layer graph
  enforces it and `arch.forbidden-import` gates it.
- APEX never modifies the project it is verifying, and never runs anything in
  it without `--allow-*` authorization.

## Starting without instrumentation

```sh
apex experience synthesize --output /tmp/trace.json --scenarios 4 --events 80
apex experience inspect . --file /tmp/trace.json
```

The generated trace declares `"declaredProvenance": "synthetic"`, so a contract
requiring a recording refuses it. That is deliberate: it lets you see the shape
of a report without ever being able to mistake the result for evidence about an
application.
