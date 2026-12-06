# Typography contracts

A typography contract is a statement about one `typography` token, on one
platform. APEX ships no type scale: 17/22/28 and 16/20/24 are both correct, and
so is neither.

```json
{
  "id": "body-copy",
  "token": "semantic.type.body",
  "platform": "apple",
  "requiredFontSizeUnit": "pt",
  "minimumLineHeight": 1.3,
  "maximumLineHeight": 1.6,
  "scalesWithUserTextSize": true
}
```

## What is checked

| Field | Defect when |
| --- | --- |
| `token` | It does not resolve, or resolves to something that is not `typography` |
| `requiredFontSizeUnit` | The token's font size is in another unit |
| `minimumLineHeight` | The line height is below it |
| `maximumLineHeight` | The line height is above it |
| `scalesWithUserTextSize` | On Android, with the size in anything but `sp` |

The unit comparison goes through `DimensionUnit.isComparable(with:)`, so a
contract requiring `pt` is not satisfied by `dp`, `sp`, `px` or `rem`.

## The sp rule

On Android, only `sp` scales with the user's text size. A role declared
`scalesWithUserTextSize: true` and sized in `dp` is a defect with that
sentence in it, because it is the single commonest way an Android app ignores
an accessibility setting.

## Dynamic Type

On Apple, `scalesWithUserTextSize: true` produces an **observation**, not a
pass and not a defect:

```
- observation informational [body-copy]
  Dynamic Type cannot be established from a point value: on Apple platforms
  scaling is a property of the text style the view uses
```

A point value is a point value. Whether the view uses
`UIFont.preferredFont(forTextStyle:)`, a scaled custom font, or a hard-coded
size is a fact about code APEX is not reading. The declaration is recorded so a
reviewer can check it on a device, and
[accessibility.md](accessibility.md) lists it among the workflows only a device
can settle.

## Platform unit compatibility

`design.units.platform` is a separate check, over every dimension a contract
reaches: a contract declared `apple` whose token is sized in `dp` is reported
once per offending dimension, with both units named. It exists because a
cross-platform design system is the normal case and a token file that mixes
units is the normal mistake.

## What a contract does not establish

- That the text is legible. A 4 pt font with a 1.4 line height satisfies every
  contract above.
- That the hierarchy works. A ramp where body and heading differ by one point
  satisfies every bound.
- That the font is available. APEX does not resolve font families against any
  system; `fontFamily` is a list of names.
- That the token is used. A contract is about the token, not about the code.
