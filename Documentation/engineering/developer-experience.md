# Adoption, cost and maintainability

Measured on 2026-12-07, on Linux, inside the pinned `swift:6.1` container, on
`Fixtures/ReferenceApplication` — 9 production and 1 test source, 48 design
tokens, 5 capability declarations, 4 scenario runs. A measurement on a project
this size says nothing about a project a hundred times larger.

## 1. Adopting the agent integration

Run against an isolated home and a copy of the fixture, not against this
repository's own configuration, which was left untouched throughout.

| Step | Command | Result |
| --- | --- | --- |
| See what the host can do | `apex doctor .` | 12 capabilities, exit 0 |
| See what the agent layer needs | `apex agent doctor .` | 4 findings, exit 3 |
| See the plan | `apex agent install . --claude --codex --dry-run` | 22 files, nothing written, exit 0 |
| Install | the same without `--dry-run` | 22 files written, exit 0 |
| Check | `apex agent status .` | 22 files, all `installed`, exit 0 |
| Confirm it connects | `claude mcp list` / `codex mcp list --json` | the client's own answer, not APEX's |
| Remove | `apex agent uninstall . --claude --codex` | 21 removed, 1 block taken out, exit 0 |

**Two commands get a developer from nothing to installed**, and a third
confirms it from the client's side. That is the whole onboarding, and it needs
no account, no key, no network and no configuration file written by hand.

### The friction that is real, and what was done about it

**1. The agent layer needs the `Skills/` directory, so a bare binary cannot
install anything.** `apex agent install`, `uninstall`, `status` and the skills
half of `doctor` all read `Skills/` from beside the project or beside the
binary, and nothing is embedded in the executable — deliberately, because a
compiled-in copy is a second canonical source that drifts from the first. From
a checkout this is invisible. From a single downloaded binary every one of those
four commands fails.

This is not fixed in code. Embedding the skills reverses a design decision and
needs an ADR. What it is instead is a **distribution requirement**: a release
archive must carry `Skills/` beside the binary, and
[apex-cli-policy.md](../certification/apex-cli-policy.md) now states it as one.
The alternative — `--skills /path/to/Skills` on every invocation — works today
and is what this measurement used.

**2. `apex agent status` refuses rather than degrading.** With no `Skills/`
resolvable it exits with `no Skills directory found beside the project or the
binary; pass --skills <directory>` instead of reporting what is installed.
`apex agent doctor` handles the same condition as a finding (`skills missing`)
and keeps going, which is the better behaviour of the two. Left as it is:
answering "what is installed here?" without the skills list means scanning the
client directories, which is a second enumeration of the same thing, and the
situation only arises in the distribution case above.

**3. Uninstall leaves an empty `.codex/config.toml` behind** when APEX created
the file and its own block was the only content. Cosmetic; recorded, not fixed.

**4. Two file-path rules in one CLI.** `apex experience validate --file` and
`--output` resolve against the working directory; `apex certify gate
--audit-report` resolved against the **project root**. Both were hit for real
in this round, from a working directory that was not the project. **Fixed**:
every report path now resolves against the working directory, the same as
`--output` writes it, and the diagnostic names the resolved absolute path
rather than the string the caller typed. Every documented example runs the
commands from the project root, where the two rules coincided, so nothing in
`Documentation/` or `Examples/` changes behaviour.

**5. A malformed document printed Swift's own `DecodingError` dump.** Six of
eight document loaders printed
`typeMismatch(Swift.Dictionary<Swift.String, Any>, Swift.DecodingError.Context(codingPath: [CodingKeys(stringValue: "components" …`
with no file path and no searchable field name. **Fixed**: one describer in
`ApexCore`, used by all eight, and an array index now renders as a subscript:

```
error: invalid configuration: .apex/design.json is malformed:
  components[1].states[0] is not a Dictionary<String, Any>
error: invalid configuration: .apex/config.json is malformed:
  project.name is not a String
```

Two tests pin the rendering.

## 2. What the commands cost

Timed inside one container, five runs each, so the container start is paid once
rather than per command. The figures are milliseconds of wall clock for the
whole process, including reading the project from disk.

