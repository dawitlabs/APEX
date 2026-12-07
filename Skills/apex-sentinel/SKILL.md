---
name: apex-sentinel
description: Run and interpret the APEX Sentinel rule engine over a Swift or Kotlin project — architecture layering, forbidden imports, supply chain, insecure configuration, design, interaction and platform rules — and tell the difference between a clean project and an engine that established nothing. Use when asked to audit, review or lint a codebase for architectural or security problems; when asked why a CI gate is green or red; when a layering or dependency rule needs enforcing; when a finding needs accepting as a known issue with a baseline or suppression; or when somebody asks whether "no findings" means the project is fine.
---

# APEX Sentinel

Fifteen-plus rules with stated limitations, not fifty heuristics. The engine
evaluates policy over a read-only inventory and cannot run a process: a rule's
context carries no process runner at all.

## The one thing to get right

**Absence of a finding is not a pass.** Eight outcomes exist so that it cannot
be rounded up:

| Outcome | What it establishes |
| --- | --- |
| `passed` | The rule looked and the defect is absent |
| `findings` | The rule looked and found it |
| `not_applicable` | The rule does not apply to this project |
| `skipped` | The project's policy never enabled the rule — **it established nothing** |
| `unsupported` | Impossible on this host |
| `not_executed` | It did not run |
| `inconclusive` | A file in scope could not be read, so absence is not established |
| `infrastructure_error` | The engine itself failed |

Only `passed` establishes an absence. In an audit of someone else's project,
`skipped` usually means the rule was never enabled, so quote the outcome rather
than paraphrasing it.

```sh
apex audit <path>                 # the gate
apex audit <path> --verbose       # every rule, including the ones that established nothing
apex audit <path> --format json   # for processing
apex rules list                   # what this build ships
apex rules explain <rule-id>      # what one rule reads, establishes and cannot establish
```

## Reading a finding

Every finding carries an evidence quality, and it bounds what you may say:

- A rule reporting a **confirmed** defect is a defect.
- A rule reporting a **potential risk** needs a human to decide. Do not report
  one as a bug, and do not "fix" it by silencing the rule.

Each rule also carries its own limitations. A lexical rule has no type
information: it reads text, not a compiled program
(`Documentation/decisions/0013-lexical-source-analysis-boundary.md`). Deferred
for that reason: force unwrapping, concurrency escape hatches, sensitive
logging.

## The gate

`failOn` in `.apex/config.json` decides which severity fails the build. A gate
also fails when a **mandatory** rule did not complete, which is the mechanism
that stops an unrun rule reading as a pass.

```sh
apex audit <path> --fail-on high      # raise or lower the gate for one lane
```

## Accepting what you are not fixing today

Two mechanisms, and they are not interchangeable.

**A baseline** records the findings that exist now, so new ones stand out:

```sh
apex baseline create <path> --note "accepted at the Round 08 cut"
apex baseline inspect <path>
apex audit <path> --no-baseline        # see everything again
```

A baseline entry is keyed by rule id and fingerprint. Renaming a file moves the
fingerprint and the finding reappears — the safe direction.

**A suppression** in the policy silences one finding with a reason, an owner
and an expiry. An expired suppression stops suppressing. Never add one without
a reason a reader can act on.

Never weaken a rule to make a gate green. If a rule is wrong, fix the rule and
say so.

## Architecture rules

`arch.forbidden-import` and `arch.layer-cycle` enforce a layer graph the
project declares. In APEX's own repository the graph is generated from the
package manifest rather than hand-written
(`scripts/generate-architecture-policy.sh`), which is the pattern to copy: a
hand-maintained list of forbidden edges drifts from the build.

## Adding a rule

Read `Documentation/decisions/0012-sentinel-rule-engine.md` and
`0013-lexical-source-analysis-boundary.md` first. A rule's worth is its
evidence, not its existence. Do not add one that reports a risk the reader
cannot act on, and do not walk the filesystem inside a rule: discovery runs
once, and a second walk is how a file gets counted twice.

An ecosystem-specific rule belongs in `ApexSwift` or `ApexKotlin`, never in the
engine.

## Proving the gate works

A gate that has never failed is not a gate. `scripts/mutation-tests.sh` breaks
each guard and fails if the suite does not go red. Copy that approach for any
new rule: make it fail once on purpose before trusting it.

## References

- `Documentation/decisions/0012-sentinel-rule-engine.md`
- `Documentation/decisions/0013-lexical-source-analysis-boundary.md`
- `apex rules explain <id>` — the authoritative description of any rule
