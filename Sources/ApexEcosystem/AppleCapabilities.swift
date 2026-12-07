import ApexCore
import Foundation

/// The Apple-platform capability catalogue.
///
/// Twenty-one capabilities, each one a thing a production application genuinely
/// integrates and genuinely gets wrong. Associated domains and universal links
/// are one descriptor rather than two: they share the single entitlement APEX
/// can observe, and a second descriptor matching the same key would be a
/// placeholder.
public enum AppleCapabilities {
    /// Builds a descriptor and attaches the limitations every capability of a
    /// given shape inherits, so no descriptor can be added without them.
    private static func make(
        _ id: String,
        _ title: String,
        purpose: String,
        signals: [CapabilitySignal],
        entitlements: [String] = [],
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
        if signals.contains(where: { $0.kind == .infoPlistKey }) {
            limits.append(CapabilityCatalogue.sourcePlistLimitation)
        }
        if signals.contains(where: { $0.kind == .entitlementKey }) {
            limits.append(CapabilityCatalogue.entitlementLimitation)
        }
        if !permissions.isEmpty {
            limits.append(CapabilityCatalogue.authorizationLimitation)
        }
        limits.append(CapabilityCatalogue.nativeExecutionLimitation)
        return CapabilityDescriptor(
            id: id,
            platform: .apple,
            title: title,
            purpose: purpose,
            signals: signals,
            requiredEntitlements: entitlements,
            requiredPermissions: permissions,
            lifecycleRisks: lifecycle,
            privacyRisks: privacy,
            verificationRequirements: verification,
            cannotEstablish: limits,
            references: references
        )
    }

