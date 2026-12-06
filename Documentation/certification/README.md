# Release certification

`apex certify` answers one question: **is this build allowed out?**

It answers it the way the rest of APEX answers questions — from evidence, with
every outcome named and every limitation stated — rather than by running a
build and reporting an exit code.

## The five subcommands

| Command | Does | Exit code |
| --- | --- | --- |
| `apex certify plan` | prints what genuine native verification needs, what this host can do, the exact commands, who has to run them and what costs money | always 0 |
| `apex certify inspect <artifact>` | reads one `.ipa`, `.xcarchive`, `.app`, `.apk` or `.aab` | 0, or 1 on an artifact it refused |
| `apex certify import --file <evidence>` | brings a release candidate document or a JUnit report into `.apex/release-candidate.json`, recomputing every artifact digest | 0 |
| `apex certify gate --stage <stage>` | judges the candidate against the policy for one stage | 0 on a pass, 1 on a blocker, 2 on a usage problem |
| `apex certify report` | renders the candidate, and the gate it would produce where a stage is given | always 0 |

`gate` is the only one that judges. `report` renders the same verdict and exits
0, which is the same split as `apex ecosystem inspect` against
`apex ecosystem validate`.

## Start here

```sh
# What would it take to verify this natively, and what can this machine do?
apex certify plan .

# What is in the artifact?
apex certify inspect build/MyApp.ipa

# Bring the test results in, and recompute the artifact's digest
apex certify import . --file results/junit.xml --save

# Judge it
apex certify gate . --stage internal_testing \
  --audit-report audit.json \
  --design-report design.json
```

## The documents

| File | What it is |
| --- | --- |
| `.apex/release.json` | the policy: what each stage requires. [release-policy.md](release-policy.md) |
| `.apex/release-candidate.json` | the evidence: one build, its tests, its artifacts, its signature. [evidence-schema.md](evidence-schema.md) |

Both are versioned additively, like every other APEX schema
([ADR 0009](../decisions/0009-additive-schema-versioning.md)): an omitted
collection decodes as empty, and an omitted outcome decodes as `not_executed`
rather than as a pass.

## Read this before quoting a verdict

[limitations.md](limitations.md). In one sentence: a pass means the evidence
satisfied the requirements **the project itself declared** for one stage. It is
not Apple or Google approval, not a signature verification unless it says so,
not a provenance claim, and not a statement that the application works.

The architecture and the reasoning behind it are in
[ADR 0021](../decisions/0021-certification-module-architecture.md).

## Also here

- [apple-build-integration.md](apple-build-integration.md) — what the Apple
  lane needs, and what APEX will and will not run
- [android-build-integration.md](android-build-integration.md) — the Gradle and
  SDK story, including why an APK's manifest is not decoded
- [artifact-inspection.md](artifact-inspection.md) — what is read out of each
  artifact form, and the archive safety model
- [ci-integration.md](ci-integration.md) — wiring the gate into a pipeline
