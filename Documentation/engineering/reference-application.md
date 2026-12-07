# The reference application, end to end

What eleven APEX commands report about one application before and after a
correction. Every figure here was captured by running the command named, on
2026-12-07, on Linux in the pinned `swift:6.1` container. The commands are in
`Tests/ApexTests/ReferenceApplicationTests.swift` as assertions, so this document
cannot drift from them without a test going red.

The project is `Fixtures/ReferenceApplication` — Trailmark, an invented activity
tracker with nine documented defects. The corrected candidate is materialised
by `scripts/reference-candidate.sh`, which copies the fixture and overlays the
thirteen files the correction changes.

## The pipeline

| Step | Command | Defective | Corrected |
| --- | --- | --- | --- |
| Discovery | `apex inspect` | 1 component, 9 production and 1 test source | same |
| Engineering context | `apex context` | see below | see below |
| Compiler verification | `apex verify --checks all --allow-manifest --allow-build --allow-test` | exit 0; 4 tests executed | exit 0; 5 tests executed |
| Policy audit | `apex audit` | exit 1; 13 findings, 5 critical and 8 high | exit 0; 18 rules clean, 3 incomplete |
| Design validation | `apex design audit` | exit 1; 3 defects, 1 observation | exit 0; 0 defects, 1 observation |
| Interaction validation | `apex experience validate` | exit 1; 2 of 5 runs verified | exit 0; 6 of 6 verified |
| Accessibility | `apex experience accessibility` | exit 1 | exit 0; 7 requirements, 5 satisfied, 2 need a device |
| Ecosystem validation | `apex ecosystem validate` | exit 1; 1 satisfied, 1 failing | exit 0; 2 satisfied |
| Performance measurement | `apex experience measure` | exit 1 | exit 0 |
| Budget gate | `apex benchmark gate` | exit 1; 3 of 3 failed | exit 0; 3 of 3 satisfied |
| Certification, internal testing | `apex certify gate --stage internal_testing` | exit 1; 4 blockers | exit 0; PASSED |
| Certification, production | `apex certify gate --stage production` | exit 1 | exit 1; 3 blockers |
| Checkpoint | `apex checkpoint create` | writes a handoff | writes a handoff |

`apex diff` and `apex benchmark compare` both work on these records unchanged.
There is no comparison engine for design, interaction or capability evidence,
and adding one is not planned: the before and after here are two runs of the
same commands, read side by side.

## Which commands were unsupported, and why

- `apple.sdk` — `unsupported`. Apple-platform verification needs macOS with
  Xcode. This is not a skipped check: the outcome says the host cannot do it.
- `kotlin.gradle.wrapper`, `kotlin.compile`, `kotlin.gradle.compile`,
  `kotlin.gradle.test` — `skipped`. Nothing in a Swift package is verifiable by
  them.
- `design.evidence.visual` — `not_applicable`. The design system names no
  visual evidence record. Absence of a finding here is not a pass.
- `intelligence.model-metadata-invalid` — `skipped`. Trailmark declares no
  `.apex/intelligence.json`.
- `physical_device_testing` — `failed` on the corrected candidate, because every
  test destination is `host`. There is no device here and the gate says so
  rather than passing with a caveat.
- `signature_verified` — `incomplete`. Nothing signs a portable build product.
- `accessibility_evidence` — `unsupported`. Two of the seven declared
  requirements name a screen reader, and APEX drove no assistive technology.

## The eight defects, before and after

### 1. The domain reaching into storage

`apex audit`, rule `arch.forbidden-import`, high, lexical evidence:

```
Layer 'core' imports 'TrailmarkData', which belongs to layer 'data'.
That dependency is declared forbidden. Declared reason: The domain is pure:
a summary must be computable without a cache, a store or a file.
  at Sources/TrailmarkCore/ActivitySummary.swift:2:8
```

The package compiles, because `Package.swift` declares the dependency. The
defect is the architecture the owner wrote down being contradicted by the
manifest, which is the case a lexical rule exists for.

