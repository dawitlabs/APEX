import ApexCore
import ApexDiscovery
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// Detects what verification this machine can actually perform.
public struct EnvironmentProbe: Sendable {
    private let runner: ProcessRunning
    private let redactor: Redactor
    private let timeout: TimeInterval

    public init(runner: ProcessRunning = SystemProcessRunner(), redactor: Redactor = Redactor(projectRoot: nil), timeout: TimeInterval = 30) {
        self.runner = runner
        self.redactor = redactor
        self.timeout = timeout
    }

    public static var currentOperatingSystem: String {
        #if os(macOS)
        return "macOS"
        #elseif os(Linux)
        return "Linux"
        #else
        return "unsupported"
        #endif
    }

    public static var currentArchitecture: String {
        var info = utsname()
        guard uname(&info) == 0 else { return "unknown" }
        let machine = withUnsafeBytes(of: &info.machine) { raw -> String in
            let bytes = Array(raw.bindMemory(to: UInt8.self).prefix { $0 != 0 })
            return String(decoding: bytes, as: UTF8.self)
        }
        return machine.isEmpty ? "unknown" : machine
    }

    /// Apple SDK verification is only ever possible on macOS. On Linux this is a
    /// property of the host, not a defect in the inspected project.
    public static var platformSupportsAppleSDK: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    /// Probes the host.
    ///
    /// Capability probing is shared rather than delegated to each adapter: it
    /// inspects the machine, not the project, and running one tool's version
    /// command is the same operation whichever ecosystem needs it. Adapters
    /// declare which capabilities their checks require, in
    /// `CheckDescriptor.requiredCapabilities`.
    ///
    /// - Parameter inventory: when given, project-local facts are probed too:
    ///   a Gradle Wrapper's configuration is read, never executed.
    public func run(
        configuration: ApexConfiguration? = nil,
        workingDirectory: String = FileManager.default.currentDirectoryPath,
        inventory: ProjectInventory? = nil
    ) async -> EnvironmentReport {
        var capabilities: [Capability] = []

        capabilities.append(await probe(
            id: "swift", name: "Swift driver", executable: "swift",
            arguments: ["--version"], workingDirectory: workingDirectory
        ))
        capabilities.append(await probe(
            id: "swiftc", name: "Swift compiler", executable: "swiftc",
            arguments: ["--version"], workingDirectory: workingDirectory
        ))
        capabilities.append(await probe(
            id: "swiftpm", name: "Swift Package Manager", executable: "swift",
            arguments: ["package", "--version"], workingDirectory: workingDirectory
        ))
        capabilities.append(await probe(
            id: "git", name: "Git", executable: "git",
            arguments: ["--version"], workingDirectory: workingDirectory
        ))
        capabilities.append(await probe(
            id: "docker", name: "Docker", executable: "docker",
            arguments: ["--version"], workingDirectory: workingDirectory
        ))

        if let image = configuration?.verification.dockerImage {
            capabilities.append(await probeDockerImage(
                image,
                expectedDigest: configuration?.verification.dockerImageDigest,
                workingDirectory: workingDirectory
            ))
        } else {
            capabilities.append(Capability(
                id: "docker.image", name: "Configured Swift container image", state: .notChecked,
                notes: ["Set verification.dockerImage in .apex/config.json to have APEX probe a specific image. APEX never pulls images."]
            ))
        }

        capabilities.append(contentsOf: await probeApplePlatform(workingDirectory: workingDirectory))
        capabilities.append(contentsOf: await probeJVM(workingDirectory: workingDirectory))
        capabilities.append(contentsOf: await probeAndroid(workingDirectory: workingDirectory))
        capabilities.append(contentsOf: probeProjectGradle(inventory: inventory))

        let sdk = capabilities.first { $0.id == "apple.sdk" }
        let xcodebuild = capabilities.first { $0.id == "xcodebuild" }
        let appleAvailable = sdk?.state == .available && xcodebuild?.state == .available

        var notes: [String] = []
        if !Self.platformSupportsAppleSDK {
            notes.append("This host is \(Self.currentOperatingSystem). Apple SDK, xcodebuild and physical-device verification are unavailable here; that is a host limitation, not a project defect.")
        }
        notes.append("A capability marked 'available' means its version command exited 0. It does not prove the tool will succeed on this project.")
        notes.append("A capability marked 'configured' was read from disk and deliberately not executed. A project's Gradle Wrapper is in that category: running it to ask its version would execute project-controlled code.")

        return EnvironmentReport(
            generatedAt: Date(),
            operatingSystem: Self.currentOperatingSystem,
            operatingSystemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: Self.currentArchitecture,
            capabilities: capabilities.sorted { $0.id < $1.id },
            appleVerificationAvailable: appleAvailable,
            notes: notes
        )
    }

