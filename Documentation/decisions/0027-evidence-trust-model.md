# 0027 — An evidence envelope, and seven levels of trust

- Status: Accepted
- Date: 2026-12-07

## Context

`apex certify gate` reads reports the caller names. Before this decision it
read their *contents* and nothing else: a clean `apex audit --format json`
report satisfied a mandatory `security_rules` requirement no matter which
project, revision or policy produced it. The reproduction is one command:

```sh
apex audit /path/to/some-other-project --format json > audit.json
apex certify gate ./release-candidate --stage release_candidate --audit-report audit.json
```

That exited 0 with `PASS security_rules`, and the verdict was recorded with
provenance `local_execution` — for a file the gate had opened and parsed. Two
defects in one line: a report about another product certified this one, and the
record claimed APEX had run the engine.

Eleven more substitutions worked the same way: an older revision, a report
taken before the working tree changed, a different policy, a different
artifact, a report somebody edited after it was produced, a report missing the
field a requirement needed, a copy with a fresher modification time, an
unfinished run presented as finished, a fixture presented as a measurement, an
overstated provenance claim, and advisory evidence satisfying a mandatory gate.
Each is now a test in `Tests/ApexTests/EvidenceSubstitutionTests.swift`.

## Decision

### Every report carries an evidence envelope

`EvidenceEnvelope`, in `ApexCore` so that all five report-producing modules can
carry one without depending on each other, records what the evidence is about:
the producer and its version, the project and component, the source revision
and branch, the working tree's state, an input identity, the configuration and
policy identities, the artifact and workload it concerns, when the producer
says the run happened, whether the run finished, and the trust the producer
claims.

There is deliberately **no payload digest field**. A document cannot carry a
digest of itself, and a field that looked like one would be read as a tamper
check. The expected digest is declared by the candidate, outside the report.

### Trust is seven levels, and orthogonal to provenance

`EvidenceProvenance` already existed with three cases and is already serialized
in the candidate schema. Widening it would have changed the meaning of a field
in every committed document. `EvidenceTrust` is new and answers a different
question — not *where did this come from* but *what could the reader establish
about it*:

| Level | What it means |
|---|---|
| `synthetic` | Authored rather than measured. Establishes the shape of a record. |
| `producer_asserted` | Every field is the producer's claim. Nothing was checked. |
| `imported` | Read as a document; its identity fields correspond to what was expected. |
| `integrity_checked` | Its bytes hash to a digest declared outside it. |
| `locally_recomputed` | APEX computed the value from the subject itself. |
| `locally_executed` | APEX ran the engine in this invocation. |
| `authenticated` | Never produced by this build. |

Three properties make the model honest.

**A matching digest proves correspondence with an expected digest, not the
authenticity of the producer.** Whoever declared the digest could have computed
it over bytes they also supplied. `integrity_checked` says exactly that and
stops there.

**`authenticated` is declared and never produced.** APEX holds no keys and
verifies no signatures, and inventing a signature system for this round would
have meant inventing key distribution, revocation and trust roots as well. A
requirement demanding it is `unsupported` — "run this on a machine that can" —
rather than `not_executed`, because no APEX build can satisfy it.

**A document read from a path cannot exceed `integrity_checked`.** That is
`EvidenceTrust.ceilingForReadDocument`, and `EvidenceCorrespondence` applies it
to every assessment regardless of what the document claims. A report asserting
`locally_executed` is recorded as asserting it, with the level the reader
actually established beside it and `overstatedTrust` set.

### Identity binding is per requirement, except for two fields

`project` and `payload` bind at every stage. A report about another product and
a report whose bytes do not match the declared digest are the two substitutions
no stage tolerates.

Everything else — revision, inputs, configuration, policy, artifact, workload,
completion — is declared per requirement in `requiredEvidenceIdentity`. A dirty
tree and a revision that has moved on are ordinary during development, and a
gate nobody can live with is a gate that gets worked around. The requirement
that needs a field says so.

A mandatory requirement with no declared `minimumEvidenceTrust` gets a floor of
`imported` rather than none, so a fixture or a bare producer claim cannot
satisfy a mandatory gate by default.

### A filesystem timestamp is never a creation time

`maximumEvidenceAgeHours` still reads the file's modification time, which is
all a path can offer and is stated as such. The envelope's `recordedAt` is the
*producer's claim* about when the run happened, labelled that way in every
rendering. Neither is proof: a `cp` refreshes the mtime and leaves the claim
untouched, and a producer can write any claim it likes. What catches the copy
is the identity fields, which name the revision and the inputs the run actually
saw.

## Consequences

A pre-Round-10 report stays readable and is classified `legacy`: every identity
is `indeterminate`, the trust is `producer_asserted`, and the limitation says
to regenerate it. **APEX never fills a missing field in from the project
reading the report.** Doing so would make every report correspond to whatever
it was compared against, which is the defect with extra steps.

The evidence identity is derived from what the evidence is about — kind,
project, component, revision, policy, configuration, input digest — and is
deliberately not a nonce. A UUID there would have made every APEX report
differ between runs, and the reproducibility of this repository's own
documentation captures depends on it not doing that. Two productions of the
same evidence are told apart by `recordedAt` and by the payload digest.

Input hashing costs about 40 ms for 208 Swift files and 99 ms for all 593
tracked files, measured on the development host, so the identity is computed
unconditionally rather than behind a flag. Per-file digests are recorded only
for the in-memory expectation, not stamped into reports: they were 38% of the
audit report's bytes.

## Alternatives rejected

**Signing reports.** A signature would establish authenticity, which is the one
thing `integrity_checked` cannot. It also needs key generation, storage,
distribution, rotation and revocation, and a verifier has to decide which keys
to trust. Half of that shipped would be worse than none: a signature nobody
verifies against a known key reads as proof and is decoration.

**Refusing a dirty tree outright.** Most development happens on one. A gate
that cannot be run during development is a gate that is run once, at the end,
by somebody who has stopped reading it.

**Widening `EvidenceProvenance` to seven cases.** It is serialized in every
committed candidate document, and `local_execution` there would have silently
acquired a stronger meaning than it had when it was written.

**Hashing every file in the repository.** The scope is stated instead:
discovered source files, manifests, lockfiles, configuration files and
`.apex/*.json`. Files that look like secrets — `.env`, `.pem`, `.p12`, private
keys, `credentials.json` and the rest of
`EvidenceCommands.secretFilePatterns` — are excluded with the reason recorded,
and no file's contents ever reach a report. An inventory with bounds is
reported as an inventory with bounds: `truncated` is a field, and a truncated
identity is not comparable.