**Corrected** by passing the unit preference in as a value, and removing the
dependency from the manifest. `arch.forbidden-import` reports
`None of the 4 forbidden dependencies appear in 9 sources in 3 declared layers`.
The correction adds a test that renders a summary with no storage at all, which
is the behavioural proof that the coupling is gone.

### 2. A superseded save applied last

`apex experience validate`, invariant `ownership.stale-generation`, high:

```
operation 'sync-1' completed at generation 1 after generation 2 had already
started; the contract declares latest-intent ownership
  events session.save-e5, session.save-e7
```

**Corrected** in `SessionController.finishSync`, which now compares the
generation against the newest intent and returns
`discardedAsSuperseded(generation:newest:)` instead of writing. The corrected
trace records the superseded generation as `operation.cancelled`, so the discard
is visible in the evidence rather than being an absence.

### 3. A cache that outlived its account

`apex audit` and `apex experience validate`, invariant
`ownership.owner-change-without-transfer`, **critical**:

```
resource 'thumbnail-cache' is scoped to one account and moved from
account:7cdf1996972a to account:cf1086d9de9e with no resource.transferred
between
```

The identifiers are hashed in the report. APEX compares them and prints a stable
token, so an audit does not carry account identifiers.

**Corrected** in `FeedController.switchAccount`, which evicts the previous
account's entries before the new account can read anything, and in the trace,
which records the release under the account that filled the cache and the next
account's feed as a separate run of the scenario. One owner, one run.

### 4. A token that does not resolve

`apex design audit`, check `design.tokens.resolution`, high, and again in
`design.components.states` for the component that uses it:

```
Tokens: 47 of 48 resolved — PARTIAL
  unknown-alias: references '{color.trail.700}', which no token document
  declares. No value was substituted.
  card.activity/error/border names token 'semantic.color.border.focus',
  which does not resolve
```

Nothing defaults. An unresolved token has no value — not black, not white, not
zero. **Corrected** by pointing the focus ring at the accent, which exists.

### 5. A label below its own declared standard

`apex design audit`, check `design.color.contrast`, high:

```
contrast 3.26:1 is below the 4.5:1 requirement
  ratio 3.263015 against 4.5
  (WCAG 2.2 SC 1.4.3 Contrast (Minimum), level AA)
```

**Corrected** by giving the pace chip an ink label. The chip keeps its light
accent, the standard stays `wcag22_aa`, and the pair is now 5.65:1. The same
pair is declared a second time in `.apex/experience.json`, where
`apex experience accessibility` judges it from the interaction side, and both
were corrected.

### 6. A required capability with no evidence

`apex ecosystem validate`, rule `ecosystem.required-capability-missing`, high:

```
NO EVIDENCE     apple.healthkit (required)
    required, and nothing in the 10 source file(s) and 1 configuration
    document(s) in scope declares it
```

**Corrected** by adding the two usage-description keys and the entitlement, which
takes the capability to `configuration_declaration`. That is the second of ten
evidence levels. It is not a signed entitlement, not a granted permission, and
not a successful HealthKit write, and the report says so on both runs.

The same command also demonstrated a defect in APEX itself, now fixed: an
`Info.plist` declaring `UIBackgroundModes` as `["processing"]` was reported as
declaring `apple.user-notifications`, because the signal matched the key and
ignored its value. Under a `prohibited` policy that over-report would have
failed a gate for a capability the document does not declare.

### 7. A scenario that verified and was still too slow

`apex benchmark gate`:

```
VIOLATED   feed.first-page.readiness
  feed.first-page · image.readiness.latency · median
  image.readiness.latency median was 420.000 ms, above the budget's
  maximum of 250.000 ms.
```

The scenario itself **verifies**: no contract is broken. That is the point of a
budget being a separate judgement. The other two budgets report
`MISSING EVIDENCE` rather than a violation, because the scenario they measure
did not verify and its statistics therefore describe a run whose compliance is
not established. A missing sample is never a pass.

**Corrected** by prefetching the first thumbnail while the list is assembled, so
the first paint is a cache hit: 158 ms against the same 250 ms budget. The
budget was not raised — `.apex/benchmarks.json` is not in the correction overlay.

