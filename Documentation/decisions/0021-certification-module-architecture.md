# 0021 — Release certification as a gate over evidence, not a build service

- Status: Accepted
- Date: 2026-12-07

## Context

Everything in APEX up to this round answers a question about a project: what it
contains, whether its checks pass, what its rules find, what its benchmarks
measure, what its design declares, what platform capabilities it asks for.
None of it answers the question somebody actually has to answer before
shipping: **is this build allowed out?**

That question has a shape the earlier modules do not. It is about one artifact
rather than a repository; it is asked at a particular moment, so the age of the
evidence matters; it is answered differently for a developer's own loop than
for a production release; and it is the one question where an exception has to
be representable, because real releases ship with known, accepted gaps.

The obvious implementation is a build service: APEX runs `xcodebuild`, runs
`gradle`, parses the result bundle, verifies the signature, and reports whether
the release is ready. On a macOS host with Xcode and the Android SDK that would
work. This repository's host has neither, and more importantly a tool that
*only* works on such a host is a tool whose verdicts cannot be audited anywhere
else.

## Decision

`ApexCertification` is a gate over evidence. It:

- depends on `ApexCore`, `ApexDiscovery`, `ApexSentinel` and `ApexEcosystem`,
  and on **neither `ApexVerification` nor `ApexBenchmark`**, so like
  `ApexSentinel` it cannot spawn a process and cannot reach a network;
- reads a versioned `ReleaseCandidate` document and a `ReleasePolicy`, and
  produces a `CertificationReport` with one `RequirementResult` per declared
  requirement;
- receives the other engines' results as an `ExternalEvidenceSummary` value,
  filled in by the CLI from JSON reports the caller names, rather than running
  them;
- inspects artifacts by reading bytes at bounded offsets, extracting nothing;
- states, in the report, what a pass does not mean.

### Why the module cannot spawn

The layer graph is the enforcement, exactly as for Sentinel
([ADR 0012](0012-sentinel-rule-engine.md)). The certification gate is the piece
of APEX most likely to be pointed at an artifact from outside the project, and
the piece whose verdict carries the most weight. A gate that could run a
process could be made to run one by a document it read. It cannot, and the
`.apex/config.json` layer policy fails the audit on an import that would change
that.

The digests the gate judges are computed by the CLI, which can spawn, and
handed in as `ArtifactDigest` values. This is the same arrangement the
intelligence validator already uses.

### Why evidence rather than execution

Three reasons, in order of weight.

**A verdict has to be auditable off the machine that produced it.** A release
candidate document plus a policy is enough to re-derive the verdict anywhere,
including on a reviewer's laptop and in a pull request. A verdict that exists
only as the exit code of a build on one Mac is not reviewable.

**The toolchains are not available here, and pretending otherwise would be
fabrication.** There is no Xcode, no iOS SDK, no `kotlinc`, no Gradle and no
Android `build-tools` on this host, and the prohibition against inventing them
is absolute. A requirement whose evidence needs a toolchain this host lacks
reports `unsupported`, which **fails** a mandatory gate. `apex certify plan`
exists to make that failure actionable: it prints exactly what is missing, the
exact commands, who has to run them, and whether any of it costs money.

**Imported evidence is honest about itself.** A document that reached APEX
carries no signature and no attestation, and the model says so on every record
and in every report that rests on one. A policy that will not accept that can
set `requireLocalExecution`, and then an imported record does not satisfy the
requirement at all.

### The outcomes

Seven, and five of them fail a mandatory requirement:

| Outcome | Means |
| --- | --- |
| `passed` | the evidence satisfies the requirement |
| `failed` | the evidence contradicts it |
| `incomplete` | the evidence needed does not exist |
| `unsupported` | this host cannot produce that evidence |
| `not_executed` | the thing that would produce it never ran |
| `inconclusive` | the evidence exists and does not settle the question |
| `waived` | it did not pass, and a scoped, dated, approved exception is in force |

`unsupported` and `not_executed` are separate on purpose. "Run this somewhere
else" and "run this" are different instructions, and collapsing them into one
is how a gap becomes invisible. Neither is a pass.

### Waivers

A waiver names one requirement, one or more stages, an approver and an expiry.
It is applied **after** the requirement is judged and **only** to a result that
did not pass, so the record always carries what the outcome would have been. An
expired waiver is reported as not in force, and fails `waivers_reviewed` if the
policy declares it. A waiver for a requirement its stage does not declare, or
scoped to a stage other than the one it is written under, is refused at load:
both read as an exception that is in force and is not.

### Stages

