# Changelog

All notable changes to APEX are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and APEX uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

While APEX is below 1.0, the CLI surface, the configuration schema and the
evidence schema may change between minor versions. Each schema carries its own
version number and refuses input it does not understand.

## [0.2.0] - 2026-12-08

Twelve rounds of work, all unreleased: the universal foundation that made APEX
more than a Swift tool, APEX Sentinel, the policy engine built on it, APEX
Velocity and Efficiency, the measurement engine beside both, APEX
Experience, which reads interaction evidence APEX did not record, APEX
Design, which reads the design system a project declares, APEX Ecosystem
and Intelligence, which read what a project declares about its native
platform integrations and its on-device models, APEX Certification, which
judges whether a build is allowed out, and the APEX agent layer, which hands
all of it to a coding agent without letting one run anything, one round
that added nothing and used all of it on an application instead, and one that
added nothing either and turned APEX's own gates on APEX.

### Fixed — release certification (P0)

**One verification evidence resolution, for every consumer.** `apex audit` and
the MCP `apex_audit_project` tool disagreed about `policy.missing-verification`
on the same tree, from the same binary, at the same moment: the CLI read
`passed`, the tool read `not_executed` and printed *"2 verification checks are
required but no evidence exists"* about a directory holding six readable runs.
The cause was two resolutions rather than one — the CLI passed the latest
bundle unconditionally, the agent layer passed it only when current, and the
withholding was invisible to the rule, which could only report the absence it
had been given. Two defects sat underneath: a required check recorded as
*failed* in a stale run was hidden from the agent layer entirely, and a `try?`
collapsed never-verified, unreadable and belonging-to-another-project into one
indistinguishable `nil` at all four call sites.

`VerificationEvidenceResolution` now carries the availability, the freshness,
the bundle and the reason, and one resolver in `ApexReporting` serves the CLI
and both agent entry points. No new dependency edge: fifteen layers and 143
forbidden edges, unchanged.

`policy.missing-verification` is version 2, because its meaning changed:
**evidence that is not current can condemn but cannot absolve.** A recorded
failure is a finding whatever the revision; a recorded pass is `inconclusive`
unless the run records the revision the tree is checked out at; an unreadable
or foreign run is `inconclusive` with the reason named, so corrupting the
evidence file or dropping another project's run beside it cannot make a
required check read as satisfied. This repository's own audit therefore reports
33 rules clean rather than 34, and still passes its gate.

Twelve regression tests over six evidence states. The rule at the centre of the
blocker had no unit test at all, which is how two surfaces came to disagree
about it and nothing noticed; one test runs both surfaces over one project and
requires the same outcome *and* the same summary.

**Mutations run in a disposable copy, never in the repository.** An interrupted
mutation run left a planted bypass in a source file and compiled it into the
development binary. The restore was a shell trap, and a `SIGKILL` skips a trap.
Mutations now go to a copy under `.build/mutation`; the repository is mounted
into no container during a run, so a kill at any instant leaves the canonical
tree byte-identical because nothing ever wrote to it, and the canonical tree is
itself the read-only restore reference, so there is no backup to lose. An
abandoned lock discards the copy rather than reusing it, a mutation that fails
to apply is reported rather than counted, a sweep aborts if its source binding
moves, and per-control results make `--resume` continue rather than restart.

`scripts/mutation-isolation-controls.sh` is the gate: 26 assertions, each
breaking something first, including a real container build killed mid-compile.
It found that the harness had been invoking the runner from the wrong directory
— with `RUNNER=env`, as CI uses, every mutation would have sat in the copy
while the test compiled the canonical sources, and **every control would have
been vacuous while reporting normally.**

### Added — gates for figures and for the accounting's own refusals

`scripts/check-figures.sh` derives ten documented structural figures from the
code, manifest and binary and fails when one moves or cannot be derived. It
deliberately does not parse prose, so a figure stated only in documentation is
still unguarded — two were found stale this round by reading, not by any gate.

`scripts/check-accounting-controls.sh` fires all six refusals
`scripts/test-accounting.sh` documents: a missing xUnit record, a record that
does not parse, a run that registered nothing, a clean record beside a non-zero
exit, failures beside a zero exit, and a record whose own attributes disagree.
None had ever been made to fire, and the fourth is not hypothetical — for one
round a red suite reported green through that script.

### Added — the benchmark lane, and the mutation registry derived

`scripts/benchmark-lane.sh` makes the host conditions a gate rather than a
caveat: `loadAverage1m` against a ceiling, `MemAvailable` against a floor, and
disk busy measured from the `io_ticks` delta over a three-second sample. A
reading outside its threshold refuses with exit 2 and names which one, and
records every reading either way. Cold means zero warmup iterations, not cold
page caches, which are privileged on this host and are not dropped. No figure
has been published, because the host has not been quiet.

