# Android, JVM and Gradle measurement

**Nothing on this page has executed in this repository.** There is no
`kotlinc`, no Gradle, no JVM, no Android SDK and no device or emulator on this
host; `apex doctor` reports each as missing, and four Kotlin tests are
`.enabled(if: kotlinToolchainAvailable)` and skip rather than pass. See
[ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md).

As with Apple, the integration APEX intends is an **import** of these tools'
output, not a reimplementation of them.

## androidx.benchmark

Two libraries, for two different things.

**Microbenchmark** (`androidx.benchmark:benchmark-junit4`) measures a block of
code on a device, with `BenchmarkRule` and `measureRepeated`. It handles warmup
itself, locks clocks where it can, and refuses to report on a debuggable build.

**Macrobenchmark** (`androidx.benchmark:benchmark-macro-junit4`) measures a whole
app from outside it, with `MacrobenchmarkRule` and metrics including
`StartupTimingMetric` (cold, warm and hot start), `FrameTimingMetric`,
`MemoryUsageMetric`, `TraceSectionMetric`, and `PowerMetric` where the device
supports it.

```sh
./gradlew :macrobenchmark:connectedCheck
```

Both need a connected device or emulator and both write JSON into the test
output directory alongside Perfetto traces. That JSON is the import candidate.

Three honesty constraints APEX would hold it to:

- **Cold, warm and hot start are three different measurements.** They are not
  interchangeable and a comparison must not mix them; each would carry its own
  metric id, as `time.elapsed.wall` does not.
- **`PowerMetric` needs specific hardware support.** Where it is unavailable it
  is absent, not zero, which is the `unsupported` provenance exactly.
- **A JVM heap figure is not an application's memory.** Neither is RSS. An
  imported heap measurement keeps its own metric id and its own unit, and
  `metrics.md` already says `memory.maxrss.target` is none of these things.

## Perfetto

The system tracer behind Macrobenchmark's traces, driven on device by
`perfetto` or the older `atrace`, and queried off device with the trace
processor. Same position as an Instruments trace: a trace can contain user data
and application state, APEX never uploads one, and reading one into a report is
a decision the owner makes.

## Gradle build profiling

`./gradlew --profile` writes an HTML report with task-level timings into
`build/reports/profile`. Build scans (`--scan`) upload to a remote service and
are therefore out of scope: APEX makes no network calls and will not add one
([ADR 0005](../decisions/0005-ai-independence.md) and the privacy rules in
[AGENTS.md](../../AGENTS.md#privacy-and-secrets)).

Two measurement traps specific to Gradle, worth writing down before anybody
times a build with it:

- **The daemon changes everything.** A measured build with a warm daemon, a warm
  configuration cache and a warm build cache is a different workload from a cold
  one, and `--no-daemon` does not guarantee that every descendant process has
  exited when the build does. A timing that does not say which state it was in
  is not reproducible.
- **Running Gradle is running the project's code.** A Gradle build executes the
  build script, every plugin it applies, and code from repositories the project
  names. This is why `--allow-build` and `allowProjectWrapper` are separate
  opt-ins in verification, and a Gradle benchmark would be no different. APEX
  will not run `./gradlew --version` to discover a wrapper's version; the
  version is in `gradle-wrapper.properties`, which APEX reads as text.

## JVM microbenchmarking

JMH is the tool, and it is not something to reinvent: it exists because JIT
warmup, dead-code elimination and constant folding make a naive JVM
microbenchmark measure nothing. APEX would import a JMH JSON result; it would
not time a JVM workload with `wait4` and call the number a microbenchmark,
because a JVM process's wall-clock time includes startup, class loading and
compilation that JMH is built to exclude.

## What is deliberately not here

- No Kotlin, Gradle, JVM or Android SDK installation. The blocker is reported,
  not worked around.
- No parser written against a JSON shape nobody here has seen. `benchmarkData.json`
  and JMH's output both have documented shapes; a parser for either is written
  by somebody who can run the tool, with its real output in front of them.
- No Android or KMP check that returns success. Both ecosystems are discovered
  and verified not at all, and a placeholder would be worse than the gap.
- No claim that any of this works.
