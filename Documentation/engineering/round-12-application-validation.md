# Round 12: real-world application validation

What was executed, what it established, and what it did not.

- Accepted R11 baseline: `7d234089cb0ad2ffec54cd38ef1490f7f6ab5e7c`, confirmed an
  ancestor of HEAD by `git merge-base --is-ancestor`.
- Branch `round-12-application-validation`, eleven local commits. No merge, no
  push, no publish, no release.
- **Verification revision `47e7ba4`**: every run in the table below was made at
  it. The only later commit adds this document, which introduces no source file
  and changes no gate output — the examples check and the self-audit were re-run
  after it to confirm that, and both still pass.
- Working tree clean.

No production certification is claimed. Nothing here is store approval.

## Which runs correspond to the final HEAD

Everything in this table was run at `47e7ba4` with a debug binary rebuilt from
the restored sources, SHA-256
`fa6f1f72b4c34f02b5fd97b9ff01a4022ae361845adfdea584645e19aa5cbefd`.

| Command | Exit | Result |
| --- | --- | --- |
| `scripts/test-accounting.sh` | 0 | 1290 registered, 1286 executed, 4 skipped, 0 failed, 0 errored |
| `scripts/generate-architecture-policy.sh --check` | 0 | 15 layers, 143 forbidden edges |
| `generate-examples.sh --check` | 0 | 53 captures and README.md byte-identical |
| `apex audit /workspace` | 0 | PASSED, 0 findings, 34 clean, 18 incomplete, 89 evaluations over 278 sources |
| `swift test --filter RealKotlinTests` (toolchain mounted) | 0 | 4 of 4 executed, 64.3 s |
| `scripts/mutation-tests.sh` (7 controls) | 0 | 7 caught |
| Claude Code MCP session | 0 | server connected, 11 tools, 3 invoked |

Earlier runs in this round were made at `ea3dff1` and are superseded: the suite
then reported 1289 registered and 1285 executed, one fewer of each, because
`47e7ba4` adds one test.

### The full suite and the Kotlin execution are separate runs

They must not be added together or conflated.

- **Full suite**, ordinary container, no JVM: 1290 registered, **1286 executed**,
  **4 skipped**. The four skipped are the `RealKotlinTests` suite, excluded by
  `.enabled(if: kotlinToolchainAvailable)`. `registered - executed` is exactly
  those four. They are reported as skipped, never as passing.
- **Real Kotlin execution**, a separate invocation with the JDK and kotlinc
  mounted read-only: those same **4 tests executed against kotlinc 2.1.20** and
  passed in 64.3 s.

```sh
APEX_JVM_TOOLCHAIN=1 APEX_REQUIRE_KOTLIN_TOOLCHAIN=1 \
  ./scripts/swift-docker.sh swift test --filter RealKotlinTests
```

`APEX_REQUIRE_KOTLIN_TOOLCHAIN=1` turns the skip into a failure, so a run that
found no compiler cannot read as a pass. That gate was blind until this round:
`swift-docker.sh` forwarded no environment into the container, so the variable
never arrived. It now forwards every `APEX_REQUIRE_*`, proved red, green, red.

## Mutation results

Seven controls were selected, covering exactly what this round changed. The
remaining 77 of 84 were **not executed**, deferred to R13 by instruction.

| Control | Result | Caught by |
| --- | --- | --- |
| `missing-metric-read-as-zero` | caught | 1 of 12 tests |
| `missing-metric-treated-as-zero` | caught | 2 of 11 tests |
| `reliability-invariant-never-evaluated` | caught | 14 of 28 tests |
| `network-invariant-never-evaluated` | caught | 40 of 70 tests |
| `network-interruption-counts-as-an-ending` | caught | 3 of 70 tests |
| `network-silent-transport-reads-as-secure` | caught | 1 of 70 tests |
| `network-unsafe-retry-key-ignored` | caught | 3 of 70 tests |

**caught 7 · missed 0 · refused 0 · stale 0 · unexecuted 77 of 84.**

No control was refused for failing to compile, and none was stale. Count the
total with `grep -c 'if selected ' scripts/mutation-tests.sh` rather than from
this prose.

### A process failure worth recording

