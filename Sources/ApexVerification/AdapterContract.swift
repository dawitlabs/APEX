import ApexCore
import ApexDiscovery
import Foundation

/// Everything a check is given. Process execution, redaction, scratch space,
/// authorization and timeouts are all supplied here, so no adapter implements
/// its own copy of them.
public struct CheckContext: Sendable {
    public var location: ProjectLocation
    public var configuration: ApexConfiguration
    public var inventory: ProjectInventory
    /// The component under verification. `nil` means the project root itself,
    /// which is the only scope when no component was detected.
    public var component: ProjectComponent?
    public var sourceRevision: String?
    public var scratchDirectory: URL
    public var captureDirectory: URL?
    public var timeout: TimeInterval
    public var authorization: ExecutionAuthorization
    public var environment: EnvironmentReport
    public var runner: ProcessRunning
    public var redactor: Redactor
    /// When this run began. A result file older than this did not come from it.
    public var runStartedAt: Date

    public init(
        location: ProjectLocation,
        configuration: ApexConfiguration,
        inventory: ProjectInventory,
        component: ProjectComponent?,
        sourceRevision: String?,
        scratchDirectory: URL,
        captureDirectory: URL?,
        timeout: TimeInterval,
        authorization: ExecutionAuthorization,
        environment: EnvironmentReport,
        runner: ProcessRunning,
        redactor: Redactor,
        runStartedAt: Date
    ) {
        self.location = location
        self.configuration = configuration
        self.inventory = inventory
        self.component = component
        self.sourceRevision = sourceRevision
        self.scratchDirectory = scratchDirectory
        self.captureDirectory = captureDirectory
        self.timeout = timeout
        self.authorization = authorization
        self.environment = environment
        self.runner = runner
        self.redactor = redactor
        self.runStartedAt = runStartedAt
    }

    /// Absolute directory the check should work in: the component root, or the
    /// project root when the component is the whole project.
    public var workingDirectory: URL {
        guard let path = component?.relativePath, path != "." else { return location.root }
        return location.root.appendingPathComponent(path, isDirectory: true)
    }

    public var portableWorkingDirectory: String {
        redactor.portablePath(workingDirectory.path)
    }

    /// The component policy that applies, merged with the top-level policy.
    public func authorization(for descriptor: CheckDescriptor) -> Bool {
        guard descriptor.executesProjectCode else { return true }
        let policy = configuration.verification.policy(forComponent: component?.id)
        switch descriptor.id {
        case let id where id.hasSuffix(".manifest"):
            return authorization.manifest || (policy?.allowManifestExecution ?? configuration.verification.allowManifestExecution)
        case let id where id.hasSuffix(".test"):
            return authorization.test || (policy?.allowTestExecution ?? configuration.verification.allowTestExecution)
        default:
            return authorization.build || (policy?.allowBuildExecution ?? configuration.verification.allowBuildExecution)
        }
    }

    /// A per-check scratch directory, created with owner-only permissions.
    public func makeScratch(_ name: String) throws -> URL {
        let directory = scratchDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }

    public func run(
        _ executable: String,
        _ arguments: [String],
        workingDirectory: URL? = nil,
        retainCapture: Bool = false
    ) async throws -> ProcessResult {
        try await runner.run(ProcessInvocation(
            executable: executable,
            arguments: arguments,
            workingDirectory: (workingDirectory ?? self.workingDirectory).path,
            timeout: timeout,
            retainCaptureDirectory: retainCapture ? captureDirectory : nil
        ))
    }
}

/// What an ecosystem adapter contributes.
///
/// The interface is deliberately narrow: an adapter declares which checks it
/// owns and what each needs, says which components it can verify, and runs one
/// check. Discovery, configuration, process execution, redaction, evidence
/// persistence and report rendering are shared and are not part of this
/// protocol.
public protocol EcosystemAdapter: Sendable {
    var ecosystem: Ecosystem { get }
    var checks: [CheckDescriptor] { get }

    /// The checks `apex init` records for a project where this adapter's
    /// ecosystem was discovered. None of them may execute project code:
    /// detecting an ecosystem is not consent to run its build.
    var defaultCheckIDs: [String] { get }

    /// True when this adapter can verify the component. A `nil` component means
    /// the project root, with nothing detected.
    func claims(_ component: ProjectComponent?) -> Bool

