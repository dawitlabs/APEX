---
name: apex-performance
description: Measure, budget and compare the performance of a Swift or Kotlin project with APEX — elapsed time, CPU time and peak resident set size of a host process — and state plainly what those figures do and do not say about a device. Use when asked whether a change made something slower or faster, to set or enforce a performance budget, to investigate a regression, to establish or accept a performance baseline, or when somebody quotes a percentage improvement and it needs checking. Also use before claiming any optimization worked.
---

# APEX performance

APEX measures a process on the machine it runs on. Three quantities, taken
from `wait4`'s rusage and a monotonic clock: elapsed wall time, CPU time, and
peak resident set size.

## The boundary, stated first

**A host-process measurement is never described as a device, app, frame,
battery or thermal measurement**
(`Documentation/decisions/0015-host-process-measurement-boundary.md`). There is
no frame rate here, no jank count, no battery figure and no rule that a frame
over 16.67 ms was dropped — refresh rates vary, and a number APEX did not
measure is not reported as one.

If the question is "does this app drop frames", APEX cannot answer it. Say so,
and name what would: an on-device profiler.

## Running a measurement

Execution is explicit. The flag exists so that a benchmark can never run by
accident:

```sh
apex benchmark list <path>
apex benchmark run <path> --allow-benchmark-execution
apex benchmark inspect <path>
```

A benchmark definition lives in `.apex/benchmarks.json`, with its workload,
iteration counts and required metrics. A metric a workload cannot produce is
reported as missing, never as zero.

## Baselines and comparison

```sh
apex benchmark accept <path>                       # this run becomes the baseline
apex benchmark compare <path> --baseline … --current …
apex benchmark gate <path>                         # enforce the budgets
```

Comparison carries the environment identity of both sides. **A baseline
measured on one machine is not comparable with a run from another**, and the
comparison says so rather than producing a tidy percentage.

Before quoting a difference as the effect of a change, ask what else moved.
APEX's own repository records a −45.9% that was about half machine noise, and
`Documentation/performance/measurements.md` quantifies the confound. Two runs
on one machine on one afternoon are not an experiment.

## Budgets

APEX ships no budgets for anybody's project. A budget is a number the owner
derived from their own measurements, and it carries:

- the statistic it applies to (median, maximum) — never a mean on its own;
- the environment it is valid in;
- whether it is machine-specific, so a shared CI lane can enforce only the
  portable ones (`--shared-only`).

A budget with no derivation recorded is a guess with an error bar drawn on it.
Write down where the number came from.

## Importing somebody else's measurement

```sh
apex benchmark import <path> --file results.json --tool <name>
```

An imported measurement keeps its producer's claim and is marked
`external_tool`. It cannot be compared with a host-process figure.

## A regression investigation that holds up

1. Reproduce on a quiet machine. Check the load average; a laptop that
   suspended mid-run has elapsed time that includes the sleep.
2. Measure the baseline revision and the current one with the same binary
   configuration and the same iteration counts.
3. Look at the distribution, not one number. A median that moved and a maximum
   that did not is a different problem from both moving.
4. Change one thing. Re-measure. Keep the commit boundary.
5. State the confounds you could not remove.

## References

- `Documentation/decisions/0014-performance-module-split.md`
- `Documentation/decisions/0015-host-process-measurement-boundary.md`
- `Documentation/performance/measurements.md` — how this repository's own
  budgets were derived, and what is wrong with them
