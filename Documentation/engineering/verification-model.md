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

APEX 0.1 implements levels 1, 3 and 4 on any host with a Swift toolchain, and
reports levels 5 to 7 as unavailable rather than guessing.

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
| `infrastructure_error` | APEX itself failed | Compiler could not be invoked |

Two rules follow, and they are tested:

- **Absence of evidence is never a pass.** `skipped`, `unsupported` and
  `not_executed` all withhold assurance.
- **Tool success is not verification success.** `CommandRecord.exitCode` records
  what the tool returned. `outcome` records what APEX concluded. They are
  separate fields and routinely disagree.

## Overall status

A run's status is the worst outcome in it, not a ratio:

- any `failed` or `infrastructure_error` → `failed`
- otherwise any `inconclusive` → `inconclusive`
- otherwise any `passed` → `passed`
- otherwise → `not_executed`

There is no score, grade or percentage. A project with a compilation failure
cannot look healthy because nine other checks passed. `apex verify` and
`apex report` exit 1 for both `failed` and `inconclusive`.

## Checks in 0.1

| Check | Executes project code? | Establishes | Does not establish |
| --- | --- | --- | --- |
| `swift.syntax` | No. Reads sources only | Every discovered Swift file is grammatical, per the installed frontend | Type correctness, module resolution, that it compiles |
| `swiftpm.manifest` | Yes — needs `--allow-manifest` | The declared target, platform and dependency names | That any target builds |
| `swiftpm.build` | Yes — needs `--allow-build` | Targets reachable on this host compile and link | Anything about Apple-only targets or other configurations |
| `swiftpm.test` | Yes — needs `--allow-test` | A known number of tests executed, and how many failed | Coverage, correctness of untested code |
| `apple.sdk` | No | Whether Apple-platform verification is possible here | Anything about the project |

`swift.syntax` needs no authorization because reading a file into a parser does
not run the project's code. Everything that does run project code is refused by
default.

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

## Determinism

Two runs over an unchanged tree produce the same inventory and the same JSON
bytes: inventories are sorted, JSON keys are sorted and dates are ISO-8601.
Timestamps, durations and the run id necessarily differ between runs.

## Limitations recorded by every check

Each check states what a reader must not conclude from it. They are in the JSON
report, in the Markdown report, and in terminal output under `--verbose`. They
are part of the result, not a footnote: a check whose limitations are unread is
a check whose outcome is likely to be overstated.
