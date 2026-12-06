# 0016 — One module for interaction and media evidence, and why APEX records none of it

- Status: Accepted
- Date: 2026-12-06

## Context

Interaction engineering spans a long list of concerns: touch and gesture
handling, haptic feedback, animation and motion, frame rendering, image
decoding and caching, media playback, audio and camera session ownership,
accessibility, and the lifecycle correctness that ties them together. A tool
asked to help with all of that has two obvious shapes, and both are wrong.

The first is a module per concern: `ApexTouch`, `ApexMotion`, `ApexGesture`,
`ApexRender`, `ApexVision`, `ApexStream`, `ApexAudio`, `ApexAccess`. Eight
modules, eight sets of layer edges, eight places for the same evidence type to
be redefined slightly differently. The concerns are not independent: a gesture
that commits after being cancelled, an image that decodes after its request is
superseded, and a playback session started by a stale readiness callback are
the same defect in three costumes, and they are all read off the same
lifecycle.

The second is a runtime SDK. Link a library into the application, have it
instrument itself, ship the numbers somewhere. That makes APEX a dependency of
the thing it verifies, which [ADR 0005](0005-ai-independence.md) and the
no-network position already rule out for other reasons, and it means APEX's own
correctness becomes a production risk for every adopter.

There is also the measurement problem.
[ADR 0015](0015-host-process-measurement-boundary.md) established that APEX
measures host processes it starts itself. It has no device, no simulator, no
display, no actuator and no audio output. It cannot observe a frame, feel a
haptic or hear a sound. Anything it says about those has to come from somewhere
else.

## Decision

**One module, `ApexExperience`, and APEX records nothing.**

The module reads a versioned interaction trace that somebody else's
instrumentation produced, and evaluates it against contracts the project
declares in `.apex/experience.json`. Its dependencies are `ApexCore`,
`ApexDiscovery`, `ApexSentinel` and `ApexPerformance` — and, as with
`ApexSentinel`, neither `ApexVerification` nor `ApexBenchmark`. A trace is
therefore imported, bounded, validated, measured and judged by code that cannot
spawn a process or reach a network. That is the eleventh layer in
`.apex/config.json`, enforced by `arch.forbidden-import` over 73 forbidden
edges which `scripts/generate-architecture-policy.sh` derives from the
manifest.

Five things follow from "APEX records nothing", and each is in the code rather
than in this file alone:

1. **Every import rewrites the effective provenance to `imported`** and keeps
   the producer's claim as `declaredProvenance`. A document saying `recorded` is
   a claim by whoever wrote it; reading it does not authenticate it.
2. **A trace establishes what it reports, and nothing about what it omits.**
   APEX cannot tell whether a producer recorded everything that happened. Every
   verification says so.
3. **An emitted event is never proof of physical output.** A
   `haptic.emitted` is a request the application recorded. A `playback.ready`
   is a callback, not a displayed frame. An `image.display.ready` is not a
   pixel. The invariants that read those events carry the limitation.
4. **Every derived number's method is `trace_derived` and its scope is
   `interaction_trace`.** Neither value existed before this round; they were
   added to `ApexPerformance` precisely so that an interval taken from somebody
   else's clock cannot be compared with a host-process measurement by accident.
5. **No measurement is invented.** A metric the events cannot yield is
   `unavailable` with the missing event named, never zero.

**Every invariant is opt-in.** Twenty-four are implemented; a project that
declares none gets no verdicts. A scenario no contract claims is reported as
having no contract, a contract that declares no invariant is reported as
unable to fail, and an invariant the events cannot decide is reported as
inconclusive. None of those three is a pass, and all three fail the command.

**No second comparison engine.** `apex experience measure` writes an ordinary
`BenchmarkRun` whose source is `imported_external`, so
`apex benchmark compare`, `gate` and `accept` work on trace-derived numbers
unchanged, and a budget names the scenario id as its benchmark. There is no
`apex experience compare` and no `apex experience gate`.

**Native framework integration stays outside the portable core.**
`Examples/instrumentation/` carries minimal producers. Only the portable Swift
one is compiled and executed; the Apple-native and Kotlin ones are
uncompiled and unexecuted on this host, for the reasons
[ADR 0010](0010-kotlin-toolchain-strategy.md) already records.

## Consequences

APEX is useful here only to a project that instruments itself. That is a real
cost, and it is the price of not being a dependency. The trace format is
documented, additive under [ADR 0009](0009-additive-schema-versioning.md), and
small enough to emit from a few dozen lines.

Thirteen Sentinel rules became fifteen, not forty. Both new rules
require configuration, so neither fires on a project that declares nothing, and
both report `not_applicable` on APEX's own repository — which has no
interactions. That is the honest outcome and was not engineered around.

The verifier is lexical in the sense that matters: it reads events, not source.
It names no framework API as a defect and has no opinion about how an
application is written. [ADR 0013](0013-lexical-source-analysis-boundary.md)'s
boundary is untouched.

## Alternatives rejected

- **Eight modules.** Rejected above: the concerns share one evidence model and
  one lifecycle.
- **A runtime SDK.** Makes APEX a production dependency.
- **Parsing native traces** (Instruments `.trace`, Perfetto, systrace). Each is
  an undocumented or large binary format, and a guessed parser that is subtly
  wrong is worse than no parser. A project that has one can convert it; the
  conversion is theirs to validate, and the trace's `producer` records who did
  it.
- **A universal haptic strength score, universal spring constants, a universal
  touch-target minimum, a universal "frames over 16.67 ms are dropped" rule.**
  All four were considered and all four are wrong. Refresh rates vary, HIG and
  Material and WCAG disagree on target size in units that do not convert, and
  no number APEX could ship would describe anybody's product.
- **Inferring accessibility from source.** A screen reader's behaviour is not
  visible in a source file. Those requirements are recorded as native workflows
  and reported as unexecuted.
