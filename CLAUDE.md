# CLAUDE.md

The engineering contract for this repository is **[AGENTS.md](AGENTS.md)**. Read
it before changing anything. This file adds only what is specific to Claude
Code.

## Start here

```sh
./scripts/swift-docker.sh swift build        # no native Swift on the dev host
./scripts/swift-docker.sh swift test         # ~80-120s; it builds real fixtures
./scripts/swift-docker.sh .build/debug/apex verify /workspace --checks all --allow-manifest
```

There is no native toolchain on the development host. Everything compiles and
runs inside the pinned `swift:6.1` container, and the repository is mounted at
`/workspace`. A binary built there will not run on the host:

```
error while loading shared libraries: libswiftSwiftOnoneSupport.so: cannot open shared object file
```

That is expected. See
[Documentation/development/building.md](Documentation/development/building.md).

## The five mistakes to avoid in this repository

1. **Reporting a test run you did not read.** `swift test` prints `Executed N
   tests` three times per suite in XCTest and once more for Swift Testing.
   Never sum every occurrence, and never read exit 0 as a passing suite.
2. **Describing an unrun check as fine.** Seven check outcomes and eight rule
   outcomes exist precisely so that `not_executed` cannot be rounded up. Quote
   the outcome, not a paraphrase. In an audit, `skipped` usually means the
   policy never enabled the rule: that rule established nothing.
3. **Writing documentation ahead of the code.** Every example in `README.md` and
   `Examples/` is captured from the built binary by
   `scripts/generate-examples.sh`, which also splices the README's blocks
   between their `<!-- apex:example ... -->` markers. Regenerate them; do not
   hand-edit them, and do not invent output.
4. **Calling an uncompiled example compiled.** `Examples/instrumentation/`
   holds two native sketches that have **never been built** on this host —
   there is no Xcode, no iOS SDK, no `kotlinc`, no Gradle, no JVM. The portable
   producer lives in `Tests/ApexTests/PortableProducerExample.swift` precisely
   so that the one claim of execution can be true, and four tests drive it.
5. **Writing "works" where the truth is "implemented".** The Kotlin adapter
   compiles, is unit-tested, and its toolchain-dependent checks have never run
   on this host: there is no `kotlinc` and no Gradle anywhere, and the
   `swift:6.1` container the suite runs in has no JVM either — the development
   host does have a JDK on `PATH`, which is the one asymmetry, and it buys
   nothing without a Kotlin compiler. Four
   tests are `.enabled(if: kotlinToolchainAvailable)` and report as skipped.
   Read [ADR 0010](Documentation/decisions/0010-kotlin-toolchain-strategy.md)
   before writing a sentence about Kotlin verification.

## The targets

Twelve. Five splits matter, and none is an adapter: `ApexReporting` does not
depend on `ApexVerification` or `ApexBenchmark`, so the module that renders
evidence cannot run a process; `ApexSentinel` does not either, so the engine
that evaluates policy rules cannot run one; `ApexPerformance` does not, so
a benchmark can be loaded, validated, compared and budgeted by code that cannot
spawn anything; and `ApexExperience` does not, so an interaction trace can be
imported, bounded, validated, measured and judged by code that cannot spawn
anything either; and `ApexDesign` does not, so a design system can be parsed,
resolved, audited, exported and compared by code that cannot spawn anything
either. `ApexBenchmark` is the only module that spawns and reaps.

A rule's `RuleContext` carries no process runner at all. That is an
architectural restriction, not an impossibility: Foundation is importable and
`ApexCore` holds `SystemProcessRunner`, so the enforcement is the layer graph
plus a test asserting no Sentinel source names a process type
([ADR 0012](Documentation/decisions/0012-sentinel-rule-engine.md)). Say it that
way round.

```
ApexCore ◀── ApexDiscovery ◀── ApexVerification ◀┐
                   ▲       ◀── ApexSentinel ◀────┼── ApexSwift, ApexKotlin ◀── ApexCLI
                   │       ◀── ApexPerformance ◀── ApexBenchmark ◀──────────────────┤
                   │       ◀── ApexExperience ◀─── ApexDesign ◀─────────────────────┤
                   │                  ▲                                            │
                   └────── ApexReporting ◀──────────────────────────────────────────┘
```