    public static let all: [CapabilityDescriptor] = [
        make(
            "apple.app-intents", "App Intents",
            purpose: "Exposes an application's actions to the system so Siri, Shortcuts, Spotlight and the Action button can run them without the app being open.",
            signals: [CapabilitySignal(.sourceImport, "AppIntents")],
            lifecycle: [
                "An intent runs in an extension process with its own lifetime. State the main app holds in memory is not there.",
                "A donated intent outlives the data it refers to, so an intent whose parameter no longer resolves must fail rather than act on the wrong record.",
            ],
            privacy: [
                "An intent's parameter values and its dialog reach the system and may be shown on a locked device, so an intent must not place private content in its response.",
            ],
            verification: [
                "Run each intent from Shortcuts on a device, including with the app never launched, and confirm the parameter resolution and the dialog.",
                "Run the intent with the device locked, and confirm it either requires authentication or reveals nothing private.",
            ],
            cannotEstablish: [
                "APEX does not resolve the intent graph: it cannot tell which intents exist, what they take, or whether their parameters resolve.",
            ],
            references: ["https://developer.apple.com/documentation/appintents"]
        ),
        make(
            "apple.siri-shortcuts", "Siri and Shortcuts",
            purpose: "Donates user activities and intents so the system can suggest and replay them, and so a shortcut can chain an application's actions.",
            signals: [
                CapabilitySignal(.sourceImport, "Intents"),
                CapabilitySignal(.sourceImport, "IntentsUI"),
                CapabilitySignal(.infoPlistKey, "NSUserActivityTypes"),
                CapabilitySignal(.infoPlistKey, "INIntentsSupported"),
            ],
            permissions: ["Siri (NSSiriUsageDescription)"],
            lifecycle: [
                "A donated activity can be replayed long after the state it describes is gone. Restoring one must validate the target before navigating.",
                "A shortcut can run while the app is already in another state, so a handler cannot assume it starts from the root.",
            ],
            privacy: [
                "A donated activity's title and user info are indexed by the system and can appear in Spotlight and on other devices through Handoff.",
            ],
            verification: [
                "Donate an activity, kill the app, and restore it from Siri Suggestions on a device.",
                "Run the shortcut while signed in as a different account and confirm it does not reach the first account's data.",
            ],
            references: ["https://developer.apple.com/documentation/sirikit"]
        ),
        make(
            "apple.core-spotlight", "Core Spotlight",
            purpose: "Indexes an application's own content so the system search can find it and deep link back into the app.",
            signals: [CapabilitySignal(.sourceImport, "CoreSpotlight")],
            lifecycle: [
                "An index entry outlives the record it points at unless deletion is mirrored into the index, which is the usual cause of a search result that opens an empty screen.",
                "Reindexing on every launch is the common performance defect; the index is persistent and expects incremental updates.",
            ],
            privacy: [
                "Indexed attributes leave the application's sandbox and are searchable by anyone holding the unlocked device, so private content must be excluded or indexed only in the protected domain.",
                "Signing out must delete the signed-out account's index entries, or the next user can search them.",
            ],
            verification: [
                "Index a record, delete it, and confirm the search result disappears on a device.",
                "Sign out and confirm nothing from the previous account is still searchable.",
            ],
            references: ["https://developer.apple.com/documentation/corespotlight"]
        ),
        make(
            "apple.widgetkit", "WidgetKit",
            purpose: "Renders timeline-driven widgets on the home screen, lock screen and in StandBy, in a separate process from the application.",
            signals: [CapabilitySignal(.sourceImport, "WidgetKit")],
            entitlements: ["com.apple.security.application-groups"],
            lifecycle: [
                "A widget process cannot read the app's in-memory state and cannot reach a keychain item or container the app did not share with it.",
                "The system decides when a timeline is refreshed. Code that assumes a refresh interval will display stale data.",
                "A widget showing one account's data must be reloaded on sign-out, or it keeps showing it to the next user.",
            ],
            privacy: [
                "A widget is visible on a locked device, so anything it renders is readable without authentication.",
            ],
            verification: [
                "Add the widget, sign out in the app, and confirm on a device that the widget no longer shows the previous account's content.",
                "Confirm the widget renders from the shared container with the app force-quit.",
            ],
            cannotEstablish: [
                "APEX does not read the widget extension's own target configuration, its supported families or its timeline provider, and cannot tell whether the app group it needs is the one the app writes to.",
            ],
            references: ["https://developer.apple.com/documentation/widgetkit"]
        ),
        make(
            "apple.activitykit", "ActivityKit (Live Activities)",
            purpose: "Presents ongoing, updatable state on the lock screen and in the Dynamic Island for the duration of a real-world activity.",
            signals: [
                CapabilitySignal(.sourceImport, "ActivityKit"),
                CapabilitySignal(.infoPlistKey, "NSSupportsLiveActivities"),
            ],
            lifecycle: [
                "Updates arrive out of order. An update carrying an older generation than the state already presented must be dropped, not applied.",
                "An activity that has ended must refuse further updates; a late update to a finished activity is the characteristic defect.",
                "The system ends an activity on its own schedule, so the application cannot assume it is still live.",
                "An activity belonging to one account must be ended on sign-out and on account switch.",
            ],
            privacy: [
                "A Live Activity is rendered on a locked device and in the Dynamic Island, so its content is readable by anyone holding the phone.",
                "Remote updates are delivered through push, so the payload reaches Apple's servers.",
            ],
            verification: [
                "Start an activity, send an out-of-order update, and confirm on a device that the older one is not displayed.",
                "End the activity and confirm a later update is refused.",
            ],
            references: ["https://developer.apple.com/documentation/activitykit"]
        ),
        make(
            "apple.user-notifications", "UserNotifications",
            purpose: "Requests authorization for, schedules, receives and acts on local and remote notifications.",
            signals: [
                CapabilitySignal(.sourceImport, "UserNotifications"),
                CapabilitySignal(.sourceImport, "UserNotificationsUI"),
                CapabilitySignal(.infoPlistKey, "UIBackgroundModes", anyOf: ["remote-notification"]),
                CapabilitySignal(.entitlementKey, "aps-environment"),
            ],
            entitlements: ["aps-environment"],
            permissions: ["Notifications (requested at runtime)"],
            lifecycle: [
                "A notification can be delivered more than once. An action handler that is not idempotent will duplicate whatever it does.",
                "A notification tapped after sign-out, or after the account switched, must not route the new session to the old account's content.",
                "An action on an expired notification must not commit protected state.",
                "Authorization can be revoked in Settings at any time while the application is running.",
            ],
            privacy: [
                "A notification body is displayed on a locked device by default and passes through Apple's push service.",
                "A device token identifies an installation and must be unregistered on sign-out, or the next payload reaches the wrong user.",
            ],
            verification: [
                "Deliver the same notification twice on a device and confirm the action runs once.",
                "Sign out, deliver a notification for the signed-out account, tap it, and confirm no private screen opens.",
                "Revoke notification authorization in Settings while the app runs, and confirm the app re-reads the setting.",
            ],
            cannotEstablish: [
                "APEX sends no notification, contacts no push service and reads no device token. Every notification contract it evaluates is evaluated over evidence the project supplied.",
            ],
            references: ["https://developer.apple.com/documentation/usernotifications"]
        ),
        make(
            "apple.background-tasks", "BackgroundTasks",
            purpose: "Schedules deferred refresh and processing work the system runs when it chooses to.",
            signals: [
                CapabilitySignal(.sourceImport, "BackgroundTasks"),
                CapabilitySignal(.infoPlistKey, "BGTaskSchedulerPermittedIdentifiers"),
                CapabilitySignal(.infoPlistKey, "UIBackgroundModes", anyOf: ["processing", "fetch"]),
            ],
            lifecycle: [
                "The system guarantees no schedule at all. Work that must happen at a time cannot be built on this.",
                "A task is given an expiration handler and may be cut off mid-way, so partial work must be checkpointed or discarded atomically.",
                "A task that was cancelled must not later commit its result.",
                "A task scheduled under one account can run after the account switched; it must re-check ownership before writing.",
            ],
            privacy: [
                "Background work runs unattended, so a failure path that logs request or response content leaks it without anybody watching.",
            ],
            verification: [
                "Trigger the task through the debugger's launch mechanism on a device, let the expiration handler fire, and confirm no half-written state survives.",
                "Cancel the task and confirm it does not commit.",
            ],
            cannotEstablish: [
                "APEX cannot tell whether the identifiers the code registers are the identifiers the property list permits, because it does not evaluate the registration.",
            ],
            references: ["https://developer.apple.com/documentation/backgroundtasks"]
        ),
        make(
            "apple.healthkit", "HealthKit",
            purpose: "Reads and writes the user's health and fitness records in the system's own store, with per-type authorization.",
            signals: [
                CapabilitySignal(.sourceImport, "HealthKit"),
                CapabilitySignal(.sourceImport, "HealthKitUI"),
                CapabilitySignal(.infoPlistKey, "NSHealthShareUsageDescription"),
                CapabilitySignal(.infoPlistKey, "NSHealthUpdateUsageDescription"),
                CapabilitySignal(.entitlementKey, "com.apple.developer.healthkit"),
                CapabilitySignal(.privacyManifestKey, "NSPrivacyTrackingDomains"),
            ],
            entitlements: ["com.apple.developer.healthkit"],
            permissions: [
                "Health share (NSHealthShareUsageDescription)",
                "Health update (NSHealthUpdateUsageDescription)",
            ],
            lifecycle: [
                "Read and write authorization are separate and granted per data type. Holding one says nothing about the other.",
                "The platform deliberately does not tell an application that read authorization was denied, so an empty result and a refusal are indistinguishable. Code that treats no samples as no data is wrong.",
                "Imported samples must be deduplicated by their own identity; re-running a sync without that duplicates the user's records.",
                "A sync checkpoint must be account-scoped, or switching accounts replays one person's health data into another's.",
            ],
            privacy: [
                "Health records are special-category personal data. They must not be logged, must not leave the device without explicit consent, and must be deleted when the user asks.",
                "Revocation is silent: the application must re-check authorization rather than cache a grant.",
            ],
            verification: [
                "On a device, grant read for one type only, and confirm the application does not claim the others.",
                "Revoke authorization in the Health app and confirm the application stops reading and says so.",
                "Run the same sync twice and confirm no sample is duplicated.",
            ],
            cannotEstablish: [
                "APEX reads no health record, holds none, and requires none: every fixture here is synthetic and describes no person.",
                "APEX cannot distinguish the application's belief about its authorization from the system's actual authorization state, because only the device knows the second.",
                "Nothing APEX reports is a statement about health, medical or regulatory compliance.",
            ],
            references: ["https://developer.apple.com/documentation/healthkit"]
        ),
        make(
            "apple.watch-connectivity", "WatchConnectivity",
            purpose: "Exchanges messages, application context and files between an iOS application and its watchOS counterpart.",
            signals: [CapabilitySignal(.sourceImport, "WatchConnectivity")],
            lifecycle: [
                "Messages arrive out of order and can be delivered more than once, so a receiver must carry its own generation and deduplication.",
                "The counterpart's claimed owner is whatever the sender put in the payload. It is not independently authenticated by the transport.",
                "A session can be interrupted and resumed, so transferred state must be idempotent.",
                "A watch still holding a signed-out account's context is the characteristic cleanup defect.",
            ],
            privacy: [
                "Application context is persisted on the paired device, so signing out on the phone must clear it on the watch.",
            ],
            verification: [
                "Send the same message twice from a real watch and confirm the phone acts once.",
                "Sign out on the phone and confirm the watch no longer shows the previous account's data.",
            ],
            cannotEstablish: [
                "APEX has executed nothing on watchOS and owns no watch. A wearable contract it evaluates is evaluated over supplied evidence.",
            ],
            references: ["https://developer.apple.com/documentation/watchconnectivity"]
        ),
        make(
            "apple.keychain", "Keychain Services",
            purpose: "Stores credentials and secrets in the system keychain, optionally shared across an access group or synchronized through iCloud.",
            signals: [
                CapabilitySignal(.sourceImport, "Security"),
                CapabilitySignal(.entitlementKey, "keychain-access-groups"),
            ],
            entitlements: ["keychain-access-groups"],
            lifecycle: [
                "A keychain item survives application deletion on some platforms and survives sign-out always. Sign-out that does not delete the item leaves the next user holding the previous one's credential.",
                "An item's accessibility class decides whether an extension or a locked device can read it, and the wrong class is invisible until it fails on a device.",
            ],
            privacy: [
                "An item marked synchronizable leaves the device for iCloud. That is a decision about where a secret lives and must be deliberate.",
            ],
            verification: [
                "Sign out and confirm with a device query that the item is gone.",
                "Read the item from the extension that needs it, with the device locked, and confirm the accessibility class is right.",
            ],
            cannotEstablish: [
                "APEX reads no keychain, on any machine. It never opens a credential store to find out whether something is in it.",
            ],
            references: ["https://developer.apple.com/documentation/security/keychain_services"]
        ),
        make(
            "apple.local-authentication", "LocalAuthentication",
            purpose: "Asks the device to authenticate the user with Face ID, Touch ID or the passcode before a protected action.",
            signals: [
                CapabilitySignal(.sourceImport, "LocalAuthentication"),
                CapabilitySignal(.infoPlistKey, "NSFaceIDUsageDescription"),
            ],
            permissions: ["Face ID (NSFaceIDUsageDescription)"],
            lifecycle: [
                "A successful local authentication authenticates the device's owner, not a server session. Treating it as a login is the characteristic mistake.",
                "Biometry can be unavailable, locked out, or changed since enrolment, and each case needs a different answer.",
                "An authentication result must be bound to the action it authorized, or a second action can ride on the first result.",
            ],
            privacy: [
                "No biometric data reaches the application. A policy that stores a 'biometrics enabled' flag per account must not store anything derived from the biometry itself.",
            ],
            verification: [
                "On a device, fail biometry three times and confirm the fallback and the lockout path.",
                "Enrol a new face or finger and confirm the application invalidates whatever it bound to the old enrolment.",
            ],
            references: ["https://developer.apple.com/documentation/localauthentication"]
        ),
        make(
            "apple.authentication-services", "AuthenticationServices",
            purpose: "Runs Sign in with Apple, web authentication sessions, passkeys and the credential autofill extension point.",
            signals: [
                CapabilitySignal(.sourceImport, "AuthenticationServices"),
                CapabilitySignal(.entitlementKey, "com.apple.developer.applesignin"),
                CapabilitySignal(.entitlementKey, "com.apple.developer.authentication-services.autofill-credential-provider"),
            ],
            entitlements: ["com.apple.developer.applesignin"],
            lifecycle: [
                "A credential can be revoked outside the application, so a stored identity token is not a live session.",
                "Passkey registration is bound to a relying party identifier that must match the associated domain, and a mismatch fails only on a device.",
                "A sign-in completing after the user started a different sign-in must not overwrite the newer session.",
            ],
            privacy: [
                "Sign in with Apple may return a private relay address; treating it as a reachable mailbox without saying so misleads the user.",
                "The user identifier is stable per team, so it is an identifier to protect rather than a public key.",
            ],
            verification: [
                "Revoke the credential in Settings and confirm the application signs the user out.",
                "Register and use a passkey on a device, against the real associated domain.",
            ],
            references: ["https://developer.apple.com/documentation/authenticationservices"]
        ),
        make(
            "apple.associated-domains", "Associated domains and universal links",
            purpose: "Claims web domains so an https link opens the application instead of Safari, and so passkeys and shared credentials are scoped to the right site. One descriptor, because the entitlement is the only thing a repository can show for either.",
            signals: [CapabilitySignal(.entitlementKey, "com.apple.developer.associated-domains")],
            entitlements: ["com.apple.developer.associated-domains"],
            lifecycle: [
                "A link can arrive before the application has a session, so every route must decide what an unauthenticated arrival sees rather than assuming one.",
                "A link to a resource the current account does not own must not render it, and must not reveal that it exists.",
                "The association is fetched by the system from the domain; a deployment that changes the site file silently breaks every link.",
            ],
            privacy: [
                "A link's path and query reach the application and often get logged. A token or an identifier in a link must not be written to a log.",
            ],
            verification: [
                "Open each link form on a device from Notes and from Safari, signed out, and confirm the authentication gate.",
                "Open a link for a resource owned by another account and confirm it is refused.",
                "Confirm the apple-app-site-association file the domain serves matches the entitlement.",
            ],
            cannotEstablish: [
                "APEX makes no network call, so it never fetches apple-app-site-association and cannot tell whether the domain serves one that matches.",
                "APEX does not resolve the application's routing table, so it cannot establish that any route is authorized. A routing contract is evaluated over supplied evidence, never over source alone.",
            ],
            references: ["https://developer.apple.com/documentation/xcode/supporting-associated-domains"]
        ),
        make(
            "apple.app-groups", "App Groups",
            purpose: "Shares a container and user defaults between an application and its extensions, which is how widgets, notification services and share extensions see the app's data.",
            signals: [CapabilitySignal(.entitlementKey, "com.apple.security.application-groups")],
            entitlements: ["com.apple.security.application-groups"],
            lifecycle: [
                "Two processes write the same container concurrently. A file format with no atomic write and no coordination corrupts under exactly this.",
                "An extension holding a stale copy of the app's shared state is the usual reason a widget disagrees with the app.",
                "The group container is not cleared on sign-out unless something clears it.",
            ],
            privacy: [
                "Everything in the shared container is readable by every member of the group, including extensions that may be visible on a locked device.",
            ],
            verification: [
                "Write from the app and read from the extension on a device, with the app force-quit.",
                "Sign out and confirm the container holds nothing from the previous account.",
            ],
            references: ["https://developer.apple.com/documentation/xcode/configuring-app-groups"]
        ),
        make(
            "apple.avfoundation", "AVFoundation",
            purpose: "Captures, composes and plays audio and video, and owns the application's audio session.",
            signals: [
                CapabilitySignal(.sourceImport, "AVFoundation"),
                CapabilitySignal(.sourceImport, "AVKit"),
                CapabilitySignal(.infoPlistKey, "NSCameraUsageDescription"),
                CapabilitySignal(.infoPlistKey, "NSMicrophoneUsageDescription"),
            ],
            permissions: [
                "Camera (NSCameraUsageDescription)",
                "Microphone (NSMicrophoneUsageDescription)",
            ],
            lifecycle: [
                "A capture or playback session holds scarce hardware. Two sessions overlapping, or one retained while the view is gone, is the characteristic resource defect.",
                "A readiness callback for an item the user has already replaced must not start playback.",
                "An audio session is process-wide, so one feature's configuration affects every other.",
            ],
            privacy: [
                "Camera and microphone access is the most sensitive permission most applications ask for. An indicator shows while it is active, and a session left running after the feature closed is visible to the user as a bug and a breach.",
            ],
            verification: [
                "On a device, interrupt capture with a phone call and confirm the session recovers or fails cleanly.",
                "Leave the screen and confirm the capture session and its hardware are released.",
            ],
            references: ["https://developer.apple.com/documentation/avfoundation"]
        ),
        make(
            "apple.core-location", "Core Location",
            purpose: "Reads the device's location, monitors regions, and delivers significant-change and visit updates.",
            signals: [
                CapabilitySignal(.sourceImport, "CoreLocation"),
                CapabilitySignal(.infoPlistKey, "NSLocationWhenInUseUsageDescription"),
                CapabilitySignal(.infoPlistKey, "NSLocationAlwaysAndWhenInUseUsageDescription"),
                CapabilitySignal(.infoPlistKey, "NSLocationTemporaryUsageDescriptionDictionary"),
            ],
            permissions: [
                "Location when in use (NSLocationWhenInUseUsageDescription)",
                "Location always (NSLocationAlwaysAndWhenInUseUsageDescription)",
            ],
            lifecycle: [
                "Authorization has several states and changes while the application runs. A cached grant is wrong by the next launch.",
                "Reduced accuracy is a distinct state from denied, and code that treats a coarse fix as a failure breaks for every user who chose it.",
                "Background delivery relaunches the application into a state nothing else set up.",
            ],
            privacy: [
                "A location trail is among the most re-identifying data an application can hold. Storing it at full precision, or logging it at all, is a privacy decision that needs stating.",
                "Asking for always-on authorization when when-in-use would do is the most common over-collection in this area.",
            ],
            verification: [
                "On a device, grant reduced accuracy only and confirm the feature still works.",
                "Downgrade the authorization while the application runs and confirm it reacts.",
            ],
            references: ["https://developer.apple.com/documentation/corelocation"]
        ),
        make(
            "apple.mapkit", "MapKit",
            purpose: "Displays maps, annotations, overlays and directions.",
            signals: [
                CapabilitySignal(.sourceImport, "MapKit"),
                CapabilitySignal(.sourceImport, "MapKitJS"),
            ],
            lifecycle: [
                "A map view holds tile and rendering resources; several live map views on one screen is the usual cause of memory pressure in this area.",
                "A search or directions request that returns after the user moved on must not move the camera.",
            ],
            privacy: [
                "A geocoding or search request sends what the user typed, and often where they are, to Apple.",
            ],
            verification: [
                "Scroll and rotate on a device while a search is in flight, and confirm the late result does not take the camera.",
            ],
            references: ["https://developer.apple.com/documentation/mapkit"]
        ),
        make(
            "apple.storekit", "StoreKit",
            purpose: "Sells products, manages subscriptions, and reads the current entitlement state from the App Store.",
            signals: [
                CapabilitySignal(.sourceImport, "StoreKit"),
                CapabilitySignal(.sourceImport, "StoreKitTest"),
            ],
            lifecycle: [
                "A transaction can arrive at any time, including before the user signs in and after the application was reinstalled. A listener that only runs during a purchase flow loses them.",
                "A transaction must be finished exactly once, and finishing before the entitlement is durably recorded loses the purchase.",
                "Entitlement state belongs to the App Store account, not to the application's account. Binding one to the other needs an explicit decision.",
            ],
            privacy: [
                "A transaction's identifiers are personal data linked to a payment, and must not be logged.",
            ],
            verification: [
                "Buy, interrupt the app before finishing the transaction, relaunch, and confirm the entitlement is recovered.",
                "Run the subscription through a StoreKit test clock, including renewal, billing retry and expiry.",
            ],
            cannotEstablish: [
                "APEX contacts no store, reads no receipt and verifies no transaction. Nothing here is a statement about App Store review or any store policy.",
            ],
            references: ["https://developer.apple.com/documentation/storekit"]
        ),
        make(
            "apple.core-ml", "Core ML",
            purpose: "Runs a compiled model on the device's CPU, GPU or Neural Engine.",
            signals: [
                CapabilitySignal(.sourceImport, "CoreML"),
                CapabilitySignal(.sourceImport, "CreateML"),
            ],
            lifecycle: [
                "Loading a model is expensive and the first inference is far slower than the warm ones. Measuring them together hides both.",
                "A replaced model invalidates every result derived from the old one; nothing in the framework tells the application that.",
                "A cancelled inference whose result arrives afterwards must not overwrite a newer one.",
                "The compute unit the framework chooses is a scheduling decision, not a guarantee, and it changes with thermal state.",
            ],
            privacy: [
                "On-device inference keeps the input local only if nothing else in the path sends it. A trace saying inference was local is not proof that no request left the device.",
            ],
            verification: [
                "Measure load, first inference and warm inference separately on a real device, at a known thermal state.",
                "Replace the model at runtime and confirm stale results are discarded.",
            ],
            cannotEstablish: [
                "APEX runs no model, loads no model and parses no model artifact. It validates declared metadata and reports the artifact's bytes as unverified.",
                "APEX cannot tell which compute unit executed anything, and never infers accelerator use from a duration.",
            ],
            references: ["https://developer.apple.com/documentation/coreml"]
        ),
        make(
            "apple.vision", "Vision",
            purpose: "Runs image and video analysis requests: detection, recognition, tracking and segmentation.",
            signals: [CapabilitySignal(.sourceImport, "Vision")],
            lifecycle: [
                "Requests are queued against a handler tied to one image. Reusing a handler across frames is the usual source of results attributed to the wrong frame.",
                "A result arriving for a frame the user has scrolled past must be discarded, not drawn.",
            ],
            privacy: [
                "The images analysed are usually the user's own photos or camera feed. Any derived attribute, such as a face observation, is personal data.",
            ],
            verification: [
                "Run the request on a device over a real camera feed and confirm late results are dropped.",
            ],
            references: ["https://developer.apple.com/documentation/vision"]
        ),
        make(
            "apple.natural-language", "Natural Language",
            purpose: "Tokenizes, tags, embeds and classifies text on the device.",
            signals: [CapabilitySignal(.sourceImport, "NaturalLanguage")],
            lifecycle: [
                "Language identification on short strings is unreliable, and a wrong identification silently changes every downstream result.",
                "An embedding model's availability depends on the locale, so a feature must degrade rather than assume one.",
            ],
            privacy: [
                "The text analysed is usually the user's own content, so anything derived from it, including a classification, is personal data.",
            ],
            verification: [
                "Run the feature on a device in each supported locale and confirm the unavailable-model path.",
            ],
            references: ["https://developer.apple.com/documentation/naturallanguage"]
        ),
    ]
}
