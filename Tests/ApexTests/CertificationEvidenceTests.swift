import ApexCertification
import ApexCore
import Foundation
import Testing

/// The evidence model, the digest states, the Mach-O header reader, the
/// artifact inspectors and the release policy's own validation.
@Suite("Certification evidence")
struct CertificationEvidenceTests {
    static let zeroDigest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    // MARK: digests

    @Test("Only a matched digest establishes content identity; the other five states withhold assurance")
    func digestStates() {
        #expect(DigestState.matched.establishesExpectedIdentity)
        for state in DigestState.allCases where state != .matched {
            #expect(!state.establishesExpectedIdentity, "\(state.rawValue)")
            #expect(state.withholdsAssurance)
        }
    }

    @Test("A declared digest establishes nothing about the bytes, and says so")
    func declaredOnly() {
        let digest = ArtifactDigest.declaredOnly(Self.zeroDigest)
        #expect(digest.state == .declared)
        #expect(digest.computed == nil)
        #expect(!digest.state.establishesExpectedIdentity)
    }

    @Test("A digest's shape is validated: 64 lowercase hex characters and nothing else")
    func wellFormed() {
        #expect(ArtifactDigest.isWellFormed(Self.zeroDigest))
        #expect(!ArtifactDigest.isWellFormed(Self.zeroDigest.uppercased()))
        #expect(!ArtifactDigest.isWellFormed(String(Self.zeroDigest.dropLast())))
        #expect(!ArtifactDigest.isWellFormed(Self.zeroDigest + "0"))
        #expect(!ArtifactDigest.isWellFormed("sha256:" + Self.zeroDigest))
        #expect(!ArtifactDigest.isWellFormed(""))
        #expect(!ArtifactDigest.isWellFormed(String(repeating: "g", count: 64)))
    }

    @Test("Each supported tool's output format parses to the same digest")
    func parsesEveryBackendFormat() {
        for output in [
            "\(Self.zeroDigest)  artifact.ipa",             // sha256sum, shasum
            "\(Self.zeroDigest) *artifact.ipa",             // binary mode
            "SHA256(artifact.ipa)= \(Self.zeroDigest)",     // openssl without -r
            "\(Self.zeroDigest) *artifact.ipa\n",           // openssl -r
            "  \(Self.zeroDigest)\n",
        ] {
            #expect(ArtifactDigest.parseDigest(from: output) == Self.zeroDigest, "failed on \(output.debugDescription)")
        }
        #expect(ArtifactDigest.parseDigest(from: "sha256sum: artifact.ipa: No such file") == nil)
        #expect(ArtifactDigest.parseDigest(from: "") == nil)
    }

    @Test("A real digest is computed from a real file, and a declared one is compared against it")
    func computesAndCompares() async throws {
        try await withKnownIssue("no hashing tool on this host", isIntermittent: false) {
            guard ArtifactHasher.availableBackend() != nil else {
                throw ArtifactReadFailure("no backend")
            }
        } when: {
            ArtifactHasher.availableBackend() == nil
        }
        guard ArtifactHasher.availableBackend() != nil else { return }

        let scratch = try ScratchDirectory()
        let url = scratch.url.appendingPathComponent("empty.bin")
        try Data().write(to: url)
        let hasher = ArtifactHasher(runner: SystemProcessRunner(), workingDirectory: scratch.url.path)

        // The SHA-256 of zero bytes is a published constant, so this is a
        // check against the algorithm and not only against the tool.
        let computed = await hasher.digest(of: url)
        #expect(computed.state == .computed)
        #expect(computed.computed == Self.zeroDigest)
        #expect(computed.byteCount == 0)
        #expect(computed.backend != nil)

        let matched = await hasher.digest(of: url, declared: Self.zeroDigest)
        #expect(matched.state == .matched)

        let mismatched = await hasher.digest(of: url, declared: String(repeating: "a", count: 64))
        #expect(mismatched.state == .mismatched)
        #expect(mismatched.computed == Self.zeroDigest)
    }

