# Threat model

APEX runs on a developer's machine and reads, and sometimes builds, projects
that it did not write. This document states what it defends against, what it
does not, and where the boundary is.

## Assets

1. The developer's machine and user account.
2. Credentials reachable from it: SSH agent, cloud tokens, environment
   variables, keychains.
3. The inspected project's source, which must not leave the machine.
4. The integrity of APEX's own reports: a report that overstates assurance is
   itself a harm, since people ship on it.

## Trust boundaries

| Input | Trust |
| --- | --- |
| APEX's own code and configuration schema | trusted |
| `.apex/config.json` | semi-trusted: validated, path-constrained |
| The inspected project's file names and contents | untrusted |
| The inspected project's `Package.swift`, plugins, build scripts, tests | untrusted and executable |
| The project's `gradlew`, `gradle-wrapper.jar` and Gradle init scripts | untrusted and executable |
| `.apex/benchmarks.json` | semi-trusted and **executable intent**: validated, path-constrained, and inert without `--allow-benchmark-execution` |
| A benchmark's declared executable and arguments | untrusted and executable |
| A performance report imported with `apex benchmark import` | untrusted data, bounded, never executed |
| `.apex/design.json`, its token documents, its evidence and review records | untrusted data, bounded, path-constrained, never executed |
| Test reports the build wrote (`build/test-results/**.xml`) | untrusted data, parsed with a bounded reader |
| The installed toolchain | trusted; its output is parsed defensively |
| The Swift container image, the host OS, CI actions | trusted, and **inputs to the supply chain** |
| The network | used only by an authorized build that resolves dependencies |

The central rule: **reading is safe, executing is not.** `apex inspect`,
`apex doctor`, `apex audit`, `apex benchmark list`, `inspect`, `import`,
`compare`, `gate` and every `apex design` subcommand never execute anything the
project controls. `apex verify`
and `apex benchmark run` do so only when explicitly authorized, with separate
flags: `--allow-manifest`, `--allow-build`, `--allow-test` and
`--allow-benchmark-execution` are four decisions, not one.

## Threats and what APEX does

### A malicious manifest, plugin, build script or test

A `Package.swift` is a Swift program. A build plugin, a test and an Xcode build
phase all run arbitrary code.

*Mitigation.* `swiftpm.manifest`, `swiftpm.build` and `swiftpm.test` are refused
unless authorized for the run (`--allow-manifest`, `--allow-build`,
`--allow-test`) or in the project's configuration. The default configuration
authorizes none of them. Discovery never evaluates a manifest; declared targets
are reported as unknown until the explicit manifest check runs. Git metadata is
read from `.git` as plain files rather than by running `git`, so a repository
with hostile hook or config settings cannot gain execution during inspection.

*Not mitigated.* Once authorized, the code runs as your user. See
"What is not a boundary" below.

### A malicious Gradle build

Running a Gradle task is strictly more dangerous than running `swift build`.
The build script runs, every plugin it applies runs, Gradle may resolve and
execute code from repositories the project names, and the project's own
`gradlew` downloads and runs a distribution from a URL the project chose.

*Mitigation.*

- `kotlin.gradle.compile` and `kotlin.gradle.test` need `--allow-build` or
  `--allow-test`, which default off.
- **The project's wrapper needs a second, separate opt-in**,
  `verification.kotlin.allowProjectWrapper`, because consenting to run a build
  is not the same as consenting to fetch and execute a distribution the project
  names. Without it APEX uses a host Gradle or reports the wrapper as
  unavailable; it never runs `gradlew`.
- **APEX runs no task you did not name.** `verification.kotlin.gradleCompileTasks`
  and `gradleTestTasks` have no defaults, and `compileKotlin` is not assumed to
  exist. A wildcard task run, or `gradle build`, is not available.
- `--offline` is passed by default, so a build that has a populated cache
  resolves nothing over the network.
- `--no-daemon` is always passed, so no long-lived Gradle process is left
  behind.
- The wrapper's configuration is read as a file: the distribution URL, the
  declared `distributionSha256Sum`, the JAR's presence and size. An `http://`
  distribution fails the wrapper check.
- Inspection never executes `gradlew --version`, which is why the wrapper's
  capability state is `configured` and not `available`.

*Not mitigated, and stated as such:*

- **`--offline` is not an operating-system network sandbox.** It tells Gradle
  not to resolve dependencies. It does not stop a plugin or a test from opening
  a socket.
- **`--no-daemon` does not guarantee that every descendant process has exited.**
  Gradle starts Kotlin compile daemons and test JVMs; APEX's timeout and signals
  reach the direct child, and a descendant can outlive it.
- APEX does not verify the wrapper JAR's contents, only that it exists and its
  size. A declared checksum is not a verified checksum: Gradle checks it when it
  downloads, and APEX downloaded nothing.
