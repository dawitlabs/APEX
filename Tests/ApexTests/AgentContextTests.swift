import ApexAgent
import ApexCertification
import ApexCore
import ApexSentinel
import Foundation
import Testing

/// The context document: evidence freshness, the omissions it records, and the
/// one finding class a byte budget may never drop.
@Suite("Agent context engine")
struct AgentContextTests {
    static let host = HostCapability(
        canBuildApple: false,
        canBuildAndroid: false,
        canVerifyAppleSignature: false,
        canVerifyAndroidSignature: false,
        canComputeDigest: false,
        platformDescription: "test host"
    )

    private func services() -> AgentServices {
        AgentServices(rules: RuleEngine(rules: UniversalRules.all), host: Self.host)
    }

    // MARK: freshness

    @Test("Freshness is decided by revision, never by the path the evidence sits at")
    func freshnessFromRevision() {
        #expect(ContextEngine.freshness(of: "abc", against: "abc", exists: true) == .current)
        #expect(ContextEngine.freshness(of: "abc", against: "def", exists: true) == .staleRevision)
        #expect(ContextEngine.freshness(of: nil, against: "abc", exists: true) == .revisionUnknown)
        #expect(ContextEngine.freshness(of: "abc", against: nil, exists: true) == .revisionUnknown)
        #expect(ContextEngine.freshness(of: "abc", against: "abc", exists: false) == .absent)
    }

    @Test("Only current evidence reports itself as current")
    func onlyCurrentIsCurrent() {
        for freshness in EvidenceFreshness.allCases {
            #expect(freshness.isCurrent == (freshness == .current))
            #expect(!freshness.explanation.isEmpty)
        }
    }

    @Test("A project with no stored run reports absent, and says a run would establish it")
    func noEvidence() throws {
        let directory = try TemporaryDirectory()
        try directory.write("{}", to: "Package.swift")
        let context = try ContextEngine(scope: try AgentScope(root: directory.url), services: services())
            .build(options: .init())
        #expect(context.verificationFreshness == .absent)
        #expect(context.verificationStatus == nil)
        #expect(context.limitations.contains { $0.contains("no build or test ran") })
    }

    // MARK: budget and omissions

    private func context(findings: [FindingDigest], budget: Int, droppable: Int = 40) throws -> AgentContext {
        var document = AgentContext(
            generatedAt: Date(timeIntervalSince1970: 0),
            focus: .all,
            projectName: "Demo",
            projectRoot: ".",
            sourceRevision: "abc",
            branch: "main",
            ecosystems: ["swift_package"],
            components: (0..<30).map {
                ComponentDigest(ProjectComponent(
                    id: "component-\($0)",
                    name: "Component \($0)",
                    relativePath: "modules/component-\($0)",
                    ecosystem: .swift,
                    classification: .swiftPackage,
                    buildSystems: [],
                    languages: [.swift],
                    targetPlatforms: [],
                    evidence: [],
                    sourceCounts: SourceCounts(production: 1, test: 1)
                ))
            },
            componentCount: 30,
            productionSourceCount: 30,
            testSourceCount: 30,
            sourceCountsByLanguage: ["swift": 30],
            manifests: (0..<30).map { "modules/component-\($0)/Package.swift" },
            inventoryTruncated: false,
            evidence: [],
            verificationFreshness: .absent,
            verificationStatus: nil,
            checks: [],
            auditPolicyID: "test",
            gateFailures: [],
            findingCountsBySeverity: [:],
            findings: findings,
            incompleteRules: (0..<20).map {
                IncompleteRuleDigest(ruleID: "rule.\($0)", outcome: "skipped", summary: "never enabled")
            },
            rulesEvaluated: 50,
            rulesEstablishingAbsence: 10,
            performanceBaselines: [],
            performanceBudgets: [],
            releaseStagesDeclared: [],
            releaseBlockers: [],
            checkpointObjective: nil,
            ownerDecisions: [],
            limitations: [],
            byteBudget: budget
        )
        try ContextEngine.measure(&document)
        return try ContextEngine.bounded(
            document,
            options: .init(byteBudget: budget, maximumDroppableFindings: droppable)
        )
    }

    private func finding(_ severity: FindingSeverity, _ index: Int) -> FindingDigest {
        FindingDigest(Finding(
            ruleID: "demo.rule",
            ruleVersion: 1,
            category: .policyViolation,
            severity: severity,
            evidenceQuality: .structured,
            location: FindingLocation(path: "Sources/File\(index).swift", line: index),
            message: "finding \(index) of severity \(severity.rawValue), with enough text to take up room",
            remediation: "do the thing that fixes it, described at a length a reader can act on",
            fingerprint: "fingerprint-\(severity.rawValue)-\(index)"
        ))
    }

