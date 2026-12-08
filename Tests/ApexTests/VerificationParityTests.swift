import ApexAgent
import ApexCertification
import ApexCore
import ApexDiscovery
import ApexReporting
import ApexSentinel
import Foundation
import Testing

/// The Round 12 release blocker: `apex audit` and the MCP `apex_audit_project`
/// tool disagreed about whether a project had been verified, on the same tree,
/// at the same moment, from the same binary. The CLI read `passed`; the agent
/// layer read `not_executed` and said "no evidence exists" about a directory
/// holding six runs.
///
/// The cause was two evidence resolutions rather than one: the agent layer
/// withheld any run that was not current, and the withholding was invisible to
/// the rule, which could only report the absence it was handed. These tests
/// pin the one resolution and the six states it has to tell apart.
@Suite("CLI and agent evidence parity")
struct VerificationParityTests {
    static let host = HostCapability(
        canBuildApple: false,
        canBuildAndroid: false,
        canVerifyAppleSignature: false,
        canVerifyAndroidSignature: false,
        canComputeDigest: false,
        platformDescription: "test host"
    )

    static let requiredChecks = ["swift.syntax", "swiftpm.manifest"]

    // MARK: building a project whose evidence this suite controls

    private static func bundle(
        projectName: String = "Parity",
        revision: String?,
        outcomes: [CheckOutcome] = [.passed, .passed]
    ) -> EvidenceBundle {
        let checks = zip(requiredChecks, outcomes).map { id, outcome in
            CheckEvidence(
                checkID: id,
                checkVersion: 1,
                title: id,
                outcome: outcome,
                summary: "recorded by the parity suite",
                startedAt: Date(timeIntervalSince1970: 1_700_000_000),
                durationSeconds: 0.1,
                workingDirectory: "<project>",
                sourceRevision: revision
            )
        }
        return EvidenceBundle(
            runID: "00000000-0000-0000-0000-0000000000aa",
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            projectName: projectName,
            projectRoot: "<project>",
            hostPlatform: "Linux",
            hostArchitecture: "x86_64",
            checks: checks
        )
    }

    /// A Swift package that requires both checks, with whatever evidence the
    /// test wants beside it.
    private static func project(
        _ directory: TemporaryDirectory,
        evidence: EvidenceBundle?,
        corruptEvidence: Bool = false
    ) throws {
        _ = try directory.write(
            """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "Parity", targets: [.target(name: "Parity")])
            """,
            to: "Package.swift"
        )
        _ = try directory.write("public let parity = 1\n", to: "Sources/Parity/Parity.swift")
        _ = try directory.write(
            """
            {
              "schemaVersion": 1,
              "project": { "name": "Parity" },
              "sentinel": { "requiredVerificationChecks": ["swift.syntax", "swiftpm.manifest"] }
            }
            """,
            to: ".apex/config.json"
        )
        let evidenceDirectory = try directory.makeDirectory(".apex/evidence")
        if corruptEvidence {
            try "{ this is not valid APEX JSON".write(
                to: evidenceDirectory.appendingPathComponent("run-20260101T000000Z-aaaaaaaa.json"),
                atomically: true,
                encoding: .utf8
            )
        } else if let evidence {
            try EvidenceStore(directory: evidenceDirectory).save(RunRecord(evidence: evidence))
        }
    }

    private static func store(_ directory: TemporaryDirectory) -> EvidenceStore {
        EvidenceStore(directory: directory.url.appendingPathComponent(".apex/evidence"))
    }

    // MARK: the resolver tells the six states apart

