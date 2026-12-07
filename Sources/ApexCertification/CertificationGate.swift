import ApexCore
import Foundation

/// What a release requirement established.
///
/// Seven outcomes, and only `passed` and `waived` let a mandatory requirement
/// through. The other five exist so that "APEX could not check this" is never
/// written down as "this is fine": `incomplete` is missing evidence,
/// `unsupported` is a host that cannot produce it, `notExecuted` is evidence
/// nobody collected, `inconclusive` is evidence that does not answer the
/// question, and `failed` is the only one that means the thing is wrong.
public enum CertificationOutcome: String, Codable, Sendable, CaseIterable {
    case passed
    case failed
    /// The evidence this requirement needs is not in the candidate.
    case incomplete
    /// This host cannot produce the evidence at all, such as `codesign` on
    /// Linux.
    case unsupported
    /// The evidence could have been produced here and was not.
    case notExecuted = "not_executed"
    /// Evidence is present and does not support a verdict either way.
    case inconclusive
    /// The requirement did not pass, and a named person accepted that until a
    /// named date. The failure is still reported.
    case waived

    /// Only these two let a mandatory requirement through the gate.
    public var satisfiesMandatory: Bool { self == .passed || self == .waived }

    /// Outcomes that are an actual defect rather than an absence of evidence.
    public var isAdverse: Bool { self == .failed }

    public var label: String {
        switch self {
        case .passed: return "PASS"
        case .failed: return "FAIL"
        case .incomplete: return "INCOMPLETE"
        case .unsupported: return "UNSUPPORTED"
        case .notExecuted: return "NOT RUN"
        case .inconclusive: return "INCONCLUSIVE"
        case .waived: return "WAIVED"
        }
    }
}

/// One requirement's result.
public struct RequirementResult: Codable, Sendable, Equatable {
    public var requirement: ReleaseRequirementID
    public var mandatory: Bool
    public var outcome: CertificationOutcome
    /// What APEX established, in one sentence.
    public var summary: String
    /// The provenance of the evidence this verdict rests on, where there was
    /// any. A `local_execution` pass and an `imported` pass are different
    /// claims and the report prints which.
    public var provenance: EvidenceProvenance?
    /// What the reader established about the evidence, where the verdict rests
    /// on a report the caller named. Printed beside the outcome because
    /// `passed` on `integrity_checked` evidence and `passed` on
    /// `producer_asserted` evidence are different claims.
    public var trust: EvidenceTrust?
    /// The outcome before the waiver was applied. Set only when the outcome is
    /// `waived`, so a report can never hide what was waived.
    public var waivedOutcome: CertificationOutcome?
    public var waiver: Waiver?
    public var rationale: String?
    public var limitations: [String]

    public init(
        requirement: ReleaseRequirementID,
        mandatory: Bool,
        outcome: CertificationOutcome,
        summary: String,
        provenance: EvidenceProvenance? = nil,
        trust: EvidenceTrust? = nil,
        waivedOutcome: CertificationOutcome? = nil,
        waiver: Waiver? = nil,
        rationale: String? = nil,
        limitations: [String] = []
    ) {
        self.requirement = requirement
        self.mandatory = mandatory
        self.outcome = outcome
        self.summary = summary
        self.provenance = provenance
        self.trust = trust
        self.waivedOutcome = waivedOutcome
        self.waiver = waiver
        self.rationale = rationale
        self.limitations = limitations
    }
}

/// Summaries of what the other APEX engines established, supplied by the
/// caller.
///
/// `ApexCertification` links neither the rule engine, the design engine, the
/// performance engine nor the capability engine. It cannot run them and it
/// does not re-implement them: the CLI runs each one and hands the gate these
/// values. A `nil` field means **no such report was read**, which fails a
/// requirement that needs it rather than passing it.
public struct ExternalEvidenceSummary: Codable, Sendable, Equatable {
    /// Finding counts by rule id, from `apex audit`. Nil means no audit was
    /// read.
    public var sentinelFindingsByRule: [String: Int]?
    public var sentinelReportPath: String?
    /// Design check outcomes by check id, raw values from the design engine.
    public var designCheckOutcomes: [String: String]?
    public var designReportPath: String?
    /// Whether `apex benchmark gate` passed. Nil means no budget report.
    public var performanceBudgetsPassed: Bool?
    public var performanceReportPath: String?
    /// The accessibility report's outcome, raw. Nil means none was read.
    public var accessibilityOutcome: String?
    public var accessibilityReportPath: String?
    /// Capability outcomes by capability id, raw values from the capability
    /// engine.
    public var capabilityOutcomes: [String: String]?
    public var capabilityReportPath: String?
    /// When these were produced, for the staleness checks.
    public var recordedAt: Date?
    /// One entry per report the caller named, judged against what is being
    /// certified by ``EvidenceCorrespondence``.
    ///
    /// Separate from the summaries above because the two answer different
    /// questions: those say what the report *found*, this says whether the
    /// report is *about this release*. Round 09 had only the first, so a clean
    /// audit of an unrelated project satisfied a mandatory `security_rules`
    /// requirement and was labelled `local_execution` while doing it.
    public var assessments: [EvidenceAssessment]

    /// The assessment for one kind of report, by the key the CLI records.
    public func assessment(kind: String) -> EvidenceAssessment? {
        assessments.first { $0.kind == kind }
    }