    @Test("A missing file yields unavailable with the reason, never a throw and never a digest")
    func missingFile() async throws {
        let hasher = ArtifactHasher(runner: SystemProcessRunner(), workingDirectory: ".")
        let digest = await hasher.digest(of: URL(fileURLWithPath: "/nonexistent/artifact.ipa"))
        #expect(digest.state == .unavailable)
        #expect(digest.computed == nil)
        #expect(digest.detail != nil)
    }

    @Test("A matching digest does not establish who published the bytes")
    func digestIsNotProvenance() {
        let digest = ArtifactDigest(
            algorithm: "sha256", state: .matched,
            declared: Self.zeroDigest, computed: Self.zeroDigest, byteCount: 0, backend: "sha256sum"
        )
        #expect(digest.state.establishesExpectedIdentity)
        // Nothing in the type carries a signer, an issuer or a certificate,
        // because APEX verifies no signature over a digest.
        let encoded = try? ApexJSON.string(digest)
        #expect(encoded?.contains("publisher") != true)
        #expect(encoded?.contains("signer") != true)
    }

    // MARK: Mach-O

    private func thinMachO(
        magic: UInt32 = 0xFEED_FACF,
        cpuType: UInt32 = 0x0100_000C,
        cpuSubtype: UInt32 = 0,
        fileType: UInt32 = 2
    ) -> Data {
        var data = Data()
        func append(_ value: UInt32) {
            data.append(contentsOf: [
                UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF),
                UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF),
            ])
        }
        // Little-endian 64-bit header: magic is stored byte-reversed on disk
        // for the CFFAEDFE form, so write the native form the reader expects.
        append(magic)
        append(cpuType)
        append(cpuSubtype)
        append(fileType)
        append(1)            // ncmds
        append(24)           // sizeofcmds
        append(0)            // flags
        append(0)            // reserved
        // LC_BUILD_VERSION: platform 2 is iOS, minos 17.0.0.
        append(0x32)
        append(24)
        append(2)
        append(17 << 16)
        append(0)
        append(0)
        return data
    }

    @Test("A thin arm64 Mach-O yields its architecture, its file type and its declared platform")
    func thinHeader() throws {
        let image = try #require(MachOReader.read(thinMachO()))
        #expect(!image.isUniversal)
        #expect(image.architectures == ["arm64"])
        #expect(image.platforms == ["ios"])
        #expect(image.slices.first?.minimumOSVersion == "17.0.0")
        #expect(image.slices.first?.is64Bit == true)
    }

    @Test("arm64e is distinguished from arm64, because they are not interchangeable")
    func arm64e() {
        #expect(MachOReader.architectureName(cpuType: 0x0100_000C, cpuSubtype: 0) == "arm64")
        #expect(MachOReader.architectureName(cpuType: 0x0100_000C, cpuSubtype: 2) == "arm64e")
        #expect(MachOReader.architectureName(cpuType: 0x0100_0007, cpuSubtype: 0) == "x86_64")
        #expect(MachOReader.architectureName(cpuType: 0x0200_000C, cpuSubtype: 0) == "arm64_32")
        // An unrecognised pair is named as the numbers it is, not guessed.
        #expect(MachOReader.architectureName(cpuType: 0xDEAD, cpuSubtype: 1).contains("57005"))
    }

    @Test("A file that is not Mach-O reads as nothing rather than as an empty image")
    func notMachO() {
        #expect(MachOReader.read(Data("#!/bin/sh\necho hi\n".utf8)) == nil)
        #expect(MachOReader.read(Data()) == nil)
        #expect(MachOReader.read(Data([0x7F, 0x45, 0x4C, 0x46])) == nil)
    }

    @Test("A truncated header reads as nothing: a partial read is not a partial answer")
    func truncatedHeader() {
        #expect(MachOReader.read(thinMachO().prefix(12)) == nil)
    }

    @Test("What a Mach-O header establishes is stated, including that an architecture is not a platform")
    func machOLimitations() throws {
        let image = try #require(MachOReader.read(thinMachO()))
        #expect(image.limitations.contains(MachOReader.headerOnlyLimitation))
        #expect(image.limitations.contains(MachOReader.architectureIsNotPlatformLimitation))
    }

    // MARK: runtime composition

    @Test("A declared native-only composition with no signal is inconclusive, never consistent")
    func nativeOnlyWithoutSignals() {
        let evidence = RuntimeCompositionDetector.evaluate(
            declared: .nativeOnly, entryNames: ["Payload/App.app/Info.plist"],
            embeddedFrameworks: [], approvedFrameworks: []
        )
        // Absence of a React Native signal is not proof of its absence: the
        // framework can be statically linked into the main binary, which APEX
        // does not decode.
        #expect(evidence.verdict == .inconclusive)
        #expect(evidence.limitations.contains(RuntimeCompositionEvidence.staticLinkageLimitation))
    }

    @Test("A React Native signal against a native-only declaration is inconsistent")
    func declarationContradicted() {
        let evidence = RuntimeCompositionDetector.evaluate(
            declared: .nativeOnly,
            entryNames: ["Payload/App.app/main.jsbundle", "Payload/App.app/Info.plist"],
            embeddedFrameworks: ["React.framework"], approvedFrameworks: []
        )
        #expect(evidence.verdict == .inconsistent)
        #expect(evidence.signals.contains { $0.suggests == .reactNative })
    }

    @Test("A React Native signal matching a React Native declaration is consistent, and hybrid is not a defect")
    func declarationConfirmed() {
        let evidence = RuntimeCompositionDetector.evaluate(
            declared: .reactNative,
            entryNames: ["Payload/App.app/main.jsbundle"],
            embeddedFrameworks: ["React.framework", "hermes.framework"],
            approvedFrameworks: ["React.framework", "hermes.framework"]
        )
        #expect(evidence.verdict == .consistent)
        #expect(evidence.unexpectedFrameworks.isEmpty)
        #expect(evidence.limitations.contains(RuntimeCompositionEvidence.hybridIsNotDefectiveLimitation))
    }

    @Test("A framework the policy did not approve is named, without being called a defect")
    func unexpectedFramework() {
        let evidence = RuntimeCompositionDetector.evaluate(
            declared: .reactNative,
            entryNames: ["Payload/App.app/main.jsbundle"],
            embeddedFrameworks: ["React.framework", "Analytics.framework"],
            approvedFrameworks: ["React.framework"]
        )
        #expect(evidence.unexpectedFrameworks == ["Analytics.framework"])
    }

    @Test("Nothing declared is reported as nothing declared, not as native-only")
    func nothingDeclared() {
        let evidence = RuntimeCompositionDetector.evaluate(
            declared: .unspecified, entryNames: ["Payload/App.app/main.jsbundle"],
            embeddedFrameworks: [], approvedFrameworks: []
        )
        #expect(evidence.verdict == .notDeclared)
        #expect(!evidence.signals.isEmpty)
    }

    // MARK: signature vocabulary

    @Test("Presence of a signature is not validity, and only one state claims validity")
    func signatureStates() {
        #expect(SignatureState.cryptographicallyVerified.establishesValidity)
        for state in SignatureState.allCases where state != .cryptographicallyVerified {
            #expect(!state.establishesValidity, "\(state.rawValue)")
        }
        let unavailable = SignatureEvidence.unavailableOnThisHost("no codesign on Linux", present: true)
        #expect(unavailable.state == .verificationUnavailable)
        #expect(unavailable.limitations.contains(SignatureEvidence.presenceIsNotValidityLimitation))
        #expect(unavailable.limitations.contains(SignatureEvidence.noKeyAccessLimitation))
        #expect(unavailable.distributionEligibility == .unknown)
    }

    @Test("Only a permission read from the signed artifact is authoritative for what ships")
    func permissionSource() {
        #expect(PermissionSource.signedArtifact.isAuthoritativeForShippedArtifact)
        #expect(!PermissionSource.sourceFile.isAuthoritativeForShippedArtifact)
        #expect(!PermissionSource.notRead.isAuthoritativeForShippedArtifact)
        for source in PermissionSource.allCases {
            #expect(!source.limitation.isEmpty)
        }
    }

    // MARK: artifact kinds

    @Test("An artifact's kind comes from its extension, and an unknown one is not guessed")
    func artifactKinds() {
        #expect(ArtifactKind.infer(path: "App.ipa") == .ipa)
        #expect(ArtifactKind.infer(path: "App.xcarchive") == .xcarchive)
        #expect(ArtifactKind.infer(path: "App.app") == .applicationBundle)
        #expect(ArtifactKind.infer(path: "app-release.apk") == .apk)
        #expect(ArtifactKind.infer(path: "app-release.aab") == .androidAppBundle)
        #expect(ArtifactKind.infer(path: "notes.txt") == .other)
        #expect(ArtifactKind.infer(path: "App.IPA") == .ipa)
    }

    // MARK: Apple artifact inspection

    private func ipa(entries: [HostileArchiveBuilder.Entry]) throws -> (ArtifactInspection, ScratchDirectory) {
        var builder = HostileArchiveBuilder()
        builder.entries = entries
        let scratch = try ScratchDirectory()
        let url = scratch.url.appendingPathComponent("Demo.ipa")
        try builder.write(to: url)
        return (
            ArtifactInspector.inspect(
                at: url, displayPath: "Demo.ipa", digest: .absent(),
                now: Date(timeIntervalSince1970: 0)
            ),
            scratch
        )
    }

    private static let infoPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleIdentifier</key><string>com.example.demo</string>
      <key>CFBundleName</key><string>Demo</string>
      <key>CFBundleShortVersionString</key><string>1.4.0</string>
      <key>CFBundleVersion</key><string>77</string>
    </dict>
    </plist>
    """

    @Test("An IPA's identity, frameworks, extensions and signature presence are read from its structure")
    func appleIPA() throws {
        let (inspection, _) = try ipa(entries: [
            .init(name: "Payload/Demo.app/Info.plist", contents: Data(Self.infoPlist.utf8)),
            .init(name: "Payload/Demo.app/Demo", contents: thinMachO()),
            .init(name: "Payload/Demo.app/_CodeSignature/CodeResources", contents: Data("<plist/>".utf8)),
            .init(name: "Payload/Demo.app/embedded.mobileprovision", contents: Data("profile".utf8)),
            .init(name: "Payload/Demo.app/PrivacyInfo.xcprivacy", contents: Data("<plist/>".utf8)),
            .init(name: "Payload/Demo.app/Frameworks/React.framework/React", contents: Data("x".utf8)),
            .init(name: "Payload/Demo.app/PlugIns/Widget.appex/Info.plist", contents: Data("<plist/>".utf8)),
        ])
        #expect(inspection.refusal == nil)
        let artifact = inspection.artifact
        #expect(artifact.kind == .ipa)
        #expect(artifact.identity?.identifier == "com.example.demo")
        #expect(artifact.identity?.marketingVersion == "1.4.0")
        #expect(artifact.identity?.buildVersion == "77")
        #expect(artifact.embeddedFrameworks == ["React.framework"])
        #expect(artifact.extensions.contains { $0.contains("Widget.appex") })
        #expect(artifact.architectures == ["arm64"])
        #expect(artifact.executablePlatform == "ios")

        let signature = try #require(inspection.signature)
        // A _CodeSignature directory and a provisioning profile are present.
        // Neither is a verified signature, and the state says so.
        #expect(signature.state == .present || signature.state == .verificationUnavailable)
        #expect(!signature.state.establishesValidity)
        #expect(signature.provisioningProfilePresent)
        #expect(!signature.provisioningProfileInspected)
        #expect(signature.distributionEligibility == .unknown)
        #expect(signature.permissionSource != .signedArtifact)
    }

    @Test("An IPA with no code signature at all is reported unsigned rather than unknown")
    func unsignedIPA() throws {
        let (inspection, _) = try ipa(entries: [
            .init(name: "Payload/Demo.app/Info.plist", contents: Data(Self.infoPlist.utf8)),
            .init(name: "Payload/Demo.app/Demo", contents: thinMachO()),
        ])
        let signature = try #require(inspection.signature)
        #expect(signature.state == .unsigned)
        #expect(!signature.provisioningProfilePresent)
    }

    @Test("A binary Info.plist is reported as not decoded, and no identity is invented from it")
    func binaryPlist() throws {
        let (inspection, _) = try ipa(entries: [
            // "bplist00" is the binary property list magic.
            .init(name: "Payload/Demo.app/Info.plist", contents: Data("bplist00\u{0000}\u{0001}".utf8)),
            .init(name: "Payload/Demo.app/Demo", contents: thinMachO()),
        ])
        #expect(inspection.artifact.identity == nil)
        #expect(inspection.artifact.limitations.contains(AppleArtifactInspector.binaryPropertyListLimitation))
        let text = inspection.artifact.observations.joined(separator: " ")
        #expect(text.lowercased().contains("plutil") || inspection.artifact.limitations.joined().contains("plutil"))
    }

    // MARK: Android artifact inspection

    @Test("An APK's DEX, ABI and resource inventory is read, and its binary manifest is not decoded")
    func androidAPK() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "AndroidManifest.xml", contents: Data([0x03, 0x00, 0x08, 0x00])),
            .init(name: "classes.dex", contents: Data("dex\n035\u{0000}".utf8)),
            .init(name: "classes2.dex", contents: Data("dex\n035\u{0000}".utf8)),
            .init(name: "resources.arsc", contents: Data([0x02, 0x00])),
            .init(name: "res/layout/main.xml", contents: Data([0x03, 0x00])),
            .init(name: "lib/arm64-v8a/libapp.so", contents: Data("elf".utf8)),
            .init(name: "lib/armeabi-v7a/libapp.so", contents: Data("elf".utf8)),
            .init(name: "META-INF/CERT.RSA", contents: Data("pkcs7".utf8)),
        ]
        let scratch = try ScratchDirectory()
        let url = scratch.url.appendingPathComponent("app-release.apk")
        try builder.write(to: url)
        let inspection = ArtifactInspector.inspect(
            at: url, displayPath: "app-release.apk", digest: .absent(),
            now: Date(timeIntervalSince1970: 0)
        )
        #expect(inspection.refusal == nil)
        let artifact = inspection.artifact
        #expect(artifact.kind == .apk)
        // The identity lives in the binary manifest, so there is none.
        #expect(artifact.identity == nil)
        #expect(artifact.limitations.contains(AndroidArtifactInspector.binaryManifestLimitation))
        #expect(artifact.limitations.contains(AndroidArtifactInspector.mergedManifestLimitation))
        #expect(artifact.architectures == ["arm64-v8a", "armeabi-v7a"])
        #expect(artifact.extensions == ["classes.dex", "classes2.dex"])

        let signature = try #require(inspection.signature)
        #expect(signature.state == .verificationUnavailable)
        #expect(signature.permissionSource == .notRead)
        #expect(signature.permissions.isEmpty)
        #expect(signature.observations.contains { $0.contains("v1") })
    }

    @Test("An AAB is reported as an upload format whose signature says nothing about an installed APK")
    func androidAAB() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "base/manifest/AndroidManifest.xml", contents: Data([0x0A, 0x00])),
            .init(name: "base/dex/classes.dex", contents: Data("dex".utf8)),
            .init(name: "base/resources.pb", contents: Data([0x0A])),
            .init(name: "BundleConfig.pb", contents: Data([0x0A])),
        ]
        let scratch = try ScratchDirectory()
        let url = scratch.url.appendingPathComponent("app-release.aab")
        try builder.write(to: url)
        let inspection = ArtifactInspector.inspect(
            at: url, displayPath: "app-release.aab", digest: .absent(),
            now: Date(timeIntervalSince1970: 0)
        )
        #expect(inspection.artifact.kind == .androidAppBundle)
        #expect(inspection.artifact.limitations.contains(AndroidArtifactInspector.bundleIsNotInstallableLimitation))
        #expect(inspection.artifact.extensions == ["base/dex/classes.dex"])
        let signature = try #require(inspection.signature)
        #expect(signature.state == .unsigned)
    }

    @Test("An unsupported artifact form is refused by name rather than inspected as something else")
    func unsupportedArtifact() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [.init(name: "a.txt")]
        let scratch = try ScratchDirectory()
        let url = scratch.url.appendingPathComponent("archive.zip")
        try builder.write(to: url)
        let inspection = ArtifactInspector.inspect(
            at: url, displayPath: "archive.zip", digest: .absent(), now: Date(timeIntervalSince1970: 0)
        )
        let refusal = try #require(inspection.refusal)
        #expect(refusal.contains(".ipa"))
        #expect(inspection.exitCode != .success)
    }

    @Test("Nothing read out of an artifact is executed, and the report says so")
    func nothingExecuted() throws {
        let (inspection, _) = try ipa(entries: [
            .init(name: "Payload/Demo.app/Info.plist", contents: Data(Self.infoPlist.utf8)),
        ])
        #expect(inspection.artifact.limitations.contains(ArtifactInspector.noExecutionLimitation))
    }

    // MARK: the release policy

    @Test("A policy round-trips, and an unknown schema version is refused rather than guessed")
    func policyRoundTrip() throws {
        let policy = ReleasePolicy(stages: [
            "production": StagePolicy(requirements: [
                ReleaseRequirement(
                    requirement: .nativeTestsExecuted, mandatory: true,
                    rationale: "a release with no tests establishes nothing"
                ),
            ]),
        ])
        let decoded = try ReleasePolicy.decode(from: try policy.encoded())
        #expect(decoded == policy)

        let future = Data("""
        {"schemaVersion": 99, "stages": {}}
        """.utf8)
        #expect(throws: (any Error).self) { try ReleasePolicy.decode(from: future) }
    }

    @Test("A policy naming an unknown stage or an unknown requirement is refused at load")
    func policyRefusesUnknownNames() throws {
        for document in [
            #"{"schemaVersion": 1, "stages": {"beta": {"requirements": []}}}"#,
            #"{"schemaVersion": 1, "stages": {"production": {"requirements": [{"requirement": "vibes_checked"}]}}}"#,
        ] {
            #expect(throws: (any Error).self, "accepted \(document)") {
                try ReleasePolicy.decode(from: Data(document.utf8)).validated()
            }
        }
    }

    @Test("A mandatory requirement with no rationale is refused: a gate nobody can explain is not a gate")
    func mandatoryNeedsRationale() throws {
        let document = #"""
        {"schemaVersion": 1, "stages": {"production": {"requirements":
          [{"requirement": "physical_device_testing", "mandatory": true}]}}}
        """#
        #expect(throws: (any Error).self) {
            try ReleasePolicy.decode(from: Data(document.utf8)).validated()
        }
    }

    @Test("A requirement that needs an expected value is refused without one")
    func expectedValueRequired() throws {
        let document = #"""
        {"schemaVersion": 1, "stages": {"production": {"requirements":
          [{"requirement": "application_identifier", "mandatory": false}]}}}
        """#
        #expect(throws: (any Error).self) {
            try ReleasePolicy.decode(from: Data(document.utf8)).validated()
        }
        for id in ReleaseRequirementID.allCases where id.needsExpectedValue {
            #expect(id.needsExpectedValue)
        }
    }

    @Test("A waiver with no approver, no rationale or a duplicate requirement is refused")
    func waiverValidation() throws {
        for document in [
            // No approver.
            #"{"schemaVersion":1,"stages":{"production":{"requirements":[{"requirement":"waivers_reviewed","mandatory":false}],"waivers":[{"requirement":"waivers_reviewed","rationale":"x","approvedBy":"","expiresAt":"2030-01-01T00:00:00Z","stages":["production"]}]}}}"#,
            // No rationale.
            #"{"schemaVersion":1,"stages":{"production":{"requirements":[{"requirement":"waivers_reviewed","mandatory":false}],"waivers":[{"requirement":"waivers_reviewed","rationale":"","approvedBy":"release","expiresAt":"2030-01-01T00:00:00Z","stages":["production"]}]}}}"#,
            // Waives a requirement the stage does not declare, so whoever
            // wrote it believes an exception is in force that is not.
            #"{"schemaVersion":1,"stages":{"production":{"requirements":[],"waivers":[{"requirement":"native_compilation","rationale":"x","approvedBy":"release","expiresAt":"2030-01-01T00:00:00Z","stages":["production"]}]}}}"#,
            // Declared under 'production' but scoped to 'development', so it
            // never applies where it is written.
            #"{"schemaVersion":1,"stages":{"production":{"requirements":[{"requirement":"waivers_reviewed","mandatory":false}],"waivers":[{"requirement":"waivers_reviewed","rationale":"x","approvedBy":"release","expiresAt":"2030-01-01T00:00:00Z","stages":["development"]}]}}}"#,
            // Two requirements with the same id.
            #"{"schemaVersion":1,"stages":{"production":{"requirements":[{"requirement":"waivers_reviewed","mandatory":false},{"requirement":"waivers_reviewed","mandatory":false}]}}}"#,
        ] {
            #expect(throws: (any Error).self, "accepted a policy it should refuse") {
                try ReleasePolicy.decode(from: Data(document.utf8)).validated()
            }
        }
    }

    @Test("A release candidate round-trips, and an unknown schema version is refused")
    func candidateRoundTrip() throws {
        let candidate = ReleaseCandidate(
            generatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            candidateID: "rc-7",
            stage: .releaseCandidate,
            platform: .apple,
            application: ApplicationIdentity(identifier: "com.example.demo", marketingVersion: "1.4.0"),
            tests: [CertificationTestEvidence(
                provenance: .imported, framework: "junit", source: "junit.xml", executed: 12
            )]
        )
        #expect(try ReleaseCandidate.decode(from: candidate.encoded()) == candidate)
        #expect(throws: (any Error).self) {
            try ReleaseCandidate.decode(from: Data(#"{"schemaVersion": 99}"#.utf8))
        }
    }

    @Test("Provenance has no field for an attestation, and the record says why")
    func provenanceLimitations() {
        #expect(Provenance.all.contains(Provenance.notReproducibleLimitation))
        #expect(Provenance.all.contains(Provenance.attestationNotImplementedLimitation))
        #expect(Provenance.lockfileNames.contains("Package.resolved"))
        #expect(Provenance.lockfileNames.contains("Podfile.lock"))
    }

    @Test("A recorded path is project-relative, and a path outside the project keeps only its file name")
    func recordablePaths() {
        let root = URL(fileURLWithPath: "/projects/demo")
        #expect(Provenance.recordablePath("/projects/demo/build/Demo.ipa", root: root) == "build/Demo.ipa")
        #expect(Provenance.recordablePath("/home/someone/secret/Demo.ipa", root: root) == "Demo.ipa")
    }
}
