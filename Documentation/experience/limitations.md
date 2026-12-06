# Limitations, on one page

For a reader deciding how much weight a report can carry. Nothing here is
hedging: each line is a thing APEX is structurally unable to establish, and
each one appears in the output of the command it applies to.

## About the evidence

- **APEX recorded nothing.** It read a document. Every import rewrites the
  effective provenance to `imported` and keeps the producer's claim as
  `declaredProvenance`.
- **A trace establishes what it reports, and nothing about what it omits.**
  APEX cannot tell whether the producer recorded everything that happened.
- **A producer name is a claim.** Reading it does not authenticate it. The
  FNV-1a digest APEX records detects an accidental change to the document, not
  a deliberate one.
- **`knownGaps` is the producer being honest about what it missed.** Its
  absence is not evidence that nothing was missed.

## About physical reality

- A `haptic.emitted` is **not proof an actuator moved.**
- A `playback.ready` is a callback, **not a displayed frame.**
- An `image.display.ready` is **not a pixel on a screen.**
- A `resource.acquired` on an audio session is **not proof a sound was
  audible**, nor that the session was granted.
- Nothing here is a device, app, frame, battery or thermal measurement.

## About what is not evaluated

- **Every invariant is opt-in.** Absence of a finding is not a pass: a scenario
  no contract claims reports `not_applicable`, a contract declaring nothing
  reports `no_invariant_declared`, and an invariant the events cannot decide
  reports `inconclusive`. All three fail the command and none establishes
  anything.
- **Latest-intent ownership and exclusivity are declarations, not defaults.**
  Concurrency and mixing are legitimate, so APEX reports them as defects only
  where the project says they are.
- **Reduced motion with no recorded preference is inconclusive**, not satisfied.
- **An absent owner identifier is not evidence of sharing.** It is
  inconclusive.

## About clocks and arithmetic

- **Two clock domains are never ordered against each other.** An interaction
  spanning two yields no verdict and no interval.
- **A `wall_clock` domain yields no durations.** It can step backwards.
- A monotonic clock that does step backwards is reported as an
  `ordering_violation` rather than sorted away.

## About numbers

- **Every derived number is `trace_derived` / `interaction_trace`.** It is not a
  host-process measurement and cannot be compared with one.
- **A missing measurement is `unavailable` with the reason, never zero.**
- **An estimate is a different metric from a measurement**, with provenance
  `estimated`, and is excluded from every statistic.
- **Compressed size is not decoded memory.** A cache cost ceiling is not a
  process memory figure.
- **One iteration is one recorded run of a scenario.** A statistic over them
  describes those runs and the conditions they were captured under, which APEX
  cannot see.
- **APEX ships no budgets.** The twenty-six in this repository are its own, all
  declared machine-specific, derived from runs on one laptop and documented with
  their derivation.

## About accessibility

- **Contrast is computed from declared colours**, not from a rendered screen.
- **A translucent background is refused**, not composited against a guess.
- **A platform logical unit is never converted** to CSS points or to
  millimetres, so the large-text threshold does not apply to a size declared in
  `ios_points`.
- **There is no universal touch-target minimum.** Apple, Material and WCAG
  disagree, in units that do not convert.
- **No VoiceOver or TalkBack claim is made from source inspection.** Those
  requirements are recorded as native workflows and reported as **unexecuted** —
  not passed, not failed, not skipped.

## About what APEX will not touch

- It does not access the camera, the microphone, or any recording.
- It does not inspect images, videos or recordings.
- It does not modify the project it verifies, its permissions or its manifest.
- It does not execute anything a trace contains.
- It transmits nothing anywhere. There is no telemetry and no upload.
- Your application links nothing of APEX's.

## About the platforms

- The Apple-native and Kotlin instrumentation examples are **uncompiled and
  unexecuted.** There is no Xcode, no iOS SDK, no simulator, no `kotlinc`, no
  Gradle and no JVM on the host this was built on. See
  [ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md).
- No Android or KMP interaction verification exists. A placeholder returning
  success would be the worst possible change.
- No native trace format is parsed. See [rendering.md](rendering.md).
