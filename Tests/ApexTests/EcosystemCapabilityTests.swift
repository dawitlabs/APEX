import ApexCore
import ApexDiscovery
import ApexEcosystem
import ApexSentinel
import Foundation
import Testing

@Suite("Capability detection")
struct EcosystemCapabilityTests {
    @Test("A framework import is a source declaration and nothing more")
    func sourceImportIsOneLevel() throws {
        let project = try CapabilityProject(swift: [
            "Sources/App/Widget.swift": "import WidgetKit\nimport SwiftUI\n",
        ])
        let detection = project.detect()
        #expect(detection.capabilityIDs == ["apple.widgetkit"])
        let levels = detection.levels(for: "apple.widgetkit")
        #expect(levels == [.sourceDeclaration])
        #expect(levels.allSatisfy { $0.portablyEstablishable })
        #expect(detection.observations.first?.line == 1)
    }

    @Test("Seven of the ten evidence levels are out of reach, and say so")
    func levelsOutOfReach() {
        let reachable = CapabilityEvidenceLevel.allCases.filter { $0.portablyEstablishable }
        #expect(reachable == [.sourceDeclaration, .configurationDeclaration, .declaredRequirement])
        for level in CapabilityEvidenceLevel.allCases where !level.portablyEstablishable {
            #expect(!level.describe.isEmpty)
        }
    }

    @Test("An import inside a comment or a string is not a declaration")
    func lexicalBoundary() throws {
        let project = try CapabilityProject(swift: [
            "Sources/App/Notes.swift": """
            // import HealthKit
            let documentation = "import StoreKit"
            /* import WidgetKit */
            import Foundation
            """,
        ])
        #expect(project.detect().capabilityIDs.isEmpty)
    }

    @Test("A dotted Kotlin import matches by library prefix, once per statement")
    func kotlinPrefixMatch() throws {
        let project = try CapabilityProject(kotlin: [
            "app/src/main/kotlin/Sync.kt": """
            package com.example

            import androidx.work.WorkManager
            import androidx.work.CoroutineWorker
            """,
        ])
        let detection = project.detect()
        #expect(detection.capabilityIDs == ["android.workmanager"])
        // Two statements, two observations: a single-segment module must not
        // be matched twice by its own prefix list.
        #expect(detection.observations(for: "android.workmanager").count == 2)
    }

    @Test("A single-segment Swift module yields exactly one observation")
    func noDuplicateObservation() throws {
        let project = try CapabilityProject(swift: [
            "Sources/App/Media.swift": "import AVFoundation\n",
        ])
        #expect(project.detect().observations(for: "apple.avfoundation").count == 1)
    }

    @Test("A property list key and an entitlement are configuration declarations")
    func configurationDeclarations() throws {
        let project = try CapabilityProject(
            infoPlists: ["App/Info.plist": EcosystemDocuments.plist("""
                <key>NSSupportsLiveActivities</key>
                <true/>
                <key>UIBackgroundModes</key>
                <array><string>remote-notification</string></array>
            """)],
            entitlements: ["App/App.entitlements": EcosystemDocuments.plist("""
                <key>com.apple.developer.healthkit</key>
                <true/>
            """)]
        )
        let detection = project.detect()
        #expect(detection.capabilityIDs.contains("apple.activitykit"))
        #expect(detection.capabilityIDs.contains("apple.healthkit"))
        #expect(detection.levels(for: "apple.healthkit") == [.configurationDeclaration])
        #expect(detection.unreadable.isEmpty)
    }

    @Test("A permission, a feature and an intent filter are read from the manifest")
    func androidManifestDeclarations() throws {
        let project = try CapabilityProject(androidManifests: [
            "app/src/main/AndroidManifest.xml": EcosystemDocuments.manifest("""
                <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
                <uses-permission android:name="android.permission.health.READ_STEPS" />
                <application>
                    <service android:name="com.google.firebase.messaging.FirebaseMessagingService">
                        <intent-filter>
                            <action android:name="com.google.firebase.MESSAGING_EVENT" />
                        </intent-filter>
                    </service>
                </application>
            """),
        ])
        let detection = project.detect()
        #expect(detection.capabilityIDs.contains("android.notifications"))
        #expect(detection.capabilityIDs.contains("android.health-connect"))
    }

