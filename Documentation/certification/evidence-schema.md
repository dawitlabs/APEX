# The release candidate document

`.apex/release-candidate.json` is the evidence `apex certify gate` judges. It
describes **one build**: its source, its toolchain, its tests, its artifacts,
its signature and its runtime composition.

It is a document somebody writes, by hand or from a CI script. Every field with
a sensible empty value is optional on the way in, and every default is the
weakest reading rather than the convenient one: an omitted `provenance` is
`declared`, an omitted build `outcome` is `not_executed`, an omitted digest is
`absent`, an omitted signature `state` is `verification_unavailable`. An
absence never decodes into a pass.

## Top level

```json
{
  "schemaVersion": 1,
  "apexVersion": "0.1.0",
  "generatedAt": "2026-12-06T09:00:00Z",
  "candidateID": "ledger-1.4.0-rc1",
  "stage": "internal_testing",
  "platform": "portable",
  "application": { … },
  "source": { … },
  "build": { … },
  "tests": [ … ],
  "artifacts": [ … ],
  "signature": { … },
  "runtimeComposition": { … },
  "referencedEvidence": { },
  "waivers": [ ],
  "notes": [ ]
}
```

| Field | Required | Notes |
| --- | --- | --- |
| `schemaVersion` | no | defaults to the current version; an unsupported one is refused rather than guessed |
| `generatedAt` | **yes** | when the document was written. Not when anything ran |
| `candidateID` | **yes** | your identifier for this candidate |
| `stage` | **yes** | the stage the candidate was prepared for. `gate --stage` decides what is judged; this is what the author intended |
| `platform` | **yes** | `apple`, `android` or `portable` |
| `application` | **yes** | the identifier, name and versions the author claims |
| `waivers` | no | candidate-level waivers, merged with the policy's own |

`platform: portable` is for evidence a host can produce without an Apple or
Android toolchain. A gate satisfied entirely by portable evidence says so in
its limitations.

## `provenance`, on every record

| Value | Means |
| --- | --- |
| `local_execution` | APEX ran the tool itself and recorded its exit status, output and duration |
| `imported` | this reached APEX as a document. No signature, no attestation: it establishes what the document claims, not that a run produced it |
| `declared` | the owner stated it. Intent, not measurement |

A requirement with `requireLocalExecution: true` is satisfied by
`local_execution` and by nothing else. Every report resting on an imported or
declared record carries that record's provenance limitation, **whether or not
the record itself listed one** — a document that forgot to mention it has not
thereby earned one fewer.

## `source`

```json
{
  "revision": "a1b2c3…",
  "branch": "main",
  "dirty": false,
  "provenance": "local_execution",
  "dependencyLockDigests": { "Package.resolved": "…" }
}
```

`dirty: null` is not `false`. A candidate where nobody recorded whether the
tree was clean cannot satisfy `source_correspondence`, because the artifact
cannot be attributed to the revision.

`dependencyLockDigests` makes a dependency change visible without resolving
anything or reaching a network. The lockfiles worth digesting are listed in
`Provenance.lockfileNames`.

## `build`

```json
{
  "provenance": "local_execution",
  "buildSystem": "xcodebuild",
  "configuration": "Release",
  "target": "MyApp",
  "outcome": "passed",
  "startedAt": "2026-12-06T08:58:00Z",
  "durationSeconds": 184.2,
  "producedArtifactDigest": "…",
  "diagnostics": [ ],
  "limitations": [ ]
}
```

`outcome` is a `CheckOutcome`, so all seven values are available and each means
what it means elsewhere in APEX. `not_executed` is the default, and
`unsupported` is how a build reports a host that cannot run it.

`producedArtifactDigest` is what ties the build to the artifact. Without it,
`artifact_correspondence` cannot pass: a digest recorded next to a revision
proves somebody recorded the two together, not that the artifact came from it.

## `tests`

An array, because a release normally has more than one lane. Each record:

