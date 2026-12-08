import ApexCore
import ApexDiscovery
import Foundation

/// What a rule is about, used for `apex audit --category`.
public enum RuleCategory: String, Codable, Sendable, CaseIterable {
    case architecture
    case security
    case privacy
    case supplyChain = "supply_chain"
    case configuration

    public static func parse(_ raw: String) throws -> RuleCategory {
        let normalized = raw.lowercased().replacingOccurrences(of: "-", with: "_")
        guard let category = RuleCategory(rawValue: normalized) else {
            throw ApexError.invalidArgument(
                "unknown category '\(raw)'. Available: \(RuleCategory.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return category
    }
}

/// What a rule evaluation established.
///
/// The same seven-outcome discipline the verification checks use, for the same
/// reason: a rule that could not read its input has not established that the
/// defect is absent. `passed` here means the rule ran and found nothing.
public enum RuleOutcome: String, Codable, Sendable, CaseIterable {
    /// Ran, and produced findings.
    case findings
    /// Ran over its required input and found nothing.
    case passed
    /// Nothing in scope for this rule to look at: no Android manifest, no
    /// Gradle wrapper. Not a pass, because nothing was examined.
    case notApplicable = "not_applicable"
    /// Cannot run in this environment or against this input shape at all.
    case unsupported
    /// Deliberately not run: disabled in policy, or filtered out by the
    /// invocation.
    case skipped
    /// Needs something it was not given, such as verification evidence that
    /// does not exist yet.
    case notExecuted = "not_executed"
    /// Ran but its input was partly unreadable, so absence of findings proves
    /// nothing.
    case inconclusive
    /// APEX itself failed.
    case infrastructureError = "infrastructure_error"

    /// Outcomes where a clean result cannot be claimed. `apex audit` reports
    /// these separately from passes, and a mandatory rule in one of these
    /// states fails the gate.
    public var establishesAbsence: Bool {
        switch self {
        case .passed: return true
        case .findings: return false
        case .notApplicable, .unsupported, .skipped, .notExecuted, .inconclusive, .infrastructureError:
            return false
        }
    }

    /// True when the rule did not complete its inspection, as distinct from
    /// completing it and finding something.
    public var isIncomplete: Bool {
        switch self {
        case .passed, .findings, .notApplicable: return false
        case .unsupported, .skipped, .notExecuted, .inconclusive, .infrastructureError: return true
        }
    }
}

/// Whether a rule is evaluated once per component or once for the project.
///
/// Explicit rather than inferred, so a rule cannot accidentally run twice over
/// the same file. An architecture policy spans components by design: a
/// forbidden edge from the core layer to an adapter is a statement about the
/// repository, not about one module.
public enum RuleScope: String, Codable, Sendable {
    /// Evaluated once for each component the rule claims.
    case component
    /// Evaluated once, with `RuleContext.component` nil and the whole
    /// inventory in scope.
    case project
}

/// Everything a rule declares about itself, independent of running it.
///
/// `apex rules list`, `apex rules explain`, the SARIF tool metadata and the
/// policy validator are all built from these, so a rule cannot be added without
/// stating its limitations and its remediation.
public struct RuleDescriptor: Sendable, Equatable {
    /// Stable across releases, lowercase, dot-separated, `area.subject`. Never
    /// derived from the diagnostic message, so rewording a message does not
    /// rename a rule or invalidate a baseline.
    public var id: String
    /// Raised when the rule's meaning or its fingerprint token changes. A
    /// baseline recorded under an older version is reported, not silently
    /// reused.
    public var version: Int
    public var title: String
    /// One paragraph: what it reads and what it concludes.
    public var description: String
    public var category: RuleCategory
    public var scope: RuleScope
    public var defaultSeverity: FindingSeverity
    /// What a finding from this rule is, by default. A rule may lower this per
    /// finding but never raise it above its declared default without saying so.
    public var defaultFindingCategory: FindingCategory
    public var evidenceQuality: EvidenceQuality
    /// Empty means every ecosystem, which is right for a rule that reads only
    /// APEX's own configuration.
    public var ecosystems: [Ecosystem]
    /// Capability ids, as `apex doctor` names them. Sentinel rules need none;
    /// the field exists so a future rule that does cannot omit it.
    public var requiredCapabilities: [RequiredCapability]
    /// What the rule must be able to read. Named in the report when it is
    /// missing, so `not_applicable` is never mistaken for a pass.
    public var requiredEvidence: String
    /// What a finding does **not** establish. Copied onto every finding.
    public var limitations: [String]
    /// What to do about a finding.
    public var remediation: String
    /// True when the rule produces nothing unless the owner configures it.
    public var requiresConfiguration: Bool
    /// Keys this rule reads from `sentinel.ruleSettings`. A key written under a
    /// rule that does not read it is refused by the validator rather than
    /// silently ignored, which is how a misspelled policy becomes a green run.
    public var settingKeys: [String]
    /// External identifiers, where one genuinely applies. Not a compliance
    /// claim: a reference says where to read more.
    public var references: [String]

    public init(
        id: String,
        version: Int,
        title: String,
        description: String,
        category: RuleCategory,
        scope: RuleScope = .component,
        defaultSeverity: FindingSeverity,
        defaultFindingCategory: FindingCategory,
        evidenceQuality: EvidenceQuality,
        ecosystems: [Ecosystem] = [],
        requiredCapabilities: [RequiredCapability] = [],
        requiredEvidence: String,
        limitations: [String] = [],
        remediation: String,
        requiresConfiguration: Bool = false,
        settingKeys: [String] = [],
        references: [String] = []
    ) {
        self.id = id
        self.version = version
        self.title = title
        self.description = description
        self.category = category
        self.scope = scope
        self.defaultSeverity = defaultSeverity
        self.defaultFindingCategory = defaultFindingCategory
        self.evidenceQuality = evidenceQuality
        self.ecosystems = ecosystems
        self.requiredCapabilities = requiredCapabilities
        self.requiredEvidence = requiredEvidence
        self.limitations = limitations
        self.remediation = remediation
        self.requiresConfiguration = requiresConfiguration
        self.settingKeys = settingKeys
        self.references = references
    }

    public func applies(to ecosystem: Ecosystem?) -> Bool {
        guard !ecosystems.isEmpty else { return true }
        guard let ecosystem else { return false }
        return ecosystems.contains(ecosystem)
    }
}

/// What a rule is given.
///
/// There is no process runner here, no execution authorization and no
/// environment report. A rule has nothing to call, which is the whole of the
/// guarantee that `apex audit` runs no project code
/// ([ADR 0012](../../Documentation/decisions/0012-sentinel-rule-engine.md)).
///
/// Not `Sendable`, deliberately: it carries the read-once file cache, and rules
/// are evaluated one at a time. Deterministic rule and finding ordering is a
/// requirement, and a bounded filesystem read rate is a goal, so there is
/// nothing to gain from evaluating two rules at once.
public struct RuleContext {
    /// The shared read-only inventory, from the same walk `apex inspect` uses.
    public let inventory: ProjectInventory
    /// The component being analysed, or nil for a project-wide rule.
    public let component: ProjectComponent?
    /// Read-once, bounded, root-confined.
    public let files: ProjectFileReader
    /// The resolved policy, including this rule's settings.
    public let policy: SentinelPolicy
    /// Rewrites paths and redacts credential-shaped values before they reach a
    /// report.
    public let redactor: Redactor
    /// Project-relative paths the engine already knows it could not read.
    public let unreadablePaths: [String]
    /// The most recent `apex verify` run, already resolved. Supplied by the
    /// caller rather than discovered here, so a rule does not go looking
    /// through the evidence directory and Sentinel keeps one input shape, and
    /// resolved once per command so two callers cannot disagree about whether
    /// the project has been verified.
    public let verification: VerificationEvidenceResolution
    /// When the audit started, so a suppression expiry is evaluated against one
    /// instant for the whole run.
    public let now: Date
    /// Analysis more than one rule needs, computed once per audit.
    public let analysis: RuleAnalysisCache

    public init(
        inventory: ProjectInventory,
        component: ProjectComponent?,
        files: ProjectFileReader,
        policy: SentinelPolicy,
        redactor: Redactor,
        unreadablePaths: [String] = [],
        verification: VerificationEvidenceResolution = .absent,
        now: Date = Date()
    ) {
        self.init(
            inventory: inventory,
            component: component,
            files: files,
            policy: policy,
            redactor: redactor,
            unreadablePaths: unreadablePaths,
            verification: verification,
            now: now,
            analysis: RuleAnalysisCache()
        )
    }

    public init(
        inventory: ProjectInventory,
        component: ProjectComponent?,
        files: ProjectFileReader,
        policy: SentinelPolicy,
        redactor: Redactor,
        unreadablePaths: [String] = [],
        verification: VerificationEvidenceResolution = .absent,
        now: Date = Date(),
        analysis: RuleAnalysisCache
    ) {
        self.inventory = inventory
        self.component = component
        self.files = files
        self.policy = policy
        self.redactor = redactor
        self.unreadablePaths = unreadablePaths
        self.verification = verification
        self.now = now
        self.analysis = analysis
    }

    /// Settings the owner wrote for this rule, already validated.
    public func settings(for ruleID: String) -> RuleSettings {
        policy.settings(for: ruleID)
    }

    /// Files belonging to the component under analysis, or the whole project
    /// when the rule is project-wide. Never a fresh filesystem walk: a second
    /// walk is how a file gets counted twice.
    public func sources(language: SourceLanguage? = nil, includeTests: Bool = true) -> [SourceFile] {
        var sources = inventory.productionSources + inventory.unclassifiedSources
        if includeTests { sources += inventory.testSources }
        if let component {
            sources = sources.filter { $0.componentID == component.id }
        }
        if let language {
            sources = sources.filter { $0.language == language }
        }
        return sources.sorted { $0.path < $1.path }
    }

    /// Discovered manifests under the component, by exact file name.
    public func manifests(named name: String) -> [String] {
        let paths = inventory.manifests.map(\.path).filter { $0.hasSuffix("/" + name) || $0 == name }
        return scoped(paths).sorted()
    }

    /// Discovered configuration documents under the component, by exact file
    /// name. Empty for an inventory written before schema 3, which did not
    /// record them; a rule then reports `not_applicable` rather than a pass.
    public func configurationFiles(named name: String) -> [String] {
        let paths = inventory.configurationFiles.map(\.path).filter { $0.hasSuffix("/" + name) || $0 == name }
        return scoped(paths).sorted()
    }

    /// Discovered configuration documents under the component, by suffix.
    public func configurationFiles(suffix: String) -> [String] {
        scoped(inventory.configurationFiles.map(\.path).filter { $0.hasSuffix(suffix) }).sorted()
    }

    /// Restricts a path list to the component under analysis.
    public func scoped(_ paths: [String]) -> [String] {
        guard let component, component.relativePath != "." else { return paths }
        let prefix = component.relativePath + "/"
        return paths.filter { $0.hasPrefix(prefix) }
    }
}

/// What a rule returns: one outcome, any findings, and what it could not do.
public struct RuleResult: Sendable {
    public var outcome: RuleOutcome
    public var findings: [Finding]
    /// One line explaining the outcome, shown in the report.
    public var summary: String
    /// Added to the rule's declared limitations for this run, such as a file
    /// that could not be read.
    public var limitations: [String]
    /// Files the rule actually inspected, for the coverage report.
    public var inspectedPaths: [String]

    public init(
        outcome: RuleOutcome,
        findings: [Finding] = [],
        summary: String,
        limitations: [String] = [],
        inspectedPaths: [String] = []
    ) {
        self.outcome = outcome
        self.findings = findings
        self.summary = summary
        self.limitations = limitations
        self.inspectedPaths = inspectedPaths
    }

    public static func notApplicable(_ summary: String) -> RuleResult {
        RuleResult(outcome: .notApplicable, summary: summary)
    }

    public static func passed(_ summary: String, inspected: [String] = []) -> RuleResult {
        RuleResult(outcome: .passed, summary: summary, inspectedPaths: inspected)
    }
}

/// A Sentinel rule.
///
/// Statically registered, like the verification adapters
/// ([ADR 0008](../../Documentation/decisions/0008-static-adapter-registry.md)).
/// No dynamic loading, no reflection, no runtime discovery.
public protocol SentinelRule: Sendable {
    static var descriptor: RuleDescriptor { get }
    /// Whether this rule has anything to say about this component, decided from
    /// the inventory without reading a file.
    func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool
    func evaluate(context: RuleContext) -> RuleResult
}

public extension SentinelRule {
    var descriptor: RuleDescriptor { Self.descriptor }
    var id: String { Self.descriptor.id }

    /// Builds a finding with the rule's declared metadata filled in, so a rule
    /// cannot forget its limitations or its remediation text.
    func finding(
        context: RuleContext,
        path: String,
        token: String,
        message: String,
        line: Int? = nil,
        column: Int? = nil,
        locator: String? = nil,
        evidence: String? = nil,
        severity: FindingSeverity? = nil,
        category: FindingCategory? = nil,
        extraLimitations: [String] = []
    ) -> Finding {
        let descriptor = Self.descriptor
        let componentID = context.component?.id
        return Finding(
            ruleID: descriptor.id,
            ruleVersion: descriptor.version,
            componentID: componentID,
            ecosystem: context.component?.ecosystem?.rawValue,
            category: category ?? descriptor.defaultFindingCategory,
            severity: context.policy.severity(for: descriptor.id, default: severity ?? descriptor.defaultSeverity),
            evidenceQuality: descriptor.evidenceQuality,
            location: FindingLocation(path: path, line: line, column: column, locator: locator),
            evidence: evidence,
            message: message,
            remediation: descriptor.remediation,
            limitations: descriptor.limitations + extraLimitations,
            fingerprint: FindingFingerprint.compute(
                ruleID: descriptor.id,
                componentID: componentID,
                path: path,
                token: token
            ),
            policyID: context.policy.identity
        )
    }
}
