# Architecture

## Module graph

Dependencies run one way, with no cycles. A module exists only where it has an
implemented responsibility.

```
                 ┌──▶ ApexSwift  ──┐
ApexCLI  ────────┤                 ├──▶ ApexVerification ──▶ ApexDiscovery ──▶ ApexCore
   │             └──▶ ApexKotlin ──┘                                 │             ▲
   │                                                                 │             │
   └──▶ ApexReporting ────────────────────────────────────────────────┴─────────────┘
```

| Module | Responsibility | Knows nothing about |
| --- | --- | --- |
| `ApexCore` | The shared vocabulary: ecosystem, language, build system, component, capability; configuration, project location, process execution, redaction, the evidence schema, exit codes | Checks, reports, the CLI |
| `ApexDiscovery` | One read-only filesystem walk, component detection, source classification | Running anything |
| `ApexVerification` | Capability probing, the adapter contract and registry, the check context, structured test-report reading | Any particular language |
| `ApexSwift` | The Swift adapter: six checks | Kotlin, reporting, the CLI |
| `ApexKotlin` | The Kotlin adapter: four checks | Swift, reporting, the CLI |
| `ApexReporting` | Persisting run records, rendering them, comparing two of them | How checks work, and **how to run a process** |
| `ApexCLI` | Argument parsing, help, terminal styling, command dispatch, composing the adapter registry | Any business logic |

The two adapters are siblings: neither can see the other, and neither is
reachable from reporting. Adding an ecosystem is a new target plus one line in
`Sources/ApexCLI/Adapters.swift`. There is no plugin loader and no runtime
registration ([ADR 0008](../decisions/0008-static-adapter-registry.md)).

Three rules keep this honest:

- **Reporting cannot execute anything.** `ApexReporting` depends on `ApexCore`
  and `ApexDiscovery` only, so the module that renders evidence does not link
  the one that spawns processes. That used to be a convention; the module graph
  now enforces it. `EnvironmentReport` lives in `ApexCore` to make it possible.

- **Argument handling never reaches business logic.** `ApexCLI` parses and
  validates, then calls into typed APIs. `Commands` works on validated values.
- **The evidence schema lives in `ApexCore`,** so it cannot depend on discovery
  or verification. Where a report needs inventory or capability facts,
  `ApexCore` declares small summary types (`InventorySummary`,
  `CapabilitySummary`) that the upper modules fill in. The full
  `ProjectInventory` and `EnvironmentReport` are attached by `ApexReporting`'s
  `RunRecord`, which is allowed to know about both.

## Data flow of `apex verify`

```
ProjectLocation          validate the root, resolve it once
      │
      ▼
ApexConfiguration        load .apex/config.json, or defaults
      │
      ▼
ProjectScanner           ONE read-only walk  ──▶ ProjectInventory
      │                  ComponentDetector assigns each source to one component
      ▼
EnvironmentProbe         resolve tools, run version commands ──▶ EnvironmentReport
      │
      ▼
VerificationEngine       resolve the check selection (fails fast on a typo)
      │                  resolve the component scope (refuses an ambiguous monorepo)
      │                  for each check × component: ask the registry for its
      │                  adapter, build a CheckContext, run it
      ▼
[CheckEvidence]          one per check per component, on every path
      │
      ▼
EvidenceBundle ─▶ RunRecord ─▶ EvidenceStore.save()  .apex/evidence/run-*.json
      │
      ▼
ReportRenderer           terminal / JSON / Markdown
      │
      ▼
ApexExitCode             worst outcome decides
```

`apex report` enters at `EvidenceStore.load()` and runs no verification. That is
structural, not a convention: `ApexReporting` does not link the engine.
`apex diff` enters at the same point, loads two records and compares them.

Discovery runs **once** for the whole repository, which is the reason two
adapters cannot count the same source file twice. A check that walked the tree
again would be the easy way to reintroduce that bug, so no check does:
`CheckContext` hands each one the files in its scope through
`inventory.absoluteSourcePaths(root:includeTests:language:componentID:)`.

## The process-execution seam

Everything that runs a subprocess goes through one protocol:

```swift
public protocol ProcessRunning: Sendable {
    func run(_ invocation: ProcessInvocation) async throws -> ProcessResult
}
```

`SystemProcessRunner` is the real implementation. Tests inject
`FakeProcessRunner`, which is how outcome classification is tested
deterministically, including cases that are awkward to produce for real such as
a timed-out run or truncated output. The authorization tests inject a runner
that records an issue if it is ever called, which proves an unauthorized check
runs no process at all rather than merely reporting that it did not.

Design points, each for a reason in the threat model:

- No shell: an executable path plus an argument array.
- Output to files, not pipes: a large-output deadlock is impossible.
- `Process` is not `Sendable`, so it is confined to a lock-guarded box, and the
  continuation is resumed exactly once through a claim flag.
- Timeout and cancellation both terminate then kill, and are reported.

## Concurrency

The package builds in Swift 6 language mode with complete concurrency checking.
Evidence, configuration and inventory types are `Sendable` value types, which is
what lets checks run concurrently and results be collected without locks.

Parallelism is deliberately small. The syntax check runs a bounded number of
compilers using a task group refilled as each finishes; builds and test runs are
sequential. APEX is expected to run on a developer's machine while they are
using it.

## Where to add things

| Adding | Goes in |
| --- | --- |
| A check for an existing ecosystem | that ecosystem's adapter module, declared in its `checks` |
| A whole ecosystem | a new `ApexX` target, plus one line in `ApexCLI/Adapters.swift`. The guide is [adapter-development.md](../guides/adapter-development.md) |
| A field in the evidence | `ApexCore/Evidence.swift`, additively, per [ADR 0009](../decisions/0009-additive-schema-versioning.md) |
| A new report format | `ApexReporting/ReportRenderer.swift` and `ReportFormat` |
| A discovery rule | `ApexDiscovery/EcosystemSignatures.swift` for the table, `ComponentDetector` for what it means |
| A comparison rule | `ApexReporting/EvidenceDiff.swift` |
| A command or flag | `ApexCLI`, with help text in `Help.swift`; the check list there is generated from the descriptors |

A check that needs a new kind of subprocess behaviour extends
`ProcessInvocation`, rather than reaching for `Process` directly.
