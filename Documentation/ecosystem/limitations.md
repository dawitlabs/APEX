# What a capability inventory does not establish

Read this before writing a sentence about what `apex ecosystem` found.

## The one sentence version

APEX reads files in a repository. It runs nothing, builds nothing, signs
nothing, starts no simulator and touches no device, so every observation it
makes stops at a declaration in a file.

## The ten levels, and the seven out of reach

"Does this project use HealthKit" is nine questions. These are the levels, in
order of strength:

| Level | APEX | Who could establish it |
| --- | --- | --- |
| `source_declaration` | **yes** | a file names the framework |
| `configuration_declaration` | **yes** | a key in a property list, entitlements file, privacy manifest or Android manifest |
| `declared_requirement` | **yes** | the owner, in `.apex/capabilities.json` |
| `build_configuration` | no | the build system, having resolved the target |
| `effective_built_capability` | no | the built and signed product |
| `runtime_availability` | no | the running process on a device |
| `user_authorization` | no | the operating system, having asked the user |
| `native_execution_evidence` | no | the integration, having run |
| `unsupported` | no | the platform |
| `unknown` | — | nothing was established |

A portable ecosystem PASS does not establish native integration readiness.

## Specific things APEX cannot see

**The merged Android manifest.** `AndroidManifest.xml` in a source tree is one
input to a merge that pulls in every library's manifest and substitutes
placeholders. A permission a dependency adds will not appear here, and a
`${placeholder}` is read as written. Only the Android build tools produce the
merged result.

**The resolved build configuration.** Build settings, schemes, product flavours,
build types, conditional compilation and Gradle variants can all add or remove
a capability. APEX reads neither an Xcode project nor a Gradle build.

**The signed product.** An entitlements file in a repository is a request. What
a signed application carries is decided by the provisioning profile and the
signing step.

**Anything a device would answer.** Hardware support, OS version support, a
user's grant, whether a background task was ever scheduled, whether a
notification arrived, whether a widget refreshed.

**A capability a dependency provides.** Detection reads this project's sources
and configuration documents. A framework used only inside a package APEX did
not read is not observed, so `evidence_missing` can mean "not here" rather than
"not used".

**Any minimum OS version, API level or target SDK requirement.** APEX states
none, for any capability. Those change with every platform release and a figure
APEX had not read from the vendor's own documentation would be a guess a reader
would act on. Each descriptor carries the vendor's page instead; `apex
ecosystem list --verbose` prints it.

## The lexical boundary

A source declaration is found by lexing, so it is comment-aware and
string-aware: an import inside a comment or a string literal is not a
declaration. It is still only a lexer
([ADR 0013](../decisions/0013-lexical-source-analysis-boundary.md)). It does not
know whether the imported symbol is used, whether the code path is reached, or
whether the call succeeded.

## The reading boundary

Every document is read through the bounded project reader: 1 MiB per file,
confined to the project root once symlinks are resolved, refusing absolute paths
and `..`. A document that is too large, outside the root, binary, or malformed
is reported as unreadable, and a detection with any unreadable document is
**incomplete**. That matters for one reason: a required capability absent from
an incomplete detection is `inconclusive`, not missing. The XML reader refuses
DOCTYPE and every markup declaration, so no entity is ever expanded; a binary
property list is refused rather than guessed at.

## Policy outcomes that establish nothing

`unknown_capability` and `inconclusive` are not verdicts about the project.
Both say APEX looked for nothing or could not finish looking, and both fail the
gate rather than passing it. `apex ecosystem validate` counts them separately
in its summary for that reason.

## Apple and Android are not symmetric

The two catalogues are not translations of each other. WorkManager, Credential
Manager, Health Connect, Glance and AppSearch have no Apple equivalent.
Notification delivery, background execution, permission models and link
verification differ in ways that matter to a design, and APEX describes each
platform in its own terms rather than mapping one onto the other.

## No store policy claim

Nothing here is a statement about App Store or Google Play review. A privacy
manifest APEX can read is not a privacy manifest a store will accept, and
nothing in APEX certifies compliance with either store's policies.
