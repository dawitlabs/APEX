# Wearables

## When this is the right choice

When the value is in not taking the phone out: a glance, a quick confirmation,
a workout in progress, a notification you can act on. A watch app that mirrors
the phone app is a worse phone app on a smaller screen.

The honest question first: does anything here need the watch, or does a
notification with an action do the job? Most of the time it does.

## What each platform offers

**Apple.** A watchOS app, with `WatchConnectivity` for talking to the phone:
`sendMessage` for immediate exchange when both are reachable,
`transferUserInfo` for queued delivery, `updateApplicationContext` for
latest-state-wins, and file transfers. `HealthKit` runs on the watch with its
own workout session API, which is the one thing the watch genuinely does
better.

**Android.** Wear OS, with the Data Layer API: messages, data items (which
sync and persist) and capabilities (which say what the other node can do).
Tiles rather than complications, and Glance for building them. There is no
exact equivalent of `updateApplicationContext`, and data items are a
synchronised store rather than a send.

The models differ enough that a shared design is a shared diagram, not shared
code.

## Declare these

| Apple | Android |
| --- | --- |
| a watchOS target, paired by bundle identifier | `com.google.android.gms.wearable` or `androidx.wear`, and the watch hardware feature |
| `HealthKit` entitlement if a workout session runs | health permissions if records are read |

APEX detects `apple.watch-connectivity` and `android.wear`. It does not read a
watch target's own configuration, and it has executed no watchOS or Wear OS
code — nothing in an APEX report is evidence that a watch app runs.

## Ownership

Two devices, two clocks, and **a message whose claimed sender is not
authenticated by the transport.** That is the whole problem:

1. **Every message carries the account it is about,** and the receiver compares
   it with its own signed-in account before acting. A watch and a phone can be
   signed into different accounts, briefly or for a long time.
2. **A message's claimed owner is a claim.** The transport establishes that the
   paired device sent it, not that the user it names authorized it. Treat it
   the way you would a request body.
3. **Generations, not timestamps.** The two devices do not share a clock, so
   ordering by timestamp is wrong. A monotonic generation per logical state is
   the mechanism: higher wins, and an older generation is discarded rather than
   applied.
4. **Duplicates are normal.** Queued delivery can deliver twice; a reconnect
   can replay. Every state-changing message is idempotent.
5. **Handover has an owner.** A workout started on the watch and continued on
   the phone is one session with one owner at a time, transferred explicitly.
6. **Sign-out propagates.** A watch still showing an account's data after the
   phone signed out is the same defect as the widget case, on a device the user
   is wearing.

## What fails

- **The devices are not reachable.** Not an error: a state. Queued delivery
  exists for it.
- **A message arrives twice.**
- **A stale message arrives after a newer one** — the ordering defect that
  timestamps cause.
- **The watch is signed into a different account**, or none.
- **A session is active on both devices.**
- **The watch app was never installed,** or was removed.
- **A transfer completes after the session it belonged to ended.**
- **The paired phone's session expired** while the watch kept working.

## Privacy

A watch is worn, visible to anyone standing next to the user, and often
unlocked by wrist detection. Everything a widget's privacy section says applies
more sharply. Health data on a wearable is the most sensitive combination in
this document: see the [health playbook](health.md).

Never send more than the watch needs. A watch that holds a full record set is a
second copy of the user's data on a device with a weaker lock.

## Performance

Every message costs radio time and battery on both devices, and the watch's
budget is far smaller. Latest-state-wins beats a stream of deltas; a file
transfer beats a hundred messages. A watch app that polls is a watch app that
drains.

## What APEX can verify portably

The ownership engine was designed for exactly this shape:

| Failure | Invariant |
| --- | --- |
| a stale message overwrites current state | `ownership.stale-generation` |
| both devices hold one session | `ownership.exclusive-overlap` |
| the owner changed with no transfer | `ownership.owner-change-without-transfer` |
| a resource is never released | `ownership.release-missing` |
| a message is applied twice | `lifecycle.duplicate-completion` |
| a transfer completes after cancellation | `lifecycle.completion-after-cancellation` |
| the watch acted with no grant or after withdrawal | `authorization.use-without-grant`, `authorization.use-after-revocation` |
| the message's account is not the grant's | `authorization.grant-owner-mismatch` |

Two things to note. **A clock-domain split is inconclusive, not satisfied:** if
the watch's and the phone's events are recorded on different clocks, APEX
refuses to order them rather than guessing, because nothing establishes an
ordering between two clocks. That refusal is the correct answer and it is why
generations matter. And **APEX does not authenticate a claimed owner** — it
compares the identifiers it was given, hashed, and reports that they differ.

## What needs a device

All of it. Reachability, queued delivery, pairing, the watch's own lifecycle,
wrist detection, battery cost, and what a watch does when the phone is off.

## Physical device requirements

A paired watch and phone, both real. The Apple watchOS simulator pairs with the
iOS simulator and gets connectivity roughly right, but not reachability
transitions, not battery, and not wrist detection. Wear OS emulators pair with
an Android emulator or a real phone and are better for the Data Layer, still
not for power. The cases worth the hardware are: phone off, watch out of range
and returning, and two accounts.
