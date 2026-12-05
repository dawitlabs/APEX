# Metrics

Every measurement APEX records carries five things: a metric id, a unit, the
method that produced it, the scope it applies to, and its provenance. None of
the five is inferred at read time, and a comparison refuses two measurements
that disagree on unit, method or scope.

## The catalogue

The binary prints this catalogue, with each metric's full limitations, via
`apex benchmark list --metrics`; the capture is
[Examples/benchmark-metrics.txt](../../Examples/benchmark-metrics.txt), which
`scripts/generate-examples.sh --check` proves is current. The table below is a
summary of that output and `cpu.total.target`'s method reads `wait4_rusage`
there, because its inputs come from `rusage` even though the sum is computed by
APEX.

| Metric | Unit | Method | Scope | Better |
| --- | --- | --- | --- | --- |
| `time.elapsed.wall` | seconds | monotonic clock | target process | lower |
| `cpu.user.target` | seconds | `wait4` rusage | target process tree | lower |
| `cpu.system.target` | seconds | `wait4` rusage | target process tree | lower |
| `cpu.total.target` | seconds | derived (user + system) | target process tree | lower |
| `memory.maxrss.target` | bytes | `wait4` rusage | target process tree peak | lower |
| `faults.minor.target` | count | `wait4` rusage | target process tree | lower |
| `faults.major.target` | count | `wait4` rusage | target process tree | lower |
| `ctxsw.voluntary.target` | count | `wait4` rusage | target process tree | neither |
| `ctxsw.involuntary.target` | count | `wait4` rusage | target process tree | neither |
| `io.block.read.target` | 512-byte blocks | `wait4` rusage | target process tree | neither |
| `io.block.write.target` | 512-byte blocks | `wait4` rusage | target process tree | neither |
| `output.stdout.bytes` | bytes | stream capture | target process | neither |

Two of those columns deserve their own paragraph.

**`memory.maxrss.target` has scope `target_process_tree_peak`.** `ru_maxrss`
from `wait4` is the largest resident set size reached by any single process in
the reaped tree. It is a maximum, not a sum. A benchmark that spawns four
compilers each peaking at 200 MiB reports roughly 200 MiB, not 800 MiB. Summing
it across benchmarks, or treating it as the memory the workload needed, is
wrong, and the descriptor's limitations say so in the report.

**`ctxsw.*` and `io.block.*` have no better direction.** Fewer involuntary
context switches usually means less competition for the CPU, which says more
about the machine than about the code. A change in one of these is classified
`inconclusive` with a limitation saying it is a signal to investigate, never an
improvement or a regression.

## Scopes

A scope says what a number is about. Mixing two of them is the most common way
a performance claim becomes false.

| Scope | Means |
| --- | --- |
| `apex_process` | the `apex` process itself |
| `target_process` | the process APEX spawned for this iteration |
| `target_process_tree` | that process and the descendants it reaped before exiting |
| `target_process_tree_peak` | the largest single process in that tree, for a maximum-valued metric |
| `container` | the container or cgroup APEX is running in |
| `host` | the whole machine |
| `mobile_app` | an application process on a mobile device |
| `device_wide` | a whole mobile device |

The last two exist so an imported measurement can be labelled honestly. APEX
produces neither on this host. A metric declared at `mobile_app` scope and
compared against one at `target_process` scope is `incomparable`, not a
surprising result.

## Provenance

| Provenance | Means | Has a value |
| --- | --- | --- |
| `observed` | measured directly by APEX in this run | yes |
| `derived` | computed from other observations of the same run (`cpu.total` from user plus system) | yes |
| `imported` | read from another tool's report through `apex benchmark import` | yes |
| `unsupported` | the metric cannot be produced on this operating system | no |
| `unavailable` | supported here, but this iteration produced none (the process failed to start) | no |
| `not_requested` | the benchmark did not ask for it | no |
| `invalid` | a value arrived that is not usable: non-finite, or negative for a quantity that cannot be | no |
| `withheld` | deliberately not recorded (a value that would carry a secret) | no |

The five states with no value are the point of the list. They are stored as an
absent value with a reason, counted separately in the statistics
(`absentSampleCounts`), and never contribute a zero to a mean, a median or a
budget check. `MetricObservation(descriptor:value:)` rejects a non-finite or
impossible value at construction and records `invalid` rather than storing it.

## Raw samples and summaries

Both are kept. `BenchmarkResult.iterations` holds every iteration with its
observations, including warmups and failures; `statistics` holds the summaries.
Reading a record recomputes the summaries from the iterations
(`recomputedStatistics()`), so a stored summary that has been edited by hand
does not survive being read, and `apex benchmark inspect` shows the recomputed
numbers.
