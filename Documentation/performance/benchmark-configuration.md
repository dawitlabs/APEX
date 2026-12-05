# Benchmark configuration

`.apex/benchmarks.json` declares what may be measured. It is separate from
`.apex/config.json` because it is the only file in the project that names
commands APEX will execute for timing, and that deserves its own place and its
own review.

```json
{
  "schemaVersion": 1,
  "limits": {
    "maximumWarmupIterations": 20,
    "maximumMeasuredIterations": 200,
    "maximumTimeoutSeconds": 900,
    "maximumTotalSeconds": 1800,
    "maximumCapturedBytesPerIteration": 4194304
  },
  "benchmarks": [
    {
      "id": "cli.startup",
      "description": "The binary starting, parsing one argument and exiting.",
      "executable": ".build/release/apex",
      "arguments": ["--version"],
      "workingDirectory": ".",
      "environmentPolicy": "inherit_minimal",
      "warmupIterations": 3,
      "measuredIterations": 20,
      "timeoutSeconds": 30,
      "expectedExitStatus": 0,
      "requiredMetrics": ["time.elapsed.wall"],
      "optionalMetrics": ["cpu.total.target", "memory.maxrss.target"],
      "buildConfiguration": "release",
      "workloadVersion": 1,
      "inputIdentity": "no input",
      "setupRequirements": ["swift build -c release, so .build/release/apex exists"],
      "cleanup": "remove_scratch"
    }
  ],
  "budgets": []
}
```

## Fields

| Field | Required | Meaning |
| --- | --- | --- |
| `id` | yes | Stable identifier. A comparison matches runs by it. |
| `executable` | yes | A path relative to the project root, or a bare name resolved on `PATH`. An absolute path is refused. |
| `description` | no | What the workload is, for the report. |
| `arguments` | no | Argument vector. Not a shell string: there is no shell, no globbing, no redirection and no `&&`. |
| `workingDirectory` | no, defaults to `.` | Relative to the project root. A path that escapes it is refused. |
| `environmentPolicy` | no, defaults to `inherit_minimal` | `inherit_minimal` (`PATH`, `HOME`, `LANG`, `TERM`), `explicit` (only what `environment` declares, plus `PATH`), or `inherit_all`. |
| `environment` | no | Extra variables for `explicit`. A credential-shaped name is refused. |
| `warmupIterations` | no, defaults to 3 | Excluded from every statistic. Zero is valid and means no warmup. |
| `measuredIterations` | no, defaults to 10 | What the summaries are computed from. Must be at least 1. |
| `timeoutSeconds` | no, defaults to 300 | Per iteration. On expiry the iteration's process **group** is signalled. |
| `expectedExitStatus` | no, defaults to 0 | An iteration exiting otherwise is a failed iteration, not a measurement. |
| `requiredMetrics` | no, defaults to `time.elapsed.wall` | A metric with no usable sample makes the result `partially_measured`. The list may not be empty. |
| `optionalMetrics` | no | Recorded when available; absent ones are stored with a reason, not a zero. |
| `buildConfiguration` | no, defaults to `unspecified` | `debug`, `release` or `unspecified`. Part of the workload identity: debug and release results are not comparable. |
| `workloadVersion` | no, defaults to 1 | Raise it when the workload's meaning changes but nothing else in the definition does. |
| `inputIdentity` | no | A short description of the input. Part of the workload identity. |
| `setupRequirements` | no | What has to exist first. Reported by `apex benchmark list`; APEX does not perform them. |
| `cleanup` | no, defaults to `remove_scratch` | `remove_scratch` or `keep_scratch`. |

Every numeric field is validated against the suite's `limits` at load time, and
an override on the command line is capped by them rather than permitted to
exceed them.

## Workload identity

A digest over the fields that change what runs: executable, arguments, working
directory, environment policy and declared environment, expected exit status,
build configuration, `inputIdentity` and `workloadVersion`. It is FNV-1a, not a
cryptographic hash, and is not used as one.

Changing a description, an iteration count or a timeout leaves the digest alone.
Changing anything else makes the comparison report `incomparable` and name the
fields that differ, rather than comparing a renamed workload with its
predecessor's numbers.

## The trust boundary

A benchmark definition is **executable intent**, and the file lives in version
control where a pull request can add one.

- **Declaring a benchmark does not authorize it.** `apex benchmark run` without
  `--allow-benchmark-execution` executes nothing and records every selected
  benchmark as `not_executed` with the missing flag named. There is a mutation
  check (`unauthorized-execution`) that breaks this guard and proves a test goes
  red.
- **APEX is not a sandbox.** An authorized benchmark runs with the invoking
  user's privileges. Read the definition before authorizing it, exactly as you
  would read a build script.
- **No shell.** The executable and its arguments are passed to `posix_spawn`.
  A definition cannot express a pipeline, a redirection or a second command.
- **Bounded.** Iterations, per-iteration timeout, total run time and captured
  output per iteration all have ceilings in `limits`, and output beyond the
  ceiling is truncated with the truncation recorded.
- **Process group.** Each iteration is spawned into its own process group, so a
  timeout signals the group rather than only the parent. This does not guarantee
  that every descendant has exited: a process that leaves its group, or one that
  ignores the signal, is outside APEX's reach, and the iteration's record says
  the measurement may be incomplete.
- **Credential-shaped values are refused** in a declared environment, and
  credential-shaped arguments are redacted in the recorded command. The
  measurement still runs; the secret does not reach the report.
- **Imported evidence is never executed.** `apex benchmark import` reads
  numbers. A command string inside an imported document is data; nothing in
  APEX runs it, and no network lookup happens during an import.

## Scratch and artifacts

Each iteration's stdout and stderr go to files under a scratch directory inside
`.apex/performance/scratch/<run id>/`, which is removed as the run proceeds
unless the definition sets `cleanup: keep_scratch`. Only the byte counts reach
the report by default. `.apex/performance/` is not committed.
