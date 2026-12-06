# Evidence schema

APEX persists what it did so a report can be rendered without re-running
anything. This is the contract other tools and agents read.

## Files

```
.apex/
├── config.json                         configuration, schema version 1 or 2
└── evidence/
    ├── run-<UTC timestamp>-<id>.json   one run record per verify
    └── logs/<id>/*.log                 retained stdout/stderr captures
```

Run file names sort chronologically, so "latest" needs no index.
`.apex/evidence/` belongs in `.gitignore`; `.apex/config.json` is meant to be
committed.

Verification scratch is **not** written inside the project. It goes to a
per-run directory under the system temporary directory, created with
owner-only permissions, and is removed when the run returns. The only files
APEX writes into a project are the evidence records and captured output above —
and, on an explicit `apex design export --export-to <dir>`, the generated
token files in the directory you name, each carrying APEX's generated header
and never overwriting a file that lacks it.

Two kinds of evidence are **declared by the project and read, never written**,
each with its own schema version and each refused rather than partially read
when the version is unknown:

```
.apex/
├── benchmarks.json                     benchmark definitions, schema 1
├── experience.json                     interaction contracts, schema 1
├── design.json                         the design system, schema 1
├── traces/*.json                       interaction traces, schema 1
└── <paths design.json names>           token documents (DTCG), screenshot
                                        evidence records (schema 1), review
                                        records (schema 1)
```

Every path in those documents is project-relative, rejected if it is absolute,
contains `..`, or resolves outside the project root once symlinks are
resolved. None of them is executed, and none is rewritten by a read.

## Versioning

Three schemas carry independent versions:

| Schema | Field | Current | Also read |
| --- | --- | --- | --- |
| Configuration | `schemaVersion` | 2 | 1 |
| Run record | `schemaVersion` | 2 | 1 |
| Evidence bundle | `schemaVersion` | 2 | 1 |
| Project inventory | `schemaVersion` | 2 | 1 |
| Environment report | `schemaVersion` | 2 | 1 |

Every reader checks the version before decoding anything else and fails with the
version named, rather than producing a confusing decoding error. A file from a
future version is refused, never partially read.

**Version 2 is additive. Nothing was removed and nothing changed meaning.**
Every field it added is optional with a documented default, so a version 1 file
decodes unchanged and the new fields read as `nil`, which carries real
information: *this run did not record that*. See
[ADR 0009](../decisions/0009-additive-schema-versioning.md).

**A file is never rewritten as a side effect of being read.** Only
`apex init --force` replaces a configuration, and it says so. Historical
evidence is never upgraded: a record written at schema 1 stays at schema 1,
renders, and compares. This repository's own `.apex/config.json` is still at
schema 1 on purpose, so compatibility is exercised every time anyone runs APEX
on APEX, and `Fixtures/SchemaVersion1/` holds byte-for-byte copies of a
configuration and a run record as APEX 0.1.0 wrote them.

What version 2 added:

| Shape | Field | Default when absent |
| --- | --- | --- |
| Configuration | `discovery.excludedSourceSuffixes` | nothing excluded |
| Configuration | `verification.ecosystems`, `.components`, `.requiredCapabilities` | no restriction |
| Configuration | `verification.swift`, `verification.kotlin` | no per-language policy |
| Configuration | `verification.dockerImageDigest` | the image is not pinned |
| Check evidence | `componentID`, `ecosystem` | unknown; a version 1 record has no components |
| Inventory summary | `components`, `sourceCountsByLanguage` | unknown |
| Project inventory | `components`, `gradleWrappers` | empty |
| Source file | `language`, `componentID` | `swift`, no owner |

Compatibility rules while APEX is below 1.0:

- Adding an optional field is a minor change; readers must tolerate unknown
  fields being absent.
- Removing a field, renaming one, or changing the meaning of an enum case
  raises the schema version.
- `CheckOutcome` and `OverallStatus` raw values are stable strings
  (`not_executed`, `infrastructure_error`), asserted by a test. Do not derive
  them from the Swift case names.
- Each check also carries `checkVersion`, raised when the meaning of its result
  changes even if the schema does not.

## Run record

```jsonc
{
  "schemaVersion": 2,
  "evidence": {
    "schemaVersion": 2,
    "apexVersion": "0.1.0",
    "runID": "4F34C77C-...",
    "generatedAt": "2026-12-05T08:42:33Z",
    "projectName": "APEX",
    "projectRoot": "<project>",       // placeholder, not an absolute path
    "hostPlatform": "Linux",
    "hostArchitecture": "x86_64",
    "checks": [ /* CheckEvidence */ ],
    "inventory": { /* counts, components, sourceCountsByLanguage */ },
    "capabilities": [ /* id, state, detail */ ]
  },
  "inventory":   { /* full ProjectInventory, optional */ },
  "environment": { /* full EnvironmentReport, optional */ }
}
```

## CheckEvidence

