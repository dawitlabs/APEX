# The context document schema

`apex context <path> --format json` writes one JSON object. Schema version 1.

A decoder refuses an unsupported `schemaVersion` rather than reading the fields
it recognises, because a document from a future version may mean something
different by the same field name.

## Top level

| Field | Type | Meaning |
| --- | --- | --- |
| `schemaVersion` | integer | 1 |
| `generatedAt` | date | When this document was built |
| `focus` | string | `all`, `inventory`, `verification`, `findings`, `performance`, `release` |
| `projectName` | string | From the project's configuration, or its directory name |
| `projectRoot` | string | The root this document describes |
| `sourceRevision` | string? | Read out of `.git` as a file. Absent where the tree has none |
| `branch` | string? | Likewise |
| `byteCount` | integer | Measured: the encoded length of this document |
| `characterCount` | integer | Measured |
| `byteBudget` | integer | What it was asked to fit in. `byteCount` may exceed it; see below |

**There is no token count.** APEX ships no tokenizer, and a figure derived from
bytes would be a guess a reader acts on.

## Inventory

| Field | Type | Meaning |
| --- | --- | --- |
| `ecosystems` | [string] | `swift_package`, `gradle`, … |
| `components` | [object] | id, name, relative path, ecosystem, classification, languages, source counts |
| `componentCount` | integer | Kept even when `components` is emptied by a focus |
| `productionSourceCount` | integer | Likewise |
| `testSourceCount` | integer | Likewise |
| `sourceCountsByLanguage` | object | Language → count |
| `manifests` | [string] | Manifest and lockfile paths |
| `inventoryTruncated` | bool | True when the walk hit the file limit, so the inventory is incomplete |

## Evidence and freshness

`evidence` is a list of references, each with `kind`, `path`, `runID`,
`recordedAt`, `sourceRevision` and `freshness`.

`freshness` is the field to read first:

| Value | Meaning |
| --- | --- |
| `current` | The evidence records the revision this tree is checked out at |
| `stale_revision` | It records a different revision. Still evidence — about a different tree |
| `revision_unknown` | One of the two revisions could not be read, so currency is not established |
| `absent` | No evidence of this kind exists |

Only `current` reports itself as current. Generating a context runs no build
and no test, so a stale run stays stale.

| Field | Type | Meaning |
| --- | --- | --- |
| `verificationFreshness` | string | As above, for the latest stored run |
| `verificationStatus` | string? | The run's own status word. Absent where no run is stored |
| `checks` | [object] | checkID, outcome, tests executed where the check reports one |

An audit is computed against the stored verification bundle **only when that
bundle is current**. A rule that would have consumed stale evidence reports the
outcome it reports when evidence is missing, which is not a pass.

## Audit

| Field | Type | Meaning |
| --- | --- | --- |
| `auditPolicyID` | string | Which policy was evaluated |
| `gateFailures` | [string] | Why the gate would fail, each in its own sentence |
| `findingCountsBySeverity` | object | Severity → count. **Kept even when `findings` is emptied** |
| `findings` | [object] | ruleID, category, severity, evidenceQuality, location, message, remediation, fingerprint |
| `incompleteRules` | [object] | ruleID, outcome, summary — the rules that established nothing |
| `rulesEvaluated` | integer | How many rule evaluations ran |
| `rulesEstablishingAbsence` | integer | How many of those established that their defect is absent |

`rulesEvaluated` minus `rulesEstablishingAbsence` is not a count of problems.
A rule can run and establish nothing; that is what `incompleteRules` is for.

## Performance and release

| Field | Type | Meaning |
| --- | --- | --- |
| `performanceBaselines` | [object] | Declared benchmarks with their stored baseline, where one exists |
| `performanceBudgets` | [object] | Metric, limit, unit, and the measured value where there is one |
| `releaseStagesDeclared` | [string] | The stages the project's release policy declares |
| `releaseBlockers` | [string] | `<stage>/<requirement>: <outcome>` for each mandatory requirement that would fail |

Every performance figure is a host-process measurement and is never a device,
app, frame, battery or thermal figure
([ADR 0015](../decisions/0015-host-process-measurement-boundary.md)).

A blocker reported as `incomplete` may still be satisfiable: this command
recomputes no artifact digest, because doing so spawns a process. The document
says so in `limitations`, and `apex certify gate` is the thing that judges it.

## Handoff and honesty

| Field | Type | Meaning |
| --- | --- | --- |
| `checkpointObjective` | string? | From the stored checkpoint |
| `ownerDecisions` | [string] | Likewise |
| `limitations` | [string] | What this document does not establish |
| `omissions` | [object] | `section`, `omitted`, `reason`, `retrieveWith` |

### Omissions are the contract

An omission records a section that was trimmed or excluded, how many entries
went, why, and the command that retrieves them. A section that was already
empty records no omission, because an omission of nothing reads as something
hidden.

**A critical or high finding is never dropped.** When those alone exceed the
budget, `byteCount` exceeds `byteBudget` and `limitations` says so. An
over-budget document is a cost; a hidden critical finding is a defect.

The trimming order is components, manifests, incomplete rules, checks, then
droppable findings.
