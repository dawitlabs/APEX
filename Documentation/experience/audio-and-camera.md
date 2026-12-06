# Audio and camera

## What APEX will not do

It does not access the camera, the microphone, or any recording. It opens no
capture device, requests no permission, and reads no media file. The only file
it opens in this path is the trace.

It also does not modify your application's permissions, entitlements or
manifest. Nothing in APEX writes to a project it is verifying.

If you want a session's lifecycle verified, the application records events about
sessions it opened itself, and APEX reads those.

## Sessions are resources

An audio session, a capture session and a microphone are all resources in the
trace: `resource.acquired`, `resource.released`, `resource.transferred`, each
with an owner. Nothing about them is special-cased, which means they get the
ownership invariants for free:

```json
"resources": [
  { "resources": "audio-session", "exclusive": true, "requireReleaseWithinScenario": true },
  { "resources": "capture-session", "exclusive": true, "requireReleaseWithinScenario": true }
]
```

- **`ownership.exclusive-overlap`** — two holders at once.
- **`ownership.release-missing`** — acquired inside the scenario and never
  released. On a capture session this is the defect that leaves the camera light
  on; on an audio session it is what stops the next sound playing.
- **`ownership.owner-change-without-transfer`** — the holder changed with no
  `resource.transferred` between.

## Exclusivity is only enforced where it is declared

This is worth stating plainly because the opposite assumption is tempting.
Audio mixing is normal and correct:

- A video playing under background music.
- A UI sound over a media clip.
- A voice note recording while a notification chimes.
- Two players cross-fading between tracks.

A tool that reported each of those as a conflict would be reporting correct
behaviour as broken, and the project would stop reading its output. So
`exclusive` is opt-in, per resource pattern, and a project that mixes
deliberately simply does not declare it — or declares it on the one session
that genuinely must be sole, and not on the others.

The same applies to capture: a simultaneous front and back capture is a feature
on hardware that supports it.

## What an event does not establish

A `resource.acquired` on an audio session is the application saying it asked
for one. It is not proof that:

- the session was granted;
- a sound was audible;
- the output route was what the application expected;
- the user had not muted the device;
- a frame of video was captured.

APEX has no audio output and no camera. The invariants above are about the
application's own bookkeeping, which is where the lifecycle bugs live, and the
report says nothing about the physical result.

## Permissions

A permission prompt and its answer can be recorded as events if you want the
flow verified — `visibility.changed`, `operation.started`, an
`operation.failed` with a `failureReason` — but APEX does not read your
`Info.plist`, your manifest, or your entitlements for this purpose, and does not
check whether a declared permission matches a used API. That would be source
analysis of a kind [ADR 0013](../decisions/0013-lexical-source-analysis-boundary.md)
rules out, and a wrong answer there is worse than none.

## Fixtures

Every fixture in this repository is synthetic or hand-written. No recording, no
captured audio, no photograph, and no commercial user data of any kind is in
the repository or in any test. The generated traces come from
`apex experience synthesize`, which invents integers.
