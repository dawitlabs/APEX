# Engineering modules — planned architecture

APEX 0.1 ships the foundation: execution, discovery, checks, evidence and
reporting. This document specifies the modules intended to build on it.

**None of these are implemented.** They are not empty targets in the package
either: a module appears in `Sources/` when it has working checks. Each one
reuses the existing `ProcessRunning` seam and returns ordinary `CheckEvidence`,
so none of them needs a plugin system, and none will get one before there is a
demonstrated need (see [ADR 0004](../decisions/0004-no-plugin-system.md)).

Every module below is specified with the same five things: purpose, intended
checks, required tools, applicable project types, and the evidence boundary —
what its evidence will *not* establish, so the limitation is designed in rather
than discovered later.

---

## 1. APEX Native

**Purpose.** Verify a project against real Apple SDKs, which is the gap a Linux
host cannot close.

**Intended checks.** `native.xcodebuild.build` per scheme and destination;
`native.typecheck` with the real SDK; `native.sdk.matrix` across deployment
targets; `native.spm.applePlatforms` for package targets that only build on
Apple platforms.

**Required tools.** macOS, Xcode, `xcodebuild`, `xcrun`, simulators.

**Applies to.** Xcode projects and workspaces; Swift packages with Apple
platform targets.

**Evidence boundary.** A successful SDK build does not establish runtime
correctness, that the app launches, or behaviour on a physical device. Results
are specific to one Xcode version and one SDK, both of which are recorded in
the toolchain identity.

---

## 2. APEX Velocity

**Purpose.** Measure build and test performance, so a regression is a
measurement rather than an impression.

**Intended checks.** `velocity.build.clean` and `velocity.build.incremental`
wall-clock and CPU time; `velocity.target.breakdown` from compiler timing
output; `velocity.test.duration` per suite; `velocity.regression` against a
stored baseline.

**Required tools.** Swift toolchain; `-stats-output-dir` and
`-driver-time-compilation`; `xcodebuild -showBuildTimingSummary` on macOS.

**Applies to.** Any buildable project.

**Evidence boundary.** A timing taken on a shared, thermally throttled or
virtualised machine is not comparable with one taken elsewhere. Every
measurement will record host load and whether the machine was dedicated, and a
single run will never be reported as a trend. Measurements will not be
extrapolated to CI hardware.

---

## 3. APEX Media

**Purpose.** Verify asset and media pipelines, a common source of shipped
defects that compile cleanly.

**Intended checks.** `media.assets.catalog` for missing or mis-scaled image
sets; `media.assets.unused`; `media.localization.coverage` for missing strings
per locale; `media.audio.format` and `media.video.format` for container and
codec expectations.

**Required tools.** Asset catalogue reading; `actool` on macOS; `ffprobe` where
configured, which will be optional and reported as unsupported when absent.

**Applies to.** Apple application projects with asset catalogues and
localizations.

**Evidence boundary.** Establishes that assets exist and have the declared
form. Says nothing about whether they are correct, legible, accessible or
licensed, and nothing about runtime rendering.

---

## 4. APEX Touch

**Purpose.** Verify interaction and accessibility surfaces that are visible in
source and in built artifacts.

**Intended checks.** `touch.accessibility.labels` for interactive elements
without an accessibility label; `touch.target.size` against platform minimums
where geometry is statically determinable; `touch.dynamicType` for fixed font
sizes; `touch.contrast` for statically declared colour pairs.

**Required tools.** Source analysis, which is the first check in APEX likely to
require a syntax tree (see [ADR 0003](../decisions/0003-compiler-first-analysis.md));
`xcodebuild` plus simulator accessibility audits on macOS.

**Applies to.** SwiftUI and UIKit application targets.

**Evidence boundary.** Static analysis of accessibility finds absences, not
usability. A pass will never mean "accessible"; it will mean "the specific
absences this check looks for were not found". Accessibility cannot be
certified without assistive-technology testing by people, and APEX will say so
in every result.

---

## 5. APEX Efficiency

**Purpose.** Produce evidence about size, memory and energy instead of
anecdote.

**Intended checks.** `efficiency.binary.size` with a per-section and
per-framework breakdown; `efficiency.binary.growth` against a baseline;
`efficiency.memory.footprint` from instrumented runs;
`efficiency.energy.profile` from device measurements.

**Required tools.** `size`, `nm`, `otool` or `llvm-objdump`; Instruments and a
physical device for memory and energy.

**Applies to.** Any project producing a binary; device checks need Apple
hardware.

