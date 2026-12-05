# Methodology

## Warmup and measured iterations

A benchmark declares two counts. Warmup iterations run first and are **excluded
from every statistic**; measured iterations are what the summaries are computed
from. Both are kept in the record, with `role: warmup` or `role: measured`, so
the exclusion is visible rather than assumed. A regression test and a mutation
check (`warmup-counted-as-measurement`) exist precisely because this is easy to
undo by accident.

"Warm" here means one specific thing: the page cache holds the binary and the
files the workload reads, and any lazy initialization inside the process has
happened once in a previous process. It does not mean a JIT has warmed up — no
JIT is involved — and it does not mean the machine is quiet.

APEX does not flush caches between iterations. Doing so needs privileges it does
not take, would change the machine's state for everything else running on it,
and would measure a cold-start case that the default `warmupIterations` is
there to exclude rather than to chase. A genuinely cold measurement is a
different benchmark, with `warmupIterations: 0`, and the reader should know which
one they are looking at.

## Failed iterations

An iteration that exits with an unexpected status, is killed by a signal, times
out or fails to start is recorded with its outcome and its exit status. It is
not discarded, not retried, and not replaced. The result's
`failedMeasuredIterations` counts them and the outcome becomes
`partially_measured` or `failed`, which:

- makes the run's exit code non-zero;
- makes a comparison report `missing_evidence` rather than a difference, when
  nothing completed;
- lets a budget refuse to be satisfied through `maximumFailedIterations`.

There is no silent retry anywhere in the runner. A flaky workload shows up as a
flaky workload.

## Statistics

Computed deterministically, in full `Double` precision, from the measured
iterations' usable observations. Rounding happens only when a value is rendered.

| Statistic | Definition |
| --- | --- |
| `mean` | arithmetic mean |
| `median` | middle sample; the mean of the two middle samples for an even count |
| `minimum`, `maximum` | extremes of the usable samples |
| `standardDeviation` | **sample** standard deviation, Bessel-corrected with `n − 1`; `nil` for a single sample |
| `medianAbsoluteDeviation` | median of the absolute deviations from the median |
| `p75`, `p90`, `p95`, `p99` | linear interpolation between order statistics, the R-7 definition, the same one as `PERCENTILE.INC` |
| `coefficientOfVariation` | standard deviation divided by the mean; `nil` when the mean is zero |
| `noiseFloor` | `1.4826 × medianAbsoluteDeviation`, falling back to the standard deviation when the MAD is zero; `nil` when both are zero |

Edge cases, each with a test asserting an independently calculated value:

- An empty sample produces **no** summary, not a summary of zeros.
- A single sample has a median and no spread, and carries a limitation saying so.
- Identical samples have a spread of exactly zero and no noise floor.
- A zero-valued sample is a real sample. It is not treated as missing.
- A non-finite or impossible value is rejected before it reaches a statistic and
  counted in `rejectedSampleCount`, with a limitation naming the count.
- `p95` from fewer than 20 samples, and `p99` from fewer than 100, carry an
  explicit limitation: the value is interpolated from too few samples to mean
  what a tail percentile usually means.

APEX never reports that a difference is "statistically significant". No
hypothesis test is run, no confidence interval is computed, and with the sample
sizes a laptop benchmark can afford neither would say much. The noise floor is
used instead, and what it is is stated rather than implied.

## Classifying a difference

A metric comparison takes the baseline's statistic and the current run's, in
that order, and answers in six states.

1. If unit, method or scope differ: `incomparable`. These are not two
   measurements of the same quantity.
2. If either side has no usable sample: `missing_evidence`.
3. If the absolute difference is within the tolerance (10% of the baseline
   value by default, or an absolute tolerance if one is declared):
   `within_tolerance`.
4. Otherwise, if the absolute difference is no larger than the noise floor:
   `inconclusive`, with a limitation saying the difference cannot be told apart
   from run-to-run variation.
5. Otherwise, the metric's declared direction decides: `improvement` or
   `regression`. A metric with no better direction gives `inconclusive`.
6. A zero baseline gives an absolute difference and **no** relative one. There
   is no division by zero and no substituted denominator.

A benchmark's verdict is the worst of its metrics'. An improvement requires
every metric to be an improvement or within tolerance, with at least one
improvement among them, so a 40% faster run that doubled its peak memory is not
reported as an improvement.

## What interferes with a measurement here

Recorded in the environment of every run, because each one changes the numbers:

- the one-minute load average at the start of the run, with a run-level
  limitation when it is above 2;
- the cgroup CPU quota and memory limit, which on this project's container are
  3 cores and 6 GiB against a host with 4 logical CPUs and 15.5 GiB, so the
  visible CPU count is not the available one;
- the CPU model and logical CPU count;
- the kernel and operating-system release;
- the build configuration and the source revision.

Not recorded, and therefore not controlled: CPU frequency scaling, thermal
throttling, another container on the same host, and the state of the page cache.
A two-run difference of about 25% was observed in Round 04 on benchmarks whose
code had not changed; see [measurements.md](measurements.md). Treat anything
smaller than that as needing a repeated measurement rather than an explanation.