    public init(
        sentinelFindingsByRule: [String: Int]? = nil,
        sentinelReportPath: String? = nil,
        designCheckOutcomes: [String: String]? = nil,
        designReportPath: String? = nil,
        performanceBudgetsPassed: Bool? = nil,
        performanceReportPath: String? = nil,
        accessibilityOutcome: String? = nil,
        accessibilityReportPath: String? = nil,
        capabilityOutcomes: [String: String]? = nil,
        capabilityReportPath: String? = nil,
        recordedAt: Date? = nil,
        assessments: [EvidenceAssessment] = []
    ) {
        self.sentinelFindingsByRule = sentinelFindingsByRule
        self.sentinelReportPath = sentinelReportPath
        self.designCheckOutcomes = designCheckOutcomes
        self.designReportPath = designReportPath
        self.performanceBudgetsPassed = performanceBudgetsPassed
        self.performanceReportPath = performanceReportPath
        self.accessibilityOutcome = accessibilityOutcome
        self.accessibilityReportPath = accessibilityReportPath
        self.capabilityOutcomes = capabilityOutcomes
        self.capabilityReportPath = capabilityReportPath
        self.recordedAt = recordedAt
        self.assessments = assessments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sentinelFindingsByRule: try container.decodeIfPresent([String: Int].self, forKey: .sentinelFindingsByRule),
            sentinelReportPath: try container.decodeIfPresent(String.self, forKey: .sentinelReportPath),
            designCheckOutcomes: try container.decodeIfPresent([String: String].self, forKey: .designCheckOutcomes),
            designReportPath: try container.decodeIfPresent(String.self, forKey: .designReportPath),
            performanceBudgetsPassed: try container.decodeIfPresent(Bool.self, forKey: .performanceBudgetsPassed),
            performanceReportPath: try container.decodeIfPresent(String.self, forKey: .performanceReportPath),
            accessibilityOutcome: try container.decodeIfPresent(String.self, forKey: .accessibilityOutcome),
            accessibilityReportPath: try container.decodeIfPresent(String.self, forKey: .accessibilityReportPath),
            capabilityOutcomes: try container.decodeIfPresent([String: String].self, forKey: .capabilityOutcomes),
            capabilityReportPath: try container.decodeIfPresent(String.self, forKey: .capabilityReportPath),
            recordedAt: try container.decodeIfPresent(Date.self, forKey: .recordedAt),
            assessments: try container.decodeIfPresent([EvidenceAssessment].self, forKey: .assessments) ?? []
        )
    }
}

/// What the host can do, so a requirement needing a native toolchain reports
/// `unsupported` rather than `failed` where the host genuinely cannot answer.
///
/// The distinction matters because the remedies differ: `failed` is "fix the
/// application", `unsupported` is "run this on a machine that can check it".
/// Both stop a mandatory gate passing.
public struct HostCapability: Codable, Sendable, Equatable {
    public var canBuildApple: Bool
    public var canBuildAndroid: Bool
    public var canVerifyAppleSignature: Bool
    public var canVerifyAndroidSignature: Bool
    public var canComputeDigest: Bool
    public var platformDescription: String

    public init(
        canBuildApple: Bool,
        canBuildAndroid: Bool,
        canVerifyAppleSignature: Bool,
        canVerifyAndroidSignature: Bool,
        canComputeDigest: Bool,
        platformDescription: String
    ) {
        self.canBuildApple = canBuildApple
        self.canBuildAndroid = canBuildAndroid
        self.canVerifyAppleSignature = canVerifyAppleSignature
        self.canVerifyAndroidSignature = canVerifyAndroidSignature
        self.canComputeDigest = canComputeDigest
        self.platformDescription = platformDescription
    }
}

/// The gate's result.
public struct CertificationReport: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var apexVersion: String
    public var generatedAt: Date
    public var projectName: String
    public var candidateID: String
    public var stage: ReleaseStage
    public var platform: CertificationPlatform
    public var application: ApplicationIdentity
    public var policyPath: String
    public var results: [RequirementResult]
    /// Waivers the policy declares that are expired or do not apply, listed
    /// so an exception cannot quietly stop existing.
    public var inapplicableWaivers: [Waiver]
    public var limitations: [String]

    public init(
        schemaVersion: Int = CertificationReport.currentSchemaVersion,
        apexVersion: String = Apex.version,
        generatedAt: Date,
        projectName: String,
        candidateID: String,
        stage: ReleaseStage,
        platform: CertificationPlatform,
        application: ApplicationIdentity,
        policyPath: String,
        results: [RequirementResult],
        inapplicableWaivers: [Waiver] = [],
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.generatedAt = generatedAt
        self.projectName = projectName
        self.candidateID = candidateID
        self.stage = stage
        self.platform = platform
        self.application = application
        self.policyPath = policyPath
        self.results = results
        self.inapplicableWaivers = inapplicableWaivers
        self.limitations = limitations
    }

    /// Requirements that stop the gate passing: a mandatory requirement whose
    /// outcome is not `passed` or `waived`.
    public var blockers: [RequirementResult] {
        results.filter { $0.mandatory && !$0.outcome.satisfiesMandatory }
    }

    public var waived: [RequirementResult] {
        results.filter { $0.outcome == .waived }
    }

    /// There is no score. The gate passed or it did not, and a single
    /// mandatory blocker decides it
    /// ([ADR 0007](Documentation/decisions/0007-no-overall-score.md)).
    public var passed: Bool { blockers.isEmpty && !results.isEmpty }

    public var exitCode: ApexExitCode {
        results.isEmpty ? .usageError : (passed ? .success : .verificationFailed)
    }

    /// The sentence every report ends with, so a pass cannot be read as more
    /// than the stage it was taken at.
    public var assuranceStatement: String { stage.assuranceStatement }
}