    public func probe(id: String, name: String, executable: String, arguments: [String], workingDirectory: String) async -> Capability {
        guard let resolved = SystemProcessRunner.resolve(executable: executable) else {
            return Capability(id: id, name: name, state: .missing, notes: ["not found on PATH"])
        }
        do {
            let result = try await runner.run(ProcessInvocation(
                executable: resolved,
                arguments: arguments,
                workingDirectory: workingDirectory,
                timeout: timeout
            ))
            let output = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            let firstLine = output.split(separator: "\n").first.map(String.init)
            guard result.toolSucceeded else {
                return Capability(
                    id: id, name: name, state: .presentButFailing,
                    detail: firstLine, path: redactor.portablePath(resolved), exitCode: result.exitCode,
                    notes: ["the binary exists but '\(executable) \(arguments.joined(separator: " "))' exited \(result.exitCode)"]
                )
            }
            return Capability(
                id: id, name: name, state: .available,
                detail: firstLine, path: redactor.portablePath(resolved), exitCode: result.exitCode
            )
        } catch {
            return Capability(
                id: id, name: name, state: .presentButFailing,
                path: redactor.portablePath(resolved),
                notes: ["could not execute: \(error)"]
            )
        }
    }

    private func probeDockerImage(_ image: String, expectedDigest: String?, workingDirectory: String) async -> Capability {
        guard let docker = SystemProcessRunner.resolve(executable: "docker") else {
            return Capability(
                id: "docker.image", name: "Configured Swift container image \(image)", state: .missing,
                notes: ["docker is not on PATH, so the configured image cannot be checked"]
            )
        }
        do {
            let result = try await runner.run(ProcessInvocation(
                executable: docker,
                arguments: ["image", "inspect", image, "--format", "{{.Id}}\t{{json .RepoDigests}}\t{{json .Descriptor}}"],
                workingDirectory: workingDirectory,
                timeout: timeout
            ))
            guard result.toolSucceeded else {
                return Capability(
                    id: "docker.image", name: "Configured Swift container image \(image)", state: .missing,
                    exitCode: result.exitCode,
                    notes: ["image '\(image)' is not present locally. APEX does not pull images; run 'docker pull \(image)' yourself."]
                )
            }
            let fields = result.standardOutput.text
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "\t", maxSplits: 2)
                .map(String.init)
            let imageID = fields.first ?? ""
            let repoDigests = Self.repoDigests(fields.count > 1 ? fields[1] : "")

            var notes = Self.imageIdentityNotes(
                image: image,
                imageID: imageID,
                repoDigests: repoDigests,
                descriptorJSON: fields.count > 2 ? fields[2] : ""
            )

            if let expected = expectedDigest {
                let identities = [imageID] + repoDigests
                guard identities.contains(where: { $0.contains(expected) }) else {
                    return Capability(
                        id: "docker.image", name: "Configured Swift container image \(image)", state: .incompatible,
                        detail: "\(image) reports \(identities.map { String($0.prefix(19)) }.joined(separator: ", ")), not the configured \(expected.prefix(19))",
                        exitCode: result.exitCode,
                        notes: notes + [
                            "verification.dockerImageDigest names the image this project was verified against, and no identity this host reports matches it.",
                            "The configured value is compared against both the local image id and its registry digests.",
                            "Differing digests do not by themselves prove a different image: an index digest and the per-platform manifest digests it lists are different values for one image. Pin the identity this host reports, or resolve the two with 'docker manifest inspect \(image)'.",
                        ]
                    )
                }
            } else {
                notes.append("No verification.dockerImageDigest is configured, so the image's identity is not pinned.")
            }
            return Capability(
                id: "docker.image", name: "Configured Swift container image \(image)", state: .available,
                detail: "\(image) (\(repoDigests.first ?? imageID))",
                exitCode: result.exitCode,
                notes: notes
            )
        } catch {
            return Capability(
                id: "docker.image", name: "Configured Swift container image \(image)", state: .presentButFailing,
                notes: ["could not query docker: \(error)"]
            )
        }
    }

    /// Media types that make a digest content-addressable in a registry. A
    /// value carrying one of these is a manifest or index digest, which is what
    /// `docker pull image@sha256:...` accepts.
    static let registryManifestMediaTypes: Set<String> = [
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.v2+json",
    ]

    /// What this host can and cannot establish about the image's identity.
    ///
    /// The local id and a registry digest being equal is not by itself evidence
    /// of bad metadata. Under the containerd image store `.Id` *is* the digest
    /// of the manifest or index that was pulled, so the two are expected to
    /// match and the value is pullable. Under the classic store `.Id` is the
    /// image config digest, which a registry digest never equals. `.Descriptor`
    /// is what tells the two apart, so it is read rather than guessed at.
    public static func imageIdentityNotes(
        image: String,
        imageID: String,
        repoDigests: [String],
        descriptorJSON: String
    ) -> [String] {
        let descriptor = (try? JSONSerialization.jsonObject(with: Data(descriptorJSON.utf8))) as? [String: Any]
        let mediaType = descriptor?["mediaType"] as? String
        let descriptorDigest = descriptor?["digest"] as? String
        let idIsManifestDigest = descriptorDigest == imageID
            && mediaType.map(registryManifestMediaTypes.contains) == true

        if idIsManifestDigest {
            let kind = mediaType?.contains("index") == true || mediaType?.contains("manifest.list") == true
                ? "the multi-platform index"
                : "the platform-specific manifest"
            return [
                "This image's local id is the digest of \(kind) docker pulled (\(mediaType ?? "unknown media type")), so it is a registry digest and can be pinned as one.",
                "Confirm it against the registry with 'docker manifest inspect \(image)@\(imageID)'. An index digest covers every platform; the per-platform manifest digests it lists are different values for the same image.",
            ]
        }
        if repoDigests.isEmpty {
            return ["This image carries no registry digest locally, so only its local id can be compared. A local id is not a registry digest."]
        }
        if repoDigests.allSatisfy({ $0.hasSuffix(imageID.replacingOccurrences(of: "sha256:", with: "")) }) {
            return [
                "docker reports this image's registry digest as its own local id, and no descriptor media type confirms the id is a manifest digest, so it cannot be established that this value is pullable.",
                "Check it before pinning it: 'docker manifest inspect \(image)@\(imageID)' succeeds for a real manifest or index digest and fails for an image config id.",
            ]
        }
        return []
    }

    /// `{{json .RepoDigests}}` renders a JSON array of `repo@sha256:...`.
    public static func repoDigests(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [String]
        else { return [] }
        return array
    }

    /// Apple-only capabilities. The macOS branch is implemented but has not been
    /// executed on macOS in this release; see Documentation/engineering/verification-model.md.
    private func probeApplePlatform(workingDirectory: String) async -> [Capability] {
        guard Self.platformSupportsAppleSDK else {
            let note = "requires macOS; this host is \(Self.currentOperatingSystem)"
            return [
                Capability(id: "xcode", name: "Xcode", state: .unsupportedOnPlatform, notes: [note]),
                Capability(id: "xcodebuild", name: "xcodebuild", state: .unsupportedOnPlatform, notes: [note]),
                Capability(id: "apple.sdk", name: "Apple platform SDK", state: .unsupportedOnPlatform, notes: [note]),
                Capability(id: "cocoapods", name: "CocoaPods", state: .unsupportedOnPlatform, notes: [
                    "CocoaPods drives Xcode builds, which require macOS",
                ]),
            ]
        }
        var capabilities: [Capability] = []
        capabilities.append(await probe(
            id: "xcodebuild", name: "xcodebuild", executable: "xcodebuild",
            arguments: ["-version"], workingDirectory: workingDirectory
        ))
        var xcode = await probe(
            id: "xcode", name: "Xcode", executable: "xcode-select",
            arguments: ["--print-path"], workingDirectory: workingDirectory
        )
        xcode.name = "Xcode (active developer directory)"
        capabilities.append(xcode)
        capabilities.append(await probe(
            id: "apple.sdk", name: "Apple platform SDK", executable: "xcrun",
            arguments: ["--sdk", "macosx", "--show-sdk-path"], workingDirectory: workingDirectory
        ))
        capabilities.append(await probe(
            id: "cocoapods", name: "CocoaPods", executable: "pod",
            arguments: ["--version"], workingDirectory: workingDirectory
        ))
        return capabilities
    }
}

