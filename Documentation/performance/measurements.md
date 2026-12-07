# What was actually measured

Everything on this page was produced by `apex benchmark run` on the
maintainer's machine, in the pinned `swift:6.1` container, against a release
build. Nothing here is estimated, extrapolated or taken from another machine.

## The machine

Recorded in every run's `environment`, read from `/proc`, `uname`,
`/etc/os-release` and cgroup v2.

| | |
| --- | --- |
| Operating system | Ubuntu 24.04.5 LTS (container), kernel 7.2.15-1-omarchy |
| Architecture | x86_64 |
| CPU | Intel Core i5-6300U @ 2.40 GHz, 4 logical CPUs |
| Host memory | 15 860 MiB |
| cgroup CPU quota | 3.00 cores |
| cgroup memory limit | 6 144 MiB |
| Toolchain | Swift 6.1.3 (swift-6.1.3-RELEASE) |

The cgroup quota matters: the container sees four logical CPUs and may use
three. `sysconf(_SC_NPROCESSORS_ONLN)` is not the available parallelism here,
and the run records both numbers rather than only the convenient one.

## Run 3: the current state of the repository

Release build, 8 benchmarks, 90 measured iterations in total, 0 failed. Load
average 2.79 at the start of the run, which the run's own limitations record.

| Benchmark | n | wall median | CV | CPU median | peak RSS median |
| --- | --- | --- | --- | --- | --- |
| `cli.startup` | 20 | 8.49 ms | 0.011 | 8.60 ms | 24.36 MiB |
| `cli.help` | 20 | 8.95 ms | 0.127 | 9.00 ms | 24.48 MiB |
| `discovery.inspect.repository` | 10 | 102.67 ms | 0.105 | 100.96 ms | 24.48 MiB |
| `discovery.inspect.fixture` | 15 | 21.70 ms | 0.152 | 21.45 ms | 24.48 MiB |
| `sentinel.audit.repository` | 10 | 461.53 ms | 0.046 | 455.76 ms | 25.60 MiB |
| `reporting.audit.sarif` | 10 | 484.49 ms | 0.143 | 477.80 ms | 31.16 MiB |
| `verification.syntax.fixture` | 5 | 1 411.94 ms | 0.113 | 1 397.70 ms | 78.83 MiB |
| `discovery.inspect.synthetic` | 5 | 960.87 ms | 0.159 | 955.60 ms | 27.46 MiB |

`discovery.inspect.synthetic` walks a generated tree of 5 058 files in 12
components, alternating SwiftPM and Gradle, built by
`scripts/generate-benchmark-fixtures.sh`. It is the only fixture large enough to
say anything about how discovery scales, and it is generated rather than
committed.

Two things are worth reading off that table.

**Peak RSS is almost flat.** Every `apex` invocation sits between 24 and 32 MiB
except the one that runs `swiftc`, which is `swiftc`'s memory and not APEX's.
Discovery over 5 058 files costs about 3 MiB more than discovery over 300, so
the inventory is not held in a shape that grows with the tree in any alarming
way.

**CPU time tracks wall clock almost exactly.** Every benchmark is
single-threaded and CPU-bound: `cpu.total` is within a few percent of
`time.elapsed.wall` everywhere, and `io.block.read` is zero everywhere because
the page cache holds the inputs after the warmups. These are warm, CPU-bound
measurements, which is what the benchmarks were designed to be, and it means
none of them says anything about cold I/O.

## The one optimization this round made, and how it was found

`apex audit` on this repository cost about 690 ms against about 110 ms for
`apex inspect` on the same tree. Rather than guess at the cause, each rule was
timed alone, with the release binary, three times each:

| Selection | run 1 | run 2 | run 3 |
| --- | --- | --- | --- |
| `--rule arch.forbidden-import` | 394 ms | 415 ms | 414 ms |
| `--rule arch.layer-cycle` | 417 ms | 406 ms | 411 ms |
| `--rule supply.insecure-repository` | 124 ms | 117 ms | 120 ms |
| `--rule supply.credential-in-url` | 122 ms | 125 ms | 116 ms |
| `--rule policy.missing-verification` | 106 ms | 105 ms | 149 ms |
| `--rule android.cleartext-traffic` | 109 ms | 114 ms | 115 ms |
| `--rule supply.gradle-wrapper-checksum` | 120 ms | 123 ms | 116 ms |
| `--rule supply.missing-lockfile` | 106 ms | 115 ms | 130 ms |
| all 13 rules | 726 ms | 681 ms | 689 ms |
| `apex inspect` (no rules) | 117 ms | 102 ms | 108 ms |

