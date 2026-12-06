# Fitness and health

Dense numeric displays, sessions that run for an hour with the screen on,
glanceable readouts at arm's length, and the most sensitive data a consumer app
holds.

## What makes the shape hard

- **Glanceability.** The active-session screen is read mid-exercise, from
  further away, in bad light, possibly in motion. It is the one surface where
  type size and contrast are functional requirements rather than preferences.
- **Numeric legibility.** Tabular figures, a unit that does not compete with
  the number, and a value that does not reflow as it changes. A digit width
  that shifts makes a timer unreadable.
- **Units are the product.** Metric and imperial, and the user's own choice.
  A number without its unit is a safety problem in a dosage or a pace.
- **Long sessions.** An hour with the screen on and the device warm, which is
  the only shape where thermal and battery behaviour are design constraints —
  and the two APEX cannot measure at all.
- **Sensitive data.** Health data is special-category data under GDPR and
  protected on both platforms. Screenshot evidence from a real session is
  **personal data**.

## Declare these

**Component contracts**:

| Component | Required states |
| --- | --- |
| `metric.primary` | `default`, `loading`, `error` |
| `session.controls` | `default`, `pressed`, `selected`, `disabled`, `loading` |
| `chart.trend` | `default`, `loading`, `empty`, `error` |
| `goal.ring` | `default`, `success`, `loading` |
| `permission.prompt` | `default`, `pressed`, `error` |

`chart.trend`'s `empty` state is not optional: a new user has no history, and
an empty chart with no copy is the first thing they see.

**Flow contract** with `requiredKinds` including `permission` (health data,
location, motion, notifications — each declined separately), `restoration` (a
session interrupted by a crash or a call), `failure` (a sync that failed) and
`destructive` (deleting a workout or a health record).

A declined health permission is the shape's defining flow, and the one most
often missing: declaring the destination is what makes it designed rather than
discovered.

**Typography contracts** for the active-session metric, with
`requiredFontSizeUnit` and **both** line-height bounds — a numeric readout
needs a tight line height and a floor. On Android, declare
`scalesWithUserTextSize: true` and let the audit insist on `sp`.

**Colour pairs** for every zone colour against its surface, as `non_text` at
3:1, plus the zone label against the zone fill as `text`. Zone colours are
where a palette is chosen for meaning and then fails contrast.

**Touch targets** for the session controls specifically, and declare them
generously: these are pressed with a sweaty thumb while moving. The standard is
the floor, not the target.

## Review notes

- Read the active-session screen from two metres. If a number is unreadable,
  nothing else on that screen matters.
- Check every number has its unit, in every locale you ship.
- Check the colour-coded zones are distinguishable without colour.
- Check what happens when a permission is declined and never granted.

## Handling the evidence

Screenshot evidence from a real session contains health data. If you capture
it:

- Capture from synthetic data, not a real account. `mechanism: "synthetic"`
  exists for exactly this.
- Use `maskedRegions` for anything personal that remains, and APEX will refuse
  a mask that falls outside the capture's declared viewport.
- APEX uploads nothing, anywhere, ever — but your CI might. Check that before
  you commit a record.

## What APEX cannot help with here

Battery, thermal state, and anything about how warm the device gets. APEX
measures host processes it starts itself
([ADR 0015](../../decisions/0015-host-process-measurement-boundary.md)) and has
no device at all.
