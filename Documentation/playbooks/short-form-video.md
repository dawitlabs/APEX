# Playbook: a short-form video feed

For a client that plays a vertical sequence of short videos, one at a time,
started by a swipe. TikTok, Reels and Shorts are the quality reference; none of
their code is here, and nothing in this file is derived from them.

**Read this when** playback starts without a tap, the next item must already be
buffering, and the wrong frame on screen is a product defect rather than a
cosmetic one.

**Do not read this for** a single embedded player with a play button. One player,
one item, user-initiated: none of the generation, prefetch or decoder-budget
machinery below is worth its cost there.

**Do not implement a player.** `AVPlayer` and `ExoPlayer`/Media3 are the players.
This playbook is about owning them.

## 1. Product and user requirements

| Requirement | What it means in the client |
| --- | --- |
| A swipe starts the next video | The item that is on screen plays; nothing else does. |
| The first frame arrives quickly | Measured from the swipe settling to the first frame, and it is the owner's figure. |
| A fast swipe past three items plays the fourth | Not the first, not all four in sequence. |
| Audio belongs to one item | And obeys the silent switch, a phone call, and another app taking the session. |
| Backgrounding stops playback | And releases the decoder, unless the product deliberately continues audio and says so. |
| One account's media is never shown under another | Restricted media is not cached where the next account can read it. |

## 2. Architecture: player ownership

This is the whole playbook. Get it wrong and nothing else matters.

**One player, moved between items.** One `AVPlayer` or one `ExoPlayer`, whose
item is replaced as the feed moves. Cheapest in decoders and memory, and the
replacement is the dangerous moment: a readiness callback for the previous item
can arrive after the replacement.

**A small pool, one player per slot.** Two or three players, assigned to the
current item and its neighbours. First frame is faster because the neighbour is
already prepared. Costs decoders, memory, and a correct assignment policy.

**A player per cell.** Do not. A decoder per visible cell exhausts the hardware
limit, which differs by device and by codec, and the failure mode is a black
frame or a failed preparation rather than a crash.

### Playback generations

Every preparation carries a monotonically increasing generation. A readiness
callback whose generation is not the newest is **discarded, not started**. This
is the single defect this playbook exists to prevent: the user swipes past three
items, three preparations are in flight, and the one that finishes last starts
playing an item that is no longer on screen. Nothing about the player API
prevents it, and it is invisible in a demo on a fast network.

APEX's name for it is `playback.stale-readiness`, critical, and it needs
`playback.forbidStaleReadiness` declared plus a `generation` on the
events. A stale callback followed by no start is correct behaviour and is never
reported.

### Prefetch strategy

Prefetch the next item, and at most the next; two ahead is a guess about a swipe
direction that is wrong half the time on a back-swipe. Prefetch means *prepare
and buffer*, never *start*. Cancel the prefetch when the item leaves the
window, and bind the cancellation to the generation so a cancelled prefetch
cannot complete into a started player.

## 3. Native implementation

**Apple, AVFoundation.** `AVPlayer` with `AVPlayerItem`; observe
`status`/`isPlaybackLikelyToKeepUp` rather than polling. `preferredForwardBufferDuration`
is the knob for initial buffering, and the value is the owner's. Audio is
`AVAudioSession`: a category, and interruption and route-change notifications
that must pause and resume. `AVPlayerItem`'s `preferredPeakBitRate` bounds ABR
where the product needs to. Release the item on backgrounding; a retained
`AVPlayerItem` keeps its decoder.

**Android, Media3.** `ExoPlayer` with a `MediaSource` per item;
`DefaultLoadControl` holds the buffering thresholds and the values are the
owner's. `setAudioAttributes(..., handleAudioFocus = true)` for focus.
`DefaultTrackSelector` bounds ABR. Release the player in `onStop`, not in
`onDestroy`: a decoder held across a background transition is the resource leak
that shows up as a failed preparation three items later.

**Adaptive bitrate and throughput.** Both libraries estimate throughput and
choose a rendition. Do not reimplement either. Do decide, and write down, what
the first rendition is on a cold start with no estimate: the lowest reliable one
makes the first frame fast, a higher one makes it sharp, and the product must
choose rather than inherit a default nobody read.

**Decoder limits.** The number of concurrent hardware decoders is a device fact,
not a platform fact, and it differs by codec and resolution. Never assume a
number. Handle a failed preparation as an expected outcome: fall back to a
software path or to a poster frame, and record it.

**Memory pressure.** On both platforms the correct response is to release the
non-visible players and their buffers first, then the thumbnail cache. Both
platforms will kill the process instead if nothing responds.

## 4. Failure scenarios

- **Three fast swipes.** Three preparations in flight, the first finishes last.
  Only the newest generation may start.
- **A call arrives mid-playback.** Audio is interrupted. On resume, playback
  must not restart from the beginning, and must not resume if the user has since
  swiped away.
- **The decoder limit is reached.** Preparation fails for item four. The feed
  must show something and recover, not show black.
- **The app is backgrounded during buffering.** The buffer continues, the
  decoder is held, and the next foreground has a player bound to a stale item.
- **The network drops mid-item.** Rebuffering starts. The product must show it,
  and the time spent rebuffering is a measurement, not an incident.
- **An account switch with media in flight.** The in-flight item belongs to the
  previous account. Drop it by generation and evict its cache entries.
