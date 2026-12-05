# Architecture

## Module graph

Dependencies run one way, with no cycles. A module exists only where it has an
implemented responsibility.

```
ApexCLI  ──▶ ApexReporting ──▶ ApexVerification ──▶ ApexDiscovery ──▶ ApexCore
   │              │                    │                   │              ▲
   └──────────────┴────────────────────┴───────────────────┴──────────────┘
                       (all may use ApexCore directly)
```

| Module | Responsibility | Knows nothing about |
| --- | --- | --- |
| `ApexCore` | Configuration, project location, process execution, redaction, the evidence schema, exit codes | Checks, reports, the CLI |
| `ApexDiscovery` | Read-only filesystem inventory and classification | Running anything |
| `ApexVerification` | Capability probing and the checks that produce evidence | How evidence is rendered or stored |
| `ApexReporting` | Persisting run records and rendering them | How checks work |
| `ApexCLI` | Argument parsing, help, terminal styling, command dispatch | Any business logic |

Two rules keep this honest:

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
ProjectScanner           read-only walk  ──▶ ProjectInventory
      │
      ▼
EnvironmentProbe         resolve tools, run version commands ──▶ EnvironmentReport
      │
      ▼
VerificationEngine       resolve the check selection (fails fast on a typo)
      │                  run checks sequentially, each via ProcessRunning
      ▼
[CheckEvidence]          one per check, on every path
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
structural, not a convention: `report` has no access to the engine.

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
| A verification check | `ApexVerification`, registered in `VerificationEngine.availableCheckIDs` |
| A field in the evidence | `ApexCore/Evidence.swift`, with the schema version considered |
| A new report format | `ApexReporting/ReportRenderer.swift` and `ReportFormat` |
| A discovery rule | `ApexDiscovery/ProjectScanner.swift` |
| A command or flag | `ApexCLI`, with help text in `Help.swift` |

A check that needs a new kind of subprocess behaviour extends
`ProcessInvocation`, rather than reaching for `Process` directly.
