# Social feed

An unbounded list of heterogeneous cards, each with its own media, its own
actions and its own failure modes, scrolled fast on a cold network.

## What makes the shape hard

- **Heterogeneity.** Text, image, video, link preview, quote, repost,
  poll and advertisement are different cards with different heights, and the
  list has to stay smooth across all of them.
- **Height instability.** A card whose height changes after its media loads
  moves everything below it. This is the most-complained-about defect in the
  shape and it is a layout contract, not a rendering bug.
- **Optimistic actions.** Like, repost and follow acknowledge immediately and
  may fail afterwards. Every one needs a pressed state, a selected state and a
  rollback.
- **Density choice.** The same feed is comfortable at one density and
  unreadable at another, and the right answer differs between a timeline and a
  notification list.
- **Partial loads.** A page that half-arrives is the normal case, not the edge
  case.

## Declare these

**Component contracts** — one per card type, which is the point:

| Component | Required states | Why |
| --- | --- | --- |
| `card.text` | `default`, `pressed`, `loading` | The pressed state is the whole tap target |
| `card.media` | `default`, `pressed`, `loading`, `error` | `error` is the broken-image case nobody designs |
| `action.like` | `default`, `pressed`, `selected`, `disabled`, `error` | `error` is the optimistic rollback |
| `action.follow` | `default`, `pressed`, `selected`, `loading`, `error` | `loading` is the in-flight request |
| `feed.row-skeleton` | `loading` | A skeleton is a component, not a decoration |

**Flow contract** for the feed itself:

```json
{
  "id": "feed",
  "entryPoints": ["timeline"],
  "requiredKinds": ["loading", "empty", "failure", "offline", "restoration"],
  "destinations": [
    { "id": "timeline", "kind": "screen", "transitions": ["post", "first-load", "empty-timeline", "load-failed", "offline"] },
    { "id": "first-load", "kind": "loading", "transitions": ["timeline"] },
    { "id": "empty-timeline", "kind": "empty", "transitions": ["timeline"] },
    { "id": "load-failed", "kind": "failure", "transitions": ["timeline"] },
    { "id": "offline", "kind": "offline", "transitions": ["timeline"] },
    { "id": "restored", "kind": "restoration", "transitions": ["timeline"] },
    { "id": "post", "kind": "screen", "back": "timeline" }
  ]
}
```

`restoration` is there because a feed is the surface most likely to be
re-entered after the app was killed, and "where was I" is a design decision
somebody has to make.

**Colour pairs** for the ones that are usually too faint: timestamp on card,
secondary metadata on card, divider against card (`non_text`, 3:1), and the
read/unread distinction if the feed has one.

**Touch targets** for every inline action. A 24 pt icon with no padding is the
classic defect, and declaring the target is what makes it visible.

**Typography contracts** for body, metadata and the quoted-post body, with
`minimumLineHeight` — a feed is the surface where a 1.1 line height ships.

## Review notes

Automated checks will not catch any of these:

- Whether the card types read as one family or as five teams' work.
- Whether height is stable as media loads. Capture the same screen before and
  after a load if your instrumentation can, and look.
- Whether density suits the task. A timeline and a notification list usually
  want different answers and often get the same one.
- Whether an advertisement is distinguishable from content without relying on
  a colour.
- Whether the empty state says what to do next, or just that there is nothing.
