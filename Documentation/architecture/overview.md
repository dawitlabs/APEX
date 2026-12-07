# Architecture

## Module graph

Dependencies run one way, with no cycles. A module exists only where it has an
implemented responsibility.

Fifteen targets, in fifteen declared layers. The graph below is not a
description: it is declared in `.apex/config.json` as 15 layers and 143
forbidden edges, derived from the manifest by
`scripts/generate-architecture-policy.sh` rather than hand-written, and
`arch.forbidden-import` and `arch.layer-cycle` are mandatory rules, so
`apex audit` on this repository fails on a crossing.

```
ApexCore ◀── ApexDiscovery ◀── ApexVerification ◀┐
                   ▲       ◀── ApexSentinel ◀────┼── ApexSwift, ApexKotlin ◀── ApexCLI
                   │            ▲   ▲        ◀── ApexEcosystem ◀────────────────────┤
                   │            │   │            ▲                                 │
                   │            │   │       ◀── ApexCertification ◀────────────────┤
                   │       ◀── ApexPerformance ◀── ApexBenchmark ◀──────────────────┤
                   │       ◀── ApexExperience ◀─── ApexDesign ◀─────────────────────┤
                   │                  ▲              ▲                             │
                   │       ◀───────── ApexAgent ◀────┴─────────────────────────────┤
                   │                  ▲                                            │
                   └────── ApexReporting ◀──────────────────────────────────────────┘
```

| Module | Responsibility | Knows nothing about |
| --- | --- | --- |
| `ApexCore` | The shared vocabulary: ecosystem, language, build system, component, capability; configuration, project location, process execution, redaction, the evidence schema, exit codes | Checks, reports, the CLI |
| `ApexDiscovery` | One read-only filesystem walk, component detection, source classification | Running anything |
| `ApexVerification` | Capability probing, the adapter contract and registry, the check context, structured test-report reading | Any particular language |
| `ApexSwift` | The Swift adapter: six checks | Kotlin, reporting, the CLI |
| `ApexKotlin` | The Kotlin adapter: four checks | Swift, reporting, the CLI |
| `ApexSentinel` | The rule engine, the policy, the bounded file reader, the lexer, thirteen rules | Running anything, and any particular adapter |
| `ApexExperience` | The interaction trace format, sixty-six invariants (27 interaction and media, 13 reliability, 26 networking), thirty-five derived metrics (18, 7, 10 over the same three), the contrast calculator, the accessibility evaluator, two rules | **How to run a process**, and what the application actually did |
| `ApexDesign` | Design tokens and their resolution, the nine contract areas, twelve checks and rules, five export renderers, screenshot evidence, the review record | **How to run a process**, and how anything looks |
| `ApexEcosystem` | Forty-one platform capability descriptors, the ten evidence levels, the bounded property-list and Android-manifest readers, the capability policy, the declared-model document, three rules | **How to run a process**, every platform version fact, and what a model contains |
| `ApexCertification` | The release-candidate schema, the four-stage policy, eighteen requirements, seven outcomes, waivers, the ZIP central-directory reader, the Mach-O reader, the Apple and Android artifact inspectors, the native verification plan | **How to run a process**, DEFLATE, binary property lists, binary `AndroidManifest.xml`, and anything a store would decide |
| `ApexPerformance` | Metrics, statistics, benchmark definitions and evidence, comparison, budgets, the evidence store, external import | **How to run a process** |
| `ApexBenchmark` | `posix_spawn` plus a blocking `wait4`, the host environment readers, the benchmark runner | Reporting, and any particular language |
| `ApexAgent` | The engineering context document and its freshness semantics, the checkpoint, the MCP protocol subset and its eleven read-only tools, the project-root scope, and the Claude Code and Codex installer | **How to run a process**, every AI provider, every credential, and how to reach any file outside the project root |
| `ApexReporting` | Persisting run records, rendering them, comparing two of them, rendering findings and benchmark evidence | How checks work, and **how to run a process** |
| `ApexCLI` | Argument parsing, help, terminal styling, command dispatch, composing the adapter registry | Any business logic |

