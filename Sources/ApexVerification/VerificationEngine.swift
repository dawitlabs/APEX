import ApexCore
import ApexDiscovery
import Foundation

/// Which part of the repository a run covers.
public enum ComponentSelection: Sendable, Equatable {
    /// The project root's component, or the only component there is. A
    /// repository with several independent components and no root component is
    /// refused rather than guessed at.
    case automatic
    case component(String)
    case ecosystem(Ecosystem)
    case allComponents
}

/// Selects and runs checks, and returns their evidence.
///
/// The engine makes no judgement about the project: it resolves what to run,
/// hands each check a context, and guarantees every check records what it
/// actually did. Which checks exist comes from the adapters it is given, so the
/// engine holds no Swift-specific or Kotlin-specific knowledge.
public struct VerificationEngine: Sendable {
    public struct Request: Sendable {
        public var location: ProjectLocation
        public var configuration: ApexConfiguration
        public var inventory: ProjectInventory
        /// `nil` uses `verification.checks` from the configuration.
        public var requestedChecks: [String]?
        public var selection: ComponentSelection
        public var authorization: ExecutionAuthorization
        public var timeout: TimeInterval
        public var scratchDirectory: URL
        public var captureDirectory: URL?
        public var environment: EnvironmentReport
        public var runStartedAt: Date

        public init(
            location: ProjectLocation,
            configuration: ApexConfiguration,
            inventory: ProjectInventory,
            requestedChecks: [String]?,
            selection: ComponentSelection = .automatic,
            authorization: ExecutionAuthorization = .none,
            timeout: TimeInterval,
            scratchDirectory: URL,
            captureDirectory: URL?,
            environment: EnvironmentReport,
            runStartedAt: Date = Date()
        ) {
            self.location = location
            self.configuration = configuration
            self.inventory = inventory
            self.requestedChecks = requestedChecks
            self.selection = selection
            self.authorization = authorization
            self.timeout = timeout
            self.scratchDirectory = scratchDirectory
            self.captureDirectory = captureDirectory
            self.environment = environment
            self.runStartedAt = runStartedAt
        }
    }

    public static let allKeyword = "all"

    public let registry: AdapterRegistry
    private let runner: ProcessRunning

    public init(registry: AdapterRegistry, runner: ProcessRunning = SystemProcessRunner()) {
        self.registry = registry
        self.runner = runner
    }

    public var availableCheckIDs: [String] { registry.checkIDs }

    /// - Throws: `ApexError.invalidArgument` when a requested check does not exist.
    public func resolveCheckIDs(requested: [String]?, configured: [String]) throws -> [String] {
        let selection = requested ?? configured
        if selection.contains(Self.allKeyword) { return availableCheckIDs }
        var resolved: [String] = []
        for id in selection {
            guard availableCheckIDs.contains(id) else {
                throw ApexError.invalidArgument(
                    "unknown check '\(id)'. Available: \(availableCheckIDs.joined(separator: ", ")), or '\(Self.allKeyword)'"
                )
            }
            if !resolved.contains(id) { resolved.append(id) }
        }
        return resolved
    }

    /// Resolves the components a run covers.
    ///
    /// - Throws: `ApexError.invalidArgument` when a named component does not
    ///   exist, or when a repository holds several components and none of them
    ///   is the obvious one. APEX never picks an application for the user.
    public static func resolveComponents(
        selection: ComponentSelection,
        inventory: ProjectInventory
    ) throws -> [ProjectComponent?] {
        switch selection {
        case .component(let id):
            guard let component = inventory.component(id: id) else {
                let known = inventory.components.map(\.id)
                throw ApexError.invalidArgument(
                    known.isEmpty
                        ? "no component '\(id)': this project has no detected components"
                        : "no component '\(id)'. Detected: \(known.joined(separator: ", "))"
                )
            }
            return [component]
        case .ecosystem(let ecosystem):
            return inventory.components(ecosystem: ecosystem)
        case .allComponents:
            return inventory.components.isEmpty ? [nil] : inventory.components
        case .automatic:
            if inventory.components.isEmpty { return [nil] }
            if inventory.components.count == 1 { return [inventory.components[0]] }
            let atRoot = inventory.components.filter { $0.relativePath == "." }
            if atRoot.count == 1 { return [atRoot[0]] }
            throw ApexError.invalidArgument(
                """
                this project has \(inventory.components.count) components and no single component at its root, so APEX will not choose one for you. \
                Select with --component <id>, --ecosystem <swift|kotlin>, or --all-components. Detected: \(inventory.components.map(\.id).joined(separator: ", "))
                """
            )
        }
    }

