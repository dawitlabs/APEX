import ApexCertification
import ApexCore
import ApexDiscovery
import ApexPerformance
import ApexReporting
import ApexSentinel
import Foundation

/// Builds an `AgentContext` from the evidence a project already holds.
///
/// It reads: the discovery walk (fresh, every time, because an inventory is
/// cheap and a stale one is a lie), the latest stored verification run, the
/// Sentinel audit (evaluated now, over the current tree), the performance
/// suite and accepted baseline, the release policy and candidate, and the
/// checkpoint. It executes nothing: `ApexAgent` links neither the verification
/// engine nor the benchmark executor, so a build, a test and a benchmark are
/// all outside what this type can do
/// ([ADR 0024](Documentation/decisions/0024-agent-context-engine.md)).
public struct ContextEngine: Sendable {
    public struct Options: Sendable {
        public var focus: ContextFocus
        public var componentID: String?
        public var byteBudget: Int
        public var stage: ReleaseStage?
        /// How many findings of a droppable severity to keep when the budget
        /// allows. Critical and high findings are never counted against this.
        public var maximumDroppableFindings: Int

        public init(
            focus: ContextFocus = .all,
            componentID: String? = nil,
            byteBudget: Int = AgentLimits.default.defaultContextBytes,
            stage: ReleaseStage? = nil,
            maximumDroppableFindings: Int = 40
        ) {
            self.focus = focus
            self.componentID = componentID
            self.byteBudget = byteBudget
            self.stage = stage
            self.maximumDroppableFindings = maximumDroppableFindings
        }
    }

    public let scope: AgentScope
    public let services: AgentServices

    public init(scope: AgentScope, services: AgentServices) {
        self.scope = scope
        self.services = services
    }

