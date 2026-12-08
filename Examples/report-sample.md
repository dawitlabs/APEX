# The Markdown report, rendered from stored evidence. apex report never re-runs verification.
#
# Normalized for documentation: timestamps, run ids, temporary paths, durations
# and SwiftPM build progress are placeholders. Outcomes, counts, exit codes,
# diagnostics, toolchain versions and verification scope are exactly as
# captured. Prove it: generate-examples.sh --check

# APEX verification report

| Field | Value |
| --- | --- |
| APEX version | 0.2.0 |
| Project | SamplePackage |
| Project root | `&lt;project&gt;` |
| Host | Linux x86\_64 |
| Run | `<run-id>` |
| Generated | <timestamp> |
| Overall status | **PASSED** |

## Project inventory

| Item | Count |
| --- | --- |
| Detected kinds | swift\_package |
| Components | swiftpm:. |
| Sources by language | swift: 3 |
| Production sources | 1 |
| Test sources (files) | 2 |
| Unclassified sources | 0 |
| Manifests | 1 |
| Inventory truncated | false |

Source classification notes:

- Source classification is inferred from directory layout and file names; it is not read from any build system.
- Declared package targets require executing Package.swift and are reported by the 'swiftpm.manifest' verification check, not by inspect.

## Environment capabilities

| Capability | State | Detail |
| --- | --- | --- |
| android.build-tools | `missing` | — |
| android.cmdline-tools | `missing` | — |
| android.platforms | `missing` | — |
| android.sdk | `missing` | — |
| apple.sdk | `unsupported\_on\_platform` | — |
| cocoapods | `unsupported\_on\_platform` | — |
| docker | `missing` | — |
| docker.image | `not\_checked` | — |
| git | `available` | git version 2.43.0 |
| gradle | `missing` | — |
| gradle.wrapper | `not\_applicable` | — |
| java | `missing` | — |
| javac | `missing` | — |
| jdk | `missing` | — |
| kotlin.native | `missing` | — |
| kotlinc | `missing` | — |
| swift | `available` | Swift version 6.1.3 (swift-6.1.3-RELEASE) |
| swiftc | `available` | Swift version 6.1.3 (swift-6.1.3-RELEASE) |
| swiftpm | `available` | Swift Package Manager - Swift 6.1.3 |
| xcode | `unsupported\_on\_platform` | — |
| xcodebuild | `unsupported\_on\_platform` | — |

## Checks

| Check | Component | Outcome | Summary |
| --- | --- | --- | --- |
| `swift.syntax` | `swiftpm:.` | **PASS** | All 3 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE). |
| `swift.typecheck` | `swiftpm:.` | **PASS** | 1 group type-checked with Swift version 6.1.3 (swift-6.1.3-RELEASE). 1 of 3 discovered Swift files were type-checked; 2 were skipped with a reason recorded. |
| `swift.concurrency` | `swiftpm:.` | **PASS** | 1 group raised no diagnostic under Swift 6 language mode with -strict-concurrency=complete. 1 of 3 discovered Swift files were checked under Swift 6 language mode with -strict-concurrency=complete; 2 were skipped with a reason recorded. |
| `swiftpm.manifest` | `swiftpm:.` | **PASS** | Manifest declares 1 target (SamplePackage) and 1 test target (SamplePackageTests). |
| `swiftpm.build` | `swiftpm:.` | **PASS** | 'swift build' completed for the default configuration on Linux. |
| `swiftpm.test` | `swiftpm:.` | **PASS** | 4 tests executed with no failures (SwiftTesting: 2, XCTest: 2). |
| `apple.sdk` | `swiftpm:.` | **UNSUPPORTED** | Apple SDK verification is not available on Linux; it requires macOS with Xcode. |
| `kotlin.gradle.wrapper` | `swiftpm:.` | **SKIP** | Nothing in the selected component is verifiable by 'kotlin.gradle.wrapper', so it did not run. |
| `kotlin.compile` | `swiftpm:.` | **SKIP** | Nothing in the selected component is verifiable by 'kotlin.compile', so it did not run. |
| `kotlin.gradle.compile` | `swiftpm:.` | **SKIP** | Nothing in the selected component is verifiable by 'kotlin.gradle.compile', so it did not run. |
| `kotlin.gradle.test` | `swiftpm:.` | **SKIP** | Nothing in the selected component is verifiable by 'kotlin.gradle.test', so it did not run. |

