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

## Shipped — universal foundation

The foundation stopped being Swift-shaped. Nothing here is a plugin system
([ADR 0008](Documentation/decisions/0008-static-adapter-registry.md)).

- A shared vocabulary in the core: ecosystem, source language, build system,
  component, target platform, capability. None of it is Swift-specific.
- A static adapter registry with two adapters, `ApexSwift` and `ApexKotlin`,
  composed in one line in the CLI. `ApexReporting` no longer links the module
  that runs processes.
- Component discovery for Swift packages, Xcode projects and workspaces, Gradle
  and Maven projects, Android modules and Kotlin Multiplatform source sets, in
  one walk, with **every source file attributed to exactly one component**.
- `swift.typecheck`: type checking as a level distinct from parsing, bounded,
  with a negative control that fails the check rather than the project when the
  compiler stops rejecting invalid code.
- The Kotlin adapter: `kotlin.gradle.wrapper`, `kotlin.compile`,
  `kotlin.gradle.compile`, `kotlin.gradle.test`. Implemented; the three that
  need a toolchain have **never executed on this machine** — see
  [ADR 0010](Documentation/decisions/0010-kotlin-toolchain-strategy.md).
- A bounded JUnit XML reader that refuses `<!DOCTYPE` outright, rejects stale
  reports by modification time, and never counts a skipped case as executed.
- `apex diff`: evidence comparison that calls lost coverage a regression.
- Schema 2, entirely additive, still reading schema 1
  ([ADR 0009](Documentation/decisions/0009-additive-schema-versioning.md)).
- Component selection on the CLI: `--component`, `--ecosystem`,
  `--all-components`, with a refusal rather than a guess in an ambiguous
  monorepo. `apex doctor --require` for CI.
- 272 tests, seven of them mutation-tested.

## Shipped — Sentinel and Velocity and Efficiency

Two engines beside verification. Neither runs a project's build.

- Sentinel: a rule engine with thirteen rules over five categories, eight rule
  outcomes, a bounded root-confined file reader, a comment- and string-aware
  lexer, baselines, suppressions with expiry, a mandatory-rule gate and SARIF
  output ([ADR 0012](Documentation/decisions/0012-sentinel-rule-engine.md),
  [ADR 0013](Documentation/decisions/0013-lexical-source-analysis-boundary.md)).
- Velocity and Efficiency: real host-process benchmarking through `posix_spawn`
  and a blocking `wait4`, twelve metrics with declared unit, method, scope and
  provenance, deterministic statistics, workload identity, an explicit
  baseline, six-outcome comparison, five-outcome budgets, and
  `apex benchmark import` for another tool's numbers
  ([ADR 0014](Documentation/decisions/0014-performance-module-split.md),
  [ADR 0015](Documentation/decisions/0015-host-process-measurement-boundary.md)).
- What Velocity and Efficiency does **not** do: measure an application on a
  device, a frame, a battery, a thermal state or a build phase it cannot
  separate. Those are written down as boundaries, not as gaps to be filled with
  plausible numbers.

## Shipped — Experience

Interaction, media and accessibility verification, and the first evidence APEX
does not produce itself.

- One module, `ApexExperience`, reading a versioned interaction trace that a
  project's own instrumentation wrote. Twenty-four opt-in invariants over
  lifecycle, ownership, haptics, motion, images and playback; eighteen derived
  metrics labelled `trace_derived`; WCAG 2.2 contrast arithmetic and four
  touch-target standards in four units
  ([ADR 0016](Documentation/decisions/0016-interaction-evidence-module.md)).
- `apex experience contracts | validate | inspect | measure | accessibility |
  synthesize`, plus `PerformanceBudget.machineSpecific` and
  `apex benchmark gate --shared-only`.
- What Experience does **not** do: record anything, link into an application,
  observe a frame, feel a haptic, hear a sound, parse a native trace format,
  read an image or a recording, or claim what a screen reader announces. Those
  are boundaries, and the native accessibility workflows are reported as
  unexecuted rather than passed.

## Shipped — Design

Design-system verification, and the second kind of evidence APEX does not
produce itself.

- One module, `ApexDesign`, reusing the contrast calculator and accessibility
  standards from `ApexExperience`. A DTCG 2025.10 subset of ten token types,
  deterministic resolution with cycle detection and per-value provenance,
  themes and platform overrides, and units that never convert
  ([ADR 0017](Documentation/decisions/0017-design-module-architecture.md)).