`scripts/mutation-tests.sh --categories` derives the control registry from the
harness's own section headers — 84 controls in 15 categories — and six headers
were added so that every control sits under exactly one. The fourteen-way
breakdown that CLAUDE.md stated in prose was wrong for three of its areas and
is deleted. `check-figures.sh` gains the category count and a reconciliation of
the category sum against the control count, so a control under no header is
named rather than silently dropped.

### Changed — what each client established

Codex CLI 0.174.0 is no longer configuration-validated only: a session spawned
the server over stdio, discovered the tools and invoked three of them, with
every value cross-checked against the CLI. Stages 2 to 5 of the
model-validation ladder move to yes for Codex, and stage 6 to partly, because
relaying three retrieved values is retrieval and not judgement.

Recorded with it: Codex's `project_doc_max_bytes` defaults to 32768 and
`AGENTS.md` is about 47 KB, so a Codex session silently loads two thirds of the
engineering contract, and the third it drops is the tail, where the limitation
sections are.

### Added — networking and distributed systems

No new module: networking extends `ApexExperience`, because a request is
something an interaction did and the trace format, the byte budget, the
structural validation, the redaction and the clock discipline were already
there. Fifteen targets, fifteen layers and 143 forbidden edges, unchanged
([ADR 0028](Documentation/decisions/0028-network-evidence-boundary.md)).

- **Twenty-four network event kinds** and a `NetworkAttributes` value nested
  under `EventAttributes`. There is no URL, host or query field in it, and
  adding one is an ADR: a query string carries credentials, session tokens and
  identifiers, and a trace is a file that gets committed and pasted into
  tickets. Producers record a path-shaped `endpoint`, a `scheme`, and a
  `cacheKeyDigest` they computed, so a cache-isolation violation names a digest
  and two owner tokens rather than two accounts.
- **Seven contract policies and twenty-six opt-in invariants** on
  `ScenarioContract.network`: HTTP semantics and idempotency, timeout budgets
  and cancellation, retry amplification and circuit breakers, cache freshness,
  isolation and coalescing, stream heartbeat, backoff, resumption and offsets,
  bounded offline queues, and transport security with redirect safety. Every
  field is `nil` or `false` until the project declares it, and an invariant
  nothing declares is never evaluated — which the CLI reports as
  `Evaluated: 0` and says in those words is not a pass.
- **Ten derived metrics** with validated denominators. Latencies pair a
  `request.sent` with the response to its own attempt and summarise
  nearest-rank; an empty denominator is `unavailable` with its reason rather
  than a ratio; a response with no byte count is not counted as zero. The
  producer's own bandwidth estimate is carried as `external_tool` /
  `mobile_application`, which is the only honest label for a figure APEX did
  not derive.
- **Structural validation of network fields** under the existing
  `invalid_network_field` and `missing_resource_id` codes: a response with no
  status, a status outside 100–599, a request with no method, a cache event
  with no key digest, a redirect with no target scheme, a stream event naming
  no stream.
- **A deterministic fault simulator**: a `VirtualClock`, a seeded sequence and
  eleven faults — retry storms, cancellation during backoff, duplicate
  requests with a lost response, stale and cross-user caches, out-of-order
  streams, reconnection loops, queue overflow, redirect credential leakage,
  partition and recovery, and `clean`, which is the negative control and must
  violate nothing. The same fault and seed produce the same bytes.
- **`apex network inspect`, `validate` and `simulate`.** `validate` is a
  filtered view over the same `LifecycleVerifier`, in the shape of `apex
  reliability`, and its document says the invariants outside the view were
  evaluated and are not in it. `simulate`'s exit code is **inverted**: the
  named fault's own violation is the expected result, so a simulator whose
  scenarios have stopped reproducing their defects exits 1 instead of reading
  as clean.
- **`Skills/apex-network/`**, the eleventh skill. Skills are discovered from
  disk, so the installer, `uninstall`, `status` and `doctor` needed no change.
- **`Fixtures/NetworkProject`** declares four contracts and four traces that
  violate nothing, and **`Fixtures/BrokenNetworkProject`** declares the same
  shape and fires twenty-five invariants, 31 audit findings and exit 1. The
  clean one is the control that matters: a contract suite that failed
  everything would be worthless and nothing else in the suite could tell.
- **No new Sentinel rule.** `experience.lifecycle-violation` goes to version 2
  and now reports the network invariants too, which is how a network violation
  reaches `apex audit`. Nothing in the agent layer gained a surface, and it
  still cannot run anything.
- **Ten mutation controls**, 84 in the harness.

### Fixed — four network invariants judged the wrong event

Found by running the new fixtures through the CLI, which is the fourth bullet
of "Before you say it works". All four had unit tests and all four were wrong
about which event answers the question.

- **A total timeout budget ran to an operation's first terminal event**, so the
  failure that caused a retry ended the measurement and no retried operation
  could exceed its budget. It runs to the last one.
