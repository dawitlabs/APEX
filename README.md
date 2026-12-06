# APEX

**Advanced Platform Engineering & Excellence** — a verification-first toolkit
for Swift and Kotlin projects.

APEX answers one question honestly: *what has actually been verified about this
project?*

- Apache-2.0 · version 0.1.0 · written in Swift 6.1 · runs on Linux and macOS
- Verifies **Swift** and **Kotlin/JVM**; inventories Android, Kotlin
  Multiplatform and mixed repositories
- No third-party dependencies · no network calls · no telemetry · no AI required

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

Twenty-four invariants over the lifecycle — a gesture that commits after being
cancelled, an operation completing at a superseded generation, two holders of an
exclusive resource, a playback session started by a stale readiness callback —
plus eighteen derived metrics and WCAG 2.2 contrast arithmetic.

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
error: this command requires --file <path to an APEX interaction trace>. .apex/experience.json declares 4: `apex audit` evaluates all of them, and --file reports on one.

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
Status:   FAILED  (1 new finding, 1 rule clean, 6 incomplete)

Findings
  CRITICAL     1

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
      4 declared trace(s) are present, parse, carry no structural defect and are claimed by a contract
      inspected 5 files
  FINDINGS      experience.lifecycle-violation
      1 lifecycle violation(s) across 4 trace(s)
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
  - 1 new finding at or above the 'medium' threshold

Cost
  30 rule evaluations over 0 source files in scope
  read 5 files, 29919 bytes, in <duration>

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
values.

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
- A declared SHA-256 is validated for shape only. APEX does not recompute it, so a digest that is well formed and wrong is indistinguishable here from one that is right.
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
Running 10 checks: swift.syntax, swift.typecheck, swiftpm.manifest, swiftpm.build, swiftpm.test, apple.sdk, kotlin.gradle.wrapper, kotlin.compile, kotlin.gradle.compile, kotlin.gradle.test
Scope: swiftpm:.

APEX 0.1.0 — verification report
Project:  APEX (<project>)
Host:     Linux x86_64
Run:      <run-id> at <timestamp>
Revision: <revision>
Status:   PASSED  (3 passed, 4 skipped, 1 unsupported, 2 not_executed; 7 established nothing)

Project inventory
  kinds:              android_application, android_library, gradle_build, java_jvm_module, kotlin_jvm_module, kotlin_multiplatform_module, swift_package
  components:         13
    gradle:Fixtures/AndroidLikeProject gradle_build (kotlin, 0 sources)
    gradle:Fixtures/AndroidLikeProject/app android_application (kotlin, 3 sources)
    gradle:Fixtures/AndroidLikeProject/core android_library (kotlin, 1 sources)
    gradle:Fixtures/GradleJavaOnlyProject java_jvm_module (no adapter, 1 sources)
    gradle:Fixtures/KMPLikeProject     kotlin_multiplatform_module (kotlin, 4 sources)
    gradle:Fixtures/KotlinOnlyProject  kotlin_jvm_module (kotlin, 2 sources)
    gradle:Fixtures/MixedRepository/android gradle_build (kotlin, 0 sources)
    gradle:Fixtures/MixedRepository/android/app android_application (kotlin, 2 sources)
    swiftpm:.                          swift_package (swift, 173 sources)
    swiftpm:Fixtures/FailingTestsPackage swift_package (swift, 3 sources)
    swiftpm:Fixtures/MixedRepository   swift_package (swift, 2 sources)
    swiftpm:Fixtures/SamplePackage     swift_package (swift, 3 sources)
    swiftpm:Fixtures/ZeroTestsPackage  swift_package (swift, 2 sources)
  production sources: 135
  test sources:       55  (files, not tests)
  unclassified:       6
  manifests:          23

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
      All 167 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE).
      files: 167 discovered, 167 attempted, 167 passed, 0 failed, 0 skipped

  PASS  swift.typecheck [swiftpm:.] — Swift type check
      1 group type-checked with Swift version 6.1.3 (swift-6.1.3-RELEASE). 14 of 167 discovered Swift files were type-checked; 153 were skipped with a reason recorded.
      files: 167 discovered, 14 attempted, 14 passed, 0 failed, 153 skipped

  PASS  swiftpm.manifest [swiftpm:.] — Swift package manifest evaluation
      Manifest declares 13 targets (ApexBenchmark, ApexCLI, ApexCore, ApexDesign, ApexDiscovery, ApexEcosystem, ApexExperience, ApexKotlin, ApexPerformance, ApexReporting, ApexSentinel, ApexSwift, ApexVerification) and 1 test target (ApexTests).

  NOT RUN  swiftpm.build [swiftpm:.] — Swift package build
      Building runs project-controlled code (manifest, plugins, build tools) and was not authorized.

  NOT RUN  swiftpm.test [swiftpm:.] — Swift package tests
      Running tests executes project-controlled code and was not authorized.
      tests: unknown executed, unknown failed
             44 test source files discovered (files, not tests)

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

39 recorded limitations are hidden; run with --verbose or read the JSON report.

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
Running 10 checks: swift.syntax, swift.typecheck, swiftpm.manifest, swiftpm.build, swiftpm.test, apple.sdk, kotlin.gradle.wrapper, kotlin.compile, kotlin.gradle.compile, kotlin.gradle.test
Scope: gradle:.

APEX 0.1.0 — verification report
Project:  KotlinOnlyProject (<project>)
Host:     Linux x86_64
Run:      <run-id> at <timestamp>
Status:   PASSED  (1 passed, 6 skipped, 1 unsupported, 2 not_executed; 9 established nothing)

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

23 recorded limitations are hidden; run with --verbose or read the JSON report.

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
| [Decisions](Documentation/decisions/) | Twenty ADRs, including why there are no dependencies, no score, no plugin system, no platform version figures and no model parser |
| [Building](Documentation/development/building.md) | Native and container workflows, the test suite, negative controls, the mutation table |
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