    /// The property the whole trimming order exists to protect.
    @Test("A byte budget never drops a critical or high finding")
    func criticalFindingsSurvive() throws {
        let findings = (0..<6).map { finding(.critical, $0) }
            + (0..<6).map { finding(.high, 100 + $0) }
            + (0..<60).map { finding(.low, 200 + $0) }
        let document = try context(findings: findings, budget: 2000)

        #expect(document.findings.filter { $0.severity == "critical" }.count == 6)
        #expect(document.findings.filter { $0.severity == "high" }.count == 6)
        #expect(document.findings.allSatisfy { $0.severity == "critical" || $0.severity == "high" })
        #expect(document.omissions.contains { $0.section == "findings" })
    }

    @Test("Every omission names how many were dropped and the command that retrieves them")
    func omissionsAreActionable() throws {
        let document = try context(findings: (0..<60).map { finding(.low, $0) }, budget: 1500)
        #expect(!document.omissions.isEmpty)
        for omission in document.omissions {
            #expect(omission.omitted > 0)
            #expect(omission.retrieveWith.hasPrefix("apex "))
            #expect(!omission.reason.isEmpty)
        }
    }

    @Test("A document that cannot fit says so rather than dropping what it must keep")
    func overBudgetIsStated() throws {
        let document = try context(findings: (0..<40).map { finding(.critical, $0) }, budget: 1000)
        #expect(document.byteCount > document.byteBudget)
        #expect(document.findings.count == 40)
        #expect(document.limitations.contains { $0.contains("against a 1000-byte budget") })
    }

    @Test("A generous budget drops nothing")
    func generousBudget() throws {
        let document = try context(findings: (0..<5).map { finding(.medium, $0) }, budget: 200_000)
        #expect(document.omissions.isEmpty)
        #expect(document.findings.count == 5)
        #expect(document.byteCount <= document.byteBudget)
    }

    /// Writing the measurement into the document changes the document, so the
    /// loop has to settle. A count that disagreed with the encoded length
    /// would be a measurement nobody could check.
    @Test("The measured byte count is the encoded length of the document carrying it")
    func measurementIsAFixedPoint() throws {
        var document = try context(findings: (0..<3).map { finding(.medium, $0) }, budget: 100_000)
        try ContextEngine.measure(&document)
        #expect(document.byteCount == (try document.encoded().count))
        #expect(document.characterCount > 0)
    }

    @Test("A focus empties the sections it excludes and records each as an omission")
    func focusRecordsOmissions() throws {
        let document = try context(findings: (0..<3).map { finding(.medium, $0) }, budget: 200_000)
        let focused = ContextEngine.focused(document, on: .verification)
        #expect(focused.components.isEmpty)
        #expect(focused.findings.isEmpty)
        #expect(focused.omissions.contains { $0.section == "components" })
        #expect(focused.omissions.contains { $0.section == "findings" })
    }

    /// A focused document that hid the existence of findings would be the
    /// omission this type exists to prevent.
    @Test("A focus that excludes findings keeps the counts by severity")
    func focusKeepsCounts() throws {
        var document = try context(findings: (0..<3).map { finding(.critical, $0) }, budget: 200_000)
        document.findingCountsBySeverity = ["critical": 3]
        let focused = ContextEngine.focused(document, on: .inventory)
        #expect(focused.findings.isEmpty)
        #expect(focused.findingCountsBySeverity["critical"] == 3)
    }

    @Test("An unknown focus is refused by name")
    func unknownFocus() {
        #expect(throws: ApexError.self) { try ContextFocus.parse("everything") }
    }

