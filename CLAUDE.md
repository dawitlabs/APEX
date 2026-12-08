# CLAUDE.md

The engineering contract for this repository is **[AGENTS.md](AGENTS.md)**. Read
it before changing anything. This file adds only what is specific to Claude
Code.

## Start here

```sh
./scripts/swift-docker.sh swift build        # no native Swift on the dev host
./scripts/swift-docker.sh swift test         # ~80-120s; it builds real fixtures
./scripts/swift-docker.sh .build/debug/apex verify /workspace --checks all --allow-manifest
```

There is no native toolchain on the development host. Everything compiles and
runs inside the pinned `swift:6.1` container, and the repository is mounted at
`/workspace`. A binary built there will not run on the host:

```
error while loading shared libraries: libswiftSwiftOnoneSupport.so: cannot open shared object file
```

That is expected. See
[Documentation/development/building.md](Documentation/development/building.md).

## The five mistakes to avoid in this repository

1. **Reporting a test run you did not read.** `swift test` prints `Executed N
   tests` three times per suite in XCTest and once more for Swift Testing.
   Never sum every occurrence, and never read exit 0 as a passing suite.
2. **Describing an unrun check as fine.** Seven check outcomes and eight rule
   outcomes exist precisely so that `not_executed` cannot be rounded up. Quote
   the outcome, not a paraphrase. In an audit, `skipped` usually means the
   policy never enabled the rule: that rule established nothing.
3. **Writing documentation ahead of the code.** Every example in `README.md` and
   `Examples/` is captured from the built binary by
   `scripts/generate-examples.sh`, which also splices the README's blocks
   between their `<!-- apex:example ... -->` markers. Regenerate them; do not
   hand-edit them, and do not invent output.
4. **Calling an uncompiled example compiled.** `Examples/instrumentation/`
   holds two native sketches that have **never been built** on this host —
   there is no Xcode, no iOS SDK, no `kotlinc`, no Gradle, no JVM. The portable
   producer lives in `Tests/ApexTests/PortableProducerExample.swift` precisely
   so that the one claim of execution can be true, and four tests drive it.
5. **Writing "works" where the truth is "implemented".** The Kotlin adapter
   compiles, is unit-tested, and its toolchain-dependent checks have never run
   on this host: there is no `kotlinc` and no Gradle anywhere, and the
   `swift:6.1` container the suite runs in has no JVM either — the development
   host does have a JDK on `PATH`, which is the one asymmetry, and it buys
   nothing without a Kotlin compiler. Four
   tests are `.enabled(if: kotlinToolchainAvailable)` and report as skipped.
   Read [ADR 0010](Documentation/decisions/0010-kotlin-toolchain-strategy.md)
   before writing a sentence about Kotlin verification.

## The targets

Fifteen. Round 10 added no target: evidence identity went into `ApexCore`,
correspondence judging into `ApexCertification`, reliability into
`ApexExperience`, and the concurrency check into `ApexSwift`. Eight splits matter, and none is an adapter: `ApexReporting` does not
depend on `ApexVerification` or `ApexBenchmark`, so the module that renders
evidence cannot run a process; `ApexSentinel` does not either, so the engine
that evaluates policy rules cannot run one; `ApexPerformance` does not, so
a benchmark can be loaded, validated, compared and budgeted by code that cannot
spawn anything; and `ApexExperience` does not, so an interaction trace can be
imported, bounded, validated, measured and judged by code that cannot spawn
anything either; and `ApexDesign` does not, so a design system can be parsed,
resolved, audited, exported and compared by code that cannot spawn anything
either; and `ApexEcosystem` does not, so a platform capability can be detected,
a policy evaluated and a model document validated by code that cannot spawn
anything either; and `ApexCertification` does not, so an artifact can be
inspected and a release gated by code that cannot spawn anything either; and
`ApexAgent` does not, so everything an MCP client can reach — the context
document, the audit, the release blockers, the checkpoint — is computed by code
that cannot build, test or benchmark anything.
`ApexBenchmark` is the only module that spawns and reaps.

A rule's `RuleContext` carries no process runner at all. That is an
architectural restriction, not an impossibility: Foundation is importable and
`ApexCore` holds `SystemProcessRunner`, so the enforcement is the layer graph
plus a test asserting no Sentinel source names a process type
([ADR 0012](Documentation/decisions/0012-sentinel-rule-engine.md)). Say it that
way round.

