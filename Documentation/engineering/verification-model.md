# Verification model

APEX exists because "the command succeeded" and "the project is verified" are
different claims. This document defines the distinctions it enforces.

## The ladder

These are separate levels of assurance. Reaching one says nothing about the
next.

1. **Syntax parsing.** The compiler frontend read the file and it is
   grammatical. No module resolution, no type checking.
2. **Type checking.** Declarations resolve and types agree, for the module
   context used.
3. **Compilation and linking.** Objects were produced and linked for a target.
4. **Test execution.** Tests ran, and a known number of them did.
5. **Native SDK verification.** The project builds against a real Apple SDK for
   a real platform and destination.
6. **Binary inspection.** The produced artifact has the expected
   architectures, links and metadata.
7. **Physical-device certification.** It installs and runs on real hardware.

The ladder is language-independent. For Swift, APEX implements levels 1, 2, 3
and 4 on any host with a Swift toolchain, and reports levels 5 to 7 as
unavailable rather than guessing. For Kotlin it implements levels 2, 3 and 4 as
code; whether they *run* depends on the host's toolchain, and on a host without
one every such check is `unsupported` with the blocker named. Levels 5 to 7 for
Android and Kotlin Multiplatform are not implemented at all, and no placeholder
check returns success in their place.

| Level | Swift | Kotlin |
| --- | --- | --- |
| 1 syntax | `swift.syntax`, executed | folded into compilation; `kotlinc` has no parse-only mode APEX relies on |
| 2 type checking | `swift.typecheck`, executed | `kotlin.compile` does both, implemented, needs `kotlinc` |
| 3 compilation | `swiftpm.build`, executed | `kotlin.gradle.compile`, implemented, needs Gradle |
| 4 test execution | `swiftpm.test`, executed | `kotlin.gradle.test`, implemented, needs Gradle |
| 5 native SDK | `apple.sdk` reports availability only | not implemented (Android variants, KMP targets) |
| 6 binary inspection | not implemented | not implemented (APK, AAB) |
| 7 device certification | not implemented | not implemented |

"Implemented but not executed" is a weaker claim than "works", and
[ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md) states exactly which
Kotlin checks have never run here and why.

The decisive evidence for level 1 against level 2, observed on Swift 6.1.3:

```
$ swiftc -frontend -parse AppleImportingSource.swift   # exit 0
$ swiftc -typecheck     AppleImportingSource.swift     # exit 1
AppleImportingSource.swift:1:8: error: no such module 'UIKit'
```

A tool that ran only the first command and reported "verified" would be wrong
about every Apple-platform source on a Linux host. `Fixtures/SyntaxFixtures/AppleImportingSource.swift`
and the test `appleImportingSourceParses` hold this distinction in place.

## Outcomes

Every check returns exactly one outcome. Only `passed` is a positive result.

| Outcome | Meaning | Example |
| --- | --- | --- |
| `passed` | Ran, and the property holds | All sources parsed |
| `failed` | Ran, and found a defect | A test failed |
| `skipped` | Nothing applicable to check | No Swift sources found |
| `unsupported` | This host cannot run it | Apple SDK check on Linux |
| `not_executed` | Not authorized | `swift test` without `--allow-test` |
| `inconclusive` | Ran, but supports no verdict | Test command executed zero tests |
| `infrastructure_error` | APEX itself failed | Compiler could not be invoked, or a negative control was accepted |

`skipped` and `unsupported` are not interchangeable, and the difference matters
to whoever reads the report:

- `skipped` — the check does not apply here. No Kotlin sources, so there is
  nothing for `kotlin.compile` to compile. Nothing is missing.
- `unsupported` — the check applies and **could not be performed**. There are
  Kotlin sources and there is no `kotlinc`. Something is missing, and the
  evidence names it.

Rounding the second into the first is how a missing toolchain becomes invisible.

Three rules follow, and they are tested:

- **Absence of evidence is never a pass.** `skipped`, `unsupported` and
  `not_executed` all withhold assurance.
- **Tool success is not verification success.** `CommandRecord.exitCode` records
  what the tool returned. `outcome` records what APEX concluded. They are
  separate fields and routinely disagree.
