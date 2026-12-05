# Evidence schema

APEX persists what it did so a report can be rendered without re-running
anything. This is the contract other tools and agents read.

## Files

```
.apex/
├── config.json                         configuration, schema version 1
├── evidence/
│   ├── run-<UTC timestamp>-<id>.json   one run record per verify
│   └── logs/<id>/*.log                 retained stdout/stderr captures
└── scratch/                            build scratch; safe to delete
```

Run file names sort chronologically, so "latest" needs no index.
`.apex/evidence/` and `.apex/scratch/` belong in `.gitignore`;
`.apex/config.json` is meant to be committed.

## Versioning

Three schemas carry independent versions:

| Schema | Field | Current |
| --- | --- | --- |
| Configuration | `schemaVersion` | 1 |
| Run record | `schemaVersion` | 1 |
| Project inventory | `schemaVersion` | 1 |

Every reader checks the version before decoding anything else and fails with the
version named, rather than producing a confusing decoding error. A file from a
future version is refused, never partially read.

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
  "schemaVersion": 1,
  "evidence": {
    "schemaVersion": 1,
    "apexVersion": "0.1.0",
    "runID": "4F34C77C-...",
    "generatedAt": "2026-12-05T08:42:33Z",
    "projectName": "APEX",
    "projectRoot": "<project>",       // placeholder, not an absolute path
    "hostPlatform": "Linux",
    "hostArchitecture": "x86_64",
    "checks": [ /* CheckEvidence */ ],
    "inventory": { /* counts */ },
    "capabilities": [ /* id, state, detail */ ]
  },
  "inventory":   { /* full ProjectInventory, optional */ },
  "environment": { /* full EnvironmentReport, optional */ }
}
```

## CheckEvidence

| Field | Meaning |
| --- | --- |
| `checkID` | Stable identifier, such as `swiftpm.test` |
| `checkVersion` | Raised when the check's meaning changes |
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

Exit codes make this usable without parsing: `0` nothing failed, `1` a failure
or an inconclusive result, `2` bad invocation or no evidence, `3` APEX could not
do the work.