```
ApexCore ◀── ApexDiscovery ◀── ApexVerification ◀┐
                   ▲       ◀── ApexSentinel ◀────┼── ApexSwift, ApexKotlin ◀── ApexCLI
                   │            ▲   ▲        ◀── ApexEcosystem ◀────────────────────┤
                   │            │   │            ▲                                 │
                   │            │   │       ◀── ApexCertification ◀────────────────┤
                   │       ◀── ApexPerformance ◀── ApexBenchmark ◀──────────────────┤
                   │       ◀── ApexExperience ◀─── ApexDesign ◀─────────────────────┤
                   │                  ▲              ▲                             │
                   │       ◀───────── ApexAgent ◀────┴─────────────────────────────┤
                   │                  ▲                                            │
                   └────── ApexReporting ◀──────────────────────────────────────────┘
```

`ApexAgent` is the widest set of dependencies in the graph and the narrowest
set of powers: it reads every engine that judges and links neither engine that
runs. Nothing an MCP client can reach can build, test or benchmark anything,
and that is the dependency list rather than a flag
([ADR 0023](Documentation/decisions/0023-agent-authorization-boundary.md)).
Five more things follow, and getting any of them wrong is the characteristic
mistake here. **Evidence freshness is a revision comparison, never a path**:
`current`, `stale_revision`, `revision_unknown` and `absent`, and describing a
stale run as current is the defect the whole engine exists to prevent. **An
omission is stated or it is a lie**: a byte budget records what it dropped and
the command that retrieves it, and a critical or high finding is never dropped
— when they alone exceed the budget the document goes over budget and says so.
**A request cannot carry authorization**: `allowExecution: true` is a model
asserting a permission, a tool description is prompt text, and the MCP
annotations say in the specification itself that they must not be trusted.
**A checkpoint is a handoff, not a second source of truth, not a transcript and
not an authorization**, and no prompt is ever stored because a prompt can carry
a credential. And **a configuration file that parses is not a working
integration**: both clients have now been observed invoking tools for real —
Claude Code 2.1.337 in Round 12, and Codex 0.174.0 in Round 13, which spawned
the server, discovered the tools and called three of them, so the Codex row is
no longer "configuration-validated only". Say which client established what,
and at which version. Read
[ADR 0023](Documentation/decisions/0023-agent-authorization-boundary.md),
[ADR 0024](Documentation/decisions/0024-agent-context-engine.md) and
[Documentation/agent/threat-model.md](Documentation/agent/threat-model.md)
before writing a sentence about what the agent layer prevents — and the first
sentence of that threat model is that APEX cannot prevent a coding agent from
doing anything, because both clients have their own shell and write tools
applied to the same project.

This graph is enforced, not described: `.apex/config.json` declares it as
fifteen layers and 143 forbidden edges — derived from the manifest by
`scripts/generate-architecture-policy.sh`, not hand-written —
`arch.forbidden-import` and
`arch.layer-cycle` are mandatory, and `apex audit` fails the gate on a
crossing. Run it before claiming a dependency change is clean.

`ApexExperience` is the one module that reads evidence APEX did not produce.
Five things follow, and getting any of them wrong is the characteristic mistake
here: **every import rewrites the effective provenance to `imported`** and keeps
the producer's claim; **an emitted event is never proof of physical output**, so
a haptic event is a request and a readiness callback is a callback; **every
invariant is opt-in**, so absence of a finding is not a pass and five outcomes
exist that are not one; **every derived number is `trace_derived` /
`interaction_trace`** and cannot be compared with a host-process measurement;
and **a metric the events cannot yield is `unavailable` with the missing event
named, never zero**. Read
[ADR 0016](Documentation/decisions/0016-interaction-evidence-module.md) and
[Documentation/experience/limitations.md](Documentation/experience/limitations.md)
before writing a sentence about what a trace establishes. APEX's own repository
declares no `.apex/experience.json`, because it has no interactions: both
Experience rules correctly report `not_applicable` on it, and the demonstration
lives in `Fixtures/InteractionProject`, whose audit genuinely fails.

