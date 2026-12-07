import ApexCore
import Foundation

/// A structured handoff, written so a cleared conversation can be resumed
/// without re-deriving what was already established.
///
/// Three things it is deliberately not
/// ([ADR 0025](Documentation/decisions/0025-engineering-checkpoints.md)):
///
/// It is **not a second source of truth**. Evidence stays where the engines
/// wrote it — `.apex/evidence`, `.apex/performance`, `.apex/sentinel-baseline.json`
/// — and a checkpoint references it by run id and path rather than copying it.
/// Architecture decisions stay in the repository's own decision records. What
/// lives here is the editable summary nothing else holds: the objective, what
/// was done, what is still failing, and what the owner decided.
///
/// It is **not a transcript**. No prompt, no model output, no conversation. A
/// prompt can carry a credential, and a store of prompts is a store of
/// credentials.
///
/// It is **not an authorization**. A checkpoint recording "next: implement the
/// retry" does not permit implementing the retry. The next agent reads it and
/// asks.
public struct Checkpoint: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/agent/checkpoint.json"

    public var schemaVersion: Int
    public var apexVersion: String
    public var recordedAt: Date

    /// The revision the tree was at. Read from `.git` as a file, never by
    /// running `git`.
    public var sourceRevision: String?
    public var branch: String?
    /// Counted, not attributed. A file modified in the working tree is a file
    /// modified in the working tree: assuming an agent made it is how an
    /// owner's unfinished work gets discarded.
    public var uncommittedPathCount: Int?
    public var workingTreeNote: String

    public var objective: String?
    public var completed: [String]
    public var verificationExecuted: [String]
    public var outstandingFailures: [String]
    public var unsupportedOperations: [String]
    public var ownerDecisions: [String]
    public var evidenceReferences: [EvidenceReference]
    public var recommendedNextAction: String?
    public var limitations: [String]

    public init(
        schemaVersion: Int = Checkpoint.currentSchemaVersion,
        apexVersion: String = Apex.version,
        recordedAt: Date,
        sourceRevision: String? = nil,
        branch: String? = nil,
        uncommittedPathCount: Int? = nil,
        workingTreeNote: String,
        objective: String? = nil,
        completed: [String] = [],
        verificationExecuted: [String] = [],
        outstandingFailures: [String] = [],
        unsupportedOperations: [String] = [],
        ownerDecisions: [String] = [],
        evidenceReferences: [EvidenceReference] = [],
        recommendedNextAction: String? = nil,
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.recordedAt = recordedAt
        self.sourceRevision = sourceRevision
        self.branch = branch
        self.uncommittedPathCount = uncommittedPathCount
        self.workingTreeNote = workingTreeNote
        self.objective = objective
        self.completed = completed
        self.verificationExecuted = verificationExecuted
        self.outstandingFailures = outstandingFailures
        self.unsupportedOperations = unsupportedOperations
        self.ownerDecisions = ownerDecisions
        self.evidenceReferences = evidenceReferences
        self.recommendedNextAction = recommendedNextAction
        self.limitations = limitations
    }

    public func encoded() throws -> Data { try ApexJSON.encoder().encode(self) }

    public static func decode(from data: Data) throws -> Checkpoint {
        struct Probe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(Probe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "the checkpoint is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(Checkpoint.self, from: data)
    }
}

public struct CheckpointStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public init(projectRoot: URL, relativePath: String = Checkpoint.defaultRelativePath) {
        url = projectRoot.appendingPathComponent(relativePath)
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    public func load() throws -> Checkpoint? {
        guard exists else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ApexError.unreadable(path: url.path, reason: error.localizedDescription)
        }
        return try Checkpoint.decode(from: data)
    }

    /// Writes the checkpoint, keeping the one it replaces beside it as
    /// `checkpoint.previous.json`.
    ///
    /// Exactly one generation is kept. A checkpoint is a handoff rather than a
    /// history, and a directory that grew one file per session would become the
    /// transcript store this deliberately is not; the previous file exists only
    /// so that a bad overwrite is recoverable in the session that made it.
    @discardableResult
    public func save(_ checkpoint: Checkpoint) throws -> URL {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if exists, let previous = try? Data(contentsOf: url) {
            try? previous.write(to: Self.previousURL(for: url), options: .atomic)
        }
        try checkpoint.encoded().write(to: url, options: .atomic)
        return url
    }

    static func previousURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("checkpoint.previous.json")
    }
}

/// Builds a checkpoint from what the project already holds, so the parts a
/// human would get wrong are not typed by hand.
public struct CheckpointBuilder: Sendable {
    public let context: AgentContext

    public init(context: AgentContext) {
        self.context = context
    }

    /// `uncommittedPathCount` is supplied by the caller or left absent. APEX
    /// does not run `git status`: it runs no process at all from this module,
    /// and a count it guessed would be worse than no count.
    public func build(
        objective: String?,
        completed: [String] = [],
        ownerDecisions: [String] = [],
        nextAction: String? = nil,
        uncommittedPathCount: Int? = nil,
        now: Date = Date()
    ) -> Checkpoint {
        var verification: [String] = []
        if let status = context.verificationStatus {
            verification.append(
                "stored verification run: \(status), \(context.verificationFreshness.rawValue) (\(context.verificationFreshness.explanation))"
            )
        }
        for check in context.checks where check.outcome != "passed" {
            verification.append("\(check.checkID): \(check.outcome)")
        }

        var failures = context.gateFailures
        failures += context.findings
            .filter { $0.severity == FindingSeverity.critical.rawValue || $0.severity == FindingSeverity.high.rawValue }
            .map { "\($0.ruleID) \($0.severity) at \($0.path): \($0.message)" }
        failures += context.releaseBlockers.map { "release blocker \($0)" }

        var unsupported = context.incompleteRules
            .filter { $0.outcome == "unsupported" || $0.outcome == "not_executed" }
            .map { "\($0.ruleID): \($0.outcome)" }
        if context.verificationFreshness != .current {
            unsupported.append("no build, test or benchmark ran while this checkpoint was written")
        }

        return Checkpoint(
            recordedAt: now,
            sourceRevision: context.sourceRevision,
            branch: context.branch,
            uncommittedPathCount: uncommittedPathCount,
            workingTreeNote: uncommittedPathCount == nil
                ? "APEX did not inspect the working tree for uncommitted changes, and attributes none of them to anybody"
                : "\(uncommittedPathCount ?? 0) paths differ from the recorded revision; who changed them is not established",
            objective: objective.map(AgentText.sanitize),
            completed: completed.map(AgentText.sanitize),
            verificationExecuted: verification,
            outstandingFailures: failures,
            unsupportedOperations: unsupported,
            ownerDecisions: ownerDecisions.map(AgentText.sanitize),
            evidenceReferences: context.evidence,
            recommendedNextAction: nextAction.map(AgentText.sanitize),
            limitations: context.limitations + [
                "a checkpoint is a handoff, not an authorization to continue implementing",
            ]
        )
    }
}
