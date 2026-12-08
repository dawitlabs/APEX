# Round 13: release engineering and certification

What was executed against the frozen candidate, what it established, and what
it did not. Nothing here is a release. Nothing here was merged, pushed, tagged
or published.

## 1. Candidate identity

- Accepted R12 baseline `046a61bd3d96043480d7da42e7cb27b791eb5acb`, confirmed
  an ancestor of HEAD by `git merge-base --is-ancestor`.
- Branch `round-13-release-certification`, cut from that baseline. Every
  earlier branch is preserved; `git branch` still lists all thirteen.
- **Candidate `30a7e4644993d41e0e509dc5ee9ee83f0c850661`**, five commits,
  working tree clean at the freeze.
- **Source binding
  `dbc3784725b6675bfc6f66aee531367aec553c289b13a7361fba7f7f0277a37d`** — the
  SHA-256 over every file under `Sources`, `Tests` and `Package.swift`, sorted.
- Debug binary at the freeze:
  `d0b546d0d8c004f687a444230d32d388b5ab102c1acc6f9a7e4402e92a4d78ce`.

The five commits:

| Commit | What |
| --- | --- |
| `857cd46` | one verification-evidence resolution for every consumer |
| `6985c4d` | twelve parity tests over six evidence states |
| `1fa1a50` | mutants run in a disposable copy, never in the repository |
| `16fb62d` | the documented structural figures derived from the code |
| `30a7e46` | the captures the parity fix moved, regenerated |

### Why the mutation sweep is bound to the source digest and not to the SHA

A sweep of eighty-four controls takes hours. Documentation written during that
window moves HEAD without changing a byte the mutants are compiled from.
Aborting the sweep for that would be a false alarm; ignoring a change under
`Sources`, `Tests` or `Package.swift` would be a lie. So the harness records
the revision and compares the **binding** before every control, and this
report states both. The claim that no compiled input moved after the freeze is
checkable:

```sh
git diff 30a7e46..HEAD -- Sources Tests Package.swift   # empty
```

## 2. Verification commands and their actual exit codes

Every figure below was produced at the candidate. Exit codes are the real ones,
captured as `cmd > log; code=$?`, never read off a pipe.

| Command | Exit | Result |
| --- | --- | --- |
| `swift build` | 0 | clean |
| `scripts/test-accounting.sh` | 0 | 1302 registered, 1298 executed, 4 skipped, 0 failed, 0 errored |
| `scripts/generate-architecture-policy.sh --check` | 0 | 15 layers, 143 forbidden edges, policy current |
| `scripts/check-figures.sh` | 0 | 8 figures checked, 0 moved |
| `generate-examples.sh --check` | 0 | 53 captures and README.md byte-identical |
| `apex audit /workspace` | 0 | PASSED, 0 new findings, 33 rules clean, 19 incomplete, 89 evaluations over 281 sources |
| `scripts/mutation-isolation-controls.sh --with-docker` | 0 | 26 assertions, 0 failed |
| `swift test --filter RealKotlinTests` (toolchain mounted) | 0 | 4 of 4 executed against kotlinc 2.1.20, 52.4 s |
| `apex certify gate` `BrokenReleaseCandidate --stage internal_testing` | 1 | FAILED, 7 blockers — the negative control |
| `apex certify gate` `ReleaseCandidateProject --stage production` | 1 | FAILED, 4 blockers, all needing hardware this host has not got |
| `scripts/check-accounting-controls.sh` | 0 | 9 assertions, 0 failed — every documented refusal fires |
| `scripts/check-links.sh` | 0 | 554 relative links in 170 files, none broken |
| `gitleaks detect` | 0 | 160 commits, 6.56 MB, no leaks found |
| `codex exec` against the MCP server | 0 | connected, three tools invoked |
| Full 84-control mutation sweep | *see section 4* | |

`apex doctor`, run inside the `swift:6.1` container, reports `swift` and `git`
available, `apple.sdk` and `cocoapods` `unsupported_on_platform`, and the
Android SDK, Gradle, JDK and `kotlinc` `missing`. That is the honest reading
**for that container**: the Kotlin suite above executed in a separate
invocation with the host's JDK and compiler mounted read-only, which is a
different environment and not a contradiction. Say which.

## 3. Test accounting

1302 registered, 1298 executed, 4 skipped, 0 failed, 0 errored, from the
toolchain's own xUnit output rather than from a transcript.

- `registered - executed` is exactly the four `RealKotlinTests` cases excluded
  by `.enabled(if: kotlinToolchainAvailable)`. They are reported as skipped and
  never as passing.