- **A stream resumption satisfied every reconnection before it**, so one
  resumption late in a session answered for every drop that had restarted
  delivery. It is bounded by the next drop or reconnection.
- **`requireTerminalEvent` accepted any `stream.interrupted`**, but an
  interruption followed by a reconnection is not an ending: a stream whose
  trace simply stops had said nothing about how it finished. The last recorded
  event must be terminal.
- **The heartbeat window closed at the first terminal event**, so a stream that
  dropped early and then went silent for eighty seconds was never measured.
  Every gap measured is already between two recorded events, so the truncation
  only hid evidence.

Two more, both narrower: a request sent to follow a redirect was judged as a
retry of the 3xx that caused it, which made every redirect-following client
violate `http.retry-after-non-retryable-status`; and a stream resuming *at* the
last offset delivered was reported as a regression, which made every correct
resumption a violation.

### Fixed — the accounting gate named its reason

`scripts/test-accounting.sh` let an unparseable XUnit report out as a Python
traceback. It failed closed, which was the right direction, but the line CI
would quote was a stack trace rather than the fact: "the accounting could not
read its input" and "the counts did not reconcile" are different findings. It
now exits 3 naming the file and the parse error.

### Fixed — evidence integrity (P0)

**A passing report could certify a release it was not about.** `apex certify
gate` read the contents of the reports a caller named and nothing else, so a
clean `apex audit --format json` report from an unrelated project satisfied a
mandatory `security_rules` requirement at the `release_candidate` stage and
exited 0 — with the verdict recorded as `local_execution` for a file the gate
had only opened. Reproduced through the CLI before the correction, and that
reproduction is now `CertifyCLITests.gateRefusesAForeignAuditReport`.

- **An evidence envelope on every report** (`EvidenceEnvelope`, in `ApexCore`):
  producer and version, project and component, source revision and branch, the
  working tree's state, a SHA-256 input identity over a stated input set, the
  configuration and policy identities, the artifact and workload it concerns,
  when the producer says the run happened, whether the run finished, and the
  trust the producer claims. Deliberately **no** payload-digest field: a
  document cannot carry a digest of itself.
- **Seven levels of trust**, orthogonal to the three-case `EvidenceProvenance`
  already serialized in committed candidates: `synthetic`,
  `producer_asserted`, `imported`, `integrity_checked`, `locally_recomputed`,
  `locally_executed`, `authenticated`. A document read from a path cannot
  exceed `integrity_checked`, whatever it claims, and `authenticated` is
  declared and never produced because APEX holds no keys. **A matching digest
  proves correspondence with an expected digest, not the authenticity of the
  producer** ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
- **Identity binding per requirement**, except `project` and `payload`, which
  bind at every stage. A mandatory requirement with no declared
  `minimumEvidenceTrust` gets a floor of `imported`, so a fixture or a bare
  producer claim cannot satisfy one by default.
- **A bounded, deterministic input identity**: SHA-256 over the canonical
  manifest of discovered sources, manifests, lockfiles, configuration files and
  `.apex/*.json`, with files that look like secrets excluded and the reason
  recorded. No file's contents reach a report, and a truncated inventory says
  it is truncated rather than reading as a complete snapshot.
- **`apex evidence inspect` and `apex evidence validate`**: what a report is
  about, and whether it is evidence about this project. `validate` exits 1 when
  it is not.
- **Twelve substitution tests**, one per way the brief enumerates, plus four
  properties they rest on, in `Tests/ApexTests/EvidenceSubstitutionTests.swift`.
- Legacy reports stay readable and are classified as legacy:
  `producer_asserted`, every identity indeterminate, and the remedy stated.
  **APEX never fills a missing field in from the project reading the report**,
  and there is no `apex evidence migrate` for the same reason
  ([Documentation/certification/evidence-migration.md](Documentation/certification/evidence-migration.md)).

### Added — reliability and observability

No `ApexReliability` module. `ScenarioContract`, `OperationContract` and
`LifecycleVerifier` already modelled operations, cancellation, duplicate
completion and resource ownership, so this extends them.

- **Eight reliability event kinds** — `operation.timed_out`,
  `operation.retried`, `persistence.began` / `committed` / `interrupted`,
  `checkpoint.recorded` / `restored` — and five fields: `failureCategory`,
  `attempt`, `deadlineNanoseconds`, `recordID`, `idempotencyKey`.
- **`RetryPolicy`, `DeadlinePolicy` and `PersistenceContract`**, every field
  unset until an owner declares it. APEX ships no retry count, no backoff
  curve, no jitter factor, no deadline and no availability objective.
- **Thirteen invariants**, all opt-in: retry budget, a budget spent in silence,
  a retry after a category the policy excludes, decreasing and
  below-minimum backoff, a missing idempotency key, a duplicate side effect, a
  deadline exceeded, a deadline nothing enforces, a durable write with no
  terminal event, an interruption nobody recovered from, a duplicate commit,
  and one record written under two accounts.
