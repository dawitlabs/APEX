import ApexCore
import ApexDiscovery
import Foundation

/// Selects and runs checks, and returns their evidence. The engine makes no
/// judgement about the project: it only guarantees each check records what it
/// actually did.
public struct VerificationEngine: Sendable {
    public struct Request: Sendable {
        public var location: ProjectLocation
        public var configuration: ApexConfiguration
        public var inventory: ProjectInventory
        /// `nil` uses `verification.checks` from the configuration.
        public var requestedChecks: [String]?
        public var allowBuild: Bool
        public var allowTest: Bool
        public var allowManifest: Bool
        public var timeout: TimeInterval
        public var scratchDirectory: URL
        public var captureDirectory: URL?
        public var environment: EnvironmentReport

        public init(
            location: ProjectLocation,
            configuration: ApexConfiguration,
            inventory: ProjectInventory,
            requestedChecks: [String]?,
            allowBuild: Bool,
            allowTest: Bool,
            allowManifest: Bool,
            timeout: TimeInterval,
            scratchDirectory: URL,
            captureDirectory: URL?,
            environment: EnvironmentReport
        ) {
            self.location = location
            self.configuration = configuration
            self.inventory = inventory
            self.requestedChecks = requestedChecks
            self.allowBuild = allowBuild
            self.allowTest = allowTest
            self.allowManifest = allowManifest
            self.timeout = timeout
            self.scratchDirectory = scratchDirectory
            self.captureDirectory = captureDirectory
            self.environment = environment
        }
    }

    public static let availableCheckIDs: [String] = [
        SwiftSyntaxCheck.checkID,
        SwiftPMChecks.manifestCheckID,
        SwiftPMChecks.buildCheckID,
        SwiftPMChecks.testCheckID,
        AppleSDKCheck.checkID,
    ]

    public static let allKeyword = "all"

    private let runner: ProcessRunning

    public init(runner: ProcessRunning = SystemProcessRunner()) {
        self.runner = runner
    }

    /// - Throws: `ApexError.invalidArgument` when a requested check does not exist.
    public static func resolveCheckIDs(requested: [String]?, configured: [String]) throws -> [String] {
        let selection = requested ?? configured
        if selection.contains(allKeyword) { return availableCheckIDs }
        var resolved: [String] = []
        for id in selection {
            guard availableCheckIDs.contains(id) else {
                throw ApexError.invalidArgument(
                    "unknown check '\(id)'. Available: \(availableCheckIDs.joined(separator: ", ")), or '\(allKeyword)'"
                )
            }
            if !resolved.contains(id) { resolved.append(id) }
        }
        return resolved
    }

    /// Runs the selected checks one at a time. Builds and test suites are not
    /// run concurrently: they already saturate the machine on their own.
    public func run(_ request: Request) async throws -> [CheckEvidence] {
        let checkIDs = try Self.resolveCheckIDs(
            requested: request.requestedChecks,
            configured: request.configuration.verification.checks
        )
        let redactor = Redactor(
            projectRoot: request.location.root.path,
            enabled: request.configuration.reporting.portablePaths
        )
        let revision = request.inventory.git?.headRevision
        try FileManager.default.createDirectory(at: request.scratchDirectory, withIntermediateDirectories: true)

        let swiftPM = SwiftPMChecks(runner: runner, redactor: redactor)
        let context = SwiftPMChecks.Context(
            location: request.location,
            inventory: request.inventory,
            configuration: request.configuration,
            sourceRevision: revision,
            scratchDirectory: request.scratchDirectory,
            captureDirectory: request.captureDirectory,
            timeout: request.timeout
        )

        var evidence: [CheckEvidence] = []
        for id in checkIDs {
            switch id {
            case SwiftSyntaxCheck.checkID:
                evidence.append(await SwiftSyntaxCheck(runner: runner, redactor: redactor).run(
                    location: request.location,
                    inventory: request.inventory,
                    configuration: request.configuration,
                    sourceRevision: revision,
                    scratchDirectory: request.scratchDirectory,
                    timeout: request.timeout
                ))
            case SwiftPMChecks.manifestCheckID:
                evidence.append(await swiftPM.runManifest(
                    context: context,
                    authorized: request.allowManifest || request.configuration.verification.allowManifestExecution
                ))
            case SwiftPMChecks.buildCheckID:
                evidence.append(await swiftPM.runBuild(
                    context: context,
                    authorized: request.allowBuild || request.configuration.verification.allowBuildExecution
                ))
            case SwiftPMChecks.testCheckID:
                evidence.append(await swiftPM.runTest(
                    context: context,
                    authorized: request.allowTest || request.configuration.verification.allowTestExecution
                ))
            case AppleSDKCheck.checkID:
                evidence.append(AppleSDKCheck(redactor: redactor).run(
                    location: request.location,
                    environment: request.environment,
                    sourceRevision: revision
                ))
            default:
                continue
            }
        }
        return evidence
    }
}
