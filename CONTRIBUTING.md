# Contributing to APEX

Thank you for considering a contribution. APEX is a verification toolkit, so the
bar for its own evidence is the bar it sets for others.

## The one rule that matters

**Do not report a result you have not observed.**

- A check that did not run is not a passing check.
- A command exiting 0 is tool success, not verification success.
- If you did not run the tests, say so in the pull request.
- If a claim rests on reading code rather than running it, say that too.

A pull request describing measurements it did not take will be closed.

## Building and testing

APEX targets Swift 6.1 in Swift 6 language mode and has no third-party
dependencies, so builds work offline.

With a native toolchain:

```sh
swift build
swift test
```

Without one, including on Linux hosts with no Swift installed, use the pinned
container. The script mounts only the repository, with no network, no
credentials, no SSH agent and no Docker socket:

```sh
./scripts/swift-docker.sh swift build
./scripts/swift-docker.sh swift test
```

Full detail, including how to run APEX against another project from inside the
container, is in
[Documentation/development/building.md](Documentation/development/building.md).

The test suite runs real compiler and SwiftPM invocations against the packages
in `Fixtures/`, so expect it to take a couple of minutes on a modest machine.

## Before you open a pull request

1. `swift build` succeeds with no new warnings.
2. `swift test` passes, and you state the executed test count in the PR.
3. New behaviour has a test. New non-obvious behaviour has a test that you have
   watched fail before your change.
4. No new third-party dependency without a separate discussion. See
   [ADR 0002](Documentation/decisions/0002-no-third-party-dependencies.md).
5. Public API carries a doc comment explaining what it establishes and what it
   does not.

## Adding a verification check

A check is where APEX's honesty is won or lost. A new check must:

1. Declare a stable `checkID` and a `checkVersion`, and raise the version when
   its meaning changes.
2. Return exactly one `CheckEvidence`, on every path including failure.
3. Record the commands it ran, their exit codes and the toolchain identity.
4. Choose its outcome from the full set. In particular:
   - `skipped` when there was nothing applicable to check;
   - `unsupported` when this host cannot run it at all;
   - `notExecuted` when it was not authorized;
   - `inconclusive` when the tool ran but its result supports no verdict;
   - `infrastructureError` when APEX itself failed.
   Never `passed` for any of these.
5. State in `limitations` what a reader must not conclude from it.
6. Require authorization if it executes anything the project controls: a
   manifest, a build, a plugin, a test or a script.
7. Run every subprocess through `ProcessRunning`, never `Process` directly, so
   it is testable with `FakeProcessRunner`.

Register it in `VerificationEngine.availableCheckIDs`, document it in
`apex verify --help`, and add it to the check table in
[Documentation/engineering/verification-model.md](Documentation/engineering/verification-model.md).

## Style

- Swift API Design Guidelines. Four-space indent; see `.editorconfig`.
- Comments explain a *why* the code cannot: a non-obvious constraint, an
  observed tool behaviour, a safety reason. Code explains itself otherwise.
- No `TODO`, `FIXME` or commented-out code. Notes for later go in
  `Documentation/`.
- Errors are `ApexError` cases with an exit code, not strings.
- Prefer deleting code to adding an option.

## Commits

Conventional Commits: `type(scope): description`, lowercase, imperative, no
trailing period. Types: `feat`, `fix`, `chore`, `refactor`, `test`, `docs`,
`perf`, `ci`. A breaking change takes a `!`, as in `feat(cli)!:`.

Keep each commit to one change, and keep the build green at every commit.

## Architecture decisions

A decision that shapes the project gets an ADR in
`Documentation/decisions/`, numbered, with context, the decision, consequences
and the alternatives rejected. Copy the shape of an existing one.

## Reporting a bug

Include the APEX version, the host platform, the exact command, what you
expected and what happened. A `--json` report or a run record from
`.apex/evidence/` is the most useful attachment, after you have checked it for
anything private.

For a security issue, follow [SECURITY.md](SECURITY.md) instead. Do not open a
public issue.

## Licence

Contributions are accepted under the [Apache License 2.0](LICENSE). By opening a
pull request you confirm you have the right to contribute the code under that
licence.