- **A restricted item is cached to disk.** It outlives the session that was
  allowed to see it.
- **The camera is opened while a player holds the decoder.** Capture fails, and
  the failure surfaces as the camera not opening.

## 5. Performance considerations

Name a figure for each of these; APEX ships none of them:

- Time from the swipe settling to the first frame.
- Initial buffering duration.
- Rebuffering ratio — time rebuffering over time playing.
- Stall count per session.
- Gesture-to-response latency for the swipe itself.

All five are derivable from an interaction trace, as
`media.playback.latency`, `media.buffering.initial.duration`,
`media.rebuffering.ratio`, `media.stall.count` and
`interaction.response.latency`. All five are `trace_derived` and
`interaction_trace`: they describe what the application recorded on whatever
device and network produced the trace, and **cannot be compared with a
host-process measurement**.

Decode time, GPU cost, thermal behaviour and battery are device measurements.
APEX reports none of them and never will.

## 6. Security and privacy boundaries

- A media cache key includes the account id and the item's access scope. A
  restricted item cached under a shared key is a cross-account read.
- Restricted media that must not persist goes to a memory cache with no disk
  tier, and that choice is written down rather than assumed from a default.
- A media URL is often a signed, expiring URL. It is a credential. It does not
  go in a log, a crash report, an analytics event or a cache key that is itself
  logged.
- The camera and the microphone are authorized separately, and an authorization
  can be revoked while the app is running. Re-check before each capture rather
  than caching the answer.
- An editing pipeline writes intermediate files. They are as sensitive as the
  final one and are deleted on cancellation, not on next launch.

## 7. Design-system requirements

The declarations for this shape are in
[Documentation/design/playbooks/short-form-video.md](../design/playbooks/short-form-video.md):
five component contracts, the flow with `permission` in `requiredKinds`, the
colour pairs declared against the scrim rather than the video, and the reduced
motion answer. Use that list; it is not repeated here.

Two things this playbook adds, because they come from the player's lifecycle
rather than from the design system:

- **Buffering is a state the player owns, not a state the page is in.** If the
  product shows buffering differently from first load, it is a distinct state
  on `player.page`, and the trace in section 9 is what proves the two are not
  conflated.
- **The reduced-motion alternative has to be emitted, not just designed.** A
  declared `respectsReducedMotion` with no `accessibility.alternative` event in
  the trace is `motion.reduced-motion-alternative-missing`, and that finding
  comes from the interaction evidence rather than from the design audit.

## 8. The APEX tools this playbook uses

| Step | Command |
| --- | --- |
| Player ownership, generations, audio, visibility | `apex experience validate` |
| The five numbers above | `apex experience measure`, then `apex benchmark gate` |
| Player states, swipe motion, caption contrast | `apex design audit` |
| Camera, microphone, AVFoundation, background modes | `apex ecosystem validate` |
| Authorization clauses | `apex experience validate`, authorization contract |
| Release evidence | `apex certify gate` |

## 9. Verification methodology

**Scenario `player.sequence`.** A playback contract with
`exclusivePlayback: true` and `forbidStaleReadiness: true`, a resource contract
on the decoder with `exclusive: true` and `requireReleaseWithinScenario: true`,
and `requiredMetrics` naming `media.playback.latency` and
`media.rebuffering.ratio`. Record a fast three-swipe sequence. The invariants
that fire are `playback.stale-readiness` and `playback.exclusive-overlap`.

**Scenario `player.background`.** `playback.requireReleaseWhenHidden: true`,
with a `visibility.changed` event to `backgrounded`. A decoder still held
afterwards is `playback.resource-retained-while-hidden`. Where the scenario
records no resource events at all the invariant is inconclusive, not satisfied,
which is why the producer must emit them.

**Scenario `player.account-switch`.** A resource contract on the media cache
with `ownerScope: account`, one run per account.

**Scenario `capture.record`.** An authorization contract with
`requireGrantBeforeUse`, `forbidUseAfterRevocation` and
`requireGrantOwnerMatch`. Recording after the microphone grant was withdrawn is
`authorization.use-after-revocation`, critical.

**Regression strategy.** Accept a run as the baseline with
`apex benchmark accept`, then `apex benchmark compare`. A difference is
classified only when it clears both the tolerance and the measured spread, so a
lower median is not automatically an improvement. A scenario the baseline
measured and this run did not is lost coverage and fails.

## 10. What needs a device, and is therefore not verified here

- Every frame, every decode, every thermal and battery figure.
- The concurrent decoder limit, which is a property of the device.
- Whether audio was heard, whether the silent switch was honoured, whether a
  haptic fired.
- Camera capture at all.
- Real ABR behaviour on a real network. A trace recorded on an office connection
  establishes nothing about a train.

## 11. Release readiness

`native_integration_evidence` naming the AVFoundation, camera and microphone
capabilities; `performance_budgets` on the five metrics; `design_checks` on the
motion and contrast checks; `physical_device_testing` mandatory for production,
because a video product that nobody has watched on a phone is not ready and the
gate should say so.

## 12. Limitations of everything above

An emitted event is the application's record of a request. `playback.started` is
not proof a frame was displayed, `haptic.emitted` is not proof an actuator
fired, and a readiness callback is a callback. APEX decodes no video, renders
nothing, and measures no device. Every number here is derived from events APEX
did not record, from a producer whose honesty APEX cannot check.
