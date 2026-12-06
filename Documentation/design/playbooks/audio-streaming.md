# Audio streaming

Background playback, a persistent now-playing surface, system integration on
the lock screen and in the car, and a library of lists.

## What makes the shape hard

- **Playback outlives the screen.** The UI can be gone while audio continues,
  so now-playing state is global, not per-screen. Every surface that can start
  or stop playback shares it.
- **The mini-player.** A persistent bar above the tab bar that expands into a
  full player. It changes the safe area for every screen beneath it, which
  breaks any layout that assumed the tab bar was the bottom.
- **System surfaces APEX cannot see.** Lock screen, notification, Control
  Centre, CarPlay, Android Auto, and a watch. Each renders your metadata with
  its own typography and its own truncation.
- **Interruptions.** A call, another app taking the session, a disconnected
  headphone, a lost route. Each is a state, and most are undesigned.
- **Offline and downloads.** A download has queued, downloading, paused,
  complete and failed states, and a library shows all five at once.

## Declare these

**Component contracts**:

| Component | Required states |
| --- | --- |
| `player.mini` | `default`, `pressed`, `loading`, `error`, `expanded`, `collapsed` |
| `player.full` | `default`, `loading`, `error` |
| `control.play-pause` | `default`, `pressed`, `selected`, `disabled`, `loading` |
| `control.scrubber` | `default`, `pressed`, `disabled`, `loading` |
| `row.track` | `default`, `pressed`, `selected`, `disabled`, `loading`, `error` |
| `download.badge` | `default`, `loading`, `success`, `error` |

`control.play-pause`'s `loading` state is the buffering case, and
`row.track`'s `disabled` is the unavailable-in-your-region case: both ship
missing more often than not.

**Flow contract** with `requiredKinds` including `offline`, `failure`,
`permission` (notifications, and local network for casting), `empty` (an empty
library), `account_switch` (a profile change mid-playback) and `restoration`
(the app relaunching while audio was playing).

`account_switch` and `restoration` are the two this shape needs most and gets
least.

**Layout policy** with `requiredInsetTokens` naming the mini-player inset.
This is the highest-value declaration in the shape: a single named token for
"how much space the mini-player takes" is what stops every screen inventing
its own bottom padding, and a dangling name is a defect the audit reports.

**Colour pairs** for metadata on artwork. The same translucency problem as
short-form video: declare the pair against the opaque worst-case colour your
scrim composites onto, and record that it is the worst case. Artwork is
arbitrary and no token can describe it.

**Touch targets** for the mini-player's own controls, which are the smallest
controls in the product and the most used.

## Review notes

- Whether the mini-player is dismissible, and whether dismissing is
  distinguishable from pausing.
- Whether a long title truncates sensibly on every system surface you support.
  Those surfaces are not yours and you cannot restyle them.
- Whether the scrubber is usable with a thumb while walking.
- Whether download state is readable without colour.
- What the lock screen looks like. Nothing in APEX can see it.
