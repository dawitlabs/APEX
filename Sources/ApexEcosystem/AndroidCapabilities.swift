import ApexCore
import Foundation

/// The Android capability catalogue.
///
/// Twenty capabilities. They are not the Apple list translated: Android's
/// permission model, its API-level gradient and its library versioning are
/// different problems, and three of these — WorkManager, Credential Manager and
/// Health Connect — have no Apple equivalent at all. Where a pairing looks
/// obvious it is still stated separately, because the failure modes differ.
public enum AndroidCapabilities {
    private static func make(
        _ id: String,
        _ title: String,
        purpose: String,
        signals: [CapabilitySignal],
        permissions: [String] = [],
        lifecycle: [String] = [],
        privacy: [String] = [],
        verification: [String],
        cannotEstablish: [String] = [],
        references: [String]
    ) -> CapabilityDescriptor {
        var limits = cannotEstablish
        limits.append(CapabilityCatalogue.versionLimitation)
        if signals.contains(where: { $0.kind == .sourceImport }) {
            limits.append(CapabilityCatalogue.importLimitation)
        }
        if signals.contains(where: {
            $0.kind == .manifestPermission || $0.kind == .manifestFeature || $0.kind == .manifestIntentAction
        }) {
            limits.append(CapabilityCatalogue.mergedManifestLimitation)
        }
        if !permissions.isEmpty {
            limits.append(CapabilityCatalogue.authorizationLimitation)
        }
        limits.append(CapabilityCatalogue.nativeExecutionLimitation)
        return CapabilityDescriptor(
            id: id,
            platform: .android,
            title: title,
            purpose: purpose,
            signals: signals,
            requiredPermissions: permissions,
            lifecycleRisks: lifecycle,
            privacyRisks: privacy,
            verificationRequirements: verification,
            cannotEstablish: limits,
            references: references
        )
    }

    /// An import of a library prefix, plus the dotted prefixes it implies.
    /// `ImportStatement.prefixes` is what makes a prefix signal work: an import
    /// of `androidx.work.WorkManager` carries `androidx.work`.
    private static func library(_ prefix: String) -> CapabilitySignal {
        CapabilitySignal(.sourceImport, prefix)
    }

