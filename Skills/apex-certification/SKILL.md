---
name: apex-certification
description: Judge whether a Swift or Kotlin build is allowed out, with the APEX CLI — read an .ipa, .xcarchive, .app, .apk or .aab without extracting it, recompute its digest, import build and test evidence, and gate it against the release policy the project itself declared for one of four stages. Use when asked whether a build is ready to ship, what a release gate found, what an artifact actually contains, which of the seven certification outcomes a requirement got, whether a waiver is in force, what native verification would take on a machine without Xcode or the Android SDK, or whether a signature, permission set, application identifier or version has actually been established rather than declared. Also use before writing any sentence that calls a build certified, signed, store-ready or approved, because a pass means the project's own declared requirements were satisfied for one stage and nothing else.
---

# APEX certification

Answer one question — **is this build allowed out?** — and answer it from
evidence.

The one thing to hold onto: **a pass is not approval.** It means the evidence
satisfied the requirements the project itself declared for one stage. No store
API was called, no Apple or Google system was consulted, and nothing here
establishes that the application works.

## The five subcommands

| Command | Does | Exit |
| --- | --- | --- |
| `apex certify plan` | what native verification needs, what this host can do, the commands, the owner, the cost | 0 |
| `apex certify inspect <artifact>` | reads one artifact | 0, or 1 on a refusal |
| `apex certify import --file <evidence>` | brings a candidate or a JUnit report in, recomputing digests | 0 |
| `apex certify gate --stage <stage>` | judges | 0 pass, 1 blocker, 2 usage |
| `apex certify report` | renders | 0 |

`gate` is the only one that judges. `report` renders the same verdict and exits
0.

## The seven outcomes, and the five that are not a pass

| Outcome | Means | Mandatory gate |
| --- | --- | --- |
| `passed` | the evidence satisfied the requirement | passes |
| `failed` | the evidence contradicted it | fails |
| `incomplete` | partial evidence; something needed was missing | fails |
| `unsupported` | **run this on a machine that can** | fails |
| `not_executed` | **run this** | fails |
| `inconclusive` | evidence was present and established neither way | fails |
| `waived` | it did not pass, and somebody accepted that | passes |

`unsupported` and `not_executed` are deliberately separate, and neither is a
limitation to route around. On a Linux host with no Xcode, no device and no
signing tool, an Apple or Android `production` gate **cannot** pass, and that
is the correct answer.

Quote the outcome. Never paraphrase one as "fine", and never report an
`incomplete` as a pass with a caveat.

## What to say, and what not to

| Do not write | Write |
| --- | --- |
| "certified" | "passed the `internal_testing` gate on the project's own declared requirements" |
| "Apple approved", "store ready" | "no store API was called; approval is not established" |
| "the signature is valid" | "a signature structure is present; verification needs `codesign` and did not run" |
| "the app requests these permissions" | "the permission source is `not_read`: the binary manifest was not decoded" |
| "the digest verifies the publisher" | "the recomputed digest matches the declared one, which is content identity, not provenance" |
| "the waiver passed it" | "it did not pass; the outcome was `unsupported`, and a waiver approved by X until Y was applied" |
| "no permissions found" | "no permission was established either way" |

## Reading an artifact

Nothing is extracted, nothing is executed, nothing is written. The reader
parses the ZIP central directory and reads **stored** entries at bounded
offsets.

Thirteen archive defects are reported. Twelve mark the artifact unsafe to
extract, and for those the contents are **not read**: an archive whose entry
names cannot be trusted is one whose bytes cannot be attributed to a name.
`nested_archive` is an observation, not a defect.

Three formats are deliberately not decoded, so each has a stated consequence
and a named owner tool:

| Not decoded | Consequence | Owner action |
| --- | --- | --- |
| DEFLATE | a compressed entry's bytes are not read | none; APEX reports the method |
| binary property list | no identifier, name or version from an Apple bundle | `plutil -convert xml1` |
| binary / protobuf `AndroidManifest.xml` | no application id, version, permissions or `android:debuggable` | `aapt2 dump badging` |

An architecture is not a platform: an `arm64` slice may target a device, a
simulator or macOS, and only the load command says which.

A declared `native_only` composition with no contradicting signal is
`inconclusive`, never `consistent`: a cross-platform runtime can be statically
linked into a binary APEX does not decode.

## The policy, in one paragraph

`.apex/release.json` declares four stages — `development`,
`internal_testing`, `release_candidate`, `production` — and nothing inherits.
Each requirement names one of eighteen ids, is mandatory unless it says
otherwise, needs a rationale when it is mandatory, and may demand local
execution or bound the evidence's age. A stage with no requirements cannot
pass. A waiver needs a requirement its stage declares, a rationale, an
approver and an expiry, is applied after the requirement is judged and only to
a result that did not pass, and never changes what the outcome would have been.

A report nobody passed in is not a clean report: a requirement naming Sentinel
rules, design checks, accessibility evidence or capabilities reports
`not_executed` when the matching `--*-report` was not given.

## Never

- Call a build certified, signed, approved or store-ready.
- Read a signing key, create a certificate, change a signing setting, request a
  store credential, upload an artifact or submit anything.
- Extract an archive, execute anything from one, or extract over an existing
  project.
- Decode a binary manifest or a binary plist by guessing, or report a figure
  APEX did not read.
- Trust a declared digest. The gate recomputes every one.
- Describe a simulator result as a device result.
- Weaken a policy, waive a requirement or pass `--stage development` to make a
  gate green.

## Read before writing a sentence about a verdict

- [Documentation/certification/limitations.md](../../Documentation/certification/limitations.md)
- [ADR 0021](../../Documentation/decisions/0021-certification-module-architecture.md)
- [Documentation/certification/release-policy.md](../../Documentation/certification/release-policy.md)

`Fixtures/ReleaseCandidateProject` passes `internal_testing` on portable
evidence and fails `production`. `Fixtures/BrokenReleaseCandidate` fails every
requirement its stage declares, each for a different reason, and is the fixture
to read when deciding what an outcome means.
