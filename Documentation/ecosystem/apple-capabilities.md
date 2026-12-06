# Apple platform capabilities

What APEX can detect in a Swift project's sources and configuration documents, and what each capability needs before it works on a device.

21 capabilities. This page is a summary; `apex ecosystem list --verbose` prints the whole descriptor, including every lifecycle risk, privacy risk, verification step and limitation, and it is generated from the build rather than from this file.

## What detects each one

| Capability | Purpose | Detected from |
| --- | --- | --- |
| [`apple.app-intents`](#appleapp-intents) | Exposes an application's actions to the system so Siri, Shortcuts, Spotlight and the Action button can run them without the app being open. | source import `AppIntents` |
| [`apple.siri-shortcuts`](#applesiri-shortcuts) | Donates user activities and intents so the system can suggest and replay them, and so a shortcut can chain an application's actions. | source import `Intents`, source import `IntentsUI`, info plist key `NSUserActivityTypes`, info plist key `INIntentsSupported` |
| [`apple.core-spotlight`](#applecore-spotlight) | Indexes an application's own content so the system search can find it and deep link back into the app. | source import `CoreSpotlight` |
| [`apple.widgetkit`](#applewidgetkit) | Renders timeline-driven widgets on the home screen, lock screen and in StandBy, in a separate process from the application. | source import `WidgetKit` |
| [`apple.activitykit`](#appleactivitykit) | Presents ongoing, updatable state on the lock screen and in the Dynamic Island for the duration of a real-world activity. | source import `ActivityKit`, info plist key `NSSupportsLiveActivities` |
| [`apple.user-notifications`](#appleuser-notifications) | Requests authorization for, schedules, receives and acts on local and remote notifications. | source import `UserNotifications`, source import `UserNotificationsUI`, info plist key `UIBackgroundModes`, entitlement key `aps-environment` |
| [`apple.background-tasks`](#applebackground-tasks) | Schedules deferred refresh and processing work the system runs when it chooses to. | source import `BackgroundTasks`, info plist key `BGTaskSchedulerPermittedIdentifiers`, info plist key `UIBackgroundModes` |
| [`apple.healthkit`](#applehealthkit) | Reads and writes the user's health and fitness records in the system's own store, with per-type authorization. | source import `HealthKit`, source import `HealthKitUI`, info plist key `NSHealthShareUsageDescription`, info plist key `NSHealthUpdateUsageDescription`, entitlement key `com.apple.developer.healthkit`, privacy manifest key `NSPrivacyTrackingDomains` |
| [`apple.watch-connectivity`](#applewatch-connectivity) | Exchanges messages, application context and files between an iOS application and its watchOS counterpart. | source import `WatchConnectivity` |
| [`apple.keychain`](#applekeychain) | Stores credentials and secrets in the system keychain, optionally shared across an access group or synchronized through iCloud. | source import `Security`, entitlement key `keychain-access-groups` |
| [`apple.local-authentication`](#applelocal-authentication) | Asks the device to authenticate the user with Face ID, Touch ID or the passcode before a protected action. | source import `LocalAuthentication`, info plist key `NSFaceIDUsageDescription` |
| [`apple.authentication-services`](#appleauthentication-services) | Runs Sign in with Apple, web authentication sessions, passkeys and the credential autofill extension point. | source import `AuthenticationServices`, entitlement key `com.apple.developer.applesignin`, entitlement key `com.apple.developer.authentication-services.autofill-credential-provider` |
| [`apple.associated-domains`](#appleassociated-domains) | Claims web domains so an https link opens the application instead of Safari, and so passkeys and shared credentials are scoped to the right site. One descriptor, because the entitlement is the only thing a repository can show for either. | entitlement key `com.apple.developer.associated-domains` |
| [`apple.app-groups`](#appleapp-groups) | Shares a container and user defaults between an application and its extensions, which is how widgets, notification services and share extensions see the app's data. | entitlement key `com.apple.security.application-groups` |
| [`apple.avfoundation`](#appleavfoundation) | Captures, composes and plays audio and video, and owns the application's audio session. | source import `AVFoundation`, source import `AVKit`, info plist key `NSCameraUsageDescription`, info plist key `NSMicrophoneUsageDescription` |
| [`apple.core-location`](#applecore-location) | Reads the device's location, monitors regions, and delivers significant-change and visit updates. | source import `CoreLocation`, info plist key `NSLocationWhenInUseUsageDescription`, info plist key `NSLocationAlwaysAndWhenInUseUsageDescription`, info plist key `NSLocationTemporaryUsageDescriptionDictionary` |
| [`apple.mapkit`](#applemapkit) | Displays maps, annotations, overlays and directions. | source import `MapKit`, source import `MapKitJS` |
| [`apple.storekit`](#applestorekit) | Sells products, manages subscriptions, and reads the current entitlement state from the App Store. | source import `StoreKit`, source import `StoreKitTest` |
| [`apple.core-ml`](#applecore-ml) | Runs a compiled model on the device's CPU, GPU or Neural Engine. | source import `CoreML`, source import `CreateML` |
| [`apple.vision`](#applevision) | Runs image and video analysis requests: detection, recognition, tracking and segmentation. | source import `Vision` |
| [`apple.natural-language`](#applenatural-language) | Tokenizes, tags, embeds and classifies text on the device. | source import `NaturalLanguage` |

## What each one needs declared

| Capability | Entitlements | Authorization |
| --- | --- | --- |
| `apple.app-intents` | — | — |
| `apple.siri-shortcuts` | — | `Siri (NSSiriUsageDescription)` |
| `apple.core-spotlight` | — | — |
| `apple.widgetkit` | `com.apple.security.application-groups` | — |
| `apple.activitykit` | — | — |
| `apple.user-notifications` | `aps-environment` | `Notifications (requested at runtime)` |
| `apple.background-tasks` | — | — |
| `apple.healthkit` | `com.apple.developer.healthkit` | `Health share (NSHealthShareUsageDescription)`, `Health update (NSHealthUpdateUsageDescription)` |
| `apple.watch-connectivity` | — | — |
| `apple.keychain` | `keychain-access-groups` | — |
| `apple.local-authentication` | — | `Face ID (NSFaceIDUsageDescription)` |
| `apple.authentication-services` | `com.apple.developer.applesignin` | — |
| `apple.associated-domains` | `com.apple.developer.associated-domains` | — |
| `apple.app-groups` | `com.apple.security.application-groups` | — |
| `apple.avfoundation` | — | `Camera (NSCameraUsageDescription)`, `Microphone (NSMicrophoneUsageDescription)` |
| `apple.core-location` | — | `Location when in use (NSLocationWhenInUseUsageDescription)`, `Location always (NSLocationAlwaysAndWhenInUseUsageDescription)` |
| `apple.mapkit` | — | — |
| `apple.storekit` | — | — |
| `apple.core-ml` | — | — |
| `apple.vision` | — | — |
| `apple.natural-language` | — | — |

A declaration here is what the capability needs, not what the
project has. Whether the signed product carries an entitlement, and
whether a user granted a permission, are two of the seven levels APEX
cannot reach ([limitations](limitations.md)).

## The capabilities

### apple.app-intents

**App Intents** — Exposes an application's actions to the system so Siri, Shortcuts, Spotlight and the Action button can run them without the app being open.

Lifecycle:

- An intent runs in an extension process with its own lifetime. State the main app holds in memory is not there.
- A donated intent outlives the data it refers to, so an intent whose parameter no longer resolves must fail rather than act on the wrong record.

Privacy:

- An intent's parameter values and its dialog reach the system and may be shown on a locked device, so an intent must not place private content in its response.

Needs a device:

- Run each intent from Shortcuts on a device, including with the app never launched, and confirm the parameter resolution and the dialog.
- Run the intent with the device locked, and confirm it either requires authentication or reveals nothing private.

Reference: <https://developer.apple.com/documentation/appintents>

### apple.siri-shortcuts

**Siri and Shortcuts** — Donates user activities and intents so the system can suggest and replay them, and so a shortcut can chain an application's actions.

Lifecycle:

- A donated activity can be replayed long after the state it describes is gone. Restoring one must validate the target before navigating.
- A shortcut can run while the app is already in another state, so a handler cannot assume it starts from the root.

Privacy:

- A donated activity's title and user info are indexed by the system and can appear in Spotlight and on other devices through Handoff.

Needs a device:

- Donate an activity, kill the app, and restore it from Siri Suggestions on a device.
- Run the shortcut while signed in as a different account and confirm it does not reach the first account's data.

Reference: <https://developer.apple.com/documentation/sirikit>

### apple.core-spotlight

**Core Spotlight** — Indexes an application's own content so the system search can find it and deep link back into the app.

Lifecycle:

- An index entry outlives the record it points at unless deletion is mirrored into the index, which is the usual cause of a search result that opens an empty screen.
- Reindexing on every launch is the common performance defect; the index is persistent and expects incremental updates.

Privacy:

- Indexed attributes leave the application's sandbox and are searchable by anyone holding the unlocked device, so private content must be excluded or indexed only in the protected domain.
- Signing out must delete the signed-out account's index entries, or the next user can search them.

Needs a device:

- Index a record, delete it, and confirm the search result disappears on a device.
- Sign out and confirm nothing from the previous account is still searchable.

Reference: <https://developer.apple.com/documentation/corespotlight>

### apple.widgetkit

**WidgetKit** — Renders timeline-driven widgets on the home screen, lock screen and in StandBy, in a separate process from the application.

Lifecycle:

- A widget process cannot read the app's in-memory state and cannot reach a keychain item or container the app did not share with it.
- The system decides when a timeline is refreshed. Code that assumes a refresh interval will display stale data.
- A widget showing one account's data must be reloaded on sign-out, or it keeps showing it to the next user.

Privacy:

- A widget is visible on a locked device, so anything it renders is readable without authentication.

Needs a device:

- Add the widget, sign out in the app, and confirm on a device that the widget no longer shows the previous account's content.
- Confirm the widget renders from the shared container with the app force-quit.

Reference: <https://developer.apple.com/documentation/widgetkit>

### apple.activitykit

**ActivityKit (Live Activities)** — Presents ongoing, updatable state on the lock screen and in the Dynamic Island for the duration of a real-world activity.

Lifecycle:

- Updates arrive out of order. An update carrying an older generation than the state already presented must be dropped, not applied.
- An activity that has ended must refuse further updates; a late update to a finished activity is the characteristic defect.
- The system ends an activity on its own schedule, so the application cannot assume it is still live.
- An activity belonging to one account must be ended on sign-out and on account switch.

Privacy:

- A Live Activity is rendered on a locked device and in the Dynamic Island, so its content is readable by anyone holding the phone.
- Remote updates are delivered through push, so the payload reaches Apple's servers.

Needs a device:

- Start an activity, send an out-of-order update, and confirm on a device that the older one is not displayed.
- End the activity and confirm a later update is refused.

Reference: <https://developer.apple.com/documentation/activitykit>

### apple.user-notifications

**UserNotifications** — Requests authorization for, schedules, receives and acts on local and remote notifications.

Lifecycle:

- A notification can be delivered more than once. An action handler that is not idempotent will duplicate whatever it does.
- A notification tapped after sign-out, or after the account switched, must not route the new session to the old account's content.
- An action on an expired notification must not commit protected state.
- Authorization can be revoked in Settings at any time while the application is running.

Privacy:

- A notification body is displayed on a locked device by default and passes through Apple's push service.
- A device token identifies an installation and must be unregistered on sign-out, or the next payload reaches the wrong user.

Needs a device:

- Deliver the same notification twice on a device and confirm the action runs once.
- Sign out, deliver a notification for the signed-out account, tap it, and confirm no private screen opens.
- Revoke notification authorization in Settings while the app runs, and confirm the app re-reads the setting.

Reference: <https://developer.apple.com/documentation/usernotifications>

### apple.background-tasks

**BackgroundTasks** — Schedules deferred refresh and processing work the system runs when it chooses to.

Lifecycle:

- The system guarantees no schedule at all. Work that must happen at a time cannot be built on this.
- A task is given an expiration handler and may be cut off mid-way, so partial work must be checkpointed or discarded atomically.
- A task that was cancelled must not later commit its result.
- A task scheduled under one account can run after the account switched; it must re-check ownership before writing.

Privacy:

- Background work runs unattended, so a failure path that logs request or response content leaks it without anybody watching.

Needs a device:

- Trigger the task through the debugger's launch mechanism on a device, let the expiration handler fire, and confirm no half-written state survives.
- Cancel the task and confirm it does not commit.

Reference: <https://developer.apple.com/documentation/backgroundtasks>

### apple.healthkit

**HealthKit** — Reads and writes the user's health and fitness records in the system's own store, with per-type authorization.

Lifecycle:

- Read and write authorization are separate and granted per data type. Holding one says nothing about the other.
- The platform deliberately does not tell an application that read authorization was denied, so an empty result and a refusal are indistinguishable. Code that treats no samples as no data is wrong.
- Imported samples must be deduplicated by their own identity; re-running a sync without that duplicates the user's records.
- A sync checkpoint must be account-scoped, or switching accounts replays one person's health data into another's.

Privacy:

- Health records are special-category personal data. They must not be logged, must not leave the device without explicit consent, and must be deleted when the user asks.
- Revocation is silent: the application must re-check authorization rather than cache a grant.

Needs a device:

- On a device, grant read for one type only, and confirm the application does not claim the others.
- Revoke authorization in the Health app and confirm the application stops reading and says so.
- Run the same sync twice and confirm no sample is duplicated.

Reference: <https://developer.apple.com/documentation/healthkit>

### apple.watch-connectivity

**WatchConnectivity** — Exchanges messages, application context and files between an iOS application and its watchOS counterpart.

Lifecycle:

- Messages arrive out of order and can be delivered more than once, so a receiver must carry its own generation and deduplication.
- The counterpart's claimed owner is whatever the sender put in the payload. It is not independently authenticated by the transport.
- A session can be interrupted and resumed, so transferred state must be idempotent.
- A watch still holding a signed-out account's context is the characteristic cleanup defect.

Privacy:

- Application context is persisted on the paired device, so signing out on the phone must clear it on the watch.

Needs a device:

- Send the same message twice from a real watch and confirm the phone acts once.
- Sign out on the phone and confirm the watch no longer shows the previous account's data.

Reference: <https://developer.apple.com/documentation/watchconnectivity>

### apple.keychain

**Keychain Services** — Stores credentials and secrets in the system keychain, optionally shared across an access group or synchronized through iCloud.

Lifecycle:

- A keychain item survives application deletion on some platforms and survives sign-out always. Sign-out that does not delete the item leaves the next user holding the previous one's credential.
- An item's accessibility class decides whether an extension or a locked device can read it, and the wrong class is invisible until it fails on a device.

Privacy:

- An item marked synchronizable leaves the device for iCloud. That is a decision about where a secret lives and must be deliberate.

Needs a device:

- Sign out and confirm with a device query that the item is gone.
- Read the item from the extension that needs it, with the device locked, and confirm the accessibility class is right.

Reference: <https://developer.apple.com/documentation/security/keychain_services>

### apple.local-authentication

**LocalAuthentication** — Asks the device to authenticate the user with Face ID, Touch ID or the passcode before a protected action.

Lifecycle:

- A successful local authentication authenticates the device's owner, not a server session. Treating it as a login is the characteristic mistake.
- Biometry can be unavailable, locked out, or changed since enrolment, and each case needs a different answer.
- An authentication result must be bound to the action it authorized, or a second action can ride on the first result.

Privacy:

- No biometric data reaches the application. A policy that stores a 'biometrics enabled' flag per account must not store anything derived from the biometry itself.

Needs a device:

- On a device, fail biometry three times and confirm the fallback and the lockout path.
- Enrol a new face or finger and confirm the application invalidates whatever it bound to the old enrolment.

Reference: <https://developer.apple.com/documentation/localauthentication>

### apple.authentication-services

**AuthenticationServices** — Runs Sign in with Apple, web authentication sessions, passkeys and the credential autofill extension point.

Lifecycle:

- A credential can be revoked outside the application, so a stored identity token is not a live session.
- Passkey registration is bound to a relying party identifier that must match the associated domain, and a mismatch fails only on a device.
- A sign-in completing after the user started a different sign-in must not overwrite the newer session.

Privacy:

- Sign in with Apple may return a private relay address; treating it as a reachable mailbox without saying so misleads the user.
- The user identifier is stable per team, so it is an identifier to protect rather than a public key.

Needs a device:

- Revoke the credential in Settings and confirm the application signs the user out.
- Register and use a passkey on a device, against the real associated domain.

Reference: <https://developer.apple.com/documentation/authenticationservices>

### apple.associated-domains

**Associated domains and universal links** — Claims web domains so an https link opens the application instead of Safari, and so passkeys and shared credentials are scoped to the right site. One descriptor, because the entitlement is the only thing a repository can show for either.

Lifecycle:

- A link can arrive before the application has a session, so every route must decide what an unauthenticated arrival sees rather than assuming one.
- A link to a resource the current account does not own must not render it, and must not reveal that it exists.
- The association is fetched by the system from the domain; a deployment that changes the site file silently breaks every link.

Privacy:

- A link's path and query reach the application and often get logged. A token or an identifier in a link must not be written to a log.

Needs a device:

- Open each link form on a device from Notes and from Safari, signed out, and confirm the authentication gate.
- Open a link for a resource owned by another account and confirm it is refused.
- Confirm the apple-app-site-association file the domain serves matches the entitlement.

Reference: <https://developer.apple.com/documentation/xcode/supporting-associated-domains>

### apple.app-groups

**App Groups** — Shares a container and user defaults between an application and its extensions, which is how widgets, notification services and share extensions see the app's data.

Lifecycle:

- Two processes write the same container concurrently. A file format with no atomic write and no coordination corrupts under exactly this.
- An extension holding a stale copy of the app's shared state is the usual reason a widget disagrees with the app.
- The group container is not cleared on sign-out unless something clears it.

Privacy:

- Everything in the shared container is readable by every member of the group, including extensions that may be visible on a locked device.

Needs a device:

- Write from the app and read from the extension on a device, with the app force-quit.
- Sign out and confirm the container holds nothing from the previous account.

Reference: <https://developer.apple.com/documentation/xcode/configuring-app-groups>

### apple.avfoundation

**AVFoundation** — Captures, composes and plays audio and video, and owns the application's audio session.

Lifecycle:

- A capture or playback session holds scarce hardware. Two sessions overlapping, or one retained while the view is gone, is the characteristic resource defect.
- A readiness callback for an item the user has already replaced must not start playback.
- An audio session is process-wide, so one feature's configuration affects every other.

Privacy:

- Camera and microphone access is the most sensitive permission most applications ask for. An indicator shows while it is active, and a session left running after the feature closed is visible to the user as a bug and a breach.

Needs a device:

- On a device, interrupt capture with a phone call and confirm the session recovers or fails cleanly.
- Leave the screen and confirm the capture session and its hardware are released.

Reference: <https://developer.apple.com/documentation/avfoundation>

### apple.core-location

**Core Location** — Reads the device's location, monitors regions, and delivers significant-change and visit updates.

Lifecycle:

- Authorization has several states and changes while the application runs. A cached grant is wrong by the next launch.
- Reduced accuracy is a distinct state from denied, and code that treats a coarse fix as a failure breaks for every user who chose it.
- Background delivery relaunches the application into a state nothing else set up.

Privacy:

- A location trail is among the most re-identifying data an application can hold. Storing it at full precision, or logging it at all, is a privacy decision that needs stating.
- Asking for always-on authorization when when-in-use would do is the most common over-collection in this area.

Needs a device:

- On a device, grant reduced accuracy only and confirm the feature still works.
- Downgrade the authorization while the application runs and confirm it reacts.

Reference: <https://developer.apple.com/documentation/corelocation>

### apple.mapkit

**MapKit** — Displays maps, annotations, overlays and directions.

Lifecycle:

- A map view holds tile and rendering resources; several live map views on one screen is the usual cause of memory pressure in this area.
- A search or directions request that returns after the user moved on must not move the camera.

Privacy:

- A geocoding or search request sends what the user typed, and often where they are, to Apple.

Needs a device:

- Scroll and rotate on a device while a search is in flight, and confirm the late result does not take the camera.

Reference: <https://developer.apple.com/documentation/mapkit>

### apple.storekit

**StoreKit** — Sells products, manages subscriptions, and reads the current entitlement state from the App Store.

Lifecycle:

- A transaction can arrive at any time, including before the user signs in and after the application was reinstalled. A listener that only runs during a purchase flow loses them.
- A transaction must be finished exactly once, and finishing before the entitlement is durably recorded loses the purchase.
- Entitlement state belongs to the App Store account, not to the application's account. Binding one to the other needs an explicit decision.

Privacy:

- A transaction's identifiers are personal data linked to a payment, and must not be logged.

Needs a device:

- Buy, interrupt the app before finishing the transaction, relaunch, and confirm the entitlement is recovered.
- Run the subscription through a StoreKit test clock, including renewal, billing retry and expiry.

Reference: <https://developer.apple.com/documentation/storekit>

### apple.core-ml

**Core ML** — Runs a compiled model on the device's CPU, GPU or Neural Engine.

Lifecycle:

- Loading a model is expensive and the first inference is far slower than the warm ones. Measuring them together hides both.
- A replaced model invalidates every result derived from the old one; nothing in the framework tells the application that.
- A cancelled inference whose result arrives afterwards must not overwrite a newer one.
- The compute unit the framework chooses is a scheduling decision, not a guarantee, and it changes with thermal state.

Privacy:

- On-device inference keeps the input local only if nothing else in the path sends it. A trace saying inference was local is not proof that no request left the device.

Needs a device:

- Measure load, first inference and warm inference separately on a real device, at a known thermal state.
- Replace the model at runtime and confirm stale results are discarded.

Reference: <https://developer.apple.com/documentation/coreml>

### apple.vision

**Vision** — Runs image and video analysis requests: detection, recognition, tracking and segmentation.

Lifecycle:

- Requests are queued against a handler tied to one image. Reusing a handler across frames is the usual source of results attributed to the wrong frame.
- A result arriving for a frame the user has scrolled past must be discarded, not drawn.

Privacy:

- The images analysed are usually the user's own photos or camera feed. Any derived attribute, such as a face observation, is personal data.

Needs a device:

- Run the request on a device over a real camera feed and confirm late results are dropped.

Reference: <https://developer.apple.com/documentation/vision>

### apple.natural-language

**Natural Language** — Tokenizes, tags, embeds and classifies text on the device.

Lifecycle:

- Language identification on short strings is unreliable, and a wrong identification silently changes every downstream result.
- An embedding model's availability depends on the locale, so a feature must degrade rather than assume one.

Privacy:

- The text analysed is usually the user's own content, so anything derived from it, including a classification, is personal data.

Needs a device:

- Run the feature on a device in each supported locale and confirm the unavailable-model path.

Reference: <https://developer.apple.com/documentation/naturallanguage>

---

Every descriptor above also carries what portable analysis cannot
establish about it, and no minimum OS version, API level or SDK
requirement: APEX states none, for any capability. Run
`apex ecosystem list --verbose` to read both.
