# Accessibility

Two kinds of requirement, and the difference matters more than anything else on
this page: the ones APEX can compute exactly, and the ones only a person with a
device can answer.

## What is computed

Contrast, from declared colours, using WCAG 2.2's own formulae.

**Relative luminance**, per WCAG 2.2:

```
L = 0.2126 R + 0.7152 G + 0.0722 B
```

where each channel is linearised as `c / 12.92` when `c <= 0.04045`, and
`((c + 0.055) / 1.055) ^ 2.4` otherwise.

**Contrast ratio**:

```
(L_lighter + 0.05) / (L_darker + 0.05)
```

Black on white is exactly 21:1; a colour against itself is exactly 1:1. Both
are asserted against hand-calculated values in the test suite, as is
`L(0.5) = 0.21404114048223255`.

### Alpha

A translucent **foreground** is composited over the background with source-over
before the ratio is taken, and the composited colour is reported alongside it.
50% black on white composites to 0.5 grey, whose ratio against white is
3.976653024912438 — also a hand-calculated assertion in the suite.

A translucent **background is refused.** What is behind it determines the
composited colour, and the declaration does not say what that is. APEX reports
`unsupported_input` with the reason rather than compositing against an assumed
white. A ratio computed against a guess is worse than no ratio, because it
looks like an answer.

A channel outside 0...1 is refused too, not clamped. Clamping would silently
change the colour and report a ratio for a different one.

### The large-text threshold

WCAG's 3:1 allowance applies at 18 CSS points, or 14 CSS points bold. Those are
**CSS** units, and the standard defines them in no others.

A requirement declared in `ios_points` or `android_sp` therefore gets the 4.5:1
threshold regardless of its number, and the evaluation records the limitation
naming the unit. 24 iOS points is not 24 CSS points — the relationship depends
on the device's scale factor and the user's Dynamic Type setting — and APEX
does not convert between them.

### The standards

| Standard | Requirement |
| --- | --- |
| `wcag22_aa` | SC 1.4.3, 4.5:1 normal text, 3:1 large |
| `wcag22_aaa` | SC 1.4.6, 7:1 normal text, 4.5:1 large |
| `non_text` | SC 1.4.11, 3:1 for borders, icons and state indicators |
| `project_declared` | your own figure, via `minimumRatio` |

## Touch targets

Four standards, four figures, four units, and **no conversion between them**:

| Standard | Minimum | Unit |
| --- | --- | --- |
| `apple_hig` | 44 | iOS points |
| `material_design` | 48 | Android dp |
| `wcag22_minimum` | 24 | CSS pixels |
| `wcag22_enhanced` | 44 | CSS pixels |
| `project_declared` | yours | yours, including millimetres |

A target declared in the wrong unit for its standard is `unsupported_input`
naming the unit the standard uses. A 44 dp target is not a 44 pt target, and
pretending otherwise is how a tool starts passing Android buttons against
Apple's figure.

**There is no universal touch-target requirement**, which is why there is no
default standard. The four above disagree, the physical size a logical unit
produces depends on the display, and a physical requirement in millimetres
cannot be derived from either without the device's pixel density. A project
declaring millimetres must use `project_declared` and state its own figure.

The **shorter side decides**, not the area: a 300×20 pt button fails Apple's
44 pt minimum, because a 20 pt strip is hard to hit however wide it is.

## What only a device can answer

```json
"nativeVerification": [
  { "id": "voiceover-checkout", "platform": "apple",
    "capability": "screen_reader_interaction",
    "workflow": "With VoiceOver on, swipe through the payment sheet and confirm every control is reached, named, and announces its state after a change." }
]
```

These are reported as `requires_native_verification` — **unexecuted**. Not
passed, not failed, not skipped. APEX ran no assistive technology, because there
is none on this host and nothing it could run would tell the truth about one.

The capabilities:

| Capability | Why source inspection cannot answer it |
| --- | --- |
| `screen_reader_interaction` | What VoiceOver or TalkBack actually announces depends on the accessibility tree at runtime, the user's settings and the platform version |
| `focus_restoration` | Where focus lands after a sheet dismisses is a runtime behaviour of the view hierarchy |
| `dynamic_text_sizing` | Whether a layout survives the largest text size is a layout pass, not a source property |
| `colour_independence` | Whether a failure is also stated in text requires reading the rendered screen |
| `switch_control` | A hardware interaction |

**No VoiceOver or TalkBack claim is ever made from source inspection.** A tool
that greps for `accessibilityLabel` and reports a screen as accessible is
producing a number that will be believed and is not true. Recording the
workflow and reporting it as unexecuted is less satisfying and considerably more
honest.

The exit code reflects it: a policy whose only unsatisfied requirements are
native workflows still exits non-zero, because nothing established that they
hold.

## Semantic requirements APEX does not check

Semantic HTML, `alt` text, labelled inputs, keyboard operability, focus order
and colour-independent state are all real requirements and none of them is
verified here. They are properties of a rendered interface, and APEX renders
nothing. Where they can be reduced to a declared colour or a declared size,
they are above; where they cannot, they belong in `nativeVerification` or in a
tool that renders.
