---
name: apex-verification
description: Discover and verify a Swift or Apple-platform project with the APEX CLI, then report only what was actually established. Use when asked to verify, audit, inspect or establish a baseline for a Swift package or Xcode project; when asked whether a project builds, parses or passes its tests; when a build or test result needs to be trusted rather than assumed; or when a previous claim about a Swift project's health needs checking. Also use before and after changing a Swift project, to establish a baseline and prove the change did not regress it.
---

# APEX verification

Establish what is actually true about a Swift project, and report nothing more.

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

## Sequence

### 1. Inspect, which executes nothing

```sh
apex inspect <path> --json
```

Gives manifests, lockfiles and Swift sources split into production, test and
unclassified. Every classification is marked `inferred`: a file named
`FooTests.swift` is not proof of a registered test. Declared package targets are
absent here on purpose, because reading them means evaluating `Package.swift`,
which runs project code.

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

| Check | Executes project code? | Flag |
| --- | --- | --- |
| `swift.syntax` | No, reads sources | — |
| `swiftpm.manifest` | Yes | `--allow-manifest` |
| `swiftpm.build` | Yes | `--allow-build` |
| `swiftpm.test` | Yes | `--allow-test` |
| `apple.sdk` | No | — |

A manifest, a build plugin and a test can all run arbitrary code. Ask before
authorizing an unfamiliar project, and prefer a container. APEX's subprocess
runner is **not a sandbox**.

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
| `unsupported` | This host cannot run it. **No assurance** |
| `not_executed` | Not authorized. **No assurance** |
| `inconclusive` | It ran and supports no verdict. **No assurance** |
| `infrastructure_error` | APEX failed, not the project |

Exit codes: `0` nothing failed, `1` a failure or an inconclusive result, `2` bad
invocation or no evidence, `3` APEX could not do the work.

The overall status is the worst outcome, never an average. There is no score,
and you should not compute one.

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

**`outcome` and `exitCode` are different fields.** Quote the outcome.

## Reporting back

State these separately, and omit none of them:

1. What ran, with its real counts: files parsed, tests executed, tests failed.
2. The outcome of each check, using APEX's own word for it.
3. What did not run, and why: not authorized, unsupported here, nothing
   applicable.
4. What the evidence explicitly does not establish — read `limitations`.
5. The exact blocker for anything you could not verify.

Good: "43 of 43 Swift files parsed with Swift 6.1.3. The manifest evaluated and
declares 5 targets. The build and test checks were not authorized, so nothing is
known about whether it compiles or whether its tests pass. Apple SDK
verification is unsupported on this Linux host."

Bad: "The project verified successfully."

If asked for a single verdict, give the overall status and the one sentence that
justifies it. Do not invent a score, a grade or a percentage.