This graph is enforced, not described: `.apex/config.json` declares it as
twelve layers and 89 forbidden edges — derived from the manifest by
`scripts/generate-architecture-policy.sh`, not hand-written —
`arch.forbidden-import` and
`arch.layer-cycle` are mandatory, and `apex audit` fails the gate on a
crossing. Run it before claiming a dependency change is clean.

`ApexExperience` is the one module that reads evidence APEX did not produce.
Five things follow, and getting any of them wrong is the characteristic mistake
here: **every import rewrites the effective provenance to `imported`** and keeps
the producer's claim; **an emitted event is never proof of physical output**, so
a haptic event is a request and a readiness callback is a callback; **every
invariant is opt-in**, so absence of a finding is not a pass and five outcomes
exist that are not one; **every derived number is `trace_derived` /
`interaction_trace`** and cannot be compared with a host-process measurement;
and **a metric the events cannot yield is `unavailable` with the missing event
named, never zero**. Read
[ADR 0016](Documentation/decisions/0016-interaction-evidence-module.md) and
[Documentation/experience/limitations.md](Documentation/experience/limitations.md)
before writing a sentence about what a trace establishes. APEX's own repository
declares no `.apex/experience.json`, because it has no interactions: both
Experience rules correctly report `not_applicable` on it, and the demonstration
lives in `Fixtures/InteractionProject`, whose audit genuinely fails.

`ApexDesign` is the other module that reads evidence APEX did not produce, and
its own characteristic mistake is overstating what a declaration establishes.
**APEX renders nothing**: no screen, no image, no simulator, no device, no
assistive technology, so every design verdict is arithmetic over declarations
in files. **There is no score**, and nothing aggregates
([ADR 0017](Documentation/decisions/0017-design-module-architecture.md)).
**Nothing defaults**: an unresolved token has no value, never black, white or
zero. **No unit converts**: `pt`, `dp`, `sp`, `px` and `rem` are comparable
only with themselves, and an export excludes a unit the target's platform does
not have rather than converting it. **A defect is not an observation**: an
off-grid spacing token, a theme overriding a brand colour, a component with no
state owner, a motion declaration silent about reduced motion and a Dynamic
Type claim from a point value are observations, and they never fail a command.
**No image is decoded**: comparison is capture metadata plus the SHA-256 of
the bytes, `--pixel` reports `pixel_comparison_unsupported`, and a pixel
difference is not a regression
([ADR 0018](Documentation/decisions/0018-visual-comparison-boundary.md)). Only
the plain Swift export target has ever been compiled; SwiftUI, Kotlin and
Compose output says in its own header that it has not. Read
[Documentation/design/limitations.md](Documentation/design/limitations.md)
before writing a sentence about what an audit establishes. APEX declares no
`.apex/design.json`, so all twelve Design rules report `not_applicable` on it;
`Fixtures/DesignSystemProject` is the clean demonstration and
`Fixtures/BrokenDesignSystem` the failing one.

Nothing universal is shipped here and nothing should be added: no haptic
strength score, no spring constants, no touch-target minimum, no rule that a
frame over 16.67 ms was dropped, and no parser for a native trace format.
Refresh rates vary, Apple and Material and WCAG disagree on target size in
units that do not convert, and a guessed binary parser produces confident
numbers that are wrong.

The human half of design is part of the product, not a gap in it: thirteen
review questions with a verdict each and no number anywhere
([Documentation/design/visual-review.md](Documentation/design/visual-review.md)).
Do not add a score, a weighting or an aggregate to it, and do not ship a
universal design value — no haptic strength, no spring constant, no
touch-target minimum beyond the published standards, no type scale, no spacing
step and no PNG decoder.

