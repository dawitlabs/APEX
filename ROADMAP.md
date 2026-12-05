# Roadmap

APEX is built one verifiable layer at a time. Nothing is listed as shipped until
it has been executed and has a test behind it.

Dates are deliberately absent. Order is not a schedule.

## Shipped — 0.1.0 Foundation

- CLI: `init`, `doctor`, `inspect`, `verify`, `report`, with a documented
  exit-code contract.
- Configuration schema v1, validated, idempotent, version-checked.
- Environment capability detection, including honest reporting of what Linux
  cannot do.
- Read-only project discovery with exclusion, symlink and loop safety.
- Verification: compiler-frontend syntax parsing, SwiftPM manifest evaluation,
  build and test, Apple SDK availability.
- Execution authorization for everything that runs project-controlled code.
- Evidence schema v1 with seven outcomes, and zero-test detection.
- Reporting as terminal text, JSON and Markdown from persisted evidence.

## Next — 0.2 Verification depth

The goal is to make the gap between "parses" and "compiles" disappear on
non-Apple hosts, and to make evidence comparable between runs.

- `swift.typecheck`: a real type-check check, separate from parsing, with its
  per-target module context.
- Xcode project and workspace reading: targets, schemes and build settings,
  without executing anything.
- Evidence comparison: diff two run records and report what changed, so a
  regression is visible rather than inferred.
- Coverage ingestion from `swift test --enable-code-coverage`, reported as
  measured line coverage with its limitations, never as a quality score.
- `apex verify --fail-on <outcome>` so CI can decide whether an inconclusive
  result should block.

## Then — 0.3 Apple platforms

Requires macOS, and will not be claimed to work until it has been executed
there.

- `xcodebuild` verification for schemes and destinations.
- Simulator test execution with real test counts.
- Apple SDK availability per platform and per deployment target.
- Binary inspection: architectures, linked frameworks, entitlements presence.
- A macOS and device verification handoff format, so a Linux run can state
  exactly what still needs an Apple machine and a device run can complete it.

## Later — engineering modules

The ten planned modules, their intended checks and their evidence boundaries
are specified in
[Documentation/architecture/modules.md](Documentation/architecture/modules.md).
They reuse the existing evidence and execution architecture; none of them is a
plugin system.

Summary of intent:

| Module | Concern |
| --- | --- |
| APEX Native | Apple platform build and SDK correctness |
| APEX Velocity | Build and test performance, measured |
| APEX Media | Asset and media pipeline correctness |
| APEX Touch | Interaction, input and accessibility surfaces |
| APEX Efficiency | Binary size, memory and energy evidence |
| APEX Ecosystem | Dependency health and supply-chain facts |
| APEX Intelligence | Structured evidence for engineering agents |
| APEX Sentinel | Regression and drift detection across runs |
| APEX Verification | The check and evidence core, already present |
| APEX Certification | Physical-device certification handoff |

## Explicitly not planned

- An overall engineering score, grade or health percentage.
- A built-in LLM client, or any feature that requires an API key.
- A dynamic plugin system, before a real need for one exists.
- Telemetry, analytics or any network call APEX makes on its own.
- Modifying the projects APEX inspects.
- Claiming to be a security scanner or an application-security certifier.

## Distribution

Deferred until the owner approves publication. No Homebrew formula, package
registry entry or binary release exists, and none will be created before then.
Installation is from source; see the README.
