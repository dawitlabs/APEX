# Changelog

All notable changes to APEX are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and APEX uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

While APEX is below 1.0, the CLI surface, the configuration schema and the
evidence schema may change between minor versions. Each schema carries its own
version number and refuses input it does not understand.

## [Unreleased]

The universal foundation: APEX stopped being a Swift-only tool. Swift
verification behaves as it did in 0.1.0, and the evidence schema still reads
every file 0.1.0 wrote.

### Added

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