- Those same four **did** execute in a separate run with the toolchain mounted,
  under `APEX_REQUIRE_KOTLIN_TOOLCHAIN=1`, which turns the skip into a failure
  so a run that found no compiler cannot read as a pass. The two runs must not
  be added together.
- R12 recorded 1290 and 1286. The twelve new tests are the parity suite, and
  `1290 + 12 = 1302` reconciles exactly.
- A parameterized function counts as one in both columns, so the number of
  individual argument cases that ran is larger than either and is recorded in
  no field of that format.

## 4. Mutation accounting, and how interruption is handled now

### The defect being fixed

R12's interrupted mutation run left a planted bypass in
`Sources/ApexExperience/NetworkVerifier.swift` as an uncommitted edit, and
compiled it into `.build/debug/apex`. Three things had to be true at once: the
run was backgrounded, the restore was a shell trap, and the only pristine copy
lived in a `mktemp` directory that was later cleared. A `SIGKILL` skips a trap,
so the safety property rested on something that does not always run.

### What replaces it

Mutations are written to a disposable copy of the working tree under
`.build/mutation/tree`. The repository is mounted into no container during a
mutation run: the copy carries its own `scripts/swift-docker.sh`, which derives
its mount from its own location, so the compiler physically cannot reach the
canonical sources. Observed live, from `docker inspect` of a running mutant:

```
<project>/.build/mutation/tree -> /workspace (rw=true)
```

and the repository root appears in no mount. Three consequences:

- **A kill at any instant leaves the canonical tree byte-identical**, because
  nothing ever wrote to it. This is structural, not a cleanup step.
- **The restore reference is the repository itself, opened read-only.** There
  is no backup to lose. The `mktemp` directory is gone from the design.
- **Artifacts land in the copy's own `.build`.** The canonical binary is
  digested before and after and must not move.

The runner is invoked from inside the copy. That matters because CI passes
`RUNNER=env` to use its native toolchain and `env` does not change directory:
without it the mutation would sit in the copy while the test compiled the
canonical sources, and **every control would have been vacuous while reporting
normally**. A dedicated control now proves the runner's working directory.

It fails closed. An abandoned lock means the previous run may have died with a
mutation planted, so the copy is discarded rather than reused. Two runs cannot
share one tree. A mutation that leaves the copy identical to the repository is
reported rather than counted. A sweep aborts if the binding moves underneath
it. Results are one file per control under `.build/mutation/results`, bound to
a candidate, so `--resume` continues an interrupted sweep instead of
restarting it, and a candidate change discards results rather than mixing
them.

### The isolation gate

`scripts/mutation-isolation-controls.sh --with-docker`: **26 assertions, 0
failed, exit 0.** Every one of them breaks something first.

| Control | What it establishes |
| --- | --- |
| `sigterm` | A bypass was live at the kill; canonical sources and binary byte-identical; git reports the tree exactly as found, untracked files included; the TERM path released its lock |
| `sigkill` | The same four, and that the KILL path leaves its lock behind — which is how the next run learns it was killed |
| `stale-scratch-state` | The killed run did leave a planted bypass; the abandoned lock was recognised, not honoured; the copy was re-materialised; the bypass is gone; the new copy matches the repository byte for byte |
| `concurrent-execution` | A second run refuses with exit 2 and names the holder |
| `integrity-check-sensitivity` | A one-character edit moves the digest, and restoring the file restores it — the instrument can go red |
| `runner-working-directory` | The runner was invoked from the copy, and the sources it would compile are the mutated ones |
| `container-mount` | The runner derives its mount from its own location, and the harness invokes the copy's runner |
| `real-docker-interrupted-build` | A real container build killed mid-compile: canonical sources and binary byte-identical, the mutant's artifacts in the copy's `.build`, and the abandoned container collected by id |

It is also in CI now, without `--with-docker`, since there is no
container-in-container there.

**One unplanned demonstration.** This session was interrupted while the real
Docker control had a mutation planted and a container compiling — the exact R12
failure mode, backgrounded and killed. On resume the canonical digest was
`e1f06672a2e8db0af697cff0c52d7ac72b62ca0fb7ec72e0336824333807c30b`, identical
to the value recorded before any mutation run. Accidental, and the strongest
single piece of evidence here.

**And one false alarm worth recording.** An earlier run of these controls
reported `canonical sources changed`. It was correct: a source file had been
edited thirty seconds into the run — by me, working on something else. The
instrument was right and the operator was wrong, which is the better way round
and the reason the brief says not to touch the candidate while a sweep runs.

### Sweep results

**84 registered, 84 touched, 84 caught, 0 survived. Exit 0.** Run against
candidate `30a7e46` with `APEX_CONTAINER_CPUS=2`, sequentially, in the
disposable copy, 14:32 to 15:10. Counted with
`./scripts/mutation-tests.sh --list | wc -l`, never from prose: a
`grep -c 'if selected '` now matches the harness's own machinery and answers
86.

