# Platform support matrix

What APEX can do for each platform, stated at the level it actually reaches.
Where a row says "no", nothing in APEX reports otherwise.

## By platform

| | Apple | Android / Kotlin |
| --- | --- | --- |
| Capabilities catalogued | 21 | 20 |
| Source declarations detected | yes, Swift | yes, Kotlin and Java |
| Configuration documents read | `Info.plist`, `*.entitlements`, `PrivacyInfo.xcprivacy` | `AndroidManifest.xml`, `network_security_config.xml` |
| Capability policy evaluated | yes | yes |
| Declared model documents validated | yes | yes |
| Build system invoked | no | no |
| Merged manifest resolved | — | **no** |
| Resolved build configuration read | **no** | **no** |
| Signed product inspected | **no** | **no** |
| Compiled on this host | Swift only | **no**, no `kotlinc` and no Gradle |
| Simulator or emulator started | **no** | **no** |
| Device used | **no** | **no** |

The two "compiled" entries are the asymmetry worth naming. Swift compiles here,
inside the pinned `swift:6.1` container, so `swift.syntax` and `swift.typecheck`
are real. There is no Kotlin compiler and no Gradle anywhere on this host and
none in the container, so every toolchain-dependent Kotlin check reports as
skipped and four tests are excluded by `.enabled(if: kotlinToolchainAvailable)`
([ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md)).

## By evidence level

The same table, by what a claim would need. Three levels are reachable and
seven are not ([ADR 0019](../decisions/0019-ecosystem-module-architecture.md)):

| Level | Apple | Android |
| --- | --- | --- |
| `source_declaration` | yes | yes |
| `configuration_declaration` | yes | yes |
| `declared_requirement` | yes | yes |
| `build_configuration` | no | no |
| `effective_built_capability` | no | no |
| `runtime_availability` | no | no |
| `user_authorization` | no | no |
| `native_execution_evidence` | no | no |

## On-device intelligence

| | Status |
| --- | --- |
| Declared model metadata validated | yes |
| Artifact size checked against the file | yes |
| Declared SHA-256 recomputed | **no**, shape only |
| Core ML, ONNX or LiteRT artifact parsed | **no**, in any format |
| Model loaded or inference run | **no** |
| Accuracy, precision or recall reported | **no**, and no metric exists for one |
| Imported device measurements compared | yes, as `external_tool` / `mobile_application` |

See [ADR 0020](../decisions/0020-intelligence-evidence-boundary.md) and
[../intelligence/limitations.md](../intelligence/limitations.md).

## Interaction and authorization contracts

Portable: they are evaluated over a trace document, so they work for any
platform whose instrumentation can produce one. Twenty-seven invariants,
including the three authorization ones. What a satisfied contract establishes
is the application's own account of its behaviour, internally consistent
([../experience/limitations.md](../experience/limitations.md)).

## Not supported, and not planned next

A Rust, Go or TypeScript adapter; an Android or KMP *check* (both are
discovered and verified not at all, and a placeholder returning success would
be the worst possible change); a pinned container digest invented from a local
image id. Each is recorded in `ROADMAP.md` with its reason.
