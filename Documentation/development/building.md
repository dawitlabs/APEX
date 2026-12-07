# Building, testing and running APEX

## Requirements

- Swift 6.1 or newer, **or** Docker with the `swift:6.1` image.
- No network: APEX has no third-party dependencies, so builds resolve nothing.

APEX is developed on a host with no native Swift toolchain, so the container
path is the one that is exercised daily. Both are supported.

Nothing here is needed to **verify** a Kotlin project, and nothing here is
installed by APEX. The four toolchain roles, which are easy to confuse, are
separated in [ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md).

## With a native toolchain

```sh
swift build                      # debug build, binary at .build/debug/apex
swift build -c release           # release build
swift test                       # the whole suite
swift test --filter CLI          # one suite
.build/debug/apex --help
```

## Without a native toolchain

`scripts/swift-docker.sh` runs any command inside the pinned image with the
repository as the only mount, no network, no credentials, no SSH agent and no
Docker socket, as a non-root user, with bounded memory and CPU.

```sh
./scripts/swift-docker.sh swift build
./scripts/swift-docker.sh swift test
./scripts/swift-docker.sh .build/debug/apex --help
```

Environment overrides:

| Variable | Default | Purpose |
| --- | --- | --- |
| `APEX_SWIFT_IMAGE` | `swift:6.1` | Toolchain image, ideally pinned by digest |
| `APEX_ALLOW_NETWORK` | `0` | Set to `1` only when a build must fetch a project's dependencies |
| `APEX_CONTAINER_MEMORY` | `6g` | Memory ceiling |
| `APEX_CONTAINER_CPUS` | `3` | CPU ceiling |

### Which binary runs where

A binary built inside the container links that container's Swift runtime. On a
host with no Swift installed it will not run:

```sh
$ .build/debug/apex --version
error while loading shared libraries: libswiftSwiftOnoneSupport.so: cannot open shared object file: No such file or directory
```

That is expected. On such a host, run APEX inside the container, which is also
where `swift` and `swiftc` exist for it to invoke:

```sh
./scripts/swift-docker.sh .build/debug/apex verify /workspace --checks swift.syntax
```

The repository is mounted at `/workspace`, so use container paths when passing a
project path.

### A binary that does run on the host

That restriction applies to a default build only. Linking the Swift runtime
into the executable removes it:

```sh
./scripts/swift-docker.sh swift build -c release --static-swift-stdlib
./.build/release/apex --version          # runs on a host with no Swift at all
```

Measured on 2026-12-05: built in the container on Ubuntu 24.04, run on the Arch
development host, which has no Swift toolchain.

```sh
$ readelf -d .build/release/apex | grep NEEDED
  libm.so.6   libstdc++.so.6   libgcc_s.so.1   libc.so.6   ld-linux-x86-64.so.2
```

No `libswift*` appears, so the Swift runtime is inside the binary. 71 MiB as
built, 55 MiB after `strip`.

Two things this is not:

- **It is not static linkage.** `ldd` resolves five libraries. Do not describe
  it as a static binary on the strength of the flag's name; read the `readelf`
  output.
- **It is not portable to older distributions.** The highest symbol version it
  requires is `GLIBC_2.38`, so it needs glibc 2.38 or newer: Arch, Ubuntu
  24.04, Fedora 39 and later. It will not run on Ubuntu 22.04 or Debian 12.
  glibc is backward compatible, not forward compatible, so a release must be
  built on the oldest distribution it claims to support.

The fully static, libc-free build needs Swift's Static Linux SDK and has not
been attempted; see
[ADR 0011](../decisions/0011-distribution-without-a-swift-toolchain.md).

This is the binary to use when driving APEX from the host, and the one the
Kotlin provisioning runbook assumes:
[kotlin-toolchain-provisioning.md](kotlin-toolchain-provisioning.md).

## Verifying another project

Mount the project read-write next to the repository and run APEX against it:

