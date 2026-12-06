# Changelog

All notable changes to APEX are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and APEX uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

While APEX is below 1.0, the CLI surface, the configuration schema and the
evidence schema may change between minor versions. Each schema carries its own
version number and refuses input it does not understand.

## [Unreleased]

Four rounds of work, all unreleased: the universal foundation that made APEX
more than a Swift tool, APEX Sentinel, the policy engine built on it, APEX
Velocity and Efficiency, the measurement engine beside both, and APEX
Experience, which reads interaction evidence APEX did not record.

### Added — APEX Experience

Interaction, media and accessibility verification. A fourth kind of evidence,
and the first APEX does not produce itself: `apex verify` runs a project's
tools, `apex audit` reads its files, `apex benchmark` measures a command APEX
starts, and `apex experience` reads a trace somebody else's instrumentation
wrote.

- One new target, `ApexExperience`, not eight. Touch, motion, gesture,
  rendering, image, media, audio and accessibility concerns share one evidence
  model and one lifecycle, because a gesture that commits after cancellation, a
  decode that finishes after its request is superseded and a playback session
  started by a stale readiness callback are the same defect in three costumes.
  It depends on neither `ApexVerification` nor `ApexBenchmark`, so a trace is
  imported, bounded, validated, measured and judged by code that cannot spawn a
  process ([ADR 0016](Documentation/decisions/0016-interaction-evidence-module.md)).
- A versioned interaction trace format, schema 1, additive. Event identity,
  declared clocks with kinds, interaction, operation and resource identity,
  generation counters, lifecycle phases, visibility, environment and producer
  provenance.
- Twenty-four invariants, every one opt-in. Seven lifecycle, four ownership,
  three haptic, two motion, three image, three playback and two evidence
  invariants. A project that declares nothing gets no verdicts.
- Five outcomes that are not a pass, all exiting non-zero: `violations`,
  `inconclusive`, `not_applicable`, `no_invariant_declared` and
  `evidence_defective`. The dangerous failure is a green gate that is green
  because nothing was checked, and `experience.evidence-incomplete` is the rule
  that reports it.
- Eighteen derived metrics, all labelled `trace_derived` / `interaction_trace`,
  so `PerformanceComparator` refuses to compare one with a host-process
  measurement. Both values are new in `ApexPerformance` for exactly that
  reason.
- Accessibility evaluation with WCAG 2.2's own arithmetic: relative luminance,
  contrast ratio, source-over compositing for a translucent foreground, and
  refusal rather than a guess for a translucent background. Four touch-target
  standards in four units, with no conversion between them, and native
  workflows reported as **unexecuted** rather than passed.
- Owner identifiers printed only as a scope-bound hash token, plus `--redact`,
  which strips them before verification and says in every format that every
  ownership invariant is therefore inconclusive.
- `apex experience contracts | validate | inspect | measure | accessibility |
  synthesize`. No `compare` and no `gate`: `measure` writes an ordinary
  `BenchmarkRun` with source `imported_external`, so `apex benchmark
  compare|gate|accept` work on trace-derived numbers unchanged.
- Two Sentinel rules, thirteen becoming fifteen rather than forty. Both require
  configuration, and both report `not_applicable` on APEX's own repository,
  which has no interactions.
- `PerformanceBudget.machineSpecific` and `apex benchmark gate --shared-only`,
  which separates a threshold that is a fact about one machine from one that is
  a fact about the program. All 26 of this repository's own budgets are
  machine-specific, so `--shared-only` here refuses rather than passing
  vacuously.
- `scripts/generate-architecture-policy.sh`, which derives the layer graph —
  now eleven layers and 73 forbidden edges — from `swift package dump-package`
  instead of a hand-written list, with a `--check` gate.
- Eight more mutation controls, 22 in total: a cancelled interaction
  committing, a superseded generation overwriting, a duplicate terminal event
  accepted, an exclusive overlap ignored, an incomplete trace marked
  successful, a missing metric treated as zero, buffering intervals
  double-counted, and an owner identifier leaking through a report. Two of
  them did not fire first time and found a real gap in each guard.

### Added — APEX Velocity and Efficiency

Performance measurement, resource accounting and regression prevention. A third
kind of evidence: `apex verify` runs a project's tools, `apex audit` reads its
files, `apex benchmark` measures a command APEX starts itself.