Four areas can be counted from the control names themselves, and are:

| Area | Controls | Derived from |
| --- | --- | --- |
| Certification | 13 | `certification-*` |
| Networking | 10 | `network-*` |
| Design | 8 | `design-*` |
| Agent layer | 7 | `agent-*` |
| **Named prefixes** | **38** | |
| Everything else | 46 | names are not prefixed by area |
| **Total** | **84** | `--list \| wc -l`, and the figures gate |

**The fourteen-way breakdown in CLAUDE.md is prose, and no gate derives it.**
Grouping instead by the harness's own section comments gives a different
answer — Design 17 rather than 8 — and the reason is not a miscount in either
place: five Ecosystem controls, three authorization controls and one Markdown
boundary control sit under the `# --- Design ---` header with no header of
their own. Both methods total 84, every control was caught, so the sweep's
result does not depend on which grouping is right. It is recorded here as an
observation rather than fixed, because adding four section comments to make the
prose checkable is a change to the harness, and the harness is the instrument
this round has already rebuilt once.

Four checks that the sweep was not vacuous, because 37 minutes for 84 controls
is faster than it sounds and a harness reporting "caught" while selecting
nothing is the specific failure this one has had before:

- **`--list` reports 84 and the accounting touched 84.** Registered and
  executed are compared by the harness, not by a reader.
- **No control reported `NOT PLANTED`.** A mutation that leaves the copy
  identical to the repository is reported rather than counted as caught.
- **No control was caught by zero tests.** Every one names the tests that went
  red: 37 were caught by one, and the rest by between two and forty. One test
  is enough, and the one-test cases are the point — a guard with a single
  dedicated test is still a guard.
- **The binding never moved.** Seven documentation and script commits landed
  during the sweep, and none touched `Sources`, `Tests` or `Package.swift`, so
  the pre-control guard never fired.

The speed is explained rather than assumed: only the first control pays for a
cold build in the copy (356 s). The rest are incremental rebuilds against
narrow test filters, 10 to 20 s each.

**Canonical integrity, verified by the harness at the end of the run:**

```
canonical sources unchanged: dbc3784725b6675bfc6f66aee531367aec553c289b13a7361fba7f7f0277a37d
canonical binary unchanged:  d0b546d0d8c004f687a444230d32d388b5ab102c1acc6f9a7e4402e92a4d78ce
mutation tree discarded.
```

Both are identical to the values recorded at the freeze in section 1. The R12
defect — a planted bypass left in a source file and compiled into the
development binary — cannot be reproduced by this harness, and the run that
proves the guards work no longer risks the thing it is testing.

## 5. CLI and agent evidence parity

### The root cause

R12 found `apex audit` and the MCP `apex_audit_project` tool disagreeing about
`policy.missing-verification` on the same tree, from the same binary, at the
same moment: the CLI read `passed`, the tool read `not_executed` with the
summary *"2 verification checks are required but no evidence exists"* — about a
directory holding six runs, which the same server's `apex_latest_verification`
could read. R12 did not determine the cause and changed nothing.

The cause was two evidence resolutions rather than one:

| Caller | What it passed to the rule engine |
| --- | --- |
| `SentinelCommands.swift:60` and `:237` (CLI) | the latest bundle, unconditionally |
| `AgentTools.swift:263` and `ContextEngine.swift:94` (agent) | `freshness.isCurrent ? bundle : nil` |

APEX's own stored run records revision `bc5354c1` against a different HEAD, so
the agent layer handed the rule `nil`, and the rule could only report the
absence it had been given. Two further defects sat underneath:

- **The message was false.** "No evidence exists" was printed about evidence
  that existed and was readable.
- **Withholding hid real failures.** A required check recorded as *failed* in a
  stale run was invisible to the agent layer entirely — a worse error than the
  false pass it was guarding against.
- **`try?` collapsed four states into one `nil`** at all four call sites: never
  verified, unreadable, and belonging to another project were indistinguishable
  from each other.

### The fix

One resolver, `VerificationEvidenceResolution.resolve`, in `ApexReporting` —
which both `ApexCLI` and `ApexAgent` already depend on, so no new edge entered
the graph and the architecture policy is unchanged at 15 layers and 143
forbidden edges. It distinguishes `available`, `absent`, `unreadable` and
`foreignProject`, and carries the freshness and the reason. `RuleContext` holds
the resolution rather than a bare bundle, so a rule can state what it was
given.