The eleven non-architecture rules cost about 10 ms between them above the
discovery floor. Each architecture rule cost about 300 ms of rule work, and the
two of them cost about 580 ms together: they were each resolving every import in
every declared layer, so the tree was lexed twice per audit.

The fix is one cache per audit, held by `RuleContext` and consulted by
`LayerGraph.shared`, so the graph is built once per audit and per component
scope. The mechanism is duplicate work removed, not an algorithm improvement:
nothing about either rule's analysis changed, and
`SharedRuleAnalysisTests.findingsAreUnchanged` asserts both rules report
identical fingerprints, messages and lines with the cache shared and with a
cache per rule.

After the change, measured with the same binary on the same tree at the same
moment:

| Selection | run 1 | run 2 | run 3 |
| --- | --- | --- | --- |
| `--rule arch.forbidden-import` | 362 ms | 364 ms | 349 ms |
| `--rule arch.layer-cycle` | 378 ms | 359 ms | 441 ms |
| `--rule supply.missing-lockfile` | 91 ms | 107 ms | 92 ms |
| all 13 rules | 353 ms | 354 ms | 393 ms |
| `apex inspect` (no rules) | 83 ms | 79 ms | 77 ms |

The whole audit now costs what one architecture rule costs. Before the change it
cost nearly two.

**The honest size of the win.** The before and after sets were measured about
twenty minutes apart, and the machine was faster in the second set:
`apex inspect`, which the change cannot touch, went from about 108 ms to about
80 ms, and two benchmarks the change cannot touch
(`discovery.inspect.synthetic`, `verification.syntax.fixture`) improved by 22%
to 25% in the same window. So the end-to-end figure `apex benchmark compare`
reported for `sentinel.audit.repository` — 687 ms to 372 ms, −45.9% — carries
both the change and a machine-speed shift, and should not be quoted as the
change's effect.

Normalizing each set against its own discovery floor isolates it:

| | rule work above the discovery floor |
| --- | --- |
| before, all 13 rules | about 580 ms |
| before, one architecture rule | about 300 ms |
| after, all 13 rules | about 275 ms |
| after, one architecture rule | about 280 ms |

The duplicated layer-graph build cost about 290 ms and now costs nothing. That
is the claim this round supports.

A second confound is recorded for the same reason: between the baseline run and
the later runs, the declared architecture in `.apex/config.json` grew from 8
layers and 33 forbidden edges over 60 sources to 10 layers and 59 forbidden
edges over 75 sources, because `ApexPerformance` and `ApexBenchmark` were added.
The audit benchmark's input therefore grew while its workload identity stayed
the same, and the improvement was measured in spite of that, not with it held
still. A workload whose input is the repository itself has this property
permanently; `inputIdentity` records it, and the only cure is a generated
fixture of fixed size, which is what `discovery.inspect.synthetic` is for.

## The run-to-run variation on this machine

Measured, not assumed. Two full runs of the same binary on the same tree, about
seven minutes apart, differed by 22% to 25% on wall clock for benchmarks whose
code had not changed, while peak RSS differed by less than 0.5% with a
coefficient of variation at or below 0.007.

Consequences, and they are the reason the budgets look loose:

- A wall-clock difference under about 25% on this machine needs a repeated
  measurement before it is attributed to anything.
- Peak RSS is the stable metric here and can carry a tighter bound.
- A CI gate on a shared runner should be expected to be worse than this, not
  better.

## How the budgets were derived

Sixteen budgets, two per benchmark, in `.apex/benchmarks.json`. All of them were
written after the measurements above, from them.

- **Wall clock**, `median`, `fail`: roughly three times the slower of the two
  measured runs' medians, rounded to a human number. Three times, because the
  observed run-to-run spread on this machine is about 25% and a gate that fires
  on noise gets disabled. These catch an order-of-magnitude regression — a
  rule that starts walking the filesystem, an accidental quadratic — and
  deliberately not a 20% one.
- **Peak RSS**, `median`, `fail`: roughly 1.5 times the observed median, which
  is defensible because that metric's coefficient of variation was at most
  0.007 across every benchmark.
- Every budget requires `operatingSystem: Linux` and
  `buildConfiguration: release`, and at least 5 measured iterations. On another
  operating system, or against a debug build, each one reports
  `environment_mismatch`, which is not a pass.
