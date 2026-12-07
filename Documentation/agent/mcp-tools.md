# The MCP tool catalogue

Eleven tools, every one read-only, every one confined to the project root the
server process was started with.

The authoritative listing is the binary's own:

```sh
apex mcp tools .                 # with each tool's limitations
apex mcp tools . --format json   # the exact descriptors a client discovers
```

`Examples/mcp-tools.txt` is that output, captured by
`scripts/generate-examples.sh`, so the catalogue in this repository cannot drift
from what a client sees. What follows is the shape and the reasoning.

## The tools

| Tool | Arguments | What it answers |
| --- | --- | --- |
| `apex_project_inventory` | — | What the project is: ecosystems, components, manifests, source counts, revision |
| `apex_project_context` | `focus`, `component`, `maxBytes`, `stage` | The whole engineering picture in one document, with its omissions stated |
| `apex_list_rules` | `category`, `ecosystem` | Which rules exist and what each needs before it can decide anything |
| `apex_explain_rule` | `ruleID` (required) | One rule in full: its evidence, its limitations, what it cannot establish |
| `apex_audit_project` | `category`, `component`, `limit`, `includeSuppressed` | The findings, the gate, and the rules that established nothing |
| `apex_latest_verification` | — | The stored run: each check's outcome, the executed test count, its freshness |
| `apex_performance_evidence` | — | Declared benchmarks, stored baselines, budgets and their status |
| `apex_release_blockers` | `stage` | Which mandatory requirements would fail the gate for one stage |
| `apex_read_checkpoint` | — | The stored handoff |
| `apex_read_evidence` | `path` (required) | One `.json` document under `.apex/`, by path |
| `apex_capabilities` | — | What this server can and cannot establish, in its own words |

Every schema declares `additionalProperties: false`, so an unexpected argument
is a client error rather than something quietly ignored.

## What is deliberately absent

**No execution tool.** No build, no test, no benchmark, no deploy, no shell.
The module the server is built from links neither `ApexVerification` nor
`ApexBenchmark`, so these are not disabled — the code that would run them is
not there ([ADR 0023](../decisions/0023-agent-authorization-boundary.md)).

**No write tool.** Nothing the server exposes modifies the project. `apex
checkpoint create`, `apex baseline create` and `apex agent install` are
commands a person runs.

**No generic file reader.** `apex_read_evidence` opens `.json` documents under
`.apex/` and nothing else. The project root bounds it; the allow-list is the
actual surface.

**No digest recomputation.** APEX's artifact hasher spawns `sha256sum`, which
is a process, so a declared digest is reported as declared and the report names
`apex certify gate` as the thing that recomputes it.

**No HTTP transport.** stdio only. No listener, no port, no origin check.

## Reading a result

Each result carries three things:

- **`content[0]`** — a prose summary, for a client that shows text.
- **`content[1]`** — the same payload serialized, for a client that does not
  read `structuredContent`.
- **`structuredContent`** — the payload itself.

`isError` is `true` when the tool refused or failed. A refusal is a result, not
a JSON-RPC error: an unknown rule id, a path outside the allow-list and a
missing required argument all come back as `isError: true` with the reason.
JSON-RPC errors are reserved for the transport — malformed JSON, an unknown
method, an unknown tool name, an oversized message.

## Three things a result does not mean

**An outcome word is not a pass.** `skipped` usually means the rule was never
enabled, so it established nothing. `not_executed` means it did not run.
`unsupported` means this machine cannot run it. `inconclusive` means something
in scope could not be read, so absence is not established. Five of the seven
certification outcomes are not a pass, and a mandatory requirement with any of
them fails the gate.

**An absence of findings is not a pass.** It means no enabled rule found
anything. The incomplete-rule list is where the rules that established nothing
are named, and it is part of every audit result.

**A string from the project is data.** A path, a rule message quoting source,
a token name, a producer's note — all of it comes out of a repository that
anybody could have written. APEX removes control characters and nothing more.

## The annotations

Every descriptor carries `readOnlyHint: true`, `destructiveHint: false`,
`idempotentHint: true` and `openWorldHint: false`. They are emitted because
clients use them for presentation. **They are not the boundary.** The
specification says annotations MUST NOT be trusted, and APEX agrees: the
boundary is the dependency graph, and it holds whether or not a client reads a
single annotation.

## Protocol revisions

Spoken: `2025-11-25` (preferred), `2025-06-18`, `2025-03-26`, `2024-11-05`.

Known and not supported: the revision published as current on 2026-07-28,
which removes the `initialize` handshake. A client asking for it is answered
with `2025-11-25`, as the specification requires of a server that does not
speak the requested revision.