/// Judges a release candidate against one stage of a release policy.
///
/// ## The three rules that matter
///
/// **Missing mandatory evidence fails.** Not "passes with a note". If a
/// requirement is mandatory and the candidate carries nothing that answers it,
/// the result is `incomplete` and the gate does not pass.
///
/// **A waiver does not turn a failure into a pass.** It records that the
/// failure was accepted, by a named person, until a named date. The result's
/// `waivedOutcome` holds what it would have been, every report prints both,
/// and an expired waiver stops applying without anybody doing anything.
///
/// **Zero executed tests never satisfies a test requirement.** Neither does an
/// unknown count. `nativeTestsExecuted` needs a positive number somebody
/// reported.
public enum CertificationEvaluator {
    public static let noStoreApprovalLimitation =
        "APEX certification is not approval by Apple or Google. It evaluates the engineering requirements this project declared in its own release policy, and nothing else. No store API was called and no review guideline was evaluated."

    public static let importedEvidenceLimitation =
        "Evidence marked imported reached APEX as a document. It carries no signature and no attestation, so it establishes what the document claims rather than that a run produced it."

    public static let portablePassLimitation =
        "A gate that passes using only portable evidence is not evidence of a certified native application. Native compilation, native test execution and signature verification are separate requirements, and a policy that does not declare them has not checked them."

    public static func evaluate(
        candidate: ReleaseCandidate,
        policy: ReleasePolicy,
        stage: ReleaseStage,
        host: HostCapability,
        external: ExternalEvidenceSummary = ExternalEvidenceSummary(),
        projectName: String,
        policyPath: String = ReleasePolicy.defaultRelativePath,
        now: Date = Date()
    ) -> CertificationReport {
        let stagePolicy = policy.policy(for: stage) ?? StagePolicy()
        let waivers = stagePolicy.waivers + candidate.waivers
        let applicable = waivers.filter { $0.applies(at: now, stage: stage) }
        let inapplicable = waivers.filter { !$0.applies(at: now, stage: stage) }

        var results: [RequirementResult] = []
        for requirement in stagePolicy.requirements {
            var result = judge(
                requirement,
                candidate: candidate,
                stage: stage,
                host: host,
                external: external,
                waivers: waivers,
                now: now
            )
            // The waiver is applied last, and only to a result that did not
            // already pass, so a waiver can never change what was established.
            if !result.outcome.satisfiesMandatory,
               let waiver = applicable.first(where: { $0.requirement == requirement.requirement.rawValue }) {
                result = RequirementResult(
                    requirement: result.requirement,
                    mandatory: result.mandatory,
                    outcome: .waived,
                    summary: result.summary,
                    provenance: result.provenance,
                    waivedOutcome: result.outcome,
                    waiver: waiver,
                    rationale: result.rationale,
                    limitations: result.limitations + [
                        "This requirement did not pass. \(waiver.approvedBy) accepted that until \(ISO8601DateFormatter().string(from: waiver.expiresAt)); after then the gate fails on it again."
                    ]
                )
            }
            results.append(result)
        }

        var limitations = [noStoreApprovalLimitation, portablePassLimitation]
        if candidate.tests.contains(where: { $0.provenance == .imported })
            || candidate.build?.provenance == .imported {
            limitations.append(importedEvidenceLimitation)
        }

        return CertificationReport(
            generatedAt: now,
            projectName: projectName,
            candidateID: candidate.candidateID,
            stage: stage,
            platform: candidate.platform,
            application: candidate.application,
            policyPath: policyPath,
            results: results,
            inapplicableWaivers: inapplicable,
            limitations: limitations
        )
    }

    // MARK: one requirement

