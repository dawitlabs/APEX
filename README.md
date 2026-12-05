# APEX

**Advanced Platform Engineering & Excellence** — a verification-first toolkit
for Swift and Apple-platform projects.

APEX answers one question honestly: *what has actually been verified about this
project?*

- Apache-2.0 · version 0.1.0 · Swift 6.1 · Linux and macOS
- No third-party dependencies · no network calls · no telemetry · no AI required

> Status: 0.1.0 is the foundation release. The CLI works, the verification is
> real, and the limits are documented. Apple-platform build, binary and device
> checks are **not** implemented, and the macOS code paths have **not** been
> executed on macOS. See [Verification limitations](#verification-limitations).

## The problem

This is a real package. Its test target declares no tests at all:

```text
# A package whose test target declares no tests.

$ swift test   # inside the package
Test Suite 'debug.xctest' passed at 2026-12-05 08:54:18.570
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
Test Suite 'All tests' passed at 2026-12-05 08:54:18.570
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
◇ Test run started.
↳ Testing Library Version: 6.1.3 (1d1f7e489c9c606)
↳ Target Platform: x86_64-unknown-linux-gnu
✔ Test run with 0 tests passed after 0.001 seconds.
$ echo $?
0

$ apex verify . --checks swiftpm.test --allow-test
Checks
  INCONCLUSIVE  swiftpm.test — Swift package tests
      'swift test' exited 0 but executed zero tests across SwiftTesting and XCTest.
      tests: 0 executed, 0 failed
             SwiftTesting: 0 executed (test-run summary)
             XCTest: 0 executed (all-tests summary)
             1 test source file discovered (files, not tests)
$ echo $?
1
```

`swift test` exited **0**. Nothing was verified. Every tool that reads an exit
code called that a passing test suite.

APEX exits **1** and records `inconclusive`, because a test run that executed
zero tests establishes nothing. It keeps `exitCode: 0` in the evidence, because
the tool really did succeed — tool success and verification success are
different facts, and APEX never conflates them.

That is the whole idea, applied consistently:

| Claim people make | What APEX records |
| --- | --- |
| "It builds" | Syntax parsed, or type-checked, or compiled and linked — these are three different levels |
| "Tests pass" | *N* tests executed, *M* failed. If *N* is 0 or unknown: `inconclusive` |
| "CI is green" | Which checks ran, which were skipped, which were never authorized |
| "It works on iOS" | `unsupported` on a Linux host, with the exact blocker named |
| "92% healthy" | APEX publishes no score. The status is the worst outcome recorded |

## What APEX is not

- Not a UI framework, a linter or a SwiftLint clone.
- Not a security scanner, and not an application-security certifier.
- Not a wrapper around an LLM. It needs no API key and makes no network calls.
- Not a replacement for Xcode or Instruments.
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

Homebrew, package-registry and binary releases do not exist and will not be
created before the project is published.

## Quick start

```sh
apex doctor                 # what can this machine actually verify?
apex init ./MyPackage       # write .apex/config.json (idempotent)
apex inspect ./MyPackage    # read-only inventory; executes nothing
apex verify ./MyPackage     # run the configured checks, persist the evidence
apex report ./MyPackage     # render that evidence; runs no verification
```

Nothing that executes your project's code runs without being asked:

```sh
apex verify ./MyPackage --checks all --allow-manifest --allow-build --allow-test
```

## Commands

| Command | Does | Executes project code? |
| --- | --- | --- |
| `apex init` | Writes `.apex/config.json`. Idempotent, never silently overwrites | No |
| `apex doctor` | Resolves each tool and runs its version command | No |
| `apex inspect` | Inventories manifests, lockfiles and sources | No |
| `apex verify` | Runs checks, persists a run record | Only when authorized |
| `apex report` | Renders stored evidence as terminal text, JSON or Markdown | No |

Exit codes, the same everywhere:

| Code | Meaning |
| --- | --- |
| `0` | The command completed and nothing it verified failed |
| `1` | A check failed, or a test run was inconclusive |
| `2` | The invocation was wrong, or there is no evidence yet |
| `3` | APEX could not do the work: missing toolchain, unreadable paths |

## Checks

| Check | Establishes | Needs |
| --- | --- | --- |
| `swift.syntax` | Every discovered Swift file is grammatical, per the installed compiler frontend | — |
| `swiftpm.manifest` | The declared targets, platforms and dependencies | `--allow-manifest` |
| `swiftpm.build` | Targets reachable on this host compile and link | `--allow-build` |
| `swiftpm.test` | A known number of tests executed, and how many failed | `--allow-test` |
| `apple.sdk` | Whether Apple-platform verification is possible here | — |

`swift.syntax` needs no authorization because reading a file into a parser does
not run your code. A manifest, a build plugin and a test all do, so each is
refused by default — per project in `.apex/config.json`, or per run with a flag.

## Outcomes

Only `passed` is a positive result. The other six exist so an absence of
evidence can never be read as assurance.

| Outcome | Meaning |
| --- | --- |
| `passed` | Ran, and the property holds |
| `failed` | Ran, and found a defect |
| `skipped` | Nothing applicable to check |
| `unsupported` | This host cannot run it |
| `not_executed` | Not authorized |
| `inconclusive` | Ran, but supports no verdict |
| `infrastructure_error` | APEX itself failed |

A run's overall status is the **worst** outcome in it, not an average. There is
no score, grade or percentage, by decision:
[ADR 0007](Documentation/decisions/0007-no-overall-score.md).

## Example output

All output below is captured from the built binary on Linux with Swift 6.1.3.

### `apex doctor`

```text
$ apex doctor
APEX 0.1.0 — environment
  os:           Linux
  version:      Ubuntu 24.04.5 LTS
  architecture: x86_64

Capabilities
  apple.sdk     unsupported_on_platform
  cocoapods     unsupported_on_platform
  docker        missing               
  docker.image  missing               
  git           available             git version 2.43.0
  swift         available             Swift version 6.1.3 (swift-6.1.3-RELEASE)
  swiftc        available             Swift version 6.1.3 (swift-6.1.3-RELEASE)
  swiftpm       available             Swift Package Manager - Swift 6.1.3
  xcode         unsupported_on_platform
  xcodebuild    unsupported_on_platform

Apple-platform verification available: no
  This host is Linux. Apple SDK, xcodebuild and physical-device verification are unavailable here; that is a host limitation, not a project defect.
  A capability marked 'available' means its version command exited 0. It does not prove the tool will succeed on this project.
```

`docker` reads as missing because this capture was taken inside the Swift
container, which mounts no Docker socket. Reported, not assumed. `available`
means the version command exited 0 — it does not promise the tool will succeed
on your project.

### `apex inspect`

```text
$ apex inspect --limit 4
APEX 0.1.0 — inventory of APEX
  root:  /workspace
  kinds: swift_package
  git:   main @ aae93dbea6b0

Observed
  manifests:            4
  lockfiles:            0

Inferred classification
  production sources:   28
  test sources (files): 15
  unclassified sources: 0

Manifests (4)
  Fixtures/FailingTestsPackage/Package.swift
  Fixtures/SamplePackage/Package.swift
  Fixtures/ZeroTestsPackage/Package.swift
  Package.swift

Production sources (28)
  Fixtures/FailingTestsPackage/Sources/FailingTestsPackage/Defective.swift
  Fixtures/SamplePackage/Sources/SamplePackage/Arithmetic.swift
  Fixtures/ZeroTestsPackage/Sources/ZeroTestsPackage/Empty.swift
  Sources/ApexCLI/ApexMain.swift
  … 24 more

Test sources (15)
  Fixtures/FailingTestsPackage/Tests/FailingTestsPackageTests/DefectiveSwiftTestingTests.swift
  Fixtures/FailingTestsPackage/Tests/FailingTestsPackageTests/DefectiveTests.swift
  Fixtures/SamplePackage/Tests/SamplePackageTests/SwiftTestingCases.swift
  Fixtures/SamplePackage/Tests/SamplePackageTests/XCTestCases.swift
  … 11 more

Excluded directories (4)
  .apex
  .build
  .git
  Fixtures/SyntaxFixtures

Notes
  - Source classification is inferred from directory layout and file names; it is not read from any build system.
  - Declared package targets require executing Package.swift and are reported by the 'swiftpm.manifest' verification check, not by inspect.
```

Classification is **inferred** from layout and file names, and every entry says
so. A file called `FooTests.swift` is not proof of a registered test. Declared
package targets are missing on purpose: reading them means evaluating
`Package.swift`, which runs project code, so it is the separate
`swiftpm.manifest` check.

### `apex verify` — APEX verifying itself

```text
$ apex verify --checks all --allow-manifest
Running 5 checks: swift.syntax, swiftpm.manifest, swiftpm.build, swiftpm.test, apple.sdk

APEX 0.1.0 — verification report
Project:  APEX (<project>)
Host:     Linux x86_64
Run:      C73931CE-94FF-43C1-911F-A83F2BD33BAA at 2026-12-05T08:52:18Z
Revision: aae93dbea6b083626a08b6ba6ada0a33510f3541
Status:   PASSED

Project inventory
  kinds:              swift_package
  production sources: 28
  test sources:       15  (files, not tests)
  unclassified:       0
  manifests:          4

Environment capabilities
  unsupported_on_platform  apple.sdk
  unsupported_on_platform  cocoapods
  missing                  docker
  missing                  docker.image
  available                git — git version 2.43.0
  available                swift — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftc — Swift version 6.1.3 (swift-6.1.3-RELEASE)
  available                swiftpm — Swift Package Manager - Swift 6.1.3
  unsupported_on_platform  xcode
  unsupported_on_platform  xcodebuild

Checks
  PASS  swift.syntax — Swift syntax parse
      All 43 discovered Swift files parsed with Swift version 6.1.3 (swift-6.1.3-RELEASE).
      files: 43 discovered, 43 attempted, 43 passed, 0 failed, 0 skipped

  PASS  swiftpm.manifest — Swift package manifest evaluation
      Manifest declares 5 targets (ApexCLI, ApexCore, ApexDiscovery, ApexReporting, ApexVerification) and 1 test target (ApexTests).

  NOT RUN  swiftpm.build — Swift package build
      Building runs project-controlled code (manifest, plugins, build tools) and was not authorized.

  NOT RUN  swiftpm.test — Swift package tests
      Running tests executes project-controlled code and was not authorized.
      tests: unknown executed, unknown failed
             15 test source files discovered (files, not tests)

  UNSUPPORTED  apple.sdk — Apple SDK verification availability
      Apple SDK verification is not available on Linux; it requires macOS with Xcode.

Recommendations
  - Run 'apex verify --checks swiftpm.build --allow-build' to find out whether the package compiles.
  - Run 'apex verify --checks swiftpm.test --allow-test' to execute the suite; no test evidence exists yet.
  - Apple-platform targets are unverified here. Re-run APEX on macOS with Xcode to cover them.

10 recorded limitations are hidden; run with --verbose or read the JSON report.

$ echo $?
0
```

Exit 0, with two checks reading `NOT RUN`. Nothing failed, and nothing was
claimed about building or testing, because neither was authorized. The
recommendations name the flags that would authorize them.

### `apex report --format json`

Reports come from persisted evidence, so `report` can never invent a result.
The schema is documented in
[Documentation/engineering/evidence-schema.md](Documentation/engineering/evidence-schema.md).

```sh
# Which checks ran, and what did each conclude?
apex report --format json | jq '.evidence.checks | map({checkID, outcome})'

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

`apex init` writes `.apex/config.json`. Commit it; `.apex/evidence/` and
`.apex/scratch/` belong in `.gitignore`.

```jsonc
{
  "schemaVersion": 1,
  "project": { "name": "MyPackage" },
  "discovery": {
    "sourceRoots": [],                       // empty: the whole root
    "excludedDirectories": [".build", ".git", "Pods", "node_modules"],
    "followSymlinks": false,                 // links outside the root are always refused
    "maximumFileCount": 50000                // a mistargeted root cannot walk a disk
  },
  "verification": {
    "allowBuildExecution": false,            // all three default to false
    "allowTestExecution": false,
    "allowManifestExecution": false,
    "checks": ["swift.syntax"],
    "timeoutSeconds": 600,
    "maximumParallelProcesses": 2,
    "dockerImage": null                      // probed by doctor; never pulled
  },
  "reporting": {
    "evidenceDirectory": ".apex/evidence",
    "portablePaths": true                    // <project> and <home> placeholders
  }
}
```

An unsupported `schemaVersion` fails with the version named, rather than a
confusing decoding error.

## Verification limitations

Stated plainly, because a toolkit about honest reporting cannot be vague here.

**Implemented and executed** on Linux with Swift 6.1.3:

- Compiler-frontend syntax parsing, SwiftPM manifest evaluation, build and test.
- Zero-test, unparseable-output and interrupted-run detection.
- Capability detection, discovery, evidence persistence, all three report
  formats.
- 152 automated tests, including real compiler and SwiftPM runs against the
  sample packages in `Fixtures/`.

**Implemented, not executed:** the macOS capability probes (`xcodebuild`,
`xcrun`, `xcode-select`, CocoaPods). They compile and have never run on macOS.
macOS support is therefore **not claimed**. The CI workflow in
`.github/workflows/ci.yml` is prepared and has **not** been dispatched; YAML
that parses is not a passing build.

**Not implemented:** Apple-platform builds, simulator or device test execution,
binary inspection, physical-device certification, type-checking as a level
distinct from parsing, coverage, and Xcode project or workspace *reading* (their
presence is detected; their targets and build settings are not read).

**Boundaries by design:**

- Parsing is not compilation. A source importing UIKit parses on Linux and
  cannot be type-checked there.
- A passing build on Linux says nothing about Apple-platform targets.
- Test counts are parsed from runner text for the XCTest and Swift Testing
  versions in the toolchain in use. A future format APEX does not recognise
  yields `inconclusive`, never a pass.
- The subprocess runner is **not a sandbox**. Verify untrusted projects in a
  container or VM you are willing to lose.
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
| [Verification model](Documentation/engineering/verification-model.md) | The assurance ladder, the seven outcomes, test counting, zero-test detection |
| [Evidence schema](Documentation/engineering/evidence-schema.md) | File layout, versioning and compatibility, every field |
| [Threat model](Documentation/engineering/threat-model.md) | Threats, mitigations, and what is explicitly not a boundary |
| [Architecture](Documentation/architecture/overview.md) | Module graph, data flow, the process-execution seam |
| [Planned modules](Documentation/architecture/modules.md) | The ten engineering modules and their evidence boundaries |
| [Decisions](Documentation/decisions/) | Seven ADRs, including why there are no dependencies and no score |
| [Building](Documentation/development/building.md) | Native and container workflows, the test suite, negative controls |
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
and no trademark rights are claimed. APEX is not affiliated with Apple Inc.