Networking is the fourth kind of evidence `ApexExperience` reads, and it is
there rather than in a sixteenth target because a request is something an
interaction did: the trace format, the byte budget, the structural validation,
the redaction and the clock discipline already exist in that module. There is
no `ApexNetwork`, and adding one is an ADR
([ADR 0028](Documentation/decisions/0028-network-evidence-boundary.md)). Six
things follow and getting any of them wrong is the characteristic mistake.
**APEX opens no socket**: it resolves no name, performs no handshake and reads
no packet, so a `transportSecurity: tls` field is the application's claim about
its own client and never an observed handshake. **No event carries a URL**, and
there is no URL, host or query field in `NetworkAttributes`, because a query
string carries credentials and a trace is a file that gets committed — a
cache-isolation violation names a digest and two owner tokens, never two
accounts. **Nothing defaults**: no timeout, retry ceiling, backoff curve,
jitter factor, heartbeat interval, redirect limit, queue bound or freshness
lifetime is shipped for anybody, APEX included, so `Evaluated: 0` means nothing
was asked. **An undecidable invariant is inconclusive with the missing field
named**: a request recording neither a scheme nor a transport is not a secure
request and not a cleartext one, and an attacker who omits a field must not
thereby make a violation read as clean. **A simulation is not evidence about an
application**: `apex network simulate` judges generated events against APEX's
own contract, its traces declare `synthetic`, and its exit code is inverted
because the named fault's violation is the expected result. And **no new
Sentinel rule exists**: `experience.lifecycle-violation` reports these too,
which is how a network violation reaches `apex audit`. Read
[Documentation/network/limitations.md](Documentation/network/limitations.md)
before writing a sentence about what a network reading establishes. APEX
declares no network policy, so both Experience rules stay `not_applicable` on
it; `Fixtures/NetworkProject` is the clean demonstration and
`Fixtures/BrokenNetworkProject` fires twenty-five invariants.

`ApexDesign` is the other module that reads evidence APEX did not produce, and
its own characteristic mistake is overstating what a declaration establishes.
**APEX renders nothing**: no screen, no image, no simulator, no device, no
assistive technology, so every design verdict is arithmetic over declarations
in files. **There is no score**, and nothing aggregates
([ADR 0017](Documentation/decisions/0017-design-module-architecture.md)).
**Nothing defaults**: an unresolved token has no value, never black, white or
zero. **No unit converts**: `pt`, `dp`, `sp`, `px` and `rem` are comparable
only with themselves, and an export excludes a unit the target's platform does
not have rather than converting it. **A defect is not an observation**: an
off-grid spacing token, a theme overriding a brand colour, a component with no
state owner, a motion declaration silent about reduced motion and a Dynamic
Type claim from a point value are observations, and they never fail a command.
**No image is decoded**: comparison is capture metadata plus the SHA-256 of
the bytes, `--pixel` reports `pixel_comparison_unsupported`, and a pixel
difference is not a regression
([ADR 0018](Documentation/decisions/0018-visual-comparison-boundary.md)). Only
the plain Swift export target has ever been compiled; SwiftUI, Kotlin and
Compose output says in its own header that it has not. Read
[Documentation/design/limitations.md](Documentation/design/limitations.md)
before writing a sentence about what an audit establishes. APEX declares no
`.apex/design.json`, so all twelve Design rules report `not_applicable` on it;
`Fixtures/DesignSystemProject` is the clean demonstration and
`Fixtures/BrokenDesignSystem` the failing one.