    public func build(options: Options, now: Date = Date()) throws -> AgentContext {
        let location = try scope.location
        let configuration = try location.loadConfiguration()
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let treeRevision = inventory.git?.headRevision

        var evidence: [EvidenceReference] = []
        var limitations: [String] = []

        // Verification: stored, so it is the one thing here that can be stale.
        let verification = VerificationEvidenceResolution.resolve(
            store: EvidenceStore(directory: location.evidenceDirectory(for: configuration)),
            projectName: inventory.projectName,
            treeRevision: treeRevision,
            relativePath: { scope.relativePath(of: $0) }
        )
        let bundle = verification.bundle
        let verificationRevision = bundle?.checks.compactMap(\.sourceRevision).first
        evidence.append(EvidenceReference(
            kind: "verification",
            path: verification.path,
            runID: bundle?.runID,
            recordedAt: bundle?.generatedAt,
            sourceRevision: verificationRevision,
            freshness: verification.freshness
        ))
        if verification.freshness != .current {
            let subject: String
            switch verification.availability {
            case .available:
                subject = "the stored verification run was \(verification.freshness.explanation)"
            case .absent:
                subject = "no verification run is stored"
            case .unreadable, .foreignProject:
                subject = "the stored verification run is unusable, because \(verification.reason ?? "no reason recorded")"
            }
            limitations.append("\(subject); no build or test ran while this context was generated")
        }

        // The audit is evaluated now, over this tree, so it is current by
        // construction. Its own completeness is a different question, which the
        // incomplete-rule list answers.
        let policy = configuration?.sentinelPolicy ?? .default
        try PolicyValidator.validate(policy, against: services.rules.descriptors)
        let baselineStore = BaselineStore(url: location.root.appendingPathComponent(policy.resolvedBaselinePath))
        let report = services.rules.audit(
            inventory: Self.filtered(inventory, componentID: options.componentID),
            root: location.root,
            policy: policy,
            selection: RuleSelection(componentIDs: options.componentID.map { [$0] }),
            redactor: Redactor(projectRoot: location.root.path, enabled: configuration?.reporting.portablePaths ?? true),
            verification: verification,
            baseline: try? baselineStore.load(),
            baselineExists: baselineStore.exists,
            runID: UUID().uuidString
        )
        evidence.append(EvidenceReference(
            kind: "audit",
            runID: report.runID,
            recordedAt: report.generatedAt,
            sourceRevision: report.sourceRevision ?? treeRevision,
            freshness: .current
        ))
        if verification.freshness != .current {
            limitations.append(
                "rules needing verification evidence cannot report a pass from it, because the stored run does not record the revision this tree is checked out at; they report an incomplete outcome instead"
            )
        }

        // Performance: declared budgets and the accepted baseline. Nothing is
        // measured here, and a figure from another machine is not comparable
        // with one from this one.
        var baselines: [String] = []
        var budgets: [String] = []
        if options.focus.includes(.performance) || options.focus == .all {
            let suite = try? BenchmarkSuite.load(projectRoot: location.root)
            budgets = (suite?.budgets ?? []).map { "\($0.id): \($0.benchmark)/\($0.metric) \($0.statistic.rawValue)" }
            let benchmarkStore = BenchmarkStore(projectRoot: location.root)
            if let accepted = try? benchmarkStore.loadBaseline() {
                baselines = accepted.results
                    .map { "\($0.benchmarkID): \($0.outcome.rawValue), \($0.statistics.count) metrics" }
                    .sorted()
                evidence.append(EvidenceReference(
                    kind: "performance_baseline",
                    path: scope.relativePath(of: benchmarkStore.baselineURL),
                    runID: accepted.runID,
                    recordedAt: accepted.generatedAt,
                    sourceRevision: nil,
                    freshness: .revisionUnknown
                ))
                limitations.append(
                    "the accepted performance baseline records no source revision, and was measured on \(AgentText.sanitize(accepted.environment.operatingSystem)); a host measurement is not a device, app, frame or battery measurement"
                )
            }
        }

        // Release: the stages the project declared, and the mandatory
        // requirements that are not satisfied for one of them.
        var stages: [String] = []
        var blockers: [String] = []
        if options.focus.includes(.release) || options.focus == .all {
            let (declared, found) = try releaseBlockers(location: location, stage: options.stage, now: now)
            stages = declared
            blockers = found
            // This module cannot recompute an artifact digest: the hasher
            // spawns a process, and nothing reachable from the MCP server may
            // spawn one. A digest requirement therefore reads as incomplete
            // here even where the gate would satisfy it, and a reader who took
            // that for a failure of the candidate would be wrong.
            if blockers.contains(where: { $0.hasSuffix(": incomplete") }) {
                limitations.append(
                    "a requirement reported incomplete may be satisfiable: this command recomputes no artifact digest, because doing so spawns a process. Run 'apex certify gate' to judge it"
                )
            }
        }

        let checkpoint = try? CheckpointStore(projectRoot: location.root).load()

        var counts: [String: Int] = [:]
        for finding in report.findings where !finding.isSuppressed {
            counts[finding.severity.rawValue, default: 0] += 1
        }

        var context = AgentContext(
            generatedAt: now,
            focus: options.focus,
            projectName: AgentText.sanitize(inventory.projectName),
            projectRoot: ".",
            sourceRevision: treeRevision,
            branch: inventory.git?.branch.map(AgentText.sanitize),
            ecosystems: inventory.detectedKinds.map(\.rawValue).sorted(),
            components: inventory.components.map(ComponentDigest.init),
            componentCount: inventory.components.count,
            productionSourceCount: inventory.productionSources.count,
            testSourceCount: inventory.testSources.count,
            sourceCountsByLanguage: Self.languageCounts(inventory),
            manifests: inventory.manifests.map { AgentText.sanitize($0.path) }.sorted(),
            inventoryTruncated: inventory.truncated,
            evidence: evidence,
            verificationFreshness: verification.freshness,
            verificationStatus: bundle?.overallStatus.rawValue,
            checks: (bundle?.checks ?? []).map(CheckDigest.init),
            auditPolicyID: report.policyID,
            gateFailures: report.gateFailures.map(AgentText.sanitize),
            findingCountsBySeverity: counts,
            findings: Finding.ordered(report.findings.filter { !$0.isSuppressed }).map(FindingDigest.init),
            incompleteRules: report.incompleteEvaluations.map {
                IncompleteRuleDigest(ruleID: $0.ruleID, outcome: $0.outcome.rawValue, summary: $0.summary)
            },
            rulesEvaluated: report.evaluations.count,
            rulesEstablishingAbsence: report.evaluations.filter { $0.outcome.establishesAbsence }.count,
            performanceBaselines: baselines,
            performanceBudgets: budgets,
            releaseStagesDeclared: stages,
            releaseBlockers: blockers,
            checkpointObjective: checkpoint?.objective,
            ownerDecisions: checkpoint?.ownerDecisions ?? [],
            limitations: limitations + report.limitations.map(AgentText.sanitize),
            byteBudget: options.byteBudget
        )
        context = Self.focused(context, on: options.focus)
        return try Self.bounded(context, options: options)
    }

