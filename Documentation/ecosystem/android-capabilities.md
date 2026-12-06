# Android platform capabilities

What APEX can detect in a Kotlin project's sources and its source `AndroidManifest.xml`. This is not the Apple page translated: WorkManager, Credential Manager, Health Connect, Glance and AppSearch have no Apple equivalent, and API level, target SDK, device availability and library version stay four separate things.

20 capabilities. This page is a summary; `apex ecosystem list --verbose` prints the whole descriptor, including every lifecycle risk, privacy risk, verification step and limitation, and it is generated from the build rather than from this file.

## What detects each one

| Capability | Purpose | Detected from |
| --- | --- | --- |
| [`android.app-shortcuts`](#androidapp-shortcuts) | Publishes static, dynamic and pinned shortcuts, and the capability bindings that let Assistant start them. | source import `androidx.core.content.pm.ShortcutManagerCompat`, source import `androidx.core.content.pm.ShortcutInfoCompat`, manifest intent action `android.intent.action.CREATE_SHORTCUT` |
| [`android.appsearch`](#androidappsearch) | Indexes an application's own documents in an on-device search index the platform and, with permission, the system search can query. | source import `androidx.appsearch` |
| [`android.app-widgets`](#androidapp-widgets) | Renders a widget in the launcher through a remote views provider running in a separate process. | source import `android.appwidget`, source import `androidx.glance.appwidget`, manifest intent action `android.appwidget.action.APPWIDGET_UPDATE` |
| [`android.glance`](#androidglance) | Builds app widgets and Wear tiles with a Compose-style API that still renders through remote views. | source import `androidx.glance` |
| [`android.notifications`](#androidnotifications) | Posts notifications through channels, handles their actions, and receives remote messages. | source import `androidx.core.app.NotificationCompat`, source import `androidx.core.app.NotificationManagerCompat`, manifest permission `android.permission.POST_NOTIFICATIONS`, manifest intent action `com.google.firebase.MESSAGING_EVENT` |
| [`android.workmanager`](#androidworkmanager) | Schedules deferrable, guaranteed background work with constraints, retries and chaining, surviving process death and reboot. | source import `androidx.work` |
| [`android.foreground-service`](#androidforeground-service) | Runs user-visible ongoing work with a mandatory notification and a declared service type. | manifest permission `android.permission.FOREGROUND_SERVICE`, manifest permission `android.permission.FOREGROUND_SERVICE_DATA_SYNC`, manifest permission `android.permission.FOREGROUND_SERVICE_LOCATION`, manifest permission `android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK`, manifest permission `android.permission.FOREGROUND_SERVICE_HEALTH` |
| [`android.health-connect`](#androidhealth-connect) | Reads and writes the user's health and fitness records through the platform's own store, with per-record-type permissions. | source import `androidx.health.connect`, manifest permission `android.permission.health.READ_STEPS`, manifest permission `android.permission.health.WRITE_STEPS`, manifest permission `android.permission.health.READ_HEART_RATE`, manifest intent action `androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE` |
| [`android.wear`](#androidwear) | Runs a watch application and exchanges messages, data items and capabilities with its phone counterpart. | source import `com.google.android.gms.wearable`, source import `androidx.wear`, manifest feature `android.hardware.type.watch` |
| [`android.app-links`](#androidapp-links) | Verifies a domain so an https link opens the application directly instead of showing a chooser. | manifest intent action `android.intent.action.VIEW` |
| [`android.keystore`](#androidkeystore) | Generates and uses keys the application cannot extract, optionally bound to hardware and to user authentication. | source import `java.security.KeyStore`, source import `android.security.keystore`, source import `androidx.security.crypto` |
| [`android.biometric`](#androidbiometric) | Prompts for biometric or device-credential authentication, optionally to unlock a keystore key. | source import `androidx.biometric`, manifest permission `android.permission.USE_BIOMETRIC`, manifest feature `android.hardware.fingerprint` |
| [`android.credential-manager`](#androidcredential-manager) | Presents one system sign-in surface for passkeys, passwords and federated identity, and is the only supported path for passkeys. | source import `androidx.credentials` |
| [`android.camerax`](#androidcamerax) | Captures preview, images, video and analysis frames through a lifecycle-aware camera API. | source import `androidx.camera`, manifest permission `android.permission.CAMERA`, manifest feature `android.hardware.camera` |
| [`android.media3`](#androidmedia3) | Plays and sessions media, exposing transport controls to the system and to other devices. | source import `androidx.media3`, manifest intent action `androidx.media3.session.MediaSessionService` |
| [`android.location`](#androidlocation) | Reads the device's location, with coarse and fine precision and a separate background grant. | source import `com.google.android.gms.location`, source import `android.location`, manifest permission `android.permission.ACCESS_COARSE_LOCATION`, manifest permission `android.permission.ACCESS_FINE_LOCATION`, manifest permission `android.permission.ACCESS_BACKGROUND_LOCATION` |
| [`android.maps`](#androidmaps) | Displays a map view with markers and overlays. | source import `com.google.android.gms.maps`, source import `com.mapbox`, source import `org.maplibre` |
| [`android.play-billing`](#androidplay-billing) | Sells products and subscriptions and reports the user's current purchase state. | source import `com.android.billingclient`, manifest permission `com.android.vending.BILLING` |
| [`android.litert`](#androidlitert) | Runs a converted model on the device's CPU, GPU or NPU through the runtime formerly called TensorFlow Lite. | source import `org.tensorflow.lite`, source import `com.google.ai.edge.litert`, source import `ai.onnxruntime` |
| [`android.ml-kit`](#androidml-kit) | Runs Google's packaged on-device models for vision and language tasks, either bundled or downloaded through Play services. | source import `com.google.mlkit`, source import `com.google.android.gms.vision` |

## What each one needs declared

| Capability | Manifest declarations | Authorization |
| --- | --- | --- |
| `android.app-shortcuts` | — | — |
| `android.appsearch` | — | — |
| `android.app-widgets` | — | — |
| `android.glance` | — | — |
| `android.notifications` | — | `android.permission.POST_NOTIFICATIONS` |
| `android.workmanager` | — | — |
| `android.foreground-service` | — | `android.permission.FOREGROUND_SERVICE and the type-specific permission` |
| `android.health-connect` | — | `android.permission.health.* per record type, read and write separately` |
| `android.wear` | — | — |
| `android.app-links` | — | — |
| `android.keystore` | — | — |
| `android.biometric` | — | `android.permission.USE_BIOMETRIC` |
| `android.credential-manager` | — | — |
| `android.camerax` | — | `android.permission.CAMERA` |
| `android.media3` | — | — |
| `android.location` | — | `android.permission.ACCESS_COARSE_LOCATION`, `android.permission.ACCESS_FINE_LOCATION`, `android.permission.ACCESS_BACKGROUND_LOCATION` |
| `android.maps` | — | — |
| `android.play-billing` | — | — |
| `android.litert` | — | — |
| `android.ml-kit` | — | — |

A declaration here is what the capability needs, not what the
project has. Whether the signed product carries an entitlement, and
whether a user granted a permission, are two of the seven levels APEX
cannot reach ([limitations](limitations.md)).

## The capabilities

### android.app-shortcuts

**App Actions and shortcuts** — Publishes static, dynamic and pinned shortcuts, and the capability bindings that let Assistant start them.

Lifecycle:

- A dynamic shortcut outlives the record it points at. Deleting the record without removing the shortcut leaves a launcher entry that opens nothing.
- There is a hard cap on dynamic shortcuts per activity, and pushing past it silently drops the oldest.
- A pinned shortcut survives sign-out: it must be disabled with a message rather than left pointing at another account's data.

Privacy:

- A shortcut's short and long labels are rendered by the launcher, outside the application, so they must not carry private content.

Needs a device:

- Pin a shortcut, sign out, and confirm on a device that it no longer reaches the previous account.
- Push past the shortcut limit and confirm the application handles the rejection.

Reference: <https://developer.android.com/develop/ui/views/launch/shortcuts>

### android.appsearch

**AppSearch** — Indexes an application's own documents in an on-device search index the platform and, with permission, the system search can query.

Lifecycle:

- An index entry outlives its source document unless deletion is mirrored, which is the usual cause of a search result opening an empty screen.
- Schema migration is explicit: changing a document class without a migrator fails at open time, not at build time.
- Documents indexed under one account must be removed on sign-out.

Privacy:

- A document surfaced to system search leaves the application's sandbox. That is a per-document decision, not a per-app one.

Needs a device:

- Index, delete, and confirm on a device that the result disappears.
- Change the schema and confirm the migration path runs.

Reference: <https://developer.android.com/guide/topics/search/appsearch>

### android.app-widgets

**App Widgets** — Renders a widget in the launcher through a remote views provider running in a separate process.

Lifecycle:

- A widget provider cannot read the application's in-memory state and is given no session.
- The update period is a minimum the system may ignore, so a widget that assumes a cadence shows stale data.
- Widget state is keyed by an app widget id that survives sign-out, so sign-out must update or clear every instance.

Privacy:

- A widget can be placed on a lock-screen-visible surface on some launchers, so its content is readable without unlocking.

Needs a device:

- Place the widget, sign out, and confirm on a device that it stops showing the previous account's content.
- Confirm the widget renders with the application's process dead.

Reference: <https://developer.android.com/develop/ui/views/appwidgets>

### android.glance

**Jetpack Glance** — Builds app widgets and Wear tiles with a Compose-style API that still renders through remote views.

Lifecycle:

- Glance state is persisted per widget id and updated asynchronously; an update that races another produces the older value.
- Composition runs in the widget host's constraints, so anything the application's own theme supplies is absent.

Privacy:

- The same lock-screen visibility applies as to any app widget.

Needs a device:

- Update state twice in quick succession on a device and confirm the newer value is the one rendered.

Reference: <https://developer.android.com/develop/ui/compose/glance>

### android.notifications

**Notifications** — Posts notifications through channels, handles their actions, and receives remote messages.

Lifecycle:

- A notification id reused across accounts updates the wrong notification instead of posting a new one.
- A message can be delivered more than once, so an action handler must be idempotent.
- A channel's importance is the user's to change and cannot be raised back by the application.
- A pending intent built with the wrong mutability flag lets another application rewrite its extras.

Privacy:

- A notification's content is rendered on the lock screen according to its visibility, and the default is not private.
- A messaging token identifies an installation and must be deleted on sign-out.

Needs a device:

- Deliver the same message twice on a device and confirm the action runs once.
- Sign out, deliver a message for the signed-out account, tap it, and confirm no private screen opens.
- Deny POST_NOTIFICATIONS and confirm the feature degrades rather than failing silently.

Reference: <https://developer.android.com/develop/ui/views/notifications>

### android.workmanager

**WorkManager** — Schedules deferrable, guaranteed background work with constraints, retries and chaining, surviving process death and reboot.

Lifecycle:

- Work is guaranteed to run eventually, never at a time. Nothing about the schedule is promised.
- A worker is retried, so it must be idempotent; a worker that posts a request without an idempotency key duplicates it.
- A worker can be stopped at any point and must checkpoint or roll back rather than leave half-written state.
- Unique work with the wrong existing-work policy either duplicates or silently discards the new request.
- Work enqueued under one account can run after the account switched, so it must re-check ownership before writing.

Privacy:

- Input and output data are persisted to the work database in plain form, so a token or a personal identifier passed as input is written to disk.

Needs a device:

- Kill the process mid-worker on a device and confirm no partial state survives.
- Force a retry and confirm the operation happens once.
- Switch accounts with work in flight and confirm it does not write to the new account.

Reference: <https://developer.android.com/topic/libraries/architecture/workmanager>

### android.foreground-service

**Foreground services** — Runs user-visible ongoing work with a mandatory notification and a declared service type.

Lifecycle:

- Starting a foreground service from the background is restricted, and the restriction is enforced by throwing rather than by failing quietly.
- The declared service type must match what the service does, and a mismatch is rejected by the platform.
- A service that does not stop itself holds its notification and its resources indefinitely.

Privacy:

- The mandatory notification is the user's only signal that the work is happening, so its text is a privacy surface.

Needs a device:

- Start the service from the background on a device and confirm the restriction is handled.
- Confirm the service stops and its notification is removed when the work ends.

Reference: <https://developer.android.com/develop/background-work/services/foreground-services>

### android.health-connect

**Health Connect** — Reads and writes the user's health and fitness records through the platform's own store, with per-record-type permissions.

Lifecycle:

- Permissions are per record type and per direction. Holding read for steps says nothing about heart rate or about writing.
- Permissions are revoked automatically when the application is not used for a period, so a cached grant is wrong.
- Records must be deduplicated by their client record id and version; re-running a sync without them duplicates the user's data.
- A sync checkpoint must be account-scoped, or one person's records replay into another's account.
- An interrupted sync must resume from a checkpoint rather than from the beginning.

Privacy:

- Health records are special-category personal data: never logged, never sent off the device without explicit consent, deletable on request.
- A rationale activity is mandatory, and it is where the user decides. Working around it is a policy breach as well as a design failure.

Needs a device:

- On a device, grant read for one record type and confirm the application claims nothing else.
- Revoke in Health Connect and confirm the application stops reading and says so.
- Run the same sync twice and confirm nothing is duplicated.

Reference: <https://developer.android.com/health-and-fitness/guides/health-connect>

### android.wear

**Wear OS** — Runs a watch application and exchanges messages, data items and capabilities with its phone counterpart.

Lifecycle:

- Data items are last-writer-wins with no ordering guarantee across nodes, so a stale write overwrites a newer one unless the payload carries a generation.
- Messages can be delivered more than once and the sender's claimed owner is not authenticated by the transport.
- A node can disappear mid-transfer, so a handover must be idempotent.
- A watch holding a signed-out account's data items is the characteristic cleanup defect.

Privacy:

- Data items persist on the paired node, so signing out on the phone must clear them on the watch.

Needs a device:

- Send the same message twice from a real watch and confirm the phone acts once.
- Sign out on the phone and confirm the watch holds nothing from the previous account.

Reference: <https://developer.android.com/training/wearables>

### android.app-links

**Android App Links** — Verifies a domain so an https link opens the application directly instead of showing a chooser.

Lifecycle:

- Verification is what distinguishes an app link from a deep link. Without android:autoVerify and a matching assetlinks.json the user gets a chooser, which looks like the feature working until it is tested on a clean device.
- A link can arrive with no session, so every route must decide what an unauthenticated arrival sees.
- A link to a resource the current account does not own must not render it or reveal that it exists.

Privacy:

- An intent's data URI is often logged wholesale, which writes any token in the link to the log.
- An exported activity with a VIEW filter is reachable by any application on the device, not only by a browser.

Needs a device:

- On a clean device, open each link form and confirm it opens the application without a chooser.
- Open a link for another account's resource and confirm it is refused.
- Confirm the assetlinks.json the domain serves matches the signing certificate.

Reference: <https://developer.android.com/training/app-links/verify-android-applinks>

### android.keystore

**Android Keystore** — Generates and uses keys the application cannot extract, optionally bound to hardware and to user authentication.

Lifecycle:

- A key bound to user authentication becomes unusable when the user changes their lock screen or enrols new biometrics, and the failure is a runtime exception nobody sees until a device does it.
- Keys survive sign-out. A per-account key must be deleted on sign-out, or the next user holds it.
- Hardware-backed key generation can be unavailable, and falling back silently to a software key loses the property the design assumed.

Privacy:

- A key alias naming an account identifier writes that identifier into a store readable by anyone who can list aliases.

Needs a device:

- Change the lock screen on a device and confirm the key invalidation path.
- Sign out and confirm the account's key is gone.

Reference: <https://developer.android.com/privacy-and-security/keystore>

### android.biometric

**Biometric authentication** — Prompts for biometric or device-credential authentication, optionally to unlock a keystore key.

Lifecycle:

- Authenticator strength is a spectrum, and a prompt that accepts a weak authenticator cannot unlock a strong key.
- A successful prompt authenticates the device's user, not a server session.
- The availability query has several distinct states — no hardware, none enrolled, a pending security update — and each needs its own answer.

Privacy:

- No biometric data reaches the application, and nothing derived from the biometry should be stored.

Needs a device:

- On a device with nothing enrolled, confirm the enrolment path.
- Bind a key to authentication, enrol a new fingerprint, and confirm the invalidation path.

Reference: <https://developer.android.com/identity/sign-in/biometric-auth>

### android.credential-manager

**Credential Manager** — Presents one system sign-in surface for passkeys, passwords and federated identity, and is the only supported path for passkeys.

Lifecycle:

- A passkey is bound to a relying party identifier that must match a verified digital asset link, and a mismatch fails only on a device.
- A credential can be removed from the provider outside the application, so a stored token is not a live session.
- A sign-in completing after the user began a different one must not overwrite the newer session.

Privacy:

- The request names the relying party and reaches the credential provider, which may be a different vendor's application.

Needs a device:

- Register and use a passkey on a device against the real verified domain.
- Remove the credential from the provider and confirm the application signs the user out.

Reference: <https://developer.android.com/identity/sign-in/credential-manager>

### android.camerax

**CameraX** — Captures preview, images, video and analysis frames through a lifecycle-aware camera API.

Lifecycle:

- Use cases are bound to a lifecycle; a binding that outlives its owner holds the camera open.
- An analysis frame not closed stalls the pipeline, and the symptom is a frozen preview rather than an error.
- The camera can be taken by another application at any time.

Privacy:

- The camera indicator shows while a session is open, so a session left bound after the screen closed is visible to the user as a breach.
- A captured image carries location metadata if the application writes it.

Needs a device:

- Background the application on a device and confirm the camera is released.
- Interrupt with a call and confirm recovery.

Reference: <https://developer.android.com/media/camera/camerax>

### android.media3

**Media3** — Plays and sessions media, exposing transport controls to the system and to other devices.

Lifecycle:

- A player holds a codec and must be released, not merely stopped; a retained player while the screen is gone is the characteristic resource defect.
- A prepared item the user has already replaced must not start playing.
- A media session outlives the activity and keeps the notification alive.

Privacy:

- A media session's metadata is published to the system and to connected devices, so a title is not private.

Needs a device:

- Leave the screen on a device and confirm the player is released.
- Replace the item while preparation is in flight and confirm the older one does not start.

Reference: <https://developer.android.com/media/media3>

### android.location

**Location services** — Reads the device's location, with coarse and fine precision and a separate background grant.

Lifecycle:

- Coarse and fine are separate grants and the user can give coarse only; a feature that needs fine must degrade.
- Background location is a third, separately requested grant with its own review requirements.
- A location request left registered drains the battery and keeps the indicator on.

Privacy:

- A location trail is among the most re-identifying data an application can hold. Full precision storage, and any logging at all, is a decision that needs stating.
- Requesting background location when foreground would do is the most common over-collection here.

Needs a device:

- Grant coarse only on a device and confirm the feature works.
- Revoke while running and confirm the application reacts.

Reference: <https://developer.android.com/develop/sensors-and-location/location>

### android.maps

**Maps integrations** — Displays a map view with markers and overlays.

Lifecycle:

- A map view holds tile and rendering resources and must be forwarded every lifecycle callback, or it leaks.
- A camera animation that completes after the user panned takes the camera back.

Privacy:

- A map SDK's API key is in the manifest or the build, and a key with no restriction is usable by anyone who extracts it.
- Tile and search requests leave the device and carry the viewport.

Needs a device:

- Rotate the device while a camera animation is in flight and confirm the view survives and the late animation is dropped.

Reference: <https://developers.google.com/maps/documentation/android-sdk/overview>

### android.play-billing

**Google Play Billing** — Sells products and subscriptions and reports the user's current purchase state.

Lifecycle:

- A purchase must be acknowledged within the platform's window or it is refunded automatically, and the refund is silent.
- Purchases arrive outside a purchase flow, including after reinstall, so a listener that only runs during checkout loses them.
- Entitlement belongs to the Play account, not to the application's account; binding them needs an explicit decision.

Privacy:

- A purchase token is personal data linked to a payment and must not be logged.

Needs a device:

- Buy, kill the application before acknowledging, relaunch, and confirm the purchase is recovered and acknowledged.
- Run a subscription through a test account including renewal and cancellation.

Reference: <https://developer.android.com/google/play/billing>

### android.litert

**LiteRT** — Runs a converted model on the device's CPU, GPU or NPU through the runtime formerly called TensorFlow Lite.

Lifecycle:

- Interpreter creation and the first inference are far slower than warm inference. Measuring them together hides both.
- A delegate can fail to apply and fall back to CPU silently, which changes performance by an order of magnitude with no error.
- A replaced model invalidates every result derived from the old one.
- A cancelled inference whose result arrives afterwards must not overwrite a newer one.

Privacy:

- On-device inference keeps the input local only if nothing else in the path sends it. A trace claiming local inference is not proof that no request left the device.

Needs a device:

- Measure interpreter creation, first inference and warm inference separately on a real device.
- Confirm which delegate actually applied, from the runtime's own report rather than from a duration.

Reference: <https://ai.google.dev/edge/litert>

### android.ml-kit

**ML Kit** — Runs Google's packaged on-device models for vision and language tasks, either bundled or downloaded through Play services.

Lifecycle:

- An unbundled model is downloaded on first use, so the first call can fail with no network and the feature must degrade rather than hang.
- A detector holds native resources and must be closed.
- A result for a frame the user has scrolled past must be discarded, not drawn.

Privacy:

- The images and text analysed are the user's own content, and anything derived from them is personal data.
- An unbundled model's download goes through Play services, which is a network dependency the user may not expect.

Needs a device:

- Run the feature on a device with no network before the model is downloaded, and confirm the degraded path.
- Confirm the detector is closed when the screen closes.

Reference: <https://developers.google.com/ml-kit>

---

Every descriptor above also carries what portable analysis cannot
establish about it, and no minimum OS version, API level or SDK
requirement: APEX states none, for any capability. Run
`apex ecosystem list --verbose` to read both.