```json
{
  "provenance": "local_execution",
  "framework": "xctest",
  "source": "test.xcresult",
  "executed": 412,
  "passed": 412,
  "failed": 0,
  "skipped": 3,
  "destination": "platform=iOS,id=00008120-…",
  "sourceRevision": "a1b2c3…",
  "recordedAt": "2026-12-06T09:02:00Z",
  "limitations": [ ]
}
```

Every count is optional and **an omitted count is unknown, not zero**. A record
with `executed: null` makes `native_tests_executed` report `inconclusive`; one
with `executed: 0` makes it report `failed`. The two are different answers and
neither is a pass.

`destination` is how `physical_device_testing` tells a device from a simulator.
`sourceRevision` is how `source_correspondence` catches a count carried over
from another commit. `recordedAt` is what `maximumEvidenceAgeHours` compares
against; a record without one does not satisfy an age-bounded requirement.

`apex certify import --file <junit.xml>` writes one of these from a JUnit
report, marked `imported`, with the limitation that a JUnit document carries no
run identifier.

## `artifacts`

```json
{
  "kind": "ipa",
  "path": "build/MyApp.ipa",
  "byteCount": 48234991,
  "digest": { "algorithm": "sha256", "state": "declared", "declared": "…" },
  "identity": { "identifier": "com.example.app", "marketingVersion": "1.4.0" },
  "architectures": [ "arm64" ],
  "executablePlatform": "ios",
  "embeddedFrameworks": [ ],
  "extensions": [ ],
  "observations": [ ],
  "limitations": [ ]
}
```

`path` is project-relative. **The gate recomputes every artifact digest itself**
rather than trusting the document: a gate that accepted a declared digest would
accept whatever the document said the bytes were, which is the one thing a
digest exists to stop. So `state: "declared"` in a committed candidate is
normal and correct, and becomes `matched` when the gate runs.

The six digest states:

| State | Means |
| --- | --- |
| `absent` | no digest, declared or computed |
| `declared` | a digest in the document, nothing computed. Establishes nothing about the bytes |
| `computed` | APEX hashed the bytes; nothing was declared to compare against |
| `matched` | computed and declared agree |
| `mismatched` | computed and declared disagree. This is not the file the declaration describes |
| `unavailable` | no hashing tool, or the artifact could not be read. The reason is recorded |

Only `matched` establishes content identity, and only against the expected
digest: not publisher authenticity.

`identity` is what was read **from the artifact**. The top-level `application`
block is what the author claims. `application_identifier` compares the
artifact's, not the author's, which is why a `nil` identity cannot pass it.

## `signature`

```json
{
  "provenance": "local_execution",
  "state": "verification_unavailable",
  "permissions": [ ],
  "permissionSource": "not_read",
  "provisioningProfilePresent": true,
  "provisioningProfileInspected": false,
  "distributionEligibility": "unknown",
  "embedded": [ ],
  "observations": [ ],
  "limitations": [ ]
}
```

`permissionSource` is the field that keeps this honest:
`signed_artifact` is authoritative for what ships, `source_file` is what
somebody asked the build for, and `not_read` is neither. An APK's permissions
live in the binary manifest, so they are always `not_read`.

`distributionEligibility` is `unknown` unless something actually established
otherwise, and nothing in this build can: no store API is called.

## `runtimeComposition`

```json
{
  "declared": "react_native",
  "verdict": "consistent",
  "signals": [ { "kind": "archive_entry", "name": "main.jsbundle", "suggests": "react_native" } ],
  "approvedFrameworks": [ "React.framework", "hermes.framework" ],
  "unexpectedFrameworks": [ ]
}
```

A declared `native_only` with no contradicting signal is `inconclusive`, never
`consistent`: a cross-platform runtime can be statically linked into the main
binary, which APEX does not decode, so absence of a signal is not proof of
absence. A hybrid composition is not a defect.

## Schema evolution

Additive, per [ADR 0009](../decisions/0009-additive-schema-versioning.md).
Every field added after version 1 is optional, so an older document decodes
against a newer APEX. An unsupported `schemaVersion` is refused with the
versions this build reads, rather than decoded hopefully.