    /// Runs the selected checks one at a time. Builds and test suites are not
    /// run concurrently: they already saturate the machine on their own.
    public func run(_ request: Request) async throws -> [CheckEvidence] {
        let checkIDs = try resolveCheckIDs(
            requested: request.requestedChecks,
            configured: request.configuration.verification.checks
        )
        let components = try Self.resolveComponents(selection: request.selection, inventory: request.inventory)
        let redactor = Redactor(
            projectRoot: request.location.root.path,
            enabled: request.configuration.reporting.portablePaths
        )
        let revision = request.inventory.git?.headRevision
        try FileManager.default.createDirectory(
            at: request.scratchDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        func context(for component: ProjectComponent?) -> CheckContext {
            CheckContext(
                location: request.location,
                configuration: request.configuration,
                inventory: request.inventory,
                component: component,
                sourceRevision: revision,
                scratchDirectory: request.scratchDirectory,
                captureDirectory: request.captureDirectory,
                timeout: request.timeout,
                authorization: request.authorization,
                environment: request.environment,
                runner: runner,
                redactor: redactor,
                runStartedAt: request.runStartedAt
            )
        }

        var evidence: [CheckEvidence] = []
        for id in checkIDs {
            guard let adapter = registry.adapter(forCheck: id), let descriptor = adapter.descriptor(id) else {
                continue
            }
            let scopes = components.filter { adapter.claims($0) }
            guard !scopes.isEmpty else {
                // Stamped with the component it was evaluated against, so a
                // skipped check keys the same way in apex diff as a run one.
                evidence.append(Self.noMatchingScope(
                    descriptor: descriptor,
                    context: context(for: components.first ?? nil),
                    selection: request.selection,
                    inventory: request.inventory
                ))
                continue
            }
            for component in scopes {
                let componentContext = context(for: component)
                let checkPolicy = request.configuration.verification.policy(forComponent: component?.id)
                if let allowed = checkPolicy?.checks, !allowed.contains(id), !allowed.contains(Self.allKeyword) {
                    evidence.append(EvidenceBuilder(descriptor: descriptor, checkVersion: 1, context: componentContext).finish(
                        outcome: .skipped,
                        summary: "This component's configuration does not list '\(id)' among its checks.",
                        limitations: ["Add '\(id)' to verification.components[\(component?.id ?? "")].checks to run it here."]
                    ))
                    continue
                }
                evidence.append(await adapter.run(checkID: id, context: componentContext))
            }
        }
        return evidence
    }

    /// A check with nothing in scope is skipped, with the reason recorded. It is
    /// never silently dropped: a missing check in a report is indistinguishable
    /// from a check nobody ever defined.
    static func noMatchingScope(
        descriptor: CheckDescriptor,
        context: CheckContext,
        selection: ComponentSelection,
        inventory: ProjectInventory
    ) -> CheckEvidence {
        let scopeText: String
        switch selection {
        case .automatic: scopeText = "the selected component"
        case .allComponents: scopeText = "any component in this project"
        case .component(let id): scopeText = "component '\(id)'"
        case .ecosystem(let ecosystem): scopeText = "any \(ecosystem.rawValue) component"
        }
        return EvidenceBuilder(descriptor: descriptor, checkVersion: 1, context: context).finish(
            outcome: .skipped,
            summary: "Nothing in \(scopeText) is verifiable by '\(descriptor.id)', so it did not run.",
            limitations: [
                "Detected components: \(inventory.components.isEmpty ? "none" : inventory.components.map(\.id).joined(separator: ", ")).",
                "A skipped check establishes nothing about this project.",
            ]
        )
    }
}
