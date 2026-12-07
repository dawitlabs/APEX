# A release policy for APEX's own CLI

APEX declares no `.apex/release.json`. This file is the policy it would use,
written out in full, with the reason it is here rather than in `.apex/`.

## Why it is not installed

Two reasons, and the second is the real one.

**APEX is not released.** Distribution is deferred until the owner approves
publication: no Homebrew formula, no registry entry, no binary release
([ROADMAP](../../ROADMAP.md#distribution)). A gate over a release that does not
happen judges nothing.

**A policy in `.apex/` changes what APEX's own audit evaluates.** The release
rules currently report `skipped` on this repository, and `skipped` is honest —
the project declares no policy, so nothing was established. Installing one
would make this repository's own audit depend on a release candidate document
that no step produces, which is a gate failing for a reason unconnected to the
code. When APEX is released, this file moves to `.apex/release.json` and the
pipeline that produces the candidate document is built in the same change.

## What a CLI can honestly require

Most of the eighteen requirements are about a mobile artifact: an application
identifier, a signature, a device test, a store-shaped version string. A
command-line tool built by SwiftPM has none of those, and a policy that
demanded them would fail forever for the wrong reason.

Five requirements are portable, and all five are satisfiable on a Linux host
with nothing but the Swift toolchain:

| Requirement | What satisfies it for APEX |
| --- | --- |
| `native_compilation` | `swift build -c release` succeeded |
| `native_tests_executed` | `swift test` ran, with the executed count from `--xunit-output` |
| `no_failed_tests` | that run reported no failure and no error |
| `source_correspondence` | the candidate's revision matches the tree, and the tree is clean |
| `security_rules` | `apex audit --format json` reports no finding from the three rules this repository declares mandatory |
| `waivers_reviewed` | every waiver in the candidate has been looked at for this candidate |

Deliberately absent, each with its reason:

- **`artifact_digest_verified`.** The requirement needs an `expectedValue`, and
  the expected value is the SHA-256 of the binary a particular release ships —
  which cannot be known when the policy is written. The schema refuses the
  requirement without one rather than accepting a placeholder, which is the
  right behaviour. It is added when a release is cut, with the digest of that
  build. `source_correspondence` is what the policy can state in advance.
- **`signature_verified`.** Nothing signs a Linux binary here, and
  `unsupported` on a mandatory requirement fails a gate rather than passing it
  with a caveat. A policy that declared it would fail forever for a reason
  unconnected to the code.
- **`physical_device_testing`.** There is no device, and a CLI has no notion of
  one.
- **`application_identifier`, `application_version`.** A command-line tool has
  neither in the sense the requirement means, and both need an `expectedValue`
  for the same reason the digest does.
- **`artifact_correspondence`.** There is one artifact.

## The policy

[`apex-cli-policy.json`](apex-cli-policy.json) is the document. Three stages
rather than four: `production` is omitted, because APEX has no production
release to gate and a stage declaring requirements nobody can satisfy is worse
than no stage.

```sh
# When APEX is released, this becomes:
cp Documentation/certification/apex-cli-policy.json .apex/release.json
apex certify import . --file .build/test-accounting/xunit.xml --save
apex audit . --format json > audit.json
apex certify gate . --stage release_candidate --audit-report audit.json
```

The document is validated rather than asserted: loaded against the real engine
with a borrowed candidate, `development` passes, and `internal_testing` and
`release_candidate` fail with one blocker each — `security_rules`, because no
audit report was passed in. That is the policy working, not a defect in it.

Nothing inherits between stages: each one states its own requirements, which is
why the same requirement appears three times with a different evidence age.

## What a pass would mean

That the evidence satisfied the requirements **this project wrote for itself**.
Not that the binary is correct, not that it is safe to run, not that anybody
has approved its distribution. The assurance sentence `apex certify gate`
prints says exactly that, and installing this policy would not change it
([ADR 0021](../decisions/0021-certification-module-architecture.md)).
