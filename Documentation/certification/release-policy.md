# The release policy

`.apex/release.json` declares what each release stage requires. Nothing is
implied and nothing inherits: a stage states its own requirements, because a
stage that inherits silently is a stage nobody can read.

APEX ships no policy for anybody's project. The one in
`Fixtures/ReleaseCandidateProject/.apex/release.json` was written for this
repository's demonstration and is an example, not a recommendation.

## Shape

```json
{
  "schemaVersion": 1,
  "stages": {
    "development": { "requirements": [ … ], "waivers": [ … ] },
    "internal_testing": { "requirements": [ … ] },
    "release_candidate": { "requirements": [ … ] },
    "production": { "requirements": [ … ] }
  }
}
```

A stage name that is not one of those four is refused at load. A stage with no
requirements **cannot pass**: an empty policy establishes nothing, and
`apex certify gate` fails on one rather than exiting 0 on a list of nothing.

## A requirement

```json
{
  "requirement": "native_tests_executed",
  "mandatory": true,
  "rationale": "The suite must have run against this revision.",
  "requireLocalExecution": true,
  "maximumEvidenceAgeHours": 24
}
```

| Field | Meaning |
| --- | --- |
| `requirement` | one of the eighteen ids below |
| `mandatory` | default `true`. A mandatory requirement that does not pass blocks the gate; an advisory one is reported and does not |
| `rationale` | **required for a mandatory requirement.** A gate nobody can explain is a gate nobody maintains, so a mandatory requirement without one is refused at load |
| `expectedValue` | required for the four requirements that compare against something |
| `values` | the rule ids, check ids or capability ids a requirement names |
| `requireLocalExecution` | default `false`. When true, evidence marked `imported` does not satisfy it at all |
| `maximumEvidenceAgeHours` | evidence older than this does not satisfy it. Evidence with no recorded time does not satisfy it either: absent timing is not treated as fresh |

## The eighteen requirements

| Id | Satisfied when | Needs |
| --- | --- | --- |
| `native_compilation` | the build evidence reports `passed` | a toolchain |
| `native_tests_executed` | at least one record reports a positive executed count | a toolchain |
| `no_failed_tests` | every record reports zero failures **and** at least one test ran | a toolchain |
| `physical_device_testing` | a record's destination is a device, not a simulator or emulator | a device |
| `security_rules` | every rule in `values` ran and reported no findings | `--audit-report` |
| `design_checks` | every check in `values` reports `passed` | `--design-report` |
| `performance_budgets` | the budget report passed | `--performance-report` |
| `accessibility_evidence` | accessibility evidence exists and passed | `--accessibility-report` |
| `native_integration_evidence` | every capability in `values` is satisfied | `--capability-report` |
| `artifact_digest_verified` | the artifact's recomputed SHA-256 is `expectedValue` | a hashing tool |
| `application_identifier` | the identifier **read from the artifact** is `expectedValue` | a readable artifact |
| `application_version` | the marketing version read from the artifact is `expectedValue` | a readable artifact |
| `signature_verified` | the signature was cryptographically verified | `codesign` or `apksigner` |
| `declared_permissions` | the permissions match `values` and no others | a readable signed artifact |
| `runtime_composition` | the artifact's signals agree with `expectedValue` | a readable artifact |
| `artifact_correspondence` | the inspected artifact's digest is the one the build recorded producing | both |
| `source_correspondence` | the tree was clean and every record names the candidate's revision | a recorded revision |
| `waivers_reviewed` | every waiver in force is unexpired and has an approver | nothing |

Four need an `expectedValue`: `artifact_digest_verified`,
`application_identifier`, `application_version`, `runtime_composition`. A
policy declaring one without a value is refused.

Five need a native toolchain, and on a host without one they report
`unsupported`, which **fails** a mandatory gate: `native_compilation`,
`native_tests_executed`, `no_failed_tests`, `physical_device_testing`,
`signature_verified`. `apex certify plan` prints exactly what is missing.

## Waivers

```json
{
  "requirement": "physical_device_testing",
  "rationale": "The device lane runs in the nightly pipeline, not in this gate.",
  "approvedBy": "release-engineering",
  "expiresAt": "2027-01-15T00:00:00Z",
  "stages": ["internal_testing"]
}
```

Every field is required. A waiver is refused at load when it names a
requirement that is not one of the eighteen, has no approver, has no rationale,
names a requirement its stage does not declare, or is scoped to a stage other
than the one it is written under. The last two both read as an exception that
is in force and is not.

A waiver is applied **after** the requirement is judged and **only** to a
result that did not pass, so the record always carries what the outcome would
have been. `apex certify gate` reports the waived outcome, the approver and the
expiry on every waived row. An expired waiver is listed under "waivers not in
force" and fails `waivers_reviewed`.

A waiver does not make a requirement pass. It records that somebody accepted
that it did not.

## Worked example: the four stages of the demonstration fixture

`Fixtures/ReleaseCandidateProject` carries a four-stage policy and a candidate
whose evidence is portable: a SwiftPM build on the host, two host-process
tests, and a build product with a digest.

```sh
apex certify gate Fixtures/ReleaseCandidateProject --stage development       # passes
apex certify gate Fixtures/ReleaseCandidateProject --stage internal_testing  # passes
apex certify gate Fixtures/ReleaseCandidateProject --stage production        # fails
```

Production fails with three blockers, each a different outcome, which is the
point of the fixture:

| Requirement | Outcome | Why |
| --- | --- | --- |
| `physical_device_testing` | `failed` | every destination in the evidence is the host, which contradicts the requirement |
| `signature_verified` | `incomplete` | the candidate carries no signature evidence at all, so there is nothing to judge |
| `security_rules` | `not_executed` | no audit report was passed in, so no rule is known to have run |

Pass `--audit-report` and the third becomes judgeable. The first two are not
fixable on this host, and a tool that let them pass anyway would be useless.

`unsupported` — the fourth adverse outcome — is what a requirement reports when
the evidence exists and this host cannot produce the verification: a signature
in state `verification_unavailable`, for instance. The fixture does not reach
it, because its artifact is an unsigned portable binary with no signature
structure to be unable to verify; `CertificationGateTests` covers it directly.

`Fixtures/BrokenReleaseCandidate` fails every requirement its stage declares,
each for a different reason, and is the fixture to read when deciding what a
given outcome means.
