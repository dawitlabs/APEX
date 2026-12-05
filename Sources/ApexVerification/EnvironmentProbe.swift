import ApexCore
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// Whether a capability can actually be used here. The presence of a binary is
/// never reported as a working capability: APEX runs its version command and
/// records the exit status.
public enum CapabilityState: String, Codable, Sendable {
    /// Found, and its version command exited 0.
    case available
    /// Found, but the version command failed or produced nothing usable.
    case presentButFailing = "present_but_failing"
    /// Not found on PATH.
    case missing
    /// Cannot exist on this operating system, such as xcodebuild on Linux.
    case unsupportedOnPlatform = "unsupported_on_platform"
    /// Deliberately not probed, such as a container image no configuration names.
    case notChecked = "not_checked"
}

public struct Capability: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var state: CapabilityState
    public var detail: String?
    public var path: String?
    public var exitCode: Int32?
    public var notes: [String]

    public init(
        id: String,
        name: String,
        state: CapabilityState,
        detail: String? = nil,
        path: String? = nil,
        exitCode: Int32? = nil,
        notes: [String] = []
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.detail = detail
        self.path = path
        self.exitCode = exitCode
        self.notes = notes
    }

    public var summary: CapabilitySummary {
        CapabilitySummary(id: id, state: state.rawValue, detail: detail)
    }
}

public struct EnvironmentReport: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var generatedAt: Date
    public var operatingSystem: String
    public var operatingSystemVersion: String
    public var architecture: String
    public var capabilities: [Capability]
    /// True only where an Apple SDK and xcodebuild are both usable.
    public var appleVerificationAvailable: Bool
    public var notes: [String]

    public init(
        schemaVersion: Int = EnvironmentReport.currentSchemaVersion,
        generatedAt: Date,
        operatingSystem: String,
        operatingSystemVersion: String,
        architecture: String,
        capabilities: [Capability],
        appleVerificationAvailable: Bool,
        notes: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.operatingSystem = operatingSystem
        self.operatingSystemVersion = operatingSystemVersion
        self.architecture = architecture
        self.capabilities = capabilities
        self.appleVerificationAvailable = appleVerificationAvailable
        self.notes = notes
    }

    public func capability(_ id: String) -> Capability? {
        capabilities.first { $0.id == id }
    }
}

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

    public func run(configuration: ApexConfiguration? = nil, workingDirectory: String = FileManager.default.currentDirectoryPath) async -> EnvironmentReport {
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
            capabilities.append(await probeDockerImage(image, workingDirectory: workingDirectory))
        } else {
            capabilities.append(Capability(
                id: "docker.image", name: "Configured Swift container image", state: .notChecked,
                notes: ["Set verification.dockerImage in .apex/config.json to have APEX probe a specific image. APEX never pulls images."]
            ))
        }

        capabilities.append(contentsOf: await probeApplePlatform(workingDirectory: workingDirectory))

        let sdk = capabilities.first { $0.id == "apple.sdk" }
        let xcodebuild = capabilities.first { $0.id == "xcodebuild" }
        let appleAvailable = sdk?.state == .available && xcodebuild?.state == .available

        var notes: [String] = []
        if !Self.platformSupportsAppleSDK {
            notes.append("This host is \(Self.currentOperatingSystem). Apple SDK, xcodebuild and physical-device verification are unavailable here; that is a host limitation, not a project defect.")
        }
        notes.append("A capability marked 'available' means its version command exited 0. It does not prove the tool will succeed on this project.")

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

    private func probe(id: String, name: String, executable: String, arguments: [String], workingDirectory: String) async -> Capability {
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

    private func probeDockerImage(_ image: String, workingDirectory: String) async -> Capability {
        guard let docker = SystemProcessRunner.resolve(executable: "docker") else {
            return Capability(
                id: "docker.image", name: "Configured Swift container image \(image)", state: .missing,
                notes: ["docker is not on PATH, so the configured image cannot be checked"]
            )
        }
        do {
            let result = try await runner.run(ProcessInvocation(
                executable: docker,
                arguments: ["image", "inspect", image, "--format", "{{.Id}}"],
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
            let digest = result.standardOutput.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return Capability(
                id: "docker.image", name: "Configured Swift container image \(image)", state: .available,
                detail: "\(image) (\(digest.prefix(19)))", exitCode: result.exitCode
            )
        } catch {
            return Capability(
                id: "docker.image", name: "Configured Swift container image \(image)", state: .presentButFailing,
                notes: ["could not query docker: \(error)"]
            )
        }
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
