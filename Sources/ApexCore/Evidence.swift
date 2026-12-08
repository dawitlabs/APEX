import Foundation

/// What a check actually established. A check that did not run is never `passed`.
public enum CheckOutcome: String, Codable, Sendable, CaseIterable {
    /// The check ran and the property it verifies holds.
    case passed
    /// The check ran and found a defect in the inspected project.
    case failed
    /// Deliberately not run: policy, configuration, or nothing applicable to check.
    case skipped
    /// Cannot be run in this environment at all, such as an Apple SDK check on Linux.
    case unsupported
    /// Not authorized to run, such as a build before `--allow-build`.
    case notExecuted = "not_executed"
    /// The tool ran but its result does not support a verdict, such as unparseable
    /// test output or a test command that executed zero tests.
    case inconclusive
    /// APEX itself failed: missing toolchain, crashed subprocess, unreadable paths.
    case infrastructureError = "infrastructure_error"

    /// Only `passed` is a positive verification result.
    public var isPassing: Bool { self == .passed }

    /// Outcomes that must stop a project being described as verified.
    public var withholdsAssurance: Bool {
        switch self {
        case .passed: return false
        case .failed, .inconclusive, .infrastructureError: return true
        case .skipped, .unsupported, .notExecuted: return true
        }
    }

    /// Outcomes that are an actual problem rather than an absence of evidence.
    public var isAdverse: Bool {
        switch self {
        case .failed, .infrastructureError: return true
        case .passed, .skipped, .unsupported, .notExecuted, .inconclusive: return false
        }
    }
}

public struct Diagnostic: Codable, Sendable, Equatable {
    public enum Severity: String, Codable, Sendable { case error, warning, note }

    public var severity: Severity
    public var file: String?
    public var line: Int?
    public var column: Int?
    public var message: String

    public init(severity: Severity, file: String? = nil, line: Int? = nil, column: Int? = nil, message: String) {
        self.severity = severity
        self.file = file
        self.line = line
        self.column = column
        self.message = message
    }
}

/// Per-framework test counts. `executed == nil` means the output could not be
/// parsed and the count is genuinely unknown, which is not the same as zero.
public struct FrameworkTestCounts: Codable, Sendable, Equatable {
    public var framework: String
    public var executed: Int?
    public var failed: Int?
    public var source: String

    public init(framework: String, executed: Int?, failed: Int?, source: String) {
        self.framework = framework
        self.executed = executed
        self.failed = failed
        self.source = source
    }
}

public struct TestCounts: Codable, Sendable, Equatable {
    /// Total test cases executed, summed across frameworks. `nil` means unknown.
    public var executed: Int?
    public var failed: Int?
    public var frameworks: [FrameworkTestCounts]
    /// Test files on disk. A test file is not a test suite and not a test case.
    public var testFilesDiscovered: Int?

    public init(executed: Int?, failed: Int?, frameworks: [FrameworkTestCounts] = [], testFilesDiscovered: Int? = nil) {
        self.executed = executed
        self.failed = failed
        self.frameworks = frameworks
        self.testFilesDiscovered = testFilesDiscovered
    }
}

public struct FileTally: Codable, Sendable, Equatable {
    public var discovered: Int
    public var attempted: Int
    public var passed: Int
    public var failed: Int
    public var skipped: Int

    public init(discovered: Int = 0, attempted: Int = 0, passed: Int = 0, failed: Int = 0, skipped: Int = 0) {
        self.discovered = discovered
        self.attempted = attempted
        self.passed = passed
        self.failed = failed
        self.skipped = skipped
    }
}

/// A command as executed, with arguments redacted and paths made portable.
public struct CommandRecord: Codable, Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    public var exitCode: Int32?
    public var timedOut: Bool
    public var terminatedBySignal: Bool
    public var durationSeconds: Double
    public var standardOutputBytes: Int
    public var standardErrorBytes: Int

    public init(
        executable: String,
        arguments: [String],
        exitCode: Int32?,
        timedOut: Bool = false,
        terminatedBySignal: Bool = false,
        durationSeconds: Double = 0,
        standardOutputBytes: Int = 0,
        standardErrorBytes: Int = 0
    ) {
        self.executable = executable
        self.arguments = arguments
        self.exitCode = exitCode
        self.timedOut = timedOut
        self.terminatedBySignal = terminatedBySignal
        self.durationSeconds = durationSeconds
        self.standardOutputBytes = standardOutputBytes
        self.standardErrorBytes = standardErrorBytes
    }

    public init(result: ProcessResult, redactor: Redactor) {
        self.init(
            executable: redactor.portablePath(result.invocation.executable),
            arguments: redactor.redact(arguments: result.invocation.arguments),
            exitCode: result.exitCode,
            timedOut: result.timedOut,
            terminatedBySignal: result.terminatedBySignal,
            durationSeconds: result.duration,
            standardOutputBytes: result.standardOutput.totalBytes,
            standardErrorBytes: result.standardError.totalBytes
        )
    }
}

