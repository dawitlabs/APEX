# Sentinel threat model

What APEX itself does with a project's files, what it refuses to do, and where
the enforcement actually lives. Written for someone deciding whether to run
this on a repository they care about.

## What APEX is given

A path. From it, Sentinel reads files inside that path. That is the whole
input.

## What it does not do

| Not done | How that is enforced |
| --- | --- |
| Execute project code | A rule receives a `RuleContext` with no process runner and no execution authorization, so it has nothing to call. This is an architectural restriction, not an impossibility: Foundation is importable and `ApexCore` holds the runner, so the enforcement is `ApexSentinel` not depending on `ApexVerification` plus a test asserting no Sentinel source names a process type ([ADR 0012](../decisions/0012-sentinel-rule-engine.md)). |
| Open a network connection | No rule has a client, and the toolchain container runs with `--network=none`. There is no telemetry, no update check and no advisory lookup. |
| Install anything | Nothing is fetched, so nothing is installed. |
| Modify the project | Rules read. The only writes are the files you ask for: `--output`, `.apex/sentinel-baseline.json` from `baseline create`, and evidence from `verify`. |
| Read outside the project | `ProjectFileReader` refuses absolute paths, refuses `..`, and refuses any path whose resolved location leaves the root — including through a symlink. |
| Read without bound | 1 MiB a file, 128 MiB total, 2,048 cached files. A refused read is reported; it never reads as a clean file. |
| Test a credential | No rule contacts any service. A credential found in a URL is reported by location, never used. |
| Probe a deployed system | There is no such rule, and no network access to write one with. |

## Secrets

One rule, `supply.credential-in-url`, exists because a password in a repository
URL is a real and common defect. It is also the rule with the most ways to
become the leak itself, so it is built so that **the matched secret reaches no
output at all**:

- the **message** names the host and says a password is embedded;
- the **evidence** renders `scheme://<redacted>@host:port`;
- the **fingerprint** is computed from the rule id, the component, the path and
  the literal token `password` — never the secret. A fingerprint derived from
  the secret would be an offline-guessable record of it, and the fingerprint is
  written into a committed baseline file;
- nothing about the secret appears in terminal output, JSON, Markdown or SARIF.

Tests assert all of it, including that changing only the password leaves the
fingerprint unchanged, and `scripts/mutation-tests.sh` proves the assertion
fires: it rewrites the evidence to the raw URL and the suite goes red.

Sentinel never needs access to real secrets. It reads the files you already
have in version control.

## Paths

`reporting.portablePaths` is on by default, and every finding's path is
project-relative. A report can be attached to an issue without publishing a
machine layout, and a test asserts the temporary root never appears anywhere in
the JSON. The SARIF output names the root through `originalUriBaseIds` and
emits relative artifact URIs for the same reason.

## Reading hostile input

Every file a rule reads is project-controlled, so each reader is written as if
the input were hostile.

- **XML and property lists** go through APEX's own bounded `XMLReader`, which
  refuses `<!DOCTYPE` outright and knows only the five predefined entities.
  There is no external entity resolution, so no billion-laughs expansion and no
  file disclosure through a DTD.
- **A binary property list is refused**, not guessed at. `inconclusive`, not a
  pass.
- **Source text** is lexed in one pass that tracks comments, strings, raw
  strings and nested block comments. It is not a Swift parser and does not claim
  to be: see [ADR 0013](../decisions/0013-lexical-source-analysis-boundary.md).
- **A malformed or unreadable input is `inconclusive`.** The one outcome a
  hostile input must never produce is `passed`, and the type system is what
  stops it: only `passed` has `establishesAbsence == true`.

## Configuration as an attack surface

A policy is data read from the repository, which means a pull request can
change it. Three deliberate limits:

- **It cannot authorize process execution.** There is no field for a command,
  a hook or a plugin path. Nothing in a policy can make APEX run anything.
- **It is not a language.** No expressions, no scripting, no regular
  expressions supplied by the project. Path matching is prefix matching with a
  single optional trailing `*`, which is not a glob language and cannot
  backtrack.
- **It is validated before use.** Unknown rule ids, unknown setting keys,
  contradictory enable/disable lists, undeclared layers in a forbidden edge and
  reasonless suppressions are all exit 2.

What a policy change *can* do is accept findings. A pull request that adds a
suppression or regenerates the baseline weakens the gate, and no tool can tell
you whether that was justified. Review changes to `.apex/config.json` and
`.apex/sentinel-baseline.json` as you would review changes to CI.

## APEX audited by APEX

`.apex/config.json` in this repository declares APEX's own module graph: eight
layers, and 33 forbidden edges that are the complement of each target's
dependency list in `Package.swift`. `arch.forbidden-import` and
`arch.layer-cycle` are mandatory, so an import of `ApexVerification` from
`ApexSentinel` fails the gate rather than quietly contradicting ADR 0012.

The audit passes at exit 0, and no rule was weakened to make it. Where a rule
does not apply to this repository it reports `not_applicable`, and where it
needs configuration this repository does not provide it reports `skipped`; both
are printed, and neither is counted as assurance.

## Known limitations

- **SARIF is written to the 2.1.0 specification and has not been validated
  against the published schema**, because that needs the schema document and
  APEX makes no network calls. The output says so in its own properties.
- **Twenty-seven rules are twenty-seven rules.** A clean audit is not a secure
  application. There is no dataflow analysis, no reachability, no CVE data.
- **Lexical analysis has a ceiling.** Conditional compilation is not evaluated,
  a dependency introduced by a build file or a transitive re-export is
  invisible, and a Groovy-only string form could in principle hide a URL. Each
  rule states its own version of this, and `apex rules explain` prints it.
- **A source manifest is not a merged manifest.** Android manifest merging,
  build-type overrides and manifest placeholders are not evaluated; a rule
  reading a source manifest says so, and a placeholder value makes it
  inconclusive rather than clean.
- **Kotlin toolchain verification has never run on the development host.** That
  is a verification limitation rather than a Sentinel one, and it is recorded
  in [ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md).