- `GRADLE_USER_HOME` is inherited. A build can read and write the caches,
  init scripts and credentials there. APEX records which one was in effect.
- A project-controlled init script in `GRADLE_USER_HOME/init.d` or passed by
  the build runs for every invocation. APEX neither adds nor removes one, and
  does not modify the project's wrapper configuration.

### A hostile test report

Test counts come from XML the build wrote. A report is untrusted data from a
process that may have been compromised, and XML parsers are a classic
exfiltration path.

*Mitigation.* APEX uses its own reader, not a general XML library:

- `<!DOCTYPE` is **refused outright**, so no DTD is read, internal or external.
- Any other markup declaration is refused.
- Only the five predefined entities and numeric character references resolve.
  An undeclared entity reference is an error, not an empty string, so neither
  `file:///etc/passwd` nor a nested expansion has a path to the output.
- Size (8 MiB), depth (32), element count (50 000), attribute count (64) and
  text length (64 KiB) are all bounded; exceeding one aborts the parse.
- Reading does no I/O beyond the one file and makes no network call.
- A malformed document is rejected and named. Its file contributes nothing, and
  the rejection appears in the check's limitations.
- Failure messages are made portable and truncated before they are persisted.

### A stale or borrowed test report

A test report left by an earlier build, or produced by a different task, would
let a run that executed nothing look like a run that passed.

*Mitigation.* A report whose modification time precedes the run's start, beyond
a one-second tolerance for filesystems with second granularity, is **stale**:
it contributes nothing and the executed count stays *unknown* rather than
becoming zero. The same suite appearing in a per-suite file and in a
`testsuites` roll-up is counted once. `skipped` cases are excluded from the
executed count. Gradle's `BUILD SUCCESSFUL` is never read as proof that work
happened; a task reported `UP-TO-DATE`, `FROM-CACHE`, `NO-SOURCE` or `SKIPPED`
did none. Where provenance cannot be established the check is `inconclusive`.

*Residual risk.* JUnit XML carries no run identifier, so modification time is
the only provenance the format offers. A build that writes a report with a
future timestamp would defeat it. Only the configured result directories are
read, which bounds what a confused build can contribute.

### Command injection through paths or configuration

A project directory could be named `; rm -rf ~`.

*Mitigation.* There is no shell anywhere in APEX. Every subprocess is launched
with an executable path and an argument array, passed straight to `execve`.
Bare executable names are resolved against `PATH` by APEX itself rather than by
a shell. The test `noShellInterpolation` passes
`"; rm -rf / $(whoami) \`id\` && echo pwned"` as an argument and asserts it
arrives unchanged.

### Path traversal and symlink escape

A project could contain a symlink to `/` or to `~/.ssh`, or a configuration
could point discovery outside the project.

*Mitigation.* Symlinks are not followed by default. When
`discovery.followSymlinks` is enabled, a link whose resolved target is outside
the project root is refused and recorded. Configuration rejects absolute paths
and any path containing `..` for source roots, exclusions and the evidence
directory. The project root is resolved once, up front.

### Traversal loops

A symlink cycle could make a walk run forever.

*Mitigation.* Each directory's device and inode pair is recorded; an
already-visited directory is not re-entered, and the skip is reported.
`discovery.maximumFileCount` caps the walk regardless, and an inventory that hit
the cap is marked `truncated` so it is never read as complete.

### Unbounded output and pipe deadlock

A compiler can emit hundreds of megabytes. A child writing to a full pipe while
the parent waits for exit deadlocks.

*Mitigation.* Output goes to files, not pipes, so the deadlock is structurally
impossible. Only `maximumCapturedBytes` (1 MiB by default) is read into memory;
the record keeps the true byte count and a `truncated` flag, and a check whose
test output was truncated says its counts may be incomplete.

### Unbounded process creation

One process per source file would fork thousands of compilers.

*Mitigation.* The syntax check runs at most
`verification.maximumParallelProcesses` compilers at once, default 2. Build and
test runs are passed `--jobs` with the same bound and are never run
concurrently with each other.

### A hung tool

*Mitigation.* Every invocation takes a timeout, default 600 seconds. On expiry
APEX sends SIGTERM, waits a grace period, then SIGKILL, and records `timedOut`.
A timed-out test run is `inconclusive`, never `failed` — the project was not
shown to be broken, the measurement was.

### Credential capture and report leakage

Reports get pasted into issues and read by agents.

*Mitigation.* Environment variables are never recorded. Credential-shaped
arguments are replaced with `<redacted>`. Absolute paths are rewritten as
`<project>` and `<home>` in persisted evidence, including inside parsed tool
output. APEX does not read secret files to determine whether they exist.

*Residual risk.* Evidence contains file names, line numbers and compiler
messages, which can include project identifiers. Review before publishing.

### Exfiltration

*Mitigation.* APEX makes no network calls. It has no HTTP client, no telemetry,
no analytics and no update check. It does not install tools or pull container
images. The documented container workflow runs with `--network=none`, and
mounts no SSH agent, no credentials and no Docker socket.