    @Test("No run stored resolves to absent, and absent is not a pass")
    func absent() throws {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: nil)
        let resolution = VerificationEvidenceResolution.resolve(
            store: Self.store(directory),
            projectName: "Parity",
            treeRevision: "abc123"
        )
        #expect(resolution.availability == .absent)
        #expect(resolution.freshness == .absent)
        #expect(resolution.bundle == nil)
    }

    @Test("A run recording the tree's own revision is current, and is the only state that can pass")
    func current() throws {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: Self.bundle(revision: "abc123"))
        let resolution = VerificationEvidenceResolution.resolve(
            store: Self.store(directory),
            projectName: "Parity",
            treeRevision: "abc123"
        )
        #expect(resolution.availability == .available)
        #expect(resolution.freshness == .current)
        #expect(resolution.bundle != nil)
    }

    @Test("A run recording another revision is stale, and the run is still handed over")
    func stale() throws {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: Self.bundle(revision: "deadbee"))
        let resolution = VerificationEvidenceResolution.resolve(
            store: Self.store(directory),
            projectName: "Parity",
            treeRevision: "abc123"
        )
        #expect(resolution.availability == .available)
        #expect(resolution.freshness == .staleRevision)
        // Withholding it was the defect: a rule cannot report a recorded
        // failure it was never shown.
        #expect(resolution.bundle != nil)
    }

    @Test("A revision missing on either side is revision_unknown, never current")
    func revisionUnknown() throws {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: Self.bundle(revision: nil))
        let resolution = VerificationEvidenceResolution.resolve(
            store: Self.store(directory),
            projectName: "Parity",
            treeRevision: "abc123"
        )
        #expect(resolution.freshness == .revisionUnknown)
        #expect(VerificationEvidenceResolution.freshness(
            ofRecorded: "abc123",
            againstTree: nil,
            exists: true
        ) == .revisionUnknown)
    }

    @Test("A run that cannot be decoded is unreadable, which is not absent")
    func unreadable() throws {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: nil, corruptEvidence: true)
        let resolution = VerificationEvidenceResolution.resolve(
            store: Self.store(directory),
            projectName: "Parity",
            treeRevision: "abc123"
        )
        #expect(resolution.availability == .unreadable)
        #expect(resolution.bundle == nil)
        #expect(resolution.reason != nil)
        // Corrupting the file must not produce the same answer as never
        // having verified: that is the direction an attacker would choose.
        #expect(resolution.availability != .absent)
    }

    @Test("A run recording another project is foreign, and never speaks for this one")
    func foreignProject() throws {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: Self.bundle(projectName: "SomebodyElse", revision: "abc123"))
        let resolution = VerificationEvidenceResolution.resolve(
            store: Self.store(directory),
            projectName: "Parity",
            treeRevision: "abc123"
        )
        #expect(resolution.availability == .foreignProject)
        #expect(resolution.bundle == nil)
        #expect(resolution.reason?.contains("SomebodyElse") == true)
    }

    // MARK: the rule states each of them truthfully

    private func evaluate(_ resolution: VerificationEvidenceResolution) throws -> RuleResult {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: nil)
        let location = try directory.location()
        let loaded = try location.loadConfiguration()
        let configuration = try #require(loaded)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let context = RuleContext(
            inventory: inventory,
            component: nil,
            files: ProjectFileReader(root: location.root, limits: FileReadLimits()),
            policy: configuration.sentinelPolicy,
            redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil),
            verification: resolution
        )
        return MissingVerificationRule().evaluate(context: context)
    }

    @Test("Current evidence with every required check passing is the one case that passes")
    func currentPasses() throws {
        let result = try evaluate(VerificationEvidenceResolution(
            availability: .available,
            freshness: .current,
            bundle: Self.bundle(revision: "abc123")
        ))
        #expect(result.outcome == .passed)
    }

    @Test("Stale evidence that records passes is inconclusive, never a pass", arguments: [
        EvidenceFreshness.staleRevision, .revisionUnknown,
    ])
    func staleCannotAbsolve(_ freshness: EvidenceFreshness) throws {
        let result = try evaluate(VerificationEvidenceResolution(
            availability: .available,
            freshness: freshness,
            bundle: Self.bundle(revision: "deadbee")
        ))
        #expect(result.outcome == .inconclusive)
        #expect(result.outcome.establishesAbsence == false)
        #expect(result.findings.isEmpty)
    }

    @Test("Stale evidence that records a failure still reports it: evidence can condemn when it cannot absolve")
    func staleCanCondemn() throws {
        let result = try evaluate(VerificationEvidenceResolution(
            availability: .available,
            freshness: .staleRevision,
            bundle: Self.bundle(revision: "deadbee", outcomes: [.failed, .passed])
        ))
        #expect(result.outcome == .findings)
        #expect(result.findings.count == 1)
    }

    @Test("Unusable evidence is inconclusive and names why, never 'no evidence exists'", arguments: [
        VerificationEvidenceAvailability.unreadable, .foreignProject,
    ])
    func unusableIsNotAbsent(_ availability: VerificationEvidenceAvailability) throws {
        let result = try evaluate(VerificationEvidenceResolution(
            availability: availability,
            freshness: .absent,
            bundle: nil,
            reason: "the parity suite said so"
        ))
        #expect(result.outcome == .inconclusive)
        #expect(result.summary.contains("the parity suite said so"))
        #expect(result.summary.contains("no run is stored") == false)
    }

    @Test("Absent evidence is not_executed and says so")
    func absentIsNotExecuted() throws {
        let result = try evaluate(.absent)
        #expect(result.outcome == .notExecuted)
        #expect(result.summary.contains("no run is stored"))
    }

    // MARK: the two surfaces agree

    /// The regression test for the blocker itself. Before Round 13 this tree
    /// produced `passed` through the engine and `not_executed` through
    /// `apex_audit_project`, because the agent layer withheld evidence whose
    /// revision it could not confirm. A temporary directory is not a git
    /// checkout, so its evidence is `revision_unknown` — exactly the condition
    /// that diverged.
    @Test("The rule engine and apex_audit_project report the same outcome for the same tree", arguments: [
        "abc123", "deadbee", nil,
    ] as [String?])
    func surfacesAgree(_ recordedRevision: String?) throws {
        let directory = try TemporaryDirectory()
        try Self.project(directory, evidence: Self.bundle(revision: recordedRevision))
        let location = try directory.location()
        let loaded = try location.loadConfiguration()
        let configuration = try #require(loaded)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let engine = RuleEngine(rules: UniversalRules.all)

        let direct = engine.audit(
            inventory: inventory,
            root: location.root,
            policy: configuration.sentinelPolicy,
            redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil),
            verification: VerificationEvidenceResolution.resolve(
                store: Self.store(directory),
                projectName: inventory.projectName,
                treeRevision: inventory.git?.headRevision
            ),
            baseline: nil,
            baselineExists: false,
            runID: "parity-direct"
        )
        let fromEngine = try #require(
            direct.evaluations.first { $0.ruleID == MissingVerificationRule.descriptor.id }
        )

        let server = MCPServer(
            scope: try AgentScope(root: directory.url),
            catalogue: .standard,
            services: AgentServices(rules: engine, host: Self.host)
        )
        _ = server.respond(to: try JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .integer(1),
            "method": .string("initialize"),
            "params": .object([
                "protocolVersion": .string(MCPRevision.preferred),
                "capabilities": .object([:]),
                "clientInfo": .object(["name": .string("parity"), "version": .string("1")]),
            ]),
        ]).compactLine())
        let response = server.respond(to: try JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .integer(2),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("apex_audit_project"),
                "arguments": .object([:]),
            ]),
        ]).compactLine())

        let body = try #require(response?.value.objectValue)
        let result = try #require(body["result"]?.objectValue)
        let structured = try #require(result["structuredContent"]?.objectValue)
        let incomplete = try #require(structured["incompleteRules"]?.arrayValue)
        let fromAgent = incomplete
            .compactMap(\.objectValue)
            .first { $0["ruleID"]?.stringValue == MissingVerificationRule.descriptor.id }

        if fromEngine.outcome == .passed {
            // A pass is not an incomplete rule, so the agent's list omits it.
            #expect(fromAgent == nil)
        } else {
            let agent = try #require(fromAgent)
            #expect(agent["outcome"]?.stringValue == fromEngine.outcome.rawValue)
            #expect(agent["summary"]?.stringValue == fromEngine.summary)
        }
    }
}
