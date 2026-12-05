import ApexCore
import ApexDiscovery
import Foundation

/// The persisted form of one APEX run: the evidence, plus the inventory and
/// environment it was gathered against.
///
/// `apex report` reads this file and renders it. It never re-runs verification,
/// so a report can only ever describe work that actually happened.
public struct RunRecord: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2
    /// Version 1 is read unchanged, so evidence APEX 0.1 wrote stays readable
    /// and comparable. Historical records are never rewritten.
    public static let supportedSchemaVersions = [1, 2]

    public var schemaVersion: Int
    public var evidence: EvidenceBundle
    public var inventory: ProjectInventory?
    public var environment: EnvironmentReport?

    public init(
        schemaVersion: Int = RunRecord.currentSchemaVersion,
        evidence: EvidenceBundle,
        inventory: ProjectInventory? = nil,
        environment: EnvironmentReport? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.evidence = evidence
        self.inventory = inventory
        self.environment = environment
    }

    public static func decode(from data: Data) throws -> RunRecord {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "evidence file is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(RunRecord.self, from: data)
    }
}

/// Reads and writes run records under the project's evidence directory.
public struct EvidenceStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// File names sort chronologically, so "latest" needs no index.
    public static func fileName(for record: RunRecord) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let stamp = formatter.string(from: record.evidence.generatedAt)
        let suffix = record.evidence.runID.replacingOccurrences(of: "-", with: "").prefix(8)
        return "run-\(stamp)-\(suffix).json"
    }

    @discardableResult
    public func save(_ record: RunRecord) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(Self.fileName(for: record))
        let data = try ApexJSON.encoder().encode(record)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func runFiles() -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        return contents
            .filter { $0.lastPathComponent.hasPrefix("run-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// - Throws: `ApexError.noEvidence` when nothing has been verified yet.
    public func loadLatest() throws -> (record: RunRecord, url: URL) {
        guard let url = runFiles().last else {
            throw ApexError.noEvidence(directory.path)
        }
        return (try load(at: url), url)
    }

    public func load(at url: URL) throws -> RunRecord {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ApexError.evidenceUnreadable(path: url.path, reason: error.localizedDescription)
        }
        do {
            return try RunRecord.decode(from: data)
        } catch let error as ApexError {
            throw error
        } catch {
            throw ApexError.evidenceUnreadable(path: url.path, reason: String(describing: error))
        }
    }
}