| Field | Meaning |
| --- | --- |
| `checkID` | Stable identifier, such as `swiftpm.test` or `kotlin.gradle.test` |
| `checkVersion` | Raised when the check's meaning changes |
| `componentID` | The component this check was run against, such as `gradle:app`. Absent in schema 1 |
| `ecosystem` | `swift` or `kotlin`. Absent in schema 1 |
| `title` | Human-readable name |
| `outcome` | APEX's verdict; one of the seven outcomes |
| `summary` | One sentence stating what was established |
| `startedAt`, `durationSeconds` | When it ran and for how long |
| `workingDirectory` | Portable path of the directory it ran in |
| `sourceRevision` | Git HEAD revision, where one was readable |
| `toolchain` | Tool, path, version string and target triple |
| `commands` | Each command run: arguments, exit code, timeout, byte counts |
| `files` | `discovered`, `attempted`, `passed`, `failed`, `skipped` |
| `testCounts` | `executed`, `failed`, per-framework breakdown, test file count |
| `diagnostics` | Severity, file, line, column, message |
| `limitations` | What must not be concluded from this result |
| `artifacts` | Retained logs, by kind and portable path |

`outcome` and `commands[].exitCode` are deliberately independent. A record with
`"outcome": "inconclusive"` and `"exitCode": 0` is the zero-test case and is
correct, not contradictory.

`testCounts.executed` is nullable. `null` means unknown. It is never written as
`0` to stand in for unknown.

`componentID` is `<build system>:<path relative to the project root>`, with the
declaring bundle's name appended after `#` where one directory holds two
components of the same build system, as an `.xcodeproj` and an `.xcworkspace`
side by side do. It is stable across runs and is the key `apex diff` compares
on, so two checks are compared only when their `checkID` and their
`componentID` both match.

## Components

A **component** is one independently buildable part of a repository. Each
source file belongs to exactly one, which is what makes a repository holding an
iOS app and an Android app countable without double counting.

```jsonc
{
  "id": "gradle:android/app",
  "name": "app",
  "relativePath": "android/app",
  "classification": "android_application",
  "ecosystem": "kotlin",                  // null where APEX ships no adapter
  "buildSystems": ["gradle"],
  "languages": ["kotlin"],
  "targetPlatforms": ["android"],
  "sourceCounts": { "production": 1, "test": 1, "unclassified": 0,
                    "byLanguage": { "kotlin": 2 } },
  "evidence": [
    { "basis": "observed", "path": "android/app/build.gradle.kts",
      "detail": "the build script declares the com.android.application plugin" }
  ]
}
```

`evidence[].basis` is `observed` or `inferred`, and the two are never merged. A
plugin declaration read from a build script is observed; a multiplatform module
guessed from source-set directory names is inferred, and says so.

`ecosystem` is `null` for a component APEX can inventory but not verify, such
as a Maven project or a Java-only Gradle module. Detection is not support.

## Privacy in persisted evidence

- Absolute paths inside the project root become `<project>`; paths inside the
  user's home become `<home>`. Set `reporting.portablePaths` to `false` for
  local-only output with real paths.
- Arguments whose flag looks like a credential are replaced with `<redacted>`,
  in both `--flag=value` and `--flag value` form, matching with separators
  stripped so `--api-key`, `--api_key` and `--apikey` are all covered.
- Environment variables are never recorded. APEX does not read secrets to
  determine whether they exist.
- Tool output is rewritten through the same path redaction before diagnostics
  are stored.

Evidence can still contain source file names, line numbers and compiler
messages, which may include identifier names from the project. Review a run
record before attaching it to a public issue.

## Reading evidence as a tool or an agent

```sh
apex verify  --json          # run, and emit the record on stdout
apex report  --format json   # re-render the latest record, running nothing
apex report  --list          # names of stored records
apex report  --run <path>    # a specific record
```

Useful queries:

```sh
# Did anything actually get verified?
apex report --format json | jq '.evidence.checks | map({checkID, outcome})'

# Refuse to trust a suite that executed an unknown or zero number of tests.
apex report --format json | jq '
  .evidence.checks[] | select(.checkID == "swiftpm.test")
  | {outcome, executed: .testCounts.executed}'

# Everything the run says it does not establish.
apex report --format json | jq -r '.evidence.checks[].limitations[]'
```

```sh
# Which component did each check actually cover?
apex report --format json | jq '.evidence.checks | map({checkID, componentID, outcome})'

# Did a Kotlin suite really run, or did Gradle just say BUILD SUCCESSFUL?
apex report --format json | jq '
  .evidence.checks[] | select(.checkID == "kotlin.gradle.test")
  | {outcome, executed: .testCounts.executed, limitations}'
```

Exit codes make this usable without parsing: `0` nothing failed, `1` a failure
or an inconclusive result, `2` bad invocation or no evidence, `3` APEX could not
do the work.

## Comparing two records

```sh
apex diff --baseline .apex/evidence/run-A.json --current .apex/evidence/run-B.json
apex diff --baseline run-A.json --json
```

The comparison is its own schema, version 1, with a `verdict` of `regressed`,
`improved`, `unchanged`, `scope_changed` or `incomparable`, and a `changes`
array keyed by `checkID` and `componentID`. It exits 1 on a regression and 2
when the two records cannot be compared.

A check that passed in the baseline and did not run in the current record is a
**regression**, not an improvement, even though no check failed. The rules are
in [verification-model.md](verification-model.md#comparing-two-runs).