- Two new targets. `ApexPerformance` holds the domain — metrics, statistics,
  benchmark definitions and evidence, comparison, budgets, the evidence store,
  external import — and executes nothing. `ApexBenchmark` is the only module
  that spawns and reaps. The split exists so that `ApexReporting` can render
  benchmark evidence without linking anything that can run a process
  ([ADR 0014](Documentation/decisions/0014-performance-module-split.md)).
- Real host-process measurement: `posix_spawn` into a fresh process group, a
  blocking `wait4`, and `CLOCK_MONOTONIC` either side of it. Twelve metrics
  from the kernel's own `rusage` for the process that was just reaped, rather
  than a difference of cumulative counters, which for `ru_maxrss` would not be a
  difference of anything.
- Eight measurement provenance states, so `unsupported`, `unavailable`,
  `not_requested`, `invalid` and `withheld` are each distinguishable from a
  value. An absent metric is never stored as zero.
- Eight measurement scopes, so a figure for one process, a process tree, a
  tree's largest peak, a container, a host, a mobile app or a whole device
  cannot be compared as though they were the same quantity.
- Deterministic statistics: mean, median, extremes, Bessel-corrected sample
  standard deviation, median absolute deviation, R-7 percentiles, coefficient of
  variation, and a noise floor of 1.4826 × MAD. Tail percentiles from too few
  samples carry an explicit limitation. No claim of statistical significance is
  made anywhere.
- `.apex/benchmarks.json`: benchmark definitions with twenty declared fields, a
  workload-identity digest over everything that changes what runs, and suite
  limits on iterations, timeout, total run time and captured output. No shell,
  no absolute executable path, no path escaping the project root, no
  credential-shaped environment variable.
- Explicit authorization. A benchmark definition is executable intent and does
  not authorize itself: without `--allow-benchmark-execution` every selected
  benchmark is recorded as `not_executed` with the missing flag named, and
  nothing runs.
- Comparison with six outcomes — improvement, regression, within tolerance,
  inconclusive, incomparable, missing evidence — where a difference must clear
  both the declared tolerance and the measured spread, a zero baseline gives an
  absolute difference and no relative one, and a benchmark the baseline measured
  that did not run here is reported as lost coverage and gates.
- Budgets with five outcomes and no `not_applicable`, because a budget that
  could not be evaluated established nothing. A missing required metric is
  **not satisfied**; an environment mismatch is not a pass.
- An explicit baseline. `apex benchmark accept` is the only thing that writes
  `.apex/performance/baseline.json`, and overwriting one needs `--force`.
- `apex benchmark import`, which records another tool's measurements with
  provenance `imported`, the tool named and an artifact digest, refuses a
  document that names no tool, refuses non-finite numbers, bounds the document's
  size and contents, performs no network lookup, and executes nothing it reads.
- `apex benchmark` with seven subcommands — `list`, `run`, `inspect`, `import`,
  `compare`, `gate`, `accept` — rendering to terminal text, Markdown and JSON.
- Documentation/performance/: the metric catalogue, the methodology, the
  configuration and its trust boundary, comparison and budgets, the Linux
  measurement mechanics, build-performance boundaries, and the Apple and
  Android integrations, which are designed and have never executed here
  ([ADR 0015](Documentation/decisions/0015-host-process-measurement-boundary.md)).

### Changed — APEX Velocity and Efficiency

- `apex audit` on this repository went from about 690 ms to about 355 ms,
  measured with the same binary on the same tree. Each rule was timed alone
  first: the two architecture rules each cost about 300 ms of rule work above a
  110 ms discovery floor and were each resolving every import in every declared
  layer, so the tree was lexed twice per audit. The layer graph is now built
  once per audit, held by a `RuleAnalysisCache` on `RuleContext`. No rule's
  analysis changed, and a test asserts both rules report identical
  fingerprints, messages and lines with the cache shared and with a cache per
  rule. The derivation and the confounds are recorded in
  [measurements.md](Documentation/performance/measurements.md).
- A hand-written `.apex/config.json` may now name only its schema version and
  its project. The synthesized decoder required `discovery`, `verification` and
  `reporting` to be spelled out even though all three have defaults APEX itself
  applies; a custom decoder supplies them. Every configuration that decoded
  before decodes to the same value. `schemaVersion` and `project` stay
  required: a version cannot be defaulted safely in a versioned format, and
  APEX does not name a project for its owner.
- The declared architecture in `.apex/config.json` grew from 8 layers and 33
  forbidden edges to 10 and 59, covering the two new targets.
