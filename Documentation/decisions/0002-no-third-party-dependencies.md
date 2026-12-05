# 0002 — No third-party dependencies, including a CLI argument parser

- Status: Accepted
- Date: 2026-12-05

## Context

The obvious dependency for a CLI is `swift-argument-parser`. APEX's brief also
asks for minimal dependencies, reproducible verification and a documented
stance on supply-chain risk. These pull in opposite directions, so the trade
was made explicitly.

APEX's command surface is small and flat: five commands, each with an optional
path and a handful of flags. There are no nested subcommands, no shell
completions and no argument types beyond string, integer and boolean.

## Decision

Ship 0.1 with no third-party dependencies at all. Hand-write argument parsing
in `ApexCLI/CommandLineInput.swift`, roughly 80 lines, supporting `--flag`,
`--option value`, `--option=value`, short aliases and `--` as a positional
terminator.

Adding a dependency later requires an ADR superseding this one.

## Consequences

Good:

- `swift build` and `swift test` need no network. Verification runs in a
  `--network=none` container, which is what makes APEX's own results
  reproducible and is exactly the property it asks of others.
- No dependency graph to audit, pin or compromise. The supply-chain section of
  the threat model is short because there is nothing in it.
- No version-compatibility work between a parser release and a toolchain
  release.

Costs:

- Help text is maintained by hand in `Help.swift` and can drift from the
  parser. Mitigated by tests asserting each command's help exists and mentions
  its usage, and by unknown options being refused rather than ignored, which
  turns a drift into a visible error.
- No generated shell completions.
- Roughly 80 lines of parsing to own and test.

Rejected alternatives:

- **swift-argument-parser.** Genuinely better for a large command tree, and the
  right choice if APEX grows nested subcommands. At five flat commands its
  value does not pay for an offline-build regression.
- **Vendoring it.** Takes on the maintenance without the upstream fixes.

Revisit when: nested subcommands appear, or completions are requested.