The first attempt at the last three controls was running in the background when
the session ended. It was killed mid-mutation, and because the script restores
from a temporary file copy rather than from git, and that copy was in a
scratch directory that was cleared, `Sources/ApexExperience/NetworkVerifier.swift`
was left holding the planted bypass as an uncommitted edit.

It was found by `git status` at the start of the next session. The diff was read
before anything was restored — one hunk, exactly the documented mutation, no
legitimate work to preserve — and restored from HEAD. The rebuild then
recompiled `ApexExperience`, confirming the mutant had been in the previous
binary. The affected suites were re-run green, and the three controls re-run and
caught, with the script's own closing digest matching the clean rebuild.

The lesson generalises: a mutation run must not be backgrounded, because its
safety property is a restore step that a kill skips.

## Real application validation: Trailmark

`Fixtures/ReferenceApplication` gained a ninth defect, so that networking,
reliability and transport security are exercised on the fixture that exists to
declare everything at once. It was previously silent on all three.

| | Defective | Corrected |
| --- | --- | --- |
| `apex experience validate` | exit 1; 2 of 5 runs verified | exit 0; 6 of 6 verified |
| `apex audit` | exit 1; 13 findings, 5 critical and 8 high | exit 0; 18 rules clean |
| Defect 9's scenario | 6 violations over 20 evaluated invariants | 20 invariants evaluated and held |
| `apex certify gate --stage internal_testing` | exit 1; 4 blockers | exit 0; PASSED, 0 blockers, with the audit and design reports supplied |
| `apex certify gate --stage production` | exit 1 | exit 1; blockers that need hardware |

Defect 9 is three mistakes that travel together in real upload paths: a POST
retried with no idempotency key, a cleartext endpoint carrying location history,
and a row left pending after an interrupted write. The correction changes
`SyncController.swift`, never the contract.

### Regression coverage for the finding counts

`Documentation/engineering/reference-application.md` claimed the defective audit
produced "4 findings, 1 critical and 3 high". Run against the R11 baseline in a
separate worktree, that tree produces **7 findings, 1 critical and 6 high**. The
figure was stale before this round touched anything, and nothing caught it
because that table row had no assertion behind it while the rows either side
did.

Both counts are now pinned, which is the point:

- `auditFindsThem` asserts the rendered total, `13 new findings`.
- `auditFindingCountsAreTheDocumentedOnes` reads `--format json` and asserts 13
  findings, 5 critical, 8 high, and that no medium or low exists.
- `theSyncContractIsNotLoosened` compares the `sync` contract in the defective
  fixture and the correction overlay, so a correction that relaxed the judgement
  instead of fixing the application goes red.

The generalisable observation is about discipline, not the engine: a figure in
prose that no test reads will drift, and `generate-examples.sh` only guards the
captures it generates.

### Diagnostic usefulness, as observed on one fixture

Each violation named the operation or record, the events that evidenced it, and
the arithmetic — `operation 'upload-91' sent 2 POST attempt(s) and none carries
an idempotency key`, with `events: sync.upload-e4, sync.upload-e8`. Writing the
correction needed no further investigation in any of the four cases. That is one
scenario on one fixture and is not an accuracy claim about anything else.

`transport.cleartext-request` fired three times for one mistake, once per event
recording the plaintext transport. Intended and documented, but it means a
finding count is not a defect count.

## Reliability, networking and distributed correctness

| Evidence | Status | What it establishes |
| --- | --- | --- |
| Real local transport | **executed.** 13 tests, suite "Local transport, instrumented for real" | A server binds `127.0.0.1:0`, the kernel assigns the port, an instrumented client records its own trace, and APEX's contracts judge the captured events. Cancellation, deadlines, partial responses, dropped connections, redirects, reconnection and resumption, and backpressure |
| Distributed correctness | **executed.** 9 tests, suite "Distributed correctness, bounded and real", over the same socket | Duplicate delivery, idempotency, ordering, conflict handling, partition recovery |
| Process-kill recovery | **executed.** 4 tests in `ProcessRecoveryTests.swift` | A child is spawned, its first write confirmed observable, then `SIGKILL`. Write-a-sibling-then-rename leaves the previous store intact; truncate-in-place does not |
| Physical storage durability | **not established, by anything here** | Nothing was fsync'd, no write barrier tested, no device write cache involved, the power never cut |
| Simulated faults (`apex network simulate`) | executed | That APEX's own contract fires on a named fault. Its traces declare `synthetic` and its exit code is inverted |