- **Seven metrics with validated denominators.** The success and cancellation
  ratios share one denominator and an operation still in flight is in neither
  term; an empty denominator is `unavailable` with the reason named, never
  zero. Attempts are read from the `attempt` field, never counted from
  repetitions a byte budget may have dropped.
- **A real durable-write recovery test**
  (`Tests/ApexTests/DurableWriteRecoveryTests.swift`): files written in a
  temporary directory, a write interrupted part-way, and recovery judged from a
  trace that code actually recorded. It establishes nothing about power loss
  and says so in the trace it writes
  ([Documentation/reliability/limitations.md](Documentation/reliability/limitations.md)).
- **`swift.concurrency`**: the real compiler with `-swift-version` and
  `-strict-concurrency=complete`, under a **recorded** language mode, refusing
  to report at all unless a negative control has shown the mode took effect.
- **`apex reliability inspect` and `apex reliability validate`**, the latter a
  reliability-only reading of the same engine, in its own JSON type so it
  cannot be mistaken for the whole verification.
- **Twelve new mutation controls**, 74 in all.

### Added — application engineering

Round 09 added no module and no engine. It used what the previous eight rounds
built, end to end, on a project APEX had never seen, and fixed what that broke.

- **Three engineering playbooks**, in `Documentation/playbooks/`: a social
  feed, short-form video, a fitness and health session. Documents, not a
  runtime: there is no `apex playbook` command, no new target and no new
  document format. Each names the decisions specific to its shape, the
  contracts to declare, the commands that judge them, what needs a device, and
  what it cannot establish.
- **`Fixtures/ReferenceApplication`** — Trailmark, an invented activity tracker
  declaring an architecture policy, a design system, three lifecycle contracts,
  five capability declarations, three budgets and three release stages at once,
  with eight documented defects. `Fixtures/ReferenceApplicationCorrection/`
  holds the twelve-file correction and `scripts/reference-candidate.sh`
  materialises it. Every defect is corrected by changing behaviour: no rule
  disabled, no requirement removed, no budget raised, no contrast standard
  lowered.
- **`Tests/ApexTests/ReferenceApplicationTests.swift`**, ten tests driving the
  whole pipeline through the real CLI, so
  `Documentation/engineering/reference-application.md` cannot drift from the
  binary.
- **`--performance-report <path>`** on `apex certify gate`, which the
  `performance_budgets` requirement needed and never had.
- **`traceDerivedBenchmark`** on a performance budget: a budget on a scenario
  measured by `apex experience measure` names no executable, and without this
  the documented workflow was refused at load.
- **`anyOf:` on a capability signal**, so an array-valued configuration key is
  matched on its members rather than on its presence.
- **`DecodingDiagnostic` in `ApexCore`**, one error describer used by all eight
  document loaders.
- **`Documentation/agent/model-validation.md`**: the seven stages between "the
  configuration parses" and "a model completed an engineering task", which of
  them this repository has established, and the exact instructions and prompt
  for the ones that need a session the owner authorizes. Stages 3, 4, 6 and 7
  are unverified and the Round 09 verdict carries them as conditional.
- **`Documentation/agent/security-review-round-09.md`**: ten concerns reviewed
  against behaviour, with `apex certify gate` trusting the reports its invoker
  names stated as the workflow's weakest point.
- **`Documentation/engineering/commercial-pilot.md`**: a plan for adopting APEX
  on one authorized commercial repository. Nothing in it has been executed and
  no external repository was read.
- **`Documentation/engineering/developer-experience.md`**: the measured cost of
  every command, the context document's byte count, and the adoption friction
  that was found and what was done about each piece of it. No token figure is
  claimed anywhere, because APEX ships no tokenizer.

### Fixed — using APEX on a project it had never seen

Five defects, four of them in paths that had unit tests and had never been run
through the CLI.

- **Three of four report readers in `apex certify gate` looked for keys no
  command writes**, so `security_rules`, `design_checks` and
  `accessibility_evidence` could only ever report that the checks they name
  established nothing. All three now read what `--json` actually produces.
  `accessibility_evidence` also distinguishes a requirement needing a device
  (`unsupported`) from a failure (`failed`).
- **`performance_budgets` was declarable with no way to supply its evidence.**
  `--performance-report` was added. A report holding only advisory budgets
  gates nothing and now reports `not_executed` rather than passing.
- **An `Info.plist` key matched a capability signal whatever its array
  contained**, so `UIBackgroundModes: [processing]` reported
  `apple.user-notifications`. Under a `prohibited` policy that over-report would
  have failed a gate for a capability the document does not declare.
- **A performance budget on a trace-derived scenario was refused at load**, so
  the documented interaction-measurement workflow could not be used.
- **`scripts/generate-examples.sh --check` went red on elapsed real time.** A
  captured "recorded N hours ago" figure grew against a fixture's fixed
  timestamp, so the reproducibility gate failed roughly every half hour,
  including on the commit that regenerated it. The elapsed figure is normalized
  like a duration; the bound and the FAIL it produces are kept exactly as
  captured.

