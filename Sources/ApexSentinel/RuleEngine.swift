import ApexCore
import ApexDiscovery
import Foundation

/// Which rules an invocation asked for.
public struct RuleSelection: Sendable {
    public var ruleIDs: [String]?
    public var categories: [RuleCategory]?
    public var ecosystems: [Ecosystem]?
    public var componentIDs: [String]?

    public init(
        ruleIDs: [String]? = nil,
        categories: [RuleCategory]? = nil,
        ecosystems: [Ecosystem]? = nil,
        componentIDs: [String]? = nil
    ) {
        self.ruleIDs = ruleIDs
        self.categories = categories
        self.ecosystems = ecosystems
        self.componentIDs = componentIDs
    }

    public static let all = RuleSelection()
}

/// Evaluates rules over a project inventory.
///
/// Sequential and ordered: rules run in rule-id order, components in
/// component-id order, so two runs over an unchanged project produce an
/// identical report. Nothing here starts a process, and `RuleContext` gives a
/// rule nothing it could start one with
/// ([ADR 0012](../../Documentation/decisions/0012-sentinel-rule-engine.md)).
public struct RuleEngine: Sendable {
    public let rules: [any SentinelRule]

    public init(rules: [any SentinelRule]) {
        // One deterministic order, decided here rather than at every call site.
        self.rules = rules.sorted { type(of: $0).descriptor.id < type(of: $1).descriptor.id }
    }

    public var descriptors: [RuleDescriptor] {
        rules.map { type(of: $0).descriptor }
    }

    public func rule(id: String) -> (any SentinelRule)? {
        rules.first { type(of: $0).descriptor.id == id }
    }

    public var ruleVersions: [String: Int] {
        Dictionary(descriptors.map { ($0.id, $0.version) }, uniquingKeysWith: { first, _ in first })
    }

