---
name: apex-ecosystem
description: Inventory and gate a Swift or Kotlin project's native platform integrations with the APEX CLI — push notifications, deep links, widgets, Live Activities, background tasks, WorkManager, wearables, HealthKit, Health Connect, Core ML, LiteRT and thirty more — against an explicit required/optional/prohibited capability policy, plus declared on-device model evidence and authorization contracts over interaction traces. Use when asked which native capabilities a project uses or declares, whether a required integration is actually configured rather than merely imported, whether a prohibited one has crept in, what a push, deep-link, widget, background-sync, wearable, health or on-device-ML integration needs, or to check an on-device model declaration. Also use when a claim about native readiness, privacy, consent or local inference needs checking rather than assuming, and whenever the question is "does this project use X" — because that is nine questions and only three are answerable by reading files.
---

# APEX ecosystem

Establish what a project declares about its native integrations, and report
nothing more.

The one thing to hold onto: **APEX reads files.** It runs nothing, builds
nothing, signs nothing, starts no simulator or emulator, touches no device,
contacts no push service, reads nobody's health data, and loads no model. A
project that satisfies every declared requirement may still have a broken
integration, and saying so is part of the job rather than a caveat to bury.

## Before anything else

"Does this project use HealthKit" is nine questions:

| Level | Reachable by reading files |
| --- | --- |
| `source_declaration` — a framework named in source text | **yes** |
| `configuration_declaration` — a key in a property list, entitlements file, privacy manifest or Android manifest | **yes** |
| `declared_requirement` — the owner declared it in `.apex/capabilities.json` | **yes** |
| `build_configuration` — what the build system resolved | no |
| `effective_built_capability` — what the built product carries | no |
| `runtime_availability` — what the running process found | no |
| `user_authorization` — what the user granted | no |
| `native_execution_evidence` — that the integration ran | no |
| `unsupported` / `unknown` | the two honest non-answers |

Collapsing those into "detected" is the characteristic error. Say the level.

## Sequence

### 1. Find out what is there

```sh
apex ecosystem list                      # the 41 capabilities this build detects
apex ecosystem list --platform android   # one platform
apex ecosystem list --json               # the full descriptors
apex ecosystem inspect .                 # what this project declares
```

`inspect` judges nothing and exits 0. It prints each capability, the levels at
which it was observed, and the file and line or key that established each one.
If a policy exists it also prints how many declarations *would* fail, which is
the hint to run `validate`.

Read the observation lines. "`Resources/Info.plist` — declares
`NSHealthShareUsageDescription`" and "`Sources/Health.swift:3` — imports
`HealthKit`" are different claims, and the difference is the whole point.

### 2. Read the policy, or say there is none

```sh
apex ecosystem validate .
```

With no `.apex/capabilities.json` this exits 2 and names the documentation.
**That is not a pass.** A project with no policy has declared no requirement,
so nothing was gated; say exactly that.

The document is explicit, with no defaults:

```json
{
  "schemaVersion": 1,
  "declarations": [
    { "capability": "apple.user-notifications", "requirement": "required",
      "rationale": "A summary is delivered by notification.",
      "requireConfigurationEvidence": true },
    { "capability": "apple.core-location", "requirement": "prohibited",
      "rationale": "The product deliberately collects no location." }
  ]
}
```

`requireConfigurationEvidence` is the flag worth understanding: without it a
framework import satisfies a requirement, and with it the capability must also
appear in a configuration document. An `import HealthKit` with no entitlement
and no usage string is an app that crashes on first use.

### 3. Check the models, if any

```sh
apex intelligence inspect . --metrics
apex intelligence validate .
```

`validate` performs exactly one real check on an artifact: its byte count
against the file on disk. Everything else is the owner's claim, validated for
internal consistency. Eight problem codes are defects and fail; six mean APEX
could not check something, and those never fail and never pass.

### 4. Judge consent with a trace, not a declaration

A declared `processingBoundary` of `on_device` is a declaration. What judges
consent is `apex experience` with an `authorization` contract:

| Invariant | Catches |
| --- | --- |
| `authorization.use-without-grant` | a deep link or notification action reaching protected state with no grant |
| `authorization.use-after-revocation` | a withdrawn consent spent afterwards |
| `authorization.grant-owner-mismatch` | one account's grant used for another |

All three are opt-in, all three are critical, and events spanning two clock
domains report inconclusive rather than satisfied.

## Interpreting outcomes

Nine capability requirement outcomes. Five fail.

