import Foundation

/// On-disk APEX configuration (`.apex/config.json`).
///
/// The schema version is checked before any other field is decoded so that a
/// newer configuration fails with an explicit message instead of a Codable error.
public struct ApexConfiguration: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let defaultRelativePath = ".apex/config.json"

    public var schemaVersion: Int
    public var project: ProjectIdentity
    public var discovery: DiscoveryOptions
    public var verification: VerificationPolicy
    public var reporting: ReportingOptions

    public init(
        schemaVersion: Int = ApexConfiguration.currentSchemaVersion,
        project: ProjectIdentity,
        discovery: DiscoveryOptions = DiscoveryOptions(),
        verification: VerificationPolicy = VerificationPolicy(),
        reporting: ReportingOptions = ReportingOptions()
    ) {
        self.schemaVersion = schemaVersion
        self.project = project
        self.discovery = discovery
        self.verification = verification
        self.reporting = reporting
    }

    public struct ProjectIdentity: Codable, Equatable, Sendable {
        public var name: String
        /// Recorded only when the owner states it; APEX never writes an inferred kind here.
        public var kind: String?

        public init(name: String, kind: String? = nil) {
            self.name = name
            self.kind = kind
        }
    }

    public struct DiscoveryOptions: Codable, Equatable, Sendable {
        public static let defaultExcludedDirectories = [
            ".apex", ".build", ".claude/worktrees", ".git", ".swiftpm", "Build", "Carthage",
            "DerivedData", "Pods", "build", "node_modules",
        ]

        /// Directories to scan, relative to the project root. Empty means the whole root.
        public var sourceRoots: [String]
        /// A plain name matches any directory with that name; an entry containing `/`
        /// matches a path relative to the project root.
        public var excludedDirectories: [String]
        public var followSymlinks: Bool
        /// Hard ceiling on files inspected, so a mistargeted root cannot walk a whole disk.
        public var maximumFileCount: Int

        public init(
            sourceRoots: [String] = [],
            excludedDirectories: [String] = DiscoveryOptions.defaultExcludedDirectories,
            followSymlinks: Bool = false,
            maximumFileCount: Int = 50_000
        ) {
            self.sourceRoots = sourceRoots
            self.excludedDirectories = excludedDirectories
            self.followSymlinks = followSymlinks
            self.maximumFileCount = maximumFileCount
        }
    }

    /// Executing a project's manifests, build or tests runs project-controlled code.
    /// Both switches default to `false`: authorization is opt-in, per project.
    public struct VerificationPolicy: Codable, Equatable, Sendable {
        public var allowBuildExecution: Bool
        public var allowTestExecution: Bool
        public var allowManifestExecution: Bool
        public var checks: [String]
        public var timeoutSeconds: Int
        public var maximumParallelProcesses: Int
        /// Container image used by the documented Docker workflow, probed by `apex doctor`.
        public var dockerImage: String?

        public init(
            allowBuildExecution: Bool = false,
            allowTestExecution: Bool = false,
            allowManifestExecution: Bool = false,
            checks: [String] = ["swift.syntax"],
            timeoutSeconds: Int = 600,
            maximumParallelProcesses: Int = 2,
            dockerImage: String? = nil
        ) {
            self.allowBuildExecution = allowBuildExecution
            self.allowTestExecution = allowTestExecution
            self.allowManifestExecution = allowManifestExecution
            self.checks = checks
            self.timeoutSeconds = timeoutSeconds
            self.maximumParallelProcesses = maximumParallelProcesses
            self.dockerImage = dockerImage
        }
    }

    public struct ReportingOptions: Codable, Equatable, Sendable {
        public var evidenceDirectory: String
        /// Rewrite the project root and the user's home directory as placeholders.
        public var portablePaths: Bool

        public init(evidenceDirectory: String = ".apex/evidence", portablePaths: Bool = true) {
            self.evidenceDirectory = evidenceDirectory
            self.portablePaths = portablePaths
        }
    }

    public static func makeDefault(projectName: String) -> ApexConfiguration {
        ApexConfiguration(project: ProjectIdentity(name: projectName))
    }

    public func validated() throws -> ApexConfiguration {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        guard !project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ApexError.configurationInvalid(reason: "project.name must not be empty")
        }
        guard verification.timeoutSeconds > 0 else {
            throw ApexError.configurationInvalid(reason: "verification.timeoutSeconds must be greater than zero")
        }
        guard verification.maximumParallelProcesses >= 1 else {
            throw ApexError.configurationInvalid(reason: "verification.maximumParallelProcesses must be at least 1")
        }
        guard discovery.maximumFileCount > 0 else {
            throw ApexError.configurationInvalid(reason: "discovery.maximumFileCount must be greater than zero")
        }
        for path in discovery.sourceRoots + discovery.excludedDirectories {
            guard !path.hasPrefix("/") else {
                throw ApexError.configurationInvalid(reason: "'\(path)' must be relative to the project root")
            }
            guard !path.split(separator: "/").contains("..") else {
                throw ApexError.configurationInvalid(reason: "'\(path)' must not escape the project root")
            }
        }
        guard !reporting.evidenceDirectory.hasPrefix("/"),
              !reporting.evidenceDirectory.split(separator: "/").contains("..") else {
            throw ApexError.configurationInvalid(reason: "reporting.evidenceDirectory must be inside the project root")
        }
        return self
    }

    public static func decode(from data: Data) throws -> ApexConfiguration {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        let probe: SchemaProbe
        do {
            probe = try ApexJSON.decoder().decode(SchemaProbe.self, from: data)
        } catch {
            throw ApexError.configurationInvalid(reason: "not valid APEX JSON (expected an object with schemaVersion): \(error.localizedDescription)")
        }
        guard probe.schemaVersion == currentSchemaVersion else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        do {
            return try ApexJSON.decoder().decode(ApexConfiguration.self, from: data).validated()
        } catch let error as ApexError {
            throw error
        } catch {
            throw ApexError.configurationInvalid(reason: String(describing: error))
        }
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }
}
