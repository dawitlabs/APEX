# Build performance

Build timing is a benchmark like any other, with one difference: the phases
people want separated are mostly not separable from outside the build tool.

## What is distinguishable from outside

A benchmark can time these, because each is a different command or a different
starting state:

| Scenario | What it is | How a definition expresses it |
| --- | --- | --- |
| No-op build | a build with nothing to do | run the build twice; measure the second |
| Incremental build | one file touched, then a build | a workload that edits a file first, declared as its own benchmark |
| Dependency resolution | fetching and resolving the package graph | `swift package resolve` as its own benchmark |
| Full test run | the test binary built and executed | `swift test` as its own benchmark |

What APEX measures for each is the same thing it measures for anything else:
elapsed wall clock, CPU time of the process tree, peak RSS of the largest
process in it, and the `rusage` counters.

## What is not distinguishable, and is therefore not claimed

**Compilation time versus linking time.** A single `swift build` invocation is
one process tree. `rusage` does not break down by child, and APEX does not parse
the build tool's log to attribute seconds to a phase. Reporting "linking took
2.1 s" from a total would be invention.

**Per-module or per-file compile time.** SwiftPM can be asked for this directly
(`-Xswiftc -stats-output-dir`, or the driver's own timing output). That is the
right tool, and its output is an import candidate for
`apex benchmark import`, not something to re-derive from a total.

**Cache hit rates.** Whether a build was served from a module cache is the build
system's business. A no-op build that takes 0.4 s instead of 40 s tells you the
cache worked; the number is evidence, the mechanism is not.

## What APEX will not do to get a build measurement

**It does not delete your build directory.** `rm -rf .build` to force a clean
build destroys state the owner may need and costs minutes to rebuild. A clean
build is a benchmark the owner runs deliberately, in a directory they chose, not
something a measurement tool does to a working tree. Nothing in APEX removes a
build directory or a cache.

**It does not run Gradle.** A Gradle build runs the build script, every plugin
it applies, and code from repositories the project names, and `./gradlew`
downloads and executes a distribution from a URL the project chose. APEX's
verification layer already treats that as a separate, stricter authorization
([AGENTS.md](../../AGENTS.md#authorization)), and the benchmark layer inherits
the same position: a Gradle benchmark is possible to declare, it needs
`--allow-benchmark-execution` like any other, and **no Gradle build has ever
been measured in this repository.** There is no `gradlew`, no JVM and no Android
SDK on this host. See [android.md](android.md).

**It does not infer a phase from a total.** If the number is not measured, it is
not reported.

## This repository's own build timings

Not benchmarked. `swift build -c release` is measured only as the wall-clock
cost of a container invocation during development (about 25 s incremental,
about 60 s after a dependency-graph change on the maintainer's machine), which
is not an APEX measurement and is recorded here as a note rather than as
evidence. Nothing in `.apex/benchmarks.json` builds anything: the benchmarks
measure the built binary and declare `swift build -c release` as a setup
requirement they do not perform.

That is a deliberate boundary. A benchmark that builds has a workload identity
that changes every time a source file changes, which makes every comparison
`incomparable` and every budget noise.