The two adapters are siblings: neither can see the other, and neither is
reachable from reporting. Adding an ecosystem is a new target plus one line in
`Sources/ApexCLI/Adapters.swift`. There is no plugin loader and no runtime
registration ([ADR 0008](../decisions/0008-static-adapter-registry.md)).

Seven rules keep this honest:

- **Reporting cannot execute anything.** `ApexReporting` depends on `ApexCore`,
  `ApexDiscovery`, `ApexSentinel` and `ApexPerformance`, and on none of
  `ApexVerification`, `ApexBenchmark`, `ApexSwift` or `ApexKotlin`: the module
  that renders evidence does not link any module that spawns a process. That
  used to be a convention; the module graph now enforces it.
  `EnvironmentReport` lives in `ApexCore` to make it possible, and the
  performance layer was deliberately split in two so that adding benchmark
  rendering did not give this away
  ([ADR 0014](../decisions/0014-performance-module-split.md)).

- **The release gate cannot run a process.** `ApexCertification` depends on
  `ApexCore`, `ApexDiscovery`, `ApexSentinel` and `ApexEcosystem`, and on
  neither `ApexVerification` nor `ApexBenchmark`. So the module that decides
  whether a build may ship cannot build it, test it, sign it or hash it: the
  digests it judges are computed by the CLI and handed in as values, and the
  other engines' results arrive as an `ExternalEvidenceSummary` the CLI fills
  in from JSON reports the caller names. The gate is re-derivable anywhere from
  the candidate plus the policy, which is the point
  ([ADR 0021](../decisions/0021-certification-module-architecture.md)).

- **Neither policy nor performance evidence can run a process.**
  `ApexSentinel` and `ApexPerformance` are both below the modules that execute:
  a rule's `RuleContext` has no process runner, and a benchmark definition can
  be loaded, validated, compared and budgeted without linking the spawner. Both
  are architectural restrictions backed by the declared layer graph and a test,
  not compiler-enforced impossibilities
  ([ADR 0012](../decisions/0012-sentinel-rule-engine.md)).

- **No imported-evidence module can run a process either.**
  `ApexExperience`, `ApexDesign` and `ApexEcosystem` all sit below the
  executing modules, so an
  interaction trace and a design system are imported, bounded, validated and
  judged by code that cannot spawn anything. `ApexDesign` depends on
  `ApexExperience` for one reason: the contrast calculator and the
  accessibility standards already live there, and a second copy would be a
  second answer
  ([ADR 0017](../decisions/0017-design-module-architecture.md)).
  `ApexEcosystem` reaches the bounded XML reader through `ApexCore`, which is
  why that reader moved there: taking it from `ApexVerification` would have
  handed a capability detector a process runner
  ([ADR 0019](../decisions/0019-ecosystem-module-architecture.md)).

- **Nothing a coding agent can reach can run a process.** `ApexAgent` has the
  widest dependency list in the graph — every engine that judges — and links
  neither `ApexVerification` nor `ApexBenchmark`, and neither ecosystem
  adapter. So the MCP server has no build tool, no test tool and no benchmark
  tool to disable: the types that would spawn one are not in the module. The
  rule registry and the host capability arrive as values the CLI composes, for
  the same reason the certification gate's digests do. This is the whole of the
  authorization argument, and it is a dependency list rather than a flag
  ([ADR 0023](../decisions/0023-agent-authorization-boundary.md)).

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
| A platform capability | `ApexEcosystem/AppleCapabilities.swift` or `AndroidCapabilities.swift`. The `make` helper appends the limitations every descriptor must carry, including the one saying APEX states no OS version, so a descriptor cannot be added without them |
| A lifecycle or authorization invariant | `ApexExperience/InvariantCatalogue.swift` for the descriptor, `LifecycleVerifier.swift` for the evaluation, and a clause on the contract so it stays opt-in |
| A Markdown report section | the renderer's `[MarkdownLine]` accumulator. A `String` variable will not compile, which is the point; `\(raw:)` is the deliberate escape hatch and is meant to be grepped for |

A check that needs a new kind of subprocess behaviour extends
`ProcessInvocation`, rather than reaching for `Process` directly.
