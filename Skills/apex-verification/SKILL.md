---
name: apex-verification
description: Discover and verify a Swift or Kotlin project with the APEX CLI, then report only what was actually established. Use when asked to verify, audit, inspect or establish a baseline for a Swift package, Xcode project, Kotlin or Gradle project, Android or Kotlin Multiplatform repository, or a repository holding several of these; when asked whether a project builds, parses or passes its tests; when a build or test result needs to be trusted rather than assumed; or when a previous claim about a project's health needs checking. Also use before and after changing a project, to establish a baseline and prove the change did not regress it, including when the question is about performance, speed, memory, a benchmark, a regression or a performance budget.
---

# APEX verification

Establish what is actually true about a project, and report nothing more. APEX
verifies Swift and Kotlin/JVM, and inventories Android, Kotlin Multiplatform and
mixed repositories without verifying them.

APEX separates "the command succeeded" from "the project is verified". Your job
with this skill is to collect real evidence and then resist overstating it.

## Before anything else

Check APEX is present and what this machine can do:

```sh
apex --version
apex doctor
```

If `apex` is not installed, build it from source
(`swift build`, binary at `.build/debug/apex`). If the host has no Swift
toolchain, run APEX inside a Swift container; the repository's
`scripts/swift-docker.sh` shows the shape.

Read `apex doctor` output before planning. It tells you which checks are even
possible:

- `available` — the tool's version command exited 0. It does **not** prove the
  tool will work on this project.
- `present_but_failing` — the binary exists and does not run. Treat as missing.
- `unsupported_on_platform` — impossible here, such as an Apple SDK on Linux.
  This is a fact about the host, **never** a defect in the project.
- `missing`, `not_checked` — no information.
- `configured` — declared in the project but deliberately not executed, which is
  what a Gradle Wrapper reports. APEX reads
  `gradle-wrapper.properties`; it never runs `./gradlew --version`.
- `incompatible` — found, and not the version or identity that was required.

`apex doctor` also prints an **Ecosystems** section naming, for each ecosystem,
whether this host can verify it and the exact blocker when it cannot. Read that
before promising anything about a Kotlin project:

```text
Ecosystems
  swift   verifiable here
  kotlin  not verifiable here: no JVM (java, javac), no kotlinc, no Gradle
```

In CI, make the requirement explicit rather than discovering it in the results:

```sh
apex doctor --require swift,swiftc        # exits 3 if one is unavailable
```

## Sequence

### 1. Inspect, which executes nothing

```sh
apex inspect <path> --json
```

Gives components, manifests, lockfiles, Gradle wrappers and sources split into
production, test and unclassified, per language. Classifications carry their
basis: `observed` where a build script declares a plugin, `inferred` where a
layout suggests a shape. A file named `FooTests.swift` is not proof of a
registered test. Declared package targets are absent on purpose, because reading
them means evaluating `Package.swift`, which runs project code; the same rule
keeps Gradle scripts and wrappers unexecuted.

**Find the components before you verify anything**, because a number reported
for "the project" in a monorepo is unusable:

```sh
apex inspect <path> --json | jq '.components | map({id, classification, ecosystem, sourceCounts})'
```

Each source file belongs to exactly one component, so the per-component counts
add up to the repository total. A component whose `ecosystem` is `null` is one
APEX can inventory and not verify: a Maven project, or a Java-only Gradle
module. Detection is not support.

### 2. Initialize, if the project has no configuration

```sh
apex init <path>
```

Idempotent: safe to run again, and it never overwrites an existing
configuration silently. It writes only `.apex/config.json` and never touches the
project's sources.

### 3. Verify

Start with the check that needs no authorization:

```sh
apex verify <path> --checks swift.syntax
```

Then, **only for a project the user trusts**, authorize the checks that execute
project-controlled code:

```sh
apex verify <path> --checks all --allow-manifest --allow-build --allow-test
```

Pass `--checks all` deliberately: a configuration written by `apex init` enables
`swift.syntax` only, so on a Kotlin project the default run reports a single
skipped check and establishes nothing.

| Check | Executes project code? | Needs |
| --- | --- | --- |
| `swift.syntax` | No, reads sources | — |
| `swift.typecheck` | No, reads sources | — |
| `swiftpm.manifest` | Yes | `--allow-manifest` |
| `swiftpm.build` | Yes | `--allow-build` |
| `swiftpm.test` | Yes | `--allow-test` |
| `apple.sdk` | No | — |
| `kotlin.gradle.wrapper` | No, reads files | — |
| `kotlin.compile` | No, runs `kotlinc` on sources | `kotlinc` |
| `kotlin.gradle.compile` | Yes | `--allow-build`, Gradle, named tasks |
| `kotlin.gradle.test` | Yes | `--allow-test`, Gradle, named tasks |

