# Materials: shadow, border, translucency

A material is the part of a design system most likely to be described in a
token file and least likely to be verifiable from one. APEX reads three
material types and checks them for internal consistency and nothing more.

## Shadow

```json
{
  "$type": "shadow",
  "card": {
    "$value": [
      { "color": "{color.shadow.ambient}", "offsetX": { "value": 0, "unit": "pt" },
        "offsetY": { "value": 1, "unit": "pt" }, "blur": { "value": 2, "unit": "pt" },
        "spread": { "value": 0, "unit": "pt" } },
      { "color": "{color.shadow.key}", "offsetX": { "value": 0, "unit": "pt" },
        "offsetY": { "value": 8, "unit": "pt" }, "blur": { "value": 24, "unit": "pt" },
        "spread": { "value": -4, "unit": "pt" }, "inset": true }
    ]
  }
}
```

One layer or an array of them. Every slot but `inset` is required; a shadow
missing `spread` is `invalid-value` with the slot named rather than defaulted
to zero. Each dimension is checked for platform-unit compatibility like any
other, so a shadow in `dp` under an Apple contract is reported.

APEX does not evaluate a shadow. There is no rule that a 24 pt blur is too
much, no elevation ladder, and no check that two shadows are consistent with
each other: elevation systems differ by platform and by product, and Material's
elevation is not UIKit's shadow.

## Border

`color`, `width` and `style`, all required. `style` is one of `solid`,
`dashed`, `dotted`, `double`, `groove`, `ridge`, `outset`, `inset`. The DTCG
`strokeStyle` object form is reported as an unimplemented type rather than
half-read.

A border's colour can be checked for contrast — declare it as a colour pair
with `purpose: "non_text"` and `standard: "wcag22_non_text"`, which is the 3:1
threshold WCAG writes for a component boundary. A border that exists only to
separate two surfaces of similar lightness is the commonest 1.2:1 element in a
design system, and declaring the pair is what makes it visible.

## Translucency

Alpha is parsed and kept: `#10111480` is a valid colour and so is
`{ "colorSpace": "srgb", "components": [0.1, 0.2, 0.3], "alpha": 0.5 }`.

**A translucent colour cannot be used in a contrast computation.** What is
behind it decides the ratio, and a token file does not say what is behind it. A
colour pair naming a translucent background is reported rather than evaluated
against an assumed backdrop. This is the honest answer rather than a
limitation to work around: a vibrancy material over a photograph has a
different effective background per pixel, and so does a gradient, a blur, and
a video.

If a translucent surface needs a contrast guarantee, declare the pair against
the **opaque** colour the surface composites onto in the worst case, and record
in `description` that it is the worst case. That is a statement APEX can check.

## What materials do not establish

- Depth. A shadow token says nothing about whether the interface reads as
  layered.
- Platform fidelity. Nothing here knows about `UIBlurEffect`,
  `Material` in Compose, or a backdrop filter.
- Performance. A large blur is a rendering cost APEX cannot measure; see
  [ADR 0015](../decisions/0015-host-process-measurement-boundary.md).
- Contrast over anything non-uniform. See above: that is unanswerable from a
  token.
