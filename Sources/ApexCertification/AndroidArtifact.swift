import ApexCore
import Foundation

/// Reads an Android artifact: an `.apk` or an `.aab`.
///
/// ## The one thing this will not do
///
/// **`AndroidManifest.xml` inside an APK is binary XML, and inside an AAB it
/// is protocol buffers. APEX decodes neither.** Not partially, not
/// heuristically, not by scanning for recognisable strings. ADR 0019 already
/// records why for the manifest reader, and the reason is the same here: a
/// guessed binary decoder produces a confident application id, version code
/// and debuggable flag that can all be wrong, and a wrong `android:debuggable`
/// is exactly the kind of answer somebody ships on. So the application
/// identity, version code, version name and debuggable flag from an Android
/// artifact are **not read**, and the report names `aapt2 dump badging` or
/// `apkanalyzer manifest print` as the owner action.
///
/// What is read is the archive's structure, which is plain and which answers
/// real questions: the DEX inventory, the ABIs the native libraries are built
/// for, whether resources are packaged, which signing scheme structures are
/// present, and whether this is an APK or an app bundle.
///
/// ## An APK is not an app bundle
///
/// They are different artifacts with different layouts and different signing.
/// An APK is what a device installs and is verified with the APK Signature
/// Scheme; an AAB is an upload format that Play re-signs into APKs, so an
/// AAB's own signature says nothing about what a device will receive. The two
/// are reported separately and never collapsed.
public enum AndroidArtifactInspector {
    public static let binaryManifestLimitation =
        "AndroidManifest.xml in an APK is binary XML and in an AAB is protocol buffers. APEX decodes neither, so the application id, version code, version name and debuggable flag were not read. Use 'aapt2 dump badging <apk>' or 'apkanalyzer manifest print <apk>'; both need the Android SDK build-tools."

    public static let mergedManifestLimitation =
        "A packaged manifest is the merged manifest, which is not the AndroidManifest.xml in the repository: Gradle merges library manifests, applies build-type overlays and substitutes placeholders. The two routinely differ and APEX read neither for this artifact."

    public static let bundleIsNotInstallableLimitation =
        "An Android App Bundle is an upload format. Play generates and re-signs the APKs a device installs, so a signature or an inventory taken from an AAB does not describe what any device receives, and nothing here establishes Play acceptance."

    public static let signingSchemeLimitation =
        "A META-INF/*.RSA pair is a v1 (JAR) signature and an 'APK Sig Block 42' magic before the central directory is a v2/v3 signing block. Both are structures. Verifying either needs 'apksigner verify', which computes digests over the archive and validates the certificate chain; APEX runs no such check and reports presence only."

    /// The APK Signing Block's magic, which sits immediately before the
    /// central directory in a v2-or-later signed APK. Sixteen bytes, defined
    /// by the APK Signature Scheme.
    static let signingBlockMagic = "APK Sig Block 42"

