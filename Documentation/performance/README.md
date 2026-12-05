# APEX Velocity and Efficiency

Performance measurement, resource accounting and regression prevention. It is a
second kind of evidence beside verification and policy analysis, and it follows
the same rule: a number APEX did not measure is not reported as one.

```sh
apex benchmark list                                      # what is declared; executes nothing
apex benchmark run --allow-benchmark-execution           # measure, and save the evidence
apex benchmark inspect                                   # read the last run back
apex benchmark accept                                    # make a run the baseline, explicitly
apex benchmark compare                                   # this run against the baseline
apex benchmark gate                                      # enforce the declared budgets
apex benchmark import --file <report.json> --tool <name> # record another tool's measurements
```

| Document | What it covers |
| --- | --- |
| [metrics.md](metrics.md) | The metric catalogue: unit, method, scope, provenance, and what each metric does not establish |
| [methodology.md](methodology.md) | Warmup, iterations, statistics, the noise floor, and how a difference is classified |
| [benchmark-configuration.md](benchmark-configuration.md) | `.apex/benchmarks.json`: every field, every limit, and the authorization boundary |
| [comparison-and-budgets.md](comparison-and-budgets.md) | Comparing two runs, declaring a budget, and the exit codes |
| [measurements.md](measurements.md) | What was actually measured on the maintainer's machine in Round 04, with the raw conditions |
| [linux-benchmarking.md](linux-benchmarking.md) | Running a benchmark on Linux: what `wait4` gives you, what it does not, and what interferes |
| [build-performance.md](build-performance.md) | Build timing: the phases that are distinguishable and the ones that are not |
| [apple.md](apple.md) | Apple-platform measurement: the integration design, and why nothing here has executed |
| [android.md](android.md) | Android, JVM and Gradle measurement: the same, for the same reason |

## The three claims this engine is careful about

**A measurement is not a limit.** Every number is what happened on one machine
under whatever else that machine was doing. A run records the one-minute load
average and any cgroup CPU or memory quota it is under, and says plainly that
its numbers are measurements under those conditions. No report states an upper
bound, because an upper bound is not what was observed.

**An absent measurement is not zero.** Eight provenance states exist so that a
metric which could not be produced is not silently a zero in a mean. A metric
unsupported on the host, unavailable on this run, invalid, or never requested is
stored with no value and a reason. `apex benchmark gate` treats a missing
required metric as **not satisfied**, never as a pass.

**A lower median is not automatically an improvement.** A difference has to
clear both the declared tolerance and the measured spread before APEX calls it
anything. Six outcomes exist — improvement, regression, within tolerance,
inconclusive, incomparable, missing evidence — and a comparison where a
workload stopped completing, or where a benchmark the baseline measured did not
run, reports lost coverage and exits non-zero.

## What this is not

- Not a profiler. APEX records what a process consumed, not where it spent it.
  `perf`, `valgrind`, Instruments and `xctrace` are the tools for that, and
  [linux-benchmarking.md](linux-benchmarking.md) says where to reach for them.
- Not a device or mobile performance suite. See [apple.md](apple.md) and
  [android.md](android.md); both describe prepared integrations that have never
  executed in this repository.
- Not a sandbox. A benchmark runs a command the project's own configuration
  names, with the owner's privileges, after the owner passes
  `--allow-benchmark-execution`. A benchmark definition is executable intent and
  is treated as such: see the threat model in
  [benchmark-configuration.md](benchmark-configuration.md#the-trust-boundary).
- Not a score. There is no performance grade, index or percentage
  ([ADR 0007](../decisions/0007-no-overall-score.md)).
