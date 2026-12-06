# Notifications and action routing

## When this is the right choice

When something happens while the user is not looking and they would want to
know: a message, a finished job, a scheduled reminder, a state change caused by
someone else. Not for anything the user can see by opening the app, and not as
a re-engagement mechanism — the permission is spent once.

A local notification needs no server and no account. A remote one needs both,
and the moment it carries data it becomes an authorization problem.

## What each platform offers

**Apple.** `UserNotifications` for scheduling, categories, actions and
delivery; APNs for remote delivery, with the `aps-environment` entitlement
distinguishing development from production. A notification service extension
can modify a payload before display, which is where decryption belongs. A
notification content extension can draw a custom interface. Time-sensitive and
critical interruption levels exist and need their own entitlements.

**Android.** Notification channels, mandatory since the platform made them the
unit of user control: the user mutes a channel, not your app, and a channel's
importance cannot be raised after creation. `POST_NOTIFICATIONS` is a runtime
permission, so a user who has never granted it receives nothing. FCM delivers
remote messages, and a data-only message is handled by your service while a
notification message may be displayed by the system without your code running
at all.

They are not symmetric. Apple has no channel concept, Android has no
notification extension, and the two differ in whether your code runs before
display. A design that assumes it can always decrypt a payload before it is
shown is an Apple design.

## Declare these

| Apple | Android |
| --- | --- |
| `aps-environment` entitlement | `POST_NOTIFICATIONS` permission |
| `UIBackgroundModes` → `remote-notification` for silent pushes | an FCM service with the `MESSAGING_EVENT` intent filter |
| notification categories, with action identifiers | notification channels, with importance |

APEX detects all of these as `apple.user-notifications` and
`android.notifications`. Declare the capability `required` with
`requireConfigurationEvidence: true`: an `import UserNotifications` is not a
configured push integration, and that distinction is the whole reason the flag
exists.

## Ownership

A notification is owned by the account it was generated for, and the app that
receives it may be signed into a different one. That is the defect this
playbook exists to prevent, and it has three parts:

1. **The payload carries the account.** Not just a resource id. A notification
   that says "open conversation 41" cannot be routed safely.
2. **The handler compares it with the signed-in account** before rendering
   anything, and refuses rather than redirecting silently.
3. **Sign-out clears pending and delivered notifications,** and the device
   token is invalidated server-side. A delivered notification sitting in the
   shade is readable by whoever picks up the phone.

Deduplication belongs to the same layer. A remote notification can be
delivered more than once; an action can be tapped twice; a retry can replay a
payload. Every action that changes state carries an idempotency key, and the
key belongs to the payload rather than to the tap.

## What fails

- **The permission was never granted, or was revoked.** Everything you send is
  discarded, silently. This is a state, not an error path.
- **The token changed.** Device tokens rotate; a stale one fails quietly at the
  provider.
- **The account signed out between delivery and tap.** The most common
  cross-account leak.
- **The action is tapped twice,** or tapped after the underlying item is gone.
- **The payload is for a resource the user can no longer see** — revoked
  access, deleted item, expired invitation.
- **The app was never launched since install,** so no token exists.
- **A deep link inside the notification bypasses authentication,** which is the
  [deep-link playbook's](deep-links.md) problem arriving by another route.

Each of those is a designed state or a leak. There is no middle.

## Privacy

A notification is rendered on a locked screen by default. Anything in the title
or body is readable by anyone holding the device, so the payload is the wrong
place for a message body, a health value, a balance or a name you would not
show a stranger. On Apple, a service extension can fetch and decrypt content
after delivery, which is how a notification can be both informative and
private; on Android there is no equivalent, so the design has to be
conservative from the start.

Never log a payload. A notification payload is a user identifier, a resource
id and often content, which is three kinds of personal data in one structure.

## Performance

A silent push that wakes the app to sync competes with every other background
budget the OS keeps, and an app that wakes often and does little gets woken
less. The extension that modifies a payload has a hard time limit and is killed
without ceremony: work that cannot finish in it belongs in the app.

## What APEX can verify portably

- The capability is declared and configured, not merely imported:
  `apex ecosystem validate` with `requireConfigurationEvidence`.
- **Authorization routing**, over an interaction trace, with the three
  authorization invariants. The notification action records
  `authorization.used` with the scope it needs and the account it is acting
  for; `authorization.grant-owner-mismatch` catches one account's grant being
  spent for another, and `authorization.use-without-grant` catches a route
  rendering protected state with no session in the scenario.
- **Deduplication and idempotency**, as an operation contract: two
  `operation.completed` events for one `operationID` is
  `lifecycle.duplicate-completion`, and a completion after a cancellation is
  `lifecycle.completion-after-cancellation`.
- **Sign-out cleanup**, as a resource contract with
  `requireReleaseWithinScenario`: a resource acquired under an account and
  never released is `ownership.release-missing`.

## What needs a device

Everything about delivery. Whether a notification arrives, how long it takes,
how it looks on a lock screen, what the system does with a channel the user
muted, whether a category action appears, whether an extension ran before
display, and what happens on a locked device.

## Physical device requirements

An APNs push cannot be delivered to a simulator from the real service, so
remote notifications need a real iOS device with a provisioning profile that
includes push. Android emulators can receive FCM messages with Play services
installed, but the lock-screen and channel-control behaviour that matters is
worth checking on hardware. Two accounts on two devices are needed to test the
cross-account case properly, and that case is the one worth the setup.
