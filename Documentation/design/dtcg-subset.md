# The DTCG subset, and the units

APEX reads the Design Tokens Community Group format, draft 2025.10. It
implements ten of the types, recognises three more and refuses them by name,
and reports anything else as unknown. Nothing is inferred from the shape of a
value: a token with no `$type` on it or any group above it is
`undeclared-type`, even when its value is obviously a hex colour.

## Implemented

| `$type` | Value | Notes |
| --- | --- | --- |
| `color` | `"#RRGGBB"`, `"#RRGGBBAA"`, or `{ "colorSpace": "srgb", "components": [r, g, b], "alpha": a }` | sRGB only |
| `dimension` | `{ "value": 16, "unit": "pt" }` | A bare number is refused |
| `number` | `1.4` | Unitless; this is what a line-height multiple is |
| `fontFamily` | `"Inter"` or `["Inter", "system-ui"]` | A single name is read as a one-element stack |
| `fontWeight` | `400`, or a DTCG weight name such as `"semi-bold"` | Numeric 1–1000; a name resolves to its number and keeps the name |
| `duration` | `{ "value": 180, "unit": "ms" }` or `{ "value": 0.4, "unit": "s" }` | Both convert exactly to milliseconds |
| `cubicBezier` | `[0.2, 0, 0, 1]` | x coordinates bounded to 0–1; y may overshoot |
| `typography` | composite | `fontFamily`, `fontSize`, `fontWeight`, `letterSpacing`, `lineHeight` — all five required |
| `shadow` | composite, or an array of them | `color`, `offsetX`, `offsetY`, `blur`, `spread`, optional `inset` |
| `border` | composite | `color`, `width`, `style` |

A composite slot may alias a token of the slot's own type: a `typography`
`fontSize` legitimately references a `dimension`.

`lineHeight` is a **unitless multiple**, per DTCG. A dimension there is
refused: 1.4 and 24 pt are different kinds of statement and converting between
them needs the font size, which a theme may change.

`border.style` accepts `solid`, `dashed`, `dotted`, `double`, `groove`,
`ridge`, `outset` and `inset` as strings. The DTCG `strokeStyle` object form is reported as an
unimplemented type rather than half-read.

## Recognised and refused

`gradient`, `strokeStyle` and `transition` are DTCG types this build does not
implement. A token using one is reported `unsupported-type` with the type
named, and **nothing under that group is parsed**. It is reported rather than
skipped, because a design system silently missing its gradients is worse than
one that says so.

Anything else is `unknown-type`, reported with the list of types that are
supported.

## Colour

sRGB only. A `colorSpace` of `display-p3`, `rec2020`, `lab` or anything else is
`unsupported-color-space`, with the reason: converting out of a wide-gamut
space needs a white point and a transfer function the document does not state,
and APEX computes relative luminance and contrast in sRGB. Reporting a wrong
ratio confidently is worse than reporting none.

Alpha is parsed and kept. A translucent colour cannot be used in a contrast
computation, because what is behind it decides the answer; a pair naming one is
reported rather than evaluated against an assumed backdrop.

## Units

| Unit | Platform | DTCG | Notes |
| --- | --- | --- | --- |
| `px` | portable | yes | CSS pixels |
| `rem` | portable | yes | Relative to a root size APEX does not know |
| `pt` | Apple | no | APEX extension |
| `dp` | Android | no | APEX extension |
| `sp` | Android | no | APEX extension; the only unit that scales with the user's text size |

**No unit converts to any other.** `DimensionUnit.isComparable(with:)` is true
only for identity, and every check that compares two dimensions goes through
it. A 16 dp token measured against an 8 pt grid is a defect, not a 2-step
value: dp and pt are logical units on different platforms with different
density buckets, and 16 of one is not 16 of the other on any device.

`px` and `rem` are DTCG's own units; `pt`, `dp` and `sp` are recorded as
extensions in the export's header, because a document using them is not
portable DTCG and a reader should know.

## Numbers

Rendered shortest-exact, locale-free: `16`, `1.47`, `-0.4`, `0.333333`. A
non-finite number cannot survive parsing — `JSONDecoder` refuses `1e400`
rather than rounding it to infinity — and the type checker rejects one anyway,
so no export can carry `inf` or `nan`.

## `$extensions` and other `$` keys

`$extensions` is kept verbatim and never interpreted. `$description` is read
and reaches generated comments, through the comment escaper. Any other `$` key
is reported `ignored-key`, which is a note rather than an error: APEX says what
it did not read instead of implying it read everything.