    /// Runs the selected rules and assembles a report.
    ///
    /// - Parameter baseline: applied to classify findings as new or accepted.
    ///   Never written to; `apex baseline create` is the only writer.
    public func audit(
        inventory: ProjectInventory,
        root: URL,
        policy: SentinelPolicy,
        selection: RuleSelection = .all,
        redactor: Redactor,
        verificationEvidence: EvidenceBundle? = nil,
        baseline: SentinelBaseline?,
        baselineExists: Bool,
        runID: String,
        now: Date = Date(),
        limits: FileReadLimits = FileReadLimits()
    ) -> AuditReport {
        let started = Date()
        let reader = ProjectFileReader(root: root, limits: limits)
        // One cache per audit: the rules of a single audit read one unchanging
        // tree, so analysis more than one of them needs is computed once.
        let analysis = RuleAnalysisCache()
        let filtered = Self.filterPaths(inventory: inventory, policy: policy)

        var evaluations: [RuleEvaluation] = []
        var findings: [Finding] = []
        var auditLimitations: [String] = []

        let components = filtered.components
            .filter { component in selection.componentIDs?.contains(component.id) ?? true }
            .sorted { $0.id < $1.id }

        for rule in rules {
            let descriptor = type(of: rule).descriptor

            if let reason = Self.exclusionReason(descriptor, policy: policy, selection: selection) {
                evaluations.append(
                    Self.evaluation(descriptor, componentID: nil, ecosystem: nil, result:
                        RuleResult(outcome: .skipped, summary: reason, limitations: descriptor.limitations))
                )
                continue
            }

            switch descriptor.scope {
            case .project:
                guard rule.claims(nil, inventory: filtered) else {
                    evaluations.append(
                        Self.evaluation(descriptor, componentID: nil, ecosystem: nil, result:
                            .notApplicable("Nothing in the project is in scope for this rule."))
                    )
                    continue
                }
                let context = RuleContext(
                    inventory: filtered,
                    component: nil,
                    files: reader,
                    policy: policy,
                    redactor: redactor,
                    unreadablePaths: filtered.unreadablePaths,
                    verificationEvidence: verificationEvidence,
                    now: now,
                    analysis: analysis
                )
                let result = rule.evaluate(context: context)
                evaluations.append(Self.evaluation(descriptor, componentID: nil, ecosystem: nil, result: result))
                findings.append(contentsOf: result.findings)

            case .component:
                let claimed = components.filter { component in
                    descriptor.applies(to: component.ecosystem) && rule.claims(component, inventory: filtered)
                }
                guard !claimed.isEmpty else {
                    evaluations.append(
                        Self.evaluation(descriptor, componentID: nil, ecosystem: nil, result:
                            .notApplicable(components.isEmpty
                                ? "No components are in scope."
                                : "None of the \(components.count) components in scope are verifiable by this rule."))
                    )
                    continue
                }
                for component in claimed {
                    let context = RuleContext(
                        inventory: filtered,
                        component: component,
                        files: reader,
                        policy: policy,
                        redactor: redactor,
                        unreadablePaths: filtered.unreadablePaths,
                        verificationEvidence: verificationEvidence,
                        now: now,
                        analysis: analysis
                    )
                    let result = rule.evaluate(context: context)
                    evaluations.append(
                        Self.evaluation(descriptor, componentID: component.id, ecosystem: component.ecosystem?.rawValue, result: result)
                    )
                    findings.append(contentsOf: result.findings)
                }
            }
        }

        if reader.exhaustedBudget {
            auditLimitations.append(
                "The audit's total read budget of \(limits.maximumTotalBytes) bytes was exhausted, so files later in the order were not read and no absence of findings in them is established."
            )
        }
        if filtered.truncated {
            auditLimitations.append(
                "Discovery stopped at discovery.maximumFileCount, so the inventory this audit ran over is incomplete."
            )
        }
        if !filtered.unreadablePaths.isEmpty {
            auditLimitations.append(
                "\(filtered.unreadablePaths.count) path\(filtered.unreadablePaths.count == 1 ? "" : "s") could not be read during discovery and were not analysed."
            )
        }
        if !filtered.symlinksNotFollowed.isEmpty {
            auditLimitations.append(
                "\(filtered.symlinksNotFollowed.count) symlink\(filtered.symlinksNotFollowed.count == 1 ? "" : "s") were not followed, so anything only reachable through them was not analysed."
            )
        }

        // Suppressions first, then the baseline: a finding may be both, and the
        // explicit suppression is the one with a stated reason.
        let suppressed = Self.applySuppressions(to: findings, policy: policy, now: now)
        let completed = Set(evaluations.filter { !$0.outcome.isIncomplete }.map(\.ruleID))

        var newFingerprints: [String] = []
        var resolved: [BaselineEntry] = []
        var unverified: [BaselineEntry] = []
        var incompatibilities: [String] = []
        var finalFindings = suppressed

        if let baseline {
            let comparison = BaselineComparator.compare(
                findings: suppressed.filter { !$0.isSuppressed },
                baseline: baseline,
                projectName: inventory.projectName,
                policyID: policy.identity,
                rulesThatCompleted: completed,
                currentRuleVersions: ruleVersions
            )
            newFingerprints = comparison.new.map(\.fingerprint)
            resolved = comparison.resolved
            unverified = comparison.unverified
            incompatibilities = comparison.incompatibilities.map(\.description)

            // Mark the accepted ones in the full list, keeping suppressed
            // findings as they were.
            let acceptedKeys = Set(comparison.accepted.map { $0.ruleID + "\u{0}" + $0.fingerprint })
            finalFindings = suppressed.map { finding in
                guard !finding.isSuppressed,
                      acceptedKeys.contains(finding.ruleID + "\u{0}" + finding.fingerprint)
                else { return finding }
                var copy = finding
                copy.suppression = SuppressionStatus(
                    kind: .baselined,
                    reason: "accepted in the baseline taken on \(Suppression.dateFormatter.string(from: baseline.createdAt))"
                )
                return copy
            }
        } else {
            newFingerprints = suppressed.filter { !$0.isSuppressed }.map(\.fingerprint)
        }

        let ordered = Finding.ordered(finalFindings)
        let resources = AuditResourceUsage(
            durationSeconds: Date().timeIntervalSince(started),
            filesRead: reader.filesRead,
            bytesRead: reader.bytesRead,
            ruleEvaluations: evaluations.count,
            sourceFilesInScope: filtered.totalSourceFileCount,
            readBudgetExhausted: reader.exhaustedBudget
        )

        let gate = Self.gateFailures(
            evaluations: evaluations,
            newFingerprints: Set(newFingerprints),
            findings: ordered,
            policy: policy,
            baselineExists: baselineExists,
            incompatibilities: incompatibilities
        )

        return AuditReport(
            runID: runID,
            generatedAt: now,
            projectName: inventory.projectName,
            projectRoot: redactor.portablePath(inventory.projectRoot),
            policyID: policy.identity,
            sourceRevision: inventory.git?.headRevision,
            evaluations: evaluations.sorted {
                if $0.ruleID != $1.ruleID { return $0.ruleID < $1.ruleID }
                return ($0.componentID ?? "") < ($1.componentID ?? "")
            },
            findings: ordered,
            newFindingFingerprints: newFingerprints.sorted(),
            resolvedBaselineEntries: resolved,
            unverifiedBaselineEntries: unverified,
            baselineIncompatibilities: incompatibilities,
            resources: resources,
            limitations: auditLimitations,
            gateFailures: gate.map(\.description)
        )
    }