- Twelve opt-in checks and twelve matching Sentinel rules, over tokens, brand
  tokens, declared contrast, typography, platform units, spacing rhythm, touch
  targets, icons, component states, flow graphs, nominal motion and screenshot
  evidence. A defect fails; an observation about declared policy does not.
- `apex design inspect | tokens validate | tokens resolve | audit | contrast |
  export | compare | report`, five export targets of which one is compiled,
  and a structured human review with thirteen dimensions and no score.
- What Design does **not** do: render a screen, decode an image, capture a
  screenshot, score anything, default an unresolved token, convert a unit,
  compare pixels, ship a universal design value, or establish that an
  interface looks good
  ([ADR 0018](Documentation/decisions/0018-visual-comparison-boundary.md),
  [limitations.md](Documentation/design/limitations.md)).

## Shipped — Ecosystem and Intelligence

Native platform capability inventory, an explicit capability policy, declared
on-device model evidence, and authorization as a lifecycle contract.

- One module, `ApexEcosystem`, which like `ApexSentinel` depends on neither
  `ApexVerification` nor `ApexBenchmark`: a capability is detected, a policy
  evaluated and a model document validated by code that cannot spawn a process
  or reach a network
  ([ADR 0019](Documentation/decisions/0019-ecosystem-module-architecture.md)).
- **Ten evidence levels, three reachable.** A framework named in source text, a
  key in a configuration document and a requirement the owner declared are
  establishable by reading files; what the build resolved, what the signed
  product carries, what a device supports, what the user authorized and whether
  native code ran are five further levels APEX does not reach. Every level
  describes what it does not mean.
- **Forty-one capability descriptors**, twenty-one Apple and twenty Android,
  each with its signals, entitlements or permissions, lifecycle risks, privacy
  risks, the verification that needs a device, and what portable analysis
  cannot establish. The Android catalogue is not the Apple one translated.
- **No minimum OS version, API level or SDK figure anywhere**, for any
  capability. Each descriptor carries the vendor's page instead, and the
  descriptor type has no field for a version.
- `.apex/capabilities.json` with explicit `required` / `optional` /
  `prohibited`, no default, and nine outcomes of which `unknown_capability` and
  `inconclusive` establish nothing and fail rather than pass.
- `.apex/intelligence.json` with eight imported metrics and **no accuracy,
  precision or recall metric at all**. One real check on an artifact — its size
  against the file on disk — a digest validated for shape and never recomputed,
  and no model parser in any format
  ([ADR 0020](Documentation/decisions/0020-intelligence-evidence-boundary.md)).
- **Three authorization invariants** in `ApexExperience`, which is what
  actually judges a notification routing one account to another account's data,
  a deep link reaching protected state with no session, a withdrawn consent
  spent afterwards, and an inference over an input nobody consented to.
- `apex ecosystem list | inspect | validate` and
  `apex intelligence inspect | validate`, three Sentinel rules, nine mutation
  controls, four measured benchmarks and no budget invented from them.
- **A Markdown safe-output policy across every renderer.** Project-controlled
  text could put links, table columns, code fences, raw HTML and invisible
  bidirectional overrides into reports attached to pull requests. It cannot
  now, and the threat model says plainly that escaping is not sanitizing.
- Seven integration playbooks: notifications, deep links, widgets, background
  sync, wearables, health and on-device intelligence.
- What Ecosystem does **not** do: build, sign, start a simulator, touch a
  device, read a merged Android manifest, read a resolved build configuration,
  inspect a signed product, contact a push service, send a notification, read
  anybody's health data, parse or load or run a model, or claim App Store or
  Google Play compliance
  ([limitations.md](Documentation/ecosystem/limitations.md)).

## Shipped — Certification

The release gate. One question — is this build allowed out? — answered from
evidence, by a module that cannot spawn a process
([ADR 0021](Documentation/decisions/0021-certification-module-architecture.md)).

- `apex certify plan | inspect | import | gate | report`. `gate` is the only
  one that judges; `report` renders the same verdict and exits 0.
- A four-stage release policy with **no inheritance**, eighteen requirements,
  and a mandatory requirement that needs a rationale. A stage with no
  requirements cannot pass.
