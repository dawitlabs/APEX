# The icon registry

An icon declaration is how a design system says an icon exists, what it means,
and what it is called on each platform.

```json
{
  "id": "icon.arrow-right",
  "semantic": "advance",
  "variants": ["outline", "filled"],
  "platformNames": { "apple": "arrow.right", "android": "ic_arrow_right" },
  "minimumOSVersions": { "apple": "15.0" },
  "accessibilityLabel": "Next",
  "mirrorsInRightToLeft": true,
  "opticalSizeToken": "size.icon.medium",
  "strokeWidthToken": "size.stroke.regular"
}
```

## What is checked

| Defect | Why |
| --- | --- |
| A component shows an icon the registry does not declare | The commonest way an icon ships with no label and no right-to-left behaviour |
| An icon declares no `accessibilityLabel` | An icon carrying meaning needs one |
| `opticalSizeToken` or `strokeWidthToken` does not resolve | A dangling token means the size is decided somewhere else |

An **empty** `accessibilityLabel` is explicitly allowed and is not a defect: it
is how a system records "this icon is decorative, and the decision was made".
A missing label and an empty label are different claims, and the schema keeps
them different.

## Observations

A platform the system targets with no entry in `platformNames` is an
observation, not a defect:

```
- observation low [icon.x]
  no Android symbol name is declared for this icon
```

APEX ships **no symbol inventory**. It does not know whether `arrow.right`
exists in SF Symbols, which release added it, or whether
`ic_arrow_right` is in the project's drawables. Shipping a copy of Apple's or
Material's symbol list would mean shipping a list that goes stale between
releases and reporting confident nonsense when it does. `minimumOSVersions` is
recorded for the same reason: a reviewer can check it, APEX cannot.

## `variants`

`outline` and `filled`. Declared so a reviewer can see which icons exist in
both and which do not; APEX does not check that a variant exists, because it
reads no asset.

## `mirrorsInRightToLeft`

Recorded, not checked. Whether an arrow flips in Arabic or Hebrew is a property
of how the icon is loaded, and the right answer differs per icon — an arrow
mirrors, a clock does not, a logo never does. The declaration exists so the
decision is written down per icon rather than assumed per app.

## What the registry does not establish

- That the icons look drawn by one hand. Optical weight, corner radius,
  terminal style and grid alignment are judgements;
  [visual-review.md](visual-review.md) asks about them directly.
- That any icon exists. No asset is read and no symbol list is consulted.
- That a label is a good label. "Next" and "Button 2" are both labels.
- That the icon is used where it is declared.
