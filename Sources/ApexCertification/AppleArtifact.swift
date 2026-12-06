import ApexCore
import ApexEcosystem
import Foundation

/// Reads an Apple application artifact: an `.ipa`, an `.xcarchive` or an
/// `.app`.
///
/// ## Source configuration is not packaged configuration
///
/// Every other APEX module that looks at an Apple project reads the
/// repository: an `Info.plist` in `Sources/`, an `.entitlements` beside it.
/// This one reads the **packaged** bundle, and the two routinely differ.
/// Build settings substitute `$(MARKETING_VERSION)`, a build phase rewrites a
/// key, a configuration overrides a value, and the signed entitlements come
/// from the provisioning profile rather than the file in the repository. Every
/// observation here is labelled as read from the artifact, and the gate's
/// `declaredPermissions` requirement will not accept a `source_file` list for
/// a signed artifact.
///
/// ## The binary property list, stated plainly
///
/// Xcode writes `Info.plist` as a **binary** property list. APEX's bounded
/// reader parses XML property lists and refuses a binary one rather than
/// guessing at it, exactly as the capability detector does, so for an
/// artifact Xcode produced the bundle identifier and versions are reported as
/// **not read**, naming `plutil -convert xml1` as the owner action on a Mac.
/// An XML `Info.plist` is valid in a bundle and is read in full. This is a
/// stated limitation, not an oversight: a hand-written bplist decoder is a new
/// binary parser in a repository with no vendor test suite to validate it
/// against, and §09 of the brief rules that out.
public enum AppleArtifactInspector {
    public static let sourceIsNotPackagedLimitation =
        "Everything here was read from the packaged artifact, not from the repository. A source Info.plist or .entitlements file is what somebody asked the build for; build settings, build phases and the provisioning profile all change what ships."

    public static let binaryPropertyListLimitation =
        "Xcode writes Info.plist as a binary property list, which APEX does not parse. For an artifact built by Xcode the identifier and versions are reported as not read; convert it with 'plutil -convert xml1' on a Mac, or inspect the artifact there."

    public static let signaturePresenceLimitation =
        "A _CodeSignature directory and an embedded.mobileprovision file are files. Their presence means a signing tool ran; it does not establish that the signature is valid, covers the bytes now present, or belongs to any particular team."

    /// Where the application bundle sits inside each artifact form.
    static func bundlePrefix(kind: ArtifactKind, entryNames: [String]) -> String? {
        switch kind {
        case .ipa:
            // Payload/<Name>.app/
            for name in entryNames.sorted() where name.hasPrefix("Payload/") {
                let remainder = name.dropFirst("Payload/".count)
                guard let first = remainder.split(separator: "/", maxSplits: 1).first,
                      first.hasSuffix(".app") else { continue }
                return "Payload/\(first)/"
            }
            return nil
        case .xcarchive:
            for name in entryNames.sorted() where name.contains("Products/Applications/") {
                guard let range = name.range(of: "Products/Applications/") else { continue }
                let remainder = name[range.upperBound...]
                guard let first = remainder.split(separator: "/", maxSplits: 1).first,
                      first.hasSuffix(".app") else { continue }
                return String(name[name.startIndex..<range.upperBound]) + "\(first)/"
            }
            return nil
        case .applicationBundle:
            return ""
        default:
            return nil
        }
    }

