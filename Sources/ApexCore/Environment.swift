import Foundation

/// Whether a capability can actually be used here.
///
/// The presence of a binary is never reported as a working capability: where a
/// version command exists, APEX runs it and records the exit status. Where no
/// such command can be run safely — a project's own Gradle Wrapper, for
/// instance — the state says `configured`, meaning observed but not executed.
public enum CapabilityState: String, Codable, Sendable, CaseIterable {
    /// Found, and its version command exited 0.
    case available
    /// Found, but the version command failed or produced nothing usable.
    case presentButFailing = "present_but_failing"
    /// Observed on disk and readable, but deliberately not executed.
    case configured
    /// Not found on PATH, or the configured location does not exist.
    case missing
    /// Cannot exist on this operating system, such as xcodebuild on Linux.
    case unsupportedOnPlatform = "unsupported_on_platform"
    /// Present and runnable, but its version does not meet a stated requirement.
    case incompatible
    /// Nothing in the inspected project needs it, so its absence means nothing.
    case notApplicable = "not_applicable"
    /// Deliberately not probed, such as a container image no configuration names.
    case notChecked = "not_checked"

    /// True only for a state that proves the tool ran.
    public var isExecutable: Bool { self == .available }

    /// True when the state is an absence of evidence rather than a usable tool.
    public var withholdsCapability: Bool { self != .available }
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

/// What verification this machine can actually perform.
///
/// This type carries no behaviour so that reporting can render a stored
/// environment without linking any module that executes a subprocess.
public struct EnvironmentReport: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2
    public static let supportedSchemaVersions = [1, 2]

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

    /// Capability ids that are not `available`, out of those asked for.
    public func unmetRequirements(_ required: [String]) -> [(id: String, state: CapabilityState?)] {
        required.compactMap { id in
            let state = capability(id)?.state
            guard state != .available else { return nil }
            return (id, state)
        }
    }
}
