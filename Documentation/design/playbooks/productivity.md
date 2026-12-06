# Productivity

Dense tables and lists, multi-select, bulk actions, keyboard and pointer
alongside touch, and data that is the user's own work.

## What makes the shape hard

- **Density is the feature.** Users want more rows, and every pixel of padding
  is a row they lost. This is the one shape where a tight grid is correct and
  a comfortable one is a complaint.
- **Selection is a mode.** Entering multi-select changes what every control
  does, and leaving it must restore the previous state exactly.
- **Destructive actions are routine.** Delete, archive, move and merge are
  daily operations on data the user cannot recreate.
- **Keyboard and pointer are first-class.** Focus order, focus visibility,
  hover state, right-click, and shortcuts. Focus is not a touch concept and is
  the most-skipped state in any component library.
- **Empty is the first experience.** A new workspace is empty, and so is every
  filter that matches nothing. They are different empties.

## Declare these

**Component contracts** — note `focused` throughout, which is the whole point:

| Component | Required states |
| --- | --- |
| `row.item` | `default`, `pressed`, `focused`, `selected`, `disabled`, `loading`, `error` |
| `cell.editable` | `default`, `focused`, `disabled`, `error`, `loading` |
| `toolbar.bulk` | `default`, `disabled`, `loading` |
| `filter.chip` | `default`, `pressed`, `focused`, `selected`, `disabled` |
| `tree.node` | `default`, `focused`, `selected`, `expanded`, `collapsed`, `loading` |

A component library with no `focused` state is a product that cannot be used
from a keyboard, and the audit will say so the moment the state is required.

**Flow contract** with `requiredKinds` including `empty` (two of them: a new
workspace and a filter matching nothing — declare both destinations),
`destructive` (a confirmation for each irreversible action), `failure` (a save
that failed), `offline` (a queued edit) and `restoration` (unsaved work after
a relaunch).

Unsaved-work restoration is the one that costs users real data, and it is a
design decision before it is an implementation.

**Layout policy** with a tight `step` and an explicit `allowedExceptions` list.
A dense product has legitimate off-grid values — a one-point divider, a
two-point optical correction — and listing them is how the observation stays
meaningful instead of being ignored.

**Colour pairs** for: secondary metadata on row, divider against row
(`non_text`), selected-row text on selected-row background, focus ring against
both backgrounds (`non_text`, 3:1), and disabled text on row. The focus-ring
pair is the one nobody declares and the one keyboard users need.

**Typography contracts** for row text and metadata with `minimumLineHeight`:
density pressure is what produces a 1.05 line height.

**Touch targets** for every row action, with the standard declared honestly. A
dense table on a phone will have targets at the floor, and declaring them is
better than discovering them.

## Review notes

- Tab through every screen. If focus disappears or jumps, nothing else matters.
- Check the focus ring is visible on every background, including selected rows.
- Check multi-select exits cleanly from every path, including a back gesture.
- Check each destructive confirmation names what will be lost, specifically.
- Check the two empty states say different things.
- Check density at the largest accessibility text size, which is where a dense
  table collapses.
