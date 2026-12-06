# Wiring the gate into a pipeline

The gate is one command with one meaningful exit code, which is the whole
interface:

| Exit | Means |
| --- | --- |
| 0 | every mandatory requirement passed or is waived |
| 1 | at least one mandatory requirement did not |
| 2 | the invocation was wrong: no stage, no policy, no candidate, an unknown stage |
| 3 | APEX could not do the work |

A `2` is not a `1`. A pipeline that treats "you forgot `--stage`" as a failed
release will eventually treat a failed release as a typo.

## The shape of a release job

```sh
set -euo pipefail

# 1. The evidence the other engines produce, as JSON files the gate will read.
apex audit . --format json --output evidence/audit.json
apex design audit . --format json --output evidence/design.json
apex ecosystem validate . --format json --output evidence/capabilities.json

# 2. The native lane, on a host that can run it. Its results come back as
#    JUnit XML, which is the portable interchange APEX reads.
apex certify import . --file build/reports/junit.xml --save

# 3. The gate.
apex certify gate . --stage "$RELEASE_STAGE" \
  --audit-report evidence/audit.json \
  --design-report evidence/design.json \
  --capability-report evidence/capabilities.json \
  --format markdown --output evidence/certification.md

# 4. The same verdict as JSON, for anything downstream.
apex certify gate . --stage "$RELEASE_STAGE" \
  --audit-report evidence/audit.json \
  --design-report evidence/design.json \
  --capability-report evidence/capabilities.json \
  --json > evidence/certification.json
```

## A report nobody passed in is not a clean report

This is the single most important thing to get right. A requirement naming
Sentinel rules, design checks, accessibility evidence or capabilities reports
`not_executed` when the matching report was not passed in — **not** `passed`.

So a pipeline that forgets `--audit-report` does not quietly ship with the
security requirement satisfied; it fails the gate with "no audit report was
read, so no rule is known to have run". Likewise, a rule that is absent from an
audit report did not run, and an absent finding count is not a count of zero.

## Stages map to pipelines, not to branches

```
pull request       → apex certify gate . --stage development
merge to main      → apex certify gate . --stage internal_testing
release branch     → apex certify gate . --stage release_candidate
release tag        → apex certify gate . --stage production
```

Nothing inherits. A `production` policy that does not declare
`native_tests_executed` has not checked it, whatever `development` says.

The stage is never defaulted, so every invocation names one. Set it from the
pipeline, not from a guess.

## Evidence ages

`maximumEvidenceAgeHours` is the field that stops last week's green run
certifying today's build. Evidence with no recorded time does not satisfy an
age-bounded requirement either: absent timing is not treated as fresh.

If the native lane runs nightly and the gate runs per-merge, that is a real
constraint, not a configuration problem. Either the window is wide enough to
cover the gap honestly, or the gap is covered by a dated, approved waiver that
somebody has to renew.

## Artifacts to keep

| File | Why |
| --- | --- |
| `.apex/release-candidate.json` | the evidence the verdict rested on |
| `evidence/certification.json` | the verdict, with every requirement and limitation |
| `evidence/certification.md` | the same thing for a human, attachable to a pull request |
| the artifact itself, with its digest | so the digest in the report means something later |

The verdict is re-derivable anywhere from the candidate plus the policy, which
is the point of the design: a reviewer can check it on a laptop without the
toolchain that produced the evidence.

## On a host that cannot do the native lane

```sh
apex certify plan . --format markdown --output evidence/plan.md
```

Attach it. It lists every blocked step, its blocker, the owner action, the
commands, the estimated download size and whether the step costs money. A
`production` gate on such a host fails on `unsupported`, which is correct:
"run this somewhere else" is a real answer, and it is not a pass.

APEX installs nothing, downloads nothing and dispatches nothing to a runner or
a device farm.

## What not to put in a pipeline

- `--no-color` is unnecessary: APEX already disables colour when `CI` or
  `NO_COLOR` is set, and `--json` output never carries an escape.
- Do not parse the terminal output. Parse `--json`.
- Do not treat a `report` exit code as a verdict. `report` always exits 0; that
  is what distinguishes it from `gate`.
