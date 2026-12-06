import ApexCore
import ApexDiscovery
import ApexSentinel
import Foundation

/// Shared loading and detection for the three rules in this module.
///
/// The detection lexes every source file in scope, so the two capability rules
/// share one through the audit's analysis cache rather than doing it twice.
enum EcosystemRuleSupport {
    static let policyLimitation =
        "Evaluated against \(CapabilityPolicy.defaultRelativePath), which the owner wrote. A capability nobody declared is never judged, and a declaration is a statement of intent rather than of fact."

    /// The capability policy a rule evaluates, or nil when the project declares
    /// none.
    static func policy(_ context: RuleContext) -> CapabilityPolicy? {
        guard case .success(let text) = context.files.text(at: CapabilityPolicy.defaultRelativePath),
              let data = text.data(using: .utf8) else { return nil }
        return try? CapabilityPolicy.decode(from: data)
    }

    static func detection(_ context: RuleContext) -> CapabilityDetection {
        let key = "ecosystem.detection:\(context.component?.id ?? "<project>")"
        return context.analysis.value(for: key) {
            CapabilityDetector.detect(
                scope: CapabilityScope.make(inventory: context.inventory, component: context.component),
                files: context.files
            )
        }
    }

    /// Both capability rules claim a component only when the project declares a
    /// policy: with none, there is nothing to judge and the rule reports that
    /// rather than passing.
    static func policyDeclared(_ inventory: ProjectInventory, root: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: root.appendingPathComponent(CapabilityPolicy.defaultRelativePath).path
        )
    }
}

/// A capability the product requires, with no evidence of it in the repository.
public struct RequiredCapabilityRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "ecosystem.required-capability-missing",
        version: 1,
        title: "Every required native capability has evidence",
        description: """
            Reads .apex/capabilities.json, detects each declared capability's \
            signals in the component's sources and configuration documents, and \
            reports every required capability with no evidence, with weaker \
            evidence than the declaration demands, or that this build has no \
            descriptor for.
            """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .derived,
        requiredEvidence: "\(CapabilityPolicy.defaultRelativePath), plus the sources and configuration documents discovery recorded",
        limitations: [
            EcosystemRuleSupport.policyLimitation,
            CapabilityDetector.detectionLimitation,
            "A satisfied requirement means a signal was found in a file. It is not evidence that the capability is in the built product, available on a device, or authorized by a user.",
            "An unknown capability id is reported as unknown and fails the gate. It is never reported as absent, because APEX looked for nothing.",
        ],
        remediation: """
            Either add the integration the declaration requires, or change the declaration: \
            a capability the product does not actually need should be optional or absent from \
            the policy rather than required and unmet.
            """,
        requiresConfiguration: true,
        references: []
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        // The capability policy is one document about one product and carries
        // no component key, so this is evaluated once for the whole project.
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        guard let policy = EcosystemRuleSupport.policy(context) else {
            return RuleResult(
                outcome: .skipped,
                summary: "Not enabled: the project declares no \(CapabilityPolicy.defaultRelativePath), so no capability requirement exists to evaluate."
            )
        }
        let relevant = policy.declarations.filter { $0.requirement == .required }
        guard !relevant.isEmpty else {
            return .notApplicable(
                "\(CapabilityPolicy.defaultRelativePath) declares no required capability."
            )
        }

        let detection = EcosystemRuleSupport.detection(context)
        let evaluations = CapabilityPolicyEvaluator
            .evaluate(policy: policy, detection: detection)
            .filter { $0.requirement == .required }

        var findings: [Finding] = []
        for evaluation in evaluations where evaluation.outcome.failsGate {
            findings.append(
                finding(
                    context: context,
                    path: CapabilityPolicy.defaultRelativePath,
                    token: "required:\(evaluation.capabilityID):\(evaluation.outcome.rawValue)",
                    message: "'\(evaluation.capabilityID)' is required: \(evaluation.summary).",
                    locator: "declarations[\(evaluation.capabilityID)]",
                    evidence: evaluation.rationale.map { "declared rationale: \($0)" },
                    severity: evaluation.outcome.isIndeterminate ? .medium : nil,
                    category: evaluation.outcome.isIndeterminate ? .configurationObservation : nil,
                    extraLimitations: evaluation.limitations
                )
            )
        }

        var limitations = detection.unreadable.map { "\($0.path) \($0.reason)" }
        if detection.isIncomplete {
            limitations.append(
                "A required capability reported inconclusive was not found in a scope APEX could not read in full."
            )
        }
        let inspected = [CapabilityPolicy.defaultRelativePath] + detection.inspectedPaths

        guard findings.isEmpty else {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) of \(relevant.count) required capability(ies) have no acceptable evidence in scope.",
                limitations: limitations,
                inspectedPaths: inspected
            )
        }
        if detection.isIncomplete {
            return RuleResult(
                outcome: .inconclusive,
                summary: "All \(relevant.count) required capability(ies) have evidence, but \(detection.unreadable.count) document(s) in scope could not be read.",
                limitations: limitations,
                inspectedPaths: inspected
            )
        }
        return .passed(
            "\(relevant.count) required capability(ies) each have evidence in the component's sources or configuration.",
            inspected: inspected
        )
    }
}