Four — `development`, `internal_testing`, `release_candidate`, `production` —
ordered, and **nothing inherits**. Each stage states its own requirements,
because a stage that inherits silently is a stage nobody can read. The stage is
never defaulted on the command line, for the same reason: a development pass is
not a production pass, and a tool that guessed which one you meant would
eventually guess wrong in the expensive direction.

## What this is not

**APEX certification is not Apple or Google approval.** It is APEX's verdict
against a policy the project wrote. No store API is called, no review guideline
is evaluated, nothing is submitted and nothing is uploaded. Every report says
so, and the phrase "fully certified" is not used about anything.

**No signing material is touched.** No private key is read, no certificate is
created, no signing setting is changed, no store credential is requested. A
`_CodeSignature` directory, an `embedded.mobileprovision` and a
`META-INF/*.RSA` are files; their presence means a signing tool ran.
Verification needs `codesign` or `apksigner`, and where those are absent the
signature state is `verification_unavailable`.

**Nothing is extracted and nothing is executed.** There is no `unzip`, no
write to a path taken from an entry name, no symbolic link followed and no
temporary directory. The archive reader parses the central directory and reads
stored entries at bounded offsets. This removes most of the classic archive
attacks structurally rather than by a check: a traversing name has nowhere to
traverse to. The names, duplicates, symlinks, ratios and malformed metadata are
still reported, and an archive carrying any of them is marked as unsafe to
extract and its contents are not read — because an archive whose entry names
cannot be trusted is one whose contents cannot be attributed to a name.

**No DEFLATE decoder, no binary property list decoder, no binary
`AndroidManifest.xml` decoder.** Each is a hand-rolled binary parser over
attacker-adjacent input, which is the same reasoning as
[ADR 0020](0020-intelligence-evidence-boundary.md). The consequences are
stated rather than worked around: a compressed entry's contents are reported as
not read, naming the method; a binary `Info.plist` yields no identity and names
`plutil -convert xml1`; an APK's application id, version code, version name and
debuggable flag are **not read**, and the report names `aapt2 dump badging`.

**No attestation.** There is no in-toto statement, no SLSA provenance
predicate and no Sigstore bundle. The fields such a predicate would need —
subject digest, builder identity, source revision, build configuration,
dependency identities — are recorded, so emitting one later is a serialization
rather than a redesign.

## Consequences

The module is 14th in the layer graph, which took `.apex/config.json` from 13
layers and 105 forbidden edges to 14 and 125. The policy is generated from the
manifest by `scripts/generate-architecture-policy.sh`, so the edges were not
hand-counted.

An honest consequence worth stating plainly: on this host, a `production` gate
cannot pass for any Apple or Android candidate, and that is the correct
outcome rather than a limitation to route around. The demonstration fixture
passes `internal_testing` on portable evidence and fails `production` with
three blockers, each a different adverse outcome: `physical_device_testing`
failed on a host destination, `signature_verified` incomplete with no signature
evidence to judge, and `security_rules` not executed because no audit report
was passed in.

Two defects in older code were found by this round's work and fixed here
rather than deferred, because both would have made the new module quietly
wrong:

- Terminal output had no trust boundary, which Round 06 recorded as an open
  defect. `TerminalLine` closes it, with the same structure-versus-value
  separation `MarkdownLine` has always had. Sanitizing at the output boundary
  genuinely cannot work, which was the earlier reasoning; separating the two in
  the type system does, and makes `--no-color` safe by construction.
- `XMLReader` refused any document carrying a `DOCTYPE`, which meant refusing
  **every** XML property list Apple's tools write, since all of them open with
  the standard `PLIST 1.0` declaration. No fixture in this repository carried
  the line, so nothing caught it until an Xcode-built artifact was read. A
  `DOCTYPE` with no internal subset is now stepped over without resolving
  anything; one that opens an internal subset, where `<!ENTITY>` and with it
  both XXE and billion-laughs live, is still refused.

## Alternatives rejected

**Run the builds.** Rejected for the three reasons above. `apex certify plan`
is what replaces it, and it is a document rather than an attempt.

**One `certify` check inside `ApexVerification`.** Would have given the gate a
process runner, and would have tied a release verdict to a module whose job is
running tools. The whole point is that the verdict is derivable from evidence.

**A numeric readiness score.** Refused by
[ADR 0007](0007-no-overall-score.md) and refused again here. Twelve
requirements with twelve stated outcomes is the answer; a percentage is a way
of not reading them.

**Inherit requirements between stages.** Convenient and unreadable. A
`production` policy that silently includes `development`'s requirements is a
policy whose contents nobody can enumerate.