```sh
docker run --rm \
  --user "$(id -u):$(id -g)" --env HOME=/tmp \
  --network=none \
  --volume "$PWD:/workspace" \
  --volume "/path/to/target:/target" \
  --workdir /workspace \
  swift:6.1 \
  .build/debug/apex verify /target --checks swift.syntax
```

Keep `--network=none` unless an authorized build needs to fetch the target's
dependencies. Mount no credentials: an authorized build or test run executes the
target's code.

## The test suite

**653 registered, 4 skipped, 649 executed, 649 passed, 0 failed** — one
`ApexTests` target, 74 suites, measured on 2026-12-06 in the pinned container.

Those are four different numbers and the distinction is the point. Swift
Testing's summary line counts **registered** tests:

```
✔ Test run with 653 tests passed after 55.626 seconds.
```

653 is what was registered. The four `.enabled(if: kotlinToolchainAvailable)`
tests in `Real Kotlin toolchain` print `skipped` and are included in that 653,
so 649 executed. Never quote the summary line as an executed count, and never
sum the `Executed N tests` lines either: XCTest prints its own three times per
suite, and here it prints `Executed 0 tests` twice, because this suite is
entirely Swift Testing.

Suites that need a real toolchain are declared `.enabled(if: swiftToolchainAvailable)`
and are **skipped, not passed**, where none is present. If you see a suspiciously
fast green run, check the suite actually executed:

```sh
swift test --filter CLI 2>&1 | grep 'Suite "CLI"'
```

The slowest part is `Real SwiftPM verification`, which builds the three sample
packages in `Fixtures/` for real. Expect roughly 80 to 120 seconds for the full
suite on a modest machine.

Fixtures are copied to a temporary directory before being built, so the working
tree stays clean.

## Verifying a Kotlin project from here

`swift:6.1` contains no JVM, no `kotlinc` and no Gradle, and this development
host has none of them either. That is a stated blocker, not something APEX
works around:

| Check | Needs | On this host |
| --- | --- | --- |
| `kotlin.gradle.wrapper` | nothing; it reads files | runs and passes |
| `kotlin.compile` | `kotlinc` and a JVM | `unsupported`, blocker named |
| `kotlin.gradle.compile` | Gradle and a JVM | `unsupported`, blocker named |
| `kotlin.gradle.test` | Gradle and a JVM | `unsupported`, blocker named |

```sh
./scripts/swift-docker.sh .build/debug/apex doctor /workspace --verbose
```

reports each of `java`, `javac`, `jdk`, `kotlinc`, `gradle`, `kotlin.native`,
`android.sdk`, `android.cmdline-tools`, `android.platforms` and
`android.build-tools` with one of eight states. A project's own Gradle Wrapper
is reported `configured`, never executed: asking `gradlew --version` runs
project-controlled code and can download a Gradle distribution.

