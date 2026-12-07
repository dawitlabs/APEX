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

## Round 09: the nine areas a CLI release should cover

The nine questions a release of this binary should have to answer, and which of
them the certification engine can judge. Four of the nine have **no
`ReleaseRequirementID`**, and no case was invented for them: a requirement is a
distinct question with a distinct piece of evidence behind it, and adding an
enumeration case whose evidence is "a CI job said so" would make the gate's
vocabulary weaker rather than wider. Those four are gated by a check in the
repository instead, and the table says which.

| # | What a release must establish | Judged by | Status |
| --- | --- | --- | --- |
| 1 | It compiles, in release configuration | `native_compilation` | In the policy, all three stages |
| 2 | The suite ran, and nothing failed | `native_tests_executed`, `no_failed_tests` | In the policy, all three stages. `scripts/test-accounting.sh` is where the count comes from |
| 3 | The CLI surface behaves as documented | — | `scripts/generate-examples.sh --check`: every `Examples/` file and every README block is re-captured from the binary and compared byte for byte |
| 4 | The MCP server interoperates | — | `scripts/mcp-conformance.py`: 32 checks over a real pipe, including the refusals. It is APEX's own client, so this is protocol conformance and not third-party interoperability |
| 5 | The artifact is the one that was tested | `artifact_digest_verified` plus `source_correspondence` | `source_correspondence` is in the policy now; the digest is added when a release is cut, because its `expectedValue` is that build's SHA-256 |
| 6 | It runs on the host environments claimed | — | `apex doctor` reports the host's capabilities, and the only environment ever tested is `swift:6.1` on Linux x86_64. Nothing else may be claimed |
| 7 | The security rules report nothing | `security_rules` | In the policy from `internal_testing`, naming `arch.forbidden-import`, `arch.layer-cycle` and `supply.credential-in-url` |
| 8 | The documentation matches the code | — | the same `generate-examples.sh --check` as area 3, plus `scripts/mutation-tests.sh`, which fails when a guard a document describes has no test behind it |
| 9 | The distribution archive is usable | — | **new in Round 09**: the archive must carry `Skills/` beside the binary, because `apex agent install`, `uninstall`, `status` and `doctor` all read the skills from disk and nothing is embedded in the executable |

### Area 9 in full, because it is a real adoption blocker

A developer who downloads only the binary gets this from four of the agent
commands:

```
error: no Skills directory found beside the project or the binary; pass --skills <directory>
```

The design decision behind that is deliberate: a skill is one file on disk,
installed into whichever client the operator uses, and a copy compiled into the
executable would be a second canonical source that drifts from the first. The
consequence is a packaging requirement rather than a code change:

```
apex-<version>-<platform>/
  apex                  the binary
  Skills/               the ten skill directories, exactly as the repository holds them
```

Reversing the decision — embedding the skills — would be an ADR, not an edit.

### What is deliberately still absent

`design_checks`, `performance_budgets`, `accessibility_evidence`,
`native_integration_evidence`, `declared_permissions` and
`runtime_composition`. APEX's own repository declares no design system, no
interaction trace, no capability policy and no native integration, so each of
those would report `skipped` or `not_applicable` — which establishes nothing —
or `unsupported`, which fails a mandatory requirement for a reason unconnected
to the code. The fixtures are where those requirements are demonstrated:
`Fixtures/ReferenceApplication` declares all four and
[reference-application.md](../engineering/reference-application.md) records
what each one reported.

**No existing native application policy was weakened.** `production` still
requires `physical_device_testing`, `signature_verified` and
`native_integration_evidence`, and the reference application's `production`
stage still fails on this host with three blockers, which is the correct
outcome.

**Nothing was published.** No release, no tag, no archive, no formula, no
registry entry.
