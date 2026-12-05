# Apple-platform measurement

**Nothing on this page has executed in this repository.** There is no macOS
host, no Xcode, no simulator and no Apple device available to it. This is a
design and a set of commands, written down so that the integration is a day's
work for somebody with a Mac rather than a research project, and so that nobody
reads an APEX report as containing an iOS measurement.

What APEX would do with these tools is **import** their output, not reimplement
it. `apex benchmark import --file <report> --tool <name>` records measurements
with `provenance: imported`, the tool named, and an artifact digest, and it
refuses a document that does not say which tool produced it.

## XCTest performance metrics

`measure(metrics:options:block:)` in an `XCTestCase`, with the metric types
Apple ships:

| Metric | Measures |
| --- | --- |
| `XCTClockMetric` | wall-clock time of the block |
| `XCTCPUMetric` | CPU time, cycles and instructions retired |
| `XCTMemoryMetric` | physical memory, peak and delta |
| `XCTStorageMetric` | bytes written to storage |
| `XCTApplicationLaunchMetric` | application launch duration, for a UI test that launches the app |
| `XCTOSSignpostMetric` | an interval the app marked with `os_signpost` |

```sh
xcodebuild test \
  -scheme App -destination 'platform=iOS Simulator,name=iPhone 16' \
  -resultBundlePath ./Build/results.xcresult
```

Two things make this an import rather than a parse-from-scratch:

- **XCTest baselines are not portable.** A performance baseline lives in the
  Xcode project as an `xcbaseline` keyed by device configuration, and a
  measurement's pass or fail verdict is relative to it. APEX's baseline is a
  separate thing with separate semantics, so an imported XCTest measurement
  carries its samples, not XCTest's verdict.
- **A simulator is not a device.** `XCTApplicationLaunchMetric` on a simulator
  measures a Mac launching a simulated app. A launch-time number from a
  simulator is not a launch-time number from an iPhone, and the import would
  record the destination in the environment so that a comparison across the two
  is `incomparable`.

**Reading an `.xcresult`.** `xcrun xcresulttool` is the supported reader. Its
JSON surface has changed across Xcode versions, and recent versions require an
explicit flag for the older output format. *I have not run it and cannot state
the current flag set from memory.* This is exactly why APEX ships **no generic
`.xcresult` parser**: a format guessed from documentation, in a tool that cannot
test against the real thing, is how a parser that silently returns zeros gets
written. The import path takes a JSON document in APEX's own exchange format,
produced on the Mac by a small script the project owner can read.

## Instruments and xctrace

`xctrace` is the command-line face of Instruments.

```sh
xcrun xctrace record --template 'Time Profiler' \
  --device-name 'iPhone' --launch -- /path/to/App.app
xcrun xctrace export --input Trace.trace --xpath '/trace-toc/..' > trace.xml
```

Useful templates: Time Profiler, Allocations, Leaks, System Trace, and for UI
work the animation-hitch and frame templates.

APEX's position on traces is in the threat model and bears repeating here: a
trace can contain file paths, user data and application state. **APEX never
uploads one**, never reads one into a report automatically, and an import that
would carry a path rewrites it through the same redactor that `<project>` and
`<home>` already go through. Keeping a trace is the owner's decision.

## MetricKit

`MXMetricManager` delivers an `MXMetricPayload` at most once per 24 hours,
aggregated from real use of a shipped app: launch time, hang rate, memory,
disk writes, cellular conditions, animation hitches. `MXDiagnosticPayload`
carries crash, hang and disk-write-exception diagnostics. Both have a JSON
representation.

MetricKit is the only one of these three that produces field data, and it is the
one whose numbers mean the most and are the least comparable: they are
distributions over unknown devices, unknown thermal states and unknown OS
versions. An imported MetricKit payload belongs at scope `mobile_app` or
`device_wide`, never at `target_process`, and a comparison against a host
measurement is `incomparable` by construction.

## What is deliberately not here

- No Xcode installation, no SDK download, no simulator boot. APEX reports a
  missing capability; it does not acquire one
  ([AGENTS.md](../../AGENTS.md#what-not-to-do)).
- No generic `.xcresult` parser, for the reason above.
- No `apple.launch-time` or similar check that returns a plausible number on
  Linux. A placeholder that returns success for a platform APEX cannot measure
  would be the worst change anyone could make here.
- No claim that Apple-platform verification or measurement works. It is
  designed, it is written down, and it has not run.