// MARK: - JVM, Kotlin, Gradle and Android

extension EnvironmentProbe {
    /// The JVM side of the toolchain. `kotlinc` is probed, never installed:
    /// APEX fetches no distribution and no compiler.
    func probeJVM(workingDirectory: String) async -> [Capability] {
        var capabilities: [Capability] = []
        capabilities.append(await probe(
            id: "java", name: "Java runtime", executable: "java",
            arguments: ["-version"], workingDirectory: workingDirectory
        ))
        capabilities.append(await probe(
            id: "javac", name: "Java compiler", executable: "javac",
            arguments: ["-version"], workingDirectory: workingDirectory
        ))

        var jdk = Capability(
            id: "jdk", name: "JDK installation", state: .missing,
            notes: ["neither JAVA_HOME nor a javac on PATH identified a JDK"]
        )
        let environment = ProcessInfo.processInfo.environment
        if let home = environment["JAVA_HOME"], !home.isEmpty {
            let compiler = URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent("bin/javac").path
            if FileManager.default.isExecutableFile(atPath: compiler) {
                jdk = Capability(
                    id: "jdk", name: "JDK installation", state: .configured,
                    detail: "JAVA_HOME names a JDK", path: redactor.portablePath(home),
                    notes: ["Read from JAVA_HOME; the compiler itself is reported as 'javac'."]
                )
            } else {
                jdk = Capability(
                    id: "jdk", name: "JDK installation", state: .incompatible,
                    detail: "JAVA_HOME has no bin/javac", path: redactor.portablePath(home),
                    notes: ["JAVA_HOME points at a runtime without a compiler, or at a directory that is not a JDK."]
                )
            }
        } else if let compiler = SystemProcessRunner.resolve(executable: "javac") {
            let home = URL(fileURLWithPath: compiler).deletingLastPathComponent().deletingLastPathComponent().path
            jdk = Capability(
                id: "jdk", name: "JDK installation", state: .configured,
                detail: "derived from javac on PATH", path: redactor.portablePath(home),
                notes: ["JAVA_HOME is not set; Gradle may still resolve a toolchain of its own."]
            )
        }
        capabilities.append(jdk)

        capabilities.append(await probe(
            id: "kotlinc", name: "Kotlin compiler", executable: "kotlinc",
            arguments: ["-version"], workingDirectory: workingDirectory
        ))
        capabilities.append(await probe(
            id: "gradle", name: "Gradle (host installation)", executable: "gradle",
            arguments: ["--version"], workingDirectory: workingDirectory
        ))

        if SystemProcessRunner.resolve(executable: "kotlinc-native") != nil {
            capabilities.append(await probe(
                id: "kotlin.native", name: "Kotlin/Native compiler", executable: "kotlinc-native",
                arguments: ["-version"], workingDirectory: workingDirectory
            ))
        } else {
            capabilities.append(Capability(
                id: "kotlin.native", name: "Kotlin/Native compiler", state: .missing,
                notes: ["kotlinc-native is not on PATH. APEX implements no Kotlin/Native verification, so this is reported for completeness only."]
            ))
        }
        return capabilities
    }