- A count below one is rendered with two decimals, so a noise floor of 0.55
  page faults no longer prints as "1" beside a difference of 1.

### Added — APEX Sentinel

A second engine beside verification. Verification runs a project's tools and
reports what they did; Sentinel reads a project's files and reports what its
policy forbids. It executes nothing: a rule is handed an inventory and a
bounded file reader, and the context type it receives has no process runner and
no way to obtain one
([ADR 0012](Documentation/decisions/0012-sentinel-rule-engine.md)).

- **Thirteen rules** over architecture, security, supply chain and
  configuration, chosen for evidence quality rather than count. Two further
  candidates were dropped rather than shipped weak, and the concurrency,
  force-unwrap and sensitive-logging rules are explicitly deferred with reasons
  ([ADR 0013](Documentation/decisions/0013-lexical-source-analysis-boundary.md)).
  `apex rules list` is generated from the registry, so the catalogue cannot
  drift from what runs.
- **Eight rule outcomes**, of which only `passed` establishes that a defect is
  absent. `skipped`, `inconclusive`, `not_executed`, `unsupported`,
  `not_applicable` and `infrastructure_error` are each reported as themselves,
  and a rule named in `sentinel.mandatoryRules` must reach `passed` or
  `findings` or the gate fails — `not_applicable` included, since declaring a
  rule mandatory asserts it applies to this project.
- **Severity separated from evidence quality.** A finding says how much it
  would matter and, independently, how it was established: `structured`,
  `lexical`, `derived` or `declared`. Nothing is `proven`, and there are no
  invented confidence scores. Every rule states what its findings do not
  establish, and those limitations travel into every output format.
- **Baselines.** `apex baseline create` accepts the findings a project has
  today so a policy can be adopted without fixing everything first. Accepted
  findings remain in every report, marked, with their reason. `apex audit`
  reads the baseline and never writes it; a baseline is refused from an
  incomplete audit; criticals accepted into one are listed back; and a baseline
  from a different project, policy or rule version does not apply, with the
  incompatibility named rather than silently ignored.
- **Suppressions** with a mandatory reason, an optional expiry, and three
  safeguards: an expired suppression becomes a finding of its own, an
  unparseable expiry is treated as expired rather than absent, and a critical
  finding is never suppressed by a path-scoped suppression.
- **Four renderings.** Terminal, JSON, Markdown and SARIF 2.1.0. The SARIF is
  written to the specification and is **not** claimed to be schema-validated,
  because validating it needs the schema document and APEX makes no network
  calls; the output says so in its own properties.
- **`apex audit`, `apex rules list|explain`, `apex baseline create|inspect`**,
  beside the six commands that already existed. The 0/1/2/3 exit contract is
  unchanged, and an audit that could not complete its mandatory analysis is
  never 0.
- **APEX audits itself** under its own policy. `.apex/config.json` declares the
  eight-layer module graph and the 33 forbidden edges that are the complement
  of each target's dependency list in `Package.swift`, both architecture rules
  are mandatory, and the audit passes at exit 0 with no rule weakened to get
  there.
- **`scripts/mutation-tests.sh`**, which proves six specific bypasses are
  caught by breaking each guard and watching a test go red: a rule that stops
  executing, an unrun rule claiming absence, a baseline that accepts
  everything, an expired suppression that never expires, an unenforced
  boundary, and a secret reaching the report.

### Changed

- Configuration schema 3 and inventory schema 3, both additive: every schema-1
  and schema-2 file still decodes, and the new fields are optional with
  documented defaults ([ADR 0009](Documentation/decisions/0009-additive-schema-versioning.md)).
  Discovery now records property lists, entitlements and Android network
  security configuration in its single existing walk, so no rule has to go
  looking for them and no file is visited twice.

### Fixed

- `sentinel.enabledRules: []` ran no rules at all and reported a clean audit.
  Present and empty read as an allow-list naming nothing; it is now refused,
  with a message saying to omit the key.
- A URL's host carried its port, so `127.0.0.1:8081` matched neither the
  loopback set nor an operator's `allowedInsecureHosts` entry, and
  `supply.insecure-repository` reported loopback hosts while its own limitation
  text said it does not.
- A **mandatory** rule reporting `not_applicable` satisfied the gate, because
  `not_applicable` is not an incomplete outcome. A project whose declared
  layers were deleted therefore audited at exit 0 with no findings, which is
  indistinguishable from a clean project. A mandatory rule now has to pass or
  report findings. Found by running the new CI step rather than by reading it.