`LocalTransportTests.swift` holds 22 tests in total, which is those two suites
and not a third figure to add to them.

Surviving `SIGKILL` is not surviving power loss, and both the trace's declared
known gaps and the test file's header say so. Building the real-transport
harness found four defects in the **producer**, including a trace APEX correctly
rejected because `connection.closed` carried no network attributes.

## Agent and interoperability validation

Real model-driven invocation through Claude Code, reproduced at the final HEAD:

```sh
cat > /tmp/apex-mcp.json <<'JSON'
{"mcpServers":{"apex":{"command":"/home/dave/dev/oss/APEX/scripts/apex-mcp.sh","args":[]}}}
JSON

claude -p "Using ONLY the apex MCP tools, report exactly three lines: \
(1) RULES=<how many Sentinel rules this build has>, \
(2) INVENTORY=<project name>/<number of production sources>, \
(3) AUDIT=<the audit gate outcome and finding count>. \
Call the tools; do not guess. No other commentary." \
  --mcp-config /tmp/apex-mcp.json --strict-mcp-config \
  --allowedTools mcp__apex__apex_list_rules mcp__apex__apex_project_inventory \
                 mcp__apex__apex_audit_project \
  --output-format stream-json --verbose
```

Observed, from the session's own `stream-json`:

- `mcp_servers: [{"name":"apex","status":"connected","source":"dynamic"}]`
- 11 `mcp__apex__*` tools discovered by the client
- three invoked: `apex_list_rules`, `apex_project_inventory`, `apex_audit_project`
- answer: `RULES=30`, `INVENTORY=APEX/196`, `AUDIT=passed/0 findings`

All three check out against the CLI: 30 rules, 196 production sources, a clean
gate. The model also carried `not_executed`, 16 skipped rules and
`stale_revision` into its answer rather than reading 0 findings as a clean bill
of health.

A first attempt exited **0** with every tool absent and
`Warning: MCP server blocked by enterprise policy: apex` on stderr. The cause
was the operator's own `allowedMcpServers` allowlist, which Claude Code reports
in that wording. An exit code of 0 with the server unreachable is worth knowing:
the harness does not fail when the server a `--strict-mcp-config` run depends on
is refused.

Codex was not exercised; only Claude Code was authorized this round.

### A new defect: the agent layer's audit disagrees with the CLI's

Same tree, same binary, same container mount, same `--workdir /workspace`, at
the same moment:

| Source | `policy.missing-verification` |
| --- | --- |
| `apex audit` terminal | `CLEAN` |
| `apex audit --format json` | `"outcome": "passed"`, "All 2 required verification checks have passing evidence." |
| MCP `apex_audit_project` | `"outcome": "not_executed"`, "2 verification checks are required but no evidence exists. Run 'apex verify' first." |

The evidence exists — six runs in `.apex/evidence/` — and the agent layer can
read it: `apex_latest_verification` on the same server returns
`passed, 11 checks, stale_revision`. So two tools on one server disagree about
whether that evidence exists, and one of them disagrees with the CLI.

The error direction is the safe one: the MCP tool under-claims. But an agent
asking whether a project is verified gets a different answer through
`apex_audit_project` than the CLI gives on the same tree, and the CLI's own
status line counts that rule among the 34 clean. The root cause was **not**
determined, and nothing was changed: this round was verification only. It is a
release-blocking candidate for R13.

### Independent SARIF validation

Validated against the **official OASIS SARIF 2.1.0 schema** (draft-04) with an
independent validator, and consumed by `sarif-tools` 3.0.5, a third-party
implementation:

| Document | Schema | sarif-tools |
| --- | --- | --- |
| `Examples/audit-sarif.json` | VALID | 1 error, 1 warning |
| APEX's own clean audit | VALID | 0 findings |
| `Fixtures/BrokenNetworkProject` live run (exit 1) | VALID | 23 errors, 8 warnings |