    /// The Android SDK, read from the filesystem. Nothing is downloaded and no
    /// SDK component is installed.
    func probeAndroid(workingDirectory: String) async -> [Capability] {
        let environment = ProcessInfo.processInfo.environment
        let candidates = [environment["ANDROID_HOME"], environment["ANDROID_SDK_ROOT"]].compactMap { $0 }.filter { !$0.isEmpty }
        guard let root = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            let note = candidates.isEmpty
                ? "Neither ANDROID_HOME nor ANDROID_SDK_ROOT is set."
                : "ANDROID_HOME or ANDROID_SDK_ROOT is set but the directory does not exist."
            return [
                Capability(id: "android.sdk", name: "Android SDK", state: .missing, notes: [note]),
                Capability(id: "android.cmdline-tools", name: "Android SDK command-line tools", state: .missing, notes: [note]),
                Capability(id: "android.platforms", name: "Installed Android platforms", state: .missing, notes: [note]),
                Capability(id: "android.build-tools", name: "Installed Android build tools", state: .missing, notes: [note]),
            ]
        }

        let sdk = URL(fileURLWithPath: root, isDirectory: true)
        func entries(_ relativePath: String) -> [String] {
            let directory = sdk.appendingPathComponent(relativePath, isDirectory: true)
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return contents.filter { !$0.hasPrefix(".") }.sorted()
        }