    // MARK: freshness

    public static func freshness(of recorded: String?, against tree: String?, exists: Bool) -> EvidenceFreshness {
        VerificationEvidenceResolution.freshness(ofRecorded: recorded, againstTree: tree, exists: exists)
    }

    static func languageCounts(_ inventory: ProjectInventory) -> [String: Int] {
        var counts: [String: Int] = [:]
        for source in inventory.productionSources {
            counts[source.language.rawValue, default: 0] += 1
        }
        return counts
    }

    static func filtered(_ inventory: ProjectInventory, componentID: String?) -> ProjectInventory {
        guard let componentID else { return inventory }
        var copy = inventory
        copy.components = inventory.components.filter { $0.id == componentID }
        copy.productionSources = inventory.productionSources.filter { $0.componentID == componentID }
        copy.testSources = inventory.testSources.filter { $0.componentID == componentID }
        return copy
    }

    private func releaseBlockers(
        location: ProjectLocation,
        stage requested: ReleaseStage?,
        now: Date
    ) throws -> (stages: [String], blockers: [String]) {
        guard let policy = try? ReleasePolicy.load(projectRoot: location.root) else { return ([], []) }
        let declared = policy.stages.keys.sorted()
        guard let candidate = try? ReleaseCandidate.load(projectRoot: location.root) else {
            return (declared, ["no release candidate document, so no stage can be judged"])
        }
        let stage = requested ?? ReleaseStage.allCases.first { policy.stages[$0.rawValue] != nil }
        guard let stage else { return (declared, []) }
        let report = CertificationEvaluator.evaluate(
            candidate: candidate,
            policy: policy,
            stage: stage,
            host: services.host,
            projectName: location.displayName,
            now: now
        )
        let blockers = report.results
            .filter { $0.mandatory && !$0.outcome.satisfiesMandatory }
            .map { "\(stage.rawValue)/\($0.requirement.rawValue): \($0.outcome.rawValue)" }
        return (declared, blockers)
    }

    // MARK: focus and budget

    /// Empties the sections the caller did not ask for, recording each as an
    /// omission with the command that retrieves it. A focused context is not a
    /// smaller truth: it is the same truth with a stated hole in it.
    public static func focused(_ context: AgentContext, on focus: ContextFocus) -> AgentContext {
        guard focus != .all else { return context }
        var result = context

        // An omission of nothing reads as a section with something hidden in
        // it, so a section that was already empty records none.
        func omit(_ section: String, _ count: Int, _ retrieve: String, note: String = "") {
            guard count > 0 else { return }
            result.omissions.append(ContextOmission(
                section: section,
                omitted: count,
                reason: "the caller asked for focus '\(focus.rawValue)'\(note)",
                retrieveWith: retrieve
            ))
        }

        if !focus.includes(.inventory) {
            omit("components", context.components.count, "apex context --focus inventory")
            omit("manifests", context.manifests.count, "apex context --focus inventory")
            result.components = []
            result.manifests = []
        }
        if !focus.includes(.verification) {
            omit("checks", context.checks.count, "apex context --focus verification")
            result.checks = []
        }
        if !focus.includes(.findings) {
            // The counts and the gate failures stay. A focused context that
            // hid the existence of findings would be the omission this type
            // exists to prevent.
            omit(
                "findings", context.findings.count, "apex context --focus findings",
                note: "; the counts by severity are kept"
            )
            omit("incompleteRules", context.incompleteRules.count, "apex context --focus findings")
            result.findings = []
            result.incompleteRules = []
        }
        if !focus.includes(.performance) {
            omit("performanceBaselines", context.performanceBaselines.count, "apex context --focus performance")
            omit("performanceBudgets", context.performanceBudgets.count, "apex context --focus performance")
            result.performanceBaselines = []
            result.performanceBudgets = []
        }
        if !focus.includes(.release) {
            omit("releaseBlockers", context.releaseBlockers.count, "apex context --focus release")
            result.releaseStagesDeclared = []
            result.releaseBlockers = []
        }
        return result
    }