### Changed

- **Every report path on `apex certify gate` resolves against the working
  directory**, the same as `--output` writes it and the same as
  `apex experience validate --file` reads it. It previously resolved against the
  project root, which is a second rule for file paths in one CLI. Every
  documented example runs from the project root, where the two coincided.
- **A malformed document names its field.** Six of eight loaders printed
  Swift's own `DecodingError` dump, with no file path and no searchable field
  name; all eight now report `.apex/design.json is malformed:
  components[1].states[0] is not a Dictionary<String, Any>`, with an array
  index rendered as a subscript rather than as the prose "Index 1".
- `scripts/mutation-tests.sh` breaks sixty-two guards, up from fifty-seven: the
  five new controls cover each report reader a gate depends on, the trace-derived
  budget and the capability signal's array matching.

### Added — the agent layer

APEX works with no AI, no API key, no account and no network. This round makes
its evidence reachable from a coding agent, and the design question it answers
is not "which tools shall we expose" but "what must the server be incapable
of".

- One new target, `ApexAgent`, depending on `ApexCore`, `ApexDiscovery`,
  `ApexSentinel`, `ApexPerformance`, `ApexExperience`, `ApexDesign`,
  `ApexEcosystem`, `ApexCertification` and `ApexReporting` — and on neither
  `ApexVerification` nor `ApexBenchmark`, and on neither ecosystem adapter.
  **Nothing an MCP client can reach is able to build, test or benchmark
  anything**: the types that spawn a process are not in the module, so there
  is no tool to disable and no flag to leave off
  ([ADR 0023](Documentation/decisions/0023-agent-authorization-boundary.md)).
  Fifteen targets now, and `.apex/config.json` declares fifteen layers and 143
  forbidden edges, both derived from the manifest rather than hand-written.
- A local MCP server over stdio, `apex mcp serve`, implementing the subset
  APEX needs — `initialize`, `notifications/initialized`, `ping`,
  `tools/list`, `tools/call` — with **no new dependency**. Revisions spoken:
  `2025-11-25`, `2025-06-18`, `2025-03-26`, `2024-11-05`. The revision
  published as current on 2026-07-28 removes the handshake and is recorded as
  known and not supported rather than claimed
  ([ADR 0022](Documentation/decisions/0022-mcp-protocol-subset.md)).
- Eleven read-only tools: project inventory, engineering context, rule list,
  rule explanation, project audit, latest verification, performance evidence,
  release blockers, checkpoint, one bounded evidence reader and a capability
  statement. No execution tool, no write tool and no generic file reader. The
  one tool that takes a path opens only `.json` documents under `.apex/`.
- `apex context`, the engineering context document. Evidence freshness is
  decided by **revision**, never by the path the evidence sits at: `current`,
  `stale_revision`, `revision_unknown` and `absent`, and only `current`
  reports itself as current. Size is measured in bytes and characters by
  encoding the document; there is no token count, because APEX ships no
  tokenizer. A byte budget records every omission with the command that
  retrieves it, and **a critical or high finding is never dropped** — when
  they alone exceed the budget the document goes over budget and says so
  ([ADR 0024](Documentation/decisions/0024-agent-context-engine.md)).
- `apex checkpoint create|inspect`, a structured handoff: the revision, the
  objective, what ran, what is still failing, what this host cannot do, the
  owner's decisions. Not a second source of truth, not a transcript — no
  prompt is ever stored, because a prompt can carry a credential — and not an
  authorization
  ([ADR 0025](Documentation/decisions/0025-engineering-checkpoints.md)).
  Uncommitted changes are counted only when the caller supplies a count, and
  attributed to nobody.
- `apex agent install|uninstall|status|doctor` for Claude Code and Codex CLI.
  A file APEX did not write is never overwritten: `.mcp.json` is merged key by
  key, `config.toml` gets one delimited block appended and no TOML is parsed,
  and anything else is a conflict the install refuses to write through. There
  is no `--force`. Uninstall removes only files whose bytes are still the bytes
  APEX wrote. **No credential is read or written**, which is why user-scope MCP
  registration for Claude Code is a command APEX prints rather than a file it
  writes
  ([ADR 0026](Documentation/decisions/0026-agent-installation.md)).
- Ten skills under `Skills/`, one canonical `SKILL.md` each, installed to
  whichever directory the client reads: `apex-master`, `apex-verification`,
  `apex-sentinel`, `apex-performance`, `apex-experience`, `apex-design`,
  `apex-ecosystem`, `apex-certification`, `apex-native`, `apex-agent`.
- `.claude-plugin/plugin.json`, so the repository is also a local Claude Code
  plugin. `claude plugin validate .` reports `success: true` on 2.1.337 with
  no errors and no warnings.