- `maximumFailedIterations: 0` on each wall-clock budget, which is the one
  requirement in the set that is not affected by machine noise at all.

No regression budget (`maximumRegressionFraction`) is declared, because the
baseline lives in `.apex/performance/`, which is not committed: a budget needing
a baseline would report missing evidence for everyone who clones the
repository. Regression detection is `apex benchmark compare` against a baseline
the owner accepted locally.

## Executed gate results

`apex benchmark gate` on run 3: **all 16 budgets satisfied, exit 0.**

The failing case was executed too, by tightening `cli.startup.wall` to one
microsecond in a copy of the suite file: **1 of 16 failed, exit 1**, with
`VIOLATED cli.startup.wall — time.elapsed.wall median was 8.494 ms, above the
budget's maximum of 0.001 ms`. The file was restored from the copy afterwards.
A gate that has only ever been seen to pass is not a gate.

## Round 05: the interaction benchmarks

Measured on 2026-12-05, same machine, same container, release build, one run
each. The traces are generated by
`scripts/generate-benchmark-fixtures.sh`, which calls
`apex experience synthesize` with a fixed seed, so two runs measure the same
document.

| Benchmark | Events | Document | Wall median | CV | Peak RSS median |
| --- | --- | --- | --- | --- | --- |
| `experience.validate.small` | 57 | 19 KiB | 32.838 ms | 33.8% | 24.36 MiB |
| `experience.validate.mixed` | ~4 800 | 1.7 MiB | 166.996 ms | 6.1% | 30.92 MiB |
| `experience.validate.large` | ~48 000 | 15.9 MiB | 1.3385 s | 4.5% | 82.29 MiB |
| `experience.measure.mixed` | ~4 800 | 1.7 MiB | 190.298 ms | 12.5% | 30.70 MiB |
| `experience.synthesize.mixed` | ~4 800 | 1.7 MiB | 133.637 ms | 31.0% | 30.52 MiB |

Three things the table says, and one it does not.

**Cost is roughly linear in events.** Ten times the events — 4 800 to 48 000 —
cost eight times the wall clock. Nothing in the verifier walks the event list
more than a constant number of times, and this is the evidence for that rather
than a claim about it.

**Memory is roughly linear too, at about 1.2 KiB an event.** The 48 000-event
trace sits 52 MiB above the 30 MiB floor. The whole document is decoded into
memory before anything is verified, so the trace's size, not the project's, is
what has to be bounded — which is what `TraceLimits.maximumFileBytes` does, at
16 MiB by default. `experience.validate.large` is deliberately sized just under
that ceiling: it measures the largest trace APEX accepts before the owner
raises the limit.

**Derivation is cheap next to reading.** `measure` does everything `validate`
does and then builds a performance run from it, for 23 ms more on the mixed
trace — about 14%. The cost of this feature is in `JSONDecoder`, not in the
metric derivations.

**The small benchmark's 33.8% CV is process startup, not the work.** At 33 ms
the figure is dominated by exec, dynamic linking and the container, which is
the same floor `cli.startup` measures at 8.5 ms. A budget on it catches an
order of magnitude and nothing finer.

### A second run, and why the budgets are multiples

The same five benchmarks re-measured later the same day, on a quieter machine:

| Benchmark | First run | Second run | Change |
| --- | --- | --- | --- |
| `experience.validate.small` | 32.838 ms | 18.245 ms | −44% |
| `experience.validate.mixed` | 166.996 ms | 147.092 ms | −12% |
| `experience.validate.large` | 1.3385 s | 1.2636 s | −5.6% |
| `experience.measure.mixed` | 190.298 ms | 161.118 ms | −15% |

**None of that is an improvement.** No code changed between the two runs. The
difference is what else the machine was doing: the one-minute load average was
above 5 for the first set and near 1.3 for the second, on four logical CPUs
under a three-core cgroup quota.

That is the whole argument for the multiples in the next table, and it is the
same confound
[ADR 0015](../decisions/0015-host-process-measurement-boundary.md) and the
−45.9% note in this repository's own history already record. A budget set at
1.2× a measured median on this machine would fire on a busy afternoon and
prove nothing. The smallest benchmark moves most, because at 18 ms it is mostly
process startup, and that is why its multiple is 4.6× rather than 2.2×.

### How the budgets were derived