`policy.missing-verification` is version 2, because its meaning changed. The
principle it now encodes: **evidence that is not current can condemn but
cannot absolve.** A recorded failure is still a finding whatever the revision,
because over-reporting is the safe direction. A recorded pass is `inconclusive`
unless the run records the revision the tree is checked out at. An unreadable
or foreign run is `inconclusive` with the reason named — so an attacker who
corrupts the evidence file, or drops another project's run in beside it, cannot
thereby make a required check read as satisfied.

### Parity, observed at the candidate

Both surfaces, same tree, same binary:

| Source | Outcome | Summary |
| --- | --- | --- |
| `apex audit --format json` | `inconclusive` | All 2 required verification checks have passing evidence, recorded against a revision this tree is not checked out at. |
| MCP `apex_audit_project` | `inconclusive` | *byte-identical to the row above* |

Compared mechanically, not by eye: outcome identical `True`, summary identical
`True`. The MCP digest reports `verificationFreshness: stale_revision`
alongside, so the agent sees the staleness and the rule's verdict agree.

### Regression coverage

`Tests/ApexTests/VerificationParityTests.swift`, 12 tests. The rule at the
centre of the blocker had **no unit test at all** before this round, which is
how two surfaces came to disagree about it and nothing noticed.

| State | Covered by |
| --- | --- |
| valid and current | `current`, `currentPasses` |
| missing | `absent`, `absentIsNotExecuted` |
| stale | `stale`, `staleCannotAbsolve`, `staleCanCondemn` |
| foreign | `foreignProject`, `unusableIsNotAbsent` |
| modified / unreadable | `unreadable`, `unusableIsNotAbsent` |
| unavailable (no revision either side) | `revisionUnknown`, `staleCannotAbsolve` |
| **both surfaces agree** | `surfacesAgree`, parameterized over three recorded revisions |

`surfacesAgree` runs the rule engine and an in-process `MCPServer` over one
temporary project and requires the same outcome **and the same summary** from
both. A temporary directory is not a git checkout, so its evidence is
`revision_unknown` — exactly the condition that diverged, which makes this the
regression test for the blocker rather than a test near it.

## 6. Supported and unverified platform matrix

| Capability | State | Evidence |
| --- | --- | --- |
| Swift 6.1.3: build, syntax, typecheck, concurrency, test | **verified** | `swift:6.1` container; 1298 tests executed; 18 of 235 files in concurrency range |
| kotlinc 2.1.20 compile | **verified** | 4 tests, 52.4 s, JDK and compiler mounted read-only, gate armed by `APEX_REQUIRE_KOTLIN_TOOLCHAIN=1` |
| Claude Code MCP invocation | **verified** (R12, 2.1.337) | server connected, 11 tools discovered, 3 invoked |
| Codex MCP invocation | **verified** (R13, 0.174.0) | spawned the server, invoked `apex_project_inventory`, `apex_list_rules`, `apex_audit_project`; answered `RULES=30`, `INVENTORY=APEX/198`, `AUDIT=passed (0 findings)`, all three cross-checked against the CLI |
| Source distribution (`git archive` → build → install) | **verified** | section 10 |
| Gradle | **blocked** | not installed; `apex doctor` reports `missing` |
| Android SDK, emulator, device | **blocked** | `apex doctor` reports `missing` for `android.sdk`, `android.platforms`, `android.build-tools`, `android.cmdline-tools` |
| Apple SDK, xcodebuild, simulator, device | **unsupported** | Linux host; `apex doctor` reports `unsupported_on_platform` for `apple.sdk` and `cocoapods` |
| Physical device of any kind | **unsupported** | there is none attached, and `apex certify gate --stage production` correctly refuses on that basis |
| Signed artifact verification | **unsupported** | APEX holds no keys; `authenticated` is declared and never produced |

No fixture stood in for native execution. An unavailable capability is recorded
as unavailable, and an `apex certify gate --stage production` for an Apple or
Android product **cannot** pass on this host — which is the correct outcome,
not a limitation to route around.

## 10. Distribution verification