### `swift.syntax` — Swift syntax parse

- Outcome: **PASS**
- Component: `swiftpm:.`
- Summary: All 3 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE).
- Duration: <duration>
- Toolchain: Swift version 6.1.3 (swift-6.1.3-RELEASE) (x86\_64-unknown-linux-gnu)
- Files: 3 discovered, 3 attempted, 3 passed, 0 failed, 0 skipped
- Command: `/usr/bin/swiftc -frontend -parse &lt;project&gt;/Sources/SamplePackage/Arithmetic.swift` → exit 0

Limitations:

- Syntax parsing only. It does not type-check, resolve modules, link, or prove the project compiles.
- A source importing an Apple framework parses here; proving it compiles needs an Apple SDK.

### `swift.typecheck` — Swift type check

- Outcome: **PASS**
- Component: `swiftpm:.`
- Summary: 1 group type-checked with Swift version 6.1.3 (swift-6.1.3-RELEASE). 1 of 3 discovered Swift files were type-checked; 2 were skipped with a reason recorded.
- Duration: <duration>
- Toolchain: Swift version 6.1.3 (swift-6.1.3-RELEASE) (x86\_64-unknown-linux-gnu)
- Files: 3 discovered, 1 attempted, 1 passed, 0 failed, 2 skipped
- Command: `/usr/bin/swiftc -typecheck &lt;project&gt;/Sources/SamplePackage/Arithmetic.swift` → exit 0

Limitations:

- Type checking is bounded: a group is attempted only where the compiler can resolve every module it imports without a build system.
- Which files are skipped is decided from their imports before the compiler runs, never from a failure.
- A module declared by this project is not available here, so a file importing one is skipped rather than reported as broken.
- Passing a group proves its declarations type-check together. It does not prove the project builds or links.
- not type-checked — Tests/SamplePackageTests (2 files): Tests/SamplePackageTests/SwiftTestingCases.swift imports 'SamplePackage', a module no isolated type check can resolve

### `swift.concurrency` — Swift concurrency check

- Outcome: **PASS**
- Component: `swiftpm:.`
- Summary: 1 group raised no diagnostic under Swift 6 language mode with -strict-concurrency=complete. 1 of 3 discovered Swift files were checked under Swift 6 language mode with -strict-concurrency=complete; 2 were skipped with a reason recorded.
- Duration: <duration>
- Toolchain: Swift version 6.1.3 (swift-6.1.3-RELEASE) (x86\_64-unknown-linux-gnu)
- Files: 3 discovered, 1 attempted, 1 passed, 0 failed, 2 skipped
- Command: `/usr/bin/swiftc -typecheck -swift-version 6 -strict-concurrency=complete &lt;project&gt;/Sources/SamplePackage/Arithmetic.swift` → exit 0

Limitations:

- The verdict is for Swift 6 language mode with -strict-concurrency=complete. The same sources under another mode are a different question, and this check never reports one mode's result as the other's.
- Bounded the same way as swift.typecheck: a group is attempted only where the compiler can resolve every module it imports without a build system, decided from imports before anything runs.
- A pass means the compiler raised no diagnostic under this mode. It is not freedom from data races: the checking is static, nonisolated(unsafe), @unchecked Sendable and @preconcurrency all silence it by design, and nothing here runs a thread.
- Warnings are not failures here. Under Swift 5 mode most concurrency diagnostics are warnings, which is exactly why the mode is recorded.
- not checked — Tests/SamplePackageTests (2 files): Tests/SamplePackageTests/SwiftTestingCases.swift imports 'SamplePackage', a module no isolated type check can resolve

### `swiftpm.manifest` — Swift package manifest evaluation

- Outcome: **PASS**
- Component: `swiftpm:.`
- Summary: Manifest declares 1 target (SamplePackage) and 1 test target (SamplePackageTests).
- Duration: <duration>
- Command: `/usr/bin/swift package dump-package` → exit 0

Limitations:

- These target names are declared in the manifest, not proven to build.

### `swiftpm.build` — Swift package build