| Budget | Statistic | Threshold | Multiple of the measured median |
| --- | --- | --- | --- |
| `experience.validate.small.wall` | median | 0.15 s | 4.6× |
| `experience.validate.small.maxrss` | median | 40 MiB | 1.6× |
| `experience.validate.mixed.wall` | median | 0.40 s | 2.4× |
| `experience.validate.mixed.maxrss` | median | 48 MiB | 1.6× |
| `experience.validate.large.wall` | median | 3.0 s | 2.2× |
| `experience.validate.large.rss` | maximum | 128 MiB | 1.6× |
| `experience.measure.mixed.wall` | median | 0.50 s | 2.6× |
| `experience.measure.mixed.maxrss` | median | 48 MiB | 1.6× |
| `experience.synthesize.mixed.wall` | median | 0.60 s | 4.2× |
| `experience.synthesize.mixed.maxrss` | median | 48 MiB | 1.6× |

The wall-clock multiple is larger where the coefficient of variation is: 4.6×
on the 33 ms benchmark whose spread is a third of its value, 2.2× on the 1.3 s
one whose spread is 4.5%. Peak RSS is 1.6× throughout, which its CV of at most
2.1% supports.

### Machine-specific and shared budgets

Every one of this repository's 24 budgets is declared
`"machineSpecific": true`, because every one of them is a wall-clock or
resident-set figure derived from runs on one laptop. A CI runner with four
times the cores would not be held to the same seconds, and holding it to them
would measure the runner.

That means `apex benchmark gate --shared-only` on this repository refuses:

```
error: --shared-only left no budget to enforce: all 24 selected budget(s) are
declared machine-specific. A gate with no budget would pass whatever happened
```

That is the honest state and not a defect to engineer around. A portable budget
would have to be a statement about the program rather than about the machine —
a ratio, a count, a byte figure that does not move with clock speed — and APEX
does not yet have one of its own. The flag exists so that a project which does
can enforce it on hardware its thresholds were never derived on.

### Executed gate results, round 05

`apex benchmark gate` over the five interaction benchmarks: **all 10 budgets
satisfied, exit 0**, with `experience.validate.large.wall` at 1.2466 s against
3.0 s and `experience.validate.large.rss` at 82.85 MiB against 128 MiB.

One intermediate result is worth keeping, because it is the gate behaving
correctly in the way that is easiest to mistake for a defect. Gating against a
run taken with `--no-save` reported **2 of 10 budgets MISSING EVIDENCE** and
exit 1 — `The run has no result for benchmark 'experience.synthesize.mixed'` —
because the gate reads the saved run and that benchmark postdated it. A budget
with no measurement behind it is not satisfied.

The failing case was executed too, by tightening
`experience.validate.mixed.wall` to one millisecond in a copy of the suite
file: **1 of 2 failed, exit 1**, with `VIOLATED
experience.validate.mixed.wall — time.elapsed.wall median was 177.251 ms, above
the budget's maximum of 1.000 ms`. The file was restored from the copy
afterwards.

## Round 06: the ecosystem benchmarks

Four benchmarks, 20 measured iterations each after 3 warmup, release build,
inside the pinned `swift:6.1` container on the machine described above. All of
them run the shipped binary through `posix_spawn`, so every figure includes
process start, and none of them was given a budget.

| Benchmark | What it does | Median wall | Median total CPU | Median max RSS | stdout |
| --- | --- | --- | --- | --- | --- |
| `ecosystem.inspect.fixture` | 1 source file, 3 configuration documents, 41 capabilities indexed | 18.475 ms | 18.427 ms | 25.15 MiB | 3.0 KiB |
| `ecosystem.validate.fixture` | the same, plus 8 declarations judged | 16.873 ms | — | 25.50 MiB | 3.0 KiB |
| `intelligence.validate.fixture` | 1 model: one artifact stat, one digest shape check, 4 metric lookups | 12.769 ms | — | 25.25 MiB | 1.2 KiB |
| `ecosystem.inspect.repository` | 189 source files, no configuration document | 1.1964 s | 1.1682 s | 27.93 MiB | 5.9 KiB |

### What these numbers do and do not say

