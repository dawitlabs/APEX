# 0009 — Additive schema versioning, and never rewriting an owner's files

- Status: Accepted
- Date: 2026-12-05

## Context

Round 02 needed new fields in three persisted shapes: the configuration
(`.apex/config.json`), the project inventory, and the evidence bundle and run
record. Components, ecosystems, per-component policy, Kotlin settings and
source-language counts all had to be recorded.

Three options were available: break the schema and migrate files on read;
version every field; or add fields and read both versions.

A migration that rewrites a file on read is the dangerous one. APEX's own
contract says it does not modify the project it inspects, and a configuration
file is the owner's, often in version control, sometimes hand-edited with
comments about why a check is off.

## Decision

Schema changes are **additive**. Every field added in schema 2 is optional in
the decoder with a documented default:

- `ApexConfiguration`, `ProjectInventory`, `EvidenceBundle` and `RunRecord` all
  declare `currentSchemaVersion = 2` and `supportedSchemaVersions = [1, 2]`.
- A version 1 file decodes with the new fields at their defaults. Nothing
  fails, and nothing is inferred that the file did not say.
- A version APEX does not know is **refused by name**, not guessed at:
  `configuration schemaVersion 7 is not supported by APEX 0.1.0 (supports 2)`.
- **A file is never rewritten as a side effect of being read.** `apex init
  --force` is the only path that replaces a configuration, and it says so.
- Historical evidence is never upgraded. A record written at schema 1 stays at
  schema 1, renders, and compares.

The compatibility fixtures are not reconstructions. `Fixtures/SchemaVersion1/`
holds byte-for-byte copies of this repository's own `.apex/config.json` and of
`Examples/report-apex.json` as APEX 0.1.0 wrote them. This repository's own
configuration is still at schema 1 on purpose: it is the compatibility test
running every time anyone uses APEX on APEX.

## Consequences

Good:

- Upgrading APEX breaks no existing project, and no user has to run a
  migration command.
- Evidence gathered before the change stays comparable, which is the point of
  keeping it.
- A future schema is a clear error rather than a partial decode. A newer APEX
  wrote that file; an older one must not pretend to understand it.

Costs:

- Every schema-2 field is optional in the model even where it is always
  present in new files, so reading code must handle `nil`. In exchange, `nil`
  carries real information: *this run did not record that*.
- The decoder keeps version-1 defaulting logic indefinitely. Three custom
  `init(from:)` implementations exist for exactly this. They are small and
  tested against real version-1 files.
- A field can never change meaning, only be deprecated and replaced.

Revisit when: a change is genuinely not expressible additively. That is a new
ADR with a migration plan, a `--migrate` command that writes only when asked,
and a backup written first.
