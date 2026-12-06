# Background synchronization

## When this is the right choice

When work must finish even if the user leaves: uploading what they just made,
reconciling local changes with a server, downloading what they will want next.
Not for keeping a UI fresh — that is a refresh on foreground — and not for
anything that must happen at a particular time, because no mobile OS promises
one.

## What each platform offers

**Apple.** `BGAppRefreshTask` for short opportunistic refreshes and
`BGProcessingTask` for longer work that can wait for charging; both need their
identifiers listed in `BGTaskSchedulerPermittedIdentifiers` and the matching
`UIBackgroundModes`. A silent remote notification can wake the app. `URLSession`
background configuration continues transfers after the app is gone, which is
the only genuinely durable mechanism of the three.

**Android.** WorkManager, which has no Apple equivalent: durable, constrained,
chainable work that survives process death and reboot, with its own retry and
backoff. A foreground service for work the user should see, with a mandatory
notification and a declared type since the platform started requiring one.

The asymmetry is large. WorkManager gives guarantees Apple does not offer;
Apple's scheduler gives opportunistic slots WorkManager does not model. A design
written for one and ported to the other is usually wrong in both.

## Declare these

| Apple | Android |
| --- | --- |
| `UIBackgroundModes` with `processing` and/or `fetch` | `FOREGROUND_SERVICE` plus the typed permission |
| `BGTaskSchedulerPermittedIdentifiers` listing every identifier | a `service` with `android:foregroundServiceType` |
| `remote-notification` for silent pushes | WorkManager needs no manifest entry of its own |

APEX detects `apple.background-tasks`, `android.workmanager` and
`android.foreground-service`. An identifier registered in code but absent from
`BGTaskSchedulerPermittedIdentifiers` will never run, and that mismatch is
exactly what `requireConfigurationEvidence: true` makes visible.

## Ownership

Background work is **work queued by an account and run later, possibly after
that account is gone.** Every item in the queue carries its account, and the
worker re-checks before it writes:

1. **The job carries the account it was enqueued for.** Not a reference to
   "the current user".
2. **The worker refuses when the account has changed,** rather than writing
   under whoever is signed in now.
3. **Checkpoints are ordered and account-scoped.** A checkpoint written by an
   interrupted sync must not be read by a sync for another account, and an
   older checkpoint must never replace a newer one.
4. **Work is idempotent, keyed by the item rather than the attempt.** Retries
   are the normal case, not the exception.
5. **Cancellation is checked before every commit.** A worker told to stop and
   then committing is the characteristic defect of this shape.

## What fails

- **The task never runs.** The OS decided not to. This is not an error and
  there is no callback.
- **The task is killed mid-write.** Expiry, a low-memory kill, the user force
  quitting, a reboot.
- **The retry runs twice.** Either because the first attempt succeeded
  invisibly, or because two schedulers both had the job.
- **The account switched** between enqueue and execution.
- **The session expired** between enqueue and execution, so the work has no
  credentials.
- **A constraint never becomes true** — the device is never on an unmetered
  network, never charging.
- **The checkpoint is corrupt or partial.**
- **A cancelled job commits anyway.**

Every one of those is a state the product has to have an answer for. "It
usually works" is the absence of an answer.

## Privacy

Background work is where data leaves the device without anyone watching, which
makes it the easiest place to leak. Two rules: sync only what the user
consented to sync, and never log the payload. A sync log containing an account
identifier and a record body is personal data at rest, in a file nobody
reviews.

Health and location data make this sharper — see the
[health playbook](health.md) — because consent there is per-type and can be
withdrawn between the enqueue and the run.

## Performance

The budget is the constraint, not the clock. An app that wakes often and does
little is woken less; an app that overruns its slot is killed and penalised.
Batch, checkpoint, and do the smallest useful unit per wake. On Android,
WorkManager's exponential backoff means a failing job punishes itself, so a
failure that is not retryable must be reported as failed rather than retried.

APEX measures none of this. Every figure APEX could produce is a host-process
measurement and nothing about a background budget on a device
([ADR 0015](../../decisions/0015-host-process-measurement-boundary.md)).

## What APEX can verify portably

This is the shape APEX's lifecycle engine was built for, and the invariants
map one-to-one onto the failures above:

| Failure | Invariant |
| --- | --- |
| a cancelled job commits | `lifecycle.completion-after-cancellation` |
| a job completes twice | `lifecycle.duplicate-completion` |
| a job never finishes | `lifecycle.operation-terminal-missing` |
| a stale attempt overwrites a newer one | `ownership.stale-generation` |
| two attempts hold one resource at once | `ownership.exclusive-overlap` |
| a resource is never released | `ownership.release-missing` |
| the account changed under a resource | `ownership.owner-change-without-transfer` |
| the work ran with no grant, or after one was withdrawn | `authorization.use-without-grant`, `authorization.use-after-revocation` |
| one account's grant was spent for another | `authorization.grant-owner-mismatch` |

Plus the capability declaration: that the identifiers are permitted in
`Info.plist` rather than only registered in code.

**APEX does not claim the OS guarantees a schedule.** It evaluates what the
application recorded about work it actually did.

## What needs a device

Whether the task is ever scheduled, how long the slot is, what the OS does
under low power mode or Doze, whether a transfer survives a force quit, and
what happens on reboot. None of it is observable from a repository.

## Physical device requirements

Apple's background task scheduler can be triggered manually from a debugger on
a real device, which is the only practical way to exercise the handler; the
simulator does not schedule. Android has `adb shell cmd jobscheduler` and
WorkManager's own test utilities, and Doze can be forced with
`adb shell dumpsys deviceidle force-idle`. The interrupted-write case needs a
real kill (`adb shell am force-stop`, or force-quitting on device) rather than
a debugger stop, because a debugger stop is not what the OS does.
