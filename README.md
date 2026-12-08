# APEX

**Advanced Platform Engineering & Excellence** — a verification-first toolkit
for Swift and Kotlin projects.

APEX answers one question honestly: *what has actually been verified about this
project?*

- Apache-2.0 · version 0.1.0 · written in Swift 6.1 · runs on Linux and macOS
- Verifies **Swift** and **Kotlin/JVM**; inventories Android, Kotlin
  Multiplatform and mixed repositories
- No third-party dependencies · no network calls · no telemetry · no AI required
- Works **with** a coding agent too: a local, read-only MCP server plus ten
  skills, installed in one command, that cannot build, test or benchmark
  anything — [see below](#working-with-a-coding-agent)

> Status: the foundation. The CLI works, the Swift verification is real and
> executed, and the limits are documented. The Kotlin adapter is implemented and
> unit-tested, and **its toolchain-dependent checks have never executed on this
> machine**, because no `kotlinc` and no Gradle is installed anywhere here, and
> the Swift container APEX runs in has no JVM either. Apple
> platform, Android and Kotlin Multiplatform *verification* is not implemented
> at all. See [Verification limitations](#verification-limitations).

## The problem

This is a real package. Its test target declares no tests at all:

<!-- apex:example zero-test-detection.txt -->
```text
$ swift test
<swiftpm build progress normalized away; the build succeeded>
Test Suite 'All tests' started at <timestamp>
Test Suite 'debug.xctest' started at <timestamp>
Test Suite 'debug.xctest' passed at <timestamp>
	 Executed 0 tests, with 0 failures (0 unexpected) in <duration>
Test Suite 'All tests' passed at <timestamp>
	 Executed 0 tests, with 0 failures (0 unexpected) in <duration>
◇ Test run started.
↳ Testing Library Version: 6.1.3 (1d1f7e489c9c606)
↳ Target Platform: x86_64-unknown-linux-gnu
✔ Test run with 0 tests passed after <duration>.

$ echo $?
0
$ /workspace/.build/debug/apex verify /tmp/<temporary>/ZeroTestsPackage --checks swiftpm.test --allow-test --no-save
No .apex/config.json found; using defaults for the ecosystems discovered: swift.syntax. Run 'apex init' to record them.
Running 1 check: swiftpm.test
Scope: swiftpm:.

APEX 0.1.0 — verification report
Project:  ZeroTestsPackage (<project>)
Host:     Linux x86_64
Run:      <run-id> at <timestamp>
Status:   INCONCLUSIVE

Project inventory
  kinds:              swift_package
  components:         1
    swiftpm:.                          swift_package (swift, 2 sources)
  production sources: 1
  test sources:       1  (files, not tests)
  unclassified:       0
  manifests:          1

Environment capabilities
  missing                  android.build-tools
  missing                  android.cmdline-tools
  missing                  android.platforms
  missing                  android.sdk
  unsupported_on_platform  apple.sdk
  unsupported_on_platform  cocoapods
  missing                  docker
  not_checked              docker.image
  available                git — git version 2.43.0
  missing                  gradle
  not_applicable           gradle.wrapper
  missing                  java
  missing                  javac
  missing                  jdk
  missing                  kotlin.native
  missing                  kotlinc
  available                swift — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftc — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftpm — Swift Package Manager - Swift 6.1.3
  unsupported_on_platform  xcode
  unsupported_on_platform  xcodebuild

Checks
  INCONCLUSIVE  swiftpm.test [swiftpm:.] — Swift package tests
      'swift test' exited 0 but executed zero tests across SwiftTesting and XCTest.
      tests: 0 executed, 0 failed
             SwiftTesting: 0 executed (test-run summary)
             XCTest: 0 executed (all-tests summary)
             1 test source file discovered (files, not tests)

Recommendations
  - The test run produced no usable verdict. Read the diagnostics above before treating this suite as green.

2 recorded limitations are hidden; run with --verbose or read the JSON report.

$ echo $?
1
```
<!-- /apex:example -->

`swift test` exited **0**. Nothing was verified. Every tool that reads an exit
code called that a passing test suite. APEX does not:

```text
  INCONCLUSIVE  swiftpm.test [swiftpm:.] — Swift package tests
      'swift test' exited 0 but executed zero tests across SwiftTesting and XCTest.
```

It exits **1**, records `inconclusive`, and keeps `exitCode: 0` in the evidence,
because the tool really did succeed. Tool success and verification success are
different facts, and APEX never conflates them.

Gradle has its own version of the same trap, and it is worse, because
`BUILD SUCCESSFUL` is printed after doing nothing at all when every task is
`UP-TO-DATE`. APEX reads Kotlin test counts from the JUnit XML the build wrote,
ignores a report older than the run that supposedly produced it, and reports
`inconclusive` rather than inventing a number.

That is the whole idea, applied consistently:

| Claim people make | What APEX records |
| --- | --- |
| "It builds" | Syntax parsed, or type-checked, or compiled and linked — three different levels |
| "Tests pass" | *N* tests executed, *M* failed. If *N* is 0 or unknown: `inconclusive` |
| "CI is green" | Which checks ran, which were skipped, which were never authorized |
| "It works on iOS" | `unsupported` on a Linux host, with the exact blocker named |
| "The Kotlin suite is green" | Which Gradle tasks executed, and which reported `UP-TO-DATE` and did nothing |
| "92% healthy" | APEX publishes no score. The status is the worst outcome recorded |

## What APEX is not

- Not a UI framework, a linter or a SwiftLint clone.
- Not a security scanner, and not an application-security certifier.
- Not a wrapper around an LLM. It needs no API key and makes no network calls.
- Not a replacement for Xcode, Gradle or Instruments.
- Not a sandbox. Authorized project code runs with your privileges.
- Not a native build, signing or device tool. It starts no simulator, touches
  no device, and executes no Apple or Android code.
- Not a model runtime. It parses no model format, loads no model and reports no
  accuracy.
- Not an agent harness. It starts no agent, calls no model, holds no provider
  credential, and its MCP server cannot build, test or run anything.
- Not a restraint on your coding agent. The agent's own shell and write tools
  are outside APEX entirely, under the client's permission system.

## Install from source

Requires Swift 6.1+. There are no dependencies to fetch, so the build works
offline.

```sh
git clone <repository-url> apex
cd apex
swift build -c release
.build/release/apex --version
```

Put it on your `PATH`:

```sh
install -m 0755 .build/release/apex ~/.local/bin/apex
```

No Swift toolchain on the host? Use the pinned container. It mounts only the
repository, with no network, no credentials, no SSH agent and no Docker socket:

```sh
./scripts/swift-docker.sh swift build
./scripts/swift-docker.sh .build/debug/apex --help
```

A binary built in the container needs that container's Swift runtime, so on such
a host run APEX inside it too. See
[Documentation/development/building.md](Documentation/development/building.md).

**Verifying a Kotlin project should not require a Swift toolchain, and will not.**
It does today, because the only way to get APEX is to build it. The mechanism
that fixes this is Swift's Static Linux SDK, which produces a statically linked
binary with no Swift runtime dependency; it is specified in
[ADR 0011](Documentation/decisions/0011-distribution-without-a-swift-toolchain.md)
and not yet done, because installing the SDK needs a download this project has
not made. Until then, a Kotlin developer needs either the container or a Swift
toolchain, and that is a real limitation rather than a plan.

Homebrew, package-registry and binary releases do not exist and will not be
created before the project is published.

## Quick start

```sh
apex doctor                 # what can this machine actually verify?
apex init ./MyProject       # write .apex/config.json (idempotent)
apex inspect ./MyProject    # read-only inventory; executes nothing
apex verify ./MyProject     # run the configured checks, persist the evidence
apex report ./MyProject     # render that evidence; runs no verification
apex diff --baseline old.json --current new.json   # what changed between runs
```

Nothing that executes your project's code runs without being asked:

```sh
apex verify ./MyPackage --checks all --allow-manifest --allow-build --allow-test
```

`apex init` records the checks that do not execute project code, for the
ecosystems it discovered: `swift.syntax` for a Swift package,
`kotlin.gradle.wrapper` and `kotlin.compile` for a Kotlin one, both sets for a
mixed repository, and none at all where it recognised nothing. To see every
check and its real outcome, including the ones that run a build, pass
`--checks all` or list them in `.apex/config.json`.

In a repository with more than one application, name the one you mean:

```sh
apex verify . --component gradle:android/app   # one component
apex verify . --ecosystem kotlin               # every Kotlin component
apex verify . --all-components                 # all of them
```

With several components and no selection, APEX refuses and lists them rather
than guessing which application you meant.

## Commands

| Command | Does | Executes project code? |
| --- | --- | --- |
| `apex init` | Writes `.apex/config.json`. Idempotent, never silently overwrites | No |
| `apex doctor` | Resolves each tool and runs its version command. `--require <ids>` fails when one is missing | No |
| `apex inspect` | Inventories components, manifests, lockfiles, wrappers and sources | No |
| `apex verify` | Runs checks, persists a run record | Only when authorized |
| `apex report` | Renders stored evidence as terminal text, JSON or Markdown | No |
| `apex diff` | Compares two run records and names what changed | No |
| `apex audit` | Evaluates policy rules and reports findings | No |
| `apex rules` | Lists the rules, or explains one in full | No |
| `apex baseline` | Accepts the findings a project has today, or inspects what was accepted | No |
| `apex benchmark` | Declares, measures, compares and budgets performance | Only with `--allow-benchmark-execution` |
| `apex experience` | Validates, inspects and measures interaction evidence you provide | Never. It reads a trace and runs nothing |
| `apex design` | Inspects, resolves, audits, exports and compares a design system | Never. It reads documents and renders nothing |
| `apex ecosystem` | Lists the platform capability catalogue, detects what a project declares, and judges it against policy | Never. It reads files and builds nothing |
| `apex intelligence` | Validates the on-device models a project declares | Never. It loads no model and runs no inference |
| `apex certify` | Plans native verification, inspects an artifact, imports evidence, and gates a release against the project's own policy | Never. It extracts nothing and spawns nothing |
| `apex context` | Writes the engineering context document a coding agent reads | Never. It runs no build and no test |
| `apex checkpoint` | Records or reads a structured handoff for the next session | No |
| `apex mcp` | Serves APEX's evidence to a coding agent over stdio, read-only | Never. The module it is built from cannot spawn a process |
| `apex agent` | Installs, inspects or removes the Claude Code and Codex integration | No |

Exit codes, the same everywhere:

| Code | Meaning |
| --- | --- |
| `0` | The command completed and nothing it verified failed |
| `1` | A check failed, a test run was inconclusive, or a comparison found a regression |
| `2` | The invocation was wrong, there is no evidence yet, or two records cannot be compared |
| `3` | APEX could not do the work: missing toolchain, unreadable paths, an unmet `--require` |

## Checks

Swift:

| Check | Establishes | Needs |
| --- | --- | --- |
| `swift.syntax` | Every discovered Swift file is grammatical, per the installed compiler frontend | — |
| `swift.typecheck` | The files it could group into a compilation context type-check | — |
| `swiftpm.manifest` | The declared targets, platforms and dependencies | `--allow-manifest` |
| `swiftpm.build` | Targets reachable on this host compile and link | `--allow-build` |
| `swiftpm.test` | A known number of tests executed, and how many failed | `--allow-test` |
| `apple.sdk` | Whether Apple-platform verification is possible here | — |

Kotlin:

| Check | Establishes | Needs |
| --- | --- | --- |
| `kotlin.gradle.wrapper` | The wrapper declares an https distribution, and whether a checksum is declared | — |
| `kotlin.compile` | The Kotlin files it compiled parse and type-check | `kotlinc` |
| `kotlin.gradle.compile` | The named Gradle tasks executed and succeeded | `--allow-build`, Gradle, and the task names in the configuration |
| `kotlin.gradle.test` | A known number of Kotlin tests executed, and how many failed | `--allow-test`, Gradle, and the task names |

Reading a file into a compiler does not run your code, so the first group of
each table needs no authorization. A manifest, a build plugin, a Gradle script
and a test all do run your code, so each is refused by default — per project in
`.apex/config.json`, or per run with a flag.

The Gradle checks carry a second refusal. **APEX runs no task you did not
name**: `compileKotlin` is not assumed to exist, there is no default task list,
and no wildcard. Running the project's own `gradlew`, which downloads and
executes a distribution the project chose, needs its own separate opt-in
(`verification.kotlin.allowProjectWrapper`) because consenting to a build is
not consenting to that.

`apex --help verify` prints this list from the adapters the binary ships, so it
cannot drift from what `verify` will actually run.

## Outcomes

Only `passed` is a positive result. The other six exist so an absence of
evidence can never be read as assurance.

| Outcome | Meaning |
| --- | --- |
| `passed` | Ran, and the property holds |
| `failed` | Ran, and found a defect |
| `skipped` | Nothing applicable here. No Kotlin sources, so nothing to compile |
| `unsupported` | Applicable, and **could not be performed**. Kotlin sources, and no `kotlinc` |
| `not_executed` | Not authorized |
| `inconclusive` | Ran, but supports no verdict |
| `infrastructure_error` | APEX itself failed, or a negative control was accepted |

`skipped` and `unsupported` are deliberately different words. Rounding the
second into the first is how a missing toolchain becomes invisible.

A run's overall status is the **worst** outcome in it, not an average. There is
no score, grade or percentage, by decision:
[ADR 0007](Documentation/decisions/0007-no-overall-score.md). The status is
printed with its composition, because `PASSED` alone would hide how little ran:

```text
Status:   PASSED  (1 passed, 6 skipped, 1 unsupported, 2 not_executed; 9 established nothing)
```

## Policy rules

`apex verify` runs a project's own tools and reports what they did. `apex audit`
reads a project's files and reports what its policy forbids. Both refuse to
describe an analysis that did not run as a pass.

```sh
apex audit                                   # the policy in .apex/config.json
apex audit --category security                # one category
apex audit --format sarif --output apex.sarif # for a code-scanning lane
apex rules explain arch.forbidden-import      # what it reads and cannot see
```

Thirty rules over architecture, security, privacy, supply chain and
configuration. Each finding carries a severity, which is how much it would
matter, and an **evidence quality**, which is how it was established:
`structured` (parsed from XML or a property list), `lexical` (found in code,
with comments and strings accounted for), `derived` (computed from several
structured inputs) or `declared` (stated by the project's own configuration).
Nothing is ever reported as proven, and there are no invented confidence
numbers: instead every rule states what its findings do **not** establish, and
those limitations travel into the JSON, Markdown and SARIF output.

A rule that did not run is never a pass. Eight outcomes exist so that
`skipped`, `inconclusive` and `not_executed` cannot be rounded up to `passed`,
and a rule named in `sentinel.mandatoryRules` that is incomplete fails the gate
— which is what stops the most dangerous regression in any analysis tool, the
rule that quietly stopped running, from looking like a clean project.

Sentinel executes nothing. A rule is handed an inventory and a bounded file
reader, and the type it receives has no process runner and no way to get one.

Adopting a policy on a project that already has findings is
`apex baseline create`: the findings are accepted, so they stop failing the
gate, and they stay in every report marked as accepted, with the reason. A
baseline changes the gate, never the report.

See [Documentation/sentinel/](Documentation/sentinel/README.md) for the rule
catalogue, the adoption guide and the threat model.

## Performance

A third kind of evidence. `apex verify` runs a project's tools, `apex audit`
reads its files, and `apex benchmark` measures a command APEX starts itself.

```sh
apex benchmark list                                   # what is declared; executes nothing
apex benchmark run --allow-benchmark-execution        # measure, and save the evidence
apex benchmark compare                                # against the baseline you accepted
apex benchmark gate                                   # enforce the declared budgets
```

Measurement comes from `posix_spawn` plus a blocking `wait4`, so each iteration's
CPU time, peak resident set size, page faults, context switches and block I/O
are the kernel's numbers for that process, not a sampled guess and not a
difference of cumulative counters.

Three properties matter more than the measurements:

- **A benchmark definition does not authorize itself.** Without
  `--allow-benchmark-execution`, every selected benchmark is recorded as
  `not_executed` with the missing flag named. Nothing runs.
- **An absent metric is never a zero.** Eight provenance states exist so that
  `unsupported`, `unavailable`, `not_requested`, `invalid` and `withheld` are
  distinguishable from a measured value, and a budget with a missing required
  metric is **not satisfied**.
- **A lower median is not automatically an improvement.** A difference must
  clear both the declared tolerance and the measured spread; a run that measured
  fewer benchmarks than the baseline reports lost coverage and exits non-zero.

APEX ships **no budgets for your project**, and never writes one. A threshold
that did not come from a measurement on the machine that will enforce it is a
guess. This repository's own twenty-six budgets were derived from measured
runs, and every derivation is written down in
[measurements.md](Documentation/performance/measurements.md#how-the-budgets-were-derived).

A budget can also declare `"machineSpecific": true`, which says the threshold
is a fact about one machine rather than about the program, and
`apex benchmark gate --shared-only` then enforces only the rest. All
twenty-six of this repository's are machine-specific — they are wall-clock and
resident-set figures from one laptop — so `--shared-only` here refuses rather
than passing vacuously. The flag exists for a project that has a budget which
travels.

## Interaction, media and accessibility

A fourth kind of evidence, and the first APEX does not produce itself. Your
instrumentation writes a versioned trace; APEX reads it and holds it to
contracts you declare. **Your application links nothing of APEX's.**

```sh
apex experience contracts --invariants       # what can be declared, and what each needs
apex experience validate . --file traces/checkout.json
apex experience measure . --file traces/checkout.json   # an ordinary benchmark run
apex experience synthesize --output /tmp/t.json         # a reproducible trace to try it with
```

Twenty-seven invariants over the lifecycle — a gesture that commits after being
cancelled, an operation completing at a superseded generation, two holders of an
exclusive resource, a playback session started by a stale readiness callback —
plus eighteen derived interaction and media metrics and WCAG 2.2 contrast
arithmetic. Reliability adds thirteen invariants and seven metrics, networking
twenty-six and ten: sixty-six invariants and thirty-five metrics in all.

Four properties matter more than the invariants:

- **APEX recorded nothing.** Every import rewrites the effective provenance to
  `imported` and keeps the producer's claim. A trace establishes what it
  reports, and nothing about what it omits.
- **An emitted event is not proof of physical output.** A haptic event is a
  request the application recorded, a readiness callback is a callback, and
  neither is evidence that an actuator moved or a frame was displayed.
- **Every invariant is opt-in, and five outcomes are not a pass.** A scenario no
  contract claims, a contract that declares nothing, and an invariant the events
  cannot decide are all reported as such, and all exit non-zero. The dangerous
  failure is a green gate that is green because nothing was checked.
- **Nothing universal is shipped.** No haptic strength score, no spring
  constants, no touch-target minimum, and no rule that a frame over 16.67 ms was
  dropped — refresh rates vary, and Apple, Material and WCAG disagree on target
  size in units that do not convert.

One trace, verified. The command refuses without `--file` and names the command
that evaluates every declared trace; the second invocation reports a real
lifecycle violation, and the metrics it could not derive are `unavailable` with
the missing event named rather than zero.

<!-- apex:example experience-validate.txt -->
```text
$ /workspace/.build/debug/apex experience validate /workspace/Fixtures/InteractionProject
error: this command requires --file <path to an APEX interaction trace>. .apex/experience.json declares 5: `apex audit` evaluates all of them, and --file reports on one.

$ echo $?
2
$ /workspace/.build/debug/apex experience validate /workspace/Fixtures/InteractionProject --file /workspace/Fixtures/InteractionProject/traces/playback-stale-readiness.json --metrics
apex 0.1.0 — interaction trace verification
Trace:      playback-stale-001 (schema 1)
Producer:   example-ios-instrumentation 1.0.0
Document:   <project>/traces/playback-stale-readiness.json (2809 bytes)
Digest:     fnv1a:2db4e9e1de03e212
Provenance: imported — the producer declared 'recorded'
Contracts:  .apex/experience.json

1 scenario run(s), 6 event(s): 1 violations

VIOLATIONS  player.stale-readiness — A superseded readiness callback starts playback
    3 violation(s) of contract 'playback' across 4 evaluated invariant(s)
    events 6 · clocks monotonic · contract playback
    evaluated: evidence.provenance-insufficient, evidence.required-metric-missing, playback.exclusive-overlap, playback.stale-readiness
    ✗ critical playback.stale-readiness [playback-1]
      a readiness callback at generation 1 started playback after generation 2 had been requested
      events: player.stale-readiness-e3, player.stale-readiness-e4
    ✗ high evidence.required-metric-missing [media.rebuffering.ratio]
      required measurement 'media.rebuffering.ratio' is not available: the scenario records 2 playback sessions; buffering and a session ratio are defined for one session at a time and are not summed across sessions
    ✗ high playback.exclusive-overlap [playback-2]
      playback started for 'playback-2' while 'playback-1' had started and neither completed nor been replaced
      events: player.stale-readiness-e4, player.stale-readiness-e6
    missing required measurement(s): media.rebuffering.ratio

Limitations
  - A fixture. These events describe no real session.
  - This trace establishes what it reports. APEX read a document: it did not record these events, did not run the application, and cannot tell whether the producer recorded everything that happened or recorded it truthfully.
  - The producer declared provenance 'recorded'. APEX read the document rather than recording it, so the effective provenance is 'imported' and the claim is kept as declaredProvenance.

$ echo $?
1
```
<!-- /apex:example -->

Every trace the fixture project declares, as policy. `CLEAN` on
`experience.evidence-incomplete` is the interesting half: it is the rule that
stops an audit being green because the evidence never arrived.

<!-- apex:example experience-audit.txt -->
```text
$ /workspace/.build/debug/apex audit /workspace/Fixtures/InteractionProject --no-baseline --verbose
apex 0.1.0 — policy audit
Project:  InteractionProject (<project>)
Run:      <run-id> at <timestamp>
Policy:   359f604bc5f8ec35
Status:   FAILED  (5 new findings, 1 rule clean, 6 incomplete)

Findings
  CRITICAL     2
  HIGH         1
  MEDIUM       1
  LOW          1

New findings
  CRITICAL  experience.lifecycle-violation  traces/account-owner-change.json
      ownership.owner-change-without-transfer: resource 'avatar-cache' is scoped to one account and moved from account:1c8f262020cc to account:0e4fa19167c4 with no resource.transferred between
      at: account.switch/avatar-cache
      evidence: events account.switch-e1, account.switch-e2
      basis: structured, policy violation
      fix: Read the violation's own detail and the events it names, then fix the lifecycle it describes. Where the behaviour is deliberate, say so in the contract: an operation that legitimately runs concurrently declares ownership 'concurrent', and a pipeline that delivers and discards a late result declares allowCompletionAfterCancellation.
      note: Established from events the application emitted into a trace APEX read. It is not evidence of what a framework, the operating system, a display or an actuator did.
      note: A trace establishes what it reports. APEX did not record it and cannot tell whether the producer recorded everything that happened.
      note: An invariant the events could not decide is reported as inconclusive by 'apex experience validate' and produces no finding here. Absence of a finding is therefore not a pass.
      note: Established from events the application emitted. It is evidence of what the application recorded, not of what the framework, the operating system or the hardware did.
      note: An event with no owner identifier is not evidence that the resource was shared: the invariant reports inconclusive for that resource rather than a violation.
      note: Identifiers are compared in memory and printed only as a stable token, so a report does not carry account identifiers.
      fingerprint: c1680084e2abb209
  CRITICAL  experience.lifecycle-violation  traces/sync-reliability.json
      reliability.duplicate-side-effect: 2 completions share one idempotency key, across operation(s) sync.upload.order-88, sync.upload.order-88-replay
      at: sync.upload/key:55536707c02c
      evidence: events u6, u7
      basis: structured, policy violation
      fix: Read the violation's own detail and the events it names, then fix the lifecycle it describes. Where the behaviour is deliberate, say so in the contract: an operation that legitimately runs concurrently declares ownership 'concurrent', and a pipeline that delivers and discards a late result declares allowCompletionAfterCancellation.
      note: Established from events the application emitted into a trace APEX read. It is not evidence of what a framework, the operating system, a display or an actuator did.
      note: A trace establishes what it reports. APEX did not record it and cannot tell whether the producer recorded everything that happened.
      note: An invariant the events could not decide is reported as inconclusive by 'apex experience validate' and produces no finding here. Absence of a finding is therefore not a pass.
      note: Established from events the application emitted. It is evidence of what the application recorded, not of what the framework, the operating system or the hardware did.
      note: Keys are compared, never printed: a producer that derives one from a payment reference would otherwise have put that reference in the report.
      fingerprint: 15529b8ec03da4dc
  HIGH  experience.lifecycle-violation  traces/sync-reliability.json
      persistence.interruption-unrecovered: record 'order-88' was interrupted and the scenario records no checkpoint.restored and no later commit of it
      at: sync.upload/order-88
      evidence: events p2
      basis: structured, policy violation
      fix: Read the violation's own detail and the events it names, then fix the lifecycle it describes. Where the behaviour is deliberate, say so in the contract: an operation that legitimately runs concurrently declares ownership 'concurrent', and a pipeline that delivers and discards a late result declares allowCompletionAfterCancellation.
      note: Established from events the application emitted into a trace APEX read. It is not evidence of what a framework, the operating system, a display or an actuator did.
      note: A trace establishes what it reports. APEX did not record it and cannot tell whether the producer recorded everything that happened.
      note: An invariant the events could not decide is reported as inconclusive by 'apex experience validate' and produces no finding here. Absence of a finding is therefore not a pass.
      note: Established from events the application emitted. It is evidence of what the application recorded, not of what the framework, the operating system or the hardware did.
      fingerprint: 45d3cb91853c0554
  MEDIUM  experience.lifecycle-violation  traces/sync-reliability.json
      reliability.backoff-below-minimum: operation 'sync.upload.order-88' was retried 300000000 ns after the failure before it, below the 500000000 ns the contract declares
      at: sync.upload/sync.upload.order-88
      evidence: events u4, u5
      basis: structured, policy violation
      fix: Read the violation's own detail and the events it names, then fix the lifecycle it describes. Where the behaviour is deliberate, say so in the contract: an operation that legitimately runs concurrently declares ownership 'concurrent', and a pipeline that delivers and discards a late result declares allowCompletionAfterCancellation.
      note: Established from events the application emitted into a trace APEX read. It is not evidence of what a framework, the operating system, a display or an actuator did.
      note: A trace establishes what it reports. APEX did not record it and cannot tell whether the producer recorded everything that happened.
      note: An invariant the events could not decide is reported as inconclusive by 'apex experience validate' and produces no finding here. Absence of a finding is therefore not a pass.
      note: Established from events the application emitted. It is evidence of what the application recorded, not of what the framework, the operating system or the hardware did.
      note: Evaluated against the retry policy the owner declared, over the attempts the producer recorded. It does not read the retry code, so it establishes that the recorded attempts are consistent with the policy, never that the code implements it.
      fingerprint: ff521a79c709e6ce
  LOW  experience.lifecycle-violation  traces/sync-reliability.json
      reliability.backoff-decreasing: operation 'sync.upload.order-88' waited 300000000 ns before one retry and 2000000000 ns before the one before it, a drop of 1700000000 ns against a declared jitter tolerance of 200000000 ns
      at: sync.upload/sync.upload.order-88
      evidence: events u3, u5
      basis: structured, policy violation
      fix: Read the violation's own detail and the events it names, then fix the lifecycle it describes. Where the behaviour is deliberate, say so in the contract: an operation that legitimately runs concurrently declares ownership 'concurrent', and a pipeline that delivers and discards a late result declares allowCompletionAfterCancellation.
      note: Established from events the application emitted into a trace APEX read. It is not evidence of what a framework, the operating system, a display or an actuator did.
      note: A trace establishes what it reports. APEX did not record it and cannot tell whether the producer recorded everything that happened.
      note: An invariant the events could not decide is reported as inconclusive by 'apex experience validate' and produces no finding here. Absence of a finding is therefore not a pass.
      note: Established from events the application emitted. It is evidence of what the application recorded, not of what the framework, the operating system or the hardware did.
      note: Measured between two events on one clock domain. Retries spanning two clocks are reported as inconclusive, because nothing establishes an ordering between two clocks.
      fingerprint: 793aaee3d89a2739

Rules
  N/A           android.cleartext-traffic
      No components are in scope.
  N/A           android.debuggable-manifest
      No components are in scope.
  N/A           android.network-security-cleartext
      No components are in scope.
  N/A           apple.ats-arbitrary-loads
      No components are in scope.
  SKIP          arch.forbidden-import
      No architecture declared: set sentinel.architecture.layers to enable this rule.
  SKIP          arch.layer-cycle
      No architecture declared: set sentinel.architecture.layers to enable this rule.
  N/A           design.brand-token
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.component-contract
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.contrast-violation
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.flow-contract
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.icon-reference
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.incompatible-unit
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.layout-policy
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.missing-evidence
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.motion-policy
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.touch-target
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.typography-contract
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  N/A           design.unresolved-token
      .apex/design.json does not exist, so this project declares no design system. Nothing was examined.
  SKIP          ecosystem.prohibited-capability-present
      Not enabled: the project declares no .apex/capabilities.json, so no capability is prohibited.
  SKIP          ecosystem.required-capability-missing
      Not enabled: the project declares no .apex/capabilities.json, so no capability requirement exists to evaluate.
  CLEAN         experience.evidence-incomplete
      5 declared trace(s) are present, parse, carry no structural defect and are claimed by a contract
      inspected 6 files
  FINDINGS      experience.lifecycle-violation
      5 lifecycle violation(s) across 5 trace(s)
  SKIP          intelligence.model-metadata-invalid
      Not enabled: the project declares no .apex/intelligence.json, so no model is declared.
  N/A           policy.expired-suppression
      No suppressions are declared.
  SKIP          policy.missing-verification
      Not enabled: list check ids in sentinel.requiredVerificationChecks.
  N/A           supply.credential-in-url
      No components are in scope.
  N/A           supply.gradle-wrapper-checksum
      No components are in scope.
  N/A           supply.insecure-distribution
      No components are in scope.
  N/A           supply.insecure-repository
      No components are in scope.
  N/A           supply.missing-lockfile
      No components are in scope.

Incomplete analysis
  These rules did not establish that their defect is absent.
  SKIP          arch.forbidden-import — No architecture declared: set sentinel.architecture.layers to enable this rule.
  SKIP          arch.layer-cycle — No architecture declared: set sentinel.architecture.layers to enable this rule.
  SKIP          ecosystem.prohibited-capability-present — Not enabled: the project declares no .apex/capabilities.json, so no capability is prohibited.
  SKIP          ecosystem.required-capability-missing — Not enabled: the project declares no .apex/capabilities.json, so no capability requirement exists to evaluate.
  SKIP          intelligence.model-metadata-invalid — Not enabled: the project declares no .apex/intelligence.json, so no model is declared.
  SKIP          policy.missing-verification — Not enabled: list check ids in sentinel.requiredVerificationChecks.

Why this audit did not pass
  - 4 new findings at or above the 'medium' threshold

Cost
  30 rule evaluations over 0 source files in scope
  read 6 files, 36465 bytes, in <duration>

$ echo $?
1
```
<!-- /apex:example -->

`--redact` strips every owner identifier before verification, so every
ownership verdict becomes inconclusive and the report says so. You cannot both
remove the owners and verify ownership.

<!-- apex:example experience-redaction.txt -->
```text
$ /workspace/.build/debug/apex experience validate /workspace/Fixtures/InteractionProject --file /workspace/Fixtures/InteractionProject/traces/account-owner-change.json
apex 0.1.0 — interaction trace verification
Trace:      account-owner-001 (schema 1)
Producer:   example-ios-instrumentation 1.0.0
Document:   <project>/traces/account-owner-change.json (1899 bytes)
Digest:     fnv1a:04ebdab48360ce32
Provenance: imported — the producer declared 'recorded'
Contracts:  .apex/experience.json

1 scenario run(s), 2 event(s): 1 violations

VIOLATIONS  account.switch — A cached resource is released under a different account
    1 violation(s) of contract 'accounts' across 2 evaluated invariant(s)
    events 2 · clocks monotonic · contract accounts
    evaluated: evidence.provenance-insufficient, ownership.owner-change-without-transfer
    ✗ critical ownership.owner-change-without-transfer [avatar-cache]
      resource 'avatar-cache' is scoped to one account and moved from account:1c8f262020cc to account:0e4fa19167c4 with no resource.transferred between
      events: account.switch-e1, account.switch-e2

Limitations
  - A fixture. These events describe no real session.
  - This trace establishes what it reports. APEX read a document: it did not record these events, did not run the application, and cannot tell whether the producer recorded everything that happened or recorded it truthfully.
  - The producer declared provenance 'recorded'. APEX read the document rather than recording it, so the effective provenance is 'imported' and the claim is kept as declaredProvenance.

$ echo $?
1
$ /workspace/.build/debug/apex experience validate /workspace/Fixtures/InteractionProject --file /workspace/Fixtures/InteractionProject/traces/account-owner-change.json --redact
apex 0.1.0 — interaction trace verification
Trace:      account-owner-001 (schema 1)
Producer:   example-ios-instrumentation 1.0.0
Document:   <project>/traces/account-owner-change.json (1899 bytes)
Digest:     fnv1a:04ebdab48360ce32
Provenance: imported — the producer declared 'recorded'
Contracts:  .apex/experience.json

1 scenario run(s), 2 event(s): 1 inconclusive

INCONCLUSIVE  account.switch — A cached resource is released under a different account
    1 declared invariant(s) could not be decided from these events; 2 were evaluated
    events 2 · clocks monotonic · contract accounts
    evaluated: evidence.provenance-insufficient, ownership.owner-change-without-transfer
    ? ownership.owner-change-without-transfer [avatar-cache]
      2 of 2 owner-bearing event(s) carry no owner identifier. An absent identifier is not evidence that the resource was shared

Limitations
  - A fixture. These events describe no real session.
  - Owner identifiers were removed from this trace. Ownership invariants cannot be evaluated against it: two events with no identifier are not evidence of one owner.
  - --redact removed every owner identifier before this trace was verified, so every ownership invariant reports inconclusive rather than a verdict.
  - This trace establishes what it reports. APEX read a document: it did not record these events, did not run the application, and cannot tell whether the producer recorded everything that happened or recorded it truthfully.
  - The producer declared provenance 'recorded'. APEX read the document rather than recording it, so the effective provenance is 'imported' and the claim is kept as declaredProvenance.

$ echo $?
1
```
<!-- /apex:example -->

See [Documentation/experience/](Documentation/experience/README.md), and
[limitations.md](Documentation/experience/limitations.md) for every boundary on
one page.

Nothing in APEX measures an iOS, macOS or Android application, a device, a
frame, a battery or a thermal state. Those integrations are designed and written
down in [apple.md](Documentation/performance/apple.md) and
[android.md](Documentation/performance/android.md), and none of them has
executed here.

## Design systems

Design tokens, declared contracts and the evidence around them. **APEX renders
nothing**: no screen, no image, no simulator, no device, no assistive
technology, so every verdict here is arithmetic over declarations in files.

```sh
apex design inspect .                        # what is declared, and what resolved
apex design tokens resolve . --theme dark    # follow every alias, in a theme
apex design audit .                          # twelve checks
apex design contrast --foreground "#767C87" --background "#FFFFFF"
apex design export . --target swift --preview
apex design compare . --baseline evidence/before.json --candidate evidence/after.json
```

A DTCG 2025.10 subset — ten token types, aliases, themes, composites —
resolved deterministically with cycle detection and a provenance for every
value. Twelve checks over typography, colour, units, spacing, touch targets,
icons, component states, flow graphs, motion and screenshot records. Five
export targets, of which one has ever been compiled. The same twelve checks run
inside `apex audit` as Sentinel rules.

Five properties matter more than the checks:

- **There is no score.** No total, no grade, no percentage, nothing to
  optimise. A design system that passes every check can still be hard to use,
  and the audit says so every time it runs
  ([ADR 0017](Documentation/decisions/0017-design-module-architecture.md)).
- **Nothing defaults.** A token APEX could not resolve has no value: not black,
  not white, not zero. The resolution reports `partial` and names each failure.
- **No unit converts.** `pt`, `dp`, `sp`, `px` and `rem` are comparable only
  with themselves. A token in a unit the export target's platform does not have
  is excluded with its reason, never converted.
- **Every contract is opt-in.** APEX pairs no colours, chooses no grid, ships no
  type scale, requires no component state and endorses no animation duration. A
  project that declares nothing gets `not_applicable`, which is not a pass.
- **A pixel difference is not a regression.** Screenshot comparison is capture
  metadata plus the SHA-256 of the bytes; no image is decoded, `--pixel` reports
  `pixel_comparison_unsupported`, and a difference does not fail the command
  ([ADR 0018](Documentation/decisions/0018-visual-comparison-boundary.md)).

A clean system, audited. The two observations are the interesting part: an
off-grid spacing token and a Dynamic Type claim that a point value cannot
establish are notes about declared policy, not defects, and they never fail
anything.

<!-- apex:example design-audit.txt -->
```text
$ /workspace/.build/debug/apex design audit /workspace/Fixtures/DesignSystemProject
apex 0.1.0 — design audit
System:   Ledger 0.4.0 (example.ledger)
Tokens:   61 of 61 resolved — COMPLETE
          theme dark: 61 of 61 — COMPLETE

PASSED  design.tokens.resolution — Token resolution
    61 of 61 tokens resolved, 16 through an alias
PASSED  design.brand.protected-tokens — Protected brand tokens
    2 protected tokens checked across 1 theme
PASSED  design.color.contrast — Declared colour-pair contrast
    4 declared pairs evaluated from 4 declarations
PASSED  design.typography.contracts — Typography contracts
    2 typography contracts evaluated
    - observation informational [body-copy]
      Dynamic Type cannot be established from a point value: on Apple platforms scaling is a property of the text style the view uses
PASSED  design.units.platform — Platform unit compatibility
    6 dimensions checked against the platform their contract declares
PASSED  design.layout.rhythm — Spacing rhythm
    8 spacing and inset tokens checked
    - observation low [space.optical-nudge]
      is not a whole multiple of the declared 4pt step
      6pt is 1.5 steps
PASSED  design.layout.touch-targets — Declared touch targets
    1 touch target evaluated from 1 declaration
PASSED  design.icons.registry — Icon registry and references
    2 icons declared, 1 referenced by components
PASSED  design.components.states — Required component states
    2 components, 5 required states checked
PASSED  design.flows.graph — Declared flow graphs
    1 flow checked for missing references, unreachable destinations and the recovery paths they require
PASSED  design.motion.policy — Declared motion policy
    2 motion declarations evaluated against their own nominal limits
PASSED  design.evidence.visual — Visual evidence records
    3 captures across 1 record validated for internal consistency

0 defect(s), 2 observation(s), 0 check(s) that established nothing.

- Every verdict is about what .apex/design.json and the token documents declare. APEX rendered no screen, opened no image, ran no simulator and ran no assistive technology.
- A design system that passes every check here can still be hard to use: composition, hierarchy, density, iconographic consistency and perceived responsiveness are judgements, and Documentation/design/visual-review.md is the workflow for them.
- Absence of an observation is never a pass for a check reported not_applicable, skipped or not_executed.

$ echo $?
0
```
<!-- /apex:example -->

The same twelve checks over a fixture written to fail them. Every defect names
its subject and the arithmetic behind it, and one check establishes nothing at
all rather than passing.

<!-- apex:example design-audit-broken.txt -->
```text
$ /workspace/.build/debug/apex design audit /workspace/Fixtures/BrokenDesignSystem
not read: evidence/never-captured.json is not a screenshot evidence record APEX could read
apex 0.1.0 — design audit
System:   Broken 0.0.1 (example.broken)
Tokens:   4 of 13 resolved — PARTIAL

FINDINGS  design.tokens.resolution — Token resolution
    13 tokens did not resolve
    x defect high [bad.name]
      invalid-name: the name 'bad.name' contains '.', which DTCG reserves. Nothing under it was parsed.
    x defect high [cycle.a]
      reference-cycle: reference cycle: cycle.a -> cycle.b -> cycle.c -> cycle.a. No value was produced for any token on it.
    x defect high [cycle.b]
      unknown-alias: references '{cycle.c}', which did not itself resolve. No value was substituted.
    x defect high [cycle.c]
      unknown-alias: references '{cycle.a}', which did not itself resolve. No value was substituted.
    x defect high [dangling.missing]
      unknown-alias: references '{ok.nothing-here}', which no token document declares. No value was substituted.
    x defect high [mismatch.wrong]
      type-mismatch: is duration but references '{cycle.a}', which is dimension. DTCG requires an alias to resolve to the same type and APEX does not coerce.
    x defect high [no-type.orphan]
      undeclared-type: no $type on this token or any group above it. APEX does not infer a type from the value's shape.
    x defect high [space.bad-unit]
      invalid-unit: 'em' is not a unit this build accepts. Supported: px, rem, pt, dp, sp.
    x defect high [space.bare]
      invalid-unit: a dimension must be written as {"value": n, "unit": u}. A bare number has no unit and APEX will not choose one.
    x defect high [type.incomplete]
      invalid-value: a typography token needs every slot DTCG defines; missing: fontWeight, letterSpacing, lineHeight
    x defect high [unknown]
      unknown-type: 'vibe' is not a DTCG token type. Supported: border, color, cubicBezier, dimension, duration, fontFamily, fontWeight, number, shadow, typography
    x defect high [unsupported]
      unsupported-type: 'gradient' is a DTCG type this build does not implement. Nothing under this group was parsed; it is reported rather than skipped.
    x defect high [wide.p3]
      unsupported-color-space: colorSpace 'display-p3' is not sRGB. APEX computes luminance and contrast in sRGB only and will not convert from another space: the conversion needs a white point and transfer function the document does not state.
FINDINGS  design.brand.protected-tokens — Protected brand tokens
    2 protected tokens checked across 0 themes
    x defect high [ok.gone]
      declared a protected brand token but it does not resolve in the base theme
FINDINGS  design.color.contrast — Declared colour-pair contrast
    1 declared pair evaluated from 3 declarations
    x defect high [missing-token]
      foreground token 'ok.absent' is not a resolved colour token
    x defect medium [unknown-theme@midnight]
      names theme 'midnight', which the design system does not declare
    x defect high [faint-on-white]
      contrast 1.59:1 is below the 4.5:1 requirement
      ratio 1.59493 against 4.5 (WCAG 2.2 SC 1.4.3 Contrast (Minimum), level AA)
FINDINGS  design.typography.contracts — Typography contracts
    2 typography contracts evaluated
    x defect high [body]
      names token 'type.incomplete', which does not resolve
    x defect high [not-typography]
      names token 'ok.white', which is color, not typography
FINDINGS  design.units.platform — Platform unit compatibility
    2 dimensions checked against the platform their contract declares
    x defect high [wrong-unit/space.android]
      is dp but apple_hig is written in ios_points
      16dp
FINDINGS  design.layout.rhythm — Spacing rhythm
    3 spacing and inset tokens checked
    x defect high [space.android]
      is in dp but the rhythm's step is in pt, so the two cannot be compared
      16dp against a 8pt step
    - observation low [space.six]
      is not a whole multiple of the declared 8pt step
      6pt is 0.75 steps
    x defect high [space.edge-not-declared]
      is declared a required inset token but does not resolve
FINDINGS  design.layout.touch-targets — Declared touch targets
    2 1 check(s) established nothing. None of them is a pass.
touch targets evaluated from 2 declarations
    x defect high [too-small]
      6.0x6.0 ios_points has a 6.0 ios_points side, below the 44.0 ios_points minimum
      6 against 44 (Apple Human Interface Guidelines, 44x44 pt minimum hit target)
    - observation low [wrong-unit]
      the size is declared in android_dp and Apple Human Interface Guidelines, 44x44 pt minimum hit target is written in ios_points. APEX does not convert between platform logical units or to a physical length
FINDINGS  design.icons.registry — Icon registry and references
    1 icon declared, 1 referenced by components
    x defect high [button/default]
      shows icon 'not-registered', which the registry does not declare
    x defect medium [icon.x]
      declares no accessibility label. An icon that carries meaning needs one; a decorative icon should be declared with an empty label rather than none.
    - observation low [icon.x]
      no Apple symbol name is declared for this icon
    x defect high [icon.x]
      names token 'space.gone', which does not resolve
FINDINGS  design.components.states — Required component states
    1 component, 3 required states checked
    x defect high [button]
      requires the 'pressed' state but declares no tokens for it
    x defect high [button]
      requires the 'disabled' state but declares no tokens for it
    x defect high [button/default/label]
      names token 'ok.not-a-token', which does not resolve
    x defect medium [button/default]
      names motion token 'ok.white', which is color, not duration
    - observation informational [button]
      declares 3 required states but names no state owner
FINDINGS  design.flows.graph — Declared flow graphs
    1 flow checked for missing references, unreachable destinations and the recovery paths they require
    x defect high [checkout/ghost]
      is an entry point that names no declared destination
    x defect high [checkout/start]
      transitions to 'nowhere', which the flow does not declare
    x defect medium [checkout/orphan]
      is declared but cannot be reached from any entry point
    x defect high [checkout]
      requires a destination of kind 'failure' and declares none
    x defect high [checkout]
      requires a destination of kind 'offline' and declares none
FINDINGS  design.motion.policy — Declared motion policy
    2 motion declarations evaluated against their own nominal limits
    x defect high [press]
      names 'ok.white', which is color, not duration
    x defect high [sheet]
      names 'space.six', which is dimension, not duration
NOT EXECUTED  design.evidence.visual — Visual evidence records
    1 evidence records are declared and none was loaded

37 defect(s), 4 observation(s), 1 check(s) that established nothing.
Established nothing: design.evidence.visual (not executed)

- Every verdict is about what .apex/design.json and the token documents declare. APEX rendered no screen, opened no image, ran no simulator and ran no assistive technology.
- A design system that passes every check here can still be hard to use: composition, hierarchy, density, iconographic consistency and perceived responsiveness are judgements, and Documentation/design/visual-review.md is the workflow for them.
- Absence of an observation is never a pass for a check reported not_applicable, skipped or not_executed.

$ echo $?
1
```
<!-- /apex:example -->

Native constants are previewed rather than written, and the Kotlin target
excludes every `pt` token with its reason instead of converting it:
[design-export.txt](Examples/design-export.txt) has both targets in full.


The automated half ends there. For composition, hierarchy, density,
iconographic consistency and perceived responsiveness there are thirteen
questions and a structured record with a verdict per dimension and no number
anywhere: [visual-review.md](Documentation/design/visual-review.md).

See [Documentation/design/](Documentation/design/README.md), and
[limitations.md](Documentation/design/limitations.md) for every boundary on one
page. Six product-shape playbooks —
[social feed, short-form video, messaging, fitness, audio streaming and
productivity](Documentation/design/playbooks/README.md) — list the contracts
worth declaring for each shape; they are advisory and APEX ships none of their
values. Three of those shapes also have an engineering playbook in
[Documentation/playbooks/](Documentation/playbooks/README.md), which points back
here for the declarations rather than restating them.

## Native platform capabilities

What a project declares about its native integrations, and whether that matches
what the owner says the product requires. **APEX reads files**: it runs
nothing, builds nothing, signs nothing, starts no simulator and touches no
device.

```sh
apex ecosystem list                      # the 41 capabilities this build can detect
apex ecosystem list --platform android   # one platform
apex ecosystem inspect ./MyApp           # what the project declares; judges nothing
apex ecosystem validate ./MyApp          # .apex/capabilities.json as a gate
```

### "Does this project use HealthKit" is nine questions

A file may import the framework. A property list may declare the usage string.
An entitlements file may request the entitlement. The owner may have declared
the capability required. The build may or may not have resolved it; the signed
product may or may not carry it; the device may or may not support it; the user
may or may not have authorized it; and the code may or may not have ever run.

Three of those are reachable by reading files, and APEX reaches exactly those
three:

| Level | APEX |
| --- | --- |
| `source_declaration` — a framework named in source text | **yes** |
| `configuration_declaration` — a key in a property list, entitlements file, privacy manifest or Android manifest | **yes** |
| `declared_requirement` — the owner declared it in `.apex/capabilities.json` | **yes** |
| `build_configuration` — what the build system resolved | no |
| `effective_built_capability` — what the built product carries | no |
| `runtime_availability` — what the running process found | no |
| `user_authorization` — what the user granted | no |
| `native_execution_evidence` — that the integration ran | no |

Every level carries its own description of what it does *not* mean, because
levels exist to stop a reader rounding up. **A portable ecosystem PASS does not
establish native integration readiness**
([ADR 0019](Documentation/decisions/0019-ecosystem-module-architecture.md)).

### Forty-one capabilities, and no version figures

Twenty-one Apple and twenty Android, each with its purpose, the signals that
detect it, the entitlements or permissions it needs, its lifecycle and privacy
risks, the verification that needs a device, and what portable analysis cannot
establish.

**APEX states no minimum OS version, API level or SDK requirement for any
capability.** Those change with every platform release, APEX has no access to a
vendor's documentation at runtime, and a figure it had not read would be a guess
a reader would act on — a wrong minimum version is worse than none, because
none sends the reader to the vendor. Each descriptor carries the vendor's page
instead, and the descriptor type has no field for a version.

The Android catalogue is not the Apple one translated. WorkManager, Credential
Manager, Health Connect, Glance and AppSearch have no Apple equivalent, and API
level, target SDK, device availability and library version stay four separate
things.

### An explicit policy, with no default

```json
{
  "schemaVersion": 1,
  "declarations": [
    { "capability": "apple.user-notifications", "requirement": "required",
      "rationale": "A summary is delivered by notification.",
      "requireConfigurationEvidence": true },
    { "capability": "apple.widgetkit", "requirement": "optional",
      "rationale": "Planned, not shipped." },
    { "capability": "apple.core-location", "requirement": "prohibited",
      "rationale": "The product deliberately collects no location." }
  ]
}
```

A capability the owner has not declared is not judged. Of the nine outcomes,
five fail the gate, and the two worth knowing are the ones that establish
nothing: **`unknown_capability`**, where this build has no descriptor for the
id so it looked for nothing, and **`inconclusive`**, where a document in scope
could not be read so the capability's absence is not established. Both fail
rather than pass, because a gate that passes when it has learned nothing is not
a gate.

`requireConfigurationEvidence` is the other one. An `import HealthKit` says
somebody wrote the line; an entitlement and a usage string say the product is
configured for it. Only a declaration asking for the second gets it checked.

Every way a policy can fail, in one fixture written to fail them all:

<!-- apex:example ecosystem-validate-broken.txt -->
```text
$ /workspace/.build/debug/apex ecosystem validate /workspace/Fixtures/BrokenEcosystemProject
1 declaration(s) established nothing: an unknown capability id, or a scope APEX could not read in full. Those fail the gate rather than passing it.
Capability inventory — BrokenEcosystemFixture

  apple.core-location  [configuration_declaration, source_declaration]
      Resources/Info.plist — declares 'NSLocationWhenInUseUsageDescription' = <string>
      Sources/Features.swift:1 — imports 'CoreLocation'
  apple.storekit  [source_declaration]
      Sources/Features.swift:3 — imports 'StoreKit'
  apple.user-notifications  [source_declaration]
      Sources/Features.swift:4 — imports 'UserNotifications'

Policy — .apex/capabilities.json

  PROHIBITED      apple.core-location (prohibited)
      prohibited, and 2 observation(s) declare it at source_declaration, configuration_declaration
  UNKNOWN         apple.future-framework (required)
      this build of APEX has no descriptor for 'apple.future-framework', so it looked for nothing and established nothing. Run 'apex ecosystem list' for the catalogue it does ship
  NO EVIDENCE     apple.healthkit (required)
      required, and nothing in the 1 source file(s) and 1 configuration document(s) in scope declares it
  PROHIBITED      apple.storekit (prohibited)
      prohibited, and 1 observation(s) declare it at source_declaration
  SOURCE ONLY     apple.user-notifications (required)
      required with configuration evidence, and only a source declaration was found in 1 observation(s). A framework import is not a configured capability

0 satisfied, 5 failing, 1 that established nothing.

- This is a read of files in a repository. Nothing here establishes that a capability is in the built product, available on a device, authorized by a user, or that any native code ran. Those are five separate levels and APEX reaches none of them.

$ echo $?
1
```
<!-- /apex:example -->

See [Documentation/ecosystem/](Documentation/ecosystem/README.md), and
[limitations.md](Documentation/ecosystem/limitations.md) for every boundary on
one page. Seven integration playbooks —
[notifications, deep links, widgets, background sync, wearables, health and
on-device intelligence](Documentation/ecosystem/playbooks/README.md) — each
name the part that needs a device you are holding.

## On-device intelligence

The models a product runs on a device, declared in `.apex/intelligence.json`.

```sh
apex intelligence inspect --metrics      # the eight imported metrics
apex intelligence inspect ./MyApp        # the declared models; judges nothing
apex intelligence validate ./MyApp       # the gate
```

**APEX implements no model reader for any format.** Not Core ML, not ONNX, not
LiteRT. It validates the declared metadata, performs one real check on the
artifact — its byte count against the file on disk — validates a declared
SHA-256 for shape without ever recomputing it, and reports the artifact's
contents as unverified. No model is downloaded, loaded or run
([ADR 0020](Documentation/decisions/0020-intelligence-evidence-boundary.md)).

Eight metrics, all imported through `apex benchmark import` and all labelled
`external_tool` / `mobile_application`, so none can be compared with a
host-process measurement: model load latency, first inference, warm inference,
throughput, peak memory, storage size, initialization failures and fallback
activations.

**There is deliberately no accuracy, precision, recall or F1 metric**, and
quantization is never described as having preserved accuracy. Both need a
labelled dataset and a task-specific evaluation method, and APEX has neither.

Fourteen problem codes, of which eight are defects that fail the command and
six mean APEX could not check something — reported, never failing, and never a
pass either:

<!-- apex:example intelligence-validate-broken.txt -->
```text
$ /workspace/.build/debug/apex intelligence validate /workspace/Fixtures/BrokenEcosystemProject
3 declared detail(s) could not be checked. Those are not defects and they are not passes either.
On-device intelligence — BrokenEcosystemFixture (.apex/intelligence.json)

  tagger    [core_ml]
      artifact: Models/Tagger.onnx
      bytes: declared 4096, on disk 59
      sha256: unavailable
        declared not-a-digest
        the declared digest is not 64 lowercase hex digits, so it is not a SHA-256 and nothing was compared against it
      metrics: intelligence.inference.accuracy, intelligence.inference.warm.latency
      defect high [artifact_size_mismatch]
        declaredByteCount is 4096 but the artifact is 59 bytes, so the document does not describe this file
      defect high [digest_malformed]
        declaredSHA256 is not a 64-character hexadecimal digest, so it identifies nothing
      defect high [format_extension_mismatch]
        the artifact is declared core_ml but its extension is '.onnx', which is not one of .mlmodel, .mlpackage. '.onnx' is the convention for onnx.
      defect medium [fallback_undeclared]
        the model prohibits 1 processing boundary(ies) but declares no fallback, so nothing states what happens when the permitted path is unavailable
      defect medium [measurement_record_absent]
        workload 'warm' names the measurement record 'evidence/warm-inference.json', which is not there, so the workload is declared and unmeasured
      defect medium [runtime_identity_missing]
        the model declares no runtime identity, so a measurement cannot say what executed it
      defect medium [unknown_metric]
        workload 'warm' requires 'intelligence.inference.accuracy', which is not an intelligence metric. Run 'apex intelligence inspect --metrics' for the catalogue
      defect medium [version_missing]
        the model declares no version, so no result can be attributed to a particular model
      not checked [processing_boundary_undeclared]
        the model declares privacy requirements but no processingBoundary, so no boundary can be evaluated against a trace
      not checked [input_schema_missing]
        no input schema is declared, so nothing states what this model takes
      not checked [output_schema_missing]
        no output schema is declared, so nothing states what this model produces

8 defect(s), 3 detail(s) APEX could not check, across 1 declared model(s).

- APEX parses no model artifact in any format. The declared inputs, outputs, shapes, data types and quantization are the owner's claims, and nothing here checks them against the bytes.
- A declared SHA-256 is validated for shape, and recomputed from the artifact's bytes where a hashing backend is available. A match establishes content identity against the declared digest; it does not establish that any particular publisher produced those bytes.
- No model was loaded and no inference was run, on any device. Every performance figure for a model reaches APEX through 'apex benchmark import' and is labelled external_tool / mobile_application.
- APEX reports no accuracy, precision, recall or F1 figure, and quantization is never described as having preserved accuracy. Model quality needs a labelled dataset and a task-specific evaluation method, and APEX has neither.

$ echo $?
1
```
<!-- /apex:example -->

### Authorization, which is where privacy is actually judged

A declared processing boundary is a declaration. What judges consent is a
lifecycle contract over an interaction trace, with three critical invariants:

| Invariant | Catches |
| --- | --- |
| `authorization.use-without-grant` | a deep link reaching protected state with no session; a notification action committing with none |
| `authorization.use-after-revocation` | a withdrawn consent spent afterwards |
| `authorization.grant-owner-mismatch` | one account's authorization spent on another account's behalf |

Events spanning two clock domains report inconclusive rather than satisfied,
and both owner identifiers are hashed before they reach a report. What a
satisfied clause establishes is the application's own account of its
authorization state, internally consistent: the operating system's actual grant
is a separate thing APEX never reads, and **a trace reporting local inference is
not independent proof that nothing was transmitted.**

<!-- apex:example experience-authorization.txt -->
```text
$ /workspace/.build/debug/apex experience validate /workspace/Fixtures/InteractionProject --file /workspace/Fixtures/InteractionProject/traces/authorization-verified.json
apex 0.1.0 — interaction trace verification
Trace:      authorization-verified-001 (schema 1)
Producer:   example-ios-instrumentation 1.0.0
Document:   <project>/traces/authorization-verified.json (4373 bytes)
Digest:     fnv1a:69a46e087198324a
Provenance: imported — the producer declared 'recorded'
Contracts:  .apex/experience.json

2 scenario run(s), 8 event(s): 2 verified

VERIFIED  authorization.health-sync — A health write is granted, used, revoked, and not used again
    4 invariant(s) of contract 'authorization' evaluated and held
    events 4 · clocks monotonic · contract authorization
    evaluated: authorization.grant-owner-mismatch, authorization.use-after-revocation, authorization.use-without-grant, evidence.provenance-insufficient

VERIFIED  authorization.regrant — A revoked scope is granted again before being used
    4 invariant(s) of contract 'authorization' evaluated and held
    events 4 · clocks monotonic · contract authorization
    evaluated: authorization.grant-owner-mismatch, authorization.use-after-revocation, authorization.use-without-grant, evidence.provenance-insufficient

Limitations
  - A fixture. These events describe no real session, no real account and no real health record.
  - This trace establishes what it reports. APEX read a document: it did not record these events, did not run the application, and cannot tell whether the producer recorded everything that happened or recorded it truthfully.
  - The producer declared provenance 'recorded'. APEX read the document rather than recording it, so the effective provenance is 'imported' and the claim is kept as declaredProvenance.

$ echo $?
0
$ /workspace/.build/debug/apex experience validate /workspace/Fixtures/InteractionProject --file /workspace/Fixtures/InteractionProject/traces/authorization-violations.json
apex 0.1.0 — interaction trace verification
Trace:      authorization-violations-001 (schema 1)
Producer:   example-ios-instrumentation 1.0.0
Document:   <project>/traces/authorization-violations.json (4597 bytes)
Digest:     fnv1a:52317f099c2b3ddc
Provenance: imported — the producer declared 'recorded'
Contracts:  .apex/experience.json

3 scenario run(s), 6 event(s): 3 violations

VIOLATIONS  authorization.deep-link — A deep link reaches protected state with no grant in the scenario
    1 violation(s) of contract 'authorization' across 4 evaluated invariant(s)
    events 1 · clocks monotonic · contract authorization
    evaluated: authorization.grant-owner-mismatch, authorization.use-after-revocation, authorization.use-without-grant, evidence.provenance-insufficient
    ✗ critical authorization.use-without-grant [route:account-settings]
      'route:account-settings' was used 1 time(s) and the scenario records no grant for it
      events: auth.d-e1
    ? authorization.grant-owner-mismatch [route:account-settings]
      no grant for 'route:account-settings' names an owner, so there is nothing to compare a use against

VIOLATIONS  authorization.after-revocation — A withdrawn health permission is used afterwards
    1 violation(s) of contract 'authorization' across 4 evaluated invariant(s)
    events 3 · clocks monotonic · contract authorization
    evaluated: authorization.grant-owner-mismatch, authorization.use-after-revocation, authorization.use-without-grant, evidence.provenance-insufficient
    ✗ critical authorization.use-after-revocation [health.read.steps]
      'health.read.steps' was revoked and then used 1 time(s) with no grant in between
      events: auth.a-e2, auth.a-e3

VIOLATIONS  authorization.cross-account — A notification spends one account's grant for another
    1 violation(s) of contract 'authorization' across 4 evaluated invariant(s)
    events 2 · clocks monotonic · contract authorization
    evaluated: authorization.grant-owner-mismatch, authorization.use-after-revocation, authorization.use-without-grant, evidence.provenance-insufficient
    ✗ critical authorization.grant-owner-mismatch [health.read.steps]
      'health.read.steps' was granted to account:1c8f262020cc and used by account:0e4fa19167c4
      events: auth.x-e1, auth.x-e2

Limitations
  - A fixture. These events describe no real session, no real account and no real health record.
  - This trace establishes what it reports. APEX read a document: it did not record these events, did not run the application, and cannot tell whether the producer recorded everything that happened or recorded it truthfully.
  - The producer declared provenance 'recorded'. APEX read the document rather than recording it, so the effective provenance is 'imported' and the claim is kept as declaredProvenance.

$ echo $?
1
```
<!-- /apex:example -->

See [Documentation/intelligence/](Documentation/intelligence/model-evidence.md)
and [limitations.md](Documentation/intelligence/limitations.md).

## Release certification

One question: **is this build allowed out?** Answered from evidence, with every
outcome named — not by running a build and reading an exit code.

```sh
apex certify plan .                             # what native verification needs, and what this host can do
apex certify inspect build/MyApp.ipa            # what is in the artifact
apex certify import . --file junit.xml --save   # bring test results in, recomputing digests
apex certify gate . --stage internal_testing    # judge it
```

`.apex/release.json` declares what each of four stages requires —
`development`, `internal_testing`, `release_candidate`, `production` — and
**nothing inherits**: a stage states its own requirements, from a list of
eighteen, because a stage that inherits silently is a stage nobody can read.
`.apex/release-candidate.json` is the evidence: one build, its tests, its
artifacts, its signature, its source revision.

### A pass is not approval

It means the evidence satisfied the requirements **the project itself
declared** for one stage. No store API was called, no Apple or Google system
was consulted, and nothing establishes that the application works.

Five of the seven outcomes are not a pass, and two of them are deliberately
different answers:

| Outcome | Means | A mandatory requirement |
| --- | --- | --- |
| `passed` | the evidence satisfied it | passes |
| `failed` | the evidence contradicted it | fails |
| `incomplete` | partial evidence; something needed was missing | fails |
| `unsupported` | **run this on a machine that can** | fails |
| `not_executed` | **run this** | fails |
| `inconclusive` | evidence was present and established neither way | fails |
| `waived` | it did not pass, and somebody accepted that | passes |

So on a Linux host with no Xcode, no device and no signing tool, an Apple
`production` gate **cannot** pass. That is the correct outcome, not a
limitation to route around — and `apex certify plan` prints exactly what is
missing, who has to do it, and which steps cost money.

A **waiver is not a pass**. It is applied after the requirement is judged and
only to a result that did not pass, so the record always carries what the
outcome would have been, who approved it and when it expires. It needs a
requirement its stage declares, a rationale, an approver and an expiry, or it
is refused at load.

A **report nobody passed in is not a clean report**. A requirement naming
Sentinel rules, design checks, accessibility evidence or capabilities reports
`not_executed` when the matching `--*-report` was not given, so a pipeline that
forgets one fails the gate rather than quietly shipping.

### Nothing is extracted and nothing is executed

`apex certify inspect` reads an `.ipa`, `.xcarchive`, `.app`, `.apk` or `.aab`
by parsing the ZIP central directory and reading **stored** entries at bounded
offsets. There is no `unzip`, no write to a path taken from an entry name, no
symbolic link followed and no temporary directory.

That removes path traversal, absolute-path writes, symlink writes and zip-bomb
expansion *structurally* rather than by a check. Thirteen archive defects are
still reported, because a consumer of the report might extract the archive
themselves — and an artifact carrying any of the twelve blocking ones is
inventoried in full with its **contents not read**, because an archive whose
entry names cannot be trusted is one whose bytes cannot be attributed to a
name.

Three binary formats are deliberately **not decoded**, each with a stated
consequence and a named owner tool:

| Not decoded | Consequence | Owner action |
| --- | --- | --- |
| DEFLATE | a compressed entry's bytes are not read | none; the method is reported |
| binary property list | no identifier, name or version from an Apple bundle | `plutil -convert xml1` |
| binary / protobuf `AndroidManifest.xml` | no application id, version code, version name, permissions or `android:debuggable` | `aapt2 dump badging` |

The alternative is a hand-rolled parser over the most attacker-adjacent input
APEX reads, producing a confident `android:debuggable` that can be wrong. A
wrong one is exactly the kind of answer somebody ships on.

### Eight distinctions in a signature

A `_CodeSignature` directory is not a verified signature. A signed entitlement
is not an entitlement in a source `.entitlements` file. A provisioning profile
present is not one inspected, and its entitlements are a ceiling rather than
the app's. Distribution eligibility is `unknown` unless something established
it, and nothing local can.

So the evidence model keeps each distinction, and `permissionSource` is the
field that carries it: `signed_artifact` is authoritative for what ships,
`source_file` is what somebody asked the build for, and `not_read` is neither
— which is always the answer for an APK, because its permissions live in the
manifest APEX does not decode.

**No signing material is touched**: no private key read, no certificate
created, no signing setting changed, no store credential requested, nothing
uploaded, nothing submitted.

### Digests, and what they do not establish

The gate **recomputes every artifact digest** rather than trusting the
document, because a gate that accepted a declared digest would accept whatever
the document said the bytes were. Six states, and only one establishes
anything: `absent`, `declared` (nothing computed, so nothing established),
`computed`, `matched`, `mismatched`, `unavailable`.

A match establishes **content identity against the declared digest**. It does
not establish that any particular publisher produced those bytes.

### The demonstrations

| Fixture | Does |
| --- | --- |
| `Fixtures/ReleaseCandidateProject` | passes `internal_testing` on portable evidence, and fails `production` with three blockers: `physical_device_testing` **failed** (every destination is the host), `signature_verified` **incomplete** (the candidate carries no signature evidence), `security_rules` **not executed** (no audit report was passed in) |
| `Fixtures/BrokenReleaseCandidate` | fails every requirement its stage declares, each for a different reason |

APEX's own repository declares no `.apex/release.json`, so it has no gate to
run against itself. Read
[Documentation/certification/limitations.md](Documentation/certification/limitations.md)
and [ADR 0021](Documentation/decisions/0021-certification-module-architecture.md)
before writing a sentence about what a certification establishes.

## Reliability

APEX's reliability verification is arithmetic and predicate evaluation over
events a producer recorded. It runs no application, kills no process, parses no
crash log format and touches no device.

### Nothing is shipped, so nothing is a default

There is no retry count, no backoff curve, no jitter factor, no deadline and no
availability objective. The right figures depend on what an operation costs,
what the user is waiting for and what the dependency can take, and a number
APEX invented would be quoted as though it had been derived. Every field of a
retry, deadline or record contract is unset until the project states it:

```json
{
  "id": "sync",
  "scenarios": ["sync.*"],
  "operations": [
    {
      "operations": "sync.upload.*",
      "retry": {
        "maximumAttempts": 3,
        "retryableFailures": ["unavailable", "timeout"],
        "requireNonDecreasingBackoff": true,
        "backoffToleranceNanoseconds": 200000000,
        "minimumBackoffNanoseconds": 500000000,
        "requireIdempotencyKey": true,
        "forbidDuplicateSideEffects": true
      },
      "deadline": { "enforceDeclaredDeadline": true }
    }
  ],
  "records": [
    {
      "records": "order-*",
      "requireTerminalEvent": true,
      "requireRecoveryAfterInterruption": true
    }
  ]
}
```

A contract that declares none of this evaluates none of it, and
`apex reliability validate` says `Evaluated: 0` rather than reporting a clean
run. **Absence of a finding is not a pass.**

### A committed write is a claim, not durability

`persistence.committed` is the producer saying it believes a write is durable.
Whether the bytes survive power loss depends on the filesystem, its journal
mode, whether `fsync` returned before the write was acknowledged and whether
the device's write cache honoured a barrier. APEX reads none of that.

The one test here that really executes something —
`Tests/ApexTests/DurableWriteRecoveryTests.swift` — writes files in a temporary
directory, interrupts a write part-way and recovers. It establishes that
write-temporary-then-rename leaves a readable store where truncate-and-write
does not, on the host filesystem, in one process. It does not kill the process,
and the trace it records declares that gap itself.

### Attempts are read, ratios have denominators

The number of attempts comes from the `attempt` field, never from counting
`operation.retried` events: a trace truncated by a byte budget holds fewer
repetitions than the producer emitted, so counting them would under-report
exactly when it matters.

`operation.success.ratio` and `operation.cancellation.ratio` share one
denominator — operations with any terminal event. An operation still in flight
when the recording stopped is in neither term, because counting it as a failure
would make a truncated trace look like an outage and counting it as a success
would hide one. An empty denominator is `unavailable` with the reason named:
**a ratio over no observations is not 100%.** The cancellation ratio has no
preferred direction, because a user who changed their mind is not a product
failure.

[Documentation/reliability/limitations.md](Documentation/reliability/limitations.md)
is the full list of sentences that must not be written about any of it.

## Evidence integrity

A gate reads reports the caller names. Before Round 10 it read their contents
and nothing else, so a clean audit report from an unrelated project satisfied a
mandatory requirement. Every report now carries an **evidence envelope** saying
what it is about, and the gate judges that against what is being certified:

```
  FAIL         security_rules  (mandatory)
      the audit report at foreign.json is not evidence about this release:
      the evidence names APEX and what is being certified is Ledger
      evidence: imported
```

`project` and `payload` bind at every stage. Revision, inputs, configuration,
policy, artifact and workload are declared per requirement, because a dirty
tree and a revision that has moved on are ordinary during development and a
gate nobody can live with is a gate that gets worked around.

### Seven levels of trust, and a ceiling

`synthetic`, `producer_asserted`, `imported`, `integrity_checked`,
`locally_recomputed`, `locally_executed`, `authenticated`.

A document read from a path cannot exceed `integrity_checked` whatever it
claims, and what it claimed is recorded beside what the reader established.
`authenticated` is declared and never produced: APEX holds no keys and verifies
no signatures, so a requirement demanding it is `unsupported` rather than
`not_executed`.

**A matching digest proves correspondence with an expected digest, not the
authenticity of the evidence producer.** Whoever declared the digest could have
computed it over bytes they also supplied
([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).

### What a report is about

```
$ apex evidence inspect audit.json
Kind:      audit
Project:   APEX
Revision:  acb1542da29f4b38bcb9eff34ad05f121584c074 (round-10-reliability-observability)
Tree:      dirty
Recorded:  2026-12-07T10:32:23Z  (the producer's claim)
Run:       complete
Claimed:   locally_executed
Inputs:    eb2164b6abf72cf08ed38e9d7612a25753576c79420050d92f5964e831453065
           298 file(s), 3413189 bytes
           scope: discovered source files, manifests, lockfiles, configuration files, .apex/*.json
```

The input identity is SHA-256 over a canonical manifest of a **stated** set.
Files that look like secrets are excluded with the reason recorded, no file's
contents reach a report, and a truncated inventory says it is truncated rather
than reading as a complete snapshot. The recorded time is the producer's claim:
a filesystem timestamp is not a creation time, and a `cp` that refreshes an
mtime leaves the identity fields that catch it untouched.

Reports written before the envelope existed stay readable, classified as legacy
with every identity indeterminate. There is no `apex evidence migrate`:
[Documentation/certification/evidence-migration.md](Documentation/certification/evidence-migration.md)
says why, and what to do instead.

## Working with a coding agent

APEX needs no AI. This is for people who use one anyway.

```sh
apex agent install --claude            # eleven skills and the MCP server, project scope
apex agent install --codex --dry-run   # see the plan, write nothing
apex context .                         # the engineering picture, in one document
apex checkpoint create . --objective "…" --next "…"
apex mcp tools .                       # the catalogue, with each tool's limitations
```

Three things it adds, and one thing it refuses.

**A local MCP server over stdio.** Eleven read-only tools: project inventory,
engineering context, rule list, rule explanation, project audit, latest
verification, performance evidence, release blockers, checkpoint, a bounded
evidence reader and a capability statement. No new dependency, no network
listener, no API key, no account, no telemetry.

**An engineering context document.** `apex context` writes what the project is
and what is currently true about it, sized to a byte budget, with every
omission stated and the command that retrieves it. Two fields decide whether
the rest means anything:

| `verificationFreshness` | Means |
| --- | --- |
| `current` | the stored run records the revision this tree is checked out at |
| `stale_revision` | it records a different one. Still evidence — about a different tree |
| `revision_unknown` | one of the two revisions could not be read |
| `absent` | no run is stored |

Freshness is a **revision comparison, never a path**. A run record sitting in
`.apex/evidence/` says nothing about the code in front of you, and generating a
context runs no build and no test. The byte and character counts are measured;
there is no token count, because APEX ships no tokenizer and a figure from
bytes ÷ 4 is a guess a reader would act on.

**A checkpoint.** `apex checkpoint create` writes a structured handoff: the
revision, the objective, what ran, what is still failing, what this host cannot
do, the owner's decisions. Not a second source of truth, not a transcript — no
prompt is stored, because a prompt can carry a credential — and **not an
authorization**.

### What the server cannot do

There is no execution tool and there will not be one. `ApexAgent` links neither
`ApexVerification` nor `ApexBenchmark`, so a build, a test and a benchmark are
**absent rather than disabled**. A client sending `allowExecution: true` is a
model asserting a permission; nothing reads it, because there is nothing to
enable.

The boundary is structural, not advertised:

- The project root is a **launch argument**, established before any model
  output was read. No request can change it.
- Path resolution walks component by component, resolves every symbolic link
  and re-checks containment after each step. Containment is compared
  component-wise, because a string prefix test accepts `/srv/project-secrets`
  as inside `/srv/project`.
- The one tool that takes a path opens only `.json` documents under `.apex/`.
  The root is the outer bound; the allow-list is the surface.
- A request over 1 MiB is refused by byte count before it is parsed, and the
  rest of the line is discarded so the stream stays in sync.
- Every string from the project is stripped of control characters, so no result
  can drive a terminal or break the stdio framing.

A tool description saying "read-only" is prompt text, and the MCP specification
says its own annotations must not be trusted. APEX emits them for presentation
and relies on neither
([ADR 0023](Documentation/decisions/0023-agent-authorization-boundary.md)).

**And the sentence that matters most: APEX cannot prevent a coding agent from
doing anything.** Both clients have their own shell, write and network tools,
applied to the same project, under their own permission systems. A
prompt-injection payload in a repository can still ask an agent to act with its
own tools. APEX's boundary covers APEX
([threat model](Documentation/agent/threat-model.md)).

### What has actually been verified

| Claim | Status |
| --- | --- |
| Claude Code 2.1.337 connects to the server (`claude mcp list` → `✔ Connected`) | **Verified** |
| The skills and plugin manifest are valid to Claude Code (`claude plugin validate .`) | **Verified** |
| Codex CLI 0.174.0 discovers all ten skills that existed on 2026-12-07 (`codex debug prompt-input`) | **Verified**, for ten of the eleven; `apex-network` postdates that run |
| Codex CLI 0.174.0 spawns the server and invokes three tools (`codex exec`) | **Verified** |
| A model actually calls a tool | **Not established.** It needs an authenticated, billed session |

A configuration file that parses is not a working integration, and no claim here
goes further than the command that produced it. APEX also makes **no claim**
that it reduces an agent's billed usage: no comparative measurement exists.

### `apex mcp tools`

<!-- apex:example mcp-tools.txt -->
```text
$ /workspace/.build/debug/apex mcp tools /workspace --verbose
every tool is read-only and confined to the project root the server is started with
MCP tools (11), revisions 2025-11-25, 2025-06-18, 2025-03-26, 2024-11-05

  apex_project_inventory
    Project inventory — read-only: true
    limitation: Classification is by file layout and manifest text; nothing is built, and declared Swift targets are absent because reading them would mean executing Package.swift.
    limitation: A truncated walk is reported as truncated rather than as a complete inventory.
  apex_project_context
    Engineering context — read-only: true
    limitation: Stale evidence is reported as stale, not refreshed: generating a context runs no build, test or benchmark.
    limitation: The byte and character counts are measured. There is no token count, because APEX ships no tokenizer.
  apex_list_rules
    Sentinel rules — read-only: true
    limitation: A rule's presence in this list says nothing about whether it ran on any project.
  apex_explain_rule
    Explain a rule — read-only: true
    limitation: The limitations listed on a rule are the rule's own, and they bound what a finding from it means.
  apex_audit_project
    Audit the project — read-only: true
    limitation: Lexical analysis only: no type information, no build, no evaluated manifest.
    limitation: A finding suppressed by the project's baseline or policy is reported as suppressed, not dropped.
  apex_latest_verification
    Latest verification run — read-only: true
    limitation: This reads a stored record. It runs nothing: an absent or stale run stays absent or stale.
    limitation: An outcome of not_executed, unsupported or inconclusive establishes nothing and is not a pass.
  apex_performance_evidence
    Performance evidence — read-only: true
    limitation: Every figure here is a host-process measurement: elapsed wall time, CPU time and peak resident set size of a process on this machine. None of it is a device, app, frame, battery or thermal measurement.
    limitation: A baseline measured on one machine is not comparable with a run from another, and the environment identity is reported so that the comparison can be refused.
    limitation: Nothing is measured here. Running a benchmark is 'apex benchmark run --allow-benchmark-execution' on the command line.
  apex_release_blockers
    Release blockers — read-only: true
    limitation: Five of the seven outcomes are not a pass. 'unsupported' means run this on a machine that can; 'not_executed' means run this. A mandatory requirement with either fails the gate.
    limitation: A waiver is applied after a requirement is judged and only to a result that did not pass, so the record always carries what the outcome would have been.
    limitation: Declared artifact digests are not recomputed here: recomputing one spawns a hashing process, which this server cannot do. Run 'apex certify gate' for that.
    limitation: Nothing is extracted from an artifact and nothing is executed.
  apex_read_checkpoint
    Read the checkpoint — read-only: true
    limitation: A checkpoint is written by hand or by 'apex checkpoint create'. It can be out of date, and its recorded revision says whether it is.
    limitation: Uncommitted changes in the working tree are not attributed to anybody.
  apex_read_evidence
    Read a stored evidence document — read-only: true
    limitation: Only .json documents under .apex/ are readable; every other path is refused with the reason.
    limitation: A symbolic link leading outside the project root is refused, and so is any path with a '..' in it.
    limitation: A document larger than this server's read budget is refused rather than truncated.
  apex_capabilities
    What this server can and cannot establish — read-only: true
    limitation: This describes APEX, not the agent calling it: APEX cannot prevent a coding agent from using its other tools on the same project.


$ echo $?
0
```
<!-- /apex:example -->

### `apex context`

<!-- apex:example agent-context.txt -->
```text
$ /workspace/.build/debug/apex context /workspace/Fixtures/MixedRepository --max-bytes 20000
APEX engineering context — MixedRepository

  revision         not recorded
  branch           not recorded
  focus            all
  size             4354 bytes, 4354 characters, budget 20000

Inventory
  ecosystems       android_application, gradle_build, swift_package
  components       3
  sources          2 production, 2 test

Verification
  stored run       none
  freshness        absent — never recorded

Audit
  rules evaluated  36, of which 8 established an absence
  findings         none. Absence of a finding is not a pass: see the incomplete rules below.

Limitations
  - no verification run is stored; no build or test ran while this context was generated
  - rules needing verification evidence cannot report a pass from it, because the stored run does not record the revision this tree is checked out at; they report an incomplete outcome instead

$ echo $?
0
```
<!-- /apex:example -->

### `apex agent install --dry-run`

<!-- apex:example agent-install.txt -->
```text
$ /workspace/.build/debug/apex agent install /tmp/<temporary>/AgentDemo --claude --codex --dry-run --home /tmp/<temporary>/AgentHome --skills /workspace/Skills
--dry-run: nothing was written
apex agent install — project scope, dry run

Claude Code
  create                 .claude/skills/apex-agent/SKILL.md
  create                 .claude/skills/apex-certification/SKILL.md
  create                 .claude/skills/apex-design/SKILL.md
  create                 .claude/skills/apex-ecosystem/SKILL.md
  create                 .claude/skills/apex-experience/SKILL.md
  create                 .claude/skills/apex-master/SKILL.md
  create                 .claude/skills/apex-native/SKILL.md
  create                 .claude/skills/apex-network/SKILL.md
  create                 .claude/skills/apex-performance/SKILL.md
  create                 .claude/skills/apex-sentinel/SKILL.md
  create                 .claude/skills/apex-verification/SKILL.md
  create                 .mcp.json
  note:           a skill and an MCP server are capabilities, not permissions: both clients still apply their own tool approval, and neither APEX nor this installer can bypass that

Codex CLI
  create                 .agents/skills/apex-agent/SKILL.md
  create                 .agents/skills/apex-certification/SKILL.md
  create                 .agents/skills/apex-design/SKILL.md
  create                 .agents/skills/apex-ecosystem/SKILL.md
  create                 .agents/skills/apex-experience/SKILL.md
  create                 .agents/skills/apex-master/SKILL.md
  create                 .agents/skills/apex-native/SKILL.md
  create                 .agents/skills/apex-network/SKILL.md
  create                 .agents/skills/apex-performance/SKILL.md
  create                 .agents/skills/apex-sentinel/SKILL.md
  create                 .agents/skills/apex-verification/SKILL.md
  create                 .codex/config.toml
  note:           Codex loads .codex/config.toml only for a project the operator has marked trusted; an untrusted project gets the skills and not the server
  note:           a skill and an MCP server are capabilities, not permissions: both clients still apply their own tool approval, and neither APEX nor this installer can bypass that


$ echo $?
0
```
<!-- /apex:example -->

The guides: [installation](Documentation/agent/installation.md),
[the tool catalogue](Documentation/agent/mcp-tools.md),
[the skills](Documentation/agent/skills.md),
[modes](Documentation/agent/modes.md),
[workflows](Documentation/agent/workflows.md),
[the context schema](Documentation/agent/context-schema.md),
[the checkpoint schema](Documentation/agent/checkpoint-schema.md),
[the threat model](Documentation/agent/threat-model.md),
[model validation](Documentation/agent/model-validation.md) — the seven stages
between "the configuration parses" and "a model completed an engineering task",
four of which are unverified — and
[the Round 09 security review](Documentation/agent/security-review-round-09.md).

## Example output

Every block below is spliced in from [Examples/](Examples/) by
`scripts/generate-examples.sh`, which captures the real binary. None of it is
written by hand.

### `apex doctor`

<!-- apex:example doctor-linux.txt -->
```text
$ /workspace/.build/debug/apex doctor /workspace
Run with --verbose for resolved paths and per-capability notes.
APEX 0.1.0 — environment
  os:           Linux
  version:      Ubuntu 24.04.5 LTS
  architecture: x86_64

Capabilities
  android.build-tools    missing               
  android.cmdline-tools  missing               
  android.platforms      missing               
  android.sdk            missing               
  apple.sdk              unsupported_on_platform
  cocoapods              unsupported_on_platform
  docker                 missing               
  docker.image           missing               
  git                    available             git version 2.43.0
  gradle                 missing               
  gradle.wrapper         configured            https://services.gradle.org/distributions/gradle-8.6-bin.zip
  java                   missing               
  javac                  missing               
  jdk                    missing               
  kotlin.native          missing               
  kotlinc                missing               
  swift                  available             Swift version 6.1.3 (swift-6.1.3-RELEASE)
  swiftc                 available             Swift version 6.1.3 (swift-6.1.3-RELEASE)
  swiftpm                available             Swift Package Manager - Swift 6.1.3
  xcode                  unsupported_on_platform
  xcodebuild             unsupported_on_platform

Apple-platform verification available: no
  This host is Linux. Apple SDK, xcodebuild and physical-device verification are unavailable here; that is a host limitation, not a project defect.
  A capability marked 'available' means its version command exited 0. It does not prove the tool will succeed on this project.
  A capability marked 'configured' was read from disk and deliberately not executed. A project's Gradle Wrapper is in that category: running it to ask its version would execute project-controlled code.


$ echo $?
0
```
<!-- /apex:example -->

`available` means the version command exited 0. It does not promise the tool
will succeed on your project. `docker` reads as missing because this capture was
taken inside the Swift container, which mounts no Docker socket: reported, not
assumed.

### `apex inspect` on a mixed repository

Classification is **inferred** from layout and file names, and every entry says
so. A file called `FooTests.swift` is not proof of a registered test. Declared
package targets are missing on purpose: reading them means evaluating
`Package.swift`, which runs project code, so it is the separate
`swiftpm.manifest` check. The same rule covers Gradle: a build script is read as
text and never executed, and a wrapper is never run to ask its version.

Here is a Swift package and an Android application in one repository:

<!-- apex:example inspect-mixed-repository.txt -->
```text
$ /workspace/.build/debug/apex inspect /workspace/Fixtures/MixedRepository
APEX 0.1.0 — inventory of MixedRepository
  root:  /workspace/Fixtures/MixedRepository
  kinds: android_application, gradle_build, swift_package

Observed
  manifests:            4
  lockfiles:            0
  gradle wrappers:      0

Components (3)
  gradle:android
    classification: gradle_build
    ecosystem:      kotlin
    build systems:  gradle
    languages:      none
    platforms:      unknown
    sources:        0 production, 0 test, 0 unclassified
  gradle:android/app
    classification: android_application
    ecosystem:      kotlin
    build systems:  gradle
    languages:      kotlin
    platforms:      android
    sources:        1 production, 1 test, 0 unclassified
  swiftpm:.
    classification: swift_package
    ecosystem:      swift
    build systems:  swiftpm
    languages:      swift
    platforms:      unknown
    sources:        1 production, 1 test, 0 unclassified

Inferred classification
  production sources:   2
  test sources (files): 2
  unclassified sources: 0
  by language:          kotlin: 2, swift: 2

Manifests (4)
  Package.swift
  android/app/build.gradle.kts
  android/app/src/main/AndroidManifest.xml
  android/settings.gradle.kts

Production sources (2)
  Sources/MixedCore/Shared.swift [swift]
  android/app/src/main/kotlin/com/example/mixed/Entry.kt [kotlin]

Test sources (2)
  Tests/MixedCoreTests/SharedTests.swift [swift]
  android/app/src/test/kotlin/com/example/mixed/EntryTest.kt [kotlin]

Notes
  - Source classification is inferred from directory layout and file names; it is not read from any build system.
  - Declared package targets require executing Package.swift and are reported by the 'swiftpm.manifest' verification check, not by inspect.
  - Gradle plugin declarations were read from build scripts as text. A plugin applied from a convention plugin or a condition is invisible to inspection, so an absent marker is not proof of absence.

$ echo $?
0
```
<!-- /apex:example -->

Each source file belongs to exactly one component, by nearest declaring
directory, so the per-component counts add up to the repository total. A
repository where the same file is counted twice tells you nothing about either
application.

APEX's own inventory, which finds thirteen components across its fixtures, is in
[`Examples/inspect-apex.txt`](Examples/inspect-apex.txt).

### `apex verify` — APEX verifying itself

<!-- apex:example verify-apex.txt -->
```text
$ /workspace/.build/debug/apex verify /workspace --checks all --allow-manifest --no-save
Running 11 checks: swift.syntax, swift.typecheck, swift.concurrency, swiftpm.manifest, swiftpm.build, swiftpm.test, apple.sdk, kotlin.gradle.wrapper, kotlin.compile, kotlin.gradle.compile, kotlin.gradle.test
Scope: swiftpm:.

APEX 0.1.0 — verification report
Project:  APEX (<project>)
Host:     Linux x86_64
Run:      <run-id> at <timestamp>
Revision: <revision>
Status:   PASSED  (4 passed, 4 skipped, 1 unsupported, 2 not_executed; 7 established nothing)

Project inventory
  kinds:              android_application, android_library, gradle_build, java_jvm_module, kotlin_jvm_module, kotlin_multiplatform_module, swift_package
  components:         16
    gradle:Fixtures/AndroidLikeProject gradle_build (kotlin, 0 sources)
    gradle:Fixtures/AndroidLikeProject/app android_application (kotlin, 3 sources)
    gradle:Fixtures/AndroidLikeProject/core android_library (kotlin, 1 sources)
    gradle:Fixtures/GradleJavaOnlyProject java_jvm_module (no adapter, 1 sources)
    gradle:Fixtures/KMPLikeProject     kotlin_multiplatform_module (kotlin, 4 sources)
    gradle:Fixtures/KotlinOnlyProject  kotlin_jvm_module (kotlin, 2 sources)
    gradle:Fixtures/MixedRepository/android gradle_build (kotlin, 0 sources)
    gradle:Fixtures/MixedRepository/android/app android_application (kotlin, 2 sources)
    swiftpm:.                          swift_package (swift, 241 sources)
    swiftpm:Fixtures/FailingTestsPackage swift_package (swift, 3 sources)
    swiftpm:Fixtures/MixedRepository   swift_package (swift, 2 sources)
    swiftpm:Fixtures/ReferenceApplication swift_package (swift, 10 sources)
    swiftpm:Fixtures/ReferenceApplicationCorrection/overlay swift_package (swift, 5 sources)
    swiftpm:Fixtures/ReleaseCandidateProject swift_package (swift, 2 sources)
    swiftpm:Fixtures/SamplePackage     swift_package (swift, 3 sources)
    swiftpm:Fixtures/ZeroTestsPackage  swift_package (swift, 2 sources)
  production sources: 198
  test sources:       77  (files, not tests)
  unclassified:       6
  manifests:          26

Environment capabilities
  missing                  android.build-tools
  missing                  android.cmdline-tools
  missing                  android.platforms
  missing                  android.sdk
  unsupported_on_platform  apple.sdk
  unsupported_on_platform  cocoapods
  missing                  docker
  missing                  docker.image
  available                git — git version 2.43.0
  missing                  gradle
  configured               gradle.wrapper — https://services.gradle.org/distributions/gradle-8.6-bin.zip
  missing                  java
  missing                  javac
  missing                  jdk
  missing                  kotlin.native
  missing                  kotlinc
  available                swift — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftc — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftpm — Swift Package Manager - Swift 6.1.3
  unsupported_on_platform  xcode
  unsupported_on_platform  xcodebuild

Checks
  PASS  swift.syntax [swiftpm:.] — Swift syntax parse
      All 235 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE).
      files: 235 discovered, 235 attempted, 235 passed, 0 failed, 0 skipped

  PASS  swift.typecheck [swiftpm:.] — Swift type check
      1 group type-checked with Swift version 6.1.3 (swift-6.1.3-RELEASE). 18 of 235 discovered Swift files were type-checked; 217 were skipped with a reason recorded.
      files: 235 discovered, 18 attempted, 18 passed, 0 failed, 217 skipped

  PASS  swift.concurrency [swiftpm:.] — Swift concurrency check
      1 group raised no diagnostic under Swift 6 language mode with -strict-concurrency=complete. 18 of 235 discovered Swift files were checked under Swift 6 language mode with -strict-concurrency=complete; 217 were skipped with a reason recorded.
      files: 235 discovered, 18 attempted, 18 passed, 0 failed, 217 skipped

  PASS  swiftpm.manifest [swiftpm:.] — Swift package manifest evaluation
      Manifest declares 15 targets (ApexAgent, ApexBenchmark, ApexCLI, ApexCertification, ApexCore, ApexDesign, ApexDiscovery, ApexEcosystem, ApexExperience, ApexKotlin, ApexPerformance, ApexReporting, ApexSentinel, ApexSwift, ApexVerification) and 1 test target (ApexTests).

  NOT RUN  swiftpm.build [swiftpm:.] — Swift package build
      Building runs project-controlled code (manifest, plugins, build tools) and was not authorized.

  NOT RUN  swiftpm.test [swiftpm:.] — Swift package tests
      Running tests executes project-controlled code and was not authorized.
      tests: unknown executed, unknown failed
             63 test source files discovered (files, not tests)

  UNSUPPORTED  apple.sdk [swiftpm:.] — Apple SDK verification availability
      Apple SDK verification is not available on Linux; it requires macOS with Xcode.

  SKIP  kotlin.gradle.wrapper [swiftpm:.] — Gradle Wrapper configuration
      Nothing in the selected component is verifiable by 'kotlin.gradle.wrapper', so it did not run.

  SKIP  kotlin.compile [swiftpm:.] — Kotlin/JVM compilation
      Nothing in the selected component is verifiable by 'kotlin.compile', so it did not run.

  SKIP  kotlin.gradle.compile [swiftpm:.] — Gradle Kotlin compilation
      Nothing in the selected component is verifiable by 'kotlin.gradle.compile', so it did not run.

  SKIP  kotlin.gradle.test [swiftpm:.] — Gradle Kotlin tests
      Nothing in the selected component is verifiable by 'kotlin.gradle.test', so it did not run.

Recommendations
  - Run 'apex verify --checks swiftpm.build --allow-build' to find out whether the package compiles.
  - Run 'apex verify --checks swiftpm.test --allow-test' to execute the suite; no test evidence exists yet.
  - Apple-platform targets are unverified here. Re-run APEX on macOS with Xcode to cover them.

64 recorded limitations are hidden; run with --verbose or read the JSON report.

$ echo $?
0
```
<!-- /apex:example -->

Exit 0, with two checks reading `NOT RUN` and four reading `SKIP`. Nothing
failed, and nothing was claimed about building or testing either, because
neither was authorized. The status line says so rather than leaving `PASSED` to
imply more than it means, and the recommendations name the flags that would
authorize the rest.

`swift.typecheck` reports `11 of 57 discovered Swift files were type-checked; 46
were skipped with a reason recorded`. That is thin coverage, and it is stated
rather than hidden: most of APEX's own files import sibling modules, which
cannot be resolved without the package's build graph. A check that excluded what
it could not do and reported the rest as complete success would be the worst
kind of wrong.

### `apex verify` on a Kotlin project, with no Kotlin toolchain

<!-- apex:example verify-kotlin-project.txt -->
```text
$ /workspace/.build/debug/apex verify /workspace/Fixtures/KotlinOnlyProject --checks all --no-save
No .apex/config.json found; using defaults for the ecosystems discovered: kotlin.gradle.wrapper, kotlin.compile. Run 'apex init' to record them.
Running 11 checks: swift.syntax, swift.typecheck, swift.concurrency, swiftpm.manifest, swiftpm.build, swiftpm.test, apple.sdk, kotlin.gradle.wrapper, kotlin.compile, kotlin.gradle.compile, kotlin.gradle.test
Scope: gradle:.

APEX 0.1.0 — verification report
Project:  KotlinOnlyProject (<project>)
Host:     Linux x86_64
Run:      <run-id> at <timestamp>
Status:   PASSED  (1 passed, 7 skipped, 1 unsupported, 2 not_executed; 10 established nothing)

Project inventory
  kinds:              kotlin_jvm_module
  components:         1
    gradle:.                           kotlin_jvm_module (kotlin, 2 sources)
  production sources: 1
  test sources:       1  (files, not tests)
  unclassified:       0
  manifests:          4

Environment capabilities
  missing                  android.build-tools
  missing                  android.cmdline-tools
  missing                  android.platforms
  missing                  android.sdk
  unsupported_on_platform  apple.sdk
  unsupported_on_platform  cocoapods
  missing                  docker
  not_checked              docker.image
  available                git — git version 2.43.0
  missing                  gradle
  configured               gradle.wrapper — https://services.gradle.org/distributions/gradle-8.6-bin.zip
  missing                  java
  missing                  javac
  missing                  jdk
  missing                  kotlin.native
  missing                  kotlinc
  available                swift — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftc — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftpm — Swift Package Manager - Swift 6.1.3
  unsupported_on_platform  xcode
  unsupported_on_platform  xcodebuild

Checks
  SKIP  swift.syntax [gradle:.] — Swift syntax parse
      Nothing in the selected component is verifiable by 'swift.syntax', so it did not run.

  SKIP  swift.typecheck [gradle:.] — Swift type check
      Nothing in the selected component is verifiable by 'swift.typecheck', so it did not run.

  SKIP  swift.concurrency [gradle:.] — Swift concurrency check
      Nothing in the selected component is verifiable by 'swift.concurrency', so it did not run.

  SKIP  swiftpm.manifest [gradle:.] — Swift package manifest evaluation
      Nothing in the selected component is verifiable by 'swiftpm.manifest', so it did not run.

  SKIP  swiftpm.build [gradle:.] — Swift package build
      Nothing in the selected component is verifiable by 'swiftpm.build', so it did not run.

  SKIP  swiftpm.test [gradle:.] — Swift package tests
      Nothing in the selected component is verifiable by 'swiftpm.test', so it did not run.

  SKIP  apple.sdk [gradle:.] — Apple SDK verification availability
      Nothing in the selected component is verifiable by 'apple.sdk', so it did not run.

  PASS  kotlin.gradle.wrapper [gradle:.] — Gradle Wrapper configuration
      1 Gradle Wrapper declares an https distribution: gradle/wrapper/gradle-wrapper.properties: https://services.gradle.org/distributions/gradle-8.6-bin.zip.
      files: 1 discovered, 1 attempted, 1 passed, 0 failed, 0 skipped

  UNSUPPORTED  kotlin.compile [gradle:.] — Kotlin/JVM compilation
      No kotlinc on PATH, so no Kotlin source was compiled.

  NOT RUN  kotlin.gradle.compile [gradle:.] — Gradle Kotlin compilation
      No Gradle compile task is configured, and APEX does not guess one.

  NOT RUN  kotlin.gradle.test [gradle:.] — Gradle Kotlin tests
      No Gradle test task is configured, and APEX does not guess one.
      tests: unknown executed, unknown failed
             1 test source file discovered (files, not tests)

Recommendations
  - No Kotlin toolchain is available here. Install kotlinc, or run APEX where one exists, to compile Kotlin sources.
  - Name the build's real compile task in verification.kotlin.gradleCompileTasks, then run 'apex verify --checks kotlin.gradle.compile --allow-build'.
  - Name the build's real test task in verification.kotlin.gradleTestTasks, then run 'apex verify --checks kotlin.gradle.test --allow-test'.

25 recorded limitations are hidden; run with --verbose or read the JSON report.

$ echo $?
0
```
<!-- /apex:example -->

The one check that only reads files passes. The three that need a toolchain
report what is missing, by name. None of them is rounded up to a pass, and none
is a placeholder that returns success.

### `apex diff` — the regression a single run cannot see

Two runs of one project, where the second ran fewer checks:

<!-- apex:example diff-coverage-loss.txt -->
```text
$ /workspace/.build/debug/apex diff . --baseline /tmp/<temporary>/SamplePackage/.apex/evidence/run-<timestamp>-<id>.json --current /tmp/<temporary>/SamplePackage/.apex/evidence/run-<timestamp>-<id>.json
APEX evidence comparison
Baseline: <run-id> at <timestamp>
Current:  <run-id> at <timestamp>
Verdict:  REGRESSED

  CHECK GONE    apple.sdk [swiftpm:.]
      unsupported → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.compile [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.gradle.compile [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.gradle.test [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.gradle.wrapper [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    swift.concurrency [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  CHECK GONE    swift.typecheck [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  CHECK GONE    swiftpm.build [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  CHECK GONE    swiftpm.manifest [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  CHECK GONE    swiftpm.test [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  UNCHANGED     swift.syntax [swiftpm:.]
      passed → passed: unchanged

Notes
  - A smaller failure count is not an improvement when the checks that reported those failures stopped running.
  - A smaller executed-test count is reported as a coverage change, not a regression: tests are sometimes deleted on purpose.

$ echo $?
1
```
<!-- /apex:example -->

No check failed in either run, and the verdict is `REGRESSED` with exit 1.
Four checks that passed in the baseline are absent from the current record,
which is lost assurance. **Fewer failures is not an improvement when the checks
that found those failures stopped running** — that sentence is the reason the
command exists.

### `apex certify gate` — a release judged at two stages

<!-- apex:example certify-gate.txt -->
```text
$ /workspace/.build/debug/apex certify gate /workspace/Fixtures/ReleaseCandidateProject --stage internal_testing
apex 0.1.0 — release certification
Project:   Ledger
Candidate: ledger-1.4.0-rc1
Stage:     internal_testing
Platform:  portable
App:       com.example.ledger 1.4.0
Policy:    .apex/release.json
Verdict:   PASSED  (0 blocker(s), 0 waived, 7 requirement(s))

Requirements
  PASS         native_tests_executed  (mandatory)
      2 test(s) executed across 1 record(s) (swift-testing)
      evidence: local_execution
  PASS         no_failed_tests  (mandatory)
      every test record reports 0 failures
      evidence: local_execution
  PASS         source_correspondence  (mandatory)
      every record names revision <revision> and the tree was clean
      evidence: local_execution
  PASS         artifact_digest_verified  (mandatory)
      the artifact hashes to the expected 04f18074d9ebf1a66e26d1b436168b149a6e99993a86b3af3e1b875971626b95
      evidence: local_execution
  PASS         artifact_correspondence  (mandatory)
      the inspected artifact is the one the build produced (04f18074d9ebf1a66e26d1b436168b149a6e99993a86b3af3e1b875971626b95)
      evidence: local_execution
  PASS         application_identifier  (mandatory)
      the artifact's identifier is 'com.example.ledger'
      evidence: local_execution
  PASS         waivers_reviewed  (mandatory)
      no waiver is in force
      evidence: declared

Limitations
  - APEX certification is not approval by Apple or Google. It evaluates the engineering requirements this project declared in its own release policy, and nothing else. No store API was called and no review guideline was evaluated.
  - A gate that passes using only portable evidence is not evidence of a certified native application. Native compilation, native test execution and signature verification are separate requirements, and a policy that does not declare them has not checked them.

An internal-testing gate establishes the evidence a build going to named testers needs. It is not a production certification.

$ echo $?
0
```
<!-- /apex:example -->

The same candidate at `production` fails, and must. `physical_device_testing`
reports `failed`, because the destinations the evidence records are every one a
simulator or the host; `signature_verified` reports `incomplete`, because the
candidate carries no signature evidence at all. Both are mandatory, and a
mandatory requirement that does not pass fails the gate rather than passing
with a caveat. Neither is `unsupported` — that outcome is for a host that
cannot produce the evidence, and it is what the Apple and Android *checks*
report here, which is a different question from what a requirement concluded.

<!-- apex:example certify-gate-production.txt -->
```text
$ /workspace/.build/debug/apex certify gate /workspace/Fixtures/ReleaseCandidateProject --stage production
apex 0.1.0 — release certification
Project:   Ledger
Candidate: ledger-1.4.0-rc1
Stage:     production
Platform:  portable
App:       com.example.ledger 1.4.0
Policy:    .apex/release.json
Verdict:   FAILED  (3 blocker(s), 0 waived, 12 requirement(s))

Requirements
  PASS         native_compilation  (mandatory)
      swiftpm built Ledger in release and succeeded
      evidence: local_execution
  PASS         native_tests_executed  (mandatory)
      2 test(s) executed across 1 record(s) (swift-testing)
      evidence: local_execution
  PASS         no_failed_tests  (mandatory)
      every test record reports 0 failures
      evidence: local_execution
  FAIL         physical_device_testing  (mandatory)
      every destination is a simulator, an emulator or the host: host
  INCOMPLETE   signature_verified  (mandatory)
      the candidate carries no signature evidence
  NOT RUN      security_rules  (mandatory)
      no audit report was read, so no rule is known to have run. Pass --audit-report with 'apex audit --json' output
  PASS         artifact_digest_verified  (mandatory)
      the artifact hashes to the expected 04f18074d9ebf1a66e26d1b436168b149a6e99993a86b3af3e1b875971626b95
      evidence: local_execution
  PASS         artifact_correspondence  (mandatory)
      the inspected artifact is the one the build produced (04f18074d9ebf1a66e26d1b436168b149a6e99993a86b3af3e1b875971626b95)
      evidence: local_execution
  PASS         source_correspondence  (mandatory)
      every record names revision <revision> and the tree was clean
      evidence: local_execution
  PASS         application_identifier  (mandatory)
      the artifact's identifier is 'com.example.ledger'
      evidence: local_execution
  PASS         application_version  (mandatory)
      the artifact's marketing version is '1.4.0'
      evidence: local_execution
  PASS         waivers_reviewed  (mandatory)
      no waiver is in force
      evidence: declared

Limitations
  - APEX certification is not approval by Apple or Google. It evaluates the engineering requirements this project declared in its own release policy, and nothing else. No store API was called and no review guideline was evaluated.
  - A gate that passes using only portable evidence is not evidence of a certified native application. Native compilation, native test execution and signature verification are separate requirements, and a policy that does not declare them has not checked them.

A production gate establishes that every requirement this policy declares mandatory for production was met by evidence APEX could read. It is not approval by Apple or Google, and APEX grants no approval of any kind.

$ echo $?
1
```
<!-- /apex:example -->

### `apex certify gate` on a candidate that is wrong in every way

<!-- apex:example certify-gate-broken.txt -->
```text
$ /workspace/.build/debug/apex certify gate /workspace/Fixtures/BrokenReleaseCandidate --stage internal_testing
apex 0.1.0 — release certification
Project:   BrokenLedger
Candidate: broken-ledger-2.0.0-rc1
Stage:     internal_testing
Platform:  apple
App:       com.example.ledger.staging 1.3.9
Policy:    .apex/release.json
Verdict:   FAILED  (7 blocker(s), 0 waived, 7 requirement(s))

Requirements
  FAIL         native_tests_executed  (mandatory)
      the newest test evidence was recorded <evidence-age> hours ago, over the 168-hour bound this requirement declares
  INCONCLUSIVE no_failed_tests  (mandatory)
      every test record reports 0 failures and none reports a test that ran, so no test existed to fail
      evidence: imported
  FAIL         source_correspondence  (mandatory)
      the working tree was dirty when this evidence was recorded, so the artifact cannot be attributed to <revision>
      evidence: declared
  FAIL         artifact_digest_verified  (mandatory)
      the artifact's digest does not match: the artifact's bytes hash to 5dad8e48466570effb34fe670f33e254a6be40783bcbec506ce7f13756871392, not to the declared 8888888888888888888888888888888888888888888888888888888888888888: this is not the file the declaration describes
      evidence: local_execution
  FAIL         artifact_correspondence  (mandatory)
      the build produced 9999999999999999999999999999999999999999999999999999999999999999 and the inspected artifact is 5dad8e48466570effb34fe670f33e254a6be40783bcbec506ce7f13756871392: these are different files
      evidence: imported
  INCOMPLETE   application_identifier  (mandatory)
      no identifier was read from an artifact, so the candidate's declared 'com.example.ledger.staging' was not confirmed against anything
  FAIL         waivers_reviewed  (mandatory)
      1 waiver(s) expired: no_failed_tests
      evidence: declared

Waivers not in force (1)
  no_failed_tests: expired <timestamp> or declared for another stage

Limitations
  - APEX certification is not approval by Apple or Google. It evaluates the engineering requirements this project declared in its own release policy, and nothing else. No store API was called and no review guideline was evaluated.
  - A gate that passes using only portable evidence is not evidence of a certified native application. Native compilation, native test execution and signature verification are separate requirements, and a policy that does not declare them has not checked them.
  - Evidence marked imported reached APEX as a document. It carries no signature and no attestation, so it establishes what the document claims rather than that a run produced it.

An internal-testing gate establishes the evidence a build going to named testers needs. It is not a production certification.

$ echo $?
1
```
<!-- /apex:example -->

### `apex certify plan` — what native verification would actually take

<!-- apex:example certify-plan.txt -->
```text
$ /workspace/.build/debug/apex certify plan /workspace/Fixtures/ReleaseCandidateProject
apex 0.1.0 — native verification plan
Project: Ledger
Host:    Linux x86_64
Steps:   2 available here, 16 blocked

apple
  blocked   apple.host  A macOS host
      requires: macOS 14 or later on Apple hardware, or a hosted macOS runner
      blocker:  this host is Linux x86_64. Xcode runs only on macOS, and no amount of configuration changes that
      owner:    run the Apple lane on a Mac the owner controls, or on a hosted macOS runner. A hosted runner is billed per minute
      cost:     paid service
      $ sw_vers
  blocked   apple.xcode  Xcode with the iOS SDK and a simulator runtime
      requires: Xcode 16 or later, its command line tools, and one iOS simulator runtime
      blocker:  no 'xcodebuild' on PATH
      owner:    install Xcode from the App Store or developer.apple.com, then 'sudo xcode-select -s /Applications/Xcode.app'
      download: about 12000 MB (estimate, not measured)
      $ xcode-select -p
      $ xcodebuild -version
      $ xcodebuild -showsdks
      $ xcrun simctl list runtimes
  blocked   apple.scheme-discovery  The project's schemes, destinations and configurations
      requires: Xcode, and the project or workspace
      blocker:  no 'xcodebuild' on PATH, so no scheme list was obtained
      owner:    run these and record the scheme, configuration and destination the release uses; APEX takes them as arguments rather than guessing
      $ xcodebuild -list -json -project <project>.xcodeproj
      $ xcodebuild -list -json -workspace <workspace>.xcworkspace
      $ xcodebuild -showdestinations -scheme <scheme>
  blocked   apple.cocoapods  Resolved CocoaPods dependencies, where the project uses them
      requires: CocoaPods, and a committed Podfile.lock
      blocker:  no 'pod' on PATH
      owner:    run 'pod install' yourself. APEX does not install pods, does not resolve dependencies implicitly and does not migrate a CocoaPods project to SwiftPM: all three change the project
      download: about 500 MB (estimate, not measured)
      $ pod --version
      $ pod install --repo-update
      $ xcodebuild -workspace <name>.xcworkspace -scheme <scheme>
  blocked   apple.build  Native compilation
      requires: Xcode, a scheme and a destination
      blocker:  no 'xcodebuild' on PATH, so nothing was compiled and the build requirement reports unsupported rather than passing
      owner:    an Xcode build phase or project script is executable code the project controls; run this only on a project you trust, and APEX requires --allow-build before it will run one
      $ xcodebuild build -scheme <scheme> -configuration Release -destination 'generic/platform=iOS' -resultBundlePath build.xcresult
  blocked   apple.test  XCTest execution and a result bundle
      requires: Xcode and a simulator runtime, or a provisioned device
      blocker:  no 'xcodebuild' on PATH, so no test ran and no result bundle exists
      owner:    capture the .xcresult and hand it to 'apex certify import'. APEX parses no XCResult format it has not run against a real bundle
      $ xcodebuild test -scheme <scheme> -destination 'platform=iOS Simulator,name=iPhone 16' -resultBundlePath test.xcresult
      $ xcrun xcresulttool get test-report summary --path test.xcresult --format json
  blocked   apple.xcresulttool  Structured XCResult extraction
      requires: xcrun xcresulttool, whose output format differs between Xcode versions
      blocker:  no 'xcrun' on a macOS host, so no result bundle has ever been read by this build of APEX
      owner:    record 'xcresulttool version' with the first bundle: the JSON APEX would parse is version-dependent, and APEX claims support for no format it has not seen
      $ xcrun xcresulttool version
      $ xcrun xcresulttool get test-report summary --path <bundle>.xcresult --format json
      $ xcrun xcresulttool get test-report tests --path <bundle>.xcresult --format json
  blocked   apple.signature  Signature and entitlement verification
      requires: codesign and security, on macOS
      blocker:  no 'codesign' on a macOS host, so signature verification reports unsupported and the presence of a _CodeSignature directory is all APEX can observe
      owner:    run these on the signed artifact. APEX reads no private key, creates no certificate and changes no signing setting
      needs signing material the owner holds
      $ codesign --verify --deep --strict --verbose=2 <app>
      $ codesign -d --entitlements :- <app>
      $ codesign -dvv <app>
      $ security cms -D -i <app>/embedded.mobileprovision
  blocked   apple.device  Physical-device testing
      requires: a provisioned iOS device, or a device farm
      blocker:  APEX has no device and does not look for one. A simulator result is a simulator result and the gate's physicalDeviceTesting requirement will not accept it
      owner:    run the suite on a device the owner holds, or on a device farm. A farm is billed per device-minute and an Apple Developer Program membership is 99 USD a year
      cost:     paid service
      needs a physical device
      needs signing material the owner holds
      $ xcrun devicectl list devices
      $ xcodebuild test -scheme <scheme> -destination 'platform=iOS,id=<udid>'

android
  blocked   android.jdk  A JDK
      requires: JDK 17 or 21
      blocker:  no 'java' on PATH
      owner:    install a JDK 17 or 21 build
      download: about 200 MB (estimate, not measured)
      $ java -version
      $ javac -version
  blocked   android.kotlinc  The Kotlin compiler
      requires: kotlinc 2.x
      blocker:  no 'kotlinc' on PATH. This is the blocker that keeps four Kotlin tests reporting as skipped and the Kotlin lane conditional
      owner:    install the Kotlin compiler, or run the Kotlin lane in a container that ships it. APEX downloads no toolchain
      download: about 120 MB (estimate, not measured)
      $ kotlinc -version
      $ kotlinc <sources> -d out
  blocked   android.gradle  A Gradle distribution and the project's real task names
      requires: Gradle, or the project's wrapper
      blocker:  no 'gradle' on PATH, and APEX will not run a project's './gradlew' without authorization
      owner:    list the real task names with 'gradle tasks --all' and name them explicitly. No two Android projects have the same variants, and APEX assumes none. A cached, skipped, up-to-date or NO-SOURCE task is not a fresh execution and APEX will not count one
      download: about 150 MB (estimate, not measured)
      $ gradle --version
      $ gradle -q tasks --all
      $ gradle :<module>:compile<Variant>Kotlin
      $ gradle :<module>:test<Variant>UnitTest
      $ gradle :<module>:assemble<Variant>
      $ gradle :<module>:bundle<Variant>
      $ gradle :<module>:connectedAndroidTest
  blocked   android.sdk  Android SDK platform and build-tools
      requires: an Android SDK with one platform and one build-tools release
      blocker:  no 'aapt2' on PATH. Command-line tools alone are not enough: 'apkanalyzer' exits with 'Cannot locate latest build tools' until a build-tools package is installed
      owner:    install the SDK packages yourself. This is the action that would let APEX read an application id, version code, version name and debuggable flag out of an APK's binary manifest, which it otherwise reports as not decoded
      download: about 800 MB (estimate, not measured)
      $ sdkmanager --list_installed
      $ sdkmanager 'platform-tools' 'platforms;android-35' 'build-tools;35.0.0'
      $ aapt2 dump badging <apk>
      $ apkanalyzer manifest print <apk>
  blocked   android.signature  APK signature verification
      requires: apksigner, from the Android SDK build-tools
      blocker:  no 'apksigner' on PATH, so APK signature verification reports unsupported and only the presence of signing structures is observed
      owner:    run this on the APK a device would install. An AAB is a separate operation: Play re-signs it, so verify the APKs bundletool generates rather than the bundle
      needs signing material the owner holds
      $ apksigner verify --verbose --print-certs <apk>
  blocked   android.bundle  App bundle validation
      requires: bundletool
      blocker:  no 'bundletool' on PATH
      o16 step(s) cannot run here. APEX installs nothing and dispatches nothing: each one names the owner action.
wner:    validate the bundle and verify the generated APKs separately. Local inspection establishes nothing about Play acceptance
      download: about 50 MB (estimate, not measured)
      $ bundletool validate --bundle <aab>
      $ bundletool build-apks --bundle <aab> --output out.apks --mode universal
      $ apksigner verify --verbose out/universal.apk
  blocked   android.device  Instrumentation tests on a device or emulator
      requires: adb, and a device or an emulator image
      blocker:  no 'adb' on PATH and no device
      owner:    connect a device, or install a system image for the emulator. An emulator destination will not satisfy the gate's physicalDeviceTesting requirement
      download: about 1500 MB (estimate, not measured)
      needs a physical device
      $ adb devices -l
      $ gradle :<module>:connectedAndroidTest

portable
  available portable.digest  Artifact digest verification
      requires: one of sha256sum, shasum or openssl
      $ sha256sum <artifact>
      $ shasum -a 256 <artifact>
      $ openssl dgst -sha256 -r <artifact>
  available portable.apkanalyzer-note  APK inspection without the SDK
      requires: nothing: this is what APEX does on any host
      owner:    the DEX inventory, ABI inventory, resource count, signing-structure presence and archive safety are read portably. The application id, version code, version name and debuggable flag are not, because they live in a binary manifest APEX does not decode
      $ apex certify inspect <artifact> --json

Limitations
  - APEX dispatched nothing. It installs no toolchain, downloads no SDK, starts no hosted runner and submits nothing to any store. Every step here is for the owner to run.
  - The commands here were written from vendor documentation and have not been validated against an installed toolchain, because this host has none. Treat each one as a starting point to check with 'xcodebuild -help' or 'gradle tasks' on a machine that has it, not as a verified invocation.
  - Download sizes are order-of-magnitude estimates from vendor documentation, not measurements. Check the current figures before planning around them.
  - A Gradle wrapper is a script and a jar the project controls, so running './gradlew' executes project code. APEX will not run one without explicit authorization, and a wrapper with no distributionSha256Sum downloads a distribution it does not verify.

$ echo $?
0
```
<!-- /apex:example -->

### `apex report --format json`

Reports come from persisted evidence, so `report` can never invent a result.
The schema is documented in
[Documentation/engineering/evidence-schema.md](Documentation/engineering/evidence-schema.md).

```sh
# Which checks ran, against which component, and what did each conclude?
apex report --format json | jq '.evidence.checks | map({checkID, componentID, outcome})'

# Never trust a suite whose executed count is 0 or null.
apex report --format json | jq '
  .evidence.checks[] | select(.checkID == "swiftpm.test")
  | {outcome, executed: .testCounts.executed}'

# Everything the run explicitly does not establish.
apex report --format json | jq -r '.evidence.checks[].limitations[]'
```

More, including the full JSON and Markdown reports, in
[Examples/](Examples/).

## Configuration

`apex init` writes `.apex/config.json`. Commit it; `.apex/evidence/` belongs in
`.gitignore`. Verification scratch is not written into your project at all: it
goes to a per-run directory under the system temporary directory and is removed
when the run returns.

```jsonc
{
  "schemaVersion": 2,
  "project": { "name": "MyProject" },
  "discovery": {
    "sourceRoots": [],                       // empty: the whole root
    "excludedDirectories": [".build", ".git", "Pods", "build", "node_modules"],
    "followSymlinks": false,                 // links outside the root are always refused
    "maximumFileCount": 50000                // a mistargeted root cannot walk a disk
  },
  "verification": {
    "allowBuildExecution": false,            // all three default to false
    "allowTestExecution": false,
    "allowManifestExecution": false,
    "checks": ["swift.syntax"],              // or ["all"]
    "timeoutSeconds": 600,
    "maximumParallelProcesses": 2,
    "dockerImage": null,                     // probed by doctor; never pulled
    "dockerImageDigest": null,               // pin an identity; a tag is not a digest
    "ecosystems": ["swift", "kotlin"],       // absent: every ecosystem detected
    "kotlin": {
      "gradleCompileTasks": [],              // no defaults: APEX runs no task you did not name
      "gradleTestTasks": [],
      "allowProjectWrapper": false,          // running ./gradlew is its own opt-in
      "offline": true,                       // not an OS network sandbox
      "testResultDirectories": ["build/test-results"]
    },
    "components": [
      { "id": "gradle:android/app", "checks": ["kotlin.gradle.wrapper"] }
    ]
  },
  "reporting": {
    "evidenceDirectory": ".apex/evidence",
    "portablePaths": true                    // <project> and <home> placeholders
  }
}
```

Every field added in schema 2 is optional with a documented default, so a
configuration written by APEX 0.1.0 is still read, unchanged and unrewritten
([ADR 0009](Documentation/decisions/0009-additive-schema-versioning.md)). This
repository's own `.apex/config.json` is deliberately still at schema 1, so that
compatibility is exercised every time anyone runs APEX on APEX. An unsupported
`schemaVersion` fails with the version named, rather than a confusing decoding
error.

## Verification limitations

Stated plainly, because a toolkit about honest reporting cannot be vague here.

**Implemented and executed** on Linux with Swift 6.1.3:

- Swift: compiler-frontend syntax parsing, bounded type checking with a negative
  control, SwiftPM manifest evaluation, build and test.
- Zero-test, unparseable-output and interrupted-run detection.
- Component discovery for Swift packages, Xcode projects and workspaces, Gradle
  and Maven projects, Android modules and Kotlin Multiplatform source sets, each
  source file attributed to exactly one component.
- Bounded JUnit XML reading, which refuses `<!DOCTYPE` outright, and
  stale-report rejection by modification time.
- Capability detection for both ecosystems, evidence persistence, all three
  report formats, and evidence comparison.
- 272 automated tests, including real compiler and SwiftPM runs against the
  packages in `Fixtures/`. Seven of the rules above have been mutation-tested:
  each was broken on purpose and each was caught.

**Implemented, never executed here, and therefore not claimed to work:**

- `kotlin.compile`, `kotlin.gradle.compile` and `kotlin.gradle.test`. Nothing
  here has `kotlinc` or Gradle. The JVM is the one part that is not symmetric
  and the distinction matters: the development host has a JDK on `PATH`
  (Temurin 21.0.13.1), and the `swift:6.1` container every build and test run
  happens inside has none — so the Kotlin toolchain tests are gated and report
  **skipped** wherever the suite actually runs, and `apex doctor` inside the
  container correctly reports `java` as missing. Installing a Kotlin compiler
  was outside what this work was authorized to do. The adapter's logic is
  covered by unit tests against a recorded process runner, and the real
  toolchain suite is `.enabled(if:)`-gated and reports as **skipped**. Parser
  tests are not a substitute for an executed Kotlin suite, and this document
  will not pretend otherwise. The precise blocker and the smallest bootstrap
  procedure are in
  [ADR 0010](Documentation/decisions/0010-kotlin-toolchain-strategy.md).
- The macOS capability probes (`xcodebuild`, `xcrun`, `xcode-select`,
  CocoaPods). They compile and have never run on macOS, so macOS support is not
  claimed.
- The CI workflow in `.github/workflows/ci.yml` is prepared and has **not** been
  dispatched. YAML that parses is not a passing build.

**Not implemented:**

- Apple-platform builds, simulator or device test execution, binary inspection,
  physical-device certification, coverage.
- **Android verification.** An Android module is discovered, classified and
  reported, and no check compiles it. Discovery is not support.
- **Kotlin Multiplatform verification.** Source sets are detected by directory
  convention and reported as `inferred`. No KMP target is compiled, and
  Kotlin/Native is not exercised at all.
- Reading an Xcode project's or workspace's targets and build settings. Their
  presence is detected; their contents are not parsed.
- Maven. A `pom.xml` is inventoried; there is no Maven adapter.

**Boundaries by design:**

- Parsing is not compilation. A source importing UIKit parses on Linux and
  cannot be type-checked there.
- A passing build on Linux says nothing about Apple-platform targets.
- Swift test counts are parsed from runner text for the XCTest and Swift Testing
  versions in use. A future format APEX does not recognise yields
  `inconclusive`, never a pass.
- Kotlin test counts come from JUnit XML, which carries no run identifier, so
  provenance rests on modification time.
- Gradle's `--offline` is **not** an operating-system network sandbox, and
  `--no-daemon` does **not** guarantee every descendant process has exited.
- The subprocess runner is **not a sandbox**. Verify untrusted projects in a
  container or VM you are willing to lose.
- APEX has no third-party Swift dependencies, which reduces supply-chain
  exposure and does not eliminate it: the compiler, the container image, the
  host OS and the CI actions are all trusted inputs.
- APEX is not a security scanner and certifies nothing about security.

## Privacy

Local-only by default and by design: no telemetry, no analytics, no cloud
service, no automatic uploads, no automatic tool installs, no image pulls. APEX
has no HTTP client.

Persisted evidence rewrites absolute paths as `<project>` and `<home>`, redacts
credential-shaped arguments, and never records environment variables. Reports
can still contain file names and compiler messages: check one before attaching
it to a public issue.

## Documentation

| Document | Contents |
| --- | --- |
| [Verification model](Documentation/engineering/verification-model.md) | The assurance ladder per ecosystem, the seven outcomes, test counting, zero-test detection, the comparison rules |
| [Evidence schema](Documentation/engineering/evidence-schema.md) | File layout, versioning and compatibility, every field, components |
| [Threat model](Documentation/engineering/threat-model.md) | Threats, mitigations, the Gradle boundary, and what is explicitly not a boundary |
| [Swift support](Documentation/engineering/swift-support.md) | What is implemented, what has executed, and what is absent |
| [Kotlin support](Documentation/engineering/kotlin-support.md) | The same three columns, including the blocker on this host |
| [Architecture](Documentation/architecture/overview.md) | Module graph, data flow, the process-execution seam |
| [Planned modules](Documentation/architecture/modules.md) | The ten engineering capabilities and their evidence boundaries |
| [Adapter development](Documentation/guides/adapter-development.md) | How to add an ecosystem, written from the two that exist |
| [Sentinel](Documentation/sentinel/README.md) | The policy rules — thirty now, twelve of them the design rules and three the ecosystem ones — the eight outcomes, severity versus evidence quality, and what an audit does not establish |
| [Sentinel adoption](Documentation/sentinel/adoption.md) | Baselines, suppressions and gating a policy in CI without hiding anything |
| [Sentinel threat model](Documentation/sentinel/threat-model.md) | What APEX does with your files, how secrets are kept out of every output, and where the enforcement lives |
| [Velocity and Efficiency](Documentation/performance/README.md) | Benchmarking: the metric catalogue, the statistics, comparison and budgets, what was measured, and the Apple and Android boundaries |
| [Experience](Documentation/experience/README.md) | Fourteen pages: the trace format, the twenty-seven invariants, instrumentation, the derived metrics, haptics, motion, gestures, rendering, images, playback, audio and camera, accessibility, accounts, and every limitation on one page |
| [Design](Documentation/design/README.md) | Eighteen pages and six playbooks: the token schema, the DTCG subset, the nine contract areas, native exports, screenshot evidence, the human visual review, what resolution cost, and every limitation on one page |
| [Ecosystem](Documentation/ecosystem/README.md) | The ten evidence levels, the capability policy, both platform catalogues, the support matrix, seven integration playbooks, and every limitation on one page |
| [Intelligence](Documentation/intelligence/model-evidence.md) | The declared-model document, the eight imported metrics, the fourteen problem codes, and what a declaration does not establish |
| [Certification](Documentation/certification/README.md) | Six pages: the five subcommands, the release policy and its eighteen requirements, the candidate schema, the Apple and Android lanes, artifact inspection and the archive safety model, CI integration, and every limitation on one page |
| [Decisions](Documentation/decisions/) | Twenty-one ADRs, including why there are no dependencies, no score, no plugin system, no platform version figures, no model parser and no decoded binary manifest |
| [Building](Documentation/development/building.md) | Native and container workflows, the test suite, negative controls, the mutation table |
| [Playbooks](Documentation/playbooks/README.md) | Three engineering playbooks — a social feed, short-form video, a fitness and health session: the architecture, the native implementation, the failure scenarios, which command judges what, and what needs a device |
| [The reference application](Documentation/engineering/reference-application.md) | What eleven commands report on one project before and after a correction, with the eight defects named |
| [Adoption and cost](Documentation/engineering/developer-experience.md) | The measured cost of every command, the context document's size, and the adoption friction found and dealt with |
| [Commercial pilot plan](Documentation/engineering/commercial-pilot.md) | How APEX would be adopted on one authorized commercial repository. Nothing in it has been executed |
| [AGENTS.md](AGENTS.md) | Engineering contract for AI coding agents |

## For AI coding agents

APEX requires no AI and contains no LLM client
([ADR 0005](Documentation/decisions/0005-ai-independence.md)). It is built to be
*consumed* by agents, which are structurally prone to the error it prevents:
reporting verification that never ran.

Read [AGENTS.md](AGENTS.md) for the contract, and `Skills/` for three reusable
skills: [apex-verification](Skills/apex-verification/) for discovery,
verification, auditing and benchmarking,
[apex-design](Skills/apex-design/) for design systems, tokens, contrast and
visual evidence, and [apex-ecosystem](Skills/apex-ecosystem/) for native
platform capabilities, the capability policy, declared on-device models and the
authorization contracts that judge consent. Copy any of those directories into
`~/.claude/skills/` to install it for Claude Code.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). One rule above the rest: **do not report
a result you did not observe.**

```sh
swift build && swift test
# or, with no native toolchain:
./scripts/swift-docker.sh swift build && ./scripts/swift-docker.sh swift test
```

Security issues: [SECURITY.md](SECURITY.md). Do not open a public issue.

## Licence

[Apache License 2.0](LICENSE). See [NOTICE](NOTICE).

"APEX" is used as this project's name. No trademark search has been carried out
and no trademark rights are claimed. APEX is not affiliated with Apple Inc.,
Google LLC or JetBrains s.r.o.