- **Work reported is not work done.** Gradle prints `BUILD SUCCESSFUL` after
  doing nothing at all when every task is `UP-TO-DATE`. A build whose requested
  tasks all reported `UP-TO-DATE`, `FROM-CACHE`, `NO-SOURCE` or `SKIPPED` is
  `inconclusive`.

## Overall status

A run's status is the worst outcome in it, not a ratio:

- any `failed` or `infrastructure_error` → `failed`
- otherwise any `inconclusive` → `inconclusive`
- otherwise any `passed` → `passed`
- otherwise → `not_executed`

There is no score, grade or percentage. A project with a compilation failure
cannot look healthy because nine other checks passed. `apex verify` and
`apex report` exit 1 for both `failed` and `inconclusive`.

The status word alone would still mislead, because `passed` says nothing about
how much was covered. It is therefore rendered with its composition:

```
Status:   PASSED  (1 passed, 6 skipped, 1 unsupported, 2 not_executed; 9 established nothing)
```

A run whose only passing check reads a file is not a verified project, and the
status line must not let the two look alike.

## Checks in 0.1

| Check | Executes project code? | Establishes | Does not establish |
| --- | --- | --- | --- |
| `swift.syntax` | No. Reads sources only | Every discovered Swift file is grammatical, per the installed frontend | Type correctness, module resolution, that it compiles |
| `swiftpm.manifest` | Yes — needs `--allow-manifest` | The declared target, platform and dependency names | That any target builds |
| `swiftpm.build` | Yes — needs `--allow-build` | Targets reachable on this host compile and link | Anything about Apple-only targets or other configurations |
| `swiftpm.test` | Yes — needs `--allow-test` | A known number of tests executed, and how many failed | Coverage, correctness of untested code |
| `apple.sdk` | No | Whether Apple-platform verification is possible here | Anything about the project |
| `swift.typecheck` | No. Reads sources only | The groups it attempted type-check against the modules this host provides | That the package builds, or anything about the groups it skipped |
| `kotlin.gradle.wrapper` | No. Reads files only | The wrapper declares an https distribution, and whether a checksum is declared | That the distribution or the JAR is what it claims |
| `kotlin.compile` | No. Reads sources, runs `kotlinc` on them | The files it compiled parse and type-check | That the module builds under its real dependencies |
| `kotlin.gradle.compile` | Yes — needs `--allow-build` | The named tasks executed and succeeded | Other variants or targets of the same build |
| `kotlin.gradle.test` | Yes — needs `--allow-test` | A known number of Kotlin tests executed, and how many failed | Coverage, other variants, instrumentation tests |

`swift.syntax`, `swift.typecheck`, `kotlin.compile` and
`kotlin.gradle.wrapper` need no authorization because reading a file into a
compiler does not run the project's code. Everything that does run project code
is refused by default. `kotlin.gradle.*` carry a second refusal on top: the
tasks they run must be named in the configuration, because APEX will not guess
a task name.

## Covering less than everything, and saying so

`swift.typecheck` and `kotlin.compile` both face the same problem: a file is
not a compilation unit, and not every file can be checked in isolation.

Neither check quietly drops what it cannot do. Each records what it attempted,
what it skipped and why, and states the arithmetic in its summary:

```
11 of 57 discovered Swift files were type-checked; 46 were skipped with a reason recorded.
```

A check that excluded the failing sources and reported the rest as a complete
success would be the worst kind of wrong, so both report attempted and skipped
counts in `files` and the reason for every skip.

`swift.typecheck` additionally carries a **negative control**. Before it
believes any result it type-checks two probes: one valid, which must be
accepted, and `let count: Int = "not a number"`, which must be rejected. If the
invalid probe is accepted the check returns `infrastructure_error` rather than
reporting the project clean, because a type checker that silently stopped
checking looks exactly like a clean project.

## Test counting

Counting tests from runner text is the easiest place to be accidentally wrong.
Both hazards below were observed in real Swift 6.1.3 output, and the samples in
`Tests/ApexTests/TestOutputParserTests.swift` are captured from it.

**XCTest repeats its summary.** A two-test suite prints `Executed 2 tests`
three times: once for the suite, once for the bundle, once for `All tests`.
Summing every occurrence reports six tests. APEX counts only the summary that
follows an `All tests` verdict, and falls back to individual `Test Case` lines
only when no such summary exists, recording that it did so.