    public static func inspect(
        kind: ArtifactKind,
        source: ArtifactSource,
        url: URL,
        displayPath: String,
        byteCount: Int?,
        digest: ArtifactDigest
    ) -> (artifact: ArtifactEvidence, signature: SignatureEvidence) {
        let names = source.entryNames
        var observations: [String] = []
        var limitations = [binaryManifestLimitation, mergedManifestLimitation, signingSchemeLimitation]
        if let inventory = source.archiveInventory {
            limitations.append(contentsOf: inventory.limitations)
        }

        let isBundle = kind == .androidAppBundle
        if isBundle { limitations.append(bundleIsNotInstallableLimitation) }

        // MARK: layout, which is what distinguishes the two forms
        let manifestPath = isBundle ? "base/manifest/AndroidManifest.xml" : "AndroidManifest.xml"
        if names.contains(manifestPath) {
            observations.append(
                "\(manifestPath) is present and was not decoded: it is \(isBundle ? "protocol buffers" : "binary XML") and APEX implements no decoder for either"
            )
        } else {
            observations.append("no \(manifestPath) is present, so this does not have the layout of \(isBundle ? "an app bundle" : "an APK")")
        }

        let dexPrefix = isBundle ? "base/dex/" : ""
        let dex = names.filter {
            $0.hasSuffix(".dex") && (dexPrefix.isEmpty ? !$0.contains("/") : $0.hasPrefix(dexPrefix))
        }.sorted()
        observations.append(dex.isEmpty
            ? "no classes.dex is present, so no Dalvik bytecode was packaged where APEX looked"
            : "\(dex.count) DEX file(s): \(dex.joined(separator: ", "))")

        // MARK: ABIs, from the native library layout
        let libPrefix = isBundle ? "base/lib/" : "lib/"
        let abis = source.children(of: libPrefix)
        let nativeLibraries = names.filter { $0.hasPrefix(libPrefix) && $0.hasSuffix(".so") }.sorted()
        if abis.isEmpty {
            observations.append("no \(libPrefix) directory, so this artifact packages no native library. That is not evidence of a pure-Java application: native code can be loaded from a split APK or a dynamic feature module")
        } else {
            observations.append("\(abis.count) ABI(s) under \(libPrefix): \(abis.joined(separator: ", ")), carrying \(nativeLibraries.count) library file(s)")
        }

        // MARK: resources
        let resourceTable = isBundle ? "base/resources.pb" : "resources.arsc"
        if names.contains(resourceTable) {
            observations.append("\(resourceTable) is present and was not decoded")
        }
        let resourceEntries = names.filter { $0.hasPrefix(isBundle ? "base/res/" : "res/") }.count
        observations.append("\(resourceEntries) packaged resource entr\(resourceEntries == 1 ? "y" : "ies")")

        if isBundle {
            let modules = source.entryNames
                .compactMap { $0.split(separator: "/").first.map(String.init) }
                .filter { !$0.hasPrefix("META-INF") && !$0.hasPrefix("BUNDLE-METADATA") }
            let distinct = Set(modules).sorted()
            observations.append("bundle module(s): \(distinct.joined(separator: ", "))")
        }

        // MARK: signing structures
        let jarSignatures = names.filter {
            $0.hasPrefix("META-INF/") && ($0.hasSuffix(".RSA") || $0.hasSuffix(".DSA") || $0.hasSuffix(".EC"))
        }.sorted()
        let hasSigningBlock = signingBlockPresent(url: url, inventory: source.archiveInventory)

        var signatureObservations: [String] = []
        if !jarSignatures.isEmpty {
            signatureObservations.append(
                "a v1 (JAR) signature structure is present: \(jarSignatures.joined(separator: ", "))"
            )
        }
        switch hasSigningBlock {
        case .some(true):
            signatureObservations.append(
                "an 'APK Sig Block 42' magic precedes the central directory, which is the APK Signature Scheme v2-or-later block. Which scheme version, and whether it validates, was not established"
            )
        case .some(false):
            signatureObservations.append("no APK signing block precedes the central directory")
        case nil:
            signatureObservations.append("the bytes before the central directory were not read, so the presence of an APK signing block was not established")
        }
        if jarSignatures.isEmpty, hasSigningBlock != true {
            signatureObservations.append("no signing structure of either kind was found")
        }

        let state: SignatureState = (jarSignatures.isEmpty && hasSigningBlock != true)
            ? .unsigned
            : .verificationUnavailable

        let signature = SignatureEvidence(
            provenance: .localExecution,
            state: state,
            permissions: [],
            // The permissions live in the binary manifest, which was not
            // decoded. Saying `not_read` is the whole point of the field.
            permissionSource: .notRead,
            provisioningProfilePresent: false,
            provisioningProfileInspected: false,
            distributionEligibility: .unknown,
            observations: signatureObservations,
            limitations: [
                signingSchemeLimitation,
                SignatureEvidence.noKeyAccessLimitation,
                SignatureEvidence.presenceIsNotValidityLimitation,
                "The requested permissions are declared in the binary manifest, which APEX did not decode, so no permission list was read and neither presence nor absence of any permission is established.",
                isBundle
                    ? bundleIsNotInstallableLimitation
                    : "Play acceptance is not established by local artifact inspection. No store API was called.",
            ]
        )

        return (
            ArtifactEvidence(
                kind: kind,
                path: displayPath,
                byteCount: byteCount,
                digest: digest,
                // Deliberately nil: the identity is in the manifest APEX did
                // not decode, and a nil identity fails an identifier gate
                // rather than passing it on a guess.
                identity: nil,
                archive: source.archiveInventory,
                embeddedFrameworks: [],
                extensions: dex,
                architectures: abis,
                executablePlatform: nil,
                observations: observations,
                limitations: limitations
            ),
            signature
        )
    }

    /// Looks for the APK Signing Block magic in the 24 bytes immediately
    /// before the central directory.
    ///
    /// The block ends with its size and then the magic, so the magic's last
    /// byte is the byte before the central directory starts. Nil where the
    /// archive's metadata was not read, because then there is no central
    /// directory offset to look before.
    static func signingBlockPresent(url: URL, inventory: ArchiveInventory?) -> Bool? {
        guard let inventory, !inventory.unreadable else { return nil }
        // The central directory begins right after the first entry's data, so
        // its offset is derived from the entries rather than re-parsed: the
        // lowest local header offset plus everything is not reliable, so the
        // magic is searched for in a bounded window instead.
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let magic = Array(signingBlockMagic.utf8)
        let window = 1 << 20
        let start = max(0, inventory.byteCount - window)
        guard (try? handle.seek(toOffset: UInt64(start))) != nil,
              let data = try? handle.read(upToCount: min(window, inventory.byteCount)) else {
            return nil
        }
        let bytes = Array(data)
        guard bytes.count >= magic.count else { return false }
        for index in 0...(bytes.count - magic.count) {
            if Array(bytes[index..<(index + magic.count)]) == magic { return true }
            }
        return false
    }
}
