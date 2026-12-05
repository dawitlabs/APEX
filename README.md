# APEX

**Advanced Platform Engineering & Excellence** — a verification-first toolkit
for Swift and Kotlin projects.

APEX answers one question honestly: *what has actually been verified about this
project?*

- Apache-2.0 · version 0.1.0 · written in Swift 6.1 · runs on Linux and macOS
- Verifies **Swift** and **Kotlin/JVM**; inventories Android, Kotlin
  Multiplatform and mixed repositories
- No third-party dependencies · no network calls · no telemetry · no AI required

> Status: the foundation. The CLI works, the Swift verification is real and
> executed, and the limits are documented. The Kotlin adapter is implemented and
> unit-tested, and **its toolchain-dependent checks have never executed on this
> machine**, because no JVM, `kotlinc` or Gradle is installed here. Apple
> platform, Android and Kotlin Multiplatform *verification* is not implemented
> at all. See [Verification limitations](#verification-limitations).

## The problem

This is a real package. Its test target declares no tests at all:

<!-- apex:example zero-test-detection.txt -->
```text
$ swift test
Building for debugging...
[0/13] Write sources
[2/13] Write swift-version-24593BA9C3E375BF.txt
[4/15] Emitting module ZeroTestsPackage
[5/15] Compiling ZeroTestsPackage Empty.swift
[6/16] Wrapping AST for ZeroTestsPackage for debugging
[8/18] Emitting module ZeroTestsPackageTests
[9/18] Compiling ZeroTestsPackageTests NoTestsHere.swift
[10/19] /tmp/tmp.kW1Klrbezb/ZeroTestsPackage/.build/x86_64-unknown-linux-gnu/debug/ZeroTestsPackagePackageDiscoveredTests.derived/all-discovered-tests.swift
[11/19] Write sources
[12/19] Wrapping AST for ZeroTestsPackageTests for debugging
[14/22] Compiling ZeroTestsPackagePackageDiscoveredTests ZeroTestsPackageTests.swift
[15/22] Compiling ZeroTestsPackagePackageDiscoveredTests all-discovered-tests.swift
[16/22] Emitting module ZeroTestsPackagePackageDiscoveredTests
[17/23] /tmp/tmp.kW1Klrbezb/ZeroTestsPackage/.build/x86_64-unknown-linux-gnu/debug/ZeroTestsPackagePackageTests.derived/runner.swift
[18/23] Write sources
[19/23] Wrapping AST for ZeroTestsPackagePackageDiscoveredTests for debugging
[21/25] Emitting module ZeroTestsPackagePackageTests
[22/25] Compiling ZeroTestsPackagePackageTests runner.swift
[23/26] Wrapping AST for ZeroTestsPackagePackageTests for debugging
[24/26] Write Objects.LinkFileList
[25/26] Linking ZeroTestsPackagePackageTests.xctest
Build complete! (15.91s)
Test Suite 'All tests' started at 2026-12-05 10:34:05.837
Test Suite 'debug.xctest' started at 2026-12-05 10:34:05.839
Test Suite 'debug.xctest' passed at 2026-12-05 10:34:05.839
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
Test Suite 'All tests' passed at 2026-12-05 10:34:05.839
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
◇ Test run started.
↳ Testing Library Version: 6.1.3 (1d1f7e489c9c606)
↳ Target Platform: x86_64-unknown-linux-gnu
✔ Test run with 0 tests passed after 0.001 seconds.

$ echo $?
0
$ /workspace/.build/debug/apex verify /tmp/tmp.kW1Klrbezb/ZeroTestsPackage --checks swiftpm.test --allow-test --no-save
No .apex/config.json found; using built-in defaults. Run 'apex init' to record them.
Running 1 check: swiftpm.test
Scope: swiftpm:.

APEX 0.1.0 — verification report
Project:  ZeroTestsPackage (<project>)
Host:     Linux x86_64
Run:      F139C9DF-C2D3-4864-8E38-FB769F50BCA2 at 2026-12-05T10:34:26Z
Status:   INCONCLUSIVE

Project inventory
  kinds:              swift_package
  components:         1
    swiftpm:.                          swift_package (swift, 2 sources)
  production sources: 1
  test sources:       1  (files, not tests)
  unclassified:       0
  manifests:          1

Environment capabilities
  missing                  android.build-tools
  missing                  android.cmdline-tools
  missing                  android.platforms
  missing                  android.sdk
  unsupported_on_platform  apple.sdk
  unsupported_on_platform  cocoapods
  missing                  docker
  not_checked              docker.image
  available                git — git version 2.43.0
  missing                  gradle
  not_applicable           gradle.wrapper
  missing                  java
  missing                  javac
  missing                  jdk
  missing                  kotlin.native
  missing                  kotlinc
  available                swift — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftc — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftpm — Swift Package Manager - Swift 6.1.3
  unsupported_on_platform  xcode
  unsupported_on_platform  xcodebuild

Checks
  INCONCLUSIVE  swiftpm.test [swiftpm:.] — Swift package tests
      'swift test' exited 0 but executed zero tests across SwiftTesting and XCTest.
      tests: 0 executed, 0 failed
             SwiftTesting: 0 executed (test-run summary)
             XCTest: 0 executed (all-tests summary)
             1 test source file discovered (files, not tests)

Recommendations
  - The test run produced no usable verdict. Read the diagnostics above before treating this suite as green.

2 recorded limitations are hidden; run with --verbose or read the JSON report.

$ echo $?
1
```
<!-- /apex:example -->

`swift test` exited **0**. Nothing was verified. Every tool that reads an exit
code called that a passing test suite. APEX does not:

```text
  INCONCLUSIVE  swiftpm.test [swiftpm:.] — Swift package tests
      'swift test' exited 0 but executed zero tests across SwiftTesting and XCTest.
```

It exits **1**, records `inconclusive`, and keeps `exitCode: 0` in the evidence,
because the tool really did succeed. Tool success and verification success are
different facts, and APEX never conflates them.

Gradle has its own version of the same trap, and it is worse, because
`BUILD SUCCESSFUL` is printed after doing nothing at all when every task is
`UP-TO-DATE`. APEX reads Kotlin test counts from the JUnit XML the build wrote,
ignores a report older than the run that supposedly produced it, and reports
`inconclusive` rather than inventing a number.

That is the whole idea, applied consistently:

| Claim people make | What APEX records |
| --- | --- |
| "It builds" | Syntax parsed, or type-checked, or compiled and linked — three different levels |
| "Tests pass" | *N* tests executed, *M* failed. If *N* is 0 or unknown: `inconclusive` |
| "CI is green" | Which checks ran, which were skipped, which were never authorized |
| "It works on iOS" | `unsupported` on a Linux host, with the exact blocker named |
| "The Kotlin suite is green" | Which Gradle tasks executed, and which reported `UP-TO-DATE` and did nothing |
| "92% healthy" | APEX publishes no score. The status is the worst outcome recorded |

## What APEX is not

- Not a UI framework, a linter or a SwiftLint clone.
- Not a security scanner, and not an application-security certifier.
- Not a wrapper around an LLM. It needs no API key and makes no network calls.
- Not a replacement for Xcode, Gradle or Instruments.
- Not a sandbox. Authorized project code runs with your privileges.

## Install from source

Requires Swift 6.1+. There are no dependencies to fetch, so the build works
offline.

```sh
git clone <repository-url> apex
cd apex
swift build -c release
.build/release/apex --version
```

Put it on your `PATH`:

```sh
install -m 0755 .build/release/apex ~/.local/bin/apex
```

No Swift toolchain on the host? Use the pinned container. It mounts only the
repository, with no network, no credentials, no SSH agent and no Docker socket:

```sh
./scripts/swift-docker.sh swift build
./scripts/swift-docker.sh .build/debug/apex --help
```

A binary built in the container needs that container's Swift runtime, so on such
a host run APEX inside it too. See
[Documentation/development/building.md](Documentation/development/building.md).

**Verifying a Kotlin project should not require a Swift toolchain, and will not.**
It does today, because the only way to get APEX is to build it. The mechanism
that fixes this is Swift's Static Linux SDK, which produces a statically linked
binary with no Swift runtime dependency; it is specified in
[ADR 0011](Documentation/decisions/0011-distribution-without-a-swift-toolchain.md)
and not yet done, because installing the SDK needs a download this project has
not made. Until then, a Kotlin developer needs either the container or a Swift
toolchain, and that is a real limitation rather than a plan.

Homebrew, package-registry and binary releases do not exist and will not be
created before the project is published.

## Quick start

```sh
apex doctor                 # what can this machine actually verify?
apex init ./MyProject       # write .apex/config.json (idempotent)
apex inspect ./MyProject    # read-only inventory; executes nothing
apex verify ./MyProject     # run the configured checks, persist the evidence
apex report ./MyProject     # render that evidence; runs no verification
apex diff --baseline old.json --current new.json   # what changed between runs
```

Nothing that executes your project's code runs without being asked:

```sh
apex verify ./MyPackage --checks all --allow-manifest --allow-build --allow-test
```

A new configuration enables `swift.syntax` only. To see every check and its real
outcome, including the Kotlin ones, pass `--checks all` or list them in
`.apex/config.json`.

In a repository with more than one application, name the one you mean:

```sh
apex verify . --component gradle:android/app   # one component
apex verify . --ecosystem kotlin               # every Kotlin component
apex verify . --all-components                 # all of them
```

With several components and no selection, APEX refuses and lists them rather
than guessing which application you meant.

## Commands

| Command | Does | Executes project code? |
| --- | --- | --- |
| `apex init` | Writes `.apex/config.json`. Idempotent, never silently overwrites | No |
| `apex doctor` | Resolves each tool and runs its version command. `--require <ids>` fails when one is missing | No |
| `apex inspect` | Inventories components, manifests, lockfiles, wrappers and sources | No |
| `apex verify` | Runs checks, persists a run record | Only when authorized |
| `apex report` | Renders stored evidence as terminal text, JSON or Markdown | No |
| `apex diff` | Compares two run records and names what changed | No |

Exit codes, the same everywhere:

| Code | Meaning |
| --- | --- |
| `0` | The command completed and nothing it verified failed |
| `1` | A check failed, a test run was inconclusive, or a comparison found a regression |
| `2` | The invocation was wrong, there is no evidence yet, or two records cannot be compared |
| `3` | APEX could not do the work: missing toolchain, unreadable paths, an unmet `--require` |

## Checks

Swift:

| Check | Establishes | Needs |
| --- | --- | --- |
| `swift.syntax` | Every discovered Swift file is grammatical, per the installed compiler frontend | — |
| `swift.typecheck` | The files it could group into a compilation context type-check | — |
| `swiftpm.manifest` | The declared targets, platforms and dependencies | `--allow-manifest` |
| `swiftpm.build` | Targets reachable on this host compile and link | `--allow-build` |
| `swiftpm.test` | A known number of tests executed, and how many failed | `--allow-test` |
| `apple.sdk` | Whether Apple-platform verification is possible here | — |

Kotlin:

| Check | Establishes | Needs |
| --- | --- | --- |
| `kotlin.gradle.wrapper` | The wrapper declares an https distribution, and whether a checksum is declared | — |
| `kotlin.compile` | The Kotlin files it compiled parse and type-check | `kotlinc` |
| `kotlin.gradle.compile` | The named Gradle tasks executed and succeeded | `--allow-build`, Gradle, and the task names in the configuration |
| `kotlin.gradle.test` | A known number of Kotlin tests executed, and how many failed | `--allow-test`, Gradle, and the task names |

Reading a file into a compiler does not run your code, so the first group of
each table needs no authorization. A manifest, a build plugin, a Gradle script
and a test all do run your code, so each is refused by default — per project in
`.apex/config.json`, or per run with a flag.

The Gradle checks carry a second refusal. **APEX runs no task you did not
name**: `compileKotlin` is not assumed to exist, there is no default task list,
and no wildcard. Running the project's own `gradlew`, which downloads and
executes a distribution the project chose, needs its own separate opt-in
(`verification.kotlin.allowProjectWrapper`) because consenting to a build is
not consenting to that.

`apex --help verify` prints this list from the adapters the binary ships, so it
cannot drift from what `verify` will actually run.

## Outcomes

Only `passed` is a positive result. The other six exist so an absence of
evidence can never be read as assurance.

| Outcome | Meaning |
| --- | --- |
| `passed` | Ran, and the property holds |
| `failed` | Ran, and found a defect |
| `skipped` | Nothing applicable here. No Kotlin sources, so nothing to compile |
| `unsupported` | Applicable, and **could not be performed**. Kotlin sources, and no `kotlinc` |
| `not_executed` | Not authorized |
| `inconclusive` | Ran, but supports no verdict |
| `infrastructure_error` | APEX itself failed, or a negative control was accepted |

`skipped` and `unsupported` are deliberately different words. Rounding the
second into the first is how a missing toolchain becomes invisible.

A run's overall status is the **worst** outcome in it, not an average. There is
no score, grade or percentage, by decision:
[ADR 0007](Documentation/decisions/0007-no-overall-score.md). The status is
printed with its composition, because `PASSED` alone would hide how little ran:

```text
Status:   PASSED  (1 passed, 6 skipped, 1 unsupported, 2 not_executed; 9 established nothing)
```

## Example output

Every block below is spliced in from [Examples/](Examples/) by
`scripts/generate-examples.sh`, which captures the real binary. None of it is
written by hand.

### `apex doctor`

<!-- apex:example doctor-linux.txt -->
```text
$ /workspace/.build/debug/apex doctor /workspace
Run with --verbose for resolved paths and per-capability notes.
APEX 0.1.0 — environment
  os:           Linux
  version:      Ubuntu 24.04.5 LTS
  architecture: x86_64

Capabilities
  android.build-tools    missing               
  android.cmdline-tools  missing               
  android.platforms      missing               
  android.sdk            missing               
  apple.sdk              unsupported_on_platform
  cocoapods              unsupported_on_platform
  docker                 missing               
  docker.image           missing               
  git                    available             git version 2.43.0
  gradle                 missing               
  gradle.wrapper         configured            https://services.gradle.org/distributions/gradle-8.14-bin.zip
  java                   missing               
  javac                  missing               
  jdk                    missing               
  kotlin.native          missing               
  kotlinc                missing               
  swift                  available             Swift version 6.1.3 (swift-6.1.3-RELEASE)
  swiftc                 available             Swift version 6.1.3 (swift-6.1.3-RELEASE)
  swiftpm                available             Swift Package Manager - Swift 6.1.3
  xcode                  unsupported_on_platform
  xcodebuild             unsupported_on_platform

Apple-platform verification available: no
  This host is Linux. Apple SDK, xcodebuild and physical-device verification are unavailable here; that is a host limitation, not a project defect.
  A capability marked 'available' means its version command exited 0. It does not prove the tool will succeed on this project.
  A capability marked 'configured' was read from disk and deliberately not executed. A project's Gradle Wrapper is in that category: running it to ask its version would execute project-controlled code.


$ echo $?
0
```
<!-- /apex:example -->

`available` means the version command exited 0. It does not promise the tool
will succeed on your project. `docker` reads as missing because this capture was
taken inside the Swift container, which mounts no Docker socket: reported, not
assumed.

### `apex inspect` on a mixed repository

Classification is **inferred** from layout and file names, and every entry says
so. A file called `FooTests.swift` is not proof of a registered test. Declared
package targets are missing on purpose: reading them means evaluating
`Package.swift`, which runs project code, so it is the separate
`swiftpm.manifest` check. The same rule covers Gradle: a build script is read as
text and never executed, and a wrapper is never run to ask its version.

Here is a Swift package and an Android application in one repository:

<!-- apex:example inspect-mixed-repository.txt -->
```text
$ /workspace/.build/debug/apex inspect /workspace/Fixtures/MixedRepository
APEX 0.1.0 — inventory of MixedRepository
  root:  /workspace/Fixtures/MixedRepository
  kinds: android_application, gradle_build, swift_package

Observed
  manifests:            4
  lockfiles:            0
  gradle wrappers:      0

Components (3)
  gradle:android
    classification: gradle_build
    ecosystem:      kotlin
    build systems:  gradle
    languages:      none
    platforms:      unknown
    sources:        0 production, 0 test, 0 unclassified
  gradle:android/app
    classification: android_application
    ecosystem:      kotlin
    build systems:  gradle
    languages:      kotlin
    platforms:      android
    sources:        1 production, 1 test, 0 unclassified
  swiftpm:.
    classification: swift_package
    ecosystem:      swift
    build systems:  swiftpm
    languages:      swift
    platforms:      unknown
    sources:        1 production, 1 test, 0 unclassified

Inferred classification
  production sources:   2
  test sources (files): 2
  unclassified sources: 0
  by language:          kotlin: 2, swift: 2

Manifests (4)
  Package.swift
  android/app/build.gradle.kts
  android/app/src/main/AndroidManifest.xml
  android/settings.gradle.kts

Production sources (2)
  Sources/MixedCore/Shared.swift [swift]
  android/app/src/main/kotlin/com/example/mixed/Entry.kt [kotlin]

Test sources (2)
  Tests/MixedCoreTests/SharedTests.swift [swift]
  android/app/src/test/kotlin/com/example/mixed/EntryTest.kt [kotlin]

Notes
  - Source classification is inferred from directory layout and file names; it is not read from any build system.
  - Declared package targets require executing Package.swift and are reported by the 'swiftpm.manifest' verification check, not by inspect.
  - Gradle plugin declarations were read from build scripts as text. A plugin applied from a convention plugin or a condition is invisible to inspection, so an absent marker is not proof of absence.

$ echo $?
0
```
<!-- /apex:example -->

Each source file belongs to exactly one component, by nearest declaring
directory, so the per-component counts add up to the repository total. A
repository where the same file is counted twice tells you nothing about either
application.

APEX's own inventory, which finds thirteen components across its fixtures, is in
[`Examples/inspect-apex.txt`](Examples/inspect-apex.txt).

### `apex verify` — APEX verifying itself

<!-- apex:example verify-apex.txt -->
```text
$ /workspace/.build/debug/apex verify /workspace --checks all --allow-manifest --no-save
Running 10 checks: swift.syntax, swift.typecheck, swiftpm.manifest, swiftpm.build, swiftpm.test, apple.sdk, kotlin.gradle.wrapper, kotlin.compile, kotlin.gradle.compile, kotlin.gradle.test
Scope: swiftpm:.

APEX 0.1.0 — verification report
Project:  APEX (<project>)
Host:     Linux x86_64
Run:      53D77279-8F94-48BF-B3BC-EE2D4DE826CF at 2026-12-05T10:33:47Z
Revision: 64e5dd3cf7a7d9546fb95fae874c8cc81ad73ea4
Status:   PASSED  (3 passed, 4 skipped, 1 unsupported, 2 not_executed; 7 established nothing)

Project inventory
  kinds:              android_application, android_library, gradle_build, java_jvm_module, kotlin_jvm_module, kotlin_multiplatform_module, swift_package
  components:         13
    gradle:Fixtures/AndroidLikeProject gradle_build (kotlin, 0 sources)
    gradle:Fixtures/AndroidLikeProject/app android_application (kotlin, 3 sources)
    gradle:Fixtures/AndroidLikeProject/core android_library (kotlin, 1 sources)
    gradle:Fixtures/GradleJavaOnlyProject java_jvm_module (no adapter, 1 sources)
    gradle:Fixtures/KMPLikeProject     kotlin_multiplatform_module (kotlin, 4 sources)
    gradle:Fixtures/KotlinOnlyProject  kotlin_jvm_module (kotlin, 2 sources)
    gradle:Fixtures/MixedRepository/android gradle_build (kotlin, 0 sources)
    gradle:Fixtures/MixedRepository/android/app android_application (kotlin, 2 sources)
    swiftpm:.                          swift_package (swift, 61 sources)
    swiftpm:Fixtures/FailingTestsPackage swift_package (swift, 3 sources)
    swiftpm:Fixtures/MixedRepository   swift_package (swift, 2 sources)
    swiftpm:Fixtures/SamplePackage     swift_package (swift, 3 sources)
    swiftpm:Fixtures/ZeroTestsPackage  swift_package (swift, 2 sources)
  production sources: 53
  test sources:       27  (files, not tests)
  unclassified:       4
  manifests:          22

Environment capabilities
  missing                  android.build-tools
  missing                  android.cmdline-tools
  missing                  android.platforms
  missing                  android.sdk
  unsupported_on_platform  apple.sdk
  unsupported_on_platform  cocoapods
  missing                  docker
  missing                  docker.image
  available                git — git version 2.43.0
  missing                  gradle
  configured               gradle.wrapper — https://services.gradle.org/distributions/gradle-8.14-bin.zip
  missing                  java
  missing                  javac
  missing                  jdk
  missing                  kotlin.native
  missing                  kotlinc
  available                swift — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftc — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftpm — Swift Package Manager - Swift 6.1.3
  unsupported_on_platform  xcode
  unsupported_on_platform  xcodebuild

Checks
  PASS  swift.syntax [swiftpm:.] — Swift syntax parse
      All 57 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE).
      files: 57 discovered, 57 attempted, 57 passed, 0 failed, 0 skipped

  PASS  swift.typecheck [swiftpm:.] — Swift type check
      1 group type-checked with Swift version 6.1.3 (swift-6.1.3-RELEASE). 11 of 57 discovered Swift files were type-checked; 46 were skipped with a reason recorded.
      files: 57 discovered, 11 attempted, 11 passed, 0 failed, 46 skipped

  PASS  swiftpm.manifest [swiftpm:.] — Swift package manifest evaluation
      Manifest declares 7 targets (ApexCLI, ApexCore, ApexDiscovery, ApexKotlin, ApexReporting, ApexSwift, ApexVerification) and 1 test target (ApexTests).

  NOT RUN  swiftpm.build [swiftpm:.] — Swift package build
      Building runs project-controlled code (manifest, plugins, build tools) and was not authorized.

  NOT RUN  swiftpm.test [swiftpm:.] — Swift package tests
      Running tests executes project-controlled code and was not authorized.
      tests: unknown executed, unknown failed
             16 test source files discovered (files, not tests)

  UNSUPPORTED  apple.sdk [swiftpm:.] — Apple SDK verification availability
      Apple SDK verification is not available on Linux; it requires macOS with Xcode.

  SKIP  kotlin.gradle.wrapper [swiftpm:.] — Gradle Wrapper configuration
      Nothing in the selected component is verifiable by 'kotlin.gradle.wrapper', so it did not run.

  SKIP  kotlin.compile [swiftpm:.] — Kotlin/JVM compilation
      Nothing in the selected component is verifiable by 'kotlin.compile', so it did not run.

  SKIP  kotlin.gradle.compile [swiftpm:.] — Gradle Kotlin compilation
      Nothing in the selected component is verifiable by 'kotlin.gradle.compile', so it did not run.

  SKIP  kotlin.gradle.test [swiftpm:.] — Gradle Kotlin tests
      Nothing in the selected component is verifiable by 'kotlin.gradle.test', so it did not run.

Recommendations
  - Run 'apex verify --checks swiftpm.build --allow-build' to find out whether the package compiles.
  - Run 'apex verify --checks swiftpm.test --allow-test' to execute the suite; no test evidence exists yet.
  - Apple-platform targets are unverified here. Re-run APEX on macOS with Xcode to cover them.

29 recorded limitations are hidden; run with --verbose or read the JSON report.

$ echo $?
0
```
<!-- /apex:example -->

Exit 0, with two checks reading `NOT RUN` and four reading `SKIP`. Nothing
failed, and nothing was claimed about building or testing either, because
neither was authorized. The status line says so rather than leaving `PASSED` to
imply more than it means, and the recommendations name the flags that would
authorize the rest.

`swift.typecheck` reports `11 of 57 discovered Swift files were type-checked; 46
were skipped with a reason recorded`. That is thin coverage, and it is stated
rather than hidden: most of APEX's own files import sibling modules, which
cannot be resolved without the package's build graph. A check that excluded what
it could not do and reported the rest as complete success would be the worst
kind of wrong.

### `apex verify` on a Kotlin project, with no Kotlin toolchain

<!-- apex:example verify-kotlin-project.txt -->
```text
$ /workspace/.build/debug/apex verify /workspace/Fixtures/KotlinOnlyProject --checks all --no-save
No .apex/config.json found; using built-in defaults. Run 'apex init' to record them.
Running 10 checks: swift.syntax, swift.typecheck, swiftpm.manifest, swiftpm.build, swiftpm.test, apple.sdk, kotlin.gradle.wrapper, kotlin.compile, kotlin.gradle.compile, kotlin.gradle.test
Scope: gradle:.

APEX 0.1.0 — verification report
Project:  KotlinOnlyProject (<project>)
Host:     Linux x86_64
Run:      4631F8F6-9B84-4905-956F-E63F2F7586D4 at 2026-12-05T10:33:48Z
Status:   PASSED  (1 passed, 6 skipped, 1 unsupported, 2 not_executed; 9 established nothing)

Project inventory
  kinds:              kotlin_jvm_module
  components:         1
    gradle:.                           kotlin_jvm_module (kotlin, 2 sources)
  production sources: 1
  test sources:       1  (files, not tests)
  unclassified:       0
  manifests:          4

Environment capabilities
  missing                  android.build-tools
  missing                  android.cmdline-tools
  missing                  android.platforms
  missing                  android.sdk
  unsupported_on_platform  apple.sdk
  unsupported_on_platform  cocoapods
  missing                  docker
  not_checked              docker.image
  available                git — git version 2.43.0
  missing                  gradle
  configured               gradle.wrapper — https://services.gradle.org/distributions/gradle-8.14-bin.zip
  missing                  java
  missing                  javac
  missing                  jdk
  missing                  kotlin.native
  missing                  kotlinc
  available                swift — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftc — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftpm — Swift Package Manager - Swift 6.1.3
  unsupported_on_platform  xcode
  unsupported_on_platform  xcodebuild

Checks
  SKIP  swift.syntax [gradle:.] — Swift syntax parse
      Nothing in the selected component is verifiable by 'swift.syntax', so it did not run.

  SKIP  swift.typecheck [gradle:.] — Swift type check
      Nothing in the selected component is verifiable by 'swift.typecheck', so it did not run.

  SKIP  swiftpm.manifest [gradle:.] — Swift package manifest evaluation
      Nothing in the selected component is verifiable by 'swiftpm.manifest', so it did not run.

  SKIP  swiftpm.build [gradle:.] — Swift package build
      Nothing in the selected component is verifiable by 'swiftpm.build', so it did not run.

  SKIP  swiftpm.test [gradle:.] — Swift package tests
      Nothing in the selected component is verifiable by 'swiftpm.test', so it did not run.

  SKIP  apple.sdk [gradle:.] — Apple SDK verification availability
      Nothing in the selected component is verifiable by 'apple.sdk', so it did not run.

  PASS  kotlin.gradle.wrapper [gradle:.] — Gradle Wrapper configuration
      1 Gradle Wrapper declares an https distribution: gradle/wrapper/gradle-wrapper.properties: https://services.gradle.org/distributions/gradle-8.14-bin.zip.
      files: 1 discovered, 1 attempted, 1 passed, 0 failed, 0 skipped

  UNSUPPORTED  kotlin.compile [gradle:.] — Kotlin/JVM compilation
      No kotlinc on PATH, so no Kotlin source was compiled.

  NOT RUN  kotlin.gradle.compile [gradle:.] — Gradle Kotlin compilation
      No Gradle compile task is configured, and APEX does not guess one.

  NOT RUN  kotlin.gradle.test [gradle:.] — Gradle Kotlin tests
      No Gradle test task is configured, and APEX does not guess one.
      tests: unknown executed, unknown failed
             1 test source file discovered (files, not tests)

Recommendations
  - No Kotlin toolchain is available here. Install kotlinc, or run APEX where one exists, to compile Kotlin sources.
  - Name the build's real compile task in verification.kotlin.gradleCompileTasks, then run 'apex verify --checks kotlin.gradle.compile --allow-build'.
  - Name the build's real test task in verification.kotlin.gradleTestTasks, then run 'apex verify --checks kotlin.gradle.test --allow-test'.

23 recorded limitations are hidden; run with --verbose or read the JSON report.

$ echo $?
0
```
<!-- /apex:example -->

The one check that only reads files passes. The three that need a toolchain
report what is missing, by name. None of them is rounded up to a pass, and none
is a placeholder that returns success.

### `apex diff` — the regression a single run cannot see

Two runs of one project, where the second ran fewer checks:

<!-- apex:example diff-coverage-loss.txt -->
```text
$ /workspace/.build/debug/apex diff . --baseline /tmp/tmp.kW1Klrbezb/SamplePackage/.apex/evidence/run-20261205T103453Z-04217E36.json --current /tmp/tmp.kW1Klrbezb/SamplePackage/.apex/evidence/run-20261205T103455Z-90D85FDB.json
APEX evidence comparison
Baseline: 04217E36-79EF-4BCE-B735-75E0B8004AB0 at 2026-12-05T10:34:53Z
Current:  90D85FDB-9A9E-415E-8BB6-18C48254AB5A at 2026-12-05T10:34:55Z
Verdict:  REGRESSED

  CHECK GONE    apple.sdk [swiftpm:.]
      unsupported → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.compile [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.gradle.compile [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.gradle.test [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    kotlin.gradle.wrapper [swiftpm:.]
      skipped → absent: a check present in the baseline is absent from the current run
  CHECK GONE    swift.typecheck [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  CHECK GONE    swiftpm.build [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  CHECK GONE    swiftpm.manifest [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  CHECK GONE    swiftpm.test [swiftpm:.]
      passed → absent: a check that passed in the baseline is absent from the current run; coverage was lost, which is not an improvement
  UNCHANGED     swift.syntax [swiftpm:.]
      passed → passed: unchanged

Notes
  - A smaller failure count is not an improvement when the checks that reported those failures stopped running.
  - A smaller executed-test count is reported as a coverage change, not a regression: tests are sometimes deleted on purpose.

$ echo $?
1
```
<!-- /apex:example -->

No check failed in either run, and the verdict is `REGRESSED` with exit 1.
Four checks that passed in the baseline are absent from the current record,
which is lost assurance. **Fewer failures is not an improvement when the checks
that found those failures stopped running** — that sentence is the reason the
command exists.

### `apex report --format json`

Reports come from persisted evidence, so `report` can never invent a result.
The schema is documented in
[Documentation/engineering/evidence-schema.md](Documentation/engineering/evidence-schema.md).

```sh
# Which checks ran, against which component, and what did each conclude?
apex report --format json | jq '.evidence.checks | map({checkID, componentID, outcome})'

# Never trust a suite whose executed count is 0 or null.
apex report --format json | jq '
  .evidence.checks[] | select(.checkID == "swiftpm.test")
  | {outcome, executed: .testCounts.executed}'

# Everything the run explicitly does not establish.
apex report --format json | jq -r '.evidence.checks[].limitations[]'
```

More, including the full JSON and Markdown reports, in
[Examples/](Examples/).

## Configuration

`apex init` writes `.apex/config.json`. Commit it; `.apex/evidence/` belongs in
`.gitignore`. Verification scratch is not written into your project at all: it
goes to a per-run directory under the system temporary directory and is removed
when the run returns.

```jsonc
{
  "schemaVersion": 2,
  "project": { "name": "MyProject" },
  "discovery": {
    "sourceRoots": [],                       // empty: the whole root
    "excludedDirectories": [".build", ".git", "Pods", "build", "node_modules"],
    "followSymlinks": false,                 // links outside the root are always refused
    "maximumFileCount": 50000                // a mistargeted root cannot walk a disk
  },
  "verification": {
    "allowBuildExecution": false,            // all three default to false
    "allowTestExecution": false,
    "allowManifestExecution": false,
    "checks": ["swift.syntax"],              // or ["all"]
    "timeoutSeconds": 600,
    "maximumParallelProcesses": 2,
    "dockerImage": null,                     // probed by doctor; never pulled
    "dockerImageDigest": null,               // pin an identity; a tag is not a digest
    "ecosystems": ["swift", "kotlin"],       // absent: every ecosystem detected
    "kotlin": {
      "gradleCompileTasks": [],              // no defaults: APEX runs no task you did not name
      "gradleTestTasks": [],
      "allowProjectWrapper": false,          // running ./gradlew is its own opt-in
      "offline": true,                       // not an OS network sandbox
      "testResultDirectories": ["build/test-results"]
    },
    "components": [
      { "id": "gradle:android/app", "checks": ["kotlin.gradle.wrapper"] }
    ]
  },
  "reporting": {
    "evidenceDirectory": ".apex/evidence",
    "portablePaths": true                    // <project> and <home> placeholders
  }
}
```

Every field added in schema 2 is optional with a documented default, so a
configuration written by APEX 0.1.0 is still read, unchanged and unrewritten
([ADR 0009](Documentation/decisions/0009-additive-schema-versioning.md)). This
repository's own `.apex/config.json` is deliberately still at schema 1, so that
compatibility is exercised every time anyone runs APEX on APEX. An unsupported
`schemaVersion` fails with the version named, rather than a confusing decoding
error.

## Verification limitations

Stated plainly, because a toolkit about honest reporting cannot be vague here.

**Implemented and executed** on Linux with Swift 6.1.3:

- Swift: compiler-frontend syntax parsing, bounded type checking with a negative
  control, SwiftPM manifest evaluation, build and test.
- Zero-test, unparseable-output and interrupted-run detection.
- Component discovery for Swift packages, Xcode projects and workspaces, Gradle
  and Maven projects, Android modules and Kotlin Multiplatform source sets, each
  source file attributed to exactly one component.
- Bounded JUnit XML reading, which refuses `<!DOCTYPE` outright, and
  stale-report rejection by modification time.
- Capability detection for both ecosystems, evidence persistence, all three
  report formats, and evidence comparison.
- 248 automated tests, including real compiler and SwiftPM runs against the
  packages in `Fixtures/`. Five of the rules above have been mutation-tested:
  each was broken on purpose and each was caught.

**Implemented, never executed here, and therefore not claimed to work:**

- `kotlin.compile`, `kotlin.gradle.compile` and `kotlin.gradle.test`. This
  machine has no `kotlinc`, no Gradle and no JVM on `PATH`, and installing one
  was outside what this work was authorized to do. The adapter's logic is
  covered by unit tests against a recorded process runner, and the real
  toolchain suite is `.enabled(if:)`-gated and reports as **skipped**. Parser
  tests are not a substitute for an executed Kotlin suite, and this document
  will not pretend otherwise. The precise blocker and the smallest bootstrap
  procedure are in
  [ADR 0010](Documentation/decisions/0010-kotlin-toolchain-strategy.md).
- The macOS capability probes (`xcodebuild`, `xcrun`, `xcode-select`,
  CocoaPods). They compile and have never run on macOS, so macOS support is not
  claimed.
- The CI workflow in `.github/workflows/ci.yml` is prepared and has **not** been
  dispatched. YAML that parses is not a passing build.

**Not implemented:**

- Apple-platform builds, simulator or device test execution, binary inspection,
  physical-device certification, coverage.
- **Android verification.** An Android module is discovered, classified and
  reported, and no check compiles it. Discovery is not support.
- **Kotlin Multiplatform verification.** Source sets are detected by directory
  convention and reported as `inferred`. No KMP target is compiled, and
  Kotlin/Native is not exercised at all.
- Reading an Xcode project's or workspace's targets and build settings. Their
  presence is detected; their contents are not parsed.
- Maven. A `pom.xml` is inventoried; there is no Maven adapter.

**Boundaries by design:**

- Parsing is not compilation. A source importing UIKit parses on Linux and
  cannot be type-checked there.
- A passing build on Linux says nothing about Apple-platform targets.
- Swift test counts are parsed from runner text for the XCTest and Swift Testing
  versions in use. A future format APEX does not recognise yields
  `inconclusive`, never a pass.
- Kotlin test counts come from JUnit XML, which carries no run identifier, so
  provenance rests on modification time.
- Gradle's `--offline` is **not** an operating-system network sandbox, and
  `--no-daemon` does **not** guarantee every descendant process has exited.
- The subprocess runner is **not a sandbox**. Verify untrusted projects in a
  container or VM you are willing to lose.
- APEX has no third-party Swift dependencies, which reduces supply-chain
  exposure and does not eliminate it: the compiler, the container image, the
  host OS and the CI actions are all trusted inputs.
- APEX is not a security scanner and certifies nothing about security.

## Privacy

Local-only by default and by design: no telemetry, no analytics, no cloud
service, no automatic uploads, no automatic tool installs, no image pulls. APEX
has no HTTP client.

Persisted evidence rewrites absolute paths as `<project>` and `<home>`, redacts
credential-shaped arguments, and never records environment variables. Reports
can still contain file names and compiler messages: check one before attaching
it to a public issue.

## Documentation

| Document | Contents |
| --- | --- |
| [Verification model](Documentation/engineering/verification-model.md) | The assurance ladder per ecosystem, the seven outcomes, test counting, zero-test detection, the comparison rules |
| [Evidence schema](Documentation/engineering/evidence-schema.md) | File layout, versioning and compatibility, every field, components |
| [Threat model](Documentation/engineering/threat-model.md) | Threats, mitigations, the Gradle boundary, and what is explicitly not a boundary |
| [Swift support](Documentation/engineering/swift-support.md) | What is implemented, what has executed, and what is absent |
| [Kotlin support](Documentation/engineering/kotlin-support.md) | The same three columns, including the blocker on this host |
| [Architecture](Documentation/architecture/overview.md) | Module graph, data flow, the process-execution seam |
| [Planned modules](Documentation/architecture/modules.md) | The ten engineering capabilities and their evidence boundaries |
| [Adapter development](Documentation/guides/adapter-development.md) | How to add an ecosystem, written from the two that exist |
| [Decisions](Documentation/decisions/) | Eleven ADRs, including why there are no dependencies, no score and no plugin system |
| [Building](Documentation/development/building.md) | Native and container workflows, the test suite, negative controls, the mutation table |
| [AGENTS.md](AGENTS.md) | Engineering contract for AI coding agents |

## For AI coding agents

APEX requires no AI and contains no LLM client
([ADR 0005](Documentation/decisions/0005-ai-independence.md)). It is built to be
*consumed* by agents, which are structurally prone to the error it prevents:
reporting verification that never ran.

Read [AGENTS.md](AGENTS.md) for the contract, and
[Skills/apex-verification/](Skills/apex-verification/) for a reusable skill.
Copy that directory into `~/.claude/skills/` to install it for Claude Code.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). One rule above the rest: **do not report
a result you did not observe.**

```sh
swift build && swift test
# or, with no native toolchain:
./scripts/swift-docker.sh swift build && ./scripts/swift-docker.sh swift test
```

Security issues: [SECURITY.md](SECURITY.md). Do not open a public issue.

## Licence

[Apache License 2.0](LICENSE). See [NOTICE](NOTICE).

"APEX" is used as this project's name. No trademark search has been carried out
and no trademark rights are claimed. APEX is not affiliated with Apple Inc.,
Google LLC or JetBrains s.r.o.