`ApexEcosystem` is the third module that reads evidence APEX did not produce,
and its characteristic mistake is the easiest in the repository to make:
**collapsing ten evidence levels into "detected".** A framework named in source
text, a key in a configuration document and a requirement the owner declared
are reachable; what the build resolved, what the signed product carries, what a
device supports, what the user authorized and whether native code ran are not,
and an import is not a configured capability, an entitlements source file is not
a signed entitlement, and `AndroidManifest.xml` is not the merged manifest. Say
the level, not "uses". **A portable ecosystem PASS does not establish native
integration readiness.** Two outcomes establish nothing and fail anyway:
`unknown_capability`, where this build has no descriptor so it looked for
nothing, and `inconclusive`, where a document in scope could not be read so
absence is not established — an attacker who makes `Info.plist` unparseable
must not thereby make a prohibited capability read as clean. And **APEX states
no platform version anywhere**: no minimum OS version, no API level, no target
SDK, for any of the forty-one capabilities, because a figure it had not read
from the vendor would be a guess a reader acts on. The descriptor type has no
field for one; adding it is an ADR. Read
[ADR 0019](Documentation/decisions/0019-ecosystem-module-architecture.md) and
[Documentation/ecosystem/limitations.md](Documentation/ecosystem/limitations.md)
before writing a sentence about what an inventory establishes. APEX declares no
`.apex/capabilities.json` and no `.apex/intelligence.json`, so both Ecosystem
rules and the Intelligence rule report `skipped` on it;
`Fixtures/EcosystemAppleProject` and `Fixtures/EcosystemAndroidProject` are the
clean demonstrations and `Fixtures/BrokenEcosystemProject` fails every way a
policy and a model document can.

On-device intelligence has one boundary and it is absolute: **no model artifact
is parsed, loaded or run, in any format.** The single real check is the
artifact's byte count against the file on disk. A declared SHA-256 is validated
for shape and never recomputed, so a digest field establishes nothing about the
bytes, and the artifact's contents are reported as unverified. **There is no
accuracy, precision, recall or F1 metric** and there will not be one: both need
a labelled dataset and a task-specific method, so never write that quantization
preserved accuracy. All eight metrics are imported, `external_tool` /
`mobile_application`, and none can be compared with a host-process measurement
([ADR 0020](Documentation/decisions/0020-intelligence-evidence-boundary.md)).

Privacy is judged by the three authorization invariants in `ApexExperience`,
not by the declared `processingBoundary`, which is a declaration. A satisfied
clause establishes the application's own account of its authorization state,
internally consistent — never the operating system's actual grant, which APEX
does not read — and **a trace reporting local inference is not independent
proof that nothing was transmitted.**

Every Markdown renderer accumulates `MarkdownLine` and every terminal renderer
accumulates `TerminalLine`, neither of which can be built from a `String`
variable: a literal in the renderer's own source is structure and every
interpolated value is sanitized. That is why a report cannot be given a link by
a committed file path, and why an artifact's entry name cannot clear the
reader's screen. `TerminalLine.styled` is the only function that emits an ANSI
sequence, and it sanitizes first, which is what makes `--no-color` safe by
construction. `\(raw:)` is the greppable escape hatch in both. None of this
makes a report safe to render downstream, and `--json` is still the right
answer for input that will be processed further. Terminal ANSI injection was
Round 06's one open defect and is **fixed**: do not describe it as open.

Nothing universal is shipped here and nothing should be added: no haptic
strength score, no spring constants, no touch-target minimum, no rule that a
frame over 16.67 ms was dropped, and no parser for a native trace format.
Refresh rates vary, Apple and Material and WCAG disagree on target size in
units that do not convert, and a guessed binary parser produces confident
numbers that are wrong.

The human half of design is part of the product, not a gap in it: thirteen
review questions with a verdict each and no number anywhere
([Documentation/design/visual-review.md](Documentation/design/visual-review.md)).
Do not add a score, a weighting or an aggregate to it, and do not ship a
universal design value — no haptic strength, no spring constant, no
touch-target minimum beyond the published standards, no type scale, no spacing
step and no PNG decoder.