The only operation that needs the network is fetching a project's own
dependencies, which is SwiftPM's work, done by an explicitly authorized build.

### Supply chain

**Supply-chain risk is reduced here, not eliminated.** An earlier version of
this document could be read as the stronger claim; it is not true and this
section replaces it.

*Mitigation.* APEX has no third-party **Swift package** dependencies, so there
is no package graph to compromise and builds resolve nothing. See
[ADR 0002](../decisions/0002-no-third-party-dependencies.md).

*What remains an input, and is trusted:*

| Input | Why it matters |
| --- | --- |
| The Swift compiler and SwiftPM | they build APEX and APEX reports their output as evidence |
| The `swift:6.1` container image, and every layer in it | it is where APEX is built and run |
| The host operating system and its packages | `git`, the C library, the dynamic loader |
| GitHub Actions used in CI | they run with repository permissions |
| The inspected project's own dependencies | an authorized build resolves and may execute them |

*Residual risk, with the specifics measured on this host:*

- **A tag is not a digest.** `scripts/swift-docker.sh` pins `swift:6.1`, a tag
  that moves. `verification.dockerImageDigest` pins an identity, and
  `apex doctor` compares the local image id *and* its registry digests against
  it, reporting `incompatible` on a mismatch.
- A local image id and a registry digest being equal proves nothing either way.
  Under the containerd image store `.Id` *is* the digest of the pulled manifest
  or index, so the two match and the value is pullable; under the classic store
  `.Id` is a config digest, which a registry digest never equals. `apex doctor`
  reads `.Descriptor` and classifies from its media type, and where no
  descriptor explains an equality it reports that the value cannot be
  established as pullable rather than asserting either way. The development
  host's `swift:6.1` is pinned by its verified index digest.
- The digest is verifiable but only obtainable through the mutable tag, so a
  host pulling later may get a different index. `apex doctor` reports that as
  `incompatible`; it cannot prevent it.
- Nothing in APEX verifies the image's signature or provenance attestation.

### Writing into the inspected project

A tool that writes into a project it is inspecting can corrupt the thing it is
measuring, and leaves build output behind.

*Mitigation.* Verification scratch goes to a per-run directory under the system
temporary directory, created with owner-only permissions (`0o700`), and is
removed when the run returns. The only files APEX writes inside a project are
the evidence records and captured output under `reporting.evidenceDirectory`,
which the owner configured, and the configuration `apex init` writes. **An
owner's configuration is never rewritten as a side effect of being read**; only
`apex init --force` replaces it, and it says so.

### Misleading reports

The threat APEX is built around: a tool that says "verified" when nothing ran.