`check-jsonschema` 0.40.0 vendors no SARIF schema, so the schema was fetched and
validated separately. Neither tool is a dependency of anything APEX builds or
ships, and neither entered `Package.swift`.

### Onboarding, in an isolated environment

A fresh `git archive` export into an empty tree, with `--home` pointed at a
scratch directory:

- `apex doctor`: exit 0, full capability table.
- `apex agent install --claude --scope user`: 11 skills written. It declines to
  write `~/.claude.json` and prints the `claude mcp add` command instead, which
  is correct — that file holds the operator's own state.
- `apex agent status`: 11 installed.
- One skill edited by hand, then `apex agent uninstall`: 10 removed, the edited
  one **PRESERVED** with the reason named. That claim had never been exercised.

## Performance: observations, not bounds

19 declared benchmarks, release build, warmups excluded, `posix_spawn` + `wait4`,
wall clock from `CLOCK_MONOTONIC`, peak RSS from `rusage`.

| Workload | n | wall median | CV | CPU | peak RSS |
| --- | --- | --- | --- | --- | --- |
| `cli.startup` (`--version`) | 20 | 0.017 s | 19.2% | 0.013 s | 27.1 MB |
| `agent.mcp.tools` | 20 | 0.026 s | 19.3% | 0.016 s | 27.1 MB |
| `discovery.inspect.fixture` | 15 | 0.054 s | 20.2% | 0.032 s | 27.1 MB |
| `discovery.inspect.repository` (278 sources) | 10 | 0.326 s | 8.3% | 0.270 s | 27.1 MB |
| `experience.validate.small` | 20 | 0.106 s | 19.6% | 0.061 s | 27.4 MB |
| `experience.validate.mixed` | 10 | 0.693 s | 15.1% | 0.569 s | 34.3 MB |
| `experience.validate.large` | 5 | 5.505 s | 7.5% | 4.691 s | 104.2 MB |
| `agent.context.repository` | 10 | 2.196 s | 5.7% | 1.966 s | 31.7 MB |
| `ecosystem.inspect.repository` | 20 | 2.738 s | 5.9% | 2.403 s | 30.4 MB |
| `verification.syntax.fixture` | 5 | 3.774 s | 4.8% | 3.055 s | 78.4 MB |
| `sentinel.audit.repository` | 10 | 3.944 s | 7.1% | 3.217 s | 31.1 MB |
| `reporting.audit.sarif` | 10 | 4.042 s | 5.2% | 3.339 s | 36.2 MB |

Environment, recorded by the harness itself: Intel i5-6300U, 4 logical CPUs,
container quota 3 cores and 6 GB, Ubuntu 24.04.5 in `swift:6.1`, release
configuration, revision recorded in the evidence.

**These are observations under measured contention, not bounds of any kind.**
An unrelated Playwright suite ran on the host throughout. `loadAverage1m` was
**11.59** on 4 logical CPUs when the run began — recorded in the evidence by the
harness, not only here — and 17.46 when it ended. Contention does not have a
known sign for every workload: it inflates wall clock, and it can also perturb
cache behaviour and scheduling in ways that move a median either way. The short
workloads show the instability plainly, with coefficients of variation of
19–31% where the long ones sit at 5–8%.

Nothing here should be quoted as APEX's overhead. Idle-host benchmarking is
**deferred to R13**:

```sh
./scripts/swift-docker.sh .build/release/apex benchmark run /workspace \
    --allow-benchmark-execution --format json --output <path>
```

Cold-start cost was not measured: every figure is warm, with page caches
populated by the warmup iterations. No comparison against any other tool was
made, so no claim of relative performance is made.

## Certification integrity

`apex certify gate --stage production` on `Fixtures/ReleaseCandidateProject`
exits 1, and the mandatory requirements that do not pass are the right ones:
`native_tests_executed` FAIL because the newest test evidence is past the
24-hour bound the requirement declares, `physical_device_testing` FAIL because
every destination is a simulator, an emulator or the host, and `security_rules`
NOT RUN because no audit report was handed in. An incomplete application cannot
obtain production certification here.