**One run reports two frameworks.** `swift test` runs XCTest and Swift Testing
and summarises them separately. Both must be counted, and either may
legitimately report zero while the other has tests. APEX sums across
frameworks and keeps the per-framework breakdown in the evidence.

**Unknown is not zero.** If no framework summary is recognised, `executed` is
`nil` and the outcome is `inconclusive`. It never becomes `0`.

**A test file is not a test.** `testCounts.testFilesDiscovered` comes from
discovery and is reported separately from `executed`, which comes from the
runner.

## Zero-test detection

This is the failure the project is named for. On Swift 6.1.3, a package with a
test target that declares no tests behaves like this:

```
Test Suite 'All tests' passed
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
✔ Test run with 0 tests passed after 0.001 seconds.
$ echo $?
0
```

The command succeeded. Nothing was verified. APEX records `inconclusive`, keeps
`exitCode: 0` in the command record, and adds the limitation that a run
executing zero tests proves nothing.

`Fixtures/ZeroTestsPackage` reproduces this with a real package, and
`zeroTestsPackageIsNotAPass` asserts it. Disabling the rule in the source makes
that test fail, which has been verified rather than assumed.

Other test outcomes that are not passes:

| Situation | Outcome |
| --- | --- |
| Exit 0, zero tests executed | `inconclusive` |
| Exit 0, output unrecognised | `inconclusive` |
| Terminated by APEX's timeout | `inconclusive` |
| Exit 0, but failures reported in the output | `failed` |
| Non-zero exit before any result | `failed` |

## Counting Kotlin tests

Kotlin test counts come from JUnit XML the build wrote, never from Gradle's
console output, because Gradle's output says what it ran and not what the tests
did.

| Hazard | What APEX does |
| --- | --- |
| A report left by an earlier build | A file older than the run's start, beyond a one-second tolerance, is stale. It contributes nothing and the count stays unknown |
| The same suite in a per-suite file and in a `testsuites` roll-up | Counted once, by suite identity |
| `skipped` cases | Excluded from `executed` |
| A declared total with no cases listed | The declared total is used, and the two are kept apart in the model |
| No recognisable total | `executed` stays `nil`. It never becomes `0` |
| Gradle exited 0, the report records failures | `failed` |
| Gradle exited 0, the report records zero executed | `inconclusive` |
| Provenance cannot be established | `inconclusive` |

`Fixtures/JUnitReports/` holds one report per hazard, and the stale case is
produced by backdating a file rather than by waiting.

## Comparing two runs

A single run cannot see the most common way assurance is lost: coverage that
quietly shrinks. `apex diff --baseline A --current B` compares two run records
check by check and component by component.

Two checks are compared only when their check id **and** their component id
match. The classification rules:

| Change | Verdict |
| --- | --- |
| `passed` → `failed` | regression |
| `passed` → `skipped`, `unsupported`, `not_executed`, `inconclusive` | **regression**: assurance was lost |
| A passing check is absent from the current run | **regression** |
| Non-passing → `passed` | improvement |
| Non-adverse → adverse | regression |
| The check's own version changed | **incomparable**, not compared |
| The toolchain changed | scope changed |
| Executed tests fell | **scope changed**, not a regression: tests are sometimes deleted on purpose |
| A known executed count became unknown | regression |
| Files attempted fell | scope changed |
| Different projects | incomparable; they are not compared at all |

The rule the whole command exists for: **fewer failures is not an improvement
when the checks that found those failures stopped running.** `Examples/diff-coverage-loss.txt`
is a real run of it where no check failed in either record and the verdict is
`REGRESSED`.

## Determinism

Two runs over an unchanged tree produce the same inventory and the same JSON
bytes: inventories are sorted, JSON keys are sorted and dates are ISO-8601.
Timestamps, durations and the run id necessarily differ between runs.

## Limitations recorded by every check

Each check states what a reader must not conclude from it. They are in the JSON
report, in the Markdown report, and in terminal output under `--verbose`. They
are part of the result, not a footnote: a check whose limitations are unread is
a check whose outcome is likely to be overstated.
