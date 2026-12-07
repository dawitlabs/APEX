# Playbook: a fitness and health application

For a client that records a workout in real time, keeps it while the app is not
in the foreground, writes it to the platform's health store, and reconciles it
with a wearable and a server. Strava and the Apple Fitness app are the quality
reference; none of their code is here, and nothing in this file is derived from
them.

**Read this when** a recording session must survive an hour of the app being
backgrounded, a process death, a flight-mode tunnel and a watch that recorded
the same workout.

**Do not read this for** a step counter that reads yesterday's total. One read,
no session, no ownership: none of this applies.

**Never use real health data in a fixture, a test, a log or a bug report.** Every
example in this playbook and in `Fixtures/ReferenceApplication` is synthetic.

## 1. Product and user requirements

| Requirement | What it means in the client |
| --- | --- |
| The elapsed time is correct | After pauses, after a backgrounded hour, after the device's clock is corrected. |
| A session survives the app dying | Reopening resumes it, or offers a finished session to save. |
| A session recorded offline is not lost | It is persisted locally and uploaded later, exactly once. |
| The same workout is not recorded twice | A watch and a phone that both recorded it produce one activity. |
| Revoking a permission does not corrupt anything | The session continues with less data, or stops and says why. |
| One account's sessions are never another's | Including a session recorded before a switch and uploaded after one. |

## 2. Architecture: session ownership

**One session, owned by a service, not by a screen.** The recording outlives
every view that shows it. On Apple this is an object owned above the view
hierarchy with a background mode; on Android a foreground service with a
notification. A session owned by a view model dies with the view model, and the
user finds out an hour later.

**The store of record is on disk, not in memory.** Every state transition —
started, paused, resumed, each sample batch, finished — is written before it is
acknowledged in the UI. A session held in memory and flushed at the end loses
the whole session when the process dies, which is the single most expensive
failure this product has.

**Append, never rewrite.** Samples go into an append-only log with a monotonic
sequence. A partially written tail is discarded on recovery; a rewritten file
with a half-written header is unrecoverable.

### Monotonic timing

Elapsed time comes from a monotonic clock, never from a wall clock.
`CLOCK_MONOTONIC` on both platforms —
`ProcessInfo.processInfo.systemUptime` or `DispatchTime.now()` on Apple,
`SystemClock.elapsedRealtime()` on Android. A wall clock moves when the network
corrects the device's time, when the user changes a timezone, and across a
daylight-saving boundary, and each of those makes a paused session gain or lose
time. Record both: the monotonic reading drives the duration, the wall clock
timestamps the session for the server, and the trace declares which clock each
event is on. Two events on different clock domains have no established ordering,
and APEX reports an invariant that needs one as inconclusive rather than
satisfied.

`SystemClock.elapsedRealtime()` counts time in deep sleep;
`uptimeMillis()` does not. For a workout the first is correct and the second
silently undercounts a session recorded with the screen off.

### Idempotent imports

Every import — from a watch, from a file, from a retried upload — carries a
client-generated idempotency key, derived from the session rather than from the
request. The server keys on it and the client keys on it. Without one, a retried
upload after a timeout produces two activities, and the user deletes one and
loses the other half the time.

## 3. Native implementation

**Apple.** HealthKit for the store; `HKWorkoutSession` on watchOS, and an
`HKWorkoutBuilder` on iOS for a session the phone recorded. Background execution
needs a declared background mode, and location-based recording needs
`CLLocationManager` with the always-or-when-in-use authorization the product
actually requires. ActivityKit presents the live session on the lock screen and
in the Dynamic Island, and it is a separate process with its own update budget:
treat an update as something that may be dropped. WatchConnectivity for handover,
with the understanding that delivery is not immediate and not guaranteed.

**Android.** Health Connect for the store, through
`androidx.health.connect.client`, with its own per-record-type permissions. A
foreground service of type `health` or `location` for the recording, with a
notification the user can see for the whole session. `FusedLocationProviderClient`
for location; `SensorManager` for heart rate from a paired sensor. Data Layer API
for Wear handover.

**Both.** Permissions are per data type and revocable at any time, including
while recording. Re-check before each write; do not cache the answer for the
session. A write that fails because a permission was withdrawn is an expected
path, and the session must continue with less data rather than end.

## 4. Failure scenarios

- **The process is killed mid-session.** On relaunch: resume, or present a
  finished session to save. Never silently discard.
- **The device sleeps for forty minutes.** Elapsed time must include it, which
  is why the clock choice above matters.
- **The clock is corrected mid-session.** The duration must not change.
- **A permission is revoked mid-session.** Heart rate stops arriving. The
  session continues, the gap is recorded as a gap, and nothing writes a zero.
- **A watch and the phone both recorded it.** One activity, chosen by a stated
  rule, with the other's data merged or discarded explicitly.
- **An upload times out and is retried.** One activity, by idempotency key.
- **The account switches with a session unsynced.** The session belongs to the
  account that recorded it. It uploads under that account or not at all.
- **GPS is unavailable in a tunnel.** The gap is a gap. Distance is not
  interpolated across it unless the product says it is, in writing, in the UI.
- **The health store write succeeds and the server write fails.** The session now
  exists in one place. The reconciliation rule is written down before the
  feature ships.

## 5. Performance and battery

A continuous recording is the most expensive thing a phone does outside of
video. The quantities to name:

- Sample write batch size, and the interval between flushes. One write per
  sample is a battery defect; one write per session is a data-loss defect.
