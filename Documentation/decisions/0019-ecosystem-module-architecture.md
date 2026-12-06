# 0019 — Ten evidence levels, one module, and no guessed platform facts

- Status: Accepted
- Date: 2026-12-06

## Context

Round 06 asked APEX to say something useful about native platform integration:
push notifications, deep links, widgets, Live Activities, background work,
wearables, health data, biometrics, billing, on-device machine learning. Forty
or so named capabilities across two platforms, each with its own configuration
keys, entitlements, permissions, lifecycle hazards and privacy consequences.

Three shapes present themselves, and two of them produce confident fiction.

The first is a module per capability: `ApexNotifications`, `ApexWidgets`,
`ApexHealth`, `ApexWearables`, `ApexIntelligence`. Twenty-odd targets, twenty
sets of layer edges, and twenty places to re-read the same `Info.plist`
slightly differently. The concerns are not independent — nearly every one of
them is a statement about the same handful of documents — and a second
filesystem walk is how a source file gets counted twice.

The second is to ship platform facts: minimum OS versions, API levels, target
SDK requirements, which capability needs which entitlement on which release. It
is the most immediately useful-looking option and the most dangerous. Those
facts change with every platform release, APEX has no access to a vendor's
documentation at runtime, and a figure APEX had not read is a guess a reader
would act on. A wrong minimum version is worse than none, because none sends
the reader to the vendor and a wrong one does not.

The third problem is subtler and is the one that matters most. "Does this
project use HealthKit" is not one question. A file may import the framework. A
property list may declare the usage string. An entitlements file may request
the entitlement. The owner may have declared the capability required. The build
may or may not have resolved it; the signed product may or may not carry it;
the device may or may not support it; the user may or may not have authorized
it; and the code may or may not have ever run. Those are nine different claims
and a tool that reads files can make three of them. Collapsing them into
"detected" is how a portable analysis comes to be read as integration
readiness.

## Decision

**One module, `ApexEcosystem`, depending on `ApexCore`, `ApexDiscovery`,
`ApexSentinel` and `ApexPerformance`** — and, like `ApexSentinel`, on neither
`ApexVerification` nor `ApexBenchmark`. A capability can therefore be detected,
a policy evaluated and a model document validated by code that cannot spawn a
process or reach a network. The layer graph enforces it: `.apex/config.json`
declares thirteen layers and 105 forbidden edges, derived from the manifest by
`scripts/generate-architecture-policy.sh`, and `arch.forbidden-import` is
mandatory.

**Ten evidence levels, three of them reachable.** `CapabilityEvidenceLevel`
names all ten and `portablyEstablishable` is true for exactly three:

| Level | Reachable | What it means |
| --- | --- | --- |
| `source_declaration` | yes | a framework named in source text |
| `configuration_declaration` | yes | a key in a property list, entitlements file, privacy manifest or manifest |
| `declared_requirement` | yes | the owner declared it in `.apex/capabilities.json` |
| `build_configuration` | no | what the build system resolved |
| `effective_built_capability` | no | what the built product carries |
| `runtime_availability` | no | what the running process found |
| `user_authorization` | no | what the user granted |
| `native_execution_evidence` | no | that the integration ran |
| `unsupported` | no | the platform does not offer it |
| `unknown` | no | nothing was established |

Each level's `describe` says what it does *not* mean, because the levels exist
to stop a reader rounding up and a level with only a positive description
invites exactly that.

**No minimum OS version, API level or SDK figure anywhere.** Every descriptor
carries the vendor's documentation URL and
`CapabilityCatalogue.versionLimitation`, which says plainly that APEX states no
version requirement and why. The descriptor type has no field for one, so a
future contributor cannot add a guess without an ADR.

**Two platform catalogues that are not mirrors of each other.** Twenty-one
Apple capabilities and twenty Android ones. WorkManager, Credential Manager,
Health Connect, Glance and AppSearch have no Apple equivalent and are not
described as though they did; API level, target SDK, device availability and
library version stay four separate things. A test asserts the Android ids are
not a subset of the Apple ones, because the cheapest way to write the second
catalogue would have been to translate the first.

**An explicit policy, with no default.** `.apex/capabilities.json` declares
each capability as `required`, `optional` or `prohibited`, with a rationale
required for the first and third. There is no default requirement: a capability
the owner has not declared is not judged. A required capability with no
evidence is `evidence_missing`; with only a source import where the declaration
asked for configuration evidence, `configuration_evidence_missing`; and if any
document in scope could not be read, `inconclusive` rather than absent, because
an unreadable `Info.plist` does not establish that a capability is missing. An
id this build has no descriptor for is `unknown_capability`: not an error,
because a policy written for a newer APEX must stay readable, and not absence,
because that would make it pass.

**Three Sentinel rules, none mandatory, all skipping without a policy.** APEX's
own repository declares no `.apex/capabilities.json`, so all three report
`skipped` on it. That is the correct outcome and it is visible in
`Examples/ecosystem-audit.txt`.

## Consequences

A portable ecosystem PASS does not establish native integration readiness, and
every surface says so: the terminal output, the Markdown report, the JSON, the
help and the limitations on each descriptor. The reachable-levels table above
is the whole argument for the module in one place.

The cost is honesty-shaped. APEX will report a satisfied requirement for a
project whose build excludes the capability entirely, because a file read cannot
see a build. It will report `evidence_missing` for a capability provided by a
dependency APEX did not read. Both are stated rather than engineered around:
the alternative is to invoke a build system, which is `ApexVerification`'s job
and is specifically what this module may not do.

Four capability facts remain outside APEX for good: the merged Android
manifest, the resolved build configuration, the signed entitlements of a
product, and anything a device or simulator would have to answer. Each needs a
toolchain this host does not have, and
[ADR 0010](0010-kotlin-toolchain-strategy.md) already records what that costs.

## Alternatives rejected

- **A module per capability.** Twenty targets for one `Info.plist`.
- **Shipping platform version requirements.** Confident fiction with a short
  shelf life; see the version limitation on every descriptor.
- **A single `detected` boolean.** The whole defect this ADR exists to prevent.
- **A default requirement for undeclared capabilities.** Any default is a
  policy nobody chose, and "optional" in particular would make an inventory
  look like a pass.
- **Refusing a policy with an unknown capability id.** It would make an older
  APEX unable to read a newer policy, and the alternative of treating the id as
  absent is worse.