`apex --help verify` prints this list from the binary in front of you, which is
more trustworthy than this table.

In a repository with several applications, name the one you mean. APEX refuses
to guess:

```sh
apex verify <path> --component gradle:android/app
apex verify <path> --ecosystem kotlin
apex verify <path> --all-components
```

A manifest, a build plugin and a test can all run arbitrary code. Ask before
authorizing an unfamiliar project, and prefer a container. APEX's subprocess
runner is **not a sandbox**.

**Gradle is the sharpest edge here.** A Gradle build runs the build script,
every plugin it applies, and code from repositories the project names.

- APEX runs no task that is not named in `.apex/config.json`. Do not add one on
  the user's behalf, and do not assume `compileKotlin` exists.
- Running the project's own `gradlew` downloads and executes a distribution the
  project chose, so it needs its own opt-in
  (`verification.kotlin.allowProjectWrapper`) beyond `--allow-build`. Do not set
  it for a project the user has not vouched for.
- `--offline` is not an operating-system network sandbox, and `--no-daemon` does
  not guarantee every descendant process has exited. Do not say either.

### 4. Read the evidence, not the exit code alone

```sh
apex report <path> --format json | jq '.evidence.checks | map({checkID, outcome})'
apex report <path> --format json | jq -r '.evidence.checks[].limitations[]'
```

`apex report` renders stored evidence and never runs verification. If there is
no evidence it exits 2 and says to run `apex verify`.

## Interpreting outcomes

Only `passed` is a positive result.

| Outcome | What you may say |
| --- | --- |
| `passed` | The check ran and the property holds |
| `failed` | The check ran and found a defect |
| `skipped` | Nothing applicable was present. **No assurance** |
| `unsupported` | It applies here and could not be performed. **No assurance** |
| `not_executed` | Not authorized. **No assurance** |
| `inconclusive` | It ran and supports no verdict. **No assurance** |
| `infrastructure_error` | APEX failed, not the project |

Exit codes: `0` nothing failed, `1` a failure or an inconclusive result, `2` bad
invocation or no evidence, `3` APEX could not do the work.

`skipped` and `unsupported` are different claims, and the difference is the one
most often lost in a summary. "No Kotlin sources here" is `skipped`. "Kotlin
sources, and no `kotlinc` on this machine" is `unsupported`. The second means
something is missing; say what.

The overall status is the worst outcome, never an average. There is no score,
and you should not compute one. Read the composition APEX prints beside the
status word, because `PASSED` on its own hides how little ran:

```text
Status:   PASSED  (1 passed, 6 skipped, 1 unsupported, 2 not_executed; 9 established nothing)
```

### 5. Compare two runs, rather than two summaries

```sh
apex diff <path> --baseline <older record> --current <newer record>
```

Exit 1 means a regression. The case worth the command is the quiet one: a check
that passed in the baseline and did not run this time is **lost assurance**, not
an improvement, even though no check failed. Never report a smaller failure
count as progress without checking what stopped running.

## Traps to avoid

**`swift test` exits 0 on a suite that ran no tests.** This is real and
reproducible. APEX records it as `inconclusive` with `exitCode: 0`. Check the
count:

```sh
apex report <path> --format json | jq '
  .evidence.checks[] | select(.checkID == "swiftpm.test")
  | {outcome, executed: .testCounts.executed}'
```

`executed: 0` or `executed: null` means nothing was verified. `null` means
unknown, which is not zero.

**A test file is not a test.** `testCounts.testFilesDiscovered` comes from
discovery; `executed` comes from the runner. Never report the file count as a
test count.

**Parsing is not compiling.** `swift.syntax` passing means every file is
grammatical. A source importing UIKit parses on Linux and still cannot be
type-checked without an Apple SDK. A syntax pass is never a build.

**A build is not a test run,** and a passing test run on Linux says nothing
about Apple-platform targets.

**`BUILD SUCCESSFUL` is not proof that anything happened.** Gradle prints it
after doing nothing when every task is `UP-TO-DATE`. APEX records each task's
state and treats `UP-TO-DATE`, `FROM-CACHE`, `NO-SOURCE` and `SKIPPED` as work
not done. If the evidence says the suite was `inconclusive`, that is why.

**An old test report is not a test run.** A JUnit XML file older than the run
that supposedly produced it is stale: APEX ignores it and leaves the count
unknown rather than reporting yesterday's numbers as today's.

**A skipped test is not an executed test**, and a count of `null` is unknown
rather than zero.

