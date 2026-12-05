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
| The installed toolchain | trusted; its output is parsed defensively |
| The network | not used |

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

*Mitigation.* APEX has no third-party dependencies, so there is no dependency
graph to compromise and builds work offline. See
[ADR 0002](../decisions/0002-no-third-party-dependencies.md). The toolchain
container is pinned by tag, and `apex doctor` reports the configured image's
local digest without pulling it.

*Residual risk.* A tag is not a digest. Pin by digest where that matters.

### Misleading reports

The threat APEX is built around: a tool that says "verified" when nothing ran.

*Mitigation.* The outcome set separates ran-and-passed from did-not-run; the
overall status is the worst outcome rather than an average; there is no score;
zero-test and unparseable runs are `inconclusive`; every check records its
limitations. These rules are enforced by tests, and the zero-test rule has been
mutation-tested: breaking it turns the outcome into `passed` and makes the test
fail.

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

**APEX is not a security scanner.** It does not look for vulnerable
dependencies, insecure APIs or secrets in source, and it provides no
application-security certification.

**Platform capability detection is not a guarantee.** `available` means a
tool's version command exited 0. It does not prove the tool will work on your
project.
