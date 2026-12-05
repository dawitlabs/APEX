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

## The three mistakes to avoid in this repository

1. **Reporting a test run you did not read.** `swift test` prints `Executed N
   tests` three times per suite in XCTest and once more for Swift Testing.
   Never sum every occurrence, and never read exit 0 as a passing suite.
2. **Describing an unrun check as fine.** Seven outcomes exist precisely so that
   `not_executed` cannot be rounded up. Quote the outcome, not a paraphrase.
3. **Writing documentation ahead of the code.** Every example in `README.md` is
   captured from the built binary. Regenerate it; do not hand-edit it, and do
   not invent output.

## Before you say it works

- `swift build` clean, `swift test` green, with the executed count quoted.
- The specific behaviour exercised through the real CLI, not only through a
  unit test.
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
overall score. Reversing one of those is a new ADR, not an edit.
