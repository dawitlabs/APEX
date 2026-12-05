# 0015 — What APEX measures, and what it refuses to pretend to measure

- Status: Accepted
- Date: 2026-12-05

## Context

"Performance" in a mobile and Swift context usually means app launch time,
frame rendering, battery drain, thermal state and memory footprint on a device.
APEX runs on a Linux development host, in a container, with no Xcode, no
simulator, no Apple device, no Android device, no `kotlinc` and no JVM.

The tempting move is a performance module that reports numbers for all of those
by extrapolating from what it can see. A CLI's startup time is not an app's
launch time; a JVM heap figure is not an Android app's memory; CPU time is not
energy. Each of those four sentences has been written the wrong way round in
real tools.

## Decision

APEX measures **host processes it starts itself**, and labels every measurement
with the scope it belongs to.

What is measured, and how:

| Quantity | Method | Scope recorded |
| --- | --- | --- |
| Elapsed wall clock | `clock_gettime(CLOCK_MONOTONIC)` around `posix_spawn` and a blocking `wait4` | the target process |
| User and system CPU time | `wait4`'s `rusage`, per child | the target process and its reaped descendants |
| Peak resident set size | `ru_maxrss` from the same `rusage`, kilobytes on Linux | the largest single process in the tree, **not** a tree total |
| Page faults, context switches, block I/O | the same `rusage` fields | as above |
| Captured output size | bytes written to the iteration's stdout and stderr files | the target process |

Three consequences are written into the metric descriptors rather than left to a
reader:

1. `memory.maxrss.target` has scope `target_process_tree_peak`. If a benchmark
   spawns three children peaking at 100 MiB each, `ru_maxrss` reports about
   100 MiB, not 300 MiB. A reader who sums it is wrong, and the descriptor says
   so.
2. `cpu.*` are CPU times. They are not wall clock, and on a machine with other
   work they do not add up to it. `time.elapsed.wall` is a separate metric with
   a separate method.
3. Nothing in APEX derives energy, power, thermal state or battery impact. CPU
   time does not determine any of them, and there is no supported interface for
   them on this host.

What is **not** measured, and is reported as `unsupported` with no value rather
than as zero:

- iOS, iPadOS, watchOS, tvOS or macOS app launch, frame or memory measurement.
  See [performance/apple.md](../performance/apple.md): the integration is
  documented, the commands are written down, and none of it has executed here.
- Android or JVM measurement. See
  [performance/android.md](../performance/android.md).
- Anything requiring a device, a simulator, a profiler, a kernel tracer or a
  privileged interface.

APEX also does not change the machine to make a measurement quieter. It does not
set a CPU governor, a scheduling priority, an affinity mask, a cgroup limit or a
thermal setting. It records the conditions it found — including the one-minute
load average and any cgroup CPU and memory limit — and states that the numbers
are measurements under those conditions.

## Consequences

- Every benchmark result carries the environment it was measured in, and a
  comparison across two different operating systems or architectures is
  `incomparable` rather than interesting.
- A measurement under load is still a measurement. It is not an upper bound on
  what the software can do, and the run's limitations say exactly that. A
  benchmark report never states an upper bound; it states that its numbers are
  not one.
- When Apple or Android measurement arrives, it arrives as an import of another
  tool's output with `provenance: imported` and the tool named, or it does not
  arrive. `apex benchmark import` exists for that, and refuses a document that
  does not name the tool that produced it.