    public static let all: [CapabilityDescriptor] = [
        make(
            "android.app-shortcuts", "App Actions and shortcuts",
            purpose: "Publishes static, dynamic and pinned shortcuts, and the capability bindings that let Assistant start them.",
            signals: [
                library("androidx.core.content.pm.ShortcutManagerCompat"),
                library("androidx.core.content.pm.ShortcutInfoCompat"),
                CapabilitySignal(.manifestIntentAction, "android.intent.action.CREATE_SHORTCUT"),
            ],
            lifecycle: [
                "A dynamic shortcut outlives the record it points at. Deleting the record without removing the shortcut leaves a launcher entry that opens nothing.",
                "There is a hard cap on dynamic shortcuts per activity, and pushing past it silently drops the oldest.",
                "A pinned shortcut survives sign-out: it must be disabled with a message rather than left pointing at another account's data.",
            ],
            privacy: [
                "A shortcut's short and long labels are rendered by the launcher, outside the application, so they must not carry private content.",
            ],
            verification: [
                "Pin a shortcut, sign out, and confirm on a device that it no longer reaches the previous account.",
                "Push past the shortcut limit and confirm the application handles the rejection.",
            ],
            references: ["https://developer.android.com/develop/ui/views/launch/shortcuts"]
        ),
        make(
            "android.appsearch", "AppSearch",
            purpose: "Indexes an application's own documents in an on-device search index the platform and, with permission, the system search can query.",
            signals: [library("androidx.appsearch")],
            lifecycle: [
                "An index entry outlives its source document unless deletion is mirrored, which is the usual cause of a search result opening an empty screen.",
                "Schema migration is explicit: changing a document class without a migrator fails at open time, not at build time.",
                "Documents indexed under one account must be removed on sign-out.",
            ],
            privacy: [
                "A document surfaced to system search leaves the application's sandbox. That is a per-document decision, not a per-app one.",
            ],
            verification: [
                "Index, delete, and confirm on a device that the result disappears.",
                "Change the schema and confirm the migration path runs.",
            ],
            references: ["https://developer.android.com/guide/topics/search/appsearch"]
        ),
        make(
            "android.app-widgets", "App Widgets",
            purpose: "Renders a widget in the launcher through a remote views provider running in a separate process.",
            signals: [
                library("android.appwidget"),
                library("androidx.glance.appwidget"),
                CapabilitySignal(.manifestIntentAction, "android.appwidget.action.APPWIDGET_UPDATE"),
            ],
            lifecycle: [
                "A widget provider cannot read the application's in-memory state and is given no session.",
                "The update period is a minimum the system may ignore, so a widget that assumes a cadence shows stale data.",
                "Widget state is keyed by an app widget id that survives sign-out, so sign-out must update or clear every instance.",
            ],
            privacy: [
                "A widget can be placed on a lock-screen-visible surface on some launchers, so its content is readable without unlocking.",
            ],
            verification: [
                "Place the widget, sign out, and confirm on a device that it stops showing the previous account's content.",
                "Confirm the widget renders with the application's process dead.",
            ],
            references: ["https://developer.android.com/develop/ui/views/appwidgets"]
        ),
        make(
            "android.glance", "Jetpack Glance",
            purpose: "Builds app widgets and Wear tiles with a Compose-style API that still renders through remote views.",
            signals: [library("androidx.glance")],
            lifecycle: [
                "Glance state is persisted per widget id and updated asynchronously; an update that races another produces the older value.",
                "Composition runs in the widget host's constraints, so anything the application's own theme supplies is absent.",
            ],
            privacy: [
                "The same lock-screen visibility applies as to any app widget.",
            ],
            verification: [
                "Update state twice in quick succession on a device and confirm the newer value is the one rendered.",
            ],
            cannotEstablish: [
                "APEX does not resolve a Compose or Glance composition and cannot tell what a widget renders.",
            ],
            references: ["https://developer.android.com/develop/ui/compose/glance"]
        ),
        make(
            "android.notifications", "Notifications",
            purpose: "Posts notifications through channels, handles their actions, and receives remote messages.",
            signals: [
                library("androidx.core.app.NotificationCompat"),
                library("androidx.core.app.NotificationManagerCompat"),
                CapabilitySignal(.manifestPermission, "android.permission.POST_NOTIFICATIONS"),
                CapabilitySignal(.manifestIntentAction, "com.google.firebase.MESSAGING_EVENT"),
            ],
            permissions: ["android.permission.POST_NOTIFICATIONS"],
            lifecycle: [
                "A notification id reused across accounts updates the wrong notification instead of posting a new one.",
                "A message can be delivered more than once, so an action handler must be idempotent.",
                "A channel's importance is the user's to change and cannot be raised back by the application.",
                "A pending intent built with the wrong mutability flag lets another application rewrite its extras.",
            ],
            privacy: [
                "A notification's content is rendered on the lock screen according to its visibility, and the default is not private.",
                "A messaging token identifies an installation and must be deleted on sign-out.",
            ],
            verification: [
                "Deliver the same message twice on a device and confirm the action runs once.",
                "Sign out, deliver a message for the signed-out account, tap it, and confirm no private screen opens.",
                "Deny POST_NOTIFICATIONS and confirm the feature degrades rather than failing silently.",
            ],
            cannotEstablish: [
                "APEX sends no message, contacts no messaging service and reads no token.",
            ],
            references: ["https://developer.android.com/develop/ui/views/notifications"]
        ),
        make(
            "android.workmanager", "WorkManager",
            purpose: "Schedules deferrable, guaranteed background work with constraints, retries and chaining, surviving process death and reboot.",
            signals: [library("androidx.work")],
            lifecycle: [
                "Work is guaranteed to run eventually, never at a time. Nothing about the schedule is promised.",
                "A worker is retried, so it must be idempotent; a worker that posts a request without an idempotency key duplicates it.",
                "A worker can be stopped at any point and must checkpoint or roll back rather than leave half-written state.",
                "Unique work with the wrong existing-work policy either duplicates or silently discards the new request.",
                "Work enqueued under one account can run after the account switched, so it must re-check ownership before writing.",
            ],
            privacy: [
                "Input and output data are persisted to the work database in plain form, so a token or a personal identifier passed as input is written to disk.",
            ],
            verification: [
                "Kill the process mid-worker on a device and confirm no partial state survives.",
                "Force a retry and confirm the operation happens once.",
                "Switch accounts with work in flight and confirm it does not write to the new account.",
            ],
            references: ["https://developer.android.com/topic/libraries/architecture/workmanager"]
        ),
        make(
            "android.foreground-service", "Foreground services",
            purpose: "Runs user-visible ongoing work with a mandatory notification and a declared service type.",
            signals: [
                CapabilitySignal(.manifestPermission, "android.permission.FOREGROUND_SERVICE"),
                CapabilitySignal(.manifestPermission, "android.permission.FOREGROUND_SERVICE_DATA_SYNC"),
                CapabilitySignal(.manifestPermission, "android.permission.FOREGROUND_SERVICE_LOCATION"),
                CapabilitySignal(.manifestPermission, "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"),
                CapabilitySignal(.manifestPermission, "android.permission.FOREGROUND_SERVICE_HEALTH"),
            ],
            permissions: ["android.permission.FOREGROUND_SERVICE and the type-specific permission"],
            lifecycle: [
                "Starting a foreground service from the background is restricted, and the restriction is enforced by throwing rather than by failing quietly.",
                "The declared service type must match what the service does, and a mismatch is rejected by the platform.",
                "A service that does not stop itself holds its notification and its resources indefinitely.",
            ],
            privacy: [
                "The mandatory notification is the user's only signal that the work is happening, so its text is a privacy surface.",
            ],
            verification: [
                "Start the service from the background on a device and confirm the restriction is handled.",
                "Confirm the service stops and its notification is removed when the work ends.",
            ],
            cannotEstablish: [
                "APEX does not read the service element's declared type from the merged manifest and cannot tell whether it matches the permission.",
            ],
            references: ["https://developer.android.com/develop/background-work/services/foreground-services"]
        ),
        make(
            "android.health-connect", "Health Connect",
            purpose: "Reads and writes the user's health and fitness records through the platform's own store, with per-record-type permissions.",
            signals: [
                library("androidx.health.connect"),
                CapabilitySignal(.manifestPermission, "android.permission.health.READ_STEPS"),
                CapabilitySignal(.manifestPermission, "android.permission.health.WRITE_STEPS"),
                CapabilitySignal(.manifestPermission, "android.permission.health.READ_HEART_RATE"),
                CapabilitySignal(.manifestIntentAction, "androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE"),
            ],
            permissions: ["android.permission.health.* per record type, read and write separately"],
            lifecycle: [
                "Permissions are per record type and per direction. Holding read for steps says nothing about heart rate or about writing.",
                "Permissions are revoked automatically when the application is not used for a period, so a cached grant is wrong.",
                "Records must be deduplicated by their client record id and version; re-running a sync without them duplicates the user's data.",
                "A sync checkpoint must be account-scoped, or one person's records replay into another's account.",
                "An interrupted sync must resume from a checkpoint rather than from the beginning.",
            ],
            privacy: [
                "Health records are special-category personal data: never logged, never sent off the device without explicit consent, deletable on request.",
                "A rationale activity is mandatory, and it is where the user decides. Working around it is a policy breach as well as a design failure.",
            ],
            verification: [
                "On a device, grant read for one record type and confirm the application claims nothing else.",
                "Revoke in Health Connect and confirm the application stops reading and says so.",
                "Run the same sync twice and confirm nothing is duplicated.",
            ],
            cannotEstablish: [
                "APEX reads no health record and requires none; every fixture here is synthetic and describes no person.",
                "APEX cannot distinguish the application's belief about its permissions from the platform's actual grant state.",
                "Nothing APEX reports is a statement about health, medical or regulatory compliance.",
            ],
            references: ["https://developer.android.com/health-and-fitness/guides/health-connect"]
        ),
        make(
            "android.wear", "Wear OS",
            purpose: "Runs a watch application and exchanges messages, data items and capabilities with its phone counterpart.",
            signals: [
                library("com.google.android.gms.wearable"),
                library("androidx.wear"),
                CapabilitySignal(.manifestFeature, "android.hardware.type.watch"),
            ],
            lifecycle: [
                "Data items are last-writer-wins with no ordering guarantee across nodes, so a stale write overwrites a newer one unless the payload carries a generation.",
                "Messages can be delivered more than once and the sender's claimed owner is not authenticated by the transport.",
                "A node can disappear mid-transfer, so a handover must be idempotent.",
                "A watch holding a signed-out account's data items is the characteristic cleanup defect.",
            ],
            privacy: [
                "Data items persist on the paired node, so signing out on the phone must clear them on the watch.",
            ],
            verification: [
                "Send the same message twice from a real watch and confirm the phone acts once.",
                "Sign out on the phone and confirm the watch holds nothing from the previous account.",
            ],
            cannotEstablish: [
                "APEX has executed nothing on Wear OS and owns no watch. A wearable contract it evaluates is evaluated over supplied evidence.",
            ],
            references: ["https://developer.android.com/training/wearables"]
        ),
        make(
            "android.app-links", "Android App Links",
            purpose: "Verifies a domain so an https link opens the application directly instead of showing a chooser.",
            signals: [
                CapabilitySignal(.manifestIntentAction, "android.intent.action.VIEW"),
            ],
            lifecycle: [
                "Verification is what distinguishes an app link from a deep link. Without android:autoVerify and a matching assetlinks.json the user gets a chooser, which looks like the feature working until it is tested on a clean device.",
                "A link can arrive with no session, so every route must decide what an unauthenticated arrival sees.",
                "A link to a resource the current account does not own must not render it or reveal that it exists.",
            ],
            privacy: [
                "An intent's data URI is often logged wholesale, which writes any token in the link to the log.",
                "An exported activity with a VIEW filter is reachable by any application on the device, not only by a browser.",
            ],
            verification: [
                "On a clean device, open each link form and confirm it opens the application without a chooser.",
                "Open a link for another account's resource and confirm it is refused.",
                "Confirm the assetlinks.json the domain serves matches the signing certificate.",
            ],
            cannotEstablish: [
                "APEX makes no network call, so it never fetches assetlinks.json and cannot tell whether the domain serves a matching one.",
                "A VIEW intent filter is also the signal for an ordinary deep link, so an observation here does not establish that any link is verified. APEX reads no autoVerify attribute from a merged manifest.",
                "APEX does not resolve the application's navigation graph and cannot establish that any route is authorized.",
            ],
            references: ["https://developer.android.com/training/app-links/verify-android-applinks"]
        ),
        make(
            "android.keystore", "Android Keystore",
            purpose: "Generates and uses keys the application cannot extract, optionally bound to hardware and to user authentication.",
            signals: [
                library("java.security.KeyStore"),
                library("android.security.keystore"),
                library("androidx.security.crypto"),
            ],
            lifecycle: [
                "A key bound to user authentication becomes unusable when the user changes their lock screen or enrols new biometrics, and the failure is a runtime exception nobody sees until a device does it.",
                "Keys survive sign-out. A per-account key must be deleted on sign-out, or the next user holds it.",
                "Hardware-backed key generation can be unavailable, and falling back silently to a software key loses the property the design assumed.",
            ],
            privacy: [
                "A key alias naming an account identifier writes that identifier into a store readable by anyone who can list aliases.",
            ],
            verification: [
                "Change the lock screen on a device and confirm the key invalidation path.",
                "Sign out and confirm the account's key is gone.",
            ],
            cannotEstablish: [
                "APEX reads no keystore and never opens one to see what is in it.",
            ],
            references: ["https://developer.android.com/privacy-and-security/keystore"]
        ),
        make(
            "android.biometric", "Biometric authentication",
            purpose: "Prompts for biometric or device-credential authentication, optionally to unlock a keystore key.",
            signals: [
                library("androidx.biometric"),
                CapabilitySignal(.manifestPermission, "android.permission.USE_BIOMETRIC"),
                CapabilitySignal(.manifestFeature, "android.hardware.fingerprint"),
            ],
            permissions: ["android.permission.USE_BIOMETRIC"],
            lifecycle: [
                "Authenticator strength is a spectrum, and a prompt that accepts a weak authenticator cannot unlock a strong key.",
                "A successful prompt authenticates the device's user, not a server session.",
                "The availability query has several distinct states — no hardware, none enrolled, a pending security update — and each needs its own answer.",
            ],
            privacy: [
                "No biometric data reaches the application, and nothing derived from the biometry should be stored.",
            ],
            verification: [
                "On a device with nothing enrolled, confirm the enrolment path.",
                "Bind a key to authentication, enrol a new fingerprint, and confirm the invalidation path.",
            ],
            references: ["https://developer.android.com/identity/sign-in/biometric-auth"]
        ),
        make(
            "android.credential-manager", "Credential Manager",
            purpose: "Presents one system sign-in surface for passkeys, passwords and federated identity, and is the only supported path for passkeys.",
            signals: [library("androidx.credentials")],
            lifecycle: [
                "A passkey is bound to a relying party identifier that must match a verified digital asset link, and a mismatch fails only on a device.",
                "A credential can be removed from the provider outside the application, so a stored token is not a live session.",
                "A sign-in completing after the user began a different one must not overwrite the newer session.",
            ],
            privacy: [
                "The request names the relying party and reaches the credential provider, which may be a different vendor's application.",
            ],
            verification: [
                "Register and use a passkey on a device against the real verified domain.",
                "Remove the credential from the provider and confirm the application signs the user out.",
            ],
            references: ["https://developer.android.com/identity/sign-in/credential-manager"]
        ),
        make(
            "android.camerax", "CameraX",
            purpose: "Captures preview, images, video and analysis frames through a lifecycle-aware camera API.",
            signals: [
                library("androidx.camera"),
                CapabilitySignal(.manifestPermission, "android.permission.CAMERA"),
                CapabilitySignal(.manifestFeature, "android.hardware.camera"),
            ],
            permissions: ["android.permission.CAMERA"],
            lifecycle: [
                "Use cases are bound to a lifecycle; a binding that outlives its owner holds the camera open.",
                "An analysis frame not closed stalls the pipeline, and the symptom is a frozen preview rather than an error.",
                "The camera can be taken by another application at any time.",
            ],
            privacy: [
                "The camera indicator shows while a session is open, so a session left bound after the screen closed is visible to the user as a breach.",
                "A captured image carries location metadata if the application writes it.",
            ],
            verification: [
                "Background the application on a device and confirm the camera is released.",
                "Interrupt with a call and confirm recovery.",
            ],
            references: ["https://developer.android.com/media/camera/camerax"]
        ),
        make(
            "android.media3", "Media3",
            purpose: "Plays and sessions media, exposing transport controls to the system and to other devices.",
            signals: [
                library("androidx.media3"),
                CapabilitySignal(.manifestIntentAction, "androidx.media3.session.MediaSessionService"),
            ],
            lifecycle: [
                "A player holds a codec and must be released, not merely stopped; a retained player while the screen is gone is the characteristic resource defect.",
                "A prepared item the user has already replaced must not start playing.",
                "A media session outlives the activity and keeps the notification alive.",
            ],
            privacy: [
                "A media session's metadata is published to the system and to connected devices, so a title is not private.",
            ],
            verification: [
                "Leave the screen on a device and confirm the player is released.",
                "Replace the item while preparation is in flight and confirm the older one does not start.",
            ],
            references: ["https://developer.android.com/media/media3"]
        ),
        make(
            "android.location", "Location services",
            purpose: "Reads the device's location, with coarse and fine precision and a separate background grant.",
            signals: [
                library("com.google.android.gms.location"),
                library("android.location"),
                CapabilitySignal(.manifestPermission, "android.permission.ACCESS_COARSE_LOCATION"),
                CapabilitySignal(.manifestPermission, "android.permission.ACCESS_FINE_LOCATION"),
                CapabilitySignal(.manifestPermission, "android.permission.ACCESS_BACKGROUND_LOCATION"),
            ],
            permissions: [
                "android.permission.ACCESS_COARSE_LOCATION",
                "android.permission.ACCESS_FINE_LOCATION",
                "android.permission.ACCESS_BACKGROUND_LOCATION",
            ],
            lifecycle: [
                "Coarse and fine are separate grants and the user can give coarse only; a feature that needs fine must degrade.",
                "Background location is a third, separately requested grant with its own review requirements.",
                "A location request left registered drains the battery and keeps the indicator on.",
            ],
            privacy: [
                "A location trail is among the most re-identifying data an application can hold. Full precision storage, and any logging at all, is a decision that needs stating.",
                "Requesting background location when foreground would do is the most common over-collection here.",
            ],
            verification: [
                "Grant coarse only on a device and confirm the feature works.",
                "Revoke while running and confirm the application reacts.",
            ],
            references: ["https://developer.android.com/develop/sensors-and-location/location"]
        ),
        make(
            "android.maps", "Maps integrations",
            purpose: "Displays a map view with markers and overlays.",
            signals: [
                library("com.google.android.gms.maps"),
                library("com.mapbox"),
                library("org.maplibre"),
            ],
            lifecycle: [
                "A map view holds tile and rendering resources and must be forwarded every lifecycle callback, or it leaks.",
                "A camera animation that completes after the user panned takes the camera back.",
            ],
            privacy: [
                "A map SDK's API key is in the manifest or the build, and a key with no restriction is usable by anyone who extracts it.",
                "Tile and search requests leave the device and carry the viewport.",
            ],
            verification: [
                "Rotate the device while a camera animation is in flight and confirm the view survives and the late animation is dropped.",
            ],
            cannotEstablish: [
                "APEX does not read a map SDK's API key, its restrictions or its billing configuration.",
            ],
            references: ["https://developers.google.com/maps/documentation/android-sdk/overview"]
        ),
        make(
            "android.play-billing", "Google Play Billing",
            purpose: "Sells products and subscriptions and reports the user's current purchase state.",
            signals: [
                library("com.android.billingclient"),
                CapabilitySignal(.manifestPermission, "com.android.vending.BILLING"),
            ],
            lifecycle: [
                "A purchase must be acknowledged within the platform's window or it is refunded automatically, and the refund is silent.",
                "Purchases arrive outside a purchase flow, including after reinstall, so a listener that only runs during checkout loses them.",
                "Entitlement belongs to the Play account, not to the application's account; binding them needs an explicit decision.",
            ],
            privacy: [
                "A purchase token is personal data linked to a payment and must not be logged.",
            ],
            verification: [
                "Buy, kill the application before acknowledging, relaunch, and confirm the purchase is recovered and acknowledged.",
                "Run a subscription through a test account including renewal and cancellation.",
            ],
            cannotEstablish: [
                "APEX contacts no store and verifies no purchase. Nothing here is a statement about Google Play review or any store policy.",
            ],
            references: ["https://developer.android.com/google/play/billing"]
        ),
        make(
            "android.litert", "LiteRT",
            purpose: "Runs a converted model on the device's CPU, GPU or NPU through the runtime formerly called TensorFlow Lite.",
            signals: [
                library("org.tensorflow.lite"),
                library("com.google.ai.edge.litert"),
                library("ai.onnxruntime"),
            ],
            lifecycle: [
                "Interpreter creation and the first inference are far slower than warm inference. Measuring them together hides both.",
                "A delegate can fail to apply and fall back to CPU silently, which changes performance by an order of magnitude with no error.",
                "A replaced model invalidates every result derived from the old one.",
                "A cancelled inference whose result arrives afterwards must not overwrite a newer one.",
            ],
            privacy: [
                "On-device inference keeps the input local only if nothing else in the path sends it. A trace claiming local inference is not proof that no request left the device.",
            ],
            verification: [
                "Measure interpreter creation, first inference and warm inference separately on a real device.",
                "Confirm which delegate actually applied, from the runtime's own report rather than from a duration.",
            ],
            cannotEstablish: [
                "APEX runs no model, loads no model and parses no model artifact. It validates declared metadata and reports the artifact's bytes as unverified.",
                "APEX never infers GPU or NPU use from wall-clock timing.",
            ],
            references: ["https://ai.google.dev/edge/litert"]
        ),
        make(
            "android.ml-kit", "ML Kit",
            purpose: "Runs Google's packaged on-device models for vision and language tasks, either bundled or downloaded through Play services.",
            signals: [
                library("com.google.mlkit"),
                library("com.google.android.gms.vision"),
            ],
            lifecycle: [
                "An unbundled model is downloaded on first use, so the first call can fail with no network and the feature must degrade rather than hang.",
                "A detector holds native resources and must be closed.",
                "A result for a frame the user has scrolled past must be discarded, not drawn.",
            ],
            privacy: [
                "The images and text analysed are the user's own content, and anything derived from them is personal data.",
                "An unbundled model's download goes through Play services, which is a network dependency the user may not expect.",
            ],
            verification: [
                "Run the feature on a device with no network before the model is downloaded, and confirm the degraded path.",
                "Confirm the detector is closed when the screen closes.",
            ],
            cannotEstablish: [
                "APEX invents no accuracy, precision or recall figure for any model. Those need a labelled dataset and an evaluation method, and APEX has neither.",
            ],
            references: ["https://developers.google.com/ml-kit"]
        ),
    ]
}