Fixing defect 2 moved the other two budgets from `MISSING EVIDENCE` to
`SATISFIED`: once `session.save` verifies, its statistics describe a run whose
compliance is established, and `operation.stale-completion.count` is 0 rather
than unmeasurable. All three budgets are satisfied by behaviour, and no budget
figure in `.apex/benchmarks.json` changed.

This command also demonstrated a defect in APEX itself, now fixed: the suite
refused a budget naming a trace-derived scenario, because the scenario has no
executable to declare as a benchmark. The documented workflow was unusable until
`traceDerivedBenchmark` existed.

### 8. A candidate with no test evidence

`apex certify gate --stage internal_testing`, 4 blockers:

```
INCOMPLETE   native_tests_executed  (mandatory)
    the candidate carries no test evidence, so no test is known to have run
INCOMPLETE   no_failed_tests  (mandatory)
    the candidate carries no test evidence, so no failure is known to be absent
NOT RUN      security_rules  (mandatory)
    no audit report was read, so no rule is known to have run
NOT RUN      design_checks  (mandatory)
    no design report was read, so no design check is known to have run
```

`native_compilation` passes on the same document: the build was recorded and the
suite was not. A build nobody tested is exactly what this distinction is for.

**Corrected** by a candidate carrying the real run — 5 executed, 0 failed,
matching what `apex verify --allow-test` reports on the corrected tree — and by
handing in the two reports:

```sh
apex audit . --no-baseline --format json --output audit.json
apex design audit . --format json --output design.json
apex certify gate . --stage internal_testing \
    --audit-report audit.json --design-report design.json
# PASSED  (0 blockers, 0 waived, 9 requirements)
```

Three defects in APEX itself were found here and are fixed: `security_rules`,
`design_checks` and `accessibility_evidence` each read their report under a key
no command writes, so all three could only ever report that the named checks
established nothing; and `performance_budgets` was declarable with no flag to
supply its evidence. All four requirements are now reachable, and
`scripts/mutation-tests.sh` breaks each one and watches a test go red.

### 9. An upload that could be applied twice, in the clear, left pending

`apex experience validate` on the `sync.upload` scenario, 6 violations across 20
evaluated invariants:

```
critical http.unsafe-method-retried-unkeyed [upload-91]
    operation 'upload-91' sent 2 POST attempt(s) and none carries an
    idempotency key
critical transport.cleartext-request [/v1/activities/91]
    connection.established for '/v1/activities/91' records a plaintext
    transport (cleartext)
high persistence.interruption-unrecovered [activity-91]
    record 'activity-91' was interrupted and the scenario records no
    checkpoint.restored and no later commit of it
high reliability.idempotency-key-missing [upload-91]
    2 of 2 attempt(s) of operation 'upload-91' carry no idempotency key
```

`transport.cleartext-request` fires three times, once per event that records the
plaintext transport: the connection and both requests. That is deliberate — the
violation is a property of each event, and collapsing them would hide that the
retry repeated the mistake rather than inheriting it.

Three mistakes travel together here because they travel together in real
applications: a retry with no key, a cleartext endpoint, and a local row nothing
reconciles. `Sources/TrailmarkFeature/SyncController.swift` carries all three,
and the overlay's version fixes the behaviour: one key derived from the activity
rather than the attempt, `https`, and a `reconcilePending` the caller runs at
launch. The `sync` contract is **unchanged** between the two trees.

**What this establishes and what it does not.** APEX opened no socket, performed
no handshake and read no packet. `transportSecurity: cleartext` is the client's
own claim about its own stack, and the scenario says so in its known gaps, which
`apex experience validate` reports as `producer_declared_gap` rather than
swallowing. A corrected trace declaring `tls` is a claim too: what changed is
the application's account of itself, and the only thing the contract can judge.

## What a pass here does not mean

The corrected candidate passing `internal_testing` means the evidence satisfied
the requirements **Trailmark wrote for itself**, on a Linux host, with no device,
no signature, no Xcode and no Health Connect. `production` still fails, with
three blockers, and that is the correct outcome rather than a limitation to route
around.