    public static func inspect(
        kind: ArtifactKind,
        source: ArtifactSource,
        displayPath: String,
        byteCount: Int?,
        digest: ArtifactDigest
    ) -> (artifact: ArtifactEvidence, signature: SignatureEvidence) {
        var observations: [String] = []
        var limitations = [sourceIsNotPackagedLimitation, signaturePresenceLimitation]
        if let inventory = source.archiveInventory {
            limitations.append(contentsOf: inventory.limitations)
        }

        guard let prefix = bundlePrefix(kind: kind, entryNames: source.entryNames) else {
            return (
                ArtifactEvidence(
                    kind: kind, path: displayPath, byteCount: byteCount, digest: digest,
                    archive: source.archiveInventory,
                    observations: ["no application bundle was found inside this artifact, so nothing in it was read"],
                    limitations: limitations
                ),
                SignatureEvidence(
                    provenance: .localExecution, state: .unsigned,
                    limitations: limitations + [SignatureEvidence.noKeyAccessLimitation]
                )
            )
        }
        observations.append("application bundle at '\(prefix.isEmpty ? "." : String(prefix.dropLast()))'")

        // MARK: Info.plist
        var identity: ApplicationIdentity?
        let infoPath = prefix + "Info.plist"
        if source.exists(infoPath) {
            switch source.text(at: infoPath) {
            case .success(let text):
                switch PropertyList.read(text) {
                case .success(let values):
                    identity = ApplicationIdentity(
                        identifier: values["CFBundleIdentifier"]?.stringValue ?? "",
                        name: values["CFBundleName"]?.stringValue,
                        marketingVersion: values["CFBundleShortVersionString"]?.stringValue,
                        buildVersion: values["CFBundleVersion"]?.stringValue
                    )
                    if identity?.identifier.isEmpty == true {
                        observations.append("Info.plist parsed and declares no CFBundleIdentifier")
                        identity = nil
                    }
                case .failure(let failure):
                    observations.append("Info.plist \(failure.describe)")
                    if failure == .binaryFormat { limitations.append(binaryPropertyListLimitation) }
                }
            case .failure(let reason):
                observations.append("Info.plist was not read: \(reason)")
                limitations.append(binaryPropertyListLimitation)
            }
        } else {
            observations.append("the bundle holds no Info.plist, so it declares no identifier or version APEX could read")
        }

        // MARK: frameworks, extensions
        let frameworks = source.children(of: prefix + "Frameworks/").filter { $0.hasSuffix(".framework") || $0.hasSuffix(".dylib") }
        let extensions = source.children(of: prefix + "PlugIns/").filter { $0.hasSuffix(".appex") }
        let watchApps = source.children(of: prefix + "Watch/").filter { $0.hasSuffix(".app") }

        // MARK: the executable
        var architectures: [String] = []
        var platform: String?
        let executableName = identity?.name
        let candidates = [
            executableName.map { prefix + $0 },
            // CFBundleExecutable is the authoritative name and lives in the
            // plist; where that was not read, the bundle's own name is the
            // conventional fallback and is reported as a guess.
            prefix.isEmpty ? nil : prefix + String(prefix.dropLast().split(separator: "/").last ?? "").replacingOccurrences(of: ".app", with: ""),
        ].compactMap { $0 }
        if let executablePath = candidates.first(where: { source.exists($0) }) {
            switch source.bytes(at: executablePath, limit: 64 << 10) {
            case .success(let data):
                if let image = MachOReader.read(data) {
                    architectures = image.architectures
                    platform = image.platforms.isEmpty ? nil : image.platforms.joined(separator: ", ")
                    limitations.append(contentsOf: image.limitations)
                    for slice in image.slices {
                        observations.append(
                            "executable slice \(slice.architecture) \(slice.fileType)"
                                + (slice.platform.map { ", platform \($0)" } ?? ", no platform declared in its load commands")
                                + (slice.minimumOSVersion.map { ", minimum \($0) as the binary states it" } ?? "")
                        )
                    }
                } else {
                    observations.append("'\(executablePath)' is not a Mach-O image APEX could read, so no architecture was established")
                }
            case .failure(let reason):
                observations.append("the executable's header was not read: \(reason)")
                limitations.append(
                    "No architecture was established, so this artifact's architectures and target platform are unknown rather than absent."
                )
            }
        } else {
            observations.append("no executable was located in the bundle, so no architecture was established")
        }

        // MARK: signing structures
        let codeSignaturePresent = source.entryNames.contains { $0.hasPrefix(prefix + "_CodeSignature/") }
        let profilePresent = source.exists(prefix + "embedded.mobileprovision")
        let privacyManifest = source.exists(prefix + "PrivacyInfo.xcprivacy")
        if privacyManifest { observations.append("the bundle carries PrivacyInfo.xcprivacy") }

        var embeddedSignatures: [EmbeddedSignature] = []
        for item in extensions + watchApps {
            let container = extensions.contains(item) ? prefix + "PlugIns/" : prefix + "Watch/"
            let present = source.entryNames.contains { $0.hasPrefix(container + item + "/_CodeSignature/") }
            embeddedSignatures.append(EmbeddedSignature(
                path: container + item,
                state: present ? .verificationUnavailable : .unsigned,
                detail: present
                    ? "a signature structure is present and was not verified: an extension is signed separately from its host, so the host's signature establishes nothing about it"
                    : "no signature structure was found for this embedded component"
            ))
        }

        let signature = SignatureEvidence(
            provenance: .localExecution,
            state: codeSignaturePresent ? .verificationUnavailable : .unsigned,
            permissions: [],
            permissionSource: .notRead,
            provisioningProfilePresent: profilePresent,
            provisioningProfileInspected: false,
            distributionEligibility: .unknown,
            embedded: embeddedSignatures,
            observations: [
                codeSignaturePresent
                    ? "a _CodeSignature directory is present in the bundle"
                    : "no _CodeSignature directory is present in the bundle",
                profilePresent
                    ? "embedded.mobileprovision is present and was not decoded: a provisioning profile is a CMS envelope around a property list, and APEX decodes no CMS"
                    : "no embedded.mobileprovision is present",
            ],
            limitations: [
                signaturePresenceLimitation,
                SignatureEvidence.noKeyAccessLimitation,
                "The signed entitlements live in the executable's code-signature blob. APEX does not read it, so no entitlement here came from the signed artifact and the permission source is 'not_read'.",
                "Distribution eligibility is unknown: no store API was called, no profile was validated against a developer account, and no review guideline was evaluated.",
            ]
        )

        return (
            ArtifactEvidence(
                kind: kind,
                path: displayPath,
                byteCount: byteCount,
                digest: digest,
                identity: identity,
                archive: source.archiveInventory,
                embeddedFrameworks: frameworks,
                extensions: extensions + watchApps,
                architectures: architectures,
                executablePlatform: platform,
                observations: observations,
                limitations: limitations
            ),
            signature
        )
    }
}
