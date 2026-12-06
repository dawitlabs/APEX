# Spacing, rhythm and touch targets

APEX requires no grid. A four-point system and an eight-point system are both
correct, and so is neither.

## Rhythm

```json
"layout": {
  "rhythms": [
    { "step": { "value": 4, "unit": "pt" }, "tokenPrefix": "space.", "allowedExceptions": ["space.hairline"] }
  ],
  "requiredInsetTokens": ["space.screen-margin", "space.safe-bottom"],
  "touchTargets": [ { "...": "..." } ]
}
```

A spacing token under `tokenPrefix` that is not a whole multiple of `step` is
an **observation**:

```
- observation low [space.optical-nudge]
  is not a whole multiple of the declared 4pt step
  6pt is 1.5 steps
```

Not a defect, and `SpacingRhythm` carries `severityIsObservation` so it stays
that way. A six-point optical nudge in a four-point system is a decision; an
icon that needs one point of correction to look centred needs one point. The
observation is there so the decision is visible and deliberate, not so it can
be eliminated.

`allowedExceptions` removes a token from the check entirely, for a value that
is deliberate and permanent.

## What is a defect here

- A spacing token in a unit the step cannot be compared with: `16dp against a
  8pt step` is reported, because the two are not the same kind of length.
- A token named in `requiredInsetTokens` that does not resolve. That list is
  how a system says "these insets exist and are named", and a dangling name
  means a screen somewhere has no margin token to use.

## Touch targets

```json
{
  "id": "primary-button",
  "componentID": "button.primary",
  "widthToken": "size.control.height",
  "heightToken": "size.control.height",
  "standard": "apple_hig"
}
```

| `standard` | Minimum | Unit it is written in |
| --- | --- | --- |
| `apple_hig` | 44 × 44 | iOS points |
| `material_design` | 48 × 48 | Android dp |
| `wcag22_minimum` | 24 × 24 | CSS pixels (SC 2.5.8, AA) |
| `wcag22_enhanced` | 44 × 44 | CSS pixels (SC 2.5.5, AAA) |
| `project_declared` | whatever the project states | whatever the project states |

The three guidelines disagree, in units that do not convert, which is exactly
why the standard is declared per target rather than assumed. A size declared in
`sp` is reported as not evaluable — `sp` is not a unit any touch-target
standard is written in, and it scales, so there is no fixed figure to compare.
A size whose width and height are in different units is reported rather than
compared.

Below-minimum is a defect. Declared-in-a-foreign-logical-unit is an
observation, because the figure may be right and the comparison is the thing
APEX cannot do:

```
- observation low [row-action]
  the size is declared in android_dp and Apple Human Interface Guidelines,
  44x44 pt minimum hit target is written in ios_points. APEX does not convert
  between platform logical units or to a physical length
```

## What layout checks do not establish

- That a finger can reach the control. A view's gesture region, its insets, and
  anything overlapping it decide the hit area, and none of that is in a token
  file. A 44 pt button under a 48 pt floating bar is unreachable and passes.
- That the layout adapts. APEX reads no breakpoints, no size classes and no
  window metrics; adaptive behaviour is a property of code.
- That the rhythm is the right rhythm. The step is the project's choice and
  APEX has no opinion on it.
- That spacing is applied. A perfectly regular token set says nothing about
  the view that lays things out.