No digest was treated as authentication and no filesystem timestamp as
provenance. `authenticated` remains declared and never produced, because APEX
holds no keys.

## The operator's hook configuration, inspected not modified

Reported because `CLAUDE.md` treats the git guard as load-bearing, and because
this round added an entry to the MCP allowlist that the MCP guard would
otherwise have seen.

- Both scripts are present: `~/.claude/hooks/git-guard.py` (72435 bytes,
  2026-12-05) and `~/.claude/hooks/mcp-guard.py` (4514 bytes, 2026-11-29).
- The **committed** `settings.json` registers both under `PreToolUse`: matcher
  `Bash` to the git guard, matcher `mcp__.*` to the MCP guard.
- The **live working copy has no `PreToolUse` key at all.** Both registrations
  are removed in an uncommitted edit that predates this round.
- No other settings file re-registers either hook.

So at the time of this round neither guard was running. Nothing was changed:
this is the operator's own configuration and theirs to decide. The uncommitted
state is the thing to resolve — either commit the removal deliberately or
restore the registrations.

## Outstanding obligations for R13

Nothing below is removed or quietly closed.

| # | Obligation | Origin | State |
| --- | --- | --- | --- |
| 1 | Full 84-control mutation sweep | R12 brief | **deferred by instruction.** 7 run, 77 unexecuted |
| 2 | `apex_audit_project` versus CLI disagreement on `policy.missing-verification` | **found R12** | **open, root cause undetermined.** Release-blocking candidate |
| 3 | Crash and hang incident evidence | R10 | **unresolved.** Not recorded anywhere in this repository; APEX has no crash-report or hang evidence kind. The nearest constructs are `FailureCategory` and the reliability invariants, which read a producer's own account. A reader for a vendor crash format is a new evidence kind and an ADR, and `CLAUDE.md` already records that a guessed binary parser produces confident numbers that are wrong |
| 4 | Structured diagnostics requirements | R10 | **unresolved**, same reason: no such requirement is recorded in the repository |
| 5 | Idle-host and cold-start benchmarking | R12 | **deferred.** Measured under load 11.6–17.5; observations only |
| 6 | Authenticity and provenance policy | R10 | **deferred.** APEX holds no keys |
| 7 | Distribution compatibility, and the `Skills/`-on-disk packaging requirement | R09 | **deferred** |
| 8 | Gradle and JVM integration execution | R12 | **blocked.** Not installed; deferred by decision, not attempted |
| 9 | Apple SDK, simulator, physical-device verification | R12 | **blocked.** Linux host; `apex doctor` reports `unsupported_on_platform` |
| 10 | Android SDK and emulator verification | R12 | **blocked.** `apex doctor` reports `missing` |
| 11 | Codex MCP interoperability | R12 | **not exercised.** Only Claude Code authorized |
| 12 | `--strict-mcp-config` exiting 0 with the server unreachable | found R12 | **open upstream.** Not APEX's defect, but the installer should verify reachability |
| 13 | Operator hook registrations removed in an uncommitted edit | found R12 | **open, operator's decision.** Reported, not modified |

### Proposed release-blocking requirements

1. A documentation figure must be generated by `generate-examples.sh` or read by
   a test. The stale reference-application row was found by running the baseline,
   not by any gate.
2. Obligation 2 resolved: two tools on one server must not disagree about
   whether evidence exists.
3. Idle-host performance figures before any overhead number is published.
4. The full 84-control sweep green.

## Platform and toolchain capability record

| Capability | State | Evidence |
| --- | --- | --- |
| Swift 6.1.3 compile, typecheck, concurrency, build, test | executed | `swift:6.1` container |
| kotlinc 2.1.20 compile | executed | 4 tests, 64.3 s, JDK and kotlinc mounted read-only |
| Gradle | missing | `apex doctor`; deferred by decision |
| Apple SDK, xcodebuild, simulator, device | unsupported on platform | `apex doctor` |
| Android SDK, emulator | missing | `apex doctor` |
| JVM in the test container | absent unless mounted | the `swift:6.1` image has no JDK; the host has one, which buys nothing without a Kotlin compiler |

No fixture was substituted for native execution. An unavailable capability is
recorded as unavailable.