**The two fixture figures cannot be compared with each other.** They were taken
in different runs, and the run-to-run variation on this machine is larger than
the difference between them: `ecosystem.validate.fixture` measured **26.631 ms**
at a one-minute load average of 4.63 and **16.873 ms** at a load average of
3.13, which is a 37% swing on an identical workload and an identical binary.
Reading the table as "validating is cheaper than inspecting" would be reading
the machine's afternoon, not the code. Within the second run, where both were
measured under the same load, validate's coefficient of variation fell from
13.8% to 4.6%, which is the same story from the other side.

**None of them is an upper bound.** Every one was measured under whatever else
this laptop was doing, and `apex benchmark run` says so in its own output.

What the four together do establish is the shape of the cost, because the
repository workload is 65 times the fixture's wall time on 189 times the source
files, with memory moving by 2.8 MiB. Capability detection is dominated by
lexing source files, which is the one part that scales with the project;
reading the configuration documents, indexing the 41 catalogued capabilities
and evaluating a policy are all small and roughly constant. That is the
expected shape: the detector indexes every capability signal once by value and
reads the shared inventory rather than walking the filesystem again, so the
only per-project term is the lexer.

### No budgets were added

Four workloads, measured once each, are not a basis for a threshold. The
sixteen budgets this repository already enforces were derived from two runs
with the derivation written down, and the 37% swing recorded above is a direct
demonstration of why one run is not enough. A budget invented from a single
median would fail the next time this machine was busy, and tightening it
afterwards to stop the noise is how a gate becomes decoration.

## Round 08: the agent layer

Two new benchmarks, plus `sentinel.audit.repository` re-measured in the same
session so that the comparison between them is about the code rather than about
the afternoon. Release build, inside the pinned `swift:6.1` container, on the
machine described above.

| Benchmark | Iterations | Median wall | Median max RSS | stdout | Load (1m) |
| --- | --- | --- | --- | --- | --- |
| `agent.mcp.tools` | 20 after 3 warmup | 11.185 ms | 26.18 MiB | 11.0 KiB | 0.99 |
| `sentinel.audit.repository` | 10 after 2 warmup | 950.148 ms | 29.92 MiB | 85.4 KiB | 2.10 |
| `agent.context.repository` | 10 after 2 warmup | 1.0714 s | 31.28 MiB | 15.3 KiB | 2.35 |

### What the two agent figures establish

**Building the tool catalogue is free.** 11.185 ms, of which essentially all is
process start: `cli.startup` and `cli.help` are the same order, and the
catalogue is eleven value types with no I/O. A client's `tools/list` is
answered from this, so tool discovery costs nothing worth optimizing.

**Context generation is the audit plus about 12%.** 1.0714 s against the
audit's 950.148 ms in the same session, at a load average 0.25 higher — so the
agent layer's own work (the evidence read, the revision comparison, the
freshness decision, the release evaluation, the trim, the measurement loop) is
roughly 121 ms, and some of that difference is the load. That is the expected
shape: the engine does one discovery walk and one rule audit and then
rearranges what they produced. Nothing in the agent layer walks the filesystem
a second time, which is the mistake this number would have exposed.

**The document is 5.6 times smaller than the audit's own output.** 15.3 KiB
against 85.4 KiB, for the same project, with the counts, the gate, the
incomplete rules and the critical findings all kept. That is the one thing the
context engine exists to buy, and it is measured rather than asserted.

### Protocol latency, measured from a host-side client

`scripts/mcp-conformance.py` drives the real binary through
`scripts/apex-mcp.sh`, so these include the host-to-container pipe:

| | |
| --- | --- |
| Launch to the first `initialize` response | 542.1 ms median, n=5 |
| `tools/list` round trip | 20.6 ms |
| `tools/call` round trip (`apex_capabilities`) | 6.7 ms |
| 32 conformance checks end to end | 5.84 s |

**The 542 ms is `docker run`, not APEX.** The same binary answers in 11 ms
in-container, so container start dominates by a factor of about fifty. On a
host with a native Swift toolchain the server is launched directly and this
cost does not exist. It is recorded because it is what a client on *this*
machine actually waits for, and calling it APEX's startup time would be wrong.

### No budgets were added, and no agent-cost claim is made

Two workloads measured once each are not a basis for a threshold, for the
reason recorded in the Round 06 section: this machine's run-to-run variation
has been as high as 37% on an identical workload.

Separately, and more importantly: **nothing here establishes that APEX reduces
what a coding agent costs to run.** That would need the same task measured with
and without APEX, against a real model, twice at least — a paid experiment that
has not been run and would need the owner's authorization. The 5.6× smaller
document is a fact about bytes, not about billing.
