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

## These are capabilities, not Apple modules

The names below were coined while APEX verified Swift only, and several of the
specifications that follow still read as Apple-specific. They are not. Each one
names a **capability** that has an instantiation per ecosystem, and the names
are kept because they are referenced elsewhere, not because the capability is
Apple's.

| Capability | Swift / Apple | Kotlin / JVM / Android |
| --- | --- | --- |
| 1 Native | Xcode, `xcodebuild`, SDK matrix, simulators | Android SDK, `assemble<Variant>`, compile SDK and `minSdk` matrix, emulators |
| 2 Velocity | incremental SwiftPM and Xcode build timing | Gradle build scans, configuration-cache and build-cache hit rates, task timing |
| 3 Media | asset catalogs, image and video pipeline | drawable and `mipmap` density sets, Compose resources, `res/raw` |
| 4 Touch | gesture and haptic surfaces in UIKit and SwiftUI | touch targets and accessibility in Views and Compose |
| 5 Efficiency | binary size, launch time, memory on device | APK and AAB size, method and dex counts, baseline profiles, startup |
| 6 Ecosystem | SwiftPM and CocoaPods dependency health | Gradle and Maven dependency health, version catalogs, resolution conflicts |
| 7 Intelligence | Core ML and on-device model integration | TensorFlow Lite, ML Kit, on-device model integration |
| 8 Sentinel | regression comparison. **Partly shipped as `apex diff`** | the same command: it is language-independent and compares by component |
| 9 Verification | the check and evidence core. **Shipped** | the same core: one adapter each, no Swift rules in it |
| 10 Certification | install, launch and smoke on a real iPhone | install, launch and smoke on a real Android device |

Two constraints follow, and they are already enforced:

- **The universal core contains no hardcoded Apple rules.** `ApexCore` names
  `apple` only as one case of `TargetPlatform`. Every Apple-specific decision
  lives in `ApexSwift`, and every Gradle-specific decision in `ApexKotlin`.
  Where a capability needs platform knowledge it belongs in that platform's
  adapter, not in the core.
- **No module is implemented ahead of its checks.** This document is a
  specification; `Sources/` gains a target when it has working checks
  ([ADR 0008](../decisions/0008-static-adapter-registry.md)).

Rust, Go and TypeScript adapters are explicitly **not** in this plan. The
adapter contract has two implementations; it is not yet proven enough to build
a third against.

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

**Shipped, in part, as `apex diff`.** The useful core of what was specified as
`sentinel.diff`, `sentinel.regression` and `sentinel.assurance.drift` is one
command in `ApexReporting`, deliberately language-independent: it compares
`CheckEvidence` by check id and component id and knows nothing about Swift or
Kotlin. See [verification-model.md](../engineering/verification-model.md#comparing-two-runs).

**Still planned.** `sentinel.baseline.verify`: a committed baseline a run is
checked against, so a regression fails CI without a second record to hand.
Trend reporting across more than two runs.

**Required tools.** Stored run records only.

**Applies to.** Any project with at least two runs.

**Evidence boundary.** Compares evidence, and inherits every limitation of the
evidence compared. A check whose own version changed is reported
`incomparable` rather than compared, two different projects are never compared,
and a changed toolchain is reported as a scope change rather than a difference
in the project. The drift case is the one it exists for: a check quietly
becoming `not_executed` is the failure mode APEX exists to catch, and it looks
like an improvement in any tool that counts only failures. `apex diff` calls it
a regression and exits 1.

---

## 9. APEX Verification

**Purpose.** The check and evidence core. **Shipped**, as `ApexVerification`,
the adapter contract and registry, and the evidence schema in `ApexCore`.

**Present checks.** Swift: `swift.syntax`, `swift.typecheck`,
`swiftpm.manifest`, `swiftpm.build`, `swiftpm.test`, `apple.sdk`. Kotlin:
`kotlin.gradle.wrapper`, `kotlin.compile`, `kotlin.gradle.compile`,
`kotlin.gradle.test`. The list `apex --help verify` prints is generated from
the adapters the binary ships, so it cannot drift from this one.

**Planned additions.** Coverage ingestion; `--fail-on <outcome>` so CI can
decide whether `inconclusive` blocks; a `kotlin.typecheck` distinct from
compilation if `kotlinc` ever offers a parse-only mode worth relying on.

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
[assurance ladder](../engineering/verification-model.md#the-ladder) for Swift,
and for Kotlin only where a JVM and Gradle are installed, and no
further. Rather than pretending otherwise, APEX records `unsupported` with the
exact blocker. The planned handoff format makes that machine-readable: a Linux
run states what it verified and what it could not, a macOS run completes the
SDK levels, and a device run completes certification — each contributing
evidence under the same schema, with no step able to silently claim another's
assurance.
