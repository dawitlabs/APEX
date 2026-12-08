import ApexCore
import ApexDiscovery
import Foundation

// MARK: - policy.expired-suppression

/// A suppression that has outlived its expiry, or one broad enough to hide a
/// rule entirely.
///
/// This rule is why a suppression may carry an expiry at all. Without it an
/// expiry is a comment: something written down, never checked, and true only on
/// the day it was added.
public struct ExpiredSuppressionRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "policy.expired-suppression",
        version: 1,
        title: "Suppressions are current and scoped",
        description: """
            Reads sentinel.suppressions and reports an entry whose expiresOn has \
            passed, and an entry with no path, component or fingerprint, which \
            would accept every finding of its rule anywhere. An expired \
            suppression stops hiding its findings as well as being reported \
            here, so the findings it covered reappear in the same run.
            """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .medium,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .declared,
        requiredEvidence: ".apex/config.json, sentinel.suppressions",
        limitations: [
            "Whether the reason given for a suppression is true is not knowable from the file. This rule reports expiry and scope, never justification.",
            "A suppression with no expiry is not reported by this rule. Requiring one is a policy APEX does not impose.",
        ],
        remediation: """
            Fix the underlying finding and delete the suppression, or renew it with a new expiry, \
            a reason and an issue reference.
            """
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool { true }

    public func evaluate(context: RuleContext) -> RuleResult {
        let suppressions = context.policy.suppressions ?? []
        guard !suppressions.isEmpty else {
            return .notApplicable("No suppressions are declared.")
        }

        let configPath = ApexConfiguration.defaultRelativePath
        var findings: [Finding] = []
        let today = Suppression.dateFormatter.string(from: context.now)

        for (index, suppression) in suppressions.enumerated() {
            let scope = suppression.fingerprint ?? suppression.path ?? suppression.componentID ?? "the whole project"

            do {
                if let expiry = try suppression.expiryDate(), expiry < context.now {
                    findings.append(
                        finding(
                            context: context,
                            path: configPath,
                            token: "expired:\(suppression.ruleID):\(scope):\(suppression.expiresOn ?? "")",
                            message: "A suppression for '\(suppression.ruleID)' expired on \(suppression.expiresOn ?? "an unknown date") and today is \(today). Its findings are reported again.",
                            locator: "sentinel.suppressions[\(index)]",
                            evidence: "rule=\(suppression.ruleID) scope=\(scope) expiresOn=\(suppression.expiresOn ?? "")",
                            severity: .medium
                        )
                    )
                }
            } catch {
                findings.append(
                    finding(
                        context: context,
                        path: configPath,
                        token: "unparseable-expiry:\(suppression.ruleID):\(suppression.expiresOn ?? "")",
                        message: "A suppression for '\(suppression.ruleID)' has an expiresOn of '\(suppression.expiresOn ?? "")', which is not a yyyy-MM-dd date. It is treated as expired rather than as having no expiry.",
                        locator: "sentinel.suppressions[\(index)]",
                        severity: .high,
                        category: .confirmedDefect
                    )
                )
            }

            if suppression.isBroad {
                findings.append(
                    finding(
                        context: context,
                        path: configPath,
                        token: "broad:\(suppression.ruleID)",
                        message: "A suppression for '\(suppression.ruleID)' names no path, component or fingerprint, so it accepts every finding of that rule anywhere in the project.",
                        locator: "sentinel.suppressions[\(index)]",
                        evidence: "rule=\(suppression.ruleID) scope=\(scope)",
                        severity: .high,
                        category: .policyViolation
                    )
                )
            }
        }

        if findings.isEmpty {
            return .passed("\(suppressions.count) suppression\(suppressions.count == 1 ? "" : "s") are current and scoped.", inspected: [configPath])
        }
        return RuleResult(
            outcome: .findings,
            findings: findings,
            summary: "\(findings.count) problem\(findings.count == 1 ? "" : "s") in \(suppressions.count) declared suppression\(suppressions.count == 1 ? "" : "s").",
            inspectedPaths: [configPath]
        )
    }
}

// MARK: - policy.missing-verification

