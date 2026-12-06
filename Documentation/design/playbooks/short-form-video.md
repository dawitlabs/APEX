# Short-form video

A full-screen vertical pager where each page is an autoplaying video with
overlaid controls, swiped continuously.

## What makes the shape hard

- **The overlay contrast problem.** Every control sits on video. The
  background is a different colour in every frame, so no contrast ratio
  computed from a token is the real ratio. This is the defining constraint of
  the shape and APEX cannot resolve it — see below.
- **Autoplay and audio ownership.** Entering a page starts playback and takes
  the audio session; leaving must stop it. A stale readiness callback starting
  playback on a page the user has already left is the characteristic defect.
- **Gesture conflict.** A vertical swipe pages, a horizontal swipe may open a
  profile, a tap pauses, a long press opens actions, and a double tap likes.
  Five gestures on one surface.
- **Buffering as a first-class state.** The spinner is visible more often than
  on any other shape.
- **Reduced motion.** A pager whose whole interaction is motion needs an
  answer, and "ignore the setting" is not one.

## Declare these

**Component contracts**:

| Component | Required states |
| --- | --- |
| `player.page` | `default`, `loading`, `error` |
| `control.play-pause` | `default`, `pressed`, `selected`, `disabled` |
| `control.mute` | `default`, `pressed`, `selected` |
| `action.like` | `default`, `pressed`, `selected`, `error` |
| `overlay.caption` | `default`, `expanded`, `collapsed` |

**Flow contract** with `requiredKinds` including `loading`, `failure`,
`offline` and `permission` — `permission` because the shape usually wants
notifications or a camera roll at some point, and a declined permission is a
screen.

**Colour pairs declared against the scrim, not the video.** The honest pattern:

```json
{
  "id": "overlay-text-on-scrim",
  "description": "Worst case: the opaque colour the scrim composites to at full strength",
  "foregroundToken": "semantic.color.text.on-media",
  "backgroundToken": "semantic.color.scrim.opaque-equivalent",
  "purpose": "text",
  "standard": "wcag22_aa"
}
```

A translucent background is refused by the contrast check, correctly: what is
behind it decides the answer. Declaring the opaque worst-case colour your scrim
composites onto makes a checkable statement, and recording that it is the worst
case in `description` keeps it honest. Text over raw video is **not** checkable
by anything in this build, and no design-token tool can check it.

**Motion declarations** for the page transition, the control fade and the like
animation, each with `respectsReducedMotion` stated explicitly, and
`measuredScenarioID` pointing at the `ApexExperience` scenario that measures
the real thing.

**Touch targets** for every overlaid control. Overlay controls are the most
frequently undersized controls in any shape, because the designer is protecting
the video.

## Review notes

- Whether controls are legible over the brightest and the busiest frames. Look
  at real frames, not a mock.
- Whether a tap that pauses is distinguishable from a tap that did nothing.
- Whether the five gestures are learnable, and whether any two conflict.
- Whether the shape works with the sound off, which is how a large share of
  viewing happens.
- Whether reduced motion produces something usable rather than something
  broken.

## What APEX cannot help with here

The central question — is the overlay readable over the video — is
unanswerable from a token file, and would be unanswerable from a pixel
comparison too. It needs frames and a person.