APEX has exactly one supported distribution method, and it is build-from-source.
No Homebrew formula, no registry entry and no binary release exists; the
[ROADMAP](../../ROADMAP.md#distribution) defers all three until the owner
approves publication, and
[Documentation/certification/apex-cli-policy.md](../certification/apex-cli-policy.md)
records why `.apex/release.json` is not installed. So "distribution
compatibility" here means: does a clean export of this candidate build and work
in an environment that shares nothing with the development tree.

Executed, in an isolated directory with its own `HOME`:

| Step | Exit | Result |
| --- | --- | --- |
| `git archive HEAD` into an empty tree | 0 | 645 files, no `.git`, no `.build`, no evidence directory |
| `swift build -c release` in the export | 0 | clean |
| `apex doctor` from the export's own binary | 0 | full capability table |
| `apex agent install --claude --scope user` | 0 | 11 skills written |
| `apex agent status` | 0 | reports them installed |
| one skill edited by hand, then `apex agent uninstall` | 0 | 10 removed, the edited one **PRESERVED** |

The packaging requirement from R09 still stands and is still a requirement
rather than a defect: the agent layer reads `Skills/` from disk, so a
distribution that ships only the binary would break `agent install`,
`uninstall`, `status` and the skills half of `doctor`. Embedding the skills in
the executable would be an ADR, not an edit. The `git archive` export carries
`Skills/`, which is why the run above works.

## 7. Benchmark methodology and results

**Not executed at this candidate, deliberately.** Phase 4 asks for idle-host
cold and warm figures. Throughout this round the host carried a `loadAverage1m`
between 3.6 and 9.7 on 4 logical CPUs, with another agent session, a browser
and eight unrelated containers running. R12's figures were taken at load
11.6–17.5 and are explicitly observations rather than bounds; taking another
contended set would add noise, not evidence.

The owner has undertaken to idle the machine and signal when it is free. Until
then obligation 5 stays open and **no overhead figure is published**. R12's
table remains in
[round-12-application-validation.md](round-12-application-validation.md) under
its own contention warning and is not restated here as though it were new.

What is prepared, so the measurement is one command when the host is quiet:

```sh
./scripts/swift-docker.sh swift build -c release
./scripts/swift-docker.sh .build/release/apex benchmark run /workspace \
    --allow-benchmark-execution --format json --output .build/bench-idle.json
```

The harness records the environment itself — CPU model, logical CPUs, container
quota, OS, configuration, revision and `loadAverage1m` at the start and end of
the run — so a contended run cannot later be mistaken for an idle one. Cold
start is the part R12 never measured at all: every figure there is warm, with
page caches populated by the warmup iterations, and a cold number needs the
caches dropped between repetitions, which is a privileged operation on this
host and is therefore **not** being done without a separate authorization.

Contended and idle figures will be kept in separate tables. No comparison
against any other tool has been made, so no claim of relative performance
exists.

## 8. Obligations, reconciled against code and executed evidence

Classified in the certification vocabulary: **verified** (executed at this
candidate), **partial** (established, but not at this candidate or not in
full), **unsupported** (this machine cannot), **blocked** (a tool is absent),
**deferred** (a decision, usually needing an ADR). Nothing is quietly closed.

| # | Obligation | Origin | State | Basis |
| --- | --- | --- | --- | --- |
| 1 | Full 84-control mutation sweep | R12 | **verified** | 84 of 84 caught, 0 survived, exit 0 at `30a7e46`; canonical digests unchanged (section 4) |
| 2 | `apex_audit_project` vs CLI disagreement | R12 | **verified fixed** | one resolver; 12 tests; both surfaces byte-identical at the candidate (section 5) |
| 3 | Crash and hang incident evidence | R10 | **deferred** | no such evidence kind exists — grep for `crashReport`/`hangReport` returns nothing, and no `ReleasePolicy` requirement kind covers it. A reader for a vendor crash format is a new evidence kind and an ADR, and CLAUDE.md already records that a guessed binary parser produces confident numbers that are wrong |
| 4 | Structured diagnostics requirements | R10 | **deferred** for the requirement, **partial** for interoperability | no `structured_diagnostics` requirement kind exists in `ReleasePolicy`. SARIF interoperability itself was established in R12 and is not re-executed here (row 6) |
| 5 | Idle-host and cold-start benchmarking | R12 | **deferred** | host not idle; section 7 |
| 6 | Independent SARIF validation | R12 | **partial** | validated in R12 against the OASIS SARIF 2.1.0 schema and consumed by `sarif-tools` 3.0.5. Neither tool is installed on this host now (`check-jsonschema` absent), so it was **not re-executed at this candidate**. The SARIF writer did not change this round, which is an argument and not evidence |
| 7 | Evidence authenticity and provenance | R10 | **deferred** | APEX holds no keys. `EvidenceTrust.authenticated` is declared and never produced — no code assigns it, and its own explanation says a requirement for it cannot be satisfied here. Reversing that is an ADR |
| 8 | Distribution compatibility, and `Skills/` on disk | R09 | **verified** for the one supported method | section 10. Homebrew, a registry entry and a binary release remain deferred by the ROADMAP |
| 9 | Gradle and JVM integration execution | R12 | **blocked** for Gradle, **verified** for Kotlin | `gradle` not installed. kotlinc 2.1.20 executed four tests at this candidate |
| 10 | Apple SDK, simulator, physical-device verification | R12 | **unsupported** | Linux host; `apex doctor` reports `unsupported_on_platform` |
| 11 | Android SDK and emulator verification | R12 | **blocked** | `apex doctor` reports `missing` |
| 12 | Codex MCP interoperability | R12 | **verified** | Codex 0.174.0 invoked three tools for real; section 6 |
| 13 | `--strict-mcp-config` exiting 0 with the server unreachable | R12 | **deferred**, upstream | not APEX's defect. R12 suggested the installer verify reachability; `apex agent doctor` is documented as "a lookup, never an execution", so adding a probe reverses a stated contract and is an ADR rather than an edit |
| 14 | Operator hook registrations removed in an uncommitted edit | R12 | **resolved** | section 11 |
| 15 | Real transport instrumentation | R10/R12 | **verified** | 13 tests over a real `127.0.0.1:0` socket, re-executed in the 1298 |
| 16 | Process termination and recovery | R10/R12 | **verified**, bounded | 4 tests spawn a child, confirm its write observable, then `SIGKILL`. Surviving `SIGKILL` is not surviving power loss: nothing was fsync'd and no write barrier was tested |
| 17 | Distributed correctness scenarios | R10/R12 | **verified**, bounded | 9 tests over the same socket: duplicate delivery, idempotency, ordering, conflict handling, partition recovery. One host, one process tree |
| 18 | A documentation figure must be read by something | R12 proposal | **verified, partially** | `scripts/check-figures.sh` derives 8 structural figures and is in CI. It does not parse prose, by design — see the residual in section 9 |

### Still open, and what each needs

1. **Idle-host benchmarks** — one command, when the owner frees the machine.
   The only item still outstanding.
3. **SARIF re-validation at this candidate** — needs `check-jsonschema` and
   `sarif-tools` installed into a throwaway virtual environment. Not done
   because installing tooling was not authorized for this round.
4. **Crash/hang evidence and a structured-diagnostics requirement** — each an
   ADR before any code.
5. **Apple, Android, Gradle and device validation** — hardware and toolchains
   this host has not got. Not closable here at all.

## 9. Evidence trust limitations

Everything in this report is subject to the boundaries APEX documents about
itself, and three of them bite directly on the certification above.

- **A gate reads reports the caller names.** `apex certify gate` runs none of
  the engines it judges: `--audit-report` and its siblings are paths with no
  signature and no chain of custody, and a clean report for a dirty tree
  passes. What is enforced is the recorded path,
  `maximumEvidenceAgeHours` against the file's modification time, and
  `source_correspondence` requiring a clean tree.
- **A document read from a path cannot exceed `integrity_checked`**, whatever
  it claims, and a matching digest proves correspondence with an expected
  digest, not the authenticity of the producer. A filesystem timestamp is never
  a creation time.
- **The verification evidence this round's fix resolves is still a recorded
  outcome.** The rule reads what a previous run wrote. It does not re-run the
  check and cannot detect a record edited by hand, which is why the
  correspondence it now enforces is a revision comparison and not a claim about
  bytes.

Three limitations belong to this round's own work:

- **`check-figures.sh` does not parse prose.** Numbers in documentation are
  often rhetorical — "fifteen rules with stated limitations beat fifty
  heuristics" is an argument, not a count — and a gate that grepped digits out
  of Markdown would cry wolf until somebody disabled it. **So a figure that
  appears only in prose, in no gate and no test, is still unguarded.** Two were
  found stale this round by reading, not by any gate: `17 of 222` discovered
  Swift files in both CLAUDE.md and AGENTS.md, where the binary's own capture
  says 18 of 235.
- **Two gates were added after that limitation was written, and they narrow
  it rather than closing it.** `check-accounting-controls.sh` makes the test
  accounting's own six refusals fire, and `check-links.sh` resolves all 554
  relative links — which found a citation carrying both a nonexistent filename
  and the wrong ADR number. Neither reads prose, so the residual stands: a
  number stated only in documentation is still guarded by reading.
- **The isolation controls stub the runner for the kill paths.** Four of the
  eight controls replace the container with a stub so the kill lands
  deterministically in seconds. The container path is covered separately by
  `real-docker-interrupted-build` and by the mount inspection, but a stub is
  not a container and the report says which is which.
- **The `foreignProject` check compares a project name.** A run whose
  `projectName` matches but whose contents belong elsewhere is not detected by
  it. That is a narrower guarantee than the digest binding `apex certify gate`
  applies to reports, and it is the right one for this path only because the
  rule's verdict is now also bound to the revision.

## 11. Operational safety

### The guards

R12 recorded that the operator's `PreToolUse` hook registrations had been
removed in an uncommitted edit, leaving the repository's own protections
unenforced. They were restored this round, **with the owner's explicit
authorization and nothing else in that file touched**, after a backup to
`settings.json.pre-r13-backup`:

| Event | Matcher | Hook | On failure | Timeout |
| --- | --- | --- | --- | --- |
| `PreToolUse` | `Bash` | `git-guard.py` | `block` | 60 s |
| `PreToolUse` | `mcp__.*` | `mcp-guard.py` | `block` | 10 s |

Both are registered, both block rather than warn, and `git-guard` **was
observed firing in this session**, which is the only reason to believe it is
live:

```
BLOCKED by git-guard: this command stages files and commits in one step, so the
secret scan cannot see what will be committed.
```

That is the gate working as designed — a combined `git add && git commit` hides
from the scan exactly the thing the scan exists to see — and every commit in
this round was made as a separate `git add`, inspect, `git commit`.

The guard scripts are not marked executable, which is correct rather than a
defect: the registration invokes `/usr/bin/python3 -I <path>`, so the
interpreter is named explicitly and the mode bit is not consulted.

### What a hook cannot do

`Documentation/hooks.md` already records that this is not a complete boundary,
and this round is a worked example: no `PreToolUse` hook saw the file that R12's
interrupted mutation run corrupted, because the corruption came from a process
the harness had already been allowed to start. **A hook gates the request, not
what the process does afterwards** — which is why the mutation fix is
structural (the repository is mounted into no container) rather than another
check.

### Secret scanning

`gitleaks detect` over the full history: 160 commits, 6.56 MB, **no leaks
found**, exit 0. Every commit this round was also inspected with
`git diff --cached` before being made, and the regenerated captures were
grepped for home paths, addresses and token-shaped strings — 0 hits. The
captures rewrite absolute paths as `<project>` and `<home>` placeholders by
design, which is what makes 53 committed command transcripts safe to ship.

### Accounting robustness

Required by Phase 1 and now executed: `scripts/test-accounting.sh` refuses six
kinds of untrustworthy run, and `scripts/check-accounting-controls.sh` makes
every one of them fire — **9 assertions, 0 failed, exit 0**.

| Condition | Required behaviour | Observed |
| --- | --- | --- |
| No xUnit record | exit 3, reason named | `no XML in .build/test-accounting` |
| Record does not parse | exit 3, reason named, not a traceback | `not parseable XML … establishes nothing about this run` |
| Run registered nothing | exit 1 | `no test was registered, which is not a passing suite` |
| Clean record, non-zero exit | exit 1 | `the suite exited 4; the counts above are reconciled, not passing` |
| Failures recorded, zero exit | exit 1 | `the suite recorded 1 failure(s) and 0 error(s)` |
| Attributes disagree | exit 1, both figures reported | `3 <testcase> elements but tests=1 plus skipped=0` |

The fourth row is the one that matters most: for one round a red suite reported
green through this script, and until now nothing had ever made that path fire.
The controls also preserve and restore the expensive real record, and assert
that it came back.

## 12. Release-readiness verdict

**CONDITIONAL PASS**, for a portable open-source release candidate, with two
pieces of evidence outstanding and listed. This is not a release and nothing
was published.

Distinguishing the two questions the brief asks to keep apart:

- **Is APEX ready to be released as open source?** Yes, conditionally. Both
  R12 P0 defects are fixed at the root rather than hidden, the fixes carry
  regression tests and negative controls that have been made to fail, the one
  supported distribution method was validated end to end in an isolated
  environment, the suite is green with its counts reconciled by a gate whose
  own refusals now fire, the architecture policy and the documented figures are
  derived rather than asserted, and the secret scan is clean over the full
  history.
- **Can APEX certify a mobile application for production?** **No, and it says
  so.** On this host an Apple or Android `production` gate cannot pass, because
  `native_tests_executed` and `physical_device_testing` are mandatory and this
  machine has no Apple SDK, no Android SDK and no device. That is the designed
  outcome, demonstrated by the two certification controls in section 2.

### What makes it conditional

The mutation sweep has since **completed: 84 of 84 caught, 0 survived, exit
0**, with the canonical source and binary digests identical to the freeze. One
item remains.

| # | Outstanding | Effect if it goes the other way |
| --- | --- | --- |
| 1 | Idle-host benchmarks | No performance claim is made at all until they run, so this cannot turn into a wrong claim — only into a gap that stays open |

That is the only reason this is not an unconditional pass for a portable
release, and it is a gap in evidence rather than a doubt about the code: the
host has not been quiet at any point in this round, and a contended figure
would be worse than none.

Nothing else is pending. Everything else in the obligation ledger is verified,
or classified `unsupported`, `blocked` or `deferred` with the reason and the
evidence, and no unavailable capability is recorded as verified anywhere.

### What this verdict does not cover

- **Zero findings is not complete verification.** APEX's own audit reports 33
  rules clean and **19 incomplete**, and 301 recorded limitations are hidden
  from the default rendering. A clean gate means the rules that ran found
  nothing, and nineteen established nothing at all on this project.
- **No synthetic evidence was promoted.** `apex network simulate` traces
  declare `synthetic`, the fixtures declare `imported`, and no fixture stood in
  for a native or production reading anywhere in this report.
- **The evidence in this report is mostly `integrity_checked` at best.** APEX
  holds no keys, so nothing here is `authenticated`, and a document read from a
  path cannot exceed that level however it is labelled.

## 13. Proposed release version, and the launch materials

### Version: 0.2.0

`CHANGELOG.md` records `[0.1.0] - 2026-12-05` as released and everything since
as unreleased, and `Apex.version` still reads `0.1.0`. Twelve rounds of work
sit between them, including fourteen modules that 0.1.0 does not describe.
**0.2.0** is the minor bump the repository's own policy calls for: below 1.0 it
states that the CLI surface, the configuration schema and the evidence schema
may change between minor versions, which is exactly the promise APEX can keep
today.

Not 1.0, and the reasons are in this report rather than in taste: Apple,
Android and Gradle verification have never executed anywhere; `authenticated`
evidence is declared and unimplementable without a keystore; stages 6 and 7 of
model validation are unestablished; and there is no published distribution
channel yet.

**The bump is deliberately not applied in this candidate.** `Apex.version` is
in `Sources`, so editing it would move the source binding the running mutation
sweep is bound to and invalidate every control already recorded. It also
appears in 53 committed captures and in committed evidence and benchmark
fixtures, all of which would need regenerating. So it belongs in the release
commit, after review, as:

1. `Apex.version = "0.2.0"`.
2. `CHANGELOG.md`: `[Unreleased]` → `[0.2.0] - <date>`.
3. `scripts/generate-examples.sh` to rewrite the 53 captures and the README
   blocks, then `--check` to prove they are byte-identical.
4. `SECURITY.md`'s supported-versions table: `0.1.x` → `0.2.x`. It is the one
   release-facing document that names a version, and the gates do not read it.
5. Re-run the mutation sweep, or re-bind it: a version string is not a guard,
   but the binding is a digest and does not know that.

### Launch materials, and their state

| Material | File | State |
| --- | --- | --- |
| README and quick start | `README.md` | Correct; its 21 spliced blocks are captured from the binary and verified byte-identical |
| Architecture | `CLAUDE.md`, `AGENTS.md`, 28 ADRs | Correct; the layer graph is derived into `.apex/config.json` and enforced |
| Support and limitations | `README.md`, `Documentation/ecosystem/platform-support.md`, seven per-module `limitations.md` | Present; section 6 is the matrix for this candidate |
| Claude Code and Codex integration | `Documentation/agent/installation.md`, `model-validation.md` | **Corrected this round**: the Codex rows, the skill count, and the truncation trap |
| Skills | `Skills/`, eleven with `SKILL.md` | Correct; count derived by the figures gate |
| Contributing | `CONTRIBUTING.md` | Present, 119 lines |
| Security policy | `SECURITY.md` | Present, 54 lines |
| Licence and attribution | `LICENSE` (Apache 2.0), `NOTICE` | Present; **zero third-party core dependencies**, preserved |
| Changelog | `CHANGELOG.md` | **This round's entries added** |
| Release notes | — | Draft below; not written to a file, because the version is not applied |
| Reproducible examples | `Examples/`, 53 captures | Verified byte-identical to a fresh run |

### Draft release notes for 0.2.0

> APEX is a verification tool for Swift and Kotlin projects. It runs the real
> compiler and the real test suite, records what actually executed, and refuses
> to turn an unrun check into a passing one. Fifteen targets, thirty policy
> rules, eleven read-only MCP tools for a coding agent, and no third-party
> dependencies in the core.
>
> What it will not do is as much the point as what it will. There is no overall
> score. A host-process measurement is never reported as a device, frame or
> battery measurement. A design audit is arithmetic over declarations, because
> nothing is rendered. An interaction trace is evidence about a trace. A
> certification pass means the evidence satisfied the requirements the project
> itself declared for one stage, and no store API was called. On a Linux host,
> an Apple or Android production gate cannot pass, and that is the correct
> answer rather than a limitation to route around.
>
> Below 1.0 the CLI surface, the configuration schema and the evidence schema
> may change between minor versions. Each schema carries its own version and
> refuses input it does not understand.

Everything above is **prepared, not published.** No merge, no push, no tag, no
release, no external deployment.