- Outcome: **PASS**
- Component: `swiftpm:.`
- Summary: 'swift build' completed for the default configuration on Linux.
- Duration: <duration>
- Command: `/usr/bin/swift build --scratch-path &lt;home&gt;/apex-<run-id>/swiftpm --jobs 2` → exit 0

Limitations:

- Proves only that targets reachable on this host compile and link. It says nothing about Apple-platform-only targets.

Artifacts:

- stdout: `&lt;project&gt;/.apex/evidence/logs/<run-id>/swift-<run-id>.out.log` (0 bytes)
- stderr: `&lt;project&gt;/.apex/evidence/logs/<run-id>/swift-<run-id>.err.log` (0 bytes)

### `swiftpm.test` — Swift package tests

- Outcome: **PASS**
- Component: `swiftpm:.`
- Summary: 4 tests executed with no failures (SwiftTesting: 2, XCTest: 2).
- Duration: <duration>
- Tests executed: 4
- Tests failed: 0
  - SwiftTesting: 2 executed, 0 failed (source: test-run summary)
  - XCTest: 2 executed, 0 failed (source: all-tests summary)
  - 2 files classified as test sources, which is not a test count
- Command: `/usr/bin/swift test --scratch-path &lt;home&gt;/apex-<run-id>/swiftpm --jobs 2` → exit 0

Limitations:

- Test counts are read from the runner's text output; the parser understands the XCTest and Swift Testing formats shipped with the toolchain in use.

Artifacts:

- stdout: `&lt;project&gt;/.apex/evidence/logs/<run-id>/swift-<run-id>.out.log` (0 bytes)
- stderr: `&lt;project&gt;/.apex/evidence/logs/<run-id>/swift-<run-id>.err.log` (0 bytes)

### `apple.sdk` — Apple SDK verification availability

- Outcome: **UNSUPPORTED**
- Component: `swiftpm:.`
- Summary: Apple SDK verification is not available on Linux; it requires macOS with Xcode.
- Duration: <duration>

Limitations:

- No claim is made about whether this project compiles, links or runs against an Apple SDK.
- Targets importing UIKit, SwiftUI, AppKit or other Apple frameworks remain unverified beyond syntax parsing.
- This is a limitation of the host, not a finding about the project.
- To verify these targets, run APEX on macOS with Xcode installed, or hand off to a macOS runner.

### `kotlin.gradle.wrapper` — Gradle Wrapper configuration

- Outcome: **SKIP**
- Component: `swiftpm:.`
- Summary: Nothing in the selected component is verifiable by 'kotlin.gradle.wrapper', so it did not run.
- Duration: <duration>

Limitations:

- Detected components: swiftpm:..
- A skipped check establishes nothing about this project.

### `kotlin.compile` — Kotlin/JVM compilation

- Outcome: **SKIP**
- Component: `swiftpm:.`
- Summary: Nothing in the selected component is verifiable by 'kotlin.compile', so it did not run.
- Duration: <duration>

Limitations:

- Detected components: swiftpm:..
- A skipped check establishes nothing about this project.

### `kotlin.gradle.compile` — Gradle Kotlin compilation

- Outcome: **SKIP**
- Component: `swiftpm:.`
- Summary: Nothing in the selected component is verifiable by 'kotlin.gradle.compile', so it did not run.
- Duration: <duration>

Limitations:

- Detected components: swiftpm:..
- A skipped check establishes nothing about this project.

### `kotlin.gradle.test` — Gradle Kotlin tests

- Outcome: **SKIP**
- Component: `swiftpm:.`
- Summary: Nothing in the selected component is verifiable by 'kotlin.gradle.test', so it did not run.
- Duration: <duration>

Limitations:

- Detected components: swiftpm:..
- A skipped check establishes nothing about this project.

## Recommendations

- Apple-platform targets are unverified here. Re-run APEX on macOS with Xcode to cover them.

## What this report does not claim

- APEX reports no overall engineering score. The status above is decided by the worst outcome recorded, not by a ratio of passing checks.
- A check recorded as `SKIP`, `NOT RUN` or `UNSUPPORTED` establishes nothing about the project.
- Syntax parsing is not compilation, and a successful build is not a successful test run.