    /// Trims the document to its byte budget, worst-last.
    ///
    /// The order is deliberate and the first rule is the one that matters: a
    /// critical or high finding is never dropped. When the budget cannot hold
    /// them, the document exceeds the budget and records that it did, because a
    /// context that silently hid a critical finding to fit a number would be
    /// worse than a context that was too big.
    public static func bounded(_ context: AgentContext, options: Options) throws -> AgentContext {
        var result = context
        var omissions: [ContextOmission] = []

        let droppable = result.findings.filter { !undroppable($0) }
        if droppable.count > options.maximumDroppableFindings {
            let keep = Set(droppable.prefix(options.maximumDroppableFindings).map(\.fingerprint))
            let removed = droppable.count - options.maximumDroppableFindings
            result.findings = result.findings.filter { undroppable($0) || keep.contains($0.fingerprint) }
            omissions.append(ContextOmission(
                section: "findings",
                omitted: removed,
                reason: "more than \(options.maximumDroppableFindings) findings below high severity; every critical and high finding is kept",
                retrieveWith: "apex audit --format json"
            ))
        }

        result.omissions += omissions
        try measure(&result)

        // One pass of structural trimming, in order, re-measuring after each
        // step and stopping as soon as the document fits.
        let steps: [(String, String, (inout AgentContext) -> Int)] = [
            ("components", "apex inspect", { context in
                let removed = max(0, context.components.count - 8)
                context.components = Array(context.components.prefix(8))
                return removed
            }),
            ("manifests", "apex inspect", { context in
                let removed = context.manifests.count
                context.manifests = []
                return removed
            }),
            ("incompleteRules", "apex audit --verbose", { context in
                let removed = context.incompleteRules.count
                context.incompleteRules = []
                return removed
            }),
            ("checks", "apex report --format json", { context in
                let removed = max(0, context.checks.count - 4)
                context.checks = Array(context.checks.prefix(4))
                return removed
            }),
            ("findings", "apex audit --format json", { context in
                let before = context.findings.count
                context.findings = context.findings.filter(undroppable)
                return before - context.findings.count
            }),
        ]
        for (section, retrieve, trim) in steps where result.byteCount > result.byteBudget {
            let removed = trim(&result)
            if removed > 0 {
                result.omissions.append(ContextOmission(
                    section: section,
                    omitted: removed,
                    reason: "the document exceeded its \(result.byteBudget)-byte budget",
                    retrieveWith: retrieve
                ))
            }
            try measure(&result)
        }

        if result.byteCount > result.byteBudget {
            result.limitations.append(
                "this document is \(result.byteCount) bytes against a \(result.byteBudget)-byte budget: what remains is the evidence that may not be dropped"
            )
            try measure(&result)
        }
        return result
    }

    static func undroppable(_ finding: FindingDigest) -> Bool {
        guard let severity = FindingSeverity(rawValue: finding.severity) else { return true }
        return AgentContext.undroppableSeverities.contains(severity)
    }

    /// Measures the document as encoded, twice, because writing the measurement
    /// into the document changes its size. The second pass is the one reported,
    /// and it is exact: the counts are the width of the digits already written.
    public static func measure(_ context: inout AgentContext) throws {
        // Writing the measurement into the document changes the document, so
        // the loop runs to a fixed point: it stops when the count already
        // written is the count of the bytes that were just encoded. Five
        // iterations is far more than the digit width can need; a document
        // that did not settle keeps the last measurement and the caller can
        // see it disagrees with the encoded length.
        for _ in 0..<5 {
            let data = try context.encoded()
            if context.byteCount == data.count { return }
            context.byteCount = data.count
            context.characterCount = String(decoding: data, as: UTF8.self).count
        }
    }
}