- In a directory holding both `Package.swift` and `build.gradle.kts`, the
  swiftpm and gradle components are rooted at the same path and both claimed
  the same build script, so one plaintext endpoint was reported twice with two
  fingerprints. Build scripts are now owned by their build system.

### Added — the universal foundation

APEX stopped being a Swift-only tool. Swift verification behaves as it did in
0.1.0, and the evidence schema still reads every file 0.1.0 wrote.

- **A language-independent core.** `Ecosystem`, `SourceLanguage`,
  `BuildSystem`, `TargetPlatform`, `ProjectComponent`, `RequiredCapability` and
  `ToolchainIdentity` in `ApexCore`, with language, ecosystem, build system and
  target platform kept as four separate facts rather than one conflated enum.
  Every one of them allows `unknown`.
- **A static adapter registry** and the `EcosystemAdapter` contract, with two
  implementations, `ApexSwift` and `ApexKotlin`, composed in one line in the
  CLI. No plugin loader, no dependency injection, no reflection
  ([ADR 0008](Documentation/decisions/0008-static-adapter-registry.md)).
- **Component discovery** for Swift packages, Xcode projects and workspaces,
  Gradle and Maven projects, Android application and library modules, and
  Kotlin Multiplatform source sets, in one read-only walk. Each source file is
  attributed to exactly one component by nearest declaring directory, so a
  repository holding an iOS app and an Android app counts every file once.
  Component ids are deterministic and stable across runs.
- **`swift.typecheck`**: type checking as a level distinct from parsing, over
  explicit directory-level compilation groups, with a built-in negative control
  that returns `infrastructure_error` rather than reporting a project clean if
  the compiler ever accepts `let count: Int = "not a number"`.
- **The Kotlin adapter**: `kotlin.gradle.wrapper` (reads the wrapper's declared
  distribution and checksum without running it), `kotlin.compile`,
  `kotlin.gradle.compile` and `kotlin.gradle.test`. APEX runs **no Gradle task
  that is not named in the configuration**: `compileKotlin` is not assumed to
  exist and there is no default task list. Running the project's own `gradlew`
  needs its own separate opt-in beyond `--allow-build`.
- **A bounded XML reader** for JUnit test reports: `<!DOCTYPE` is refused
  outright, only the five predefined entities resolve, and size, depth, element,
  attribute and text length are all capped. It makes no network call and reads
  nothing but the one file.
- **Test-report integrity**: a report older than the run that supposedly
  produced it is stale and contributes nothing; a suite appearing in both a
  per-suite file and a roll-up is counted once; skipped cases are not executed
  cases; Gradle's `BUILD SUCCESSFUL` is not proof that work happened, and a task
  reported `UP-TO-DATE`, `FROM-CACHE`, `NO-SOURCE` or `SKIPPED` did none.
- **`apex diff --baseline A --current B`**: evidence comparison that reports a
  check which passed in the baseline and did not run in the current record as a
  **regression**, because lost coverage is not an improvement. It refuses to
  compare two different projects or two different versions of a check.
- **Component selection**: `--component`, `--ecosystem` and `--all-components`
  on `verify` and `inspect`. With several components and no selection, APEX
  lists them and refuses rather than guessing which application you meant.
- **`apex doctor --require <ids>`** for CI, exiting 3 when a required capability
  is not available; capability states for the JVM, `kotlinc`, Gradle, the Gradle
  Wrapper, Kotlin/Native and the Android SDK; and an ecosystem summary naming
  the exact blocker for an ecosystem this host cannot verify.
- **Schema version 2**, entirely additive: every new field is optional with a
  documented default, version 1 files are still read, and an owner's
  configuration is never rewritten as a side effect of being read
  ([ADR 0009](Documentation/decisions/0009-additive-schema-versioning.md)).
  `Fixtures/SchemaVersion1/` holds byte-for-byte copies of what 0.1.0 wrote.
- Fixtures for a Kotlin-only project, an Android-like project, a KMP-like
  project, a Java-only Gradle module, a mixed Swift-and-Android repository,
  standalone Kotlin sources, and nine JUnit reports covering valid, failing,
  zero-test, all-skipped, duplicated, malformed, external-entity and
  entity-expansion cases.
- `scripts/generate-examples.sh`, which regenerates `Examples/` and the
  README's example blocks from the built binary.