- `scripts/mcp-conformance.py`, an independent client that drives the real
  binary over stdio: 32 checks covering the lifecycle, negotiation with an
  unsupported revision, every error code, malformed input, an oversized
  message and recovery from it, eight hostile paths, standard-output purity
  and clean shutdown. It is APEX's own client and says so.
- `scripts/apex-mcp.sh`, the container wrapper with standard input attached,
  because the binary built in the pinned container cannot run on this host.
- Seven new mutation controls, 57 cumulatively: root confinement removed,
  execution allowed by default, owner configuration overwritten, stale
  evidence marked current, critical findings dropped to fit a budget, release
  blockers hidden, and MCP output contaminated by terminal text.

### Fixed — the agent layer

- An oversized request desynchronised the stdio stream: the reader handed the
  server a 1 MiB prefix, the server refused it by byte count, and the
  remainder of the line was then read as the next message — so one oversized
  request produced a refusal plus a parse error, and every later response was
  answered against the wrong request. The reader now discards to the next
  delimiter. Found by APEX's own conformance client, not by reading the code.

### Added — APEX Certification

A release gate over evidence. It answers one question — is this build allowed
out? — and it is not a build service.

- One new target, `ApexCertification`, depending on `ApexCore`,
  `ApexDiscovery`, `ApexSentinel` and `ApexEcosystem` — and on neither
  `ApexVerification` nor `ApexBenchmark`, so an artifact is inspected and a
  release gated by code that cannot spawn a process. Fourteen targets now, and
  `.apex/config.json` declares fourteen layers and 125 forbidden edges, both
  derived from the manifest rather than hand-written
  ([ADR 0021](Documentation/decisions/0021-certification-module-architecture.md)).
- `apex certify plan|inspect|import|gate|report`. `gate` is the only one that
  judges; `report` renders the same verdict and exits 0.
- A versioned release-candidate schema: one build, its tests, its artifacts,
  its signature, its runtime composition, its source revision. Every default
  is the weakest reading rather than the convenient one — an omitted build
  outcome is `not_executed`, an omitted digest is `absent`, an omitted
  signature state is `verification_unavailable` — so an absence never decodes
  into a pass.
- A release policy with four stages and **no inheritance**: `development`,
  `internal_testing`, `release_candidate`, `production`, each declaring its own
  requirements from a list of eighteen. A mandatory requirement needs a
  rationale, and a stage with no requirements cannot pass.
- Seven certification outcomes, five of which are not a pass. `unsupported`
  ("run this on a machine that can") and `not_executed` ("run this") are
  deliberately separate, and both fail a mandatory gate — so on a host without
  Xcode, a device and a signing tool, an Apple `production` gate cannot pass.
- Explicit, scoped, time-bounded waivers, applied **after** a requirement is
  judged and only to a result that did not pass, so the record always carries
  what the outcome would have been, who approved it and when it expires. A
  waiver for a requirement its stage does not declare, or scoped to another
  stage, is refused at load.
- Artifact inspection for `.ipa`, `.xcarchive`, `.app`, `.apk` and `.aab`,
  which **extracts nothing, executes nothing and writes nothing**: the reader
  parses the ZIP central directory and reads stored entries at bounded offsets,
  which removes traversal, symlink writes and zip bombs structurally rather
  than by a check. Thirteen archive defects are reported anyway, and an
  artifact carrying any of the twelve blocking ones is inventoried in full with
  its contents not read.
- A Mach-O reader for architectures, file type, platform and minimum OS
  version, which reads no symbol, no code-signature blob and no entitlement.
  An architecture is not a platform.
- Eight signature distinctions kept separately, with `permissionSource`
  (`signed_artifact` / `source_file` / `not_read`) carrying the one that
  matters most. No private key is read, no certificate created, no signing
  setting changed, no store credential requested, nothing uploaded and nothing
  submitted.
- Three binary formats deliberately not decoded — DEFLATE, binary property
  lists, and binary or protobuf `AndroidManifest.xml` — each with a stated
  consequence and a named owner tool (`plutil -convert xml1`,
  `aapt2 dump badging`), rather than a guessed parser producing a confident
  `android:debuggable` that can be wrong.
- `apex certify plan`'s seventeen native verification steps, each with its
  blocker, its owner action, its commands, an estimated download size and
  whether it costs money. Nothing is installed, downloaded or dispatched.
- Build provenance: lockfile digests, a source revision, a dirty-tree flag that
  is not `false` when it is absent, and project-relative paths so a candidate
  attached to a pull request does not carry its author's filesystem layout.
- `Fixtures/ReleaseCandidateProject`, which passes `internal_testing` on
  portable evidence and fails `production`, and
  `Fixtures/BrokenReleaseCandidate`, which fails every requirement its stage
  declares, each for a different reason.
- Six documentation pages under `Documentation/certification/`, a fourth skill
  in `Skills/apex-certification/`, and ten new mutation controls on the ways
  somebody could make the gate approve a release it has no evidence for.