    // MARK: Selection

    /// Why a rule will not be evaluated, or nil when it will be.
    ///
    /// A rule excluded by policy and a rule excluded by the invocation are both
    /// `skipped`, with the reason named, so a report never shows a disabled
    /// rule as having found nothing.
    static func exclusionReason(
        _ descriptor: RuleDescriptor,
        policy: SentinelPolicy,
        selection: RuleSelection
    ) -> String? {
        if let disabled = policy.disabledRules, disabled.contains(descriptor.id) {
            return "Disabled in sentinel.disabledRules. A disabled rule finds nothing; that is not the same as finding nothing."
        }
        if let enabled = policy.enabledRules, !enabled.contains(descriptor.id) {
            return "Not listed in sentinel.enabledRules, which names \(enabled.count) rule\(enabled.count == 1 ? "" : "s")."
        }
        if let requested = selection.ruleIDs, !requested.contains(descriptor.id) {
            return "Not selected by --rule."
        }
        if let categories = selection.categories, !categories.contains(descriptor.category) {
            return "Not in the selected categor\(selection.categories!.count == 1 ? "y" : "ies")."
        }
        if let ecosystems = selection.ecosystems, !descriptor.ecosystems.isEmpty,
           descriptor.ecosystems.allSatisfy({ !ecosystems.contains($0) }) {
            return "Not in the selected ecosystem\(ecosystems.count == 1 ? "" : "s")."
        }
        return nil
    }

    /// Applies `includePaths` and `excludePaths` to the inventory once, so
    /// every rule sees the same scope and none has to re-filter.
    static func filterPaths(inventory: ProjectInventory, policy: SentinelPolicy) -> ProjectInventory {
        let includes = policy.includePaths ?? []
        let excludes = policy.excludePaths ?? []
        guard !includes.isEmpty || !excludes.isEmpty else { return inventory }

        func keep(_ path: String) -> Bool {
            if !includes.isEmpty, !includes.contains(where: { Self.matches(path, prefix: $0) }) { return false }
            if excludes.contains(where: { Self.matches(path, prefix: $0) }) { return false }
            return true
        }

        var copy = inventory
        copy.productionSources = inventory.productionSources.filter { keep($0.path) }
        copy.testSources = inventory.testSources.filter { keep($0.path) }
        copy.unclassifiedSources = inventory.unclassifiedSources.filter { keep($0.path) }
        copy.manifests = inventory.manifests.filter { keep($0.path) }
        copy.lockfiles = inventory.lockfiles.filter { keep($0.path) }
        copy.gradleWrappers = inventory.gradleWrappers.filter { keep($0.propertiesPath) }
        return copy
    }

    /// Prefix matching on path segments, with a single trailing `*` allowed.
    /// Not a glob language: a policy is JSON and stays readable
    /// ([section 14 forbids a policy DSL](../../Documentation/decisions/0012-sentinel-rule-engine.md)).
    static func matches(_ path: String, prefix: String) -> Bool {
        var pattern = prefix
        if pattern.hasSuffix("/") { pattern = String(pattern.dropLast()) }
        if pattern.hasSuffix("/*") || pattern.hasSuffix("*") {
            while pattern.hasSuffix("*") { pattern = String(pattern.dropLast()) }
            while pattern.hasSuffix("/") { pattern = String(pattern.dropLast()) }
            return path == pattern || path.hasPrefix(pattern + "/") || path.hasPrefix(pattern)
        }
        return path == pattern || path.hasPrefix(pattern + "/")
    }

