# APEX verification report

| Field | Value |
| --- | --- |
| APEX version | 0.1.0 |
| Project | APEX |
| Project root | `<project>` |
| Host | Linux x86_64 |
| Run | `0B071CBA-9EA0-4EB0-B5B9-BD9731047700` |
| Generated | 2026-12-05T08:52:22Z |
| Overall status | **PASSED** |

## Project inventory

| Item | Count |
| --- | --- |
| Detected kinds | swift_package |
| Production sources | 28 |
| Test sources (files) | 15 |
| Unclassified sources | 0 |
| Manifests | 4 |
| Inventory truncated | false |

Source classification notes:

- Source classification is inferred from directory layout and file names; it is not read from any build system.
- Declared package targets require executing Package.swift and are reported by the 'swiftpm.manifest' verification check, not by inspect.

## Environment capabilities

| Capability | State | Detail |
| --- | --- | --- |
| apple.sdk | `unsupported_on_platform` | — |
| cocoapods | `unsupported_on_platform` | — |
| docker | `missing` | — |
| docker.image | `missing` | — |
| git | `available` | git version 2.43.0 |
| swift | `available` | Swift version 6.1.3 (swift-6.1.3-RELEASE) |
| swiftc | `available` | Swift version 6.1.3 (swift-6.1.3-RELEASE) |
| swiftpm | `available` | Swift Package Manager - Swift 6.1.3 |
| xcode | `unsupported_on_platform` | — |
| xcodebuild | `unsupported_on_platform` | — |

## Checks

| Check | Outcome | Summary |
| --- | --- | --- |
| `swift.syntax` | **PASS** | All 43 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE). |
| `swiftpm.manifest` | **PASS** | Manifest declares 5 targets (ApexCLI, ApexCore, ApexDiscovery, ApexReporting, ApexVerification) and 1 test target (ApexTests). |
| `swiftpm.build` | **NOT RUN** | Building runs project-controlled code (manifest, plugins, build tools) and was not authorized. |
| `swiftpm.test` | **NOT RUN** | Running tests executes project-controlled code and was not authorized. |
| `apple.sdk` | **UNSUPPORTED** | Apple SDK verification is not available on Linux; it requires macOS with Xcode. |

### `swift.syntax` — Swift syntax parse

- Outcome: **PASS**
- Summary: All 43 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE).
- Duration: 2.96s
- Toolchain: Swift version 6.1.3 (swift-6.1.3-RELEASE) (x86_64-unknown-linux-gnu)
- Files: 43 discovered, 43 attempted, 43 passed, 0 failed, 0 skipped
- Command: `/usr/bin/swiftc -frontend -parse <project>/Fixtures/FailingTestsPackage/Sources/FailingTestsPackage/Defective.swift` → exit 0

Limitations:

- Syntax parsing only. It does not type-check, resolve modules, link, or prove the project compiles.
- A source importing an Apple framework parses here; proving it compiles needs an Apple SDK.

### `swiftpm.manifest` — Swift package manifest evaluation

- Outcome: **PASS**
- Summary: Manifest declares 5 targets (ApexCLI, ApexCore, ApexDiscovery, ApexReporting, ApexVerification) and 1 test target (ApexTests).
- Duration: 0.38s
- Command: `/usr/bin/swift package dump-package` → exit 0

Limitations:

- These target names are declared in the manifest, not proven to build.

### `swiftpm.build` — Swift package build

- Outcome: **NOT RUN**
- Summary: Building runs project-controlled code (manifest, plugins, build tools) and was not authorized.
- Duration: 0.00s

Limitations:

- Pass --allow-build, or set verification.allowBuildExecution, to run the build.

### `swiftpm.test` — Swift package tests

- Outcome: **NOT RUN**
- Summary: Running tests executes project-controlled code and was not authorized.
- Duration: 0.00s
- Tests executed: unknown
- Tests failed: unknown
  - 15 files classified as test sources, which is not a test count

Limitations:

- Pass --allow-test, or set verification.allowTestExecution, to run the suite.
- 15 files look like test sources, which is not the same as 15 tests.

### `apple.sdk` — Apple SDK verification availability

- Outcome: **UNSUPPORTED**
- Summary: Apple SDK verification is not available on Linux; it requires macOS with Xcode.
- Duration: 0.00s

Limitations:

- No claim is made about whether this project compiles, links or runs against an Apple SDK.
- Targets importing UIKit, SwiftUI, AppKit or other Apple frameworks remain unverified beyond syntax parsing.
- This is a limitation of the host, not a finding about the project.
- To verify these targets, run APEX on macOS with Xcode installed, or hand off to a macOS runner.

## Recommendations

- Run 'apex verify --checks swiftpm.build --allow-build' to find out whether the package compiles.
- Run 'apex verify --checks swiftpm.test --allow-test' to execute the suite; no test evidence exists yet.
- Apple-platform targets are unverified here. Re-run APEX on macOS with Xcode to cover them.

## What this report does not claim

- APEX reports no overall engineering score. The status above is decided by the worst outcome recorded, not by a ratio of passing checks.
- A check recorded as `SKIP`, `NOT RUN` or `UNSUPPORTED` establishes nothing about the project.
- Syntax parsing is not compilation, and a successful build is not a successful test run.
