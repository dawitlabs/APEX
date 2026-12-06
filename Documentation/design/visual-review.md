# The visual review

Every automated check in `apex design audit` is arithmetic over declarations. A
design system can satisfy all of them and the product still be hard to use.
This page is the other half, and it is a human workflow with a structured
record — not a score.

## Why there is no number

A score over design would need weights, and the weights would be invented.
Teams then optimise the weights. APEX refuses an overall verification score
([ADR 0007](../decisions/0007-no-overall-score.md)) and refuses a design score
for the same reason ([ADR 0017](../decisions/0017-design-module-architecture.md)).

A review record therefore carries a **verdict per dimension** and nothing
aggregate. There is no total, no percentage, no weighting and no grade
anywhere in the schema, and a test asserts that none of those words appears in
an encoded review.

## The thirteen dimensions

Each is a question, not a metric:

| Dimension | The question |
| --- | --- |
| `composition` | Does the screen have one clear subject, and does everything else defer to it? |
| `typography` | Is the hierarchy legible at a glance, and does the type hold at the largest accessibility size? |
| `visual_hierarchy` | Can a first-time user say what to do next without reading everything? |
| `brand_identity` | Would this be recognisable as this product with the logo removed? |
| `spacing` | Is the rhythm deliberate, and do related things group without a border to say so? |
| `density` | Is there the right amount on screen for the task, rather than the most that fits? |
| `iconography` | Do the icons look drawn by one hand at the sizes they are used at? |
| `color_harmony` | Does the palette hold together, and does colour carry meaning consistently? |
| `clarity` | Is anything ambiguous, and is any copy doing work a layout should do? |
| `navigation` | Does the user always know where they are and how to get back? |
| `motion` | Does the motion explain a change, or decorate one? |
| `perceived_responsiveness` | Does every action acknowledge itself immediately, whatever the work behind it takes? |
| `accessibility` | Does it work at the largest text size, with a screen reader, without colour, and by keyboard? |

`apex design --help` lists them, and `ReviewDimension.prompt` is where the
questions live in the code.

## A record

```json
{
  "schemaVersion": 1,
  "id": "2026-12-06-checkout",
  "subject": "Checkout, build 9f2c1ab",
  "reviewer": "name or role of the person who looked",
  "reviewedAt": "2026-12-06",
  "revision": "9f2c1ab",
  "evidenceRecords": ["evidence/checkout-candidate.json"],
  "decision": "changes_required",
  "summary": "Hierarchy and motion are right. The failure state is unfinished.",
  "observations": [
    {
      "dimension": "visual_hierarchy",
      "verdict": "approved",
      "observation": "The pay button is the only filled control on the review screen.",
      "evidence": ["evidence/checkout-candidate.json#review-light"],
      "rationale": null,
      "recommendation": null
    },
    {
      "dimension": "clarity",
      "verdict": "changes_required",
      "observation": "The payment-failed screen says 'Something went wrong' and offers one button labelled 'OK'.",
      "rationale": "A user cannot tell whether they were charged.",
      "recommendation": "Name the failure, say whether the card was charged, and offer retry."
    }
  ]
}
```

Four verdicts: `approved`, `approved_with_changes`, `changes_required`,
`not_assessed`.

## Rules the schema enforces

- **A review must name its reviewer.** An unsigned judgement is not evidence.
- **A verdict needs the observation behind it.** An empty `observation` is
  refused: "looks fine" is not a review.
- **One observation per dimension.** Two verdicts on one dimension is refused.
- **An unassessed dimension is listed as unassessed**, never counted as
  approved. A review that skipped accessibility has not approved it, and
  `not_assessed` does not count as assessed either.

## Running one

1. Capture the screens, with your own instrumentation, into a screenshot
   record ([visual-regression.md](visual-regression.md)). Include dark mode,
   the largest text size, a long locale and a right-to-left locale if you ship
   one.
2. Run `apex design audit` first, and fix the defects. A reviewer should not be
   spending attention on a 2.6:1 border.
3. Go through the thirteen questions against the real screens, on a device for
   the last three. Write what you saw, not what you want changed — the
   recommendation is a separate field for a reason.
4. Record the review and commit it next to the evidence.
5. `apex design compare . --review <after> --compare-with <before>` reports
   which dimensions changed verdict, which are new, which were dropped, and
   whether the overall decision moved. It reports no improvement, because a
   verdict moving to `approved` records that the reviewer is satisfied and not
   that users find the result better.

## What a review is not

- A measurement. Two reviews are two judgements, and the comparison says so.
- Usability testing. Nothing here involves a user. A reviewer's opinion about
  clarity is a reviewer's opinion.
- A gate. `apex design compare --review` reports; it does not fail a build on a
  human verdict.