public struct ToolchainIdentity: Codable, Sendable, Equatable {
    public var tool: String
    public var path: String?
    public var versionDescription: String?
    public var targetTriple: String?

    public init(tool: String, path: String? = nil, versionDescription: String? = nil, targetTriple: String? = nil) {
        self.tool = tool
        self.path = path
        self.versionDescription = versionDescription
        self.targetTriple = targetTriple
    }
}

public struct ArtifactReference: Codable, Sendable, Equatable {
    public var kind: String
    public var path: String
    public var byteCount: Int?

    public init(kind: String, path: String, byteCount: Int? = nil) {
        self.kind = kind
        self.path = path
        self.byteCount = byteCount
    }
}

/// One check's result. `outcome` is APEX's verdict; `commands[].exitCode` is the
/// tool's own status. They are recorded separately and are not interchangeable.
public struct CheckEvidence: Codable, Sendable, Equatable {
    public var checkID: String
    public var checkVersion: Int
    public var title: String
    public var outcome: CheckOutcome
    public var summary: String
    public var startedAt: Date
    public var durationSeconds: Double
    public var workingDirectory: String
    /// The component this check covered. `nil` means the whole project root,
    /// which is how every APEX 0.1 record was written.
    public var componentID: String?
    /// The adapter that ran the check, for comparing like with like.
    public var ecosystem: String?
    public var sourceRevision: String?
    public var toolchain: ToolchainIdentity?
    public var commands: [CommandRecord]
    public var files: FileTally?
    public var testCounts: TestCounts?
    public var diagnostics: [Diagnostic]
    public var limitations: [String]
    public var artifacts: [ArtifactReference]

    public init(
        checkID: String,
        checkVersion: Int,
        title: String,
        outcome: CheckOutcome,
        summary: String,
        startedAt: Date,
        durationSeconds: Double,
        workingDirectory: String,
        componentID: String? = nil,
        ecosystem: String? = nil,
        sourceRevision: String? = nil,
        toolchain: ToolchainIdentity? = nil,
        commands: [CommandRecord] = [],
        files: FileTally? = nil,
        testCounts: TestCounts? = nil,
        diagnostics: [Diagnostic] = [],
        limitations: [String] = [],
        artifacts: [ArtifactReference] = []
    ) {
        self.checkID = checkID
        self.checkVersion = checkVersion
        self.title = title
        self.outcome = outcome
        self.summary = summary
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
        self.workingDirectory = workingDirectory
        self.componentID = componentID
        self.ecosystem = ecosystem
        self.sourceRevision = sourceRevision
        self.toolchain = toolchain
        self.commands = commands
        self.files = files
        self.testCounts = testCounts
        self.diagnostics = diagnostics
        self.limitations = limitations
        self.artifacts = artifacts
    }

    public var errorDiagnostics: [Diagnostic] { diagnostics.filter { $0.severity == .error } }
}

/// Counts copied out of a discovery inventory. Declared in ApexCore so the
/// evidence schema does not depend on the discovery module.
public struct InventorySummary: Codable, Sendable, Equatable {
    public var detectedKinds: [String]
    public var productionSourceCount: Int
    public var testSourceCount: Int
    public var unclassifiedSourceCount: Int
    public var manifestCount: Int
    public var excludedDirectoryCount: Int
    public var truncated: Bool
    /// Source counts keyed by `SourceLanguage.rawValue`. `nil` in records
    /// written by APEX 0.1, which counted Swift sources only.
    public var sourceCountsByLanguage: [String: Int]?
    /// `nil` in records written before components were detected.
    public var components: [ComponentSummary]?