/// A capability the product forbids, with evidence of it in the repository.
public struct ProhibitedCapabilityRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "ecosystem.prohibited-capability-present",
        version: 1,
        title: "No prohibited native capability is declared",
        description: """
            Reads .apex/capabilities.json and reports every capability the owner \
            prohibits for which a signal was nevertheless found in the \
            component's sources or configuration documents.
            """,
        category: .privacy,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .derived,
        requiredEvidence: "\(CapabilityPolicy.defaultRelativePath), plus the sources and configuration documents discovery recorded",
        limitations: [
            EcosystemRuleSupport.policyLimitation,
            CapabilityDetector.detectionLimitation,
            "A prohibition is usually written for a privacy or a data-residency reason, which is why this rule is in the privacy category. APEX does not know the reason and reports the owner's rationale verbatim.",
            "An import inside a file that is never compiled into the shipped product still produces a finding here. APEX evaluates no build, so it cannot tell.",
            "Absence of a finding is not proof the capability is unused: a transitive dependency can reach a framework this component never names.",
        ],
        remediation: """
            Remove the integration, or change the declaration if the prohibition no longer \
            reflects a decision anybody is holding to.
            """,
        requiresConfiguration: true,
        references: []
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        // The capability policy is one document about one product and carries
        // no component key, so this is evaluated once for the whole project.
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        guard let policy = EcosystemRuleSupport.policy(context) else {
            return RuleResult(
                outcome: .skipped,
                summary: "Not enabled: the project declares no \(CapabilityPolicy.defaultRelativePath), so no capability is prohibited."
            )
        }
        let prohibited = policy.prohibitedCapabilities
        guard !prohibited.isEmpty else {
            return .notApplicable("\(CapabilityPolicy.defaultRelativePath) prohibits no capability.")
        }

        let detection = EcosystemRuleSupport.detection(context)
        let evaluations = CapabilityPolicyEvaluator
            .evaluate(policy: policy, detection: detection)
            .filter { $0.requirement == .prohibited }

        var findings: [Finding] = []
        for evaluation in evaluations where evaluation.outcome == .prohibitedPresent {
            for observation in detection.observations(for: evaluation.capabilityID) {
                findings.append(
                    finding(
                        context: context,
                        path: observation.path,
                        token: "prohibited:\(evaluation.capabilityID):\(observation.signal.kind.rawValue):\(observation.signal.value)",
                        message: "'\(evaluation.capabilityID)' is prohibited by \(CapabilityPolicy.defaultRelativePath), and this file \(observation.detail).",
                        line: observation.line,
                        locator: observation.signal.kind.title,
                        evidence: evaluation.rationale.map { "declared rationale: \($0)" },
                        extraLimitations: observation.limitations
                    )
                )
            }
        }

        let limitations = detection.unreadable.map { "\($0.path) \($0.reason)" }
        let inspected = [CapabilityPolicy.defaultRelativePath] + detection.inspectedPaths

        guard findings.isEmpty else {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) observation(s) of \(evaluations.filter { $0.outcome == .prohibitedPresent }.count) prohibited capability(ies).",
                limitations: limitations,
                inspectedPaths: inspected
            )
        }
        if detection.isIncomplete {
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the \(prohibited.count) prohibited capability(ies) appears in the readable part of the scope, but \(detection.unreadable.count) document(s) could not be read.",
                limitations: limitations,
                inspectedPaths: inspected
            )
        }
        return .passed(
            "None of the \(prohibited.count) prohibited capability(ies) appears in the component's sources or configuration.",
            inspected: inspected
        )
    }
}

