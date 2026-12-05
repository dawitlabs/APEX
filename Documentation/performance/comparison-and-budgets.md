# Comparison and budgets

Two different jobs. A comparison answers "did this change anything?" against a
baseline run. A budget answers "is this acceptable?" against a number the owner
declared. A project wants both, and they fail for different reasons.

## Comparing two runs

```sh
apex benchmark run --allow-benchmark-execution    # saves a run record
apex benchmark accept                             # make it the baseline, explicitly
# ... change something, rebuild ...
apex benchmark run --allow-benchmark-execution
apex benchmark compare                            # latest against the baseline
apex benchmark compare --baseline <id> --current <id> --statistic p90 --tolerance 0.05
```

The baseline is `.apex/performance/baseline.json`, and **only
`apex benchmark accept` writes it**. A benchmark run never does, even the first
one, and accepting over an existing baseline needs `--force`. A silently moving
baseline is a performance gate that cannot fail.

What the comparison evaluates, in order:

1. **Environment.** Different operating system or architecture: every benchmark
   is `incomparable` and the blockers are named. A different CPU model, CPU
   count, kernel or load average is **not** blocking: it is recorded as a note,
   because two machines that differ are still worth comparing with the
   difference stated. A different source revision is expected, never blocking.
2. **Coverage.** A benchmark the baseline measured that this run did not is
   listed in `benchmarksMissingFromCurrent`, which fails the comparison. Fewer
   benchmarks is lost coverage, not an improvement.
3. **Workload identity.** A digest mismatch makes that benchmark
   `incomparable`, with the differing fields named.
4. **Completion.** A benchmark whose current result completed no measured
   iteration is `missing_evidence`, never an improvement, however much faster
   its failures were.
5. **Each metric**, by the rules in [methodology.md](methodology.md#classifying-a-difference).
6. **Sample counts.** A current run with fewer measured iterations than the
   baseline carries a limitation saying so.

Exit code: `0` when nothing regressed and no verdict was withheld, `1` on a
regression, an inconclusive verdict, lost coverage, an environment blocker or
missing evidence, `2` when there is no evidence to compare.

## Budgets

A budget is declared in the `budgets` array of `.apex/benchmarks.json`.

```json
{
  "id": "cli.startup.wall",
  "benchmark": "cli.startup",
  "metric": "time.elapsed.wall",
  "unit": "seconds",
  "statistic": "median",
  "maximum": 0.03,
  "minimumMeasuredIterations": 5,
  "maximumFailedIterations": 0,
  "requiredEnvironment": { "operatingSystem": "Linux", "buildConfiguration": "release" },
  "failureBehavior": "fail"
}
```

| Field | Meaning |
| --- | --- |
| `benchmark`, `metric`, `unit`, `statistic` | What is being bounded. The unit must be the metric's own unit: APEX never converts. |
| `maximum` | Upper bound on the statistic. |
| `maximumRegressionFraction` | Upper bound on the fraction by which the statistic may rise against the baseline. Needs a baseline; without one the budget is **not satisfied**. |
| `minimumMeasuredIterations` | Below this, the budget is not satisfied. A threshold checked against two samples is not the threshold it states. |
| `maximumFailedIterations` | Above this, the budget is violated. |
| `requiredMethod`, `requiredScope` | The measurement has to be the one the budget was written for. |
| `requiredEnvironment` | Operating system, architecture, build configuration, minimum CPU count, maximum load average. A mismatch is `environment_mismatch`, which is not a pass. |
| `failureBehavior` | `fail` gates; `warn` records the real outcome and does not change the exit code. |

Five outcomes, and only the first is a pass:

- `satisfied`
- `violated` — the statistic is outside the declared bound
- `not_satisfied_missing_evidence` — no result, no metric, too few iterations,
  a unit, method or scope that is not the one required, or a regression budget
  with no baseline
- `environment_mismatch` — not the environment the budget is stated for
- there is deliberately **no** `not_applicable`. A budget that cannot be
  evaluated established nothing, and saying so is the whole point.

`apex benchmark gate` exits `0` when every gating budget is satisfied, `1` when
any gating budget is not, and `2` when no budget is declared at all, because a
gate with nothing to enforce is a usage error rather than a pass.

## APEX ships no budgets for your project

The `budgets` array in a new configuration is empty, and APEX never writes one.
A threshold that did not come from a measurement on the machine that will
enforce it is a guess, and a guessed performance gate either never fires or
fires constantly.

The budgets in this repository's own `.apex/benchmarks.json` were derived from
two measured runs, and the derivation is written down in
[measurements.md](measurements.md#how-the-budgets-were-derived).