    @Test("A context document round-trips and refuses an unsupported schema")
    func schemaCompatibility() throws {
        let document = try context(findings: [], budget: 200_000)
        let decoded = try AgentContext.decode(from: try document.encoded())
        #expect(decoded.projectName == document.projectName)
        #expect(throws: ApexError.self) {
            try AgentContext.decode(from: Data("{\"schemaVersion\":99}".utf8))
        }
    }

    // MARK: release blockers

    /// Derived from the certification engine rather than restated, so a
    /// requirement that cannot be satisfied on this host is a blocker here for
    /// the same reason it fails the gate.
    @Test("A production stage on this host reports the blockers that fail the gate")
    func releaseBlockersFromTheEngine() throws {
        let fixture = Repository.root
            .appendingPathComponent("Fixtures/ReleaseCandidateProject", isDirectory: true)
        let engine = ContextEngine(scope: try AgentScope(root: fixture), services: services())

        let production = try engine.build(options: .init(stage: .production))
        #expect(production.releaseStagesDeclared.contains("production"))
        #expect(!production.releaseBlockers.isEmpty, "a production gate cannot pass on this host")
        #expect(production.releaseBlockers.allSatisfy { $0.hasPrefix("production/") })

        // internal_testing passes under `apex certify gate`, which recomputes
        // each artifact digest and hands it in. This module cannot: the hasher
        // spawns a process, and nothing reachable from the MCP server may.
        // Reporting the two digest requirements as blockers is therefore
        // correct — they are incomplete here, not satisfied — and the
        // limitation names the command that completes them.
        let internalTesting = try engine.build(options: .init(stage: .internalTesting))
        #expect(internalTesting.releaseBlockers.allSatisfy { $0.hasSuffix(": incomplete") })
        #expect(internalTesting.releaseBlockers.contains { $0.contains("artifact_digest_verified") })
        #expect(internalTesting.limitations.contains { $0.contains("apex certify gate") })
    }

    @Test("A project declaring no release policy reports no stage and no blocker")
    func noReleasePolicy() throws {
        let directory = try TemporaryDirectory()
        try directory.write("{}", to: "Package.swift")
        let context = try ContextEngine(scope: try AgentScope(root: directory.url), services: services())
            .build(options: .init(stage: .production))
        #expect(context.releaseStagesDeclared.isEmpty)
        #expect(context.releaseBlockers.isEmpty)
    }

    // MARK: checkpoints

    @Test("A checkpoint carries the critical findings forward as outstanding failures")
    func checkpointCarriesFailures() throws {
        var document = try context(findings: [finding(.critical, 1), finding(.low, 2)], budget: 200_000)
        document.gateFailures = ["a mandatory rule did not complete"]
        document.releaseBlockers = ["internal_testing/tests_passed: not_executed"]
        let checkpoint = CheckpointBuilder(context: document).build(objective: "ship the thing")

        #expect(checkpoint.objective == "ship the thing")
        #expect(checkpoint.outstandingFailures.contains { $0.contains("demo.rule critical") })
        #expect(checkpoint.outstandingFailures.contains { $0.contains("release blocker") })
        #expect(checkpoint.outstandingFailures.contains("a mandatory rule did not complete"))
    }

    /// A checkpoint recording a next action is a handoff. Reading it as
    /// permission is the mistake this sentence exists to prevent.
    @Test("A checkpoint states that it is not an authorization")
    func checkpointIsNotAuthorization() throws {
        let document = try context(findings: [], budget: 200_000)
        let checkpoint = CheckpointBuilder(context: document)
            .build(objective: nil, nextAction: "implement the retry")
        #expect(checkpoint.limitations.contains { $0.contains("not an authorization") })
    }

    @Test("Uncommitted changes are counted only when the caller supplies a count, and never attributed")
    func workingTreeIsNotAttributed() throws {
        let document = try context(findings: [], budget: 200_000)
        let builder = CheckpointBuilder(context: document)
        let silent = builder.build(objective: nil)
        #expect(silent.uncommittedPathCount == nil)
        #expect(silent.workingTreeNote.contains("attributes none of them to anybody"))

        let counted = builder.build(objective: nil, uncommittedPathCount: 4)
        #expect(counted.uncommittedPathCount == 4)
        #expect(counted.workingTreeNote.contains("who changed them is not established"))
    }

    @Test("A checkpoint keeps exactly one previous generation beside it")
    func checkpointKeepsOneGeneration() throws {
        let directory = try TemporaryDirectory()
        let store = CheckpointStore(projectRoot: directory.url)
        #expect(store.exists == false)

        let first = Checkpoint(recordedAt: Date(timeIntervalSince1970: 0), workingTreeNote: "none", objective: "first")
        _ = try store.save(first)
        let second = Checkpoint(recordedAt: Date(timeIntervalSince1970: 60), workingTreeNote: "none", objective: "second")
        _ = try store.save(second)

        #expect(try store.load()?.objective == "second")
        let previous = directory.url.appendingPathComponent(".apex/agent/checkpoint.previous.json")
        let recovered = try Checkpoint.decode(from: try Data(contentsOf: previous))
        #expect(recovered.objective == "first")
    }

    @Test("A checkpoint document round-trips and refuses an unsupported schema")
    func checkpointSchema() throws {
        let checkpoint = Checkpoint(recordedAt: Date(timeIntervalSince1970: 0), workingTreeNote: "none")
        #expect(try Checkpoint.decode(from: try checkpoint.encoded()).workingTreeNote == "none")
        #expect(throws: ApexError.self) {
            try Checkpoint.decode(from: Data("{\"schemaVersion\":42}".utf8))
        }
    }

    @Test("A checkpoint holds no transcript field of any kind")
    func noTranscript() throws {
        let checkpoint = Checkpoint(recordedAt: Date(timeIntervalSince1970: 0), workingTreeNote: "none")
        let encoded = String(decoding: try checkpoint.encoded(), as: UTF8.self)
        for forbidden in ["prompt", "conversation", "transcript", "message", "completion"] {
            #expect(!encoded.lowercased().contains(forbidden), "a checkpoint must not carry a \(forbidden)")
        }
    }
}
