# AGENTS.md — engineering contract for AI coding agents

This file is the working contract for any agent operating in this repository, or
using APEX on another project. It is tool-agnostic; `CLAUDE.md` points here.

APEX exists because verification claims get overstated. Hold yourself to the
standard the tool enforces.

## The rules that matter most

1. **Never report a result you did not observe.** Not a build you did not run,
   not a test count you did not read, not a measurement you did not take.
2. **A command exiting 0 is not verification.** `swift test` exits 0 on a
   package that executed zero tests. Read the count, not the exit code.
3. **A check that did not run is not a passing check.** `skipped`,
   `unsupported` and `not_executed` all mean no assurance. Do not summarise
   them as fine.
4. **Say when you are uncertain.** "I have not verified this" is a complete and
   acceptable answer.
5. **Distinguish what you read from what you ran.** Source observation and
   executed evidence are different claims. Label which one you have.

## Working sequence

### 1. Inspect before modifying

```sh
apex doctor               # what can this machine actually verify?
apex inspect --json       # what is here? executes nothing
```

Read the code you are about to change. Do not infer a project's shape from its
file names: `apex inspect` marks every classification `inferred` for a reason.

### 2. Establish a baseline

```sh
apex verify --checks all --allow-manifest
```

Run this **before** your change. A failure you did not cause is still a failure
you must not attribute to your change, and a failure you did cause is only
visible against a baseline.

### 3. Make the smallest correct change

- Fix the root cause, and say what it was before you fix it.
- Change only what was asked. Note adjacent problems; do not fix them unasked.
- Do not migrate architecture, rename things broadly or reformat unrelated code.
  A speculative refactor buried in a bug fix makes both unreviewable.
- Preserve the owner's changes. If a file has uncommitted work in it, read it
  before writing to it.

### 4. Verify, for real

```sh
swift build
swift test
apex verify --checks all --allow-manifest --allow-build --allow-test
```

Report the actual executed test count and the actual failure count. If you
could not run something, say which and why.

### 5. Report honestly

State, separately:

- what you ran, and its real output;
- what you observed in source but did not execute;
- what you could not verify, and the exact blocker;
- what you changed, and what you deliberately left alone.

## Using APEX's evidence

Exit codes answer the question without parsing: `0` nothing failed, `1` a
failure or an inconclusive result, `2` bad invocation or no evidence, `3` APEX
could not do the work.

```sh
# Which checks ran, and what did each conclude?
apex report --format json | jq '.evidence.checks | map({checkID, outcome})'

# Never trust a suite whose executed count is 0 or null.
apex report --format json | jq '
  .evidence.checks[] | select(.checkID == "swiftpm.test")
  | {outcome, executed: .testCounts.executed}'

# Everything the run explicitly does not establish. Read this before summarising.
apex report --format json | jq -r '.evidence.checks[].limitations[]'
```

`outcome` is APEX's verdict. `commands[].exitCode` is the tool's status. A
record with `"outcome": "inconclusive"` and `"exitCode": 0` is correct and is
the zero-test case.

`apex report` never runs verification. If there is no evidence, it exits 2 and
tells you to run `apex verify`. Do not fabricate a report instead.

## Authorization

Evaluating a manifest, building, or running tests executes code the project
controls. APEX refuses all three by default.

- Pass `--allow-manifest`, `--allow-build`, `--allow-test` only for a project
  the user trusts, or has told you to verify.
- For an unfamiliar or third-party project, ask first, and prefer a container.
- The subprocess runner is **not a sandbox**. Authorized project code runs with
  the user's full privileges.

## Privacy and secrets

- Never print, log or commit a secret. Not in a report, an error, a URL or a
  commit message.
- Do not read a credential file to check whether it exists.
- APEX redacts credential-shaped arguments and rewrites absolute paths as
  `<project>` and `<home>` in persisted evidence. Reports can still contain file
  names and identifiers from the source: check one before attaching it to a
  public issue.
- APEX makes no network calls. Do not add one, and do not send project source
  anywhere.

## Writing tests here

- A new behaviour gets a test. A non-obvious one gets a test you have watched
  fail before your change, and you say so in the pull request.
- Use `FakeProcessRunner` for outcome classification; use the real runner for
  the process layer. Both patterns are in `Tests/ApexTests`.
- Never assert a coverage percentage. Never invent a test count.
- A fast green run on a capability-dependent suite is suspicious: those suites
  are `.enabled(if:)` and skip rather than pass. Confirm the suite executed.

## Adding a check

Read the checklist in [CONTRIBUTING.md](CONTRIBUTING.md#adding-a-verification-check).
The two rules that are most often broken: return evidence on *every* path
including failure, and state in `limitations` what a reader must not conclude.

## Repository conventions

- Swift 6.1, Swift 6 language mode, no third-party dependencies
  ([ADR 0002](Documentation/decisions/0002-no-third-party-dependencies.md)).
- Commits: `type(scope): description`, lowercase, imperative, no trailing
  period. One change per commit, build green at each one.
- No `TODO`, `FIXME` or commented-out code. Notes go in `Documentation/`.
- Comments explain a *why* the code cannot. Do not narrate the code.
- A decision that shapes the project gets an ADR.

## What not to do

- Do not add a dependency without an ADR.
- Do not introduce a plugin system
  ([ADR 0004](Documentation/decisions/0004-no-plugin-system.md)).
- Do not add an LLM client, an API key or a network call
  ([ADR 0005](Documentation/decisions/0005-ai-independence.md)).
- Do not add an overall score, grade or health percentage
  ([ADR 0007](Documentation/decisions/0007-no-overall-score.md)).
- Do not modify a project APEX is inspecting.
- Do not describe APEX as a sandbox, a security scanner or an
  application-security certifier.
- Do not claim macOS or Apple-platform verification works. It is implemented in
  part and has not been executed on macOS.
