# Benchmarking on Linux

What APEX does on this platform, why it does it that way, and where to reach for
a real profiler instead.

## How an iteration is measured

```
clock_gettime(CLOCK_MONOTONIC)          →  t0
posix_spawn(...)                        →  child pid, in its own process group
wait4(pid, &status, 0, &usage)          →  blocks until the child is reaped
clock_gettime(CLOCK_MONOTONIC)          →  t1
```

`time.elapsed.wall` is `t1 − t0`. Every `cpu.*`, `faults.*`, `ctxsw.*` and
`io.block.*` metric comes from the `usage` that `wait4` filled in, and
`memory.maxrss.target` is `usage.ru_maxrss × 1024`, because Linux reports that
field in kilobytes.

Four decisions in that sequence are deliberate.

**`posix_spawn`, not Foundation's `Process`.** `Process` reaps the child itself.
By the time it returns, the child's `rusage` is unavailable, and there is no
supported way to ask Foundation for it. See
[ADR 0014](../decisions/0014-performance-module-split.md#alternatives-rejected).

**`wait4`, not `getrusage(RUSAGE_CHILDREN)`.** `RUSAGE_CHILDREN` is cumulative
over every child the calling process has ever reaped, and its `ru_maxrss` is a
maximum rather than a sum. Differencing it across one iteration gives a number
that is not the iteration's, and on the memory field it is not a difference of
anything. `wait4` attributes the usage to the process that was just reaped.

**A blocking `wait4`, with a separate watchdog thread for the timeout.** A
polling loop would quantize the elapsed time to the poll interval. The watchdog
sleeps until the deadline and, if the child is still alive, signals its process
group; the measuring thread is still blocked in `wait4` and records the real
instant the child was reaped.

**The wait status is decoded by hand.** `WIFEXITED`, `WEXITSTATUS` and
`WIFSIGNALED` are C macros, which Swift cannot import. APEX reads the low seven
bits for the signal and bits 8 to 15 for the exit status, which is the same
arithmetic those macros perform on Linux.

## What this does not see

- **Where the time went.** `rusage` is an accounting record, not a profile. For
  attribution use `perf record` / `perf report`, `valgrind --tool=callgrind`, or
  a sampling profiler. APEX will not run them for you: they need a toolchain and
  usually a privilege APEX does not take.
- **Descendants the child did not reap.** A process that forks, does not wait,
  and exits leaves work outside the `rusage` APEX reads. The iteration's record
  says the measurement may be incomplete rather than claiming a total.
- **Memory other than resident pages.** `ru_maxrss` is a resident-set high-water
  mark. It is not virtual size, not a heap figure, not Apple's physical
  footprint and not an Android application's memory. Shared pages are counted in
  each process that has them resident.
- **Cache behaviour, branch misses, instruction counts.** Those are
  hardware-counter questions and need `perf` with the appropriate permission.
- **Energy or thermal state.** Nothing on this host exposes them to an
  unprivileged process, and CPU time is not a substitute.

## What interferes, on this machine specifically

- **The cgroup quota.** This project's container runs with `--cpus=3` against
  four logical CPUs. `nproc` inside the container reports four. The run records
  both, and `methodology.md` explains why the quota is the one that matters.
- **Other work on the machine.** Recorded as the one-minute load average at the
  start of the run, with a limitation attached above 2. It is not controlled.
- **Frequency scaling and thermal throttling.** On a two-core laptop CPU these
  are the largest uncontrolled variable, and a long run is systematically slower
  than a short one. APEX does not change the governor: changing a machine's
  configuration to make a number look better is not measurement.
- **The page cache.** The warmups exist so that the measured iterations are
  warm. They are not an attempt to make the measurement cold-start-realistic,
  and nothing here is flushed between iterations.
- **Other containers on the same host.** Invisible from inside, and not
  recorded. A measurement taken while something else is building is not
  comparable with one taken on a quiet machine, which is why the comparison
  reports the load average difference as a note.

## Running one well, here

```sh
./scripts/swift-docker.sh swift build -c release
./scripts/swift-docker.sh .build/release/apex benchmark run /workspace \
    --allow-benchmark-execution
```

- Release, always. A debug measurement is a different workload, and the
  comparison refuses to mix the two.
- Nothing else running. Check the load average the run records; above 2, the
  numbers carry a limitation and deserve a repeat.
- More iterations for the fast benchmarks than the slow ones. 20 iterations of
  an 8 ms command costs under a second; 20 iterations of a 1.4 s compile costs
  half a minute and says little more than 5 do.
- Repeat before believing anything under about 25% on this hardware. That number
  is measured, not guessed: see
  [measurements.md](measurements.md#the-run-to-run-variation-on-this-machine).
