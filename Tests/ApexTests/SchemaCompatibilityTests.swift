import ApexSentinel
import ApexCore
import ApexDiscovery
import ApexReporting
import Foundation
import Testing

/// Schema 2 added fields and removed none. These tests read files written by
/// APEX 0.1.0, byte for byte, and are the reason an owner's configuration is
/// never rewritten.
@Suite("Schema version compatibility")
struct SchemaCompatibilityTests {
    private var fixtures: URL { Repository.fixtures.appendingPathComponent("SchemaVersion1") }

    @Test("A version 1 configuration still loads, with the new fields defaulted")
    func readsVersion1Configuration() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("config.json"))
        let configuration = try ApexConfiguration.decode(from: data).validated()
        #expect(configuration.schemaVersion == 1, "the file's own version is preserved, not upgraded in memory")
        #expect(configuration.project.name == "APEX")
        #expect(configuration.verification.checks.contains("swift.syntax"))
        #expect(configuration.verification.ecosystems == nil)
        #expect(configuration.verification.components == nil)
        #expect(configuration.verification.kotlin == nil)
        #expect(configuration.discovery.excludedSourceSuffixes == nil)
    }

    @Test("Loading a version 1 configuration does not rewrite the file")
    func doesNotRewriteOwnerConfiguration() throws {
        let temporary = try TemporaryDirectory()
        let apex = try temporary.makeDirectory(".apex")
        let source = fixtures.appendingPathComponent("config.json")
        let destination = apex.appendingPathComponent("config.json")
        try FileManager.default.copyItem(at: source, to: destination)
        let before = try Data(contentsOf: destination)

        let location = try temporary.location()
        _ = try location.loadConfiguration()
        let after = try Data(contentsOf: destination)
        #expect(before == after, "APEX must never silently rewrite an owner's configuration")
    }

    @Test("A version 1 run record still decodes and still renders")
    func readsVersion1RunRecord() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("run-record.json"))
        let record = try RunRecord.decode(from: data)
        #expect(record.schemaVersion == 1)
        #expect(record.evidence.schemaVersion == 1)
        #expect(record.evidence.checks.isEmpty == false)

        let renderer = ReportRenderer(style: .init(color: false, verbose: false))
        let terminal = renderer.terminal(record)
        #expect(terminal.contains(record.evidence.projectName))
        let markdown = try renderer.render(record, as: .markdown)
        #expect(markdown.isEmpty == false)
        let json = try renderer.render(record, as: .json)
        #expect(json.contains("\"schemaVersion\" : 1"))
    }

    @Test("A version 1 record has no component ids, and comparison treats that as unknown rather than empty")
    func comparesAcrossSchemaVersions() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("run-record.json"))
        let version1 = try RunRecord.decode(from: data)
        #expect(version1.evidence.checks.allSatisfy { $0.componentID == nil })

        let comparison = EvidenceDiff.compare(baseline: version1, current: version1)
        #expect(comparison.verdict == DiffVerdict.unchanged.rawValue)
        #expect(comparison.changes.isEmpty == false)
    }

    @Test("A record from a future schema is refused with its version named")
    func refusesFutureSchema() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("run-record.json"))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["schemaVersion"] = 99
        let mutated = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: ApexError.unsupportedSchemaVersion(found: 99, supported: 2)) {
            try RunRecord.decode(from: mutated)
        }
    }

    @Test("A new configuration is written at the current version, with both versions declared supported")
    func writesCurrentVersion() throws {
        let configuration = try ApexConfiguration.makeDefault(projectName: "New").validated()
        #expect(configuration.schemaVersion == 3)
        #expect(ApexConfiguration.supportedSchemaVersions == [1, 2, 3])
        #expect(RunRecord.supportedSchemaVersions == [1, 2])
        #expect(EvidenceBundle.supportedSchemaVersions == [1, 2])
        // Sentinel's own schemas start at 1 and nothing has superseded them.
        #expect(SentinelBaseline.supportedSchemaVersions == [1])
        #expect(AuditReport.supportedSchemaVersions == [1])
        #expect(ProjectInventory.supportedSchemaVersions == [1, 2, 3])
        // A default configuration carries no sentinel section, so the policy a
        // project with no Sentinel configuration audits under is the default
        // one rather than nil.
        #expect(configuration.sentinel == nil)
        #expect(configuration.sentinelPolicy == SentinelPolicy.default)
    }
}

@Suite("Hand-written configuration")
struct HandWrittenConfigurationTests {
    private func decode(_ json: String) throws -> ApexConfiguration {
        try ApexJSON.decoder().decode(ApexConfiguration.self, from: Data(json.utf8))
    }

    @Test("A configuration naming only its version and project decodes with every default")
    func smallestConfiguration() throws {
        let configuration = try decode(#"{"schemaVersion":3,"project":{"name":"Thing"}}"#)
        #expect(configuration.project.name == "Thing")
        #expect(configuration.schemaVersion == 3)
        #expect(configuration.discovery == ApexConfiguration.DiscoveryOptions())
        #expect(configuration.verification == ApexConfiguration.VerificationPolicy())
        #expect(configuration.reporting == ApexConfiguration.ReportingOptions())
        #expect(configuration.sentinel == nil)
    }

    @Test("A configuration with no project is still refused: APEX does not name a project for its owner")
    func projectIsRequired() {
        #expect(throws: (any Error).self) { try decode(#"{"schemaVersion":3}"#) }
    }

    @Test("A configuration with no schema version is still refused")
    func schemaVersionIsRequired() {
        #expect(throws: (any Error).self) { try decode(#"{"project":{"name":"Thing"}}"#) }
    }

    @Test("A stated section still wins over the default")
    func statedSectionsSurvive() throws {
        let configuration = try decode("""
        {"schemaVersion":3,"project":{"name":"Thing"},"discovery":{"sourceRoots":["Sources"],"excludedDirectories":[],"followSymlinks":true,"maximumFileCount":7}}
        """)
        #expect(configuration.discovery.sourceRoots == ["Sources"])
        #expect(configuration.discovery.maximumFileCount == 7)
        #expect(configuration.discovery.followSymlinks == true)
        #expect(configuration.reporting == ApexConfiguration.ReportingOptions())
    }

    @Test("A configuration APEX wrote round-trips to the same value")
    func roundTrip() throws {
        let original = ApexConfiguration.makeDefault(projectName: "Thing")
        let encoded = try ApexJSON.encoder().encode(original)
        #expect(try ApexJSON.decoder().decode(ApexConfiguration.self, from: encoded) == original)
    }
}