*Mitigation.* The outcome set separates ran-and-passed from did-not-run; the
overall status is the worst outcome rather than an average; there is no score;
zero-test and unparseable runs are `inconclusive`; every check records its
limitations. These rules are enforced by tests, and five of them have been
mutation-tested: authorization, zero-test acceptance, stale-report acceptance,
a passing check that stops running, and per-component source counting. Each
mutation was applied and each was caught by named tests; the table is in
[building.md](../development/building.md#the-five-mutations-and-what-caught-each).

`apex diff` exists for the version of this threat that a single run cannot
see: coverage that quietly shrinks. A check that passed yesterday and does not
run today is reported as a regression, and a smaller failure count is never
called an improvement when the checks that found those failures stopped
running.

### A malicious or hostile benchmark definition

`.apex/benchmarks.json` names commands, in a file a pull request can edit. The
threats and what APEX does about each:

| Threat | What APEX does |
| --- | --- |
| A definition runs something destructive | It is inert until the owner passes `--allow-benchmark-execution`; without it every selected benchmark is recorded as `not_executed`. A mutation check (`unauthorized-execution`) breaks this guard and proves a test goes red. |
| A definition runs a binary from outside the project | An absolute executable path is refused; a relative path that resolves outside the project root is refused; a bare name is resolved on `PATH`, which is the same trust the owner's own shell has. |
| A definition smuggles a shell pipeline | There is no shell. The executable and its argument vector go to `posix_spawn`. A definition cannot express a redirection, a pipe or a second command. |
| A definition harvests the environment | `inherit_minimal` is the default: `PATH`, `HOME`, `LANG`, `TERM`. `explicit` passes only what the definition lists. `inherit_all` exists, is opt-in, and attaches a limitation saying the measurement is not reproducible from its definition alone. |
| A definition declares a credential as an environment variable | A credential-shaped name is refused at validation. A credential-shaped **argument** is redacted in the recorded command; the process still receives it, and the report does not. |
| Resource exhaustion by iteration count or run time | `limits` caps warmup and measured iterations, per-iteration timeout and total run time. A command-line override is capped by the same limits rather than permitted to exceed them. |
| Output flooding | Captured stdout and stderr per iteration are capped by `maximumCapturedBytesPerIteration`; output beyond it is truncated and the truncation is recorded. Only byte counts reach the report. |
| A process that will not exit | Each iteration is spawned into its own process group and a watchdog signals the group at the timeout. This does **not** guarantee every descendant has exited: a process that leaves its group or ignores the signal is outside APEX's reach, and the iteration says the measurement may be incomplete. |
| Escaping the scratch directory | Scratch lives under `.apex/performance/scratch/<run id>/`, is created by APEX, and is removed as the run proceeds unless the definition keeps it. APEX does not write anywhere else for a benchmark. |

**APEX is not a sandbox for a benchmark either.** An authorized benchmark runs
with the invoking user's privileges. Read the definition before authorizing it,
exactly as you would read a build script.

### A hostile imported performance report

`apex benchmark import` reads a JSON document another tool produced, which may
have come from anywhere.

- Bounded before it is decoded: a maximum file size, a maximum number of
  results and a maximum number of observations, each refused with a reason
  rather than part-decoded.
- Non-finite numbers are refused. Values are not altered: an import that
  succeeds carries the numbers the document stated.
- Provenance is rewritten to `imported` and the source to `imported_external`
  whatever the document claims, and a document that names no producing tool is
  refused. An artifact digest is recorded.
- **Nothing in an imported document is executed.** A command string inside it is
  data. No network lookup happens during an import, for a schema, a tool
  identity or anything else.
- Paths inside an imported document go through the same redactor as everything
  else, so `<project>` and `<home>` rewriting applies.

### Performance evidence as an attack surface on the gate

A performance gate is only as good as what it refuses to call a pass.

- A missing required metric is **not satisfied**, never a zero. A mutation check
  (`missing-metric-read-as-zero`) proves it.
- A violated budget cannot be reported as satisfied
  (`violated-budget-reported-as-passing`).
- Warmups cannot reach a statistic (`warmup-counted-as-measurement`) and failed
  iterations cannot be dropped (`failed-iterations-dropped`).
- Two measurements in different units, by different methods or at different
  scopes are not compared (`incompatible-units-compared`,
  `changed-scope-treated-as-equivalent`).
- A benchmark the baseline measured that did not run here is lost coverage and
  gates (`lost-coverage-called-improvement`).
- `.apex/performance/baseline.json` is written only by `apex benchmark accept`,
  and overwriting one needs `--force`. A baseline that moves on its own is a
  gate that cannot fail.

### Traces and profiling output

APEX produces none, imports only JSON in its own exchange format, and **never
uploads anything**. An Instruments trace, a Perfetto trace or an `.xcresult`
bundle can contain file paths, user data and application state; keeping one,
and deciding where it goes, is the owner's decision and not something a
measurement tool should do for them.

### A hostile interaction trace

An interaction trace is a document from outside the project, usually written by
instrumentation and sometimes by whoever can reach the machine that writes it.
It is the newest untrusted input in APEX and it is treated as one.

**Resource exhaustion.** Six limits are checked before the document is
trusted: 16 MiB of bytes, 1 000 scenarios, 200 000 events per scenario, 500 000
events in total, 16 clocks per scenario and 256 characters of identifier.
The byte limit is the one that bounds memory, because the whole document is
decoded before anything is verified, at a measured cost of about 1.2 KiB an
event. A breach of any count or the byte limit refuses the document; an
over-long identifier is reported as a structural defect instead, because it
cannot exhaust anything.

**Command execution.** None. A trace's notes, producer name, failure reasons
and identifiers are strings that get printed. APEX never expands them as a
template, never resolves them as a path and never passes them to a shell.
`ApexExperience` cannot spawn a process at all: it depends on neither
`ApexVerification` nor `ApexBenchmark`, and `arch.forbidden-import` gates that
over 73 forbidden edges.

**Path traversal.** A trace is read either through the project-confined
`ProjectFileReader` every Sentinel rule uses, or from a path the operator
passed on the command line. A trace cannot name another file for APEX to open:
a producer's `artifactPath` is recorded as text and never resolved, and there
is no include, import or reference mechanism in the format.

**Forged provenance.** A document can claim it was recorded. Import always
rewrites the effective provenance to `imported` and keeps the claim separately,
so a contract requiring a recording is satisfied by the claim and APEX says in
every report that it read a file rather than instrumenting anything. The
FNV-1a digest recorded over the document's bytes detects an accidental change,
**not a deliberate one**: it is not a MAC, and an attacker who can rewrite the
trace can rewrite the digest.

**A gate passing on absent evidence.** The dangerous failure here is not a
violation, it is a green audit that is green because nothing was checked.
Five outcomes that are not a pass exist for this reason — `violations`,
`inconclusive`, `not_applicable`, `no_invariant_declared`,
`evidence_defective` — and all five exit non-zero. A missing trace, a
contract declaring no invariant, a scenario no contract claims and provenance
weaker than required are all reported by `experience.evidence-incomplete`.
A required metric the events cannot yield is a high-severity violation, so a
scenario cannot pass because nobody measured it.

**A repaired trace reading as a clean one.** An out-of-order event, a
duplicate id and an unterminated interval are reported. None of them is
sorted, dropped or closed. Silently sorting an ordering violation away would
convert evidence of a broken producer into a clean recording.

### Account identifiers and personal data in interaction evidence

A trace is likelier to carry personal data than anything else APEX reads: an
owner identifier is often an account id, and a scenario title describes what a
user was doing.

**Owner identifiers never reach a report.** Every owner is printed as
`<scope>:<12 hex>`, an FNV-1a 64-bit hash over the scope and identifier
together. It is stable, distinct, scope-bound, and contains no part of the
identifier in any format; terminal, JSON and Markdown output are each checked
for the raw value in the test suite. FNV-1a is not cryptographic, so the token
is a control against the ordinary accident — an account id pasted into a CI
log, an issue or a shared report — and not against an attacker who already
holds the identifier set and can test guesses against it.

**`--redact` is the stronger control** for a document leaving the machine: it
strips every identifier before verification. The consequence is stated rather
than hidden, in every format including JSON — every ownership invariant then
reports inconclusive. A tool that appeared to both remove the owners and verify
ownership would be lying about one of them.

**Nothing identifies a device.** `ScenarioEnvironment` records platform,
version, device class, build mode, refresh rate and two accessibility
preferences. There is no field for a device identifier, an advertising
identifier, a serial number or an installation id.

**No media is read.** APEX does not access the camera or microphone, and does
not open an image, a video or a recording. Every fixture in this repository is
synthetic or hand-written, and none contains commercial user data.

### A hostile design system

A design system is three kinds of project-controlled input: `.apex/design.json`,
the token documents it names, and the screenshot and review records it names.
Everything below was run against a fixture written to break it, not reasoned
about.

**Code execution from a token.** None. A token's `$value`, `$description`,
`$extensions` and font-family name are data. A value of
`"$(rm -rf /tmp/x); `id`; ${HOME}"` is parsed, resolved, printed and exported
as that text: APEX never expands a token as a template, never resolves one as a
path, and never passes one to a shell. `ApexDesign` cannot spawn a process —
it depends on neither `ApexVerification` nor `ApexBenchmark`, and
`arch.forbidden-import` gates it.

**Resource exhaustion.** Four byte limits and three graph limits, each checked
before the input is trusted: 4 MiB a token document, 4 MiB an evidence record,
1 MiB a review, a 32-hop alias chain, 16 levels of composite nesting and
100 000 tokens. A PNG header may not claim a dimension over 20 000. A document
over its limit is refused by name and size, not truncated.

**Alias cycles.** A cycle is detected during resolution, reported as
`circular-reference` with the chain that closed it, and the tokens on it have
no value. `design-cycle-accepted` is one of the eight design mutation controls:
accepting a cycle makes the suite go red.

**Path traversal, and the symlink that the textual check misses.**
`DesignPath.requireInsideProject` refuses an empty path, an absolute path, a
`~` prefix and any `..` segment, so a document cannot name `../../../etc/passwd`
— the command exits 2 before reading anything. That is not sufficient on its
own: a symlink committed inside the repository has a perfectly ordinary
relative path. `DesignPath.resolveInsideProject` resolves the link and refuses
a target outside the root, which was a real gap — the Sentinel rules read
through the bounded `ProjectFileReader` and were confined, while
`apex design audit`'s own reads were not, so a committed
`tokens/outside.json → ~/.config/some.json` was read and its contents printed.
Both paths are now confined, the refusal names the resolved location, and the
test has a negative control that fails without the guard. The CI shape is the
one that mattered: an audit run on a fork's branch, its report posted as a
comment.

**Unsafe generated code.** An export is the one place a token becomes source
somebody compiles. Five controls, each with a test:

- An identifier collision is refused, naming both tokens, rather than silently
  renamed — two tokens cannot collapse into one constant.
- A quote, a backslash or a control character in a value is escaped; a `$` is
  escaped for Kotlin, which interpolates inside a literal.
- A `*/` in a description becomes `* /`, so a comment cannot close early and
  turn the rest of a description into code.
- A bidirectional override or an invisible formatting character is escaped in a
  literal and replaced by `U+XXXX` in a comment. That is the Trojan Source
  class (CVE-2021-42574): generated source is reviewed by a human reading it,
  and nothing in it may display in an order it does not have.
- A write refuses any existing file that does not carry `Generated by APEX`.
  Nothing in an application is overwritten by accident, and the refusal fails
  the command.

Compilation is not claimed where it has not happened: only the plain Swift
target is compiled, by `swiftc`, in this repository's own suite.

**Report injection.** A system's name, a token id and a description are printed
verbatim in terminal, Markdown and JSON output. JSON is encoded, so a quote or
a brace cannot break the structure. Markdown is **not** escaped, which is a
property of every APEX renderer rather than something new here: a design system
whose name contains `<script>` puts that text in the heading of a Markdown
report, and a pipeline that renders the Markdown as HTML with raw HTML allowed
would execute it. Table cells carry only check ids and counts, so no project
text can corrupt a table. The attacker who can do this is whoever can write
`.apex/design.json` in your repository, which is the same person who can write
your build script — the trust boundary APEX already states. Render APEX's
Markdown with raw HTML disabled, as GitHub does.

**Reading evidence that is not evidence.** A screenshot record is validated for
internal consistency and nothing more: APEX decodes no image, so a malformed,
enormous or hostile PNG is never parsed beyond thirty-three header bytes, and
those are read tolerantly — unrecognised bytes read as no header rather than as
a corrupt file. An `imagePath` that leaves the project root is a reported
problem. No image is uploaded anywhere; APEX makes no network request at all.

**A design gate passing because nothing was checked.** The characteristic
failure, as everywhere else in APEX. Four of the six check outcomes establish
nothing, the audit prints how many established nothing, a declared record that
could not be read is `not_executed` rather than a pass, and
`design-missing-evidence-passes` is the mutation control that proves it.

### Personal data in design evidence

A design system is the least personal input APEX reads, with one exception: a
screenshot record describes captures of real screens, and a fitness, health or
messaging product's screens contain other people's data.

**APEX captures nothing and opens no image.** It reads a record about images.
`maskedRegions` exists so a record can say what was covered, and a mask outside
the capture's own declared viewport is reported rather than trusted.

**A review names its reviewer**, which is deliberate: an unsigned judgement is
not evidence. That is a name APEX prints, so a review is a document to treat as
publishable, and the reviewer field is for a name or a role at the author's
choice.

**There is no device or account identifier anywhere in the schema.** A capture
records a device *class* ("iPhone 16 (simulator)"), an OS version and a
viewport. There is no field for a serial number, an advertising identifier, an
installation id or an account.

### A hostile property list, entitlements file or Android manifest

A capability inventory reads documents from the inspected repository, and all
four kinds are attacker-controlled by anyone who can open a pull request.

**Every one is parsed by the bounded XML reader in `ApexCore`**, which refuses
DOCTYPE and every markup declaration, so no entity is ever expanded: there is
no XXE path, no external entity fetch and no billion-laughs expansion, because
the reader refuses the declaration rather than bounding the expansion. It also
bounds bytes, nesting depth, element count, attribute count and text length,
and expands only the five predefined entities plus numeric character
references.

**A binary property list is refused rather than guessed at.** `bplist00` is
recognised and reported as unreadable, because a hand-rolled binary reader over
untrusted input is the most dangerous code this repository could contain.

**Every document is read through `ProjectFileReader`**: 1 MiB per file, 128 MiB
in total, confined to the project root *after* symlinks are resolved, refusing
absolute paths and `..`. A document symlinked to `/etc/passwd` is not read, and
a test exercises exactly that.

**An unreadable document makes the detection incomplete, which fails the gate
rather than passing it.** This is the security-relevant consequence of the
`inconclusive` outcome: an attacker who makes `Info.plist` unparseable cannot
thereby make a required capability read as absent and a prohibited one read as
clean. They get a failure that names the document.

### A capability policy as an attack surface

`.apex/capabilities.json` is itself project-controlled, and the gate reads it.

**A policy that cannot be acted on is refused at load:** an empty capability
id, a duplicate declaration, a `required` or `prohibited` declaration with no
rationale, and `requireConfigurationEvidence` on a prohibition. **A capability
id this build does not know is `unknown_capability`, which fails** — not an
error, because a policy written for a newer APEX must stay readable by an older
one, and not absence, because that would let an attacker disable a requirement
by misspelling it.

The rationale is free text from the repository and lands in a report. It is
escaped: see Markdown injection below.

### A hostile model declaration

`.apex/intelligence.json` names artifact paths and measurement-record paths,
both project-controlled.

**No model artifact is parsed, in any format** — not Core ML, not ONNX, not
LiteRT — so there is no binary parser over a large attacker-supplied file at
all. APEX performs one filesystem stat on the artifact to compare its size with
the declaration, and never opens it.

**Every path is validated inside the project root** at document validation
time, before any filesystem access: an absolute path or one containing `..` is
refused rather than resolved. A declared SHA-256 is pattern-checked and never
used to fetch, name or execute anything.

**Nothing is downloaded and nothing is executed.** A model is a file APEX knows
the size of.

### Markdown and report injection

This is the threat Round 06 found open and closed.

Almost every string in an APEX report comes out of the inspected project: file
paths, identifiers, token names, rule messages assembled from source text, a
trace producer's notes, a capability rationale, a model id. Markdown reports
are routinely attached to pull requests, pasted into issues and rendered by
chat clients. None of that text was escaped.

**Every Markdown renderer now accumulates `MarkdownLine`**, a type that cannot
be built from a `String` variable. A literal in the renderer's own source is
the renderer's structure and passes through; every interpolated value goes
through `SafeText`, which removes the C0 and C1 ranges, DEL, the line and
paragraph separators, the zero-width characters and the bidirectional overrides,
then escapes the inline Markdown metacharacters and emits `<`, `>` and `&` as
HTML entities. A committed file named `` `x`](http://example.invalid) `` can no
longer put a link in a report, a stray pipe cannot add a table column, a fence
cannot open a code block, and a right-to-left override cannot make a path read
as its reverse while staying invisible.

The one deliberate escape hatch is `\(raw:)`, which is ugly to write and easy
to grep for; the single use of it in the codebase escapes the values it
assembles itself.

**This does not make a report safe to render, and nothing here claims it
does.** It makes APEX unable to *introduce* Markdown or HTML structure. What a
particular renderer does downstream — one with its own extensions, a template
engine that interpolates the output again, a chat client that linkifies bare
text, a viewer that resolves a relative reference — is outside this boundary.
Treat a report as untrusted content wherever it lands, and do not render one as
HTML without a sanitizer.

JSON output is not escaped and does not need to be: `JSONEncoder` encodes a
string as a string.

### Terminal escape injection

**Fixed in Round 07.** Earlier rounds recorded this as an open defect, on the
reasoning that a sanitizer at the output boundary cannot tell an escape APEX
wrote from one a project name carried in. That reasoning is correct about the
output boundary and was the wrong conclusion: the answer is the same one the
Markdown path has always used, which is to separate structure from value in the
type system rather than at the end of a pipe.

`TerminalLine` is that separation, and it is the exact analogue of
`MarkdownLine`:

- a string **literal** in a renderer's own source is structure;
- every **interpolated** value goes through `SafeText.plain`, which strips C0
  and C1 controls, DEL, line and paragraph separators, zero-width and invisible
  characters, bidirectional overrides and isolates, and folds newlines and tabs
  to spaces;
- `TerminalLine(raw:)` is the one escape hatch, it is greppable, and it is how
  APEX's own styling gets in;
- `TerminalLine.styled(_:_:color:)` is the **only** function in the codebase
  that emits an ANSI sequence, and it sanitizes its value **before** wrapping
  it.

That last point is what makes `--no-color` safe by construction rather than by
accident: with colour off, `styled` emits the sanitized text and nothing else,
so the coloured and uncoloured outputs differ only by APEX's own escapes.

What this stops, each with a test: a colour sequence; cursor movement, home,
clear-screen, clear-line, scroll and alternate-screen; a cursor-position query,
which writes to the reading terminal's **stdin**; a carriage return
overwriting a count APEX already printed; an embedded newline splitting one
value into two report rows; an OSC 8 hyperlink; an OSC 52 clipboard write,
which terminals that honour it perform without a prompt; an OSC 0 window-title
change; a single-byte C1 CSI for a terminal in eight-bit mode; a
right-to-left override reordering a rendered line; and zero-width characters
hiding part of a value. Legitimate Unicode — accents, CJK, emoji, Ethiopic —
is preserved.

`scripts/mutation-tests.sh certification-terminal-escaping-bypassed` removes
the sanitizer from the interpolation and fails if the suite stays green.

JSON output is deliberately **not** sanitized: `JSONEncoder` escapes an escape
byte as `\u001b`, so the document is faithful and a terminal printing it is
still not driven by it. That is why `--json` remains the right answer for input
that will be processed further.

**What it does not fix.** A report is still untrusted content wherever it
lands. A terminal emulator with a non-standard extension, a log viewer that
re-interprets text, or a chat client that linkifies output is outside this
boundary.

### Cross-account data in capability and authorization evidence

Three kinds of identifier reach APEX through this round's work.

**A capability scope is a declared string**, such as `health.read.workouts` or
`route:account-settings`, and it is printed as written. It is documented as a
scope rather than an identifier: a producer that writes an account id into one
has written it into the report, and the schema says so.

**An authorization's owner is `ResourceOwner`**, which is the existing
mechanism: compared and hashed, never printed. The authorization invariants
report `account:1c8f262020cc`, not an email address, and a test asserts the raw
identifiers do not appear in the violation detail.

**A model's account-scoped inputs are a boolean.** There is no field anywhere
in `.apex/intelligence.json` for a user, an account, a device or an
installation.

**No health value, record identifier or date range exists in any schema.**
Every health fixture in this repository is synthetic and describes no real
person. APEX does not read HealthKit or Health Connect, on anybody's behalf,
and could not: the module that evaluates these contracts cannot spawn a process
or reach a network.

### Unauthorized native execution

Nothing in this round can execute anything. `ApexEcosystem` depends on neither
`ApexVerification` nor `ApexBenchmark`, so it holds no process runner at all,
and the layer graph enforces it: `.apex/config.json` declares the forbidden
edges, `arch.forbidden-import` is mandatory, and `apex audit` fails the gate on
a crossing.

No Apple or Android code has been executed by APEX, no simulator or emulator
has been started, no device has been touched, no push service has been
contacted, no notification has been sent, and no model has been loaded or run.
Those are not mitigations of a risk; they are things APEX cannot do.

## What is not a boundary

**The subprocess runner is not a sandbox.** It bounds output, applies timeouts,
avoids a shell and limits parallelism. It does not restrict the filesystem, the
network or system calls available to the child. An authorized build or test run
executes project code with your user's full privileges and can read your SSH
keys, reach the network and write anywhere you can.

To verify a project you do not trust, run APEX inside a container or VM you are
willing to discard. `scripts/swift-docker.sh` is a reasonable starting point:
repository-only mount, `--network=none`, no credentials, no Docker socket,
non-root user, bounded memory and CPU. It is a convenience, not a security
claim.

That applies with more force to Gradle. `--offline`, `--no-daemon` and a
timeout bound convenience, not capability: treat authorizing a Gradle task as
equivalent to running the repository's build script by hand on your machine.

**APEX is not a security scanner.** It does not look for vulnerable
dependencies, insecure APIs or secrets in source, and it provides no
application-security certification.

**Platform capability detection is not a guarantee.** `available` means a
tool's version command exited 0. It does not prove the tool will work on your
project.

**Escaping Markdown is not sanitizing a report.** See Markdown and report
injection above: APEX guarantees that it does not introduce structure, not that
the result is safe for every renderer.

**Sanitized terminal output is not a safe log.** APEX no longer lets project
text introduce an escape sequence into its terminal output — see terminal
escape injection above — but a report is still untrusted content wherever it
lands, and a viewer with its own extensions is outside the boundary.

**A capability inventory is not an integration guarantee.** A satisfied
requirement means a signal was found in a file somebody committed. It is not
evidence that the capability is in the built product, available on a device,
granted by a user, or that any native code ran.

**A certification pass is not store approval, and a digest is not provenance.**
See [certification](#release-artifacts-as-attacker-adjacent-input) below and
[Documentation/certification/limitations.md](../certification/limitations.md).

### Release artifacts as attacker-adjacent input

An artifact handed to `apex certify inspect` is the most attacker-adjacent
input APEX reads: a ZIP file whose central directory, entry names, declared
sizes, modes and offsets are all chosen by whoever built it.

**Nothing is extracted, nothing is executed and nothing is written.** There is
no `unzip`, no write to a path taken from an entry name, no symbolic link
followed and no temporary directory. The reader parses the central directory
and reads **stored** entries at bounded offsets. That removes path traversal,
absolute-path writes, symlink writes and zip-bomb expansion *structurally*
rather than by a check: a traversing name has nowhere to traverse to, and
nothing is inflated.

Thirteen archive defects are still reported, because a consumer of the report
might extract the archive themselves, and because an archive whose entry names
cannot be trusted is one whose bytes cannot be attributed to a name. An
artifact carrying any of the twelve blocking defects is inventoried in full and
its **contents are not read**, and the command exits non-zero.

Four bounds cap the work: 2 GiB of archive, 16 MiB of central directory —
the one allocation driven by the archive's own claim — 100,000 entries, and
4 MiB per entry read. Every size and mode in the inventory is what the writer
**declared**, so a ratio-based refusal catches an archive that admits its
expansion and not one that understates it.

Reading a stored entry re-reads the **local file header** at the offset the
central directory gave and refuses when the two names disagree. That mismatch
is the one way an archive could get APEX to attribute bytes to a name they do
not belong to, and a test proves the refusal.

Three binary formats are deliberately not decoded — DEFLATE, binary property
lists, and binary or protobuf `AndroidManifest.xml` — because each would be a
hand-rolled binary parser over exactly this input. The consequences are stated
in the report rather than worked around, and the owner action is named:
`plutil -convert xml1`, `aapt2 dump badging`.

**No signing material is touched.** No private key is read, no certificate is
created, no signing setting is changed, no store credential is requested,
nothing is uploaded and nothing is submitted. A `_CodeSignature` directory, an
`embedded.mobileprovision` and a `META-INF/*.RSA` are files whose presence
means a signing tool ran; verification needs `codesign` or `apksigner`, and
without those the state is `verification_unavailable`.

**Paths in a release candidate are project-relative.** `Provenance.recordablePath`
keeps an absolute path out of a document that gets attached to a pull request:
a path outside the project is recorded as its file name alone, so a candidate
written on one machine does not carry its author's filesystem layout.
