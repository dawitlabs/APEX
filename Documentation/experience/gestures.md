# Gestures and ownership

A gesture is an interaction in the trace: `interaction.started`,
`interaction.updated`, then `interaction.committed` or
`interaction.cancelled`. The verifier has no notion of taps, pans or pinches —
it reasons about the lifecycle, which is where the defects are.

## The three scenarios worth recording

**A gesture that commits after being cancelled.** The recogniser cancelled, a
queued callback committed anyway, and the user sees the result of a gesture they
abandoned. `lifecycle.commit-after-cancellation`, critical.

**Two recognisers claiming one gesture.** A custom pan inside a scroll view, a
long press competing with a context menu. Record the resource both want —
the editing session, the selection, the sheet — with
`resource.acquired` and an owner, and declare it `exclusive`.
`ownership.exclusive-overlap` then reports the overlap.

**A gesture whose work outlives it.** The tap started a request, the user
swiped away, the request completed and committed into a screen that is gone.
Declare the operation `latest_intent` and `requireTerminalEvent`;
`lifecycle.completion-after-cancellation` reports it.

## Latest intent is a question, not a default

`ownership` on an operation contract is one of:

| Value | Meaning |
| --- | --- |
| `latest_intent` | Only the newest generation's result is wanted; an older one completing is a defect |
| `concurrent` | Every result is wanted; there is no such thing as stale here |
| `exclusive` | One at a time; a second start before the first terminates is a defect |
| `unspecified` | The owner has not said, and the ownership invariants are not evaluated |

**The default is `unspecified`, and that is deliberate.** A search box wants
latest intent. An upload queue wants concurrent. A tool that assumed latest
intent everywhere would report every parallel pipeline as broken, and one that
assumed concurrent everywhere would never find the bug that matters. Only the
project knows, so only the project declares it.

`generation` on the events is what makes latest intent decidable. Without it,
`ownership.stale-generation` reports inconclusive rather than inferring intent
from timestamps — two operations starting in some order does not tell you that
the second superseded the first.

## Cancellation is not failure

Four terminal kinds, and they mean different things:

- `interaction.committed` — the gesture's effect was applied.
- `interaction.cancelled` — the user or the system abandoned it. Not an error.
- `operation.failed` — the work was attempted and did not succeed.
- `operation.cancelled` — the work was abandoned before finishing.

A contract that treats cancellation as failure will report normal use as
defective. None of the shipped invariants does.

## Instrumenting

Record the recogniser's state transitions, not your own interpretation of them.
On Apple, that is `UIGestureRecognizer.State`; in Compose, the
`PointerInputChange` lifecycle. The mapping is mechanical and the native
examples show it. What is not mechanical, and is worth care, is choosing one
`interactionID` per gesture and keeping it stable across the updates — a new id
per update makes every gesture look like one that never terminated.