- Location accuracy and distance filter, per activity type. Asking for the
  highest accuracy on a walk is a battery choice nobody made deliberately.
- The live-presentation update interval, against the platform's own budget.
- Recovery time from a cold start with a session in progress.

Battery and thermal figures are device measurements. APEX reports none, and a
host-process measurement is never described as one.

## 6. Security and privacy boundaries

Health data is the most sensitive category this toolkit's playbooks touch.

- **Never log a sample, a heart rate, a route point, a weight or a session id.**
  Not in release, not in debug, not in a crash report, not in an analytics
  event.
- A route is a home address. A session's start point is where the user lives.
  Privacy-zone handling is a product requirement, not a nicety, and it is applied
  before the route leaves the device.
- Both platforms require a privacy declaration naming what is read, what is
  written and why. On Apple that is the usage-description keys and the privacy
  manifest; on Android the Health Connect permission rationale and a privacy
  policy the store checks.
- A declared `processingBoundary` of on-device is a declaration. It is not
  evidence that nothing was transmitted, and APEX never treats it as one.
- Deletion must reach the health store, the local log, the server and the
  wearable. A delete that clears the UI only is the worst kind of privacy bug,
  because the user believes it worked.

## 7. Design-system requirements

The declarations for this shape are in
[Documentation/design/playbooks/fitness-and-health.md](../design/playbooks/fitness-and-health.md):
five component contracts including `chart.trend`'s mandatory `empty` state, the
flow with `permission` and `restoration` in `requiredKinds`, the numeric
legibility requirements, and the warning that screenshot evidence from a real
session is personal data. Use that list; it is not repeated here.

Two things this playbook adds, because they come from the session's lifecycle
rather than from the design system:

- **The save flow is its own flow**: `live → saving → saved | failed | queued
  offline`, with `requiredKinds` naming all four. An hour of recording with no
  declared `failed` path is the worst possible place for an undesigned state.
- **A pause control that is ambiguous about whether the session is running is a
  safety problem at mile twenty**, and never signal recording state by colour
  alone. Which of the two states a control was in is in the trace, not in the
  design document.

## 8. The APEX tools this playbook uses

| Step | Command |
| --- | --- |
| Layering: domain, storage, feature | `apex audit` with an architecture policy |
| Session ownership, clock domains, stale completions | `apex experience validate` |
| Permission grant, revocation and owner match | `apex experience validate`, authorization contract |
| Recovery and commit latency | `apex experience measure`, then `apex benchmark gate` |
| Readout contrast, control states, flow recovery | `apex design audit` |
| HealthKit, Health Connect, background, location, wearable | `apex ecosystem validate` |
| Declared on-device models, if any | `apex intelligence validate` |
| Release evidence | `apex certify gate` |

## 9. Verification methodology

**Scenario `session.record`.** A resource contract on the session with
`exclusive: true`, `ownerScope: account` and `requireReleaseWithinScenario`.
Two sessions overlapping is `ownership.exclusive-overlap`.

**Scenario `session.save`.** An operation contract on `sync-*` with
`ownership: latest_intent` and `requireTerminalEvent`, plus
`requireInteractionTerminalEvent`. A superseded save applied last is
`ownership.stale-generation`. `Fixtures/ReferenceApplication` records exactly
this, and its correction.

**Scenario `session.authorization`.** An authorization contract with all three
clauses. A write after the health permission was revoked is
`authorization.use-after-revocation`, critical. A session uploaded under the
account that did not record it is `authorization.grant-owner-mismatch`,
critical.

**Scenario `session.recover`.** Record a trace from a relaunch with a session on
disk. Declare `requiredMetrics` naming `interaction.commit.latency` from the
relaunch to the session being on screen.

**Clock domains.** Declare the monotonic clock and the wall clock separately in
the trace's `clocks`. An invariant whose events span both is reported
inconclusive, which is the honest answer and is what makes a split-clock bug
visible instead of silently passing.

**Synthetic data only.** `apex experience synthesize` writes a reproducible
trace from a seed. Use it, or hand-write one as the fixture does. Do not record
a real person's workout into a repository.

## 10. What needs a device, and is therefore not verified here

- HealthKit and Health Connect at all. APEX reads an `Info.plist` key and an
  entitlement declaration, which is a configuration declaration and not a
  signed entitlement, not a granted permission, and not a successful write.
- Wearable handover.
- GPS accuracy, sensor sampling, heart-rate fidelity.
- Battery drain over an hour, and thermal throttling.
- Whether a foreground-service notification actually stayed up, and whether the
  OEM's battery manager killed the service anyway — which differs by
  manufacturer and is the single largest source of lost sessions on Android.

## 11. Release readiness

`native_integration_evidence` naming the health, background and location
capabilities; `accessibility_evidence`; `performance_budgets` on recovery and
commit latency; `security_rules` naming the architecture and the authorization
rules; and `physical_device_testing` mandatory for production. A fitness product
certified without a device recording is not certified, and the gate reports the
missing evidence rather than passing with a caveat.

## 12. Limitations of everything above

APEX reads no health record, and must not be pointed at one. A satisfied
authorization clause establishes the application's own account of its
authorization state, internally consistent — never the operating system's actual
grant, which APEX does not read. Nothing here establishes that HealthKit, Health
Connect or any wearable executed: no such toolchain has run on the host this
repository is developed on, and a declaration in a file is not an execution.