`ApexCertification` answers the one question the other modules do not: is this
build allowed out? It is a **gate over evidence**, not a build service. It
depends on neither `ApexVerification` nor `ApexBenchmark`, so it cannot spawn a
process; the digests it judges are computed by the CLI and handed in, and the
other engines' results arrive as an `ExternalEvidenceSummary` the CLI fills in
from JSON reports the caller names. Five things follow and getting any of them
wrong is the characteristic mistake here. **A pass is not store approval**: it
means the evidence satisfied the requirements the project itself declared for
one stage, and no store API was called. **Five of the seven outcomes are not a
pass**, and `unsupported` ("run this on a machine that can") and `not_executed`
("run this") are deliberately separate — a mandatory requirement with either
fails the gate, which on this host means an Apple or Android `production` gate
**cannot** pass and that is the correct outcome, not a limitation to route
around. **A waiver is not a pass**: it is applied after the requirement is
judged and only to a result that did not pass, so the record always carries
what the outcome would have been. **Nothing is extracted and nothing is
executed**: the archive reader parses the central directory and reads stored
entries at bounded offsets, which removes traversal, symlink writes and zip
bombs structurally rather than by a check. And **three binary formats are
deliberately not decoded** — DEFLATE, binary property lists, and binary or
protobuf `AndroidManifest.xml` — so an APK yields no application id, no
version, no permissions and no `android:debuggable`, and the report names
`aapt2 dump badging` rather than guessing. Read
[ADR 0021](Documentation/decisions/0021-certification-module-architecture.md)
and
[Documentation/certification/limitations.md](Documentation/certification/limitations.md)
before writing a sentence about what a certification establishes. APEX's own
repository declares no `.apex/release.json`;
`Fixtures/ReleaseCandidateProject` is the demonstration that passes
`internal_testing` on portable evidence and fails `production`, and
`Fixtures/BrokenReleaseCandidate` fails every requirement its stage declares.

Reliability extends `ApexExperience`; there is no `ApexReliability` module, and
adding one is an ADR. Five things follow and getting any of them wrong is the
characteristic mistake. **APEX ships no reliability numbers**: no retry count,
no backoff curve, no jitter factor, no deadline, no availability objective, and
`FailureCategory.changesWithoutIntervention` is advisory — the contract decides,
because a `conflict` is retryable on a document and not on a payment. **A
`persistence.committed` event is the producer's claim, never durability**: APEX
reads no filesystem journal and runs on no device, so never write that it
verified crash safety, and never read a commit ratio of 1.0 as "no data was
lost". **All thirteen invariants are opt-in**, so `Evaluated: 0` means nothing
was asked, not that nothing was wrong. **Attempts are read from the `attempt`
field, never counted from repetitions** a byte budget may have dropped.
**Ratios have validated denominators**: success and cancellation share one, an
operation still in flight is in neither term, and an empty denominator is
`unavailable` with the reason named rather than zero. Read
[Documentation/reliability/limitations.md](Documentation/reliability/limitations.md)
first. `DurableWriteRecoveryTests` is the one reliability test that really
executes, and it never kills the process.

`swift.concurrency` runs the real compiler under a **recorded** language mode
with `-strict-concurrency=complete`, and refuses to report unless a negative
control has shown the mode took effect — a compiler ignoring the flags would
accept everything. 18 of 235 discovered Swift files are in range here; the rest
import project modules. A pass is not freedom from data races.

Every report now carries an `EvidenceEnvelope`, and `apex certify gate` judges
it: the Round 10 P0 defect was a clean audit report from another project
certifying this one, with the verdict labelled `local_execution` for a file the
gate had only read. Four sentences to get right. **A document read from a path
cannot exceed `integrity_checked`**, whatever it claims, and the claim is
recorded beside what the reader established. **A matching digest proves
correspondence with an expected digest, not the authenticity of the producer.**
**`authenticated` is declared and never produced** — APEX holds no keys, so a
requirement demanding it is `unsupported`, not `not_executed`. **A filesystem
timestamp is never a creation time.** `project` and `payload` bind at every
stage; everything else is per requirement, because a gate nobody can live with
gets worked around. A legacy report stays readable as `producer_asserted` with
every identity indeterminate, and **APEX never fills a missing field in from
the project reading the report** — which is why there is no
`apex evidence migrate`. Read
[ADR 0027](Documentation/decisions/0027-evidence-trust-model.md) and
[Documentation/certification/evidence-migration.md](Documentation/certification/evidence-migration.md)
before writing a sentence about what an envelope establishes.

A check belongs in `ApexSwift` or `ApexKotlin`. So does an ecosystem-specific
rule. Nothing in `ApexCore`, `ApexVerification`, `ApexSentinel`,
`ApexPerformance`, `ApexEcosystem` or `ApexBenchmark` may learn about a
specific language, and a new ecosystem is a new target plus one line in
`Sources/ApexCLI/Adapters.swift` — which composes both the adapters and the
rule registry. Do not walk the filesystem inside a check or a rule: discovery
runs once, and a second walk is how a source file gets counted twice. A rule
reads files through the `ProjectFileReader` its context gives it, which is
bounded and refuses anything outside the project root.