### Fixed

- **Terminal escape injection**, recorded in Round 06 as an open defect on the
  reasoning that a sanitizer at the output boundary cannot tell an escape APEX
  wrote from one a project name carried in. That reasoning was right about the
  output boundary and wrong about the conclusion: `TerminalLine` moves the
  separation into the type system, exactly as `MarkdownLine` always did. A
  literal in a renderer's own source is structure, every interpolated value
  goes through `SafeText.plain`, and `TerminalLine.styled` is the only function
  in the codebase that emits an ANSI sequence — applied to a value it has
  already sanitized, which is what makes `--no-color` safe by construction. A
  project name can no longer clear the screen, move the cursor over a count,
  query the cursor position, write the clipboard, open a hyperlink, retitle the
  window or reorder a line.
- **`XMLReader` refused every real Apple property list.** A `<!DOCTYPE>`
  declaration — which Apple's own plist DTD line is — was not skipped, so
  parsing failed on a document shape that is the norm rather than the
  exception. A DOCTYPE with no internal subset is now skipped; one with an
  internal subset (`[`) is still refused, because that is where `<!ENTITY>`
  lives and the XXE and billion-laughs refusals depend on it. Latent since
  Round 06, because no fixture carried the declaration; three now do.
- **Test accounting.** `scripts/test-accounting.sh` reconciles registered,
  executed, skipped, failed and errored counts from the toolchain's own
  `--xunit-output`, naming the source of each, rather than from a transcript
  where XCTest prints `Executed N tests` three times per suite.
- A certification gate that trusted a declared artifact digest, accepted a
  test record reporting zero executed tests, and reported "no report was read"
  as `incomplete` rather than `not_executed`. All three are now the honest
  answer, each with a mutation control.

### Added — APEX Ecosystem and Intelligence

Native platform capability inventory for Swift and Kotlin projects, an
explicit capability policy, declared on-device model evidence, and
authorization as a lifecycle contract.

- One new target, `ApexEcosystem`, depending on `ApexCore`, `ApexDiscovery`,
  `ApexSentinel` and `ApexPerformance` — and, like `ApexSentinel`, on neither
  `ApexVerification` nor `ApexBenchmark`, so a capability is detected, a policy
  evaluated and a model document validated by code that cannot spawn a process
  or reach a network
  ([ADR 0019](Documentation/decisions/0019-ecosystem-module-architecture.md)).
  Thirteen layers and 105 forbidden edges, generated from the manifest.
- Ten capability evidence levels, of which exactly three are reachable by
  reading files. Each level's description says what it does not mean, and **a
  portable ecosystem PASS does not establish native integration readiness**.
- Forty-one capability descriptors: twenty-one Apple, twenty Android. The
  Android catalogue is written in Android's own terms, with WorkManager,
  Credential Manager, Health Connect, Glance and AppSearch having no Apple
  equivalent.
- **No minimum OS version, API level or SDK requirement for any capability.**
  Each descriptor carries the vendor's documentation URL and a limitation
  saying APEX states none.
- `.apex/capabilities.json`: explicit `required` / `optional` / `prohibited`
  with no default, a rationale required for the first and third, and nine
  outcomes. A required capability with no evidence cannot pass; an unknown
  capability id stays unknown; an unreadable document makes absence
  inconclusive rather than established. All three fail the gate.
- `.apex/intelligence.json`: declared model identity, version, format,
  artifact, runtime, schema, privacy boundary, workloads and fallback. The
  artifact's byte count is compared with the file on disk; a declared SHA-256
  is validated for shape and never recomputed; **no model format is parsed, no
  model is loaded and none is run**
  ([ADR 0020](Documentation/decisions/0020-intelligence-evidence-boundary.md)).
- Eight imported intelligence metrics, all `external_tool` /
  `mobile_application`, and **deliberately no accuracy, precision, recall or F1
  metric**.
- Three authorization invariants in `ApexExperience` —
  `authorization.use-without-grant`, `authorization.use-after-revocation` and
  `authorization.grant-owner-mismatch` — with an `authorization` event
  category and an opt-in `AuthorizationPolicy`. Twenty-seven invariants now.
- `apex ecosystem list | inspect | validate` and
  `apex intelligence inspect | validate`. `inspect` judges nothing and exits 0
  while saying how many declarations would fail; `validate` is the gate.
- Three Sentinel rules, none mandatory, all reporting `skipped` on a project
  that declares no policy — which includes APEX's own repository.
- Three fixtures: a clean Apple project, a clean Android project, and one that
  fails every way a capability policy and a model document can.
- Nine mutation controls, forty in all, each run and each red before the guard
  was trusted.
- Eleven deterministic captures, generated from the binary.

### Fixed — Markdown report injection

Every string in an APEX report comes out of the inspected project, and
Markdown reports are routinely attached to pull requests. None of that text was
escaped, so a committed file path, a rule message, a trace producer's note or a
capability rationale could introduce a link, a table column, a code fence, raw
HTML, or an invisible bidirectional override that makes a path read as its
reverse.

