# Media playback

Every figure on this page has an exact definition, because every one of them is
routinely computed three different ways and compared across the difference.

## The lifecycle

```
playback.requested
playback.buffering.started
playback.buffering.ended
playback.item.prepared
playback.ready
playback.started          <- the session begins here
playback.buffering.started    } a rebuffer
playback.stalled              }
playback.buffering.ended      }
playback.paused
playback.resumed
playback.completed        <- the session ends here
```

## The definitions

**`media.readiness.latency`** — `requested` to `ready`. The platform said the
item was playable. **It is not a displayed frame.** A readiness callback fires
when the player believes it can start, which is before anything is on screen,
and the metric's limitation says so.

**`media.playback.latency`** — `requested` to `started`. What the user waited
for, as far as the application can tell.

**`media.buffering.initial.duration`** — the union of every buffering interval
that *ended at or before* the first `playback.started`. This is time before
playback, and it is not rebuffering.

**`media.buffering.rebuffer.duration`** — the union of every buffering interval
that *began after* the first `playback.started`, clipped to the session. An
interval straddling the start is split: the part before counts as initial, the
part after as rebuffering. Nothing is counted twice and nothing is dropped.

**`media.session.duration`** — `started` to `completed`.

**`media.rebuffering.ratio`** — and this is the one with three wrong versions in
circulation:

```
rebuffering / (rebuffering + playing)
```

where `playing` is the session duration minus the union of rebuffering and
pause intervals.

Written out: a ten-second session with one second of rebuffering and two
seconds paused is 1 / (1 + 7) = 0.125. **Paused time is in neither term.** A
user who pauses for an hour has not experienced an hour of good playback, and
including the pause in the denominator would make the ratio shrink the longer
they left it paused.

## Intervals are merged, never summed

Buffering intervals can nest — a producer may report buffering starting twice
before it ends — and a pause can run straight through a rebuffer. Summing those
double-counts.

Two rules, both exercised by mutation controls:

1. **Nested openings close at the matching close.** Buffering from 1.0 s with a
   second start at 1.5 s and ends at 2.0 s and 2.5 s is one interval,
   1.0 s–2.5 s. Taking the first close would end it early and report *less*
   buffering than the events describe, which is the one direction this figure
   must never be wrong in.
2. **Overlapping intervals are merged before totalling.** A rebuffer from 3 s
   to 5 s and a pause from 4 s to 6 s is three seconds of not-playing, not
   four.

A close with nothing open is a producer error: APEX reports it and makes the
ratio unavailable, rather than totalling intervals that do not describe what
the producer thinks they describe.

## Nothing is invented

| Situation | What APEX reports |
| --- | --- |
| No `playback.started` | Every playback metric `unavailable`: there is no session, and no boundary between initial buffering and rebuffering |
| No `playback.completed` | No session duration and no ratio. The denominator would be a truncated session |
| An unterminated buffering interval | It is not counted, and the observation says so: counting the rest would report a smaller figure than the truth |
| Two sessions in one scenario | No buffering figures and no ratio. Both are defined for one session at a time and are not summed across sessions |
| Two clock domains | Nothing. APEX does not order two clocks |

Each of those is `unavailable` with a reason, never zero. A missing figure is
visible; a zero is a lie that reads as excellence.

## The two invariants

**`playback.stale-readiness`**, critical — a readiness callback for an older
generation started playback after a newer one was requested. The user asked for
video B, video A became ready, and video A played. It needs
`forbidStaleReadiness` and `generation` on the events.

**`playback.exclusive-overlap`** — two sessions started with neither completed.
It needs `exclusivePlayback`, because **mixing is often deliberate**: a video
with a sound effect over it, background music under a clip, two players
cross-fading. APEX reports an overlap as a defect only where the project says
one session at a time.

**`playback.resource-retained-while-hidden`** — the session's resource was
still held after `visibility.changed` to hidden or backgrounded. Needs
`requireReleaseWhenHidden`.

## Instrumenting

The rebuffering distinction needs the buffering events on both sides of
`playback.started`, and the ratio needs `playback.completed`. Those three are
the ones worth getting right; the rest degrade gracefully into `unavailable`.

On Apple that is `AVPlayerItem.isPlaybackBufferEmpty` /
`isPlaybackLikelyToKeepUp` observation plus
`AVPlayerItemDidPlayToEndTime`. On Android, ExoPlayer's
`Player.Listener.onPlaybackStateChanged` with `STATE_BUFFERING` and
`STATE_ENDED`. The native examples sketch both and neither is compiled here.