## Before you say it works

- `swift build` clean, `swift test` green, with the executed count quoted. Be
  precise about which count: Swift Testing's summary counts **registered**
  tests, so `N tests passed` with four Kotlin toolchain tests excluded by
  `.enabled(if:)` means N registered and N minus 4 executed. Quote both.
- For a change to Sentinel, to the performance engine, to the design engine or
  to the capability engine, `./scripts/mutation-tests.sh` as well. **It mutates
  a disposable copy of the tree under `.build/mutation`, never this
  repository**, so a killed run cannot contaminate the working tree or the
  binary — which it did in Round 12. `--resume` continues an interrupted sweep
  against the same candidate, and `./scripts/mutation-isolation-controls.sh`
  is the gate that proves the isolation. It breaks
  each of eighty-four guards, in fifteen categories, and fails if the suite
  does not go red. **The breakdown by area is derived, not written here**:
  `./scripts/mutation-tests.sh --categories` assigns every control to the
  harness's own section header and counts them, and `check-figures.sh`
  reconciles the category counts against the control count, so a control under
  no header is named rather than silently omitted. The fourteen-way breakdown
  this paragraph used to carry was wrong for three of its areas for two rounds.
  Count the controls with `./scripts/mutation-tests.sh --list | wc -l` rather
  than from this sentence; a `grep -c 'if selected '` now counts the harness's
  own machinery too and answers 86. `./scripts/check-figures.sh`
  derives that count and seven other documented figures from the code and fails
  when one moves. It is also the thing that caught my own harness reporting
  "caught" while every filter selected nothing, and in Round 04 it refused a
  performance mutation that did not compile, so read its output rather than its
  exit code alone.
- The specific behaviour exercised through the real CLI, not only through a
  unit test. `./scripts/generate-examples.sh` is the fastest way to see the CLI
  surface for real, and it is what caught the status-line, classification and
  grammar defects in this round.
- A claim about the environment checked with `apex doctor`, not assumed.
- Any limitation stated plainly.