- **Seven outcomes, five of which are not a pass**, with `unsupported` ("run
  this on a machine that can") and `not_executed` ("run this") kept separate
  and both failing a mandatory gate — so an Apple `production` gate cannot pass
  on this host, which is the correct answer rather than a gap.
- Waivers that are explicit, scoped, time-bounded, approved by a named party,
  applied **after** a requirement is judged and only to a result that did not
  pass, so the record always carries what the outcome would have been.
- Artifact inspection for `.ipa`, `.xcarchive`, `.app`, `.apk` and `.aab` that
  **extracts nothing, executes nothing and writes nothing**: thirteen archive
  defects, four bounds, a local-header name check, and contents left unread on
  an artifact whose entry names cannot be trusted.
- **Three binary formats deliberately not decoded** — DEFLATE, binary property
  lists, binary and protobuf `AndroidManifest.xml` — each with its consequence
  stated and its owner tool named.
- Eight signature distinctions, a `permissionSource` that is `not_read` when it
  is not read, and no signing material touched at all.
- Digests recomputed by the gate rather than trusted from the document, in six
  states of which one establishes anything, and that one is content identity
  rather than provenance.
- **Terminal escape injection fixed**, by the type-level separation the
  Markdown path always had rather than by a sanitizer at the output boundary.
- Test accounting from the toolchain's own `--xunit-output`, so registered,
  executed, skipped and failed are four numbers rather than one guess.
- What Certification does **not** do: build, sign, submit, upload, extract,
  execute, install, download, decode a binary manifest, read a signing key,
  call a store API, or establish that an application works
  ([limitations.md](Documentation/certification/limitations.md)).

## Shipped — the agent layer

APEX's evidence, reachable from a coding agent, by a module that cannot run
anything. No API key, no account, no hosted service, no telemetry
([ADR 0023](Documentation/decisions/0023-agent-authorization-boundary.md)).

- `apex mcp serve | tools`: a local Model Context Protocol server over stdio,
  hand-written, **no new dependency**, speaking four revisions and recording
  the 2026-07-28 revision as known and not supported rather than claiming it
  ([ADR 0022](Documentation/decisions/0022-mcp-protocol-subset.md)).
- **Eleven read-only tools and no execution tool.** `ApexAgent` links neither
  `ApexVerification` nor `ApexBenchmark`, so a build, a test and a benchmark
  are absent rather than disabled. A request saying `allowExecution: true` is a
  model asserting a permission, and there is nothing for it to enable.
- The authorization boundary is **structural**: the project root is a launch
  argument, path resolution walks component by component and re-checks
  containment after every symbolic link, containment is compared component-wise
  rather than by string prefix, and the one path-taking tool opens only `.json`
  documents under `.apex/`.
- `apex context`: one document holding the engineering picture, with
  **freshness decided by revision rather than by path**, every omission stated
  with the command that retrieves it, and a critical or high finding never
  dropped to fit a budget. Measured bytes and characters, and **no token
  count**, because APEX ships no tokenizer
  ([ADR 0024](Documentation/decisions/0024-agent-context-engine.md)).
- `apex checkpoint create | inspect`: a structured handoff that is not a second
  source of truth, not a transcript and not an authorization, and that
  attributes uncommitted changes to nobody
  ([ADR 0025](Documentation/decisions/0025-engineering-checkpoints.md)).
- `apex agent install | uninstall | status | doctor` for Claude Code and Codex
  CLI, which never overwrites a file APEX did not write, never parses TOML,
  never touches a file holding a credential, and has no `--force`
  ([ADR 0026](Documentation/decisions/0026-agent-installation.md)).
- Eleven skills, one canonical `SKILL.md` each, and a local Claude Code plugin
  manifest that `claude plugin validate` accepts.
- Verified against real clients: Claude Code 2.1.337 **connects** to the
  server; Codex CLI 0.174.0 **discovered the ten skills that existed on 2026-12-07**, `apex-network` having been added since; Codex's MCP entry is
  and, in Round 13, **connected**: a Codex session spawned the server and
  invoked three tools. The table in
  [installation.md](Documentation/agent/installation.md) says which is which.
- What the agent layer does **not** do: build, test, benchmark, deploy, write
  to a project, read an arbitrary file, open a network listener, collect a
  credential, store a prompt, or prevent a coding agent from using its own
  tools on the same project
  ([threat-model.md](Documentation/agent/threat-model.md)).

## Shipped — application engineering

No new module and no new engine. Nine rounds of capability, used end to end on
a project APEX had never seen, with what that broke fixed.

- Three playbooks in [Documentation/playbooks/](Documentation/playbooks/) — a
  social feed, short-form video, a fitness and health session. Documents over
  existing commands: there is no playbook runtime, and there will not be one.
- `Fixtures/ReferenceApplication`, an independently authored project declaring
  an architecture policy, a design system, lifecycle contracts, capabilities,
  budgets and a release policy at once, with eight documented defects and a
  twelve-file correction. Ten tests drive eleven commands over both trees.
- Five defects in APEX found by using it, four of them in paths that had unit
  tests and had never been run through the CLI. All five fixed, each with a
  mutation control.
- The measured cost of every command, the context document's byte count, and
  the adoption friction found and dealt with, in
  [Documentation/engineering/developer-experience.md](Documentation/engineering/developer-experience.md).
  No token figure, because APEX ships no tokenizer.
- The remaining gap between "a client connects" and "a model did the work",
  written down as seven stages with the exact prompt for the four that need a
  session the owner authorizes, in
  [Documentation/agent/model-validation.md](Documentation/agent/model-validation.md).

## Shipped — evidence integrity and reliability

No new module. Evidence identity went into `ApexCore`, correspondence judging
into `ApexCertification`, reliability into `ApexExperience`, the concurrency
check into `ApexSwift`.

- The report-substitution defect, fixed. A clean audit report from an unrelated
  project satisfied a mandatory requirement and was recorded as locally
  executed; it is now refused by name, with twelve substitution tests and a CLI
  reproduction holding it closed
  ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
- An evidence envelope on every report, seven trust levels with a ceiling of
  `integrity_checked` for anything read from a path, and a bounded
  deterministic input identity over a stated set with secrets excluded.
- `apex evidence inspect` and `apex evidence validate`.
- Reliability over the lifecycle evidence already there: eight event kinds,
  five fields, three contract types, thirteen opt-in invariants, seven metrics
  with validated denominators, and a real durable-write recovery test that
  establishes nothing about power loss and says so
  ([Documentation/reliability/limitations.md](Documentation/reliability/limitations.md)).
- `apex reliability inspect` and `apex reliability validate`.
- **The Swift concurrency check Round 04 proposed.** `swift.concurrency` runs
  the real compiler with `-swift-version` and `-strict-concurrency=complete`
  under a recorded language mode, and reports `infrastructureError` rather than
  a pass unless a negative control shows the mode took effect — which is the
  compiler-first position
  [ADR 0003](Documentation/decisions/0003-compiler-first-analysis.md) takes
  everywhere else, and the reason
  [ADR 0013](Documentation/decisions/0013-lexical-source-analysis-boundary.md)
  refused the lexical route.

## Shipped — networking and distributed systems

No new module, for the reasons in
[ADR 0028](Documentation/decisions/0028-network-evidence-boundary.md): a
request is something an interaction did, so networking extends
`ApexExperience` the way reliability did. Fifteen targets, fifteen layers and
143 forbidden edges, all unchanged.

- Twenty-four network event kinds and a `NetworkAttributes` value with
  twenty-seven optional fields, none of which is a URL, a host or a query
  string — because a query string carries credentials and a trace is a file
  that gets committed.
- Seven contract policies on `ScenarioContract` and twenty-six opt-in
  invariants: HTTP semantics and idempotency, timeout budgets and
  cancellation, retry amplification and circuit breakers, cache freshness,
  isolation and coalescing, stream heartbeat, backoff, resumption and offsets,
  bounded offline queues, and transport security with redirect safety.
- Ten derived metrics with validated denominators, nearest-rank latency
  percentiles paired per attempt, and the producer's own bandwidth estimate
  carried as `external_tool` / `mobile_application` rather than relabelled as
  something APEX measured.
- A deterministic fault simulator over a virtual clock and a seeded sequence:
  eleven faults, one of them the `clean` negative control, each targeting a
  named invariant. `apex network simulate` exits 1 when the expected violation
  does **not** fire, because a simulator whose scenarios have stopped
  reproducing their defects must not read as a clean run.
- `apex network inspect`, `validate` and `simulate`, and
  `Skills/apex-network/` as the eleventh skill.
- `Fixtures/NetworkProject` (four contracts, four traces, zero violations) and
  `Fixtures/BrokenNetworkProject` (the same shape, twenty-five invariants
  fired, 31 audit findings).
- Four defects found by running the new fixtures through the CLI rather than
  through a unit test: a total budget measured to an operation's first terminal
  event, a stream resumption that satisfied every earlier reconnection, an
  interruption counted as an ending, and a heartbeat window truncated at the
  first interruption. All four had unit tests and all four were wrong about
  which event answers the question.
- Ten mutation controls, 84 in the harness, including one per fixed defect.

## Next — what Round 11 deliberately did not build

- **No real-transport integration test.** The brief allowed controlled local
  ones. A loopback server proves the test harness can talk to itself; every
  invariant here is a judgement over recorded events, and the simulator makes
  each one fail on demand without a port, a timeout or a flake. If a future
  round adds a transport, the test belongs beside it and must be labelled as
  the one thing in the suite that opens a socket.
- **No TLS, certificate-chain or pinning verification.** That needs a
  handshake APEX does not perform. The configuration half already ships as
  four Sentinel rules.
- **No distributed-consistency property.** Nothing establishes
  linearizability, serializability, exactly-once delivery or partition
  tolerance, and a rule claiming to would be the worst possible change.
- **No URL, host or query field**, and adding one is an ADR.
- **No twelfth MCP tool.** Network findings reach an agent through
  `experience.lifecycle-violation` in the audit the context document already
  reads, so the agent layer gained no new surface and still cannot run
  anything.
- **No bandwidth, radio or battery model.** The producer's estimate is carried
  and labelled; APEX computes no rate of its own and has no rate unit.
- **Trailmark was not extended** with network declarations, for the same
  reason Round 10 left it alone:
  `Documentation/engineering/reference-application.md` asserts exact figures
  for eleven commands and extending it means regenerating those.

## Next — what Round 10 deliberately did not build

- **No signature system.** `authenticated` is declared and never produced.
  Signing reports would establish authenticity, which `integrity_checked`
  cannot, and needs key generation, distribution, rotation and revocation plus
  a verifier that decides which keys to trust. Half of it shipped would be
  worse than none: a signature nobody verifies against a known key reads as
  proof and is decoration.
- **No chain of custody.** A report's recorded path is still just a path, and
  `maximumEvidenceAgeHours` is still a filesystem mtime.
- **No crash log parser**, for any format, and no hang detector. A guessed
  binary parser produces confident numbers that are wrong.
- **No telemetry, collector or hosted service**, and no availability objective.
- **No per-kind policy comparison at the gate.** A design or capability report
  stamps the identity of the policy it evaluated, and the gate reads only the
  Sentinel policy out of the configuration, so for every other kind that field
  is reported as having nothing to compare against.
- **No Kotlin concurrency check.** There is no `kotlinc` on this host and a
  placeholder returning success would be the worst possible change.
- **Trailmark was not extended** with reliability declarations. The
  demonstration lives in `Fixtures/InteractionProject` instead;
  `Documentation/engineering/reference-application.md` asserts exact figures for
  eleven commands over Trailmark, and extending it means regenerating those.

## Next — execute the Kotlin path

The single most valuable thing left, because it is the one claim this project
cannot currently make.

- Install a JDK and Gradle, or build a container image that carries them, and
  **run** `kotlin.compile`, `kotlin.gradle.compile` and `kotlin.gradle.test`
  against `Fixtures/KotlinOnlyProject`. The procedure is in ADR 0010.
- Until that is done, every statement about Kotlin verification in this
  repository is "implemented", never "works".
- Distribute a statically linked binary via the Swift Static Linux SDK, so a
  Kotlin developer needs no Swift toolchain
  ([ADR 0011](Documentation/decisions/0011-distribution-without-a-swift-toolchain.md)).

## Then — verification depth

- Xcode project and workspace reading: targets, schemes and build settings,
  without executing anything.
- Coverage ingestion from `swift test --enable-code-coverage`, and from JaCoCo
  for Kotlin, reported as measured line coverage with its limitations, never as
  a quality score.
- `apex verify --fail-on <outcome>` so CI can decide whether an inconclusive
  result should block.
- A committed baseline `apex diff` can compare a single run against, so CI
  catches lost coverage without a second record to hand.
- Maven, as the second JVM build system, if the adapter contract holds for it
  without being bent.

## Then — Apple platforms

Requires macOS, and will not be claimed to work until it has been executed
there.

- `xcodebuild` verification for schemes and destinations.
- Simulator test execution with real test counts.
- Apple SDK availability per platform and per deployment target.
- Binary inspection: architectures, linked frameworks, entitlements presence.
- A macOS and device verification handoff format, so a Linux run can state
  exactly what still needs an Apple machine and a device run can complete it.

## Later — Android and Kotlin Multiplatform

Both are **discovered today and verified not at all**, which is stated
everywhere it matters. Closing either needs tooling this project does not have
installed, and neither will be claimed before it has run.

- Android: `assemble<Variant>`, the compile-SDK and `minSdk` matrix, lint,
  instrumentation tests on an emulator, APK and AAB inspection.
- Kotlin Multiplatform: per-target compilation, including Kotlin/Native, and
  common-vs-platform source-set attribution that is observed rather than
  inferred from directory names.

## Later — engineering capabilities

The ten planned modules are **capabilities, not Apple modules**: each has an
instantiation per ecosystem, specified with its intended checks and evidence
boundaries in
[Documentation/architecture/modules.md](Documentation/architecture/modules.md).
They reuse the existing evidence and execution architecture; none of them is a
plugin system.

| Capability | Swift / Apple | Kotlin / JVM / Android |
| --- | --- | --- |
| Native | Xcode, SDK matrix, simulators | Android SDK, variants, emulators |
| Velocity | **partly shipped**: host-process benchmarking, statistics, comparison, budgets. Build-phase attribution is **not** shipped and is bounded in [build-performance.md](Documentation/performance/build-performance.md) | the same engine; no Gradle build has been measured here |
| Media | Asset catalogs | Density sets, Compose resources |
| Touch | UIKit and SwiftUI surfaces | Views and Compose surfaces |
| Efficiency | **partly shipped**: peak RSS, CPU time, page faults and block I/O per process tree. Binary size, app launch and device memory are **not** shipped ([apple.md](Documentation/performance/apple.md)) | APK and AAB size, dex counts, startup: none measured ([android.md](Documentation/performance/android.md)) |
| Ecosystem | SwiftPM and CocoaPods health | Gradle and Maven health, version catalogs |
| Intelligence | Core ML integration | TensorFlow Lite and ML Kit integration |
| Sentinel | **partly shipped as `apex diff`** | the same command; it is language-independent |
| Verification | **shipped** | **shipped**, one adapter each |
| Certification | A real iPhone | A real Android device |

Rust, Go and TypeScript adapters are **not planned**. The adapter contract has
two implementations; that is not enough experience to build a third against.

## Explicitly not planned

- An overall engineering score, grade or health percentage.
- A built-in LLM client, or any feature that requires an API key.
- A dynamic plugin system, a dependency-injection framework, reflection-based
  check registration or runtime language discovery. A static registry is
  sufficient and will stay until something it cannot express appears.
- Telemetry, analytics or any network call APEX makes on its own.
- Modifying the projects APEX inspects.
- Claiming to be a security scanner or an application-security certifier.
- A minimum OS version, API level or target SDK figure for any capability.
  Those change with every platform release and a figure APEX had not read from
  the vendor's own documentation would be a guess a reader would act on. The
  descriptor type has no field for one; adding it is an ADR, not an edit.
- A parser for Core ML, ONNX, LiteRT or any other model format, and any claim
  about a model's accuracy, precision or recall.
- A sanitizer at the terminal output boundary. Round 07 closed ANSI injection
  the other way round, by separating trust at the type level so that a
  renderer's own escape codes and a value from the project cannot both be
  `String` (`TerminalLine`, `MarkdownLine`). A boundary sanitizer would have to
  tell those two apart after the fact, which is the thing that cannot be done.
  `--json` remains the right answer for output that will be processed further.
- An HTTP transport for the MCP server, or any network listener. stdio is what
  a local tool needs, and a listener would be a service on a developer's
  machine with an origin check to get wrong.
- A write-capable or execution-capable MCP server. It is a different product
  with a different threat model, and reversing that is an ADR rather than a
  flag.
- A token count anywhere. APEX ships no tokenizer, and a figure from bytes
  divided by four is a guess a reader would act on.
- A claim that APEX reduces an agent's billed usage. No comparative
  measurement of an agent session with and without APEX exists.

## Distribution

Deferred until the owner approves publication. No Homebrew formula, package
registry entry or binary release exists, and none will be created before then.
Installation is from source; see the README.

One requirement is already known, from Round 09: **a release archive must carry
`Skills/` beside the binary.** `apex agent install`, `uninstall`, `status` and
the skills half of `doctor` all read the eleven skills from disk, because nothing
is embedded in the executable — a compiled-in copy would be a second canonical
source that drifts from the first. A bare binary therefore cannot install the
agent integration at all. The policy that would gate a release is in
[Documentation/certification/apex-cli-policy.md](Documentation/certification/apex-cli-policy.md),
with that requirement and the four areas no `ReleaseRequirementID` covers.
