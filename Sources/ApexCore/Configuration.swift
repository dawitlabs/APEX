import Foundation

/// On-disk APEX configuration (`.apex/config.json`).
///
/// The schema version is checked before any other field is decoded so that a
/// newer configuration fails with an explicit message instead of a Codable error.
public struct ApexConfiguration: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 3
    /// Versions 1 and 2 are read unchanged. Every field added since is
    /// optional, so an APEX 0.1 configuration stays valid and is never
    /// rewritten (ADR 0009).
    public static let supportedSchemaVersions = [1, 2, 3]
    public static let defaultRelativePath = ".apex/config.json"

    public var schemaVersion: Int
    public var project: ProjectIdentity
    public var discovery: DiscoveryOptions
    public var verification: VerificationPolicy
    public var reporting: ReportingOptions
    /// Policy analysis. Added in schema 3; absent means the default policy,
    /// which runs every applicable rule that needs no configuration. A
    /// configuration written by APEX 0.1 or 0.2 therefore audits without being
    /// rewritten.
    public var sentinel: SentinelPolicy?

    public init(
        schemaVersion: Int = ApexConfiguration.currentSchemaVersion,
        project: ProjectIdentity,
        discovery: DiscoveryOptions = DiscoveryOptions(),
        verification: VerificationPolicy = VerificationPolicy(),
        reporting: ReportingOptions = ReportingOptions(),
        sentinel: SentinelPolicy? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.project = project
        self.discovery = discovery
        self.verification = verification
        self.reporting = reporting
        self.sentinel = sentinel
    }

    /// Decoded so that a hand-written configuration may name only its schema
    /// version and its project.
    ///
    /// `discovery`, `verification` and `reporting` all have defaults that APEX
    /// applies when it writes a configuration, and the synthesized decoder
    /// nevertheless required all three to be spelled out, so the smallest file
    /// a reader would expect to work was rejected. Supplying the same defaults
    /// here is backward compatible in the direction that matters: every
    /// configuration that decoded before decodes to the same value, and some
    /// that did not now decode. The only field with no default remains
    /// `project`, because APEX does not name a project for its owner.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // schemaVersion and project stay required. A version that is absent
        // cannot be defaulted safely in a versioned format — `decode(from:)`
        // probes for it before this runs, and a future APEX reading an old file
        // with no version would have to guess — and APEX does not name a
        // project for its owner.
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        project = try container.decode(ProjectIdentity.self, forKey: .project)
        discovery = try container.decodeIfPresent(DiscoveryOptions.self, forKey: .discovery) ?? DiscoveryOptions()
        verification = try container.decodeIfPresent(VerificationPolicy.self, forKey: .verification) ?? VerificationPolicy()
        reporting = try container.decodeIfPresent(ReportingOptions.self, forKey: .reporting) ?? ReportingOptions()
        sentinel = try container.decodeIfPresent(SentinelPolicy.self, forKey: .sentinel)
    }

    /// The policy an audit runs under, which is the declared one or the
    /// default. Never nil, so a caller cannot forget the unconfigured case.
    public var sentinelPolicy: SentinelPolicy { sentinel ?? .default }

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
        /// File names ending with one of these are not classified as sources.
        /// Added in schema 2; absent means no file-level exclusion.
        public var excludedSourceSuffixes: [String]?

        public init(
            sourceRoots: [String] = [],
            excludedDirectories: [String] = DiscoveryOptions.defaultExcludedDirectories,
            followSymlinks: Bool = false,
            maximumFileCount: Int = 50_000,
            excludedSourceSuffixes: [String]? = nil
        ) {
            self.sourceRoots = sourceRoots
            self.excludedDirectories = excludedDirectories
            self.followSymlinks = followSymlinks
            self.maximumFileCount = maximumFileCount
            self.excludedSourceSuffixes = excludedSourceSuffixes
        }
    }

    /// Per-component verification policy, selected by the component id that
    /// `apex inspect` prints. A component with no entry uses the top-level policy.
    public struct ComponentPolicy: Codable, Equatable, Sendable {
        public var id: String
        public var checks: [String]?
        public var allowBuildExecution: Bool?
        public var allowTestExecution: Bool?
        public var allowManifestExecution: Bool?

        public init(
            id: String,
            checks: [String]? = nil,
            allowBuildExecution: Bool? = nil,
            allowTestExecution: Bool? = nil,
            allowManifestExecution: Bool? = nil
        ) {
            self.id = id
            self.checks = checks
            self.allowBuildExecution = allowBuildExecution
            self.allowTestExecution = allowTestExecution
            self.allowManifestExecution = allowManifestExecution
        }
    }

    /// Swift-adapter settings. Type checking needs a compilation context, so the
    /// source groups it may check are stated here rather than guessed.
    public struct SwiftPolicy: Codable, Equatable, Sendable {
        /// Each group is type-checked as one compiler invocation, with every
        /// file in the group on the command line. Paths are relative to the
        /// project root.
        public var typecheckSourceGroups: [[String]]?
        /// When no group is configured, type-check the files APEX judges
        /// self-contained. Defaults to true.
        public var typecheckSelfContainedSources: Bool?

        public init(typecheckSourceGroups: [[String]]? = nil, typecheckSelfContainedSources: Bool? = nil) {
            self.typecheckSourceGroups = typecheckSourceGroups
            self.typecheckSelfContainedSources = typecheckSelfContainedSources
        }
    }

    /// Kotlin-adapter settings. Nothing here is inferred from the project: a
    /// Gradle task is run only when it is named.
    public struct KotlinPolicy: Codable, Equatable, Sendable {
        /// Gradle tasks authorized for `kotlin.gradle.compile`. No default:
        /// `compileKotlin` does not exist in every Gradle build.
        public var gradleCompileTasks: [String]?
        /// Gradle tasks authorized for `kotlin.gradle.test`.
        public var gradleTestTasks: [String]?
        /// Use the project's own `gradlew`. Defaults to false: a wrapper script
        /// and its JAR are project-controlled executable content.
        public var allowProjectWrapper: Bool?
        /// Pass `--offline` to Gradle. Defaults to true.
        public var offline: Bool?
        /// Directories, relative to the component, holding JUnit XML results.
        /// Defaults to `build/test-results`.
        public var testResultDirectories: [String]?
        /// Files, relative to the project root, holding self-contained Kotlin
        /// sources for `kotlin.compile`.
        public var standaloneSources: [String]?

        public init(
            gradleCompileTasks: [String]? = nil,
            gradleTestTasks: [String]? = nil,
            allowProjectWrapper: Bool? = nil,
            offline: Bool? = nil,
            testResultDirectories: [String]? = nil,
            standaloneSources: [String]? = nil
        ) {
            self.gradleCompileTasks = gradleCompileTasks
            self.gradleTestTasks = gradleTestTasks
            self.allowProjectWrapper = allowProjectWrapper
            self.offline = offline
            self.testResultDirectories = testResultDirectories
            self.standaloneSources = standaloneSources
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
        /// Registry digest the configured image is expected to have. When set,
        /// `apex doctor` reports a mismatch as `incompatible`.
        public var dockerImageDigest: String?
        /// Ecosystems to verify. Absent means every ecosystem APEX detects.
        public var ecosystems: [String]?
        /// Components to verify, and their per-component overrides.
        public var components: [ComponentPolicy]?
        /// Capability ids `apex doctor --require` must find available.
        public var requiredCapabilities: [String]?
        public var swift: SwiftPolicy?
        public var kotlin: KotlinPolicy?

        public init(
            allowBuildExecution: Bool = false,
            allowTestExecution: Bool = false,
            allowManifestExecution: Bool = false,
            checks: [String] = ["swift.syntax"],
            timeoutSeconds: Int = 600,
            maximumParallelProcesses: Int = 2,
            dockerImage: String? = nil,
            dockerImageDigest: String? = nil,
            ecosystems: [String]? = nil,
            components: [ComponentPolicy]? = nil,
            requiredCapabilities: [String]? = nil,
            swift: SwiftPolicy? = nil,
            kotlin: KotlinPolicy? = nil
        ) {
            self.allowBuildExecution = allowBuildExecution
            self.allowTestExecution = allowTestExecution
            self.allowManifestExecution = allowManifestExecution
            self.checks = checks
            self.timeoutSeconds = timeoutSeconds
            self.maximumParallelProcesses = maximumParallelProcesses
            self.dockerImage = dockerImage
            self.dockerImageDigest = dockerImageDigest
            self.ecosystems = ecosystems
            self.components = components
            self.requiredCapabilities = requiredCapabilities
            self.swift = swift
            self.kotlin = kotlin
        }

        public func policy(forComponent id: String?) -> ComponentPolicy? {
            guard let id else { return nil }
            return components?.first { $0.id == id }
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
        guard Self.supportedSchemaVersions.contains(schemaVersion) else {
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
        for raw in verification.ecosystems ?? [] {
            _ = try Ecosystem.parse(raw)
        }
        for group in verification.swift?.typecheckSourceGroups ?? [] {
            guard !group.isEmpty else {
                throw ApexError.configurationInvalid(reason: "verification.swift.typecheckSourceGroups must not contain an empty group")
            }
            for path in group {
                try Self.requireInsideRoot(path, field: "verification.swift.typecheckSourceGroups")
            }
        }
        for path in verification.kotlin?.standaloneSources ?? [] {
            try Self.requireInsideRoot(path, field: "verification.kotlin.standaloneSources")
        }
        for path in verification.kotlin?.testResultDirectories ?? [] {
            try Self.requireInsideRoot(path, field: "verification.kotlin.testResultDirectories")
        }
        return self
    }

    /// Shared with the Sentinel policy validator, which has the same rule to
    /// enforce on its own paths: inside the root, no absolute path, no "..".
    public static func requireInsideRoot(_ path: String, field: String) throws {
        guard !path.hasPrefix("/") else {
            throw ApexError.configurationInvalid(reason: "\(field): '\(path)' must be relative to the project root")
        }
        guard !path.split(separator: "/").contains("..") else {
            throw ApexError.configurationInvalid(reason: "\(field): '\(path)' must not escape the project root")
        }
    }

    public static func decode(from data: Data) throws -> ApexConfiguration {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        let probe: SchemaProbe
        do {
            probe = try ApexJSON.decoder().decode(SchemaProbe.self, from: data)
        } catch {
            throw ApexError.configurationInvalid(reason: "not valid APEX JSON (expected an object with schemaVersion): \(error.localizedDescription)")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        do {
            return try ApexJSON.decoder().decode(ApexConfiguration.self, from: data).validated()
        } catch let error as ApexError {
            throw error
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(
                reason: "\(Self.defaultRelativePath) is malformed: \(DecodingDiagnostic.describe(error))"
            )
        }
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }
}
