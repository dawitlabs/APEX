# 0007 — No overall engineering score

- Status: Accepted
- Date: 2026-12-05

## Context

Engineering tools commonly produce a single number: a health score, a grade, a
percentage of passing checks. It is the most requested feature of this kind of
tool, because it is easy to put on a dashboard.

It is also how misleading verification happens. A score is an average, and an
average lets a serious failure be offset by trivial passes. Worse, most such
scores count a skipped or unrun check as neutral or absent, so a project whose
test check silently stopped running scores *better* than one whose tests run and
fail.

## Decision

APEX produces no score, grade, percentage or index.

A run's overall status is the worst outcome recorded:

- any `failed` or `infrastructure_error` → `failed`
- otherwise any `inconclusive` → `inconclusive`
- otherwise any `passed` → `passed`
- otherwise → `not_executed`

`apex verify` and `apex report` exit 1 for `failed` and for `inconclusive`. A
run where nothing executed is `not_executed`, never `passed`.

Reports state the per-check outcomes, the counts behind them, and what each
check does not establish. The Markdown report carries an explicit "What this
report does not claim" section.

## Consequences

Good:

- A compilation failure or a dead test suite cannot be averaged away.
- An inconclusive result is visible and blocking, rather than rounding to
  "mostly fine".
- The question a reader must answer stays in front of them: which checks ran,
  and what did each establish?

Costs:

- No single number for a dashboard or a README badge. Teams that want one will
  have to compute it themselves, and will own the distortion.
- Comparing two projects takes reading two reports.

Enforced by `EvidenceBundle.overallStatus` and by tests asserting that one
failure dominates any number of passes, that `inconclusive` cannot be
outweighed, and that a run of only skipped checks is `not_executed`.