A check belongs in `ApexSwift` or `ApexKotlin`. So does an ecosystem-specific
rule. Nothing in `ApexCore`, `ApexVerification`, `ApexSentinel`,
`ApexPerformance` or `ApexBenchmark` may learn about a specific language, and a new ecosystem is a new target plus one line in
`Sources/ApexCLI/Adapters.swift` — which composes both the adapters and the
rule registry. Do not walk the filesystem inside a check or a rule: discovery
runs once, and a second walk is how a source file gets counted twice. A rule
reads files through the `ProjectFileReader` its context gives it, which is
bounded and refuses anything outside the project root.

## Before you say it works

- `swift build` clean, `swift test` green, with the executed count quoted. Be
  precise about which count: Swift Testing's summary counts **registered**
  tests, so `N tests passed` with four Kotlin toolchain tests excluded by
  `.enabled(if:)` means N registered and N minus 4 executed. Quote both.
- For a change to Sentinel, to the performance engine or to the design engine,
  `./scripts/mutation-tests.sh` as well. It breaks each of forty
  guards — six in Sentinel, eight in Velocity and Efficiency, eleven in
  Experience, eight in Design, four in Ecosystem, one in the Markdown
  boundary and one in the spawner — and fails if the suite
  does not go red. It is also the thing that caught my own harness reporting
  "caught" while every filter selected nothing, and in Round 04 it refused a
  performance mutation that did not compile, so read its output rather than its
  exit code alone.
- The specific behaviour exercised through the real CLI, not only through a
  unit test. `./scripts/generate-examples.sh` is the fastest way to see the CLI
  surface for real, and it is what caught the status-line, classification and
  grammar defects in this round.
- A claim about the environment checked with `apex doctor`, not assumed.
- Any limitation stated plainly.

If a gate has never failed, make it fail once before trusting it. The
zero-test rule has a documented negative control in
[building.md](Documentation/development/building.md#negative-controls); use the
same approach for a new gate.

## Skills

Two, each a directory with `SKILL.md` carrying YAML frontmatter with `name` and
`description`, which is the installed skill layout:

- `Skills/apex-verification/` — discovering, verifying, auditing and
  benchmarking a Swift or Kotlin project.
- `Skills/apex-design/` — the design system: tokens, contrast, contracts,
  exports and visual evidence, with the automated half kept separate from the
  human one.

Install either by copying the directory into `~/.claude/skills/`.

## Scope discipline

This repository is pre-1.0 and deliberately narrow. Before adding anything, read
`Documentation/decisions/` — several attractive features are already decided
against, with reasons: no dependencies, no plugin system, no LLM client, no
overall score, no runtime adapter discovery. Reversing one of those is a new
ADR, not an edit.

For Sentinel specifically: a rule's worth is its evidence, not its existence.
Fifteen rules with stated limitations beat fifty heuristics, and
[ADR 0013](Documentation/decisions/0013-lexical-source-analysis-boundary.md)
already records which attractive rules were deferred and why — force unwrapping
(`!` is ambiguous without types), concurrency escape hatches (Round 04), and
sensitive logging (needs taint analysis). Do not add a rule that reports a
`potentialRisk` a reader cannot act on, and never weaken a rule to make this
repository's own audit green.

For Velocity and Efficiency: a number APEX did not measure is not reported as
one, and a host measurement is never described as a device, app, frame, battery
or thermal measurement
([ADR 0015](Documentation/decisions/0015-host-process-measurement-boundary.md)).
APEX ships no budgets for anybody's project; this repository's own sixteen were
derived from two measured runs, and the derivation and its confounds are in
[Documentation/performance/measurements.md](Documentation/performance/measurements.md).
Do not quote the −45.9% that `apex benchmark compare` printed for the audit
benchmark as the effect of the change: about half of it was the machine being
faster that afternoon, which that file explains and quantifies.

Three things are specifically not wanted next: a Rust, Go or TypeScript adapter
(two implementations are not enough experience to generalise the contract), an
Android or KMP check (both are discovered and verified not at all, and a
placeholder that returns success would be the worst possible change), and a
pinned container digest invented from a local image id (this host cannot
produce a registry digest; see ADR 0010).