    @Test("A binary property list is refused rather than guessed at")
    func binaryPlistRefused() throws {
        let project = try CapabilityProject(infoPlists: ["App/Info.plist": "bplist00 not really"])
        let detection = project.detect()
        #expect(detection.isIncomplete)
        #expect(detection.unreadable.count == 1)
        #expect(detection.unreadable.first?.path == "App/Info.plist")
    }

    @Test("Malformed XML makes a detection incomplete, never empty-and-clean")
    func malformedXMLIsIncomplete() throws {
        let project = try CapabilityProject(
            androidManifests: ["app/src/main/AndroidManifest.xml": "<manifest><application></manifest>"]
        )
        let detection = project.detect()
        #expect(detection.isIncomplete)
        #expect(detection.capabilityIDs.isEmpty)
    }

    @Test("A DOCTYPE in a property list is refused: no entity is ever expanded")
    func doctypeRefused() throws {
        let project = try CapabilityProject(infoPlists: ["App/Info.plist": """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist [<!ENTITY secret SYSTEM "file:///etc/passwd">]>
        <plist version="1.0"><dict><key>Leak</key><string>&secret;</string></dict></plist>
        """])
        let detection = project.detect()
        #expect(detection.isIncomplete)
        #expect(detection.unreadable.count == 1)
    }

    @Test("A document symlinked outside the project is not read")
    func symlinkEscapeRefused() throws {
        let project = try CapabilityProject()
        let outside = try project.directory.write(
            EcosystemDocuments.plist("<key>NSSupportsLiveActivities</key><true/>"),
            to: "outside/Secret.plist"
        )
        try project.directory.makeDirectory("App")
        try FileManager.default.createSymbolicLink(
            at: project.directory.url.appendingPathComponent("App/Info.plist"),
            withDestinationURL: outside
        )
        var scope = project.scope
        scope.infoPlistPaths = ["App/Info.plist"]
        let detection = CapabilityDetector.detect(
            catalogue: CapabilityCatalogue.all,
            scope: scope,
            files: ProjectFileReader(root: project.directory.url.appendingPathComponent("App"))
        )
        #expect(detection.capabilityIDs.isEmpty)
        #expect(detection.isIncomplete)
    }

    @Test("Every catalogued capability carries its vendor reference and no OS version")
    func catalogueDiscipline() {
        #expect(CapabilityCatalogue.all.count == 41)
        for descriptor in CapabilityCatalogue.all {
            #expect(!descriptor.references.isEmpty, Comment(rawValue: descriptor.id))
            #expect(!descriptor.signals.isEmpty, Comment(rawValue: descriptor.id))
            #expect(!descriptor.verificationRequirements.isEmpty, Comment(rawValue: descriptor.id))
            #expect(
                descriptor.cannotEstablish.contains(CapabilityCatalogue.versionLimitation),
                Comment(rawValue: descriptor.id)
            )
            #expect(
                descriptor.reachableLevels.allSatisfy { $0.portablyEstablishable },
                Comment(rawValue: descriptor.id)
            )
        }
        let identifiers = CapabilityCatalogue.identifiers
        #expect(Set(identifiers).count == identifiers.count)
        #expect(CapabilityCatalogue.descriptors(platform: .apple).count == 21)
        #expect(CapabilityCatalogue.descriptors(platform: .android).count == 20)
    }

    @Test("The Android catalogue is not the Apple one translated")
    func platformsAreNotMirrors() {
        let apple = Set(CapabilityCatalogue.descriptors(platform: .apple).map { $0.id.dropFirst("apple.".count) })
        let android = Set(CapabilityCatalogue.descriptors(platform: .android).map { $0.id.dropFirst("android.".count) })
        #expect(!android.isSubset(of: apple))
        for unique in ["workmanager", "credential-manager", "health-connect", "glance", "appsearch"] {
            #expect(android.contains(Substring(unique)))
            #expect(!apple.contains(Substring(unique)))
        }
    }
}