The Kotlin-toolchain tests are `.enabled(if: kotlinToolchainAvailable)`, so on
this host they **skip**. A skip is visible in the output and is never counted
as a pass. The smallest bootstrap that turns them into real runs is in
[ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md#the-smallest-bootstrap-that-would-close-this).

### Negative controls

Several of these tests are gates on claims APEX makes about itself, and a gate
that has never failed is not a gate. Each one below has been broken on purpose
and watched go red.

The method, which applies to any new gate:

```sh
cp Sources/ApexSwift/SwiftPMChecks.swift /tmp/SwiftPMChecks.bak
sed -i 's/guard executed > 0 else {/guard executed > -1 else {/' \
    Sources/ApexSwift/SwiftPMChecks.swift
swift test --filter zeroTestsPackageIsNotAPass     # must FAIL
cp /tmp/SwiftPMChecks.bak Sources/ApexSwift/SwiftPMChecks.swift
```

Restore from the copy, not from git: `git checkout -- <path>` would also discard
any other uncommitted work in that file.

#### The first five mutations, and what caught each

Run on 2026-12-05 against Swift 6.1.3 in the pinned container, all five applied
at once. Baseline: `Test run with 246 tests passed`. Mutated:
`Test run with 246 tests failed ... with 32 issues`. Every mutation was caught,
by name:

| Mutation | Where | Tests that went red |
| --- | --- | --- |
| Authorization always granted | `CheckContext.authorization(for:)` returns `true` | `An unauthorized build is 'not executed' and runs no process`; the same for `test` and `manifest`; `Authorizing one operation does not authorize another`; `A per-component policy can authorize without a command-line flag`; `An unauthorized Gradle task is not executed and the task it would have run is named`; `verify does not build or test a package unless authorized` |
| Zero executed tests accepted as a pass | `swiftpm.test` returns `.passed` instead of `.inconclusive` | `A test command exiting 0 with zero executed tests is inconclusive, never passed`; `A real package whose test command exits 0 with zero tests is never a pass` |
| Stale test reports accepted as fresh | `JUnitResults` compares against `Date.distantPast` | `A report older than the run is stale, and contributes nothing` |
| A passing check that stops running read as no loss | `EvidenceDiff` classifies `passed` → non-passing as unchanged | `A passing check that stops running is a regression, for every non-passing outcome` |
| A source file counted by every component above it | `ComponentDetector.assignSources` loops instead of choosing one owner | `A mixed Swift and Kotlin repository yields two components and counts each file once` |

The authorization mutation is the one worth noting: six tests fired, including
one through the real CLI, and three of them assert that a recording runner was
asked to execute **nothing**. A guard that is only asserted through an outcome
can be satisfied by a check that ran the process and then reported
`not_executed`.

#### Two more, added in Round 02.1

Run individually on 2026-12-05 in the same container.

| Mutation | Where | What went red |
| --- | --- | --- |
| The compiler resolved from `PATH` again | `KotlinCompileCheck.run` calls `SystemProcessRunner.resolve(executable: "kotlinc")` instead of `Self.resolve(_:context:)` | `The compiler the environment report resolved is the one invoked` — two expectations: the outcome fell back to `unsupported`, and the recording runner was asked to execute nothing |
| A required Kotlin integration lane allowed to skip | `APEX_REQUIRE_KOTLIN_INTEGRATION=1` with no toolchain present | `A lane that requires the Kotlin toolchain actually has one` — two expectations, `kotlinc`/`java` and `gradle` |

The second is the one that needed proving in both directions, because its whole
purpose is to turn an absence into a failure. With the variable set and no
toolchain on this host it fails, as above. Without it, the same host runs the
suite green and the four real-toolchain tests report as skipped, which is the
behaviour a host that deliberately has no Kotlin tooling must keep:

```sh
# red: the lane claims a toolchain it does not have
docker run --rm --env APEX_REQUIRE_KOTLIN_INTEGRATION=1 ... swift test \
    --filter KotlinIntegrationRequirementTests
# green: an ordinary host skips instead
./scripts/swift-docker.sh swift test --filter KotlinIntegrationRequirementTests
```

#### Eight more, added in Round 04 for the performance engine

Run individually on 2026-12-05 in the same container, through
`./scripts/mutation-tests.sh`. Each one is a way to make APEX report a
performance result better than the truth.

| Mutation | Where | What went red |
| --- | --- | --- |
| A benchmark runs unauthorized | `BenchmarkRunner.run` authorization guard made unconditional | `Without authorization nothing runs, and the evidence says which flag is missing` — 1 of 21 |
| Warmups reach the statistics | `BenchmarkResult.measuredIterations` stops filtering by role | `Warmup iterations are kept in the evidence and excluded from every statistic` — 1 of 35 |
| Failed iterations counted as none | `failedMeasuredIterations` hard-coded to 0 | `A failing iteration is recorded rather than dropped, and no statistic hides it` — 1 of 21 |
| Incompatible measurements compared | the unit, method and scope guard in `PerformanceComparator` removed | `A changed measurement scope is incomparable, not an equivalent measurement` and `Incompatible units are never compared` — 2 of 13 |
| A changed scope treated as equivalent | the same guard, with only the scope clause removed | `A changed measurement scope is incomparable, not an equivalent measurement` — 1 of 13 |
| A missing metric read as zero | `BudgetEvaluator` substitutes a zero-valued statistic instead of returning missing evidence | `A missing metric is not satisfied, and is never read as zero` — 1 of 12 |
| A violated budget reported as satisfied | the `observed > maximum` branch made unreachable | `A statistic above the maximum is violated and gates` and `A warn-only budget records the real outcome and does not gate` — 2 of 12 |
| Lost coverage dropped silently | `benchmarksMissingFromCurrent` set to empty | `A benchmark the baseline measured and this run did not is lost coverage and gates` — 1 of 13 |

#### Eight more, added in Round 05.1 for the design engine

Run on 2026-12-06 in the same container, through
`./scripts/mutation-tests.sh`. Each one is a way to make a design system look
better than it is.

| Mutation | Where | What went red |
| --- | --- | --- |
| A reference cycle accepted | the cycle guard in `TokenResolver.substitute` removed | 2 of 17: `A token that aliases itself is a cycle, not a value` and `A reference cycle is rejected, and no token on it is given a value` |
| A dangling reference defaulted | an unresolvable reference given a placeholder value instead of failing | 2 of 54: `An alias naming a token nothing declares produces no value and no default` and `A complete resolution means every declared token resolved` |
| A contrast violation passes | the ratio comparison in the colour check inverted | 4 of 34, including `A pair below its standard is a defect, with the ratio and the standard named` |
| A missing component state ignored | the required-state diff in the component check emptied | 5 of 26, including `A state slot naming a token that does not resolve is a defect at the slot` |
| Incompatible units accepted | `DimensionUnit.isComparable(with:)` made to return true | 3 of 15, including `No two platform units are comparable, and only identity is` |
| Source escaping bypassed | `SourceLiteral.quoted` returns the text unescaped | 5 of 15, including `A quote, a backslash and a newline in token text cannot close the literal early` |
| Incompatible screenshots compared | the compatibility guard in `VisualComparer` removed | 5 of 36, including `An incompatible pair fails the comparison and is never called a difference` |
| Missing evidence passes | the unloaded-record branch returns `.passed` | 1 of 17: `A declared evidence record that was not loaded is not_executed, and never a pass` |

Two of these taught something. `design-incompatible-units-accepted` went red on
a mutation to a method that **nothing called**: `isComparable(with:)` existed
and the audit compared units with a bare `!=` in three places, so the API was
dead and the check was duplicating it by hand. And
`design-missing-evidence-passes` was not caught at first, because the rule
layer downgrades a `.passed` evaluation to `.inconclusive` when a token
document is unreadable, which masked the mutation: the control only works
against a test that observes the auditor's own outcome, which is why
`declaredEvidenceNotLoaded()` exists.

The harness earned its keep twice in this round. The missing-metric mutation
first produced source that would not compile, and it was reported as
`BROKEN MUTATION: the source no longer compiles, so nothing was tested` rather
than counted — which is the exact failure mode Round 03's harness had, where
"caught" was reported while every filter selected nothing. And every check
prints the number of tests the filter selected, so a filter that matches
nothing is a visible `NO TESTS RAN`, not a pass.

One thing worth knowing if you add a check here: Swift Testing's `--filter`
matches test **identifiers**, not display names. `--filter 'Shared rule
analysis'` selects nothing and reports `Test run with 0 tests passed`;
`--filter SharedRuleAnalysisTests` selects three. The harness treats a
zero-test run as a failure for this reason.

Run the harness from the host, not inside the container: it drives Docker
itself, and `swift-docker.sh` has no `python3`, which is what applies the
anchored edits. Inside the container every mutation reports `STALE ANCHOR` and
the summary reads `40 of 40 bypasses were NOT caught` — a failure that looks
like forty findings.

And the harness restores the sources it mutated without rebuilding, so
`.build/debug` is left holding the last mutant. Run `swift build` before
anything that uses that binary: after a full run,
`generate-examples.sh --check` fails on the Markdown control's bypass, which is
the check doing its job on a binary nobody meant to keep.

A third gate was added without a source mutation, because it found its own
defects: `scripts/generate-examples.sh --check`. On first use it failed against
four real sources of volatility in the committed captures that the
hand-written `ExampleTests` patterns had missed — run UUIDs, the per-run
capture and scratch directory names derived from them, and the byte sizes of
captured log streams. It was not reasoned into correctness; it was run.

## Dogfooding

APEX verifies itself. Its own configuration is committed at `.apex/config.json`,
and it excludes `Fixtures/SyntaxFixtures`, which contains a deliberately
malformed source.

```sh
./scripts/swift-docker.sh .build/debug/apex verify /workspace --checks all --allow-manifest
./scripts/swift-docker.sh .build/debug/apex report /workspace --format markdown
```

## The MCP server, from this host

The binary built in the container cannot run on the host, so a coding agent
running here cannot launch `.build/debug/apex` directly. `scripts/apex-mcp.sh`
is the wrapper: `docker run --rm -i`, the repository mounted at `/workspace`,
`--network=none`, and **standard input attached**, which is the one thing
`swift-docker.sh` does not do and a stdio protocol cannot do without.

```sh
./scripts/swift-docker.sh swift build                      # the server runs this binary
python3 -I scripts/mcp-conformance.py -- ./scripts/apex-mcp.sh
```

The conformance client is APEX's own: 32 checks over the lifecycle, protocol
negotiation, every JSON-RPC error code, malformed input, an oversized message
and recovery from it, eight hostile paths, standard-output purity and clean
shutdown. It establishes that the server behaves as its author expected, which
is **not** the same as interoperability. For that, point a real client at the
same command:

```sh
# In a scratch project, with an isolated configuration directory so the
# owner's own Claude Code configuration is never touched.
CLAUDE_CONFIG_DIR=/tmp/probe claude mcp list
```

Never run an installer test against your real `~/.claude` or `$CODEX_HOME`.
`apex agent install --home <dir>` exists for exactly this, and
`--dry-run` prints the plan without writing.

### Negative controls for the agent layer

Seven, in `scripts/mutation-tests.sh`, each breaking one guard and failing if
the suite stays green:

```sh
./scripts/mutation-tests.sh agent-root-confinement-removed \
    agent-unauthorized-execution-allowed agent-owner-configuration-overwritten \
    agent-stale-evidence-marked-current agent-critical-findings-dropped \
    agent-release-blockers-hidden agent-mcp-output-contaminated
```

The run ends by comparing `git status --porcelain -- Sources Tests` against
what it recorded before the first mutation, so an unrestored mutation is
reported even in an untracked file, and a tree that was already dirty does not
read as a failure. It also fails if any backup copy is left behind.

### Negative controls for the evidence a gate reads

Five more, added in Round 09, because `apex certify gate` reads reports other
commands write and three of its readers were looking for keys no command
produces:

```sh
./scripts/mutation-tests.sh certification-audit-report-key-wrong \
    certification-design-report-key-wrong \
    certification-accessibility-needs-no-device \
    performance-trace-budget-unreachable \
    ecosystem-plist-array-member-ignored
```

Two of the five were **not caught** on their first run, which is the point of
running them: `certification-design-report-key-wrong` had no test behind it
until the reference application declared a `design_checks` requirement, and
`performance-trace-budget-unreachable` selected no test at all because its
filter named a suite that does not exist. Both are caught now. A control that
reports a pass without having run is indistinguishable from a healthy one in
the exit code, so read the output.

### Negative controls for evidence integrity and reliability

Twelve more, added in Round 10:

```sh
./scripts/mutation-tests.sh foreign-report-certifies-release \
    modified-report-accepted read-document-claims-local-execution \
    legacy-report-reads-as-corresponding synthetic-evidence-promoted \
    mandatory-requirement-has-no-trust-floor input-identity-silently-unavailable \
    reliability-invariant-never-evaluated retry-attempts-counted-not-read \
    empty-denominator-reads-as-perfect duplicate-side-effect-key-printed \
    concurrency-mode-control-removed
```

Three of the twelve did not report `caught` on their first run, and each
failure was a different kind of problem:

- `read-document-claims-local-execution` raised `ceilingForReadDocument`, but
  `effectiveTrust` computes `min(.integrityChecked, ceiling)`, so raising a
  ceiling clamps nothing and there was no bypass to catch. The test behind it
  compared against that same constant, which made it tautological. **A
  mutation that cannot change behaviour is not a control**, and a test that
  asserts against the value a mutation moves can never fail on it.
- `empty-denominator-reads-as-perfect` reported `STALE ANCHOR`: its anchor line
  appears twice in `ScenarioMeasurement.swift`, so `mutate` refused rather than
  guessing. Nothing was tested, and the exit code alone would not have said so.
- `input-identity-silently-unavailable` was a real test gap. With
  `InputIdentity.isComparable` forced true, two identities that both failed to
  compute compared `nil == nil` and read as **matched**, and 170 tests passed
  with it in place. `EvidenceSubstitutionTests` now holds the identity
  comparison matrix that covers it.

### The accounting script's own control

`scripts/test-accounting.sh` is a CI gate
(`.github/workflows/ci.yml`), and for one round it reported green on a red
suite: it captured the suite's exit code so a failing run could still be
reconciled, printed it, and then exited 0. Both halves of the fix have a
control:

```sh
# a failing run's XML must fail the script
cp -r <a failing run's xunit dir> .build/test-accounting
./scripts/test-accounting.sh --reuse; echo $?   # 1, naming the failure count

# and the same XML with its <failure> elements removed must pass,
# so the guard is firing on the failure and not on something else
```

The second guard — a non-zero suite exit with no `<failure>` recorded, which is
what a crash or a build error produces — cannot be reached through `--reuse`,
because a reused XML carries no exit code. Drive the reconciler directly with
`SUITE_EXIT=1` and a green XML to see it fire.

`scripts/mutation-tests.sh` breaks seventy-four guards in total. Count them
with `grep -c 'if selected ' scripts/mutation-tests.sh`; this sentence is prose
and goes stale.

## Layout

```
Sources/ApexCore          vocabulary, configuration, process execution, evidence
Sources/ApexDiscovery     read-only inventory and component detection
Sources/ApexVerification  capability probing, adapter contract, test-report reading
Sources/ApexSwift         the Swift adapter
Sources/ApexKotlin        the Kotlin adapter
Sources/ApexReporting     persistence, rendering and evidence comparison
Sources/ApexCLI           argument parsing, help, dispatch, adapter composition
Tests/ApexTests           the suite
Fixtures/                 sample projects, syntax, Kotlin, JUnit and schema fixtures
Documentation/            architecture, decisions, engineering, development, guides
Skills/                   reusable agent skill
scripts/                  container build harness
```

## Release checks

Before tagging:

1. `swift build -c release` with no warnings.
2. `swift test` green, and the executed count recorded in the changelog entry.
3. `apex verify` on APEX itself with `--checks all --allow-manifest --allow-build --allow-test`.
4. Example output in `README.md` regenerated from the built binary, never edited
   by hand.
5. `CHANGELOG.md` updated, including a known-limitations section.
6. Schema versions raised where a schema changed, with the compatibility note
   in `Documentation/engineering/evidence-schema.md`.
