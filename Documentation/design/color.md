# Colour and contrast

APEX pairs no colours. Which text appears on which surface is a fact about the
product, so a design system that declares no colour pair gets
`not_applicable` from the contrast check — not a pass.

```json
{
  "id": "body-on-paper",
  "description": "Body copy on the default surface",
  "foregroundToken": "semantic.color.text.primary",
  "backgroundToken": "semantic.color.surface.default",
  "purpose": "text",
  "standard": "wcag22_aa",
  "themes": ["dark"],
  "fontSize": 17,
  "fontSizeUnit": "css_pixels",
  "bold": false
}
```

## The arithmetic

The ratio, the threshold and the large-text determination all come from
`ApexExperience`: `ContrastCalculator` implements WCAG 2.2's relative-luminance
formula and `AccessibilityEvaluator` applies the thresholds. There is one
contrast implementation in APEX, and the design checks are callers of it. A
second copy would be a second set of rounding decisions.

## Standards

| `standard` | Threshold | Reference |
| --- | --- | --- |
| `wcag22_aa` | 4.5:1, or 3:1 for large-scale text | SC 1.4.3 Contrast (Minimum), AA |
| `wcag22_aaa` | 7:1, or 4.5:1 for large-scale text | SC 1.4.6 Contrast (Enhanced), AAA |
| `wcag22_non_text` | 3:1 | SC 1.4.11 Non-text Contrast, AA |

`purpose` is `text` or `non_text`, and it is a separate field from `standard`
because they answer different questions: what the colour is for, and what it is
held to. `#767C87` on white is about 4.2:1 — below 4.5 for body text, above 3
for a border — and which verdict is right depends entirely on which of those
the pair is.

Large-scale text is WCAG's own rule and it is written in CSS units, so
`fontSize` with `fontSizeUnit` of `css_points` or `css_pixels` (and `bold`) is
what enables it. A size declared as `ios_points` or `android_sp` does not get
the large-text threshold, because WCAG's 18 pt / 14 pt-bold boundary is written
in CSS units and does not convert to a platform's logical ones.

## Themes

A pair with no `themes` is evaluated in the base resolution. A pair naming
themes is evaluated once per named theme, with that theme's overrides applied,
and reported as `pair@theme`:

```
x defect high [body-on-night@night]
  contrast 2.10:1 is below the 4.5:1 requirement
  ratio 2.09871 against 4.5 (WCAG 2.2 SC 1.4.3 Contrast (Minimum), level AA)
```

Naming a theme the design system does not declare is a defect. It is the
commonest way a pair silently stops being checked.

## What is a defect

- A ratio below the declared threshold.
- A token that does not resolve, or resolves to something that is not a colour.
- A translucent colour on either side: what is behind it decides the answer,
  and APEX will not assume a backdrop.
- A named theme the system does not declare.

A pair whose tokens do not resolve is reported and counts as a defect — the
check is `findings`, not `inconclusive`, because something was wrong and it was
named. `inconclusive` is reserved for a run where pairs were declared and none
could be evaluated for a reason other than a defect.

## What contrast does not establish

- That the pair ever appears together. Nothing here reads a layout.
- That the text is readable. Contrast is one of several things that decide
  that, and the others are not in a token file.
- Anything about a gradient, an image behind text, a blur, a vibrancy material
  or a video. Each of those has a different effective background per pixel;
  see [materials.md](materials.md).
- Anything about colour independence. A state conveyed by colour alone passes
  every contrast check in this build.
