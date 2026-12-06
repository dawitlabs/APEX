# Widgets and Live Activities

## When this is the right choice

When a small, current piece of information is worth seeing without opening the
app: next event, remaining budget, current score, a session in progress. A
widget is a glance, not a screen — if it needs interaction beyond one tap, it
is an app.

A Live Activity (Apple) or an ongoing foreground notification (Android) is the
right shape only while something is genuinely in progress and bounded: a
delivery, a workout, a timer. It ends.

## What each platform offers

**Apple.** WidgetKit, running in a separate process, rendering a SwiftUI
timeline the system asks for in advance and refreshes on its own schedule.
`ActivityKit` for Live Activities, which appear on the lock screen and in the
Dynamic Island and are updated by push or locally. Data crosses from the app
through an App Group container or a shared keychain, and nothing else.

**Android.** App widgets through `RemoteViews`, or Glance, which gives a
Compose-style API that still renders through `RemoteViews` underneath — so the
view vocabulary is the limit, not the API. There is no Live Activity: an
ongoing foreground service with a notification is the closest shape, and it
behaves differently in every way that matters to a designer.

Treating a Live Activity and a foreground-service notification as the same
feature is the characteristic mistake here. One is a system-rendered surface
with its own layout; the other is your notification with a persistent flag.

## Declare these

| Apple | Android |
| --- | --- |
| `com.apple.security.application-groups` entitlement, shared with the extension | an `appwidget-provider` receiver with an `APPWIDGET_UPDATE` intent filter |
| `NSSupportsLiveActivities` in `Info.plist` | `FOREGROUND_SERVICE` plus a typed `FOREGROUND_SERVICE_*` permission |
| a widget extension target | a widget info XML with sizes and an update period |

APEX detects `apple.widgetkit`, `apple.activitykit`, `apple.app-groups`,
`android.app-widgets`, `android.glance` and `android.foreground-service`. It
does not read the widget extension's own target configuration, its supported
families or its timeline provider, and it cannot tell whether the app group the
extension needs is the one the app writes to.

## Ownership

A widget is a **separate process that cannot read your memory.** Everything it
shows came from a shared container, which means:

1. **The shared container is account-scoped.** Write the account identifier
   beside the data, and have the widget refuse to render data whose account is
   not the current one.
2. **Sign-out reloads every timeline.** A widget showing one account's content
   after a sign-out shows it to the next person who picks up the phone. This is
   the single most common widget privacy defect and it is invisible in testing
   unless you sign out deliberately.
3. **A Live Activity has an owner and an end.** It must be ended on sign-out,
   on completion, and on the activity becoming meaningless — not left to its
   stale-dating.
4. **The widget cannot authenticate.** It renders what it was given. Anything
   it must not show must not be in the container.

## What fails

- **The timeline is stale.** The system decides when to refresh; your interval
  is a hint. Every widget needs a design for "this data is older than you
  think", and a timestamp is usually the honest answer.
- **The app was force-quit.** The widget still renders, from the container.
- **The container is empty** — first install, after a reinstall, after a data
  migration.
- **The user signed out** and the timeline was not reloaded.
- **A Live Activity outlives its event**, or is never ended.
- **The widget is on a locked screen** showing something private.
- **Dark mode, every widget size, and a very large Dynamic Type setting.** A
  widget has no scroll view: text that does not fit is text that is gone.

## Privacy

A widget is visible on a locked device, so its content is readable without
authentication. That single fact decides the design: a widget shows what the
user would accept a stranger seeing, and a redacted placeholder for everything
else. Apple provides a privacy-sensitive redaction mechanism for the lock
screen; relying on it rather than on your own judgment is a mistake, because
the user may have chosen to show content on the lock screen.

## Performance

A widget's refresh budget is shared across every widget the user has, and an
app that refreshes greedily is refreshed less. The timeline provider runs under
a time limit in a memory-constrained process, so it reads a prepared value from
the container rather than computing one — any network call in a timeline
provider is a design error.

## What APEX can verify portably

- The capability and its entitlement are declared, not merely imported.
- `NSSupportsLiveActivities` is actually in `Info.plist`, which is the
  difference between importing `ActivityKit` and shipping a Live Activity:
  declare it `required` with `requireConfigurationEvidence: true`.
- **That a widget's shared resource is released on sign-out**, as a resource
  contract with `ownerScope: "account"` and `requireReleaseWithinScenario`:
  `ownership.release-missing` is the sign-out defect above, and
  `ownership.owner-change-without-transfer` is the account-switch version of
  it.
- **That a Live Activity ends**, as an operation contract with
  `requireTerminalEvent`: `lifecycle.operation-terminal-missing`.
- **That a stale update does not overwrite a newer one**, with
  `ownership.stale-generation`.

## What needs a device

Everything visual. Widget sizes, the Dynamic Island, lock-screen rendering,
StandBy, the launcher's own sizing, what a muted or restricted system does to
your refresh, and whether the extension can actually read the container.

## Physical device requirements

Live Activities and the Dynamic Island need a real device with the hardware;
the simulator approximates both. Lock-screen behaviour needs a locked device,
which is awkward to script and is exactly where the privacy defects are.
Android widget resizing and launcher behaviour vary by launcher, so at least
one non-stock launcher is worth checking. The sign-out case needs two accounts
and the patience to actually sign out, which is why it so often ships broken.