| Command | Runs | Range |
| --- | --- | --- |
| `apex --version` (process floor) | 5 | 14–23 ms |
| `apex inspect` | 5 | 31–46 ms |
| `apex design audit` | 5 | 30–63 ms |
| `apex experience validate` | 5 | 30–38 ms |
| `apex ecosystem validate` | 5 | 41–103 ms |
| `apex certify gate` | 5 | 55–85 ms |
| `apex audit` (18 rules) | 5 | 105–193 ms |
| `apex context` | 5 | 108–163 ms |

**Invoked from the host instead, every one of these takes 0.60–0.82 s**, because
`docker run` dominates: `apex --version` measured 0.60–0.82 s and `apex audit`
measured 0.73–0.97 s, which are the same number. On this host the container is
the cost, and no difference between two commands in that range means anything.
Nothing here is a benchmark comparison, and no difference between two medians in
this table is offered as evidence of anything causing anything.

## 3. What the context document costs

`apex context` on the reference application, three runs, byte-identical each
time:

| Field | Value |
| --- | --- |
| `byteCount` | 7700 |
| `characterCount` | 7700 |
| `byteBudget` | 16000 (the default) |
| `omissions` | `[]` |
| `verificationFreshness` | `absent` |

Half the default budget, nothing dropped, and the freshness field correctly
says no verification run is stored.

**There is no token count anywhere, and no claim about token savings.** APEX
ships no tokenizer; a figure it guessed would be one a reader acts on. Claiming
a saving would need two measured sessions against the same task, one with the
tools and one without, and no such session has been run. The byte count is
measured and is the only number offered.

## 4. What the evidence was worth

On the reference application, across eleven commands:

| | Count |
| --- | --- |
| Findings reported | 4 audit, 3 design defects, 2 interaction violations, 1 capability failure, 3 budget failures, 4 release blockers |
| Confirmed defects among them | all of them, by construction: the fixture declares eight and each is found by the command that should find it |
| Observations that are not defects | 1 design observation, correctly not failing any command |
| Findings a reader could not act on | 0 |
| Rules that established nothing | 5, each naming its blocker: `apple.sdk` unsupported, 4 Kotlin checks skipped, `design.evidence.visual` not applicable, `intelligence.model-metadata-invalid` skipped |

The honest number from this round is a different one: **using APEX end to end on
a project it had never seen found five defects in APEX itself**, four of them
correctness defects in paths that had unit tests and had never been run through
the CLI. That is the measurement that mattered, and it is an argument for
`scripts/generate-examples.sh` over more unit tests.

## 5. Maintainability review

| Area | Finding | Action |
| --- | --- | --- |
| Command discoverability | 20 top-level commands, each with `--help` and a WHAT IT IS section. `apex --help` lists them grouped | No change |
| Overlapping functionality | `apex audit` evaluates the declared traces as policy while `apex experience validate --file` reports on one. The help text of each names the other | No change |
| Repeated documentation | Every limitation appears in the module's `limitations.md`, its ADR, and its skill. That is three readerships, not three copies to drift: the ADR records the decision, the limitations document is the reference, the skill is what an agent loads | No change |
| Redundant evidence types | Seven check outcomes, eight rule outcomes, seven certification outcomes, five interaction outcomes, ten capability levels. None collapses: each distinguishes a different reason for not being a pass | No change |
| Unnecessary configuration | `.apex/config.json` declares 15 layers and 143 forbidden edges, generated from the manifest by `scripts/generate-architecture-policy.sh` rather than hand-written | No change |
| Unused abstractions | `TraceDecodingDescription` was one describer used by two of eight loaders | Moved to `ApexCore`, now used by all eight |
| Slow workflows | The container start dominates every invocation from the host | Documented in section 2; not fixable from inside APEX |
| Error-message consistency | Six loaders dumped a raw `DecodingError`; two report paths resolved against a different root from every other path argument | Both fixed |
| Agent context usability | 7700 bytes, no omissions, freshness stated | No change |

No architecture was rewritten, no module was added, and no engine was
introduced. The only new public type is one error describer in `ApexCore`, and
the only new field is `traceDerivedBenchmark` on a performance budget.