Every Markdown renderer now accumulates `MarkdownLine`, which cannot be built
from a `String` variable: literals in the renderer's own source are structure
and pass through, while every interpolated value is escaped. Control
characters, the line and paragraph separators, the zero-width characters and
the bidirectional overrides are removed; the inline metacharacters are
backslash-escaped; and `<`, `>` and `&` become HTML entities, which no renderer
can read as the start of a tag.

**This does not make a report safe to render**, and the threat model says so.
It makes APEX unable to introduce structure. Terminal ANSI injection is a
separate problem the same fix does not solve and is recorded as an outstanding
defect: use `--json` or `--no-color` for input you do not trust.

Two smaller defects were found while testing it. A CRLF is one Swift
`Character`, so it fell through the control-character filter and was dropped
rather than folded to a space, which could merge two values into one token. And
three table cells built their backticks inside an interpolated string, so the
escaping turned them into visible backslashes.

### Added — APEX Design

Design-system verification for Swift and Kotlin projects. Tokens, contracts,
native exports, screenshot evidence and a human review workflow, with the
automated half kept strictly apart from the judged half.

- One new target, `ApexDesign`, depending on `ApexCore`, `ApexDiscovery`,
  `ApexSentinel` and `ApexExperience` — so the contrast calculator and the
  accessibility standards are reused rather than reimplemented, and a design
  system is parsed, resolved, audited, exported and compared by code that
  cannot spawn a process
  ([ADR 0017](Documentation/decisions/0017-design-module-architecture.md)).
- A DTCG 2025.10 subset: ten token types, group type inheritance, whole-value
  aliases, composite typography, shadow and border values, `$extensions` kept
  verbatim and never interpreted. Three types are recognised and refused by
  name rather than guessed at.
- Deterministic resolution with cycle detection, a bounded alias chain, a
  provenance for every value, and sixteen diagnostic codes. **A token APEX
  could not resolve has no value**: nothing defaults to black, white, zero or
  an empty string, and the resolution reports `partial` rather than `complete`.
- Themes, per-platform overrides, and units that never convert. `pt`, `dp`,
  `sp`, `px` and `rem` are comparable only with themselves.
- Twelve checks, every one opt-in: token resolution, protected brand tokens,
  declared colour-pair contrast against three WCAG 2.2 standards, typography
  contracts, platform unit compatibility, spacing rhythm, declared touch
  targets against four standards, the icon registry, required component
  states, flow graphs with their recovery destinations, nominal motion policy
  and screenshot evidence. A project that declares nothing gets
  `not_applicable`, which is not a pass.
- A defect and an observation are different things. An off-grid spacing token,
  a theme overriding a brand colour, a component with no named state owner, a
  motion declaration silent about reduced motion and an Apple Dynamic Type
  claim a point value cannot establish are observations, and never fail a
  command.
- Five export targets — Swift, SwiftUI, Kotlin, Compose and JSON — opt-in and
  written only to a directory you name. Identifier collisions are refused
  rather than renamed, literals and comments are escaped (including Kotlin's
  `$` interpolation, `*/`, control characters and bidirectional overrides), a
  unit the target's platform does not have is excluded with its reason, and an
  existing file without APEX's generated header is never overwritten. **Only
  the plain Swift target is compiled**, by the real `swiftc`, in this
  repository's own suite; every other target says in its own header that it has
  never been compiled here.
- A portable screenshot-evidence model. APEX captures nothing and decodes no
  image: a record is validated for internal consistency, and a comparison is
  capture metadata — twelve named incompatibility reasons — plus the SHA-256 of
  the bytes. A pixel difference is not a regression and does not fail the
  command; an incompatible pair does. `--pixel` reports
  `pixel_comparison_unsupported`
  ([ADR 0018](Documentation/decisions/0018-visual-comparison-boundary.md)).
- A structured human visual review: thirteen dimensions, four verdicts, a named
  reviewer required, an empty observation refused, an unassessed dimension
  recorded as unassessed — and **no score, no weighting and no aggregate
  anywhere**, which a test asserts.
- `apex design inspect | tokens validate | tokens resolve | audit | contrast |
  export | compare | report`, with terminal, JSON and Markdown output, and
  every path project-relative and confined to the project root once symlinks
  are resolved.
- Twelve Sentinel rules, one per check, sharing one parse and one resolution
  through the analysis cache, with baselines, suppressions and fingerprints
  like any other rule. All twelve report `not_applicable` on APEX itself, which
  declares no design system.
- Eighteen documentation pages and six advisory product-shape playbooks, two
  ADRs, an agent skill, eight new mutation controls, and three synthetic token
  graphs measured for what resolution, audit and export actually cost.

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

[0.2.0]: https://github.com/
[0.1.0]: https://github.com/