| Outcome | Means | Pass? |
| --- | --- | --- |
| `satisfied` | required, with evidence at the level the owner asked for | yes |
| `optional_present` | optional and present | yes |
| `optional_absent` | optional and absent | yes |
| `prohibited_absent` | prohibited and absent, which is the policy working | yes |
| `evidence_missing` | required, and nothing in scope declares it | **no** |
| `configuration_evidence_missing` | required with configuration evidence, and only a source declaration was found | **no** |
| `prohibited_present` | prohibited, and present | **no** |
| `unknown_capability` | this build has no descriptor, so it looked for nothing | **no** |
| `inconclusive` | a document in scope could not be read, so absence is not established | **no** |

A capability the owner never declared does not appear: it is not evaluated and
it is not a finding.

The last two establish nothing and fail anyway, which is deliberate: a gate
that passes when it has learned nothing is not a gate, and an unparseable
`Info.plist` must not make a prohibited capability read as clean.

## Traps to avoid

**"The project uses WidgetKit."** It imports it, or declares
`NSSupportsLiveActivities`, or the owner requires it. Say which.

**"Ecosystem validation passed, so the integration is ready."** No. A portable
PASS establishes that every declared requirement has evidence at the level
asked for. Nothing was built, signed, installed, launched or granted.

**"HealthKit needs iOS 8 or later."** APEX states no version for anything — no
minimum OS version, no API level, no target SDK. Point at the descriptor's
vendor reference and do not fill the gap from memory; a wrong minimum version
is worse than none, because none sends the reader to the vendor.

**"The Android equivalent of X."** Several Android capabilities have none.
WorkManager's durability, Credential Manager, Health Connect's separate
permission model, Glance and AppSearch are not Apple features with different
names, and API level, target SDK, device availability and library version are
four separate things.

**"The manifest declares it, so the app has it."** `AndroidManifest.xml` is a
source document; the merged manifest is a build output APEX does not read. The
same holds for an entitlements file against a signed product.

**"The digest matches."** APEX validates a declared SHA-256 for shape and never
recomputes it. A digest field establishes nothing about the bytes.

**"Inference is 12 ms, so the neural engine ran."** Wall-clock time does not
identify a backend, and every intelligence metric is an imported
`external_tool` / `mobile_application` figure that cannot be compared with a
host-process measurement.

**"Quantization kept the accuracy."** APEX has no accuracy metric, by design.
That claim needs a labelled dataset and a comparative evaluation.

**"The trace shows local inference, so nothing was transmitted."** A trace is
the application's own account. Only an observer outside it establishes that.

**"No capability problems found."** When `validate` exited 2 for want of a
policy, or every rule reported `skipped` because the project declares none.

## When this is the wrong skill

- Running a project's own tools, reading test counts, auditing source-level
  policy or benchmarking: `apex-verification`.
- Design tokens, contrast, component contracts and visual evidence:
  `apex-design`.
- Building a native integration rather than checking what is declared: the
  playbooks are advice, not a build system, and APEX compiles none of their
  sketches.

## Reporting back

1. What is declared, and at which level, from `inspect`.
2. The outcome of each declaration, in APEX's own word.
3. Which outcomes established nothing, and why.
4. What a satisfied policy does not establish.

Good: "Eight capabilities are declared. Seven are satisfied and
`apple.healthkit` is `configuration_evidence_missing`: `Sources/Health.swift:3` imports
HealthKit and no configuration document declares the entitlement or a usage
string, and the declaration asks for configuration evidence. One declaration
established nothing — `apple.app-intents` is `unknown_capability`, so this
build looked for nothing and the id may be misspelled. None of this says the
integrations work: nothing was built, signed, installed or granted, and the
levels APEX reaches stop at what somebody committed."

Good: "No `.apex/capabilities.json`, so `validate` exited 2 and nothing was
gated. `inspect` found CoreLocation at both source and configuration level,
which is worth asking about if the product is not meant to collect location."

Bad: "The project uses HealthKit, WidgetKit and push notifications and is ready
to ship."

Bad: "All capabilities validated — native integration confirmed."

## Reference

`Documentation/ecosystem/README.md` indexes the pages; the ones worth opening
when a question gets specific:

- `capability-policy.md` — the schema, all nine outcomes, what a pass means
- `limitations.md` — everything on one page
- `apple-capabilities.md`, `android-capabilities.md` — the catalogues,
  generated from the binary
- `platform-support.md` — the matrix, including the rows that say no
- `playbooks/` — seven integration shapes, each naming the part that needs a
  device
- `../intelligence/model-evidence.md` — the model document and its fourteen
  problem codes
