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
| Test reports the build wrote (`build/test-results/**.xml`) | untrusted data, parsed with a bounded reader |
| The installed toolchain | trusted; its output is parsed defensively |
| The Swift container image, the host OS, CI actions | trusted, and **inputs to the supply chain** |
| The network | used only by an authorized build that resolves dependencies |

The central rule: **reading is safe, executing is not.** `apex inspect` and
`apex doctor` never execute anything the project controls. `apex verify` does so
only for checks that are explicitly authorized.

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