    public init(
        detectedKinds: [String],
        productionSourceCount: Int,
        testSourceCount: Int,
        unclassifiedSourceCount: Int,
        manifestCount: Int,
        excludedDirectoryCount: Int,
        truncated: Bool,
        sourceCountsByLanguage: [String: Int]? = nil,
        components: [ComponentSummary]? = nil
    ) {
        self.detectedKinds = detectedKinds
        self.productionSourceCount = productionSourceCount
        self.testSourceCount = testSourceCount
        self.unclassifiedSourceCount = unclassifiedSourceCount
        self.manifestCount = manifestCount
        self.excludedDirectoryCount = excludedDirectoryCount
        self.truncated = truncated
        self.sourceCountsByLanguage = sourceCountsByLanguage
        self.components = components
    }
}

public struct CapabilitySummary: Codable, Sendable, Equatable {
    public var id: String
    public var state: String
    public var detail: String?

    public init(id: String, state: String, detail: String? = nil) {
        self.id = id
        self.state = state
        self.detail = detail
    }
}

public enum OverallStatus: String, Codable, Sendable {
    case passed
    case failed
    case inconclusive
    case notExecuted = "not_executed"
}

/// Everything one `apex verify` run established, as persisted to disk.
public struct EvidenceBundle: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2
    /// Version 1 is read unchanged: every field added since is optional, so an
    /// APEX 0.1 bundle decodes without a rewrite.
    public static let supportedSchemaVersions = [1, 2]

    public var schemaVersion: Int
    public var apexVersion: String
    public var runID: String
    public var generatedAt: Date
    public var projectName: String
    public var projectRoot: String
    public var hostPlatform: String
    public var hostArchitecture: String
    public var checks: [CheckEvidence]
    public var inventory: InventorySummary?
    public var capabilities: [CapabilitySummary]?

    public init(
        schemaVersion: Int = EvidenceBundle.currentSchemaVersion,
        apexVersion: String = Apex.version,
        runID: String,
        generatedAt: Date,
        projectName: String,
        projectRoot: String,
        hostPlatform: String,
        hostArchitecture: String,
        checks: [CheckEvidence],
        inventory: InventorySummary? = nil,
        capabilities: [CapabilitySummary]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.runID = runID
        self.generatedAt = generatedAt
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.hostPlatform = hostPlatform
        self.hostArchitecture = hostArchitecture
        self.checks = checks
        self.inventory = inventory
        self.capabilities = capabilities
    }

    /// No weighted score: a single adverse or inconclusive check decides the status.
    public var overallStatus: OverallStatus {
        if checks.contains(where: { $0.outcome.isAdverse }) { return .failed }
        if checks.contains(where: { $0.outcome == .inconclusive }) { return .inconclusive }
        if checks.contains(where: { $0.outcome.isPassing }) { return .passed }
        return .notExecuted
    }

    public var exitCode: ApexExitCode {
        switch overallStatus {
        case .passed, .notExecuted: return .success
        case .failed: return .verificationFailed
        case .inconclusive: return .verificationFailed
        }
    }

    public func checks(withOutcome outcome: CheckOutcome) -> [CheckEvidence] {
        checks.filter { $0.outcome == outcome }
    }

    public static func decode(from data: Data) throws -> EvidenceBundle {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "evidence file is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(EvidenceBundle.self, from: data)
    }
}

/// Whether a piece of evidence describes the tree as it is now.
///
/// The question a coding agent gets wrong is "is this current?", and the
/// temptation is to answer it from the path: the evidence is in this
/// repository's `.apex/evidence`, so it must describe this repository. It
/// describes the revision it was taken at. Nothing else.
public enum EvidenceFreshness: String, Codable, Sendable, CaseIterable {
    /// The evidence records the revision the working tree is checked out at.
    case current
    /// The evidence records a different revision. It is still evidence, about
    /// a different tree.
    case staleRevision = "stale_revision"
    /// The evidence records no revision, or the working tree has none, so
    /// whether it is current cannot be established either way.
    case revisionUnknown = "revision_unknown"
    /// No evidence of this kind exists.
    case absent

    public var isCurrent: Bool { self == .current }

    public var explanation: String {
        switch self {
        case .current: return "recorded at the revision this tree is checked out at"
        case .staleRevision: return "recorded at a different revision; re-run it before relying on it"
        case .revisionUnknown: return "no revision recorded on one side, so currency is not established"
        case .absent: return "never recorded"
        }
    }
}
