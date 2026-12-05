# 0001 — Swift 6.1 toolchain and Swift 6 language mode

- Status: Accepted
- Date: 2026-12-05

## Context

APEX is a new project with no legacy callers, and it runs checks concurrently:
bounded-parallel compiler invocations, with results collected into evidence
values. Data races in a verification tool would produce wrong evidence, which
is the one failure mode the project cannot tolerate.

The toolchain actually available was measured, not assumed:

```
$ swift --version
Swift version 6.1.3 (swift-6.1.3-RELEASE)
Target: x86_64-unknown-linux-gnu
```

Swift Testing and XCTest both ship in that toolchain
(`/usr/lib/swift/linux/libTesting.so`, `libXCTest.so`), so no test dependency
is needed either.

## Decision

Target the Swift 6.1 toolchain with `swift-tools-version:6.1` and
`swiftLanguageModes: [.v6]`, which enables complete concurrency checking.
Declare `platforms: [.macOS(.v13)]` for future Apple-platform work; it has no
effect on Linux builds.

Use Swift Testing for new tests, since it ships with the toolchain and its
parameterised tests and `.enabled(if:)` conditions suit capability-dependent
checks.

## Consequences

Good:

- Data-race safety is enforced at compile time. Evidence types are `Sendable`
  value types, which is what makes concurrent checks safe without locks.
- Places needing care are forced into the open. `Foundation.Process` is not
  `Sendable`, so it is confined to one lock-guarded box in `SystemProcessRunner`
  rather than being passed around.
- No test-framework dependency.

Costs:

- Swift 6.1 or newer is required; 5.x will not build the package.
- Non-`Sendable` Foundation types need explicit handling, which is more work
  but is also where the concurrency bugs would have been.

Rejected: Swift 5 language mode, which would have made concurrency warnings
advisory. For a tool whose output is meant to be trusted, that is the wrong
default.