- 272 automated tests, up from 152. Seven rules are mutation-tested: each was
  broken on purpose and each was caught.

### Changed

- **`apex init` chooses its checks from the ecosystems discovery observed.** It
  wrote `checks: ["swift.syntax"]` into every project, including a Kotlin-only
  one, a Java-only Gradle build and a directory holding nothing APEX
  recognises. Each adapter now declares the checks it is willing to have
  recorded by default, and a test asserts that none of them executes project
  code, so detecting an ecosystem never authorizes running a build. A Swift
  package is unchanged; a Kotlin-only project gets `kotlin.gradle.wrapper` and
  `kotlin.compile`; a mixed repository gets both sets, scoped per component by
  the adapters' own claims; a Java-only Gradle build and an unrecognised project
  get no check and are told so. `apex verify`'s no-configuration fallback
  resolves the same way. Repeated `init` is still idempotent and existing
  configurations are still read unchanged.
- **The documentation examples are reproducible.** Volatile fields in the files
  under `Examples/` are replaced with labelled placeholders, and
  `scripts/generate-examples.sh --check` regenerates them into a temporary
  directory and diffs the result, so a hand-edited capture fails CI. The raw
  evidence APEX stores is untouched.

- `ApexReporting` no longer depends on `ApexVerification`, so the module that
  renders evidence cannot run a process. This is now enforced by the module
  graph rather than by convention.
- The rendered status line carries its composition — `PASSED (1 passed, 6
  skipped, 1 unsupported, 2 not_executed; 9 established nothing)` — because the
  status word alone hid how little had run. `overallStatus` itself is unchanged.
- Verification scratch moved out of the inspected project to a per-run
  directory under the system temporary directory, created owner-only and removed
  when the run returns. APEX no longer writes `.apex/scratch/` into a project it
  is measuring.
- `apex --help verify` generates its check list from the adapters the binary
  ships, so it cannot drift from what `verify` runs.
- Every example in `Examples/` and in the README is regenerated from the binary,
  including two new ecosystems and two new commands.

### Fixed

- A Gradle component was detected from an `AndroidManifest.xml` or a
  `libs.versions.toml` alone, which invented components at `app/src/main` and
  `gradle/`, split a real module in two and dropped a source from the
  per-component totals. A Gradle component now requires a settings file or a
  build script.
- A settings-only Gradle build root inherited its child module's manifest and
  sources, so it was classified as an Android library and double-counted the
  child's files. Manifests and sources are now attributed to the nearest
  declaring directory.
- Two Xcode bundles in one directory, an `.xcodeproj` and an `.xcworkspace`,
  collided on a single component id, so one of them vanished from the
  inventory.
- `apex doctor` compared a configured image digest against the local image id
  only, so a correctly pinned registry digest always reported `incompatible`.
  It now compares both.
- `apex doctor` claimed that a registry digest equal to the local image id was
  therefore not a registry digest and must not be pinned. That inference was
  wrong: under the containerd image store `.Id` *is* the digest of the manifest
  or index that was pulled. The probe now reads `.Descriptor` and classifies
  the identity from its media type, distinguishing a multi-platform index
  digest, a platform manifest digest, a local config id and a mutable tag. With
  no descriptor to explain an equality it says the value cannot be established
  as pullable rather than calling it invalid, and a mismatch no longer claims a
  different image, because an index digest and its platform manifest digests
  differ for one image.
- `kotlin.compile` resolved `kotlinc` and `java` from `PATH` while the
  environment probe had already resolved them, the same defect that was fixed
  in `GradleRunner`. Its two "unsupported without a toolchain" tests passed
  because the container has none, not because the report said so, and on a host
  with a Kotlin toolchain they would have run it. The unsupported-without-a-JVM
  path also named its blocker only in the summary, leaving its evidence without
  a limitation saying what was missing.
- `apex doctor` loaded the configuration with `try?`, so a file it could not
  decode became `nil` and the command described an unconfigured project at exit
  0, silently dropping the configured image, its digest pin and the required
  capability list. It now names the file and the decoding error and exits with
  the infrastructure error code.
- `Fixtures/KotlinOnlyProject` declared a `distributionSha256Sum` that was not
  Gradle's published checksum for the distribution it named; the two shared
  their first ten hex digits and then diverged. It also pinned Gradle 8.14,
  which is outside the range the Kotlin Gradle plugin 2.1.0 it declares lists
  as supported. Both corrected to Gradle 8.6 and its published checksum.
