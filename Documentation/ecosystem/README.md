# Native platform capabilities

What a project declares about its native integrations, judged against what the
owner says the product requires. APEX reads files: it runs nothing, builds
nothing, signs nothing, starts no simulator and touches no device.

## Start here

```sh
apex ecosystem list                      # the 41 capabilities this build can detect
apex ecosystem inspect ./MyApp           # what the project declares; judges nothing
apex ecosystem validate ./MyApp          # .apex/capabilities.json as a gate
```

## The documents

| | |
| --- | --- |
| [capability-policy.md](capability-policy.md) | `.apex/capabilities.json`: the schema, the nine outcomes, and what a satisfied policy establishes |
| [limitations.md](limitations.md) | **read this before writing a sentence about what APEX found** |
| [apple-capabilities.md](apple-capabilities.md) | the 21 Apple capabilities, what detects each, and what each needs |
| [android-capabilities.md](android-capabilities.md) | the 20 Android capabilities, in Android's own terms |
| [platform-support.md](platform-support.md) | the matrix: what APEX does per platform, and where it says no |
| [playbooks/](playbooks/README.md) | seven integration shapes, each with the part that needs a device named |

On-device intelligence is next door, in
[../intelligence/](../intelligence/model-evidence.md).

## The one idea

"Does this project use HealthKit" is nine questions, and a tool that reads
files can answer three of them:

| Level | Reachable |
| --- | --- |
| a framework named in source text | **yes** |
| a key in a configuration document | **yes** |
| a requirement the owner declared | **yes** |
| what the build resolved | no |
| what the signed product carries | no |
| what a device supports | no |
| what the user authorized | no |
| that the integration ran | no |

Collapsing those into "detected" is how a portable analysis comes to be read as
integration readiness. Every level carries its own description of what it does
not mean, and **a portable ecosystem PASS does not establish native integration
readiness**
([ADR 0019](../decisions/0019-ecosystem-module-architecture.md)).

## What this is not

- Not a store policy check. Nothing here certifies App Store or Google Play
  compliance.
- Not a version oracle. APEX states no minimum OS version, API level or SDK
  requirement for any capability; each descriptor carries the vendor's page
  instead.
- Not an Android build. There is no `kotlinc` and no Gradle on this host, so no
  Android compilation or execution claim appears anywhere.
- Not a runtime. The module cannot spawn a process or reach a network, and the
  layer graph enforces it.
