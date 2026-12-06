# 0017 — One module for design evidence, and why APEX judges no aesthetics

- Status: Accepted
- Date: 2026-12-06

## Context

Design engineering spans a long list of concerns: a token system and its
resolution, typography, colour and contrast, spacing and layout rhythm, touch
targets, iconography, materials, component state coverage, navigation flows,
motion, accessibility, native code generation, visual regression evidence, and
the human review that none of those replaces. A tool asked to help with that
has three obvious shapes, and all three are wrong.

The first is a score. Take the tokens, the contrast ratios, the spacing
deviations and the state coverage, weight them, print a number out of a
hundred. It is the most requested feature in this area and the least defensible
one: the weights are invented, the number moves when the weights move, and a
team optimising it is optimising the weights rather than the product. APEX
already refuses an overall verification score
([ADR 0007](0007-no-overall-score.md)), and a design score is the same mistake
with better marketing.

The second is a UI runtime. Link a component library in, render the project's
screens, measure them. That makes APEX a dependency of the thing it verifies,
which [ADR 0005](0005-ai-independence.md) and the no-dependency position rule
out, and it would mean shipping opinions about how a button is built to every
adopter.

The third is a module per concern: `ApexTokens`, `ApexTypography`,
`ApexColor`, `ApexLayout`, `ApexIcons`, `ApexMotion`, `ApexFlow`. Seven
modules, seven sets of layer edges, and seven places for the same resolved
token to be re-resolved slightly differently. The concerns are not
independent: every one of them is a statement about the same token graph, and a
colour pair, a type ramp and a touch target are three questions asked of one
resolution.

There is also the judgement problem. A design system can be internally perfect
and the product still hard to use. Composition, hierarchy, density,
iconographic consistency and perceived responsiveness are judgements that no
file can settle, and a tool that reports "PASSED" over all of them teaches its
users that passing is the same as good.

## Decision

**One module, `ApexDesign`, and it judges no aesthetics.**

The module reads what a project declares — DTCG token documents and an
`.apex/design.json` — resolves the token graph deterministically, and checks
the declarations against each other. Its dependencies are `ApexCore`,
`ApexDiscovery`, `ApexSentinel` and `ApexExperience`, and, as with
`ApexSentinel` and `ApexExperience`, neither `ApexVerification` nor
`ApexBenchmark`. A design system is therefore parsed, resolved, validated,
checked and reported by code that cannot spawn a process or reach a network.
That is the twelfth layer in `.apex/config.json`, enforced by
`arch.forbidden-import` over 89 forbidden edges which
`scripts/generate-architecture-policy.sh` derives from the manifest.

`ApexExperience` is a dependency rather than a sibling for one reason:
`ContrastCalculator` and `AccessibilityEvaluator` already live there, with
WCAG's relative-luminance formula, its thresholds and its stated limitations.
The design checks build `AccessibilityPolicy` values and call that evaluator.
There is one contrast implementation in APEX and one touch-target evaluator,
and the design module is a caller of both. A second copy would be a second set
of rounding decisions and a second place for a threshold to be wrong.

Seven things follow, and each is in the code rather than in this file alone:

1. **No score, no grade, no percentage.** `apex design audit` reports an
   outcome per check and a count of defects and observations. There is no total
   and nothing to optimise.
2. **A defect is not an observation.** A declared colour pair below its
   declared standard is a defect and fails the command. A spacing token off a
   declared grid is an observation: a six-point optical nudge in an eight-point
   system is a decision, not an error, and `SpacingRhythm` carries
   `severityIsObservation` to say so permanently.
3. **Nothing universal ships.** No haptic strength score, no spring constants,
   no minimum touch target of APEX's own, no type scale, no animation duration,
   no rule that a frame over 16.67 ms was dropped. Apple says 44 pt, Material
   says 48 dp, WCAG 2.2 says 24 CSS px, and the three do not convert. A project
   declares which standard it is held to, per target.
4. **A missing token never becomes a default.** No black, no white, no zero.
   An unresolved reference, a cycle, a type mismatch and an unknown unit all
   produce a diagnostic and no value, and the outcome is `partial` or `failed`
   rather than `complete`.
5. **Units do not convert.** `pt`, `dp`, `sp`, `px` and `rem` are comparable
   only with themselves, through `DimensionUnit.isComparable(with:)`, and every
   check that compares two dimensions goes through it.
6. **Every contract is opt-in.** A project that declares no colour pair gets
   `not_applicable` for the contrast check, not a pass: APEX pairs no colours
   by itself, because which text appears on which surface is a fact about the
   product. Twelve checks exist, and of the eight outcomes one of them can
   report, only `passed` establishes that the defect is absent.
7. **The human review is part of the product, not an afterthought.**
   `DesignReview` is a structured record of a person's judgement across
   thirteen dimensions, with a verdict per dimension and no number anywhere. An
   unassessed dimension is listed as unassessed rather than counted as
   approved, and `apex design compare --review` reports what changed, not how
   much better it got.

## Consequences

APEX can tell a team that their `semantic.color.border.subtle` is 2.63:1 on
white against a declared 3:1 requirement, that their button requires a pressed
state and declares none, that a destination in their checkout flow cannot be
reached, and that a spacing token is in dp while the grid is in pt. It can
generate Swift that compiles and Kotlin that has never been compiled on this
host, and it says which is which in the file's own header.

It cannot tell them whether the product looks good. Nothing here is a substitute
for [visual-review.md](../design/visual-review.md), and the audit's own output
says so every time it runs.

The cost of one module is that `ApexDesign` is the largest in the build. The
cost of refusing a score is that the output is a list rather than a dashboard
number, and some readers will want the number anyway. Both are accepted.

## Alternatives rejected

- **A beauty or quality score.** Rejected above, and for the same reason as
  [ADR 0007](0007-no-overall-score.md).
- **A rendering or screenshot engine.** APEX has no display, no simulator and
  no dependencies; see [ADR 0018](0018-visual-comparison-boundary.md).
- **Shipping a reference design system.** Attractive, and it would make the
  fixtures shorter. It would also make every adopter's product look like
  APEX's example, and the one in `Fixtures/DesignSystemProject` is deliberately
  an invented product rather than a recommendation.
- **A token migration or rewriting command.** APEX reads a project's token
  files and writes only where an export was explicitly asked for, into a
  directory the invocation names. Rewriting somebody's design system from a
  heuristic is not a thing a verification tool should do.