**Evidence boundary.** Binary size is exact and reproducible. Memory and energy
are workload-dependent: they will be reported as measurements of a stated
scenario on stated hardware, never as a property of the application. Simulator
energy numbers will be refused rather than reported.

---

## 6. APEX Ecosystem

**Purpose.** Report facts about dependencies, including the supply-chain facts
that are checkable without a vulnerability database.

**Intended checks.** `ecosystem.dependencies.graph` resolved versions and depth;
`ecosystem.dependencies.pinning` for unpinned or branch-tracked dependencies;
`ecosystem.dependencies.drift` between `Package.swift` and `Package.resolved`;
`ecosystem.licenses.inventory` for declared licences.

**Required tools.** SwiftPM manifest evaluation, which is already authorized
separately; optional offline advisory data, never fetched automatically.

**Applies to.** Swift packages, CocoaPods and Carthage projects.

**Evidence boundary.** Reports what the manifests and lockfiles declare. A
licence inventory is not a licence-compliance audit. Without an advisory
database no statement is made about vulnerabilities, and any such check will
record the database's snapshot date, because an advisory check against stale
data is worse than none.

---

## 7. APEX Intelligence

**Purpose.** Make APEX's evidence consumable by engineering agents without
APEX ever depending on a model. APEX stays AI-independent
([ADR 0005](../decisions/0005-ai-independence.md)).

**Intended checks.** Not a check module. It provides: a documented JSON
contract; `apex context` producing a compact, token-aware project and evidence
summary; verification handoff documents; and reusable agent skills.

**Required tools.** None beyond APEX itself. No API key, no network, no LLM
client, ever.

**Applies to.** Any project.

**Evidence boundary.** Supplies evidence; it does not interpret it and makes no
recommendations of its own beyond those derivable from recorded outcomes. An
agent's conclusions are the agent's, not APEX's evidence.

---

## 8. APEX Sentinel

**Purpose.** Detect regression and drift across runs, which is what turns
single-run evidence into a signal over time.

**Intended checks.** `sentinel.diff` between two run records;
`sentinel.regression` for a check that previously passed and now does not;
`sentinel.assurance.drift` for coverage that silently became `skipped` or
`not_executed`; `sentinel.baseline.verify`.

**Required tools.** Stored run records only.

**Applies to.** Any project with at least two runs.

**Evidence boundary.** Compares evidence, and inherits every limitation of the
evidence compared. Two runs on different toolchains or hosts are not
comparable, and Sentinel will refuse the comparison rather than report a
difference it cannot attribute. The drift check matters most: a check quietly
becoming `not_executed` is the failure mode APEX exists to catch, and it looks
like an improvement in any tool that counts only failures.

---

## 9. APEX Verification

**Purpose.** The check and evidence core. **Shipped in 0.1**, as
`ApexVerification` and the evidence schema in `ApexCore`.

**Present checks.** `swift.syntax`, `swiftpm.manifest`, `swiftpm.build`,
`swiftpm.test`, `apple.sdk`.

**Planned additions.** `swift.typecheck` as a level distinct from parsing;
coverage ingestion; `--fail-on <outcome>` so CI can decide whether
`inconclusive` blocks.

**Evidence boundary.** Documented per check in
[verification-model.md](../engineering/verification-model.md).

---

## 10. APEX Certification

**Purpose.** Carry verification onto physical hardware, and be explicit that
nothing before it can substitute.

**Intended checks.** `certification.device.install`;
`certification.device.launch`; `certification.device.smoke` for a declared
scenario; `certification.signing` for provisioning and entitlement consistency;
`certification.handoff` to produce and verify the document a device run
completes.

**Required tools.** macOS, Xcode, `devicectl` or equivalent, a provisioning
profile, and a real device.

**Applies to.** Shippable Apple applications.

**Evidence boundary.** Establishes that one build, signed one way, installed and
ran a stated scenario on one device, one OS version and one hardware
generation. It is not a claim about other devices or OS versions, not a
functional test suite, and not App Store review. Certification evidence will
always name the device, the OS build and the scenario, and will expire: a
certification against an OS version no longer in use is a historical record,
not current assurance.

---

## The handoff, which is the point

A Linux host can reach level 4 of the
[assurance ladder](../engineering/verification-model.md#the-ladder) and no
further. Rather than pretending otherwise, APEX records `unsupported` with the
exact blocker. The planned handoff format makes that machine-readable: a Linux
run states what it verified and what it could not, a macOS run completes the
SDK levels, and a device run completes certification — each contributing
evidence under the same schema, with no step able to silently claim another's
assurance.
