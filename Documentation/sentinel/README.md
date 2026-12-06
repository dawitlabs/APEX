# APEX Sentinel

A second engine beside verification. Verification runs a project's own tools
and reports what they did. Sentinel reads a project's files and reports what
its policy forbids. Neither one guesses.

```sh
apex audit                      # evaluate the policy, report findings
apex rules list                 # every rule this binary ships
apex rules explain <rule id>    # what it reads, what it cannot see, how to fix it
apex baseline create            # accept today's findings
apex baseline inspect           # read what was accepted
```

The rule catalogue is generated from the binary: see
[Examples/rules.txt](../../Examples/rules.txt), which
`scripts/generate-examples.sh` captures and `--check` proves is current. There
is no hand-maintained list of rules in this repository, because a hand-written
one drifts.

## What Sentinel is

Twenty-seven rules over seven categories, chosen for evidence quality rather
than count. The brief asked for roughly 8 to 12; thirteen survived it, two
candidates were dropped rather than shipped weak (see
[ADR 0013](../decisions/0013-lexical-source-analysis-boundary.md)), Experience
added two rather than a dozen, and Design added twelve — one per design check,
so a design audit and a policy audit cannot disagree.

| Category | Rules |
| --- | --- |
| architecture | boundaries declared in config are not crossed; declared layers are acyclic |
| security | Android cleartext and debuggable, Apple ATS, credentials in URLs |
| supply_chain | wrapper checksum and distribution transport, repository transport, lockfiles |
| configuration | suppressions are current and scoped; required verification has evidence |
| experience | declared interaction invariants are not violated; interaction evidence can support a verdict |
| design | the twelve design checks: token resolution, brand tokens, contrast, typography, platform units, spacing rhythm, touch targets, icons, component states, flow graphs, motion and screenshot evidence |

Both Experience rules require configuration, so neither fires on a project that
declares no contract, and both report `not_applicable` on APEX's own
repository, which has no interactions. All twelve Design rules behave the same
way and report `not_applicable` here too: APEX declares no design system. The second one exists because the
dangerous failure is not a violation: it is a green audit that is green because
the evidence never arrived. See
[Documentation/experience/](../experience/README.md).

## What Sentinel is not

- **Not an application-security audit.** It reads configuration and source
  text. It does no taint analysis, no dataflow, no reachability. A clean audit
  says the rules that ran found nothing, and nothing more — read how many
  established nothing before reading it as more than that.
- **Not a CVE audit.** There is no advisory source and no network access, so
  no rule claims a dependency is vulnerable.
- **Not a scanner.** Nothing is sent anywhere, no credential is tested against
  a service, and no deployed system is probed.
- **Not a score.** There is no overall number
  ([ADR 0007](../decisions/0007-no-overall-score.md)). A finding is a finding;
  twelve mediums do not become a high.
- **Not a concurrency analyzer.** Reading source text cannot establish
  data-race freedom. See [ADR 0013](../decisions/0013-lexical-source-analysis-boundary.md)
  for what was deferred and why.

## It runs nothing

Sentinel evaluates rules against an inventory and a bounded file reader. The
`RuleContext` a rule receives has no process runner, no network client and no
execution authorization, so a rule has nothing to call and no APEX machinery to
reach for.

That is an architectural restriction, not a proof. A rule is Swift code in a
target that depends on `ApexCore`, which holds `SystemProcessRunner`, and
Foundation is importable from anywhere: a rule that *wanted* to spawn a process
could write the code. What stops it is `ApexSentinel` not depending on
`ApexVerification`, plus a test asserting that no file under
`Sources/ApexSentinel` names `SystemProcessRunner`, `ProcessInvocation` or
`Foundation.Process`, so adding one is a failing test rather than something a
reviewer has to notice. [ADR 0012](../decisions/0012-sentinel-rule-engine.md)
records this as weaker than a compiler-enforced boundary, which is what it is.

The honest caveat, recorded in [ADR 0012](../decisions/0012-sentinel-rule-engine.md):
`SystemProcessRunner` lives in `ApexCore`, which every target depends on, so
the module graph alone does not forbid a future rule from reaching it. The
context and the test are the enforcement.

## Reading a finding

Every finding carries two independent things, and conflating them is the
mistake the design is built to prevent.

**Severity** is how much it would matter: `critical`, `high`, `medium`, `low`,
`informational`.

**Evidence quality** is how it was established:

| Quality | Means |
| --- | --- |
| `structured` | read with a real parser from XML, a property list or a properties file |
| `lexical` | found in a file's code, with comments, strings and raw strings accounted for |
| `derived` | computed from several structured inputs, such as a layer graph |
| `declared` | stated by the project's own configuration |

Nothing is ever `proven`: that word is reserved for what a compiler or a test
run establishes, which is verification's job and not Sentinel's.

There are no confidence scores. A number between 0 and 1 invented by the tool
would be a claim about probability that nothing in APEX can support. Instead
every rule states, in `apex rules explain`, exactly what a finding does **not**
establish, and those limitations travel with the finding into JSON, Markdown
and SARIF.

## The eight outcomes

A rule's evaluation has one of eight outcomes, and only one of them says a
defect is absent.

| Outcome | Establishes absence | Means |
| --- | --- | --- |
| `passed` | **yes** | the rule ran over real input and found nothing |
| `findings` | no | it found something |
| `not_applicable` | no | nothing it inspects exists in this project |
| `unsupported` | no | this build cannot evaluate it |
| `skipped` | no | configuration did not enable it |
| `not_executed` | no | it was selected but did not run |
| `inconclusive` | no | its input existed and could not be read or parsed |
| `infrastructure_error` | no | APEX itself failed |

`apex audit` prints the incomplete ones under their own heading. A rule listed
in `sentinel.mandatoryRules` must reach `passed` or `findings`; every other
outcome fails the gate, `not_applicable` included, because declaring a rule
mandatory asserts that the rule applies to this project. That is the mechanism
that stops a silently disabled analysis, or one whose input disappeared, from
looking like a clean project.

## The exit contract

Unchanged from the rest of APEX:

| Code | Meaning |
| --- | --- |
| 0 | the audit completed and nothing it gates on failed |
| 1 | a new finding at or above the threshold, or an incomplete mandatory rule |
| 2 | the invocation or the policy was wrong |
| 3 | APEX could not do the work |

An audit that could not complete its mandatory analysis is never 0.

## Determinism

Two audits of an unchanged tree produce the same findings, in the same order,
with the same fingerprints. Rules are evaluated in sorted id order, components
in sorted id order, and findings are ordered by severity, then rule id, then
path, then line, then column, then fingerprint. The engine is sequential: the
ordering requirement makes concurrency worth nothing here.

Reads are bounded. One file is read once however many rules want it; a file
over 1 MiB is refused rather than truncated; the total read budget is 128 MiB,
and exhausting it is reported rather than treated as a clean result. Absolute
paths, `..` traversal and symlinks leaving the project root are refused.

## Guides

- [Adoption: baselines, suppressions and CI](adoption.md)
- [Threat model](threat-model.md)
- [ADR 0012: a rule engine beside verification](../decisions/0012-sentinel-rule-engine.md)
- [ADR 0013: the boundary of lexical source analysis](../decisions/0013-lexical-source-analysis-boundary.md)
- [ADR 0016: one module for interaction and media evidence](../decisions/0016-interaction-evidence-module.md)
