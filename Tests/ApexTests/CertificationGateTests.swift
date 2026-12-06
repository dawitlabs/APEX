import ApexCertification
import ApexCore
import Foundation
import Testing

/// The release gate: what fails, what cannot pass, and what a waiver does.
///
/// The property under test throughout is that an absence never becomes a pass.
/// Seven outcomes exist so that "nobody ran this" and "this host cannot run
/// it" do not collapse into "fine", and five of the seven fail a mandatory
/// requirement.
@Suite("Certification gate")
struct CertificationGateTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let revision = "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0"

    static let digest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    static func candidate(
        stage: ReleaseStage = .internalTesting,
        platform: CertificationPlatform = .portable,
        build: BuildEvidence? = passingBuild,
        tests: [CertificationTestEvidence] = [passingTests],
        artifacts: [ArtifactEvidence]? = nil,
        waivers: [Waiver] = []
    ) -> ReleaseCandidate {
        ReleaseCandidate(
            generatedAt: now,
            candidateID: "rc-1",
            stage: stage,
            platform: platform,
            application: ApplicationIdentity(
                identifier: "com.example.demo", name: "Demo",
                marketingVersion: "1.4.0", buildVersion: "77"
            ),
            source: SourceRevisionEvidence(
                revision: revision, branch: "main", dirty: false, provenance: .localExecution
            ),
            build: build,
            tests: tests,
            artifacts: artifacts ?? [passingArtifact],
            waivers: waivers
        )
    }

    static let passingBuild = BuildEvidence(
        provenance: .localExecution,
        buildSystem: "swiftpm",
        configuration: "release",
        outcome: .passed,
        startedAt: now.addingTimeInterval(-600),
        durationSeconds: 42,
        producedArtifactDigest: digest
    )

    static let passingTests = CertificationTestEvidence(
        provenance: .localExecution,
        framework: "swift-testing",
        source: "xunit",
        executed: 901,
        passed: 901,
        failed: 0,
        skipped: 4,
        destination: "host",
        sourceRevision: revision,
        recordedAt: now.addingTimeInterval(-300)
    )

    static var passingArtifact: ArtifactEvidence {
        ArtifactEvidence(
            kind: .other,
            path: ".build/release/demo",
            byteCount: 1024,
            digest: ArtifactDigest(
                algorithm: "sha256", state: .matched,
                declared: digest, computed: digest, byteCount: 1024, backend: "sha256sum"
            ),
            identity: ApplicationIdentity(identifier: "com.example.demo", marketingVersion: "1.4.0")
        )
    }

    static func policy(
        _ requirements: [ReleaseRequirement],
        stage: ReleaseStage = .internalTesting,
        waivers: [Waiver] = []
    ) -> ReleasePolicy {
        ReleasePolicy(stages: [stage.rawValue: StagePolicy(requirements: requirements, waivers: waivers)])
    }

    static let portableHost = HostCapability(
        canBuildApple: false, canBuildAndroid: false,
        canVerifyAppleSignature: false, canVerifyAndroidSignature: false,
        canComputeDigest: true, platformDescription: "Linux x86_64"
    )

    static func evaluate(
        _ candidate: ReleaseCandidate,
        _ policy: ReleasePolicy,
        stage: ReleaseStage = .internalTesting,
        host: HostCapability = portableHost,
        external: ExternalEvidenceSummary = ExternalEvidenceSummary(),
        now instant: Date = now
    ) -> CertificationReport {
        CertificationEvaluator.evaluate(
            candidate: candidate, policy: policy, stage: stage, host: host,
            external: external, projectName: "Demo", policyPath: ".apex/release.json", now: instant
        )
    }

    private func outcome(_ report: CertificationReport, _ id: ReleaseRequirementID) throws -> CertificationOutcome {
        try #require(report.results.first { $0.requirement == id }).outcome
    }

    // MARK: the shape of a verdict

    @Test("A stage with no requirements cannot pass: an empty policy establishes nothing")
    func emptyStageDoesNotPass() throws {
        let report = Self.evaluate(Self.candidate(), Self.policy([]))
        #expect(report.results.isEmpty)
        #expect(!report.passed)
        #expect(report.exitCode != .success)
    }

    @Test("Every mandatory requirement satisfied is a pass, and the report says what that does not mean")
    func passing() throws {
        let report = Self.evaluate(Self.candidate(), Self.policy([
            ReleaseRequirement(requirement: .nativeCompilation, mandatory: false),
            ReleaseRequirement(requirement: .nativeTestsExecuted, mandatory: false),
            ReleaseRequirement(requirement: .noFailedTests, mandatory: false),
            ReleaseRequirement(requirement: .sourceCorrespondence),
            ReleaseRequirement(requirement: .artifactCorrespondence),
            ReleaseRequirement(requirement: .waiversReviewed),
        ]))
        #expect(report.passed, "blockers: \(report.blockers.map { "\($0.requirement.rawValue)=\($0.outcome.rawValue): \($0.summary)" })")
        #expect(report.exitCode == .success)
        #expect(report.limitations.contains(CertificationEvaluator.noStoreApprovalLimitation))
        // A portable candidate cannot claim native readiness, and the report
        // has to say so even when it passes.
        #expect(report.limitations.contains(CertificationEvaluator.portablePassLimitation))
    }

    @Test("An advisory requirement that fails does not block, and is still reported as failed")
    func advisoryDoesNotBlock() throws {
        let report = Self.evaluate(
            Self.candidate(tests: []),
            Self.policy([
                ReleaseRequirement(requirement: .nativeTestsExecuted, mandatory: false),
                ReleaseRequirement(requirement: .waiversReviewed),
            ])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .incomplete)
        #expect(report.passed)
    }

    // MARK: zero tests, unknown tests, failing tests

    @Test("Zero executed tests fails: a suite that ran nothing establishes nothing")
    func zeroTestsFails() throws {
        var record = Self.passingTests
        record.executed = 0
        record.passed = 0
        let report = Self.evaluate(
            Self.candidate(tests: [record]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .failed)
        #expect(!report.passed)
    }

    @Test("An unknown executed count is inconclusive, which is neither zero nor a pass")
    func unknownCountIsInconclusive() throws {
        var record = Self.passingTests
        record.executed = nil
        record.passed = nil
        let report = Self.evaluate(
            Self.candidate(tests: [record]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .inconclusive)
        #expect(!report.passed)
    }

    @Test("No test evidence at all is incomplete, not a pass")
    func noTestEvidence() throws {
        let report = Self.evaluate(
            Self.candidate(tests: []),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .incomplete)
    }

    @Test("A failing test fails the no-failures requirement")
    func failingTests() throws {
        var record = Self.passingTests
        record.failed = 3
        let report = Self.evaluate(
            Self.candidate(tests: [record]),
            Self.policy([ReleaseRequirement(requirement: .noFailedTests)])
        )
        #expect(try outcome(report, .noFailedTests) == .failed)
    }

    @Test("Imported test evidence does not satisfy a requirement that demands local execution")
    func importedTestsRefusedWhereLocalDemanded() throws {
        var record = Self.passingTests
        record.provenance = .imported
        let report = Self.evaluate(
            Self.candidate(tests: [record]),
            Self.policy([
                ReleaseRequirement(requirement: .nativeTestsExecuted, requireLocalExecution: true),
            ])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .incomplete)

        let permissive = Self.evaluate(
            Self.candidate(tests: [record]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        #expect(try outcome(permissive, .nativeTestsExecuted) == .passed)
        let result = try #require(permissive.results.first)
        #expect(result.provenance == .imported)
        // The record itself declared no limitations. The gate states the
        // provenance limitation anyway: a document that forgot to mention it
        // has not thereby earned one fewer.
        #expect(record.limitations.isEmpty)
        #expect(result.limitations.contains(EvidenceProvenance.imported.limitation))
    }

    @Test("Test evidence older than the policy's bound is refused, and absent timing is not treated as fresh")
    func staleEvidence() throws {
        var old = Self.passingTests
        old.recordedAt = Self.now.addingTimeInterval(-60 * 60 * 72)
        let report = Self.evaluate(
            Self.candidate(tests: [old]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted, maximumEvidenceAgeHours: 24)])
        )
        #expect(try outcome(report, .nativeTestsExecuted) != .passed)

        var undated = Self.passingTests
        undated.recordedAt = nil
        let noTime = Self.evaluate(
            Self.candidate(tests: [undated]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted, maximumEvidenceAgeHours: 24)])
        )
        #expect(try outcome(noTime, .nativeTestsExecuted) != .passed)
    }

    @Test("Test evidence from another revision does not satisfy source correspondence")
    func revisionMismatch() throws {
        var record = Self.passingTests
        record.sourceRevision = String(repeating: "f", count: 40)
        let report = Self.evaluate(
            Self.candidate(tests: [record]),
            Self.policy([ReleaseRequirement(requirement: .sourceCorrespondence)])
        )
        #expect(try outcome(report, .sourceCorrespondence) == .failed)
    }

    @Test("A dirty working tree fails source correspondence, and an unknown dirty flag does not pass it")
    func dirtyTree() throws {
        var candidate = Self.candidate()
        candidate.source.dirty = true
        #expect(try outcome(
            Self.evaluate(candidate, Self.policy([ReleaseRequirement(requirement: .sourceCorrespondence)])),
            .sourceCorrespondence
        ) == .failed)

        candidate.source.dirty = nil
        #expect(try outcome(
            Self.evaluate(candidate, Self.policy([ReleaseRequirement(requirement: .sourceCorrespondence)])),
            .sourceCorrespondence
        ) != .passed)
    }

    // MARK: the artifact

    @Test("A digest that does not match the expected one fails, and an uncomputed digest does not pass")
    func digestRequirement() throws {
        let requirement = ReleaseRequirement(
            requirement: .artifactDigestVerified, expectedValue: Self.digest
        )
        #expect(try outcome(
            Self.evaluate(Self.candidate(), Self.policy([requirement])), .artifactDigestVerified
        ) == .passed)

        var mismatched = Self.passingArtifact
        mismatched.digest = ArtifactDigest(
            algorithm: "sha256", state: .mismatched,
            declared: Self.digest, computed: String(repeating: "0", count: 64)
        )
        #expect(try outcome(
            Self.evaluate(Self.candidate(artifacts: [mismatched]), Self.policy([requirement])),
            .artifactDigestVerified
        ) == .failed)

        var unavailable = Self.passingArtifact
        unavailable.digest = .unavailable("no hashing tool on this host", declared: Self.digest)
        #expect(try outcome(
            Self.evaluate(Self.candidate(artifacts: [unavailable]), Self.policy([requirement])),
            .artifactDigestVerified
        ) != .passed)

        var declaredOnly = Self.passingArtifact
        declaredOnly.digest = .declaredOnly(Self.digest)
        // A declared digest is a field in a document. It cannot establish
        // what the bytes are.
        #expect(try outcome(
            Self.evaluate(Self.candidate(artifacts: [declaredOnly]), Self.policy([requirement])),
            .artifactDigestVerified
        ) != .passed)
    }

    @Test("A digest matching bytes that are not the artifact the build produced fails correspondence")
    func wrongArtifactAssociation() throws {
        let other = String(repeating: "a", count: 64)
        var artifact = Self.passingArtifact
        artifact.digest = ArtifactDigest(
            algorithm: "sha256", state: .matched, declared: other, computed: other,
            byteCount: 1024, backend: "sha256sum"
        )
        // The artifact verifies against itself, and the build says it produced
        // different bytes. That is exactly the case a digest check alone misses.
        let report = Self.evaluate(
            Self.candidate(artifacts: [artifact]),
            Self.policy([
                ReleaseRequirement(requirement: .artifactDigestVerified, expectedValue: other),
                ReleaseRequirement(requirement: .artifactCorrespondence),
            ])
        )
        #expect(try outcome(report, .artifactDigestVerified) == .passed)
        #expect(try outcome(report, .artifactCorrespondence) == .failed)
        #expect(!report.passed)
    }

    @Test("No artifact at all does not pass an artifact requirement")
    func noArtifact() throws {
        let report = Self.evaluate(
            Self.candidate(artifacts: []),
            Self.policy([
                ReleaseRequirement(requirement: .artifactDigestVerified, expectedValue: Self.digest),
                ReleaseRequirement(requirement: .applicationIdentifier, expectedValue: "com.example.demo"),
            ])
        )
        #expect(try outcome(report, .artifactDigestVerified) == .incomplete)
        #expect(try outcome(report, .applicationIdentifier) == .incomplete)
    }

    @Test("An identifier the artifact does not carry fails, and the candidate's own claim is not a substitute")
    func identifier() throws {
        var artifact = Self.passingArtifact
        artifact.identity = ApplicationIdentity(identifier: "com.example.other", marketingVersion: "1.4.0")
        #expect(try outcome(
            Self.evaluate(
                Self.candidate(artifacts: [artifact]),
                Self.policy([ReleaseRequirement(requirement: .applicationIdentifier, expectedValue: "com.example.demo")])
            ),
            .applicationIdentifier
        ) == .failed)

        // Identity not read from the artifact: the candidate's header says
        // the right thing, which is a declaration and not the artifact.
        artifact.identity = nil
        #expect(try outcome(
            Self.evaluate(
                Self.candidate(artifacts: [artifact]),
                Self.policy([ReleaseRequirement(requirement: .applicationIdentifier, expectedValue: "com.example.demo")])
            ),
            .applicationIdentifier
        ) != .passed)
    }

    // MARK: what this host cannot do

    @Test("A requirement needing a toolchain this host lacks is unsupported, which fails a mandatory gate")
    func unsupportedFailsRatherThanPasses() throws {
        let report = Self.evaluate(
            Self.candidate(platform: .apple, build: nil, tests: []),
            Self.policy([
                ReleaseRequirement(requirement: .nativeCompilation),
                ReleaseRequirement(requirement: .signatureVerified),
            ])
        )
        for id in [ReleaseRequirementID.nativeCompilation, .signatureVerified] {
            let result = try #require(report.results.first { $0.requirement == id })
            #expect(result.outcome == .unsupported || result.outcome == .incomplete,
                    "\(id.rawValue) was \(result.outcome.rawValue)")
            #expect(!result.outcome.satisfiesMandatory)
        }
        #expect(!report.passed)
        #expect(report.exitCode != .success)
    }

    @Test("A simulator destination does not satisfy physical-device testing")
    func simulatorIsNotADevice() throws {
        var record = Self.passingTests
        record.destination = "platform=iOS Simulator,name=iPhone 16"
        #expect(try outcome(
            Self.evaluate(
                Self.candidate(platform: .apple, tests: [record]),
                Self.policy([ReleaseRequirement(requirement: .physicalDeviceTesting)])
            ),
            .physicalDeviceTesting
        ) != .passed)
    }

    // MARK: evidence from the other engines

    @Test("A security requirement with no audit report fails: a report nobody ran is not a clean one")
    func missingExternalReportFails() throws {
        let requirement = ReleaseRequirement(
            requirement: .securityRules, values: ["supply.insecure-repository"]
        )
        #expect(try outcome(
            Self.evaluate(Self.candidate(), Self.policy([requirement])), .securityRules
        ) == .notExecuted)

        let clean = Self.evaluate(
            Self.candidate(), Self.policy([requirement]),
            external: ExternalEvidenceSummary(
                sentinelFindingsByRule: ["supply.insecure-repository": 0],
                sentinelReportPath: "audit.json",
                recordedAt: Self.now
            )
        )
        #expect(try outcome(clean, .securityRules) == .passed)

        let dirty = Self.evaluate(
            Self.candidate(), Self.policy([requirement]),
            external: ExternalEvidenceSummary(
                sentinelFindingsByRule: ["supply.insecure-repository": 2],
                sentinelReportPath: "audit.json",
                recordedAt: Self.now
            )
        )
        #expect(try outcome(dirty, .securityRules) == .failed)
    }

    @Test("A rule absent from the audit report is not a rule that passed")
    func ruleAbsentFromReport() throws {
        let report = Self.evaluate(
            Self.candidate(),
            Self.policy([ReleaseRequirement(requirement: .securityRules, values: ["arch.forbidden-import"])]),
            external: ExternalEvidenceSummary(
                sentinelFindingsByRule: ["supply.insecure-repository": 0],
                sentinelReportPath: "audit.json",
                recordedAt: Self.now
            )
        )
        #expect(try outcome(report, .securityRules) != .passed)
    }

    @Test("A design check reported as skipped does not satisfy a design requirement")
    func skippedDesignCheck() throws {
        let report = Self.evaluate(
            Self.candidate(),
            Self.policy([ReleaseRequirement(requirement: .designChecks, values: ["design.contrast"])]),
            external: ExternalEvidenceSummary(
                designCheckOutcomes: ["design.contrast": "skipped"],
                designReportPath: "design.json",
                recordedAt: Self.now
            )
        )
        #expect(try outcome(report, .designChecks) != .passed)
    }

    // MARK: waivers

    @Test("A waiver records what did not pass, who accepted it and until when, and never makes it a pass")
    func waiver() throws {
        let waiver = Waiver(
            requirement: ReleaseRequirementID.nativeTestsExecuted.rawValue,
            rationale: "the device lane runs in the nightly pipeline, not on this host",
            approvedBy: "release-engineering",
            expiresAt: Self.now.addingTimeInterval(60 * 60 * 24),
            stages: [.internalTesting]
        )
        let report = Self.evaluate(
            Self.candidate(tests: [], waivers: [waiver]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        let result = try #require(report.results.first)
        #expect(result.outcome == .waived)
        #expect(result.waivedOutcome == .incomplete)
        #expect(result.waiver?.approvedBy == "release-engineering")
        #expect(report.passed)
        #expect(report.waived.count == 1)
        // The waived outcome is still in the record, so nobody reading the
        // report can mistake it for evidence.
        #expect(result.summary.contains("no test evidence"))
    }

    @Test("An expired waiver is not in force, and is reported as one that was not applied")
    func expiredWaiver() throws {
        let waiver = Waiver(
            requirement: ReleaseRequirementID.nativeTestsExecuted.rawValue,
            rationale: "expired",
            approvedBy: "release-engineering",
            expiresAt: Self.now.addingTimeInterval(-60),
            stages: [.internalTesting]
        )
        let report = Self.evaluate(
            Self.candidate(tests: [], waivers: [waiver]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .incomplete)
        #expect(!report.passed)
        #expect(report.inapplicableWaivers.count == 1)
    }

    @Test("A waiver declared for one stage does not apply at another")
    func waiverStageScope() throws {
        let waiver = Waiver(
            requirement: ReleaseRequirementID.nativeTestsExecuted.rawValue,
            rationale: "accepted for internal builds only",
            approvedBy: "release-engineering",
            expiresAt: Self.now.addingTimeInterval(60 * 60 * 24),
            stages: [.development]
        )
        let report = Self.evaluate(
            Self.candidate(tests: [], waivers: [waiver]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .incomplete)
        #expect(report.inapplicableWaivers.count == 1)
    }

    @Test("A waiver cannot upgrade a requirement that already passed, so it is never silently in play")
    func waiverDoesNotTouchAPass() throws {
        let waiver = Waiver(
            requirement: ReleaseRequirementID.nativeTestsExecuted.rawValue,
            rationale: "left in the policy by mistake",
            approvedBy: "release-engineering",
            expiresAt: Self.now.addingTimeInterval(60 * 60 * 24),
            stages: [.internalTesting]
        )
        let report = Self.evaluate(
            Self.candidate(waivers: [waiver]),
            Self.policy([ReleaseRequirement(requirement: .nativeTestsExecuted)])
        )
        #expect(try outcome(report, .nativeTestsExecuted) == .passed)
        #expect(report.waived.isEmpty)
    }

    @Test("An expired waiver fails the waivers-reviewed requirement")
    func waiversReviewed() throws {
        let waiver = Waiver(
            requirement: ReleaseRequirementID.designChecks.rawValue,
            rationale: "expired last week",
            approvedBy: "release-engineering",
            expiresAt: Self.now.addingTimeInterval(-60 * 60 * 24 * 7),
            stages: [.internalTesting]
        )
        let report = Self.evaluate(
            Self.candidate(waivers: [waiver]),
            Self.policy([ReleaseRequirement(requirement: .waiversReviewed)])
        )
        #expect(try outcome(report, .waiversReviewed) == .failed)
    }

    // MARK: stage separation

    @Test("The stages are ordered, and each one states what its pass means")
    func stageSeparation() throws {
        #expect(ReleaseStage.development < .internalTesting)
        #expect(ReleaseStage.internalTesting < .releaseCandidate)
        #expect(ReleaseStage.releaseCandidate < .production)
        for stage in ReleaseStage.allCases {
            #expect(!stage.assuranceStatement.isEmpty)
            #expect(!stage.assuranceStatement.lowercased().contains("apple approval"))
        }
    }

    @Test("A policy that declares one stage cannot gate another")
    func stageMustBeDeclared() throws {
        let policy = Self.policy(
            [ReleaseRequirement(requirement: .waiversReviewed)], stage: .development
        )
        #expect(policy.policy(for: .production) == nil)
        let report = Self.evaluate(Self.candidate(), policy, stage: .development)
        #expect(report.passed)
    }

    @Test("Nothing in a passing report claims store approval or native readiness it did not establish")
    func noOverclaiming() throws {
        let report = Self.evaluate(
            Self.candidate(), Self.policy([ReleaseRequirement(requirement: .waiversReviewed)])
        )
        #expect(report.passed)
        let text = (report.limitations + [report.assuranceStatement]).joined(separator: " ").lowercased()
        #expect(text.contains("not") && (text.contains("apple") || text.contains("store")))
        for result in report.results {
            #expect(!result.summary.lowercased().contains("approved by"))
        }
    }
}
