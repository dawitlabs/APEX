import ApexCore
import ApexDiscovery
import ApexEcosystem
import ApexSentinel
import Foundation

/// A project on disk, its capability scope and the bounded reader the detector
/// reads it through.
///
/// Written here rather than read from `Fixtures/`, except where a test is
/// specifically about the shipped fixtures: a test that fails because somebody
/// edited a fixture for another reason is a test nobody trusts.
struct CapabilityProject {
    let directory: TemporaryDirectory
    let scope: CapabilityScope
    let files: ProjectFileReader

    init(
        swift: [String: String] = [:],
        kotlin: [String: String] = [:],
        infoPlists: [String: String] = [:],
        entitlements: [String: String] = [:],
        privacyManifests: [String: String] = [:],
        androidManifests: [String: String] = [:]
    ) throws {
        directory = try TemporaryDirectory()
        var sources: [SourceFile] = []
        for (path, contents) in swift.sorted(by: { $0.key < $1.key }) {
            try directory.write(contents, to: path)
            sources.append(SourceFile(path: path, basis: .observed, reason: "a test fixture", language: .swift))
        }
        for (path, contents) in kotlin.sorted(by: { $0.key < $1.key }) {
            try directory.write(contents, to: path)
            sources.append(SourceFile(path: path, basis: .observed, reason: "a test fixture", language: .kotlin))
        }
        func written(_ documents: [String: String], _ into: TemporaryDirectory) throws -> [String] {
            for (path, contents) in documents { try into.write(contents, to: path) }
            return documents.keys.sorted()
        }
        let plists = try written(infoPlists, directory)
        let grants = try written(entitlements, directory)
        let privacy = try written(privacyManifests, directory)
        let manifests = try written(androidManifests, directory)
        scope = CapabilityScope(
            sources: sources,
            infoPlistPaths: plists,
            entitlementPaths: grants,
            privacyManifestPaths: privacy,
            androidManifestPaths: manifests
        )
        files = ProjectFileReader(root: directory.url)
    }

    func detect(_ catalogue: [CapabilityDescriptor] = CapabilityCatalogue.all) -> CapabilityDetection {
        CapabilityDetector.detect(catalogue: catalogue, scope: scope, files: files)
    }
}

enum EcosystemDocuments {
    static let minimalPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <plist version="1.0">
    <dict>
        <key>CFBundleIdentifier</key>
        <string>invalid.example.test</string>
    </dict>
    </plist>
    """

    static func plist(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0">
        <dict>
        \(body)
        </dict>
        </plist>
        """
    }

    static func manifest(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <manifest xmlns:android="http://schemas.android.com/apk/res/android">
        \(body)
        </manifest>
        """
    }
}