If a gate has never failed, make it fail once before trusting it. The
zero-test rule has a documented negative control in
[building.md](Documentation/development/building.md#negative-controls); use the
same approach for a new gate.

## Skills

Eleven, each a directory with `SKILL.md` carrying YAML frontmatter with `name` and
`description`, which is the installed skill layout. `apex agent install` writes
them into whichever directory the client reads, from `Skills/` rather than from
the binary, so there is one copy to edit:

- `Skills/apex-verification/` — discovering, verifying, auditing and
  benchmarking a Swift or Kotlin project.
- `Skills/apex-design/` — the design system: tokens, contrast, contracts,
  exports and visual evidence, with the automated half kept separate from the
  human one.
- `Skills/apex-ecosystem/` — native platform capabilities, the ten evidence
  levels, the capability policy, declared on-device models, and authorization
  as the thing that actually judges privacy.
- `Skills/apex-certification/` — the release gate: artifact inspection without
  extraction, the seven outcomes, waivers, and the sentences that must not be
  written about a pass.
- `Skills/apex-master/` — which skill to load, the seven engineering modes, and
  the sentences to refuse to write.
- `Skills/apex-sentinel/` — the rule engine: eight outcomes, evidence quality,
  the gate, baselines against suppressions.
- `Skills/apex-performance/` — the host-measurement boundary first, then
  budgets and comparison.
- `Skills/apex-experience/` — interaction and media evidence, and the
  authorization clauses that actually judge privacy.
- `Skills/apex-native/` — mobile engineering judgement, marked *Checked* or
  *Not checked* throughout.
- `Skills/apex-agent/` — the agent layer itself: the context document,
  checkpoints, the eleven MCP tools, the installer.
- `Skills/apex-network/` — HTTP semantics, deadlines and cancellation, retry
  amplification, cache freshness and isolation, stream lifecycle, offline
  queues, transport security, and the deterministic fault simulator.

Install any of them by copying the directory into `~/.claude/skills/`, or run
`apex agent install --claude`.

## Scope discipline

This repository is pre-1.0 and deliberately narrow. Before adding anything, read
`Documentation/decisions/` — several attractive features are already decided
against, with reasons: no dependencies, no plugin system, no LLM client, no
overall score, no runtime adapter discovery. Reversing one of those is a new
ADR, not an edit.

For Sentinel specifically: a rule's worth is its evidence, not its existence.
Fifteen rules with stated limitations beat fifty heuristics, and
[ADR 0013](Documentation/decisions/0013-lexical-source-analysis-boundary.md)
already records which attractive rules were deferred and why — force unwrapping
(`!` is ambiguous without types), concurrency escape hatches (Round 04), and
sensitive logging (needs taint analysis). Do not add a rule that reports a
`potentialRisk` a reader cannot act on, and never weaken a rule to make this
repository's own audit green.

For Velocity and Efficiency: a number APEX did not measure is not reported as
one, and a host measurement is never described as a device, app, frame, battery
or thermal measurement
([ADR 0015](Documentation/decisions/0015-host-process-measurement-boundary.md)).
APEX ships no budgets for anybody's project; this repository's own sixteen were
derived from two measured runs, and the derivation and its confounds are in
[Documentation/performance/measurements.md](Documentation/performance/measurements.md).
Do not quote the −45.9% that `apex benchmark compare` printed for the audit
benchmark as the effect of the change: about half of it was the machine being
faster that afternoon, which that file explains and quantifies.

Three things are specifically not wanted next: a Rust, Go or TypeScript adapter
(two implementations are not enough experience to generalise the contract), an
Android or KMP check (both are discovered and verified not at all, and a
placeholder that returns success would be the worst possible change), and a
pinned container digest invented from a local image id (this host cannot
produce a registry digest; see ADR 0010).

## The playbooks and the reference application

Three playbooks in `Documentation/playbooks/`: a social feed, short-form video,
a fitness and health session. Load **one**. They are documents over existing
commands — no playbook runtime, no `apex playbook`, no new module — and the two
mistakes to avoid are putting a number in one that APEX would not measure, and
reading sections 11 and 13 (what needs a device, what it cannot establish) as a
disclaimer rather than as the reason the rest can be trusted.

`Fixtures/ReferenceApplication` is Trailmark, an invented activity tracker
declaring all of it at once with eight documented defects, and
`scripts/reference-candidate.sh` materialises the correction.
`Documentation/engineering/reference-application.md` records what eleven
commands reported before and after, and
`Tests/ApexTests/ReferenceApplicationTests.swift` asserts every figure in it.
**It is not a model project**: nine of its files are deliberately wrong.

Round 09 added no module. It found five defects in APEX by using APEX, four of
them in paths that had unit tests and had never been run through the CLI: three
`certify gate` report readers looking for keys no command writes, a
`performance_budgets` requirement with no flag to supply its evidence, an
`Info.plist` array key matched on presence rather than on its members, a
trace-derived budget refused at load, and a reproducibility gate that went red
on elapsed real time. The lesson that generalises is the fourth bullet of
"Before you say it works": a unit test is not the CLI.

**A gate reads reports the caller names.** `apex certify gate` runs none of the
engines it judges: `--audit-report`, `--design-report`,
`--accessibility-report`, `--performance-report` and `--capability-report` are
paths, with no signature and no chain of custody, and a clean report for a dirty
tree passes. What is enforced is the recorded path,
`maximumEvidenceAgeHours` against the file's modification time, and
`source_correspondence` requiring a clean tree. Nothing in the agent layer can
reach any of it. Read
`Documentation/agent/security-review-round-09.md` before writing a sentence
about what a certification proves. Every report path resolves against the
**working directory**.

**An evidence age bound plus a committed timestamp is a time bomb.** A candidate
document with a fixed `recordedAt` passes a 24-hour bound on the day it is
written and fails the day after, with nothing in the repository having changed —
which is how `Examples/certify-gate-production.txt` flipped from PASS to FAIL
between rounds. Both the capture script and the candidate materialiser now stamp
the timestamps at the moment of the cut, each with a guard that fails when the
rewrite matches nothing.

**The agent layer needs `Skills/` on disk.** From a checkout that is invisible;
from a downloaded binary, `apex agent install`, `uninstall`, `status` and the
skills half of `doctor` all fail. That is a packaging requirement, recorded in
`Documentation/certification/apex-cli-policy.md`, not a reason to embed the
skills in the executable — which would be an ADR.
