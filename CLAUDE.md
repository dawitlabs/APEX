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

## The four mistakes to avoid in this repository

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
4. **Writing "works" where the truth is "implemented".** The Kotlin adapter
   compiles, is unit-tested, and its toolchain-dependent checks have never run
   on this host: there is no `kotlinc`, no Gradle and no JVM on `PATH`. Four
   tests are `.enabled(if: kotlinToolchainAvailable)` and report as skipped.
   Read [ADR 0010](Documentation/decisions/0010-kotlin-toolchain-strategy.md)
   before writing a sentence about Kotlin verification.

## The targets

Eight. Two splits matter, and neither is an adapter: `ApexReporting` does not
depend on `ApexVerification`, so the module that renders evidence cannot run a
process; and `ApexSentinel` does not either, so the engine that evaluates
policy rules cannot run one. A rule's `RuleContext` carries no process runner
at all.

```
ApexCore ◀── ApexDiscovery ◀── ApexVerification ◀┐
                   ▲      ◀── ApexSentinel ◀─────┼── ApexSwift, ApexKotlin ◀── ApexCLI
                   └────────── ApexReporting ◀───┘                                 │
                                    ▲                                              │
                                    └──────────────────────────────────────────────┘
```

This graph is enforced, not described: `.apex/config.json` declares it as
eight layers and 33 forbidden edges, `arch.forbidden-import` and
`arch.layer-cycle` are mandatory, and `apex audit` fails the gate on a
crossing. Run it before claiming a dependency change is clean.

A check belongs in `ApexSwift` or `ApexKotlin`. So does an ecosystem-specific
rule. Nothing in `ApexCore`, `ApexVerification` or `ApexSentinel` may learn
about a specific language, and a new ecosystem is a new target plus one line in
`Sources/ApexCLI/Adapters.swift` — which composes both the adapters and the
rule registry. Do not walk the filesystem inside a check or a rule: discovery
runs once, and a second walk is how a source file gets counted twice. A rule
reads files through the `ProjectFileReader` its context gives it, which is
bounded and refuses anything outside the project root.

## Before you say it works

- `swift build` clean, `swift test` green, with the executed count quoted. The
  normal state here is **399 tests passed**, plus the four Kotlin toolchain
  tests that `.enabled(if:)` excludes on a host without `kotlinc`.
- For a change to Sentinel, `./scripts/mutation-tests.sh` as well. It breaks
  each of six guards and fails if the suite does not go red. It is also the
  thing that caught my own harness reporting "caught" while every filter
  selected nothing, so read its output rather than its exit code alone.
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

## Skill

`Skills/apex-verification/SKILL.md` is a reusable skill for discovering and
verifying a Swift project with APEX. Its format was checked against the
installed skill layout: `SKILL.md` with YAML frontmatter carrying `name` and
`description`. Install it by copying the directory into `~/.claude/skills/`.

## Scope discipline

This repository is pre-1.0 and deliberately narrow. Before adding anything, read
`Documentation/decisions/` — several attractive features are already decided
against, with reasons: no dependencies, no plugin system, no LLM client, no
overall score, no runtime adapter discovery. Reversing one of those is a new
ADR, not an edit.

For Sentinel specifically: a rule's worth is its evidence, not its existence.
Thirteen rules with stated limitations beat fifty heuristics, and
[ADR 0013](Documentation/decisions/0013-lexical-source-analysis-boundary.md)
already records which attractive rules were deferred and why — force unwrapping
(`!` is ambiguous without types), concurrency escape hatches (Round 04), and
sensitive logging (needs taint analysis). Do not add a rule that reports a
`potentialRisk` a reader cannot act on, and never weaken a rule to make this
repository's own audit green.

Three things are specifically not wanted next: a Rust, Go or TypeScript adapter
(two implementations are not enough experience to generalise the contract), an
Android or KMP check (both are discovered and verified not at all, and a
placeholder that returns success would be the worst possible change), and a
pinned container digest invented from a local image id (this host cannot
produce a registry digest; see ADR 0010).
