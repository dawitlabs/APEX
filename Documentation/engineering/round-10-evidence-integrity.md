# What Round 10 established, and what it did not

Round 10 added no module. It fixed one defect that made the certification gate
worth less than it looked, and extended the lifecycle engine to cover retries,
deadlines and durable records.

## The defect

`apex certify gate` reads reports the caller names. It read their *contents*
and nothing else:

```sh
apex audit /some/other/project --format json > audit.json
apex certify gate ./Fixtures/ReleaseCandidateProject \
    --stage release_candidate --audit-report audit.json
```

Exit 0. `PASS security_rules (mandatory)`. `evidence: local_execution`.

Two defects in one line. A clean report about APEX certified a release
candidate called Ledger, and the verdict claimed APEX had executed the engine
for a file the gate had opened and parsed. The identity was already in the
report — `projectName`, `sourceRevision`, `policyID` — and the gate read none
of it.

Reproduced before the correction, as the brief required. The reproduction is
now `CertifyCLITests.gateRefusesAForeignAuditReport`, and the same command
gives:

```
FAIL         security_rules  (mandatory)
    the audit report at foreign.json is not evidence about this release:
    the evidence names APEX and what is being certified is Ledger
    evidence: imported
```

Exit 1.

## What was built

An `EvidenceEnvelope` on every report, in `ApexCore` so all five
report-producing modules can carry one without depending on each other; seven
trust levels in `EvidenceTrust`, orthogonal to the three-case
`EvidenceProvenance` already serialized in committed candidates; a
correspondence judgement in `ApexCertification`, which still cannot spawn a
process; and a bounded input identity computed by `ApexCore`'s `InputDigester`,
called only by the CLI.

Reliability extends `ApexExperience`: eight event kinds, five fields, three
contract types, thirteen opt-in invariants, seven metrics. No new target, no
new engine, and `RuleContext` still carries no process runner.

`swift.concurrency` is in `ApexSwift`, where a check belongs.

## Twelve substitutions, each refused

| # | The substitution | What happens |
|---|---|---|
| 1 | A report about another project | Refused at every stage |
| 2 | A report from an older revision | Mismatched; fails a requirement that declared `source_revision` |
| 3 | A report from before the tree changed | Mismatched on `inputs` |
| 4 | A report under another policy | Mismatched on `policy` |
| 5 | A report about another artifact | Mismatched on `artifact` |
| 6 | A payload edited after production | Refused at every stage |
| 7 | A missing identity field | `indeterminate`, never a match |
| 8 | A copy with a fresher mtime | Judged by contents; the revision it names is still the old one |
| 9 | An unfinished run presented as finished | `completion` mismatched; refused where declared |
| 10 | A fixture presented as a measurement | `synthetic` stays `synthetic` |
| 11 | An overstated trust claim | Recorded as a claim, with what the reader established beside it |
| 12 | Advisory evidence against a mandatory gate | Floor of `imported` by default |

A dirty tree is not refused: it is recorded, and only the input identity can
say what a run over one actually saw.

## Five defects found by running it

1. **A failure before a retry was read as the operation's outcome**, so an
   operation that spent its retry budget and reported nothing was never found —
   the invariant that exists for exactly that case could not fire.
2. **A retry paired with a failure on another clock was silently dropped**
   rather than reported as inconclusive, so a backoff nobody could measure read
   as a backoff nobody violated.
3. **`operation.timed_out` followed by `operation.completed` was caught by
   nothing.** The new terminal kind opened a hole in terminal reentry, which
   only watched for a restart. A second terminal of a different kind is now the
   same defect, with a retry between them as the one legitimate case.
4. **A partial run blocked every requirement**, so the corrected reference
   application's mandatory `security_rules` requirement failed over four rules
   that had all run clean, because a fifth rule nobody asked about had no
   evidence to read. `aborted` still refuses unconditionally; `partial` is now
   declared.
5. **The policy identity was compared across kinds.** A design report stamps
   the identity of the design document, which can never equal the Sentinel
   policy identity the gate expected, so `design_checks` was unsatisfiable. The
   comparison is scoped to the audit, and for every other kind the field
   reports having nothing to compare against — which is true, because the gate
   reads only the Sentinel policy.

Two more came out of writing the tests rather than running the code: the
evidence identity had been a UUID, which would have made every APEX report
differ between runs and broken every deterministic documentation capture in the
repository; and `apex evidence` was dispatched but missing from the command
tables, so the subcommand existed and could not be reached.

Four things the implementation had been silent about were also found this way:
the legacy classification was described without using the word, a newer schema
version was read without saying so, the trust limitations did not name their
own level, and nothing printed the input scope beside the digest.

## What a reader must not conclude

**A matching digest is not authenticity.** Whoever declared the digest could
have computed it over bytes they also supplied. `integrity_checked` says that
in its own limitation, and `authenticated` is declared and never produced
because APEX holds no keys and verifies no signatures.

**A `persistence.committed` event is not durability.** It is the producer
saying it believes a write is durable. The one test here that really executes —
`DurableWriteRecoveryTests` — establishes that write-then-rename survives an
interruption where truncate-and-write does not, on the host filesystem, in one
process, with the process never killed. It tests no write barrier and no
`fsync` ordering, and the trace it records declares that gap itself.

**A `swift.concurrency` pass is not freedom from data races.** It means the
compiler raised no diagnostic under the recorded language mode.
`nonisolated(unsafe)`, `@unchecked Sendable` and `@preconcurrency` all silence
the checking by design, and nothing runs a thread. On this host 17 of 222
discovered Swift files are in range; the other 205 import project modules and
are skipped with a reason recorded.

**`Evaluated: 0` is not a pass.** All thirteen reliability invariants are
opt-in, and a contract that declares nothing is asked nothing.

**An empty denominator is not 100%.** `operation.success.ratio` is
`unavailable` with the reason named when no operation reached a terminal event.

## The numbers

| | Before | After |
|---|---|---|
| Registered tests | 1117 | 1187 |
| Executed | 1113 | 1183 |
| Skipped (Kotlin toolchain) | 4 | 4 |
| Targets | 15 | 15 |
| Forbidden import edges | 143 | 143 |
| Mutation controls | 62 | 74 |
| Checks | 10 | 11 |
| Experience invariants | 27 | 40 |
| Interaction metrics | 18 | 25 |
| Commands | 19 | 21 |

Input hashing costs about 40 ms for 208 Swift files and 99 ms for all 593
tracked files on the development host, so the identity is computed
unconditionally rather than behind a flag. Per-file digests are kept only for
the in-memory expectation: stamped into the audit report they were 38% of its
bytes.