        var capabilities: [Capability] = [Capability(
            id: "android.sdk", name: "Android SDK", state: .configured,
            detail: "SDK root exists", path: redactor.portablePath(root),
            notes: ["Read from the filesystem. APEX installs no SDK component and runs no SDK manager."]
        )]

        let tools = entries("cmdline-tools")
        capabilities.append(Capability(
            id: "android.cmdline-tools", name: "Android SDK command-line tools",
            state: tools.isEmpty ? .missing : .configured,
            detail: tools.isEmpty ? nil : tools.joined(separator: ", "),
            notes: tools.isEmpty ? ["No cmdline-tools directory under the SDK root."] : []
        ))

        let platforms = entries("platforms")
        capabilities.append(Capability(
            id: "android.platforms", name: "Installed Android platforms",
            state: platforms.isEmpty ? .missing : .configured,
            detail: platforms.isEmpty ? nil : platforms.joined(separator: ", "),
            notes: platforms.isEmpty
                ? ["The SDK root has no installed platform, so no Android compilation can succeed against it."]
                : []
        ))

        let buildTools = entries("build-tools")
        capabilities.append(Capability(
            id: "android.build-tools", name: "Installed Android build tools",
            state: buildTools.isEmpty ? .missing : .configured,
            detail: buildTools.isEmpty ? nil : buildTools.joined(separator: ", "),
            notes: buildTools.isEmpty ? ["The SDK root has no installed build-tools release."] : []
        ))
        return capabilities
    }

    /// The inspected project's own Gradle Wrapper, read as a file.
    ///
    /// `gradlew` is not run. A wrapper script and its JAR are project-controlled
    /// executable content, and asking the wrapper its version would both execute
    /// that content and, on a cold cache, download a distribution.
    func probeProjectGradle(inventory: ProjectInventory?) -> [Capability] {
        guard let inventory else {
            return [Capability(
                id: "gradle.wrapper", name: "Project Gradle Wrapper", state: .notChecked,
                notes: ["No project inventory was supplied, so no wrapper was looked for."]
            )]
        }
        guard !inventory.gradleWrappers.isEmpty else {
            let usesGradle = inventory.components.contains { $0.buildSystems.contains(.gradle) }
            return [Capability(
                id: "gradle.wrapper", name: "Project Gradle Wrapper",
                state: usesGradle ? .missing : .notApplicable,
                notes: usesGradle
                    ? ["A Gradle build was detected but no gradle/wrapper/gradle-wrapper.properties was found."]
                    : ["No Gradle build was detected in this project."]
            )]
        }

        return inventory.gradleWrappers.enumerated().map { index, wrapper in
            let id = inventory.gradleWrappers.count == 1 ? "gradle.wrapper" : "gradle.wrapper.\(index)"
            var notes = ["Read from \(wrapper.propertiesPath). APEX does not run gradlew."]
            var state = CapabilityState.configured
            if let url = wrapper.distributionURL {
                if !url.hasPrefix("https://") {
                    state = .incompatible
                    notes.append("The distribution URL is not https. A wrapper distribution fetched over a plaintext channel is untrustworthy.")
                }
                if wrapper.distributionChecksum == nil {
                    notes.append("No distributionSha256Sum is configured, so Gradle will not verify the distribution it downloads.")
                }
            } else {
                state = .missing
                notes.append("The properties file declares no distributionUrl.")
            }
            if wrapper.jarPath == nil {
                notes.append("No gradle-wrapper.jar is present, so the wrapper could not run even if it were authorized.")
            }
            return Capability(
                id: id, name: "Project Gradle Wrapper", state: state,
                detail: wrapper.distributionURL, path: wrapper.propertiesPath, notes: notes
            )
        }
    }
}