- A check with nothing in its scope recorded evidence without a component id, so
  `apex diff` saw the same check as removed and added between runs.
- `GradleRunner` resolved Gradle from `PATH` while `apex doctor` had already
  probed it, so the two could disagree about which binary a run would use.

### Known limitations

- **The Kotlin checks that need a toolchain have never executed.** This machine
  has no `kotlinc` and no Gradle, and downloading them was not authorized. The
  adapter is covered by unit tests against a recorded process runner; the
  real-toolchain suite is gated and reports as skipped, four tests. Parser tests
  are not a substitute
  ([ADR 0010](Documentation/decisions/0010-kotlin-toolchain-strategy.md)).
  [The provisioning runbook](Documentation/development/kotlin-toolchain-provisioning.md)
  carries the version matrix, the vendors' published checksums and the exact
  commands, none of which have been run here. A CI lane that provisions the
  toolchain exists and cannot pass by skipping, and has not been dispatched.
- **Android and Kotlin Multiplatform are discovered and not verified.** No check
  compiles an Android variant or a KMP target, and Kotlin/Native is not
  exercised at all. KMP source sets are reported as `inferred` because they are
  recognised by directory convention.
- A binary that runs on a host with no Swift now exists, built with
  `--static-swift-stdlib`, but it is not statically linked and it requires
  glibc 2.38 or newer, so it will not run on Ubuntu 22.04 or Debian 12. The
  libc-free musl build has not been attempted
  ([ADR 0011](Documentation/decisions/0011-distribution-without-a-swift-toolchain.md)).
- Maven projects are inventoried; there is no Maven adapter.
- The toolchain container is pinned by its index digest, which is verifiable
  against the registry but obtainable only through a mutable tag: a host that
  pulls `swift:6.1` later may get a different index, and `apex doctor` reports
  that as `incompatible` rather than preventing it.
- The CI workflow has still not been dispatched. The Kotlin lane in particular
  has never run, so its version matrix is documented rather than demonstrated.

## [0.1.0] - 2026-12-05

The foundation release: a working CLI, a real verification engine over the
installed Swift toolchain, and a versioned evidence model.

### Added

- `apex` executable with `init`, `doctor`, `inspect`, `verify` and `report`,
  each with its own help and a documented exit-code contract.
- Configuration at `.apex/config.json`, schema version 1, with validation,
  idempotent initialization and explicit failure on an unsupported schema.
- Environment diagnostics that resolve each tool and run its version command,
  distinguishing available, present-but-failing, missing, unsupported on this
  platform, and not checked.
- Read-only project discovery for Swift packages, Xcode projects and
  workspaces, CocoaPods and Carthage, with configurable exclusions, symlink
  boundary enforcement, traversal-loop protection and deterministic ordering.
- Verification checks: `swift.syntax` (compiler frontend parse),
  `swiftpm.manifest`, `swiftpm.build`, `swiftpm.test` and `apple.sdk`.
- Execution authorization: evaluating a manifest, building or testing requires
  explicit per-run or configured consent, because each runs project code.
- A process-execution abstraction with file-backed output capture, timeouts,
  cancellation, bounded parallelism and no shell interpolation.
- Evidence schema version 1 distinguishing passed, failed, skipped,
  unsupported, not executed, inconclusive and infrastructure error.
- Zero-test detection: a test command that exits 0 having executed no tests is
  recorded as inconclusive and never as a passing suite.
- Test-output parsing for the XCTest and Swift Testing formats shipped with the
  toolchain, counting each framework once and refusing to collapse an unknown
  count to zero.
- `apex report` rendering persisted evidence as terminal text, JSON or
  Markdown, with no overall engineering score.
- Redaction of credential-shaped arguments and rewriting of absolute paths as
  `<project>` and `<home>` placeholders in persisted reports.
- Sample packages covering a passing suite, a genuinely failing test and a test
  target that executes zero tests.
- 152 automated tests, including real compiler and SwiftPM runs.

### Known limitations

- No Apple-platform build, binary-inspection or device-certification checks.
- macOS capability probes are implemented but have not been executed on macOS.
- The CI workflow is prepared and has not been dispatched.
- Xcode project and workspace discovery records their presence; it does not
  read their build settings or target graph.

[Unreleased]: https://github.com/
[0.1.0]: https://github.com/