    // MARK: Suppressions

    /// Marks findings a current suppression covers.
    ///
    /// An expired suppression is not applied. The `policy.expired-suppression`
    /// rule reports it in the same run, so the finding and the reason it
    /// stopped being hidden appear together.
    static func applySuppressions(to findings: [Finding], policy: SentinelPolicy, now: Date) -> [Finding] {
        let suppressions = policy.suppressions ?? []
        guard !suppressions.isEmpty else { return findings }

        return findings.map { finding in
            for suppression in suppressions {
                guard suppression.ruleID == finding.ruleID else { continue }
                // An unparseable expiry is treated as expired, never as absent.
                let expiry: Date?
                do { expiry = try suppression.expiryDate() } catch { continue }
                if let expiry, expiry < now { continue }
                if let fingerprint = suppression.fingerprint, fingerprint != finding.fingerprint { continue }
                if let componentID = suppression.componentID, componentID != finding.componentID { continue }
                if let path = suppression.path, !RuleEngine.matches(finding.location.path, prefix: path) { continue }
                // A critical finding is never hidden by a path-scoped
                // suppression; it needs the fingerprint, so accepting it is a
                // decision about one finding and not about a directory.
                if finding.severity == .critical, suppression.fingerprint == nil { continue }

                var copy = finding
                copy.suppression = SuppressionStatus(
                    kind: .suppressed,
                    reason: suppression.reason,
                    issueReference: suppression.issueReference,
                    expiresOn: expiry,
                    approvedBy: suppression.approvedBy
                )
                return copy
            }
            return finding
        }
    }

    // MARK: Gate

    static func gateFailures(
        evaluations: [RuleEvaluation],
        newFingerprints: Set<String>,
        findings: [Finding],
        policy: SentinelPolicy,
        baselineExists: Bool,
        incompatibilities: [String]
    ) -> [GateFailure] {
        var failures: [GateFailure] = []

        for evaluation in evaluations where evaluation.outcome == .infrastructureError {
            failures.append(.infrastructureError(ruleID: evaluation.ruleID, detail: evaluation.summary))
        }

        if policy.requireBaseline == true, !baselineExists {
            failures.append(.baselineRequiredButMissing(path: policy.resolvedBaselinePath))
        }
        for reason in incompatibilities {
            failures.append(.baselineIncompatible(reason: reason))
        }

        // A mandatory rule must either establish absence or report findings.
        // Anything else fails the gate, `not_applicable` included: declaring a
        // rule mandatory asserts that this project is one the rule applies to,
        // and a rule that found nothing to inspect has not met that assertion.
        // It is also indistinguishable, in a report, from a clean project.
        for evaluation in evaluations where policy.isMandatory(evaluation.ruleID) {
            guard !evaluation.outcome.establishesAbsence, evaluation.outcome != .findings else { continue }
            failures.append(.mandatoryRuleIncomplete(ruleID: evaluation.ruleID, outcome: evaluation.outcome))
        }

        let threshold = policy.threshold
        let gating = findings.filter {
            !$0.isSuppressed && newFingerprints.contains($0.fingerprint) && threshold.fails($0.severity)
        }
        if !gating.isEmpty {
            failures.append(.findingsAtOrAboveThreshold(count: gating.count, threshold: threshold))
        }
        return failures
    }

    static func evaluation(
        _ descriptor: RuleDescriptor,
        componentID: String?,
        ecosystem: String?,
        result: RuleResult
    ) -> RuleEvaluation {
        RuleEvaluation(
            ruleID: descriptor.id,
            ruleVersion: descriptor.version,
            title: descriptor.title,
            category: descriptor.category.rawValue,
            scope: descriptor.scope,
            componentID: componentID,
            ecosystem: ecosystem,
            outcome: result.outcome,
            summary: result.summary,
            limitations: descriptor.limitations + result.limitations,
            inspectedFileCount: result.inspectedPaths.count,
            findingCount: result.findings.count
        )
    }
}
