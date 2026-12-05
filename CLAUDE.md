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
2. **Describing an unrun check as fine.** Seven outcomes exist precisely so that
   `not_executed` cannot be rounded up. Quote the outcome, not a paraphrase.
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

Seven, and the split that matters is not an adapter: `ApexReporting` does not
depend on `ApexVerification`, so the module that renders evidence cannot run a
process.

```
ApexCore  ◀── ApexDiscovery ◀── ApexVerification ◀── ApexSwift, ApexKotlin ◀── ApexCLI
                     ▲                                                             │
                     └──────────────── ApexReporting ◀───────────────────────────── ┘
```

A check belongs in `ApexSwift` or `ApexKotlin`. Nothing in `ApexCore` or
`ApexVerification` may learn about a specific language, and a new ecosystem is a
new target plus one line in `Sources/ApexCLI/Adapters.swift`. Do not walk the
filesystem inside a check: discovery runs once, and a second walk is how a
source file gets counted twice.

## Before you say it works

- `swift build` clean, `swift test` green, with the executed count quoted. The
  normal state here is **272 tests passed, 4 skipped**, and those four skips are
  the Kotlin toolchain suite.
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

Three things are specifically not wanted next: a Rust, Go or TypeScript adapter
(two implementations are not enough experience to generalise the contract), an
Android or KMP check (both are discovered and verified not at all, and a
placeholder that returns success would be the worst possible change), and a
pinned container digest invented from a local image id (this host cannot
produce a registry digest; see ADR 0010).
