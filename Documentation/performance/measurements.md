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