    /// Runs one of this adapter's checks. The implementation must return
    /// evidence on every path, including every failure.
    func run(checkID: String, context: CheckContext) async -> CheckEvidence
}

public extension EcosystemAdapter {
    func descriptor(_ id: String) -> CheckDescriptor? {
        checks.first { $0.id == id }
    }
}

/// Assembles evidence so every exit path of every check records the same shared
/// fields, including the component and ecosystem the result belongs to.
public struct EvidenceBuilder: Sendable {
    public let descriptor: CheckDescriptor
    public let checkVersion: Int
    public let context: CheckContext
    public let started: Date

    public init(descriptor: CheckDescriptor, checkVersion: Int, context: CheckContext, started: Date = Date()) {
        self.descriptor = descriptor
        self.checkVersion = checkVersion
        self.context = context
        self.started = started
    }

    public func finish(
        outcome: CheckOutcome,
        summary: String,
        toolchain: ToolchainIdentity? = nil,
        commands: [CommandRecord] = [],
        files: FileTally? = nil,
        testCounts: TestCounts? = nil,
        diagnostics: [Diagnostic] = [],
        limitations: [String] = [],
        artifacts: [ArtifactReference] = []
    ) -> CheckEvidence {
        CheckEvidence(
            checkID: descriptor.id,
            checkVersion: checkVersion,
            title: descriptor.title,
            outcome: outcome,
            summary: summary,
            startedAt: started,
            durationSeconds: Date().timeIntervalSince(started),
            workingDirectory: context.portableWorkingDirectory,
            componentID: context.component?.id,
            ecosystem: descriptor.ecosystem?.rawValue,
            sourceRevision: context.sourceRevision,
            toolchain: toolchain,
            commands: commands,
            files: files,
            testCounts: testCounts,
            diagnostics: diagnostics,
            limitations: limitations,
            artifacts: artifacts
        )
    }

    /// The one shape every unauthorized check returns: nothing ran, and the
    /// evidence says how to authorize it.
    public func notAuthorized(summary: String, flag: String, setting: String, extra: [String] = []) -> CheckEvidence {
        finish(
            outcome: .notExecuted,
            summary: summary,
            limitations: ["Pass \(flag), or set \(setting), to run it."] + extra
        )
    }
}

/// The adapters APEX ships, in a fixed order.
///
/// A static list, not a plugin loader: adapters are compiled in, and adding one
/// is a code change with a code review ([ADR 0004](Documentation/decisions/0004-no-plugin-system.md)).
public struct AdapterRegistry: Sendable {
    public let adapters: [any EcosystemAdapter]

    public init(adapters: [any EcosystemAdapter]) {
        self.adapters = adapters
    }

    public var descriptors: [CheckDescriptor] {
        adapters.flatMap(\.checks)
    }

    public var checkIDs: [String] {
        descriptors.map(\.id)
    }

    public func adapter(forCheck id: String) -> (any EcosystemAdapter)? {
        adapters.first { $0.descriptor(id) != nil }
    }

    public func descriptor(_ id: String) -> CheckDescriptor? {
        descriptors.first { $0.id == id }
    }

    public func adapters(ecosystem: Ecosystem) -> [any EcosystemAdapter] {
        adapters.filter { $0.ecosystem == ecosystem }
    }

    /// The default checks for a project, taken from the ecosystems discovery
    /// actually observed rather than from a fixed list.
    ///
    /// A component whose ecosystem no adapter claims contributes nothing, and a
    /// project where nothing was discovered yields an empty list: naming a
    /// check for an ecosystem that is not present would be a classification
    /// APEX has no evidence for.
    public func defaultChecks(for inventory: ProjectInventory) -> [String] {
        let onComponents = Set(inventory.components.compactMap(\.ecosystem))
        // An ecosystem and a source language share one spelling in the shared
        // vocabulary, so a language with no adapter maps to no ecosystem.
        let sources = inventory.productionSources + inventory.testSources + inventory.unclassifiedSources
        let inSources = Set(sources.compactMap { Ecosystem(rawValue: $0.language.rawValue) })
        return adapters.filter { adapter in
            if onComponents.contains(adapter.ecosystem) { return true }
            // No manifest means no component. An adapter that verifies a bare
            // project root still applies where its own sources are present.
            return adapter.claims(nil) && inSources.contains(adapter.ecosystem)
        }.flatMap(\.defaultCheckIDs)
    }
}