    private static func judge(
        _ requirement: ReleaseRequirement,
        candidate: ReleaseCandidate,
        stage: ReleaseStage,
        host: HostCapability,
        external: ExternalEvidenceSummary,
        waivers: [Waiver],
        now: Date
    ) -> RequirementResult {
        func result(
            _ outcome: CertificationOutcome,
            _ summary: String,
            provenance: EvidenceProvenance? = nil,
            limitations: [String] = []
        ) -> RequirementResult {
            // Evidence APEX did not execute carries its provenance
            // limitation whatever the record it came from says, because a
            // document that states no limitations has not thereby earned one
            // fewer. Without this a passing requirement backed entirely by an
            // imported count reads as locally established.
            var stated = limitations
            if let provenance, !provenance.isLocallyExecuted,
               !stated.contains(provenance.limitation) {
                stated.append(provenance.limitation)
            }
            // The assessment's own limitations ride along with every verdict
            // that rests on that report, so a pass can never be printed
            // without what the reader could not establish about the evidence
            // behind it.
            var trust: EvidenceTrust?
            if let kind = requirement.requirement.externalEvidenceKind,
               let assessment = external.assessment(kind: kind.rawValue) {
                trust = assessment.effectiveTrust
                for note in assessment.limitations where !stated.contains(note) {
                    stated.append(note)
                }
            }
            return RequirementResult(
                requirement: requirement.requirement,
                mandatory: requirement.mandatory,
                outcome: outcome,
                summary: summary,
                provenance: provenance,
                trust: trust,
                rationale: requirement.rationale,
                limitations: stated
            )
        }

        /// Refuses a report that is not about this release, before anything it
        /// contains is read.
        ///
        /// This is the correction Round 10 exists for. The gate runs none of
        /// the engines whose reports it reads, so a path on the command line
        /// is the whole of the trust boundary: before this, a clean audit of
        /// an unrelated project satisfied a mandatory `security_rules`
        /// requirement, and the result said `local_execution` while doing it.
        ///
        /// Four refusals, in order of how little room there is to argue:
        /// evidence about another project or with altered bytes, which no
        /// stage has a legitimate reading of; a run the producer says did not
        /// finish; an identity field the policy declared and that does not
        /// correspond; and evidence below the trust floor in force.
        func refusedForEvidenceIntegrity() -> RequirementResult? {
            guard let kind = requirement.requirement.externalEvidenceKind,
                  let assessment = external.assessment(kind: kind.rawValue) else { return nil }

            if let binding = assessment.bindingMismatches.first {
                return result(
                    .failed,
                    "the \(kind.rawValue) report at \(assessment.path) is not evidence about this release: \(binding.detail)",
                    provenance: .imported
                )
            }

            // An aborted run is refused whatever the requirement asks: a run
            // that was abandoned part-way says nothing reliable about what it
            // did do. A *partial* run is different, and the distinction took a
            // real case to find. A requirement naming four rules checks those
            // four rules' own outcomes; refusing it because a fifth rule
            // nobody asked about reported not_executed is the kind of
            // over-strict gate that gets worked around. A policy that needs a
            // complete run says so by declaring 'completion'.
            let completion = assessment.correspondence(.completion)
            if assessment.envelope.completion == .aborted {
                return result(
                    .incomplete,
                    "the \(kind.rawValue) report records a run that was aborted, so nothing in it is a complete account of anything",
                    provenance: .imported
                )
            }

            for field in requirement.requiredEvidenceIdentity {
                guard let comparison = field == .completion ? completion : assessment.correspondence(field) else { continue }
                switch comparison.outcome {
                case .matched:
                    continue
                case .mismatched:
                    return result(
                        .failed,
                        "this requirement declares that the \(kind.rawValue) evidence's \(field.rawValue) must correspond, and it does not: \(comparison.detail)",
                        provenance: .imported
                    )
                case .indeterminate, .notApplicable:
                    return result(
                        .incomplete,
                        "this requirement declares that the \(kind.rawValue) evidence's \(field.rawValue) must correspond, and the comparison is \(comparison.outcome.rawValue): \(comparison.detail)",
                        provenance: .imported
                    )
                }
            }

            if let floor = requirement.effectiveMinimumTrust, assessment.effectiveTrust < floor {
                let unreachable = !EvidenceTrust.producible.contains(floor)
                return result(
                    unreachable ? .unsupported : .incomplete,
                    unreachable
                        ? "this requirement needs '\(floor.rawValue)' evidence and this build produces none: APEX holds no keys and verifies no signatures"
                        : "the \(kind.rawValue) report carries '\(assessment.effectiveTrust.rawValue)' trust and this requirement needs at least '\(floor.rawValue)'",
                    provenance: .imported
                )
            }
            return nil
        }

        /// Imported evidence, where the requirement insists on local
        /// execution, is refused before its contents are looked at.
        func refusedForProvenance(_ provenance: EvidenceProvenance) -> RequirementResult? {
            guard requirement.requireLocalExecution, !provenance.isLocallyExecuted else { return nil }
            return result(
                .incomplete,
                "the evidence is \(provenance.rawValue) and this requirement accepts only evidence APEX executed itself",
                provenance: provenance,
                limitations: [provenance.limitation]
            )
        }

        /// Evidence older than the declared bound fails: a build from last
        /// month cannot carry a release today.
        func refusedForAge(_ recordedAt: Date?, what: String) -> RequirementResult? {
            guard let hours = requirement.maximumEvidenceAgeHours else { return nil }
            guard let recordedAt else {
                return result(
                    .incomplete,
                    "\(what) carries no timestamp, so its age cannot be checked against the \(hours)-hour bound"
                )
            }
            let ageHours = now.timeIntervalSince(recordedAt) / 3600
            guard ageHours > Double(hours) else { return nil }
            return result(
                .failed,
                "\(what) was recorded \(String(format: "%.1f", ageHours)) hours ago, over the \(hours)-hour bound this requirement declares"
            )
        }

        switch requirement.requirement {
        case .nativeCompilation:
            guard let build = candidate.build else {
                return result(.incomplete, "the candidate carries no build evidence, so nothing establishes that it compiles")
            }
            if let refusal = refusedForProvenance(build.provenance) { return refusal }
            if let refusal = refusedForAge(build.startedAt, what: "the build evidence") { return refusal }
            switch build.outcome {
            case .passed:
                return result(
                    .passed,
                    "\(build.buildSystem) built \(build.target ?? "the default target")\(build.configuration.map { " in \($0)" } ?? "") and succeeded",
                    provenance: build.provenance,
                    limitations: build.limitations
                )
            case .failed:
                return result(
                    .failed,
                    "\(build.buildSystem) reported \(build.diagnostics.filter { $0.severity == .error }.count) error(s)",
                    provenance: build.provenance,
                    limitations: build.limitations
                )
            case .unsupported:
                return result(
                    .unsupported,
                    "this host cannot run \(build.buildSystem): \(host.platformDescription)",
                    provenance: build.provenance,
                    limitations: build.limitations
                )
            case .notExecuted:
                return result(.notExecuted, "the build was not run", provenance: build.provenance, limitations: build.limitations)
            case .skipped:
                return result(.incomplete, "the build was skipped, so it established nothing", provenance: build.provenance)
            case .inconclusive, .infrastructureError:
                return result(
                    .inconclusive,
                    "the build evidence is \(build.outcome.rawValue) and does not support a verdict",
                    provenance: build.provenance,
                    limitations: build.limitations
                )
            }

        case .nativeTestsExecuted:
            guard !candidate.tests.isEmpty else {
                return result(.incomplete, "the candidate carries no test evidence, so no test is known to have run")
            }
            let relevant = candidate.tests.filter { !requirement.requireLocalExecution || $0.provenance.isLocallyExecuted }
            guard !relevant.isEmpty else {
                return result(
                    .incomplete,
                    "every test record is imported and this requirement accepts only evidence APEX executed itself",
                    provenance: .imported,
                    limitations: [EvidenceProvenance.imported.limitation]
                )
            }
            if let newest = relevant.compactMap(\.recordedAt).max(),
               let refusal = refusedForAge(newest, what: "the newest test evidence") {
                return refusal
            }
            if requirement.maximumEvidenceAgeHours != nil, relevant.allSatisfy({ $0.recordedAt == nil }),
               let refusal = refusedForAge(nil, what: "the test evidence") {
                return refusal
            }
            let executed = relevant.compactMap(\.executed).reduce(0, +)
            let unknown = relevant.filter(\.executionIsUnknown)
            guard relevant.contains(where: \.satisfiesNonzeroExecution) else {
                if !unknown.isEmpty, executed == 0 {
                    return result(
                        .inconclusive,
                        "\(unknown.count) test record(s) report no executed count, so it is not known whether any test ran. An unparseable count is not zero and it is not a pass either",
                        provenance: relevant[0].provenance
                    )
                }
                return result(
                    .failed,
                    "the test evidence reports 0 executed tests. A suite that exits 0 having run nothing establishes nothing",
                    provenance: relevant[0].provenance
                )
            }
            let provenance: EvidenceProvenance = relevant.allSatisfy { $0.provenance.isLocallyExecuted }
                ? .localExecution : .imported
            var limitations = relevant.flatMap(\.limitations)
            if !unknown.isEmpty {
                limitations.append("\(unknown.count) further test record(s) report no executed count and were not added to the total.")
            }
            return result(
                .passed,
                "\(executed) test(s) executed across \(relevant.count) record(s) (\(relevant.map(\.framework).joined(separator: ", ")))",
                provenance: provenance,
                limitations: limitations
            )

        case .noFailedTests:
            guard !candidate.tests.isEmpty else {
                return result(.incomplete, "the candidate carries no test evidence, so no failure is known to be absent")
            }
            let failing = candidate.tests.filter(\.hasFailures)
            guard failing.isEmpty else {
                let total = failing.compactMap(\.failed).reduce(0, +)
                return result(
                    .failed,
                    "\(total) test(s) failed across \(failing.count) record(s)",
                    provenance: failing[0].provenance
                )
            }
            let unknown = candidate.tests.filter { $0.failed == nil }
            guard unknown.isEmpty else {
                return result(
                    .inconclusive,
                    "\(unknown.count) test record(s) report no failure count, so the absence of failures is not established",
                    provenance: unknown[0].provenance
                )
            }
            // A record that executed nothing reports zero failures truthfully
            // and establishes nothing by it. A suite that skipped all 146 of
            // its tests must not read as a suite with no failures.
            guard candidate.tests.contains(where: \.satisfiesNonzeroExecution) else {
                return result(
                    .inconclusive,
                    "every test record reports 0 failures and none reports a test that ran, so no test existed to fail",
                    provenance: candidate.tests[0].provenance
                )
            }
            return result(
                .passed,
                "every test record reports 0 failures",
                provenance: candidate.tests.allSatisfy { $0.provenance.isLocallyExecuted } ? .localExecution : .imported
            )

        case .physicalDeviceTesting:
            guard !candidate.tests.isEmpty else {
                return result(.incomplete, "the candidate carries no test evidence, so no device run is known")
            }
            let destinations = candidate.tests.compactMap(\.destination)
            guard !destinations.isEmpty else {
                return result(
                    .incomplete,
                    "no test record names a destination, so whether anything ran on a physical device is not established"
                )
            }
            let simulated = destinations.filter {
                let lowered = $0.lowercased()
                return lowered.contains("simulator") || lowered.contains("emulator") || lowered == "host"
            }
            guard simulated.count < destinations.count else {
                return result(
                    .failed,
                    "every destination is a simulator, an emulator or the host: \(destinations.joined(separator: ", "))"
                )
            }
            return result(
                .passed,
                "at least one test record names a physical destination: \(destinations.filter { !simulated.contains($0) }.joined(separator: ", "))",
                provenance: candidate.tests[0].provenance,
                limitations: ["A destination is a string in the evidence. APEX did not observe the hardware."]
            )

        case .securityRules:
            guard let findings = external.sentinelFindingsByRule else {
                return result(.notExecuted, "no audit report was read, so no rule is known to have run. Pass --audit-report with 'apex audit --json' output")
            }
            if let refusal = refusedForEvidenceIntegrity() { return refusal }
            guard !requirement.values.isEmpty else {
                return result(.incomplete, "the requirement names no rule, so there is nothing to check. List the rule ids in 'values'")
            }
            let missing = requirement.values.filter { findings[$0] == nil }
            guard missing.isEmpty else {
                return result(
                    .incomplete,
                    "the audit reports nothing for \(missing.sorted().joined(separator: ", ")), so those rules established nothing",
                    provenance: .imported,
                    limitations: ["A rule absent from an audit report did not run. An absent finding count is not a count of zero."]
                )
            }
            let offending = requirement.values.filter { (findings[$0] ?? 0) > 0 }
            guard offending.isEmpty else {
                return result(
                    .failed,
                    "\(offending.sorted().map { "\($0) (\(findings[$0] ?? 0))" }.joined(separator: ", "))",
                    provenance: .imported
                )
            }
            return result(
                .passed,
                "\(requirement.values.count) required rule(s) ran and reported no findings\(external.sentinelReportPath.map { " (\($0))" } ?? "")",
                provenance: .imported
            )

        case .designChecks:
            guard let outcomes = external.designCheckOutcomes else {
                return result(.notExecuted, "no design report was read, so no design check is known to have run. Pass --design-report with 'apex design audit --json' output")
            }
            if let refusal = refusedForEvidenceIntegrity() { return refusal }
            guard !requirement.values.isEmpty else {
                return result(.incomplete, "the requirement names no design check. List the check ids in 'values'")
            }
            var failing: [String] = []
            var unestablished: [String] = []
            for check in requirement.values {
                switch outcomes[check] {
                case "passed": continue
                case .some(let other): failing.append("\(check) (\(other))")
                case nil: unestablished.append(check)
                }
            }
            guard unestablished.isEmpty else {
                return result(
                    .incomplete,
                    "the design report carries no outcome for \(unestablished.sorted().joined(separator: ", "))",
                    provenance: .imported
                )
            }
            guard failing.isEmpty else {
                return result(.failed, failing.sorted().joined(separator: ", "), provenance: .imported)
            }
            return result(
                .passed,
                "\(requirement.values.count) required design check(s) passed",
                provenance: .imported,
                limitations: ["Every design verdict is arithmetic over declarations in files. APEX renders nothing and decodes no image."]
            )

        case .performanceBudgets:
            guard let passed = external.performanceBudgetsPassed else {
                return result(.notExecuted, "no performance budget report was read, so no budget is known to have been evaluated")
            }
            if let refusal = refusedForEvidenceIntegrity() { return refusal }
            return passed
                ? result(
                    .passed,
                    "every declared budget passed\(external.performanceReportPath.map { " (\($0))" } ?? "")",
                    provenance: .imported,
                    limitations: ["A host-process measurement is not a device, app, frame, battery or thermal measurement."]
                )
                : result(.failed, "at least one declared budget was exceeded", provenance: .imported)

        case .accessibilityEvidence:
            guard let outcome = external.accessibilityOutcome else {
                return result(.notExecuted, "no accessibility report was read, so no accessibility evidence exists for this candidate. Pass --accessibility-report with 'apex experience accessibility --json' output")
            }
            if let refusal = refusedForEvidenceIntegrity() { return refusal }
            guard outcome == "satisfied" else {
                // A requirement the report says needs a device is not a defect
                // in the product: it is evidence this host cannot produce, and
                // unsupported is the outcome that says so. Either way a
                // mandatory requirement does not pass.
                let needsDevice = outcome.hasPrefix("requires_native_verification")
                return result(
                    needsDevice ? .unsupported : .failed,
                    needsDevice
                        ? "the accessibility report reports \(outcome), and APEX drove no assistive technology"
                        : "the accessibility report's outcome is \(outcome)",
                    provenance: .imported
                )
            }
            return result(
                .passed,
                "the accessibility report is satisfied\(external.accessibilityReportPath.map { " (\($0))" } ?? "")",
                provenance: .imported,
                limitations: ["Accessibility evidence is derived from an imported interaction trace. APEX drives no assistive technology."]
            )

        case .nativeIntegrationEvidence:
            guard let outcomes = external.capabilityOutcomes else {
                return result(.notExecuted, "no capability report was read, so no native integration is known to have been checked. Pass --capability-report with 'apex ecosystem validate --json' output")
            }
            if let refusal = refusedForEvidenceIntegrity() { return refusal }
            guard !requirement.values.isEmpty else {
                return result(.incomplete, "the requirement names no capability. List the capability ids in 'values'")
            }
            var unsatisfied: [String] = []
            var absent: [String] = []
            for capability in requirement.values {
                switch outcomes[capability] {
                case "satisfied", "prohibited_absent": continue
                case .some(let other): unsatisfied.append("\(capability) (\(other))")
                case nil: absent.append(capability)
                }
            }
            guard absent.isEmpty else {
                return result(
                    .incomplete,
                    "the capability report carries no outcome for \(absent.sorted().joined(separator: ", "))",
                    provenance: .imported
                )
            }
            guard unsatisfied.isEmpty else {
                return result(.failed, unsatisfied.sorted().joined(separator: ", "), provenance: .imported)
            }
            return result(
                .passed,
                "\(requirement.values.count) required capability declaration(s) are satisfied",
                provenance: .imported,
                limitations: ["A portable capability pass does not establish native integration readiness: a framework named in source is not a configured capability, and neither is a signed entitlement."]
            )

        case .artifactDigestVerified:
            guard let artifact = candidate.primaryArtifact else {
                return result(.incomplete, "the candidate names no artifact, so there is nothing to hash")
            }
            guard host.canComputeDigest || artifact.digest.state != .unavailable else {
                return result(
                    .unsupported,
                    "no SHA-256 backend on this host, so the artifact's bytes were not hashed",
                    limitations: [artifact.digest.detail ?? ArtifactHasher.unavailableReason]
                )
            }
            guard let expected = requirement.expectedValue?.lowercased() else {
                return result(.incomplete, "the requirement declares no expectedValue, so there is no digest to compare against")
            }
            switch artifact.digest.state {
            case .matched where artifact.digest.computed == expected:
                return result(
                    .passed,
                    "the artifact hashes to the expected \(expected)",
                    provenance: .localExecution,
                    limitations: ["A matching digest establishes content identity against the expected digest. It does not establish publisher authenticity."]
                )
            case .computed where artifact.digest.computed == expected:
                return result(
                    .passed,
                    "the artifact hashes to the expected \(expected)",
                    provenance: .localExecution,
                    limitations: ["A matching digest establishes content identity against the expected digest. It does not establish publisher authenticity."]
                )
            case .matched, .computed:
                return result(
                    .failed,
                    "the artifact hashes to \(artifact.digest.computed ?? "an unrecorded value"), not to the expected \(expected)",
                    provenance: .localExecution
                )
            case .mismatched:
                return result(
                    .failed,
                    "the artifact's digest does not match: \(artifact.digest.detail ?? "computed and declared differ")",
                    provenance: .localExecution
                )
            case .unavailable where host.canComputeDigest:
                // The host can hash. So the reason is the artifact: it is not
                // at the path the candidate names, or it could not be read.
                // That is a defect in the candidate, not a limit of the host.
                return result(
                    .failed,
                    "the artifact at '\(artifact.path)' was not hashed although this host can: \(artifact.digest.detail ?? "no reason recorded")"
                )
            case .unavailable:
                return result(
                    .unsupported,
                    "the artifact's digest could not be computed: \(artifact.digest.detail ?? "no reason recorded")"
                )
            case .absent, .declared:
                return result(
                    .incomplete,
                    "no digest was computed for the artifact, so the declared one establishes nothing about its bytes"
                )
            }

        case .applicationIdentifier:
            guard let expected = requirement.expectedValue else {
                return result(.incomplete, "the requirement declares no expectedValue")
            }
            guard let observed = candidate.primaryArtifact?.identity?.identifier else {
                return result(
                    .incomplete,
                    "no identifier was read from an artifact, so the candidate's declared '\(candidate.application.identifier)' was not confirmed against anything"
                )
            }
            guard observed == expected else {
                return result(
                    .failed,
                    "the artifact's identifier is '\(observed)', not the expected '\(expected)'",
                    provenance: .localExecution
                )
            }
            return result(.passed, "the artifact's identifier is '\(expected)'", provenance: .localExecution)

        case .applicationVersion:
            guard let expected = requirement.expectedValue else {
                return result(.incomplete, "the requirement declares no expectedValue")
            }
            guard let observed = candidate.primaryArtifact?.identity?.marketingVersion else {
                return result(.incomplete, "no marketing version was read from an artifact, so there is nothing to compare")
            }
            guard observed == expected else {
                return result(
                    .failed,
                    "the artifact's marketing version is '\(observed)', not the expected '\(expected)'",
                    provenance: .localExecution
                )
            }
            return result(.passed, "the artifact's marketing version is '\(expected)'", provenance: .localExecution)

        case .signatureVerified:
            guard let signature = candidate.signature else {
                return result(.incomplete, "the candidate carries no signature evidence")
            }
            if let refusal = refusedForProvenance(signature.provenance) { return refusal }
            switch signature.state {
            case .cryptographicallyVerified:
                return result(
                    .passed,
                    "a platform tool verified the signature\(signature.signingIdentity.map { ", identity \($0)" } ?? "")",
                    provenance: signature.provenance,
                    limitations: signature.limitations
                )
            case .unsigned:
                return result(.failed, "the artifact carries no signature structure", provenance: signature.provenance)
            case .present:
                return result(
                    .inconclusive,
                    "a signature structure is present and was not verified, so its validity is not established",
                    provenance: signature.provenance,
                    limitations: signature.limitations + [SignatureEvidence.presenceIsNotValidityLimitation]
                )
            case .verificationUnavailable:
                return result(
                    .unsupported,
                    "signature verification cannot run on this host (\(host.platformDescription))",
                    provenance: signature.provenance,
                    limitations: signature.limitations
                )
            }

        case .declaredPermissions:
            guard let signature = candidate.signature else {
                return result(.incomplete, "the candidate carries no signature or permission evidence")
            }
            guard signature.permissionSource != .notRead else {
                return result(
                    .incomplete,
                    "no permission list was read, so neither presence nor absence is established",
                    provenance: signature.provenance,
                    limitations: [PermissionSource.notRead.limitation]
                )
            }
            let observed = Set(signature.permissions)
            let required = Set(requirement.values)
            let missing = required.subtracting(observed).sorted()
            let extra = observed.subtracting(required).sorted()
            if !missing.isEmpty {
                return result(
                    .failed,
                    "the artifact declares none of \(missing.joined(separator: ", "))",
                    provenance: signature.provenance,
                    limitations: [signature.permissionSource.limitation]
                )
            }
            if !extra.isEmpty {
                return result(
                    .failed,
                    "the artifact declares \(extra.count) permission(s) the policy does not list: \(extra.joined(separator: ", "))",
                    provenance: signature.provenance,
                    limitations: [signature.permissionSource.limitation]
                )
            }
            return result(
                .passed,
                "the artifact declares exactly the \(required.count) listed permission(s)",
                provenance: signature.provenance,
                limitations: [signature.permissionSource.limitation]
            )

        case .runtimeComposition:
            guard let evidence = candidate.runtimeComposition else {
                return result(.incomplete, "the candidate carries no runtime composition evidence")
            }
            guard let expected = requirement.expectedValue,
                  let expectedComposition = try? RuntimeComposition.parse(expected) else {
                return result(.incomplete, "the requirement declares no valid expectedValue composition")
            }
            guard evidence.declared == expectedComposition else {
                return result(
                    .failed,
                    "the candidate declares '\(evidence.declared.rawValue)' and the policy requires '\(expectedComposition.rawValue)'",
                    provenance: .declared
                )
            }
            switch evidence.verdict {
            case .consistent where evidence.unexpectedFrameworks.isEmpty:
                return result(
                    .passed,
                    "the artifact's \(evidence.signals.count) runtime signal(s) are consistent with '\(expectedComposition.rawValue)'",
                    provenance: .localExecution,
                    limitations: evidence.limitations
                )
            case .consistent:
                return result(
                    .failed,
                    "\(evidence.unexpectedFrameworks.count) embedded framework(s) are neither approved nor part of '\(expectedComposition.rawValue)': \(evidence.unexpectedFrameworks.joined(separator: ", "))",
                    provenance: .localExecution,
                    limitations: evidence.limitations
                )
            case .inconsistent:
                return result(
                    .failed,
                    "the artifact carries \(evidence.signals.map(\.name).joined(separator: ", ")), which '\(expectedComposition.rawValue)' does not allow for",
                    provenance: .localExecution,
                    limitations: evidence.limitations
                )
            case .inconclusive:
                return result(
                    .inconclusive,
                    "nothing contradicted '\(expectedComposition.rawValue)' and nothing confirmed it",
                    provenance: .localExecution,
                    limitations: evidence.limitations
                )
            case .notDeclared:
                return result(.incomplete, "no composition is declared in the candidate", provenance: .declared)
            }

        case .artifactCorrespondence:
            guard let artifact = candidate.primaryArtifact else {
                return result(.incomplete, "the candidate names no artifact")
            }
            guard let build = candidate.build else {
                return result(.incomplete, "the candidate carries no build evidence, so the artifact cannot be tied to a build")
            }
            guard let produced = build.producedArtifactDigest else {
                return result(
                    .incomplete,
                    "the build evidence names no artifact digest, so what was built and what was inspected cannot be compared",
                    provenance: build.provenance
                )
            }
            guard let inspected = artifact.digest.computed else {
                return result(
                    .incomplete,
                    "no digest was computed for the inspected artifact, so it cannot be compared with the build's"
                )
            }
            guard produced == inspected else {
                return result(
                    .failed,
                    "the build produced \(produced) and the inspected artifact is \(inspected): these are different files",
                    provenance: build.provenance
                )
            }
            return result(
                .passed,
                "the inspected artifact is the one the build produced (\(inspected))",
                provenance: build.provenance
            )

        case .sourceCorrespondence:
            guard let revision = candidate.source.revision, !revision.isEmpty else {
                return result(.incomplete, "the candidate records no source revision")
            }
            if candidate.source.dirty == true {
                return result(
                    .failed,
                    "the working tree was dirty when this evidence was recorded, so the artifact cannot be attributed to \(revision)",
                    provenance: candidate.source.provenance
                )
            }
            if candidate.source.dirty == nil {
                return result(
                    .incomplete,
                    "nobody recorded whether the working tree was clean, so the artifact cannot be attributed to \(revision)",
                    provenance: candidate.source.provenance
                )
            }
            let mismatched = candidate.tests.compactMap(\.sourceRevision).filter { $0 != revision }
            guard mismatched.isEmpty else {
                return result(
                    .failed,
                    "\(mismatched.count) test record(s) ran against \(Set(mismatched).sorted().joined(separator: ", ")), not \(revision)",
                    provenance: candidate.source.provenance
                )
            }
            let untagged = candidate.tests.filter { $0.sourceRevision == nil }
            guard untagged.isEmpty else {
                return result(
                    .inconclusive,
                    "\(untagged.count) test record(s) name no revision, so they cannot be tied to \(revision)",
                    provenance: candidate.source.provenance
                )
            }
            return result(
                .passed,
                "every record names revision \(revision) and the tree was clean",
                provenance: candidate.source.provenance
            )

        case .waiversReviewed:
            let expired = waivers.filter { $0.expiresAt <= now }
            guard expired.isEmpty else {
                return result(
                    .failed,
                    "\(expired.count) waiver(s) expired: \(expired.map(\.requirement).sorted().joined(separator: ", "))",
                    provenance: .declared
                )
            }
            let unsigned = waivers.filter { $0.approvedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard unsigned.isEmpty else {
                return result(.failed, "\(unsigned.count) waiver(s) name no approver", provenance: .declared)
            }
            return result(
                .passed,
                waivers.isEmpty
                    ? "no waiver is in force"
                    : "\(waivers.count) waiver(s) are unexpired and signed",
                provenance: .declared
            )
        }
    }
}