**Android and Kotlin Multiplatform are discovered, not verified.** APEX reports
an Android module's classification, platform and source counts, and compiles
nothing. If asked whether the Android app builds, the answer from APEX is that
it has no check for that.

**`outcome` and `exitCode` are different fields.** Quote the outcome.

## Measuring performance

Only when the question is about speed, memory or a regression. `apex benchmark`
runs a command the project's own `.apex/benchmarks.json` names, so it executes
project-controlled code and refuses to without a flag.

```sh
apex benchmark list                                  # what is declared; runs nothing
apex benchmark run --allow-benchmark-execution       # measure, and save the evidence
apex benchmark compare                               # against a baseline somebody accepted
apex benchmark gate                                  # enforce the declared budgets
```

Ask before passing `--allow-benchmark-execution` on a project you were not told
to benchmark, and read the definitions first: `apex benchmark list` prints the
executable and arguments of each. APEX is not a sandbox.

If there is no `.apex/benchmarks.json`, there are no benchmarks. Do not write
one, and do not write a budget: a threshold that did not come from a
measurement on the machine that will enforce it is a guess. Say that measuring
would need benchmarks to be declared first.

Then read the result rather than the headline:

```sh
# Outcome per benchmark, and any required metric that is missing.
apex benchmark inspect --format json | jq '.results | map({benchmarkID, outcome, completedMeasuredIterations, failedMeasuredIterations, missingRequiredMetrics})'

# Everything the run does not establish.
apex benchmark inspect --format json | jq -r '.limitations[], (.results[].limitations[])'
```

Five traps, each of which APEX reports correctly and a summary can still get
wrong:

- **A measurement is not a limit.** The run records the load average and any
  cgroup quota it was under and says its numbers are not an upper bound. Report
  the conditions with the number.
- **An absent metric is not zero.** `unsupported`, `unavailable`,
  `not_requested`, `invalid` and `withheld` all mean no value was measured.
- **A lower median is not an improvement** until it clears the tolerance and the
  measured spread. `within_tolerance` and `inconclusive` are the honest answers
  in between, and APEX uses them.
- **Scopes are not interchangeable.** `memory.maxrss.target` is the largest
  single process's peak in the tree, not a total, and it is not an iOS app's
  memory, an Android app's memory or a JVM heap. CPU time is not wall clock.
  Nothing here measures a device, a frame, a battery or a thermal state.
- **Fewer benchmarks is lost coverage**, and `compare` exits 1 for it. That is
  not a clean comparison.

## When this is the wrong skill

`apex audit` ships twelve `design.*` rules, so a policy audit on a project with
a design system reports design findings. They read `.apex/design.json`, its
token documents and its evidence records, and the vocabulary around them —
defect against observation, four outcomes that establish nothing, units that do
not convert, what a screenshot comparison does not establish — is the
`apex-design` skill's. Load that one for anything about tokens, contrast,
component states, exports or visual evidence.

It also ships two `ecosystem.*` rules and one `intelligence.*` rule, and
`apex ecosystem` and `apex intelligence` are a separate surface: platform capability detection, the
ten evidence levels, an explicit required/optional/prohibited policy, declared
on-device models, and the authorization invariants that judge consent. Load
`apex-ecosystem` for anything about push, deep links, widgets, background work,
wearables, health data or local inference — above all for "does this project
use X", which is nine questions of which three are answerable by reading
files.

## Reporting back

State these separately, and omit none of them:

1. What ran, with its real counts: files parsed, tests executed, tests failed.
2. The outcome of each check, using APEX's own word for it.
3. What did not run, and why: not authorized, unsupported here, nothing
   applicable.
4. What the evidence explicitly does not establish — read `limitations`.
5. The exact blocker for anything you could not verify.
6. For a measurement: the machine and the conditions it was taken under, the
   number of iterations, and whether anything failed. A figure without its
   conditions is not a measurement anybody can act on.

Good: "57 of 57 Swift files parsed with Swift 6.1.3, and 11 of them
type-checked; the other 46 were skipped because they import sibling modules, and
that is recorded. The manifest evaluated and declares 7 targets. The build and
test checks were not authorized, so nothing is known about whether it compiles
or whether its tests pass. Apple SDK verification is unsupported on this Linux
host. The four Kotlin checks were skipped: this repository has no Kotlin
component."

Good: "In the mixed repository, the Swift package's syntax check passed over 2
files. For the Android application, `kotlin.compile` is `unsupported`: there is
no `kotlinc` on this machine. Nothing is known about whether the Android app
builds, and APEX has no check that would establish it."

Bad: "The project verified successfully."

If asked for a single verdict, give the overall status and the one sentence that
justifies it. Do not invent a score, a grade or a percentage.
