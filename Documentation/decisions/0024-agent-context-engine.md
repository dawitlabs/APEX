# 0024 — The engineering context document: measured bytes, stated omissions

- Status: Accepted
- Date: 2026-12-07

## Context

A coding agent working on a project needs to know what the project is and what
is currently true about it. The naive way to supply that is to let the agent
read the repository, which costs a great deal of context and yields source
code rather than evidence. The second naive way is for APEX to dump everything
it knows, which is worse: the audit report for this repository alone runs to
tens of thousands of characters.

Two failure modes matter more than size.

**Stale evidence read as current.** A stored verification run sits at
`.apex/evidence/`. Its file is there whatever the working tree now contains. An
engine that reported "tests passed" because a run record exists would be
telling an agent something false about the code in front of it, and the agent
would act on it.

**A silent omission.** A document trimmed to fit a budget, with no record of
what was cut, is indistinguishable from a clean project. Dropping a critical
finding to save bytes is the worst thing this module could do.

## Decision

**Freshness is decided by revision, never by path.** Each evidence reference
carries the revision it was recorded at, compared against the working tree's.
Four values, each with its own sentence: `current`, `stale_revision`
("recorded at a different revision; re-run it before relying on it"),
`revision_unknown` and `absent`. Only `current` reports itself as current.
Generating a context runs no build and no test, so stale evidence stays stale
and the document says so in its limitations.

Audit results are computed against the stored verification bundle only when
that bundle is current. A rule that would have consumed stale evidence reports
the outcome it reports when evidence is missing, which is not a pass.

**Size is measured, in bytes and characters, by encoding the document.** The
measurement is written into the document, which changes the document, so the
loop iterates until the stored count equals the encoded length. **No token
count is reported**: APEX ships no tokenizer, and a figure derived from
bytes ÷ 4 is a guess a reader would act on. If a tokenizer is ever genuinely
available, that is a new field and a new sentence, not an estimate.

**Trimming has a fixed order and records every cut.** Components, then
manifests, then incomplete rules, then checks, then findings — each producing a
`ContextOmission` naming the section, how many were dropped, why, and the
command that retrieves them. **A critical or high finding is never dropped.**
When those alone exceed the budget the document goes over budget and records
that it did, because an over-budget document is a cost and a hidden critical
finding is a defect.

A focus (`inventory`, `verification`, `findings`, `performance`, `release`)
empties the sections it excludes and records each as an omission, but keeps the
finding counts by severity. A focused document that hid the existence of
findings would be the omission this type exists to prevent.

## Consequences

**What this buys.** A document in the low tens of kilobytes that an agent can
read in one tool call, every number in it either measured or quoted from an
engine, every absence explained, and a command for anything missing.

**What it costs.** Freshness depends on a revision being recorded with the
evidence and on the working tree's revision being readable. When either is
unknown the answer is `revision_unknown`, which is less useful than a boolean
and more honest than one.

**What it does not establish.** Nothing about billing. The brief for this
round asked for no claim of reduced agent cost without comparative evidence,
and there is none: no measurement of an agent session with and without APEX
exists, so no such claim appears anywhere.

## Alternatives considered

**A persistent index or daemon.** Rejected; see
[ADR 0025](0025-engineering-checkpoints.md) for the same decision on
checkpoints. A full scan of this repository takes well under a second, and a
daemon is a cache invalidation problem plus a process to supervise.

**Freshness by file modification time.** Rejected: a checkout, a rebase or a
`touch` changes it, and a revision answers the question that is actually being
asked.

**Dropping low-severity findings silently to keep the document small.**
Rejected: an omission nobody can see is a false clean bill of health.