/// A declared on-device model whose metadata is wrong on its own terms.
public struct ModelMetadataRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "intelligence.model-metadata-invalid",
        version: 1,
        title: "Declared model metadata describes the artifact it names",
        description: """
            Reads .apex/intelligence.json and reports a declared model whose \
            metadata is wrong on its own terms: a byte count that does not match \
            the file, a malformed digest, an extension belonging to another \
            format, a workload requiring a metric that does not exist, or a \
            measurement record that is not there.
            """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: IntelligenceSuite.defaultRelativePath,
        limitations: [
            IntelligenceValidator.contentsUnverifiedLimitation,
            IntelligenceValidator.digestLimitation,
            IntelligenceValidator.executionLimitation,
            IntelligenceValidator.qualityLimitation,
            "A model with valid metadata is a model whose document is internally consistent. Nothing here establishes that it loads, that it runs, or that its outputs are any good.",
        ],
        remediation: """
            Correct the declaration to match the artifact, or regenerate the artifact. \
            Where APEX could not check something — an absent artifact, a compiled model \
            directory — the report says so rather than passing it.
            """,
        requiresConfiguration: true,
        references: []
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        guard case .success(let text) = context.files.text(at: IntelligenceSuite.defaultRelativePath),
              let data = text.data(using: .utf8) else {
            return RuleResult(
                outcome: .skipped,
                summary: "Not enabled: the project declares no \(IntelligenceSuite.defaultRelativePath), so no model is declared."
            )
        }
        let suite: IntelligenceSuite
        do {
            suite = try IntelligenceSuite.decode(from: data)
        } catch {
            return RuleResult(
                outcome: .inconclusive,
                summary: "\(IntelligenceSuite.defaultRelativePath) could not be read, so no model was validated.",
                limitations: [String(describing: error)],
                inspectedPaths: [IntelligenceSuite.defaultRelativePath]
            )
        }
        guard !suite.models.isEmpty else {
            return .notApplicable("\(IntelligenceSuite.defaultRelativePath) declares no model.")
        }

        let validation = IntelligenceValidator.validate(
            suite: suite,
            projectName: context.inventory.projectName,
            files: context.files
        )

        var findings: [Finding] = []
        for model in validation.models {
            for problem in model.problems where !problem.code.isIncompleteness {
                findings.append(
                    finding(
                        context: context,
                        path: problem.path ?? IntelligenceSuite.defaultRelativePath,
                        token: "model:\(problem.modelID):\(problem.code.rawValue)",
                        message: "model '\(problem.modelID)': \(problem.message)",
                        locator: "models[\(problem.modelID)]",
                        severity: problem.severity,
                        extraLimitations: model.limitations
                    )
                )
            }
        }

        let incomplete = validation.incompletenessCount
        var limitations = validation.limitations
        if incomplete > 0 {
            limitations.append(
                "\(incomplete) declared detail(s) could not be checked: an absent artifact, a compiled model directory, or a schema the document does not state. Those are reported as incompleteness rather than as defects."
            )
        }

        guard findings.isEmpty else {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) metadata defect(s) across \(suite.models.count) declared model(s).",
                limitations: limitations,
                inspectedPaths: [IntelligenceSuite.defaultRelativePath]
            )
        }
        return .passed(
            "\(suite.models.count) declared model(s) have internally consistent metadata; \(incomplete) detail(s) could not be checked.",
            inspected: [IntelligenceSuite.defaultRelativePath]
        )
    }
}

/// The ecosystem and intelligence Sentinel rules, composed by the CLI.
public enum EcosystemSentinelRules {
    public static let all: [any SentinelRule] = [
        RequiredCapabilityRule(),
        ProhibitedCapabilityRule(),
        ModelMetadataRule(),
    ]
}
