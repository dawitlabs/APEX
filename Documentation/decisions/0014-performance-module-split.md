# 0014 — Two performance targets, because the module that renders evidence must not be able to run a process

- Status: Accepted
- Date: 2026-12-05

## Context

Round 04 adds benchmarking: APEX needed to measure a command's wall-clock time,
CPU time and peak memory, summarize the samples, compare two runs, enforce
budgets and render all of it.

The obvious shape is one `ApexPerformance` target holding all of it. The
repository already has two splits that exist for the same reason and that this
would have broken:

- `ApexReporting` does not depend on `ApexVerification`, so the module that
  renders evidence cannot run a process.
- `ApexSentinel` does not depend on `ApexVerification` either, so a policy rule
  cannot run one. A rule's `RuleContext` carries no process runner.

A single performance target would have to be a dependency of `ApexReporting`,
because the terminal, Markdown and JSON renderings of a benchmark run live
there. That would put a `posix_spawn` call inside the reporting layer's
transitive closure, and the invariant above would be gone: not broken by a
future mistake, but given away in this round.

## Decision

Two targets.

**`ApexPerformance`** is the domain: metrics and their descriptors, measurement
provenance and scope, statistics, benchmark definitions, benchmark evidence,
comparison, budgets, the evidence store and the external-import reader. It
depends on `ApexCore` and `ApexDiscovery`. It executes nothing. It holds no
`Process`, no `posix_spawn` and no `system`.

**`ApexBenchmark`** is the only module that spawns and reaps: `BenchmarkSpawner`
(`posix_spawn` plus a blocking `wait4`), `HostEnvironment` (the `/proc` and
cgroup readers) and `BenchmarkRunner`. It depends on `ApexCore`,
`ApexDiscovery` and `ApexPerformance`. Nothing but `ApexCLI` depends on it.

`ApexReporting` therefore gains `ApexPerformance` and not `ApexBenchmark`, and
the invariant holds by construction rather than by care.

The declared architecture in `.apex/config.json` records both targets as layers,
which took the graph from 8 layers and 33 forbidden edges to 10 and 59.
`arch.forbidden-import` and `arch.layer-cycle` are mandatory rules, so
`apex audit` on this repository fails if either dependency is ever added.

## Consequences

- A benchmark definition can be read, validated, compared and budgeted by code
  that cannot execute anything. `apex benchmark inspect`, `compare` and `gate`
  never touch `ApexBenchmark`.
- Two targets rather than one is two more entries in `Package.swift` and two
  more layers to declare. That cost is paid once.
- The split makes the authorization boundary legible: the flag
  `--allow-benchmark-execution` is checked in `ApexBenchmark`, and the only
  module that could ignore it is the only module that can spawn.

## Alternatives rejected

**One target.** Rejected for the reason above: it ends the reporting layer's
inability to run a process.

**Put the runner in `ApexVerification`.** `ApexVerification` is the check
contract: adapters, check outcomes, authorization for manifest, build and test
execution. A benchmark is not a check — it produces samples and statistics, not
a `CheckOutcome` — and `ApexReporting` must not depend on `ApexVerification`,
so the renderer would still have been stuck.

**Reuse `SystemProcessRunner` from `ApexCore` instead of a new spawner.**
`SystemProcessRunner` uses Foundation's `Process`, which reaps the child itself.
By the time it returns, the child's `rusage` is gone: there is no supported way
to ask Foundation for the CPU time or peak RSS of the process it just waited on,
and `getrusage(RUSAGE_CHILDREN)` is cumulative over every child the process has
ever reaped, with `ru_maxrss` a maximum rather than a sum, so differencing it
across one invocation is invalid arithmetic. `ApexCore`'s runner stays exactly as
it is, and is still used to *resolve* an executable on `PATH`; the measured
spawn is separate and deliberate.