/// Verification checks the owner requires, which have no passing evidence.
///
/// This is the rule that stops an audit from standing in for verification. A
/// green Sentinel run says nothing about whether the project compiles, and a
/// policy can say that both must hold.
public struct MissingVerificationRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "policy.missing-verification",
        version: 2,
        title: "Required verification checks have passing evidence",
        description: """
            Compares sentinel.requiredVerificationChecks against the most recent \
            apex verify evidence and reports a required check that is absent, or \
            present with an outcome other than passed. A check recorded as \
            skipped, unsupported or not_executed counts as absent evidence, \
            because none of them established anything.
            """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .declared,
        requiredEvidence: "The latest run record under reporting.evidenceDirectory",
        limitations: [
            "Currency is a revision comparison, not an age: a run recording the revision the tree is checked out at can establish a pass, and one recording any other revision is reported inconclusive rather than passing. A recorded failure is still reported whatever the revision, because over-reporting is the safe direction.",
            "APEX cannot know which source changes mattered, so it does not try to decide that a stale run is still good enough. Re-running verification is the only thing that establishes a pass for this tree.",
            "This rule reads the recorded outcome. It does not re-run the check and cannot detect evidence that was edited by hand.",
            "A required check that no installed adapter provides is reported as missing evidence, which is correct but does not distinguish a typo in the policy from an unsupported check.",
        ],
        remediation: "Run 'apex verify --checks <id>' with the authorization that check needs, or remove it from sentinel.requiredVerificationChecks.",
        requiresConfiguration: true
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool { true }

    public func evaluate(context: RuleContext) -> RuleResult {
        let required = context.policy.requiredVerificationChecks ?? []
        guard !required.isEmpty else {
            return RuleResult(
                outcome: .skipped,
                summary: "Not enabled: list check ids in sentinel.requiredVerificationChecks.",
                limitations: ["APEX does not decide which verification checks a project must pass."]
            )
        }
        let resolution = context.verification
        guard let evidence = resolution.bundle else {
            let count = "\(required.count) verification check\(required.count == 1 ? "" : "s")"
            switch resolution.availability {
            case .absent:
                return RuleResult(
                    outcome: .notExecuted,
                    summary: "\(count) are required but no run is stored. Run 'apex verify' first.",
                    limitations: [
                        "No run record was found, so this rule established nothing about the required checks. It is not a pass.",
                    ]
                )
            case .unreadable, .foreignProject:
                return RuleResult(
                    outcome: .inconclusive,
                    summary: "\(count) are required and the stored evidence cannot be used: \(resolution.reason ?? "no reason recorded").",
                    limitations: [
                        "Evidence is present and unusable, which is not the same as absent: this rule established nothing either way, and a run that cannot be read must not read as a pass.",
                    ]
                )
            case .available:
                return RuleResult(
                    outcome: .infrastructureError,
                    summary: "Evidence was resolved as available but no run was supplied, which is a defect in APEX itself.",
                    limitations: ["Report this: the resolution and the bundle disagree."]
                )
            }
        }

        let configPath = ApexConfiguration.defaultRelativePath
        var findings: [Finding] = []
        for checkID in required.sorted() {
            let matching = evidence.checks.filter { $0.checkID == checkID }
            if matching.isEmpty {
                findings.append(
                    finding(
                        context: context,
                        path: configPath,
                        token: "absent:\(checkID)",
                        message: "Required check '\(checkID)' does not appear in the latest evidence (run \(evidence.runID)).",
                        locator: "sentinel.requiredVerificationChecks",
                        evidence: "run \(evidence.runID) recorded \(evidence.checks.count) checks"
                    )
                )
                continue
            }
            let failing = matching.filter { !$0.outcome.isPassing }
            guard !failing.isEmpty else { continue }
            for check in failing.sorted(by: { ($0.componentID ?? "") < ($1.componentID ?? "") }) {
                findings.append(
                    finding(
                        context: context,
                        path: configPath,
                        token: "not-passing:\(checkID):\(check.componentID ?? "-")",
                        message: "Required check '\(checkID)' is recorded as '\(check.outcome.rawValue)' for \(check.componentID ?? "the project root"), which establishes nothing.",
                        locator: "sentinel.requiredVerificationChecks",
                        evidence: "outcome=\(check.outcome.rawValue) summary=\(check.summary)",
                        severity: check.outcome.isAdverse ? .high : .medium
                    )
                )
            }
        }

        let age = Int(context.now.timeIntervalSince(evidence.generatedAt) / 3600)
        let ageNote = "The evidence read was run \(evidence.runID), recorded \(age) hour\(age == 1 ? "" : "s") before this audit."
        let currencyNote = "That run is \(resolution.freshness.explanation)."

        // Evidence that is not current can condemn but cannot absolve. A
        // recorded failure is still reported, because the safe direction of
        // error is to over-report; a recorded pass is not accepted, because
        // the run describes a revision this tree is not checked out at and
        // calling that a pass is the defect the freshness model exists to
        // prevent.
        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) required verification check\(findings.count == 1 ? "" : "s") lack passing evidence.",
                limitations: [ageNote, currencyNote],
                inspectedPaths: [configPath]
            )
        }
        guard resolution.freshness == .current else {
            return RuleResult(
                outcome: .inconclusive,
                summary: "All \(required.count) required verification check\(required.count == 1 ? "" : "s") have passing evidence, recorded against a revision this tree is not checked out at.",
                limitations: [
                    ageNote,
                    currencyNote,
                    "A passing run is accepted as a pass only when it records the revision the tree is checked out at. Re-run 'apex verify' to establish it for this tree.",
                ],
                inspectedPaths: [configPath]
            )
        }
        return RuleResult(
            outcome: .passed,
            summary: "All \(required.count) required verification check\(required.count == 1 ? "" : "s") have passing evidence.",
            limitations: [ageNote, currencyNote],
            inspectedPaths: [configPath]
        )
    }
}
