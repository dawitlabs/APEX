import ApexCore
import ApexDiscovery
import ApexSentinel
import Foundation

/// Loads the design system and resolves it, once per audit, through the
/// bounded, root-confined reader every rule uses.
///
/// Shared by the rules below so an audit parses each token document once. The
/// rule context carries no process runner and this adds none: a design audit
/// reads JSON.
struct DesignEvidence: Sendable {
    enum Problem: Sendable {
        case documentMissing
        case documentUnreadable(String)
        case documentInvalid(String)
        case noTokenFiles
    }

    var document: DesignSystemDocument?
    var problem: Problem?
    var base: TokenResolution?
    var themed: [String: TokenResolution] = [:]
    var evidence: [ScreenshotEvidence] = []
    var unreadable: [String] = []
    var inspectedPaths: [String] = []

    /// Loaded once per audit: five rules read the same document and resolve the
    /// same token graph, and resolving it five times was work nobody asked for.
    static func shared(context: RuleContext) -> DesignEvidence {
        context.analysis.value(for: "apex.design.evidence") { load(context: context) }
    }

    static func load(context: RuleContext) -> DesignEvidence {
        var result = DesignEvidence()
        let path = DesignSystemDocument.defaultRelativePath
        guard context.files.exists(path) else {
            result.problem = .documentMissing
            return result
        }
        result.inspectedPaths.append(path)
        switch context.files.text(at: path) {
        case .failure(let failure):
            result.problem = .documentUnreadable("\(path) \(failure.describe)")
            return result
        case .success(let text):
            do {
                let decoded = try JSONDecoder().decode(DesignSystemDocument.self, from: Data(text.utf8))
                result.document = try decoded.validated()
            } catch let error as ApexError {
                result.problem = .documentInvalid(error.description)
                return result
            } catch {
                result.problem = .documentInvalid(String(describing: error))
                return result
            }
        }
        guard let document = result.document else { return result }
        guard !document.tokenFiles.isEmpty else {
            result.problem = .noTokenFiles
            return result
        }

        var sets: [TokenDocumentSet] = []
        for file in document.tokenFiles {
            result.inspectedPaths.append(file)
            switch context.files.text(at: file) {
            case .failure(let failure):
                result.unreadable.append("\(file) \(failure.describe)")
            case .success(let text):
                do {
                    let json = try DesignJSON.parse(text)
                    sets.append(TokenDocumentParser.parse(json, source: file))
                } catch {
                    result.unreadable.append("\(file) is not a JSON document APEX could parse")
                }
            }
        }
        let merged = TokenDocumentParser.merge(sets)
        result.base = TokenResolver.resolve(merged, limits: document.limits)
        for theme in document.themes {
            result.themed[theme.id] = TokenResolver.resolve(merged, theme: theme, limits: document.limits)
        }
        for file in document.visualEvidence {
            result.inspectedPaths.append(file)
            switch context.files.text(at: file) {
            case .failure(let failure):
                result.unreadable.append("\(file) \(failure.describe)")
            case .success(let text):
                do {
                    var record = try JSONDecoder().decode(ScreenshotEvidence.self, from: Data(text.utf8))
                    record.source = file
                    result.evidence.append(record)
                } catch {
                    result.unreadable.append("\(file) is not a screenshot evidence record APEX could parse")
                }
            }
        }
        return result
    }

    /// The report, or nil when there was nothing to audit.
    func report(checks: Set<DesignCheckID>) -> DesignAuditReport? {
        guard let document, let base else { return nil }
        let auditor = DesignAuditor(document: document, base: base, themed: themed, loadedEvidence: evidence)
        return auditor.audit(checks: checks)
    }
}

/// What every design rule shares: it needs `.apex/design.json`, and without one
/// it is `not_applicable` rather than a pass.
private func outcomeForMissingEvidence(_ problem: DesignEvidence.Problem) -> RuleResult {
    switch problem {
    case .documentMissing:
        return .notApplicable(
            "\(DesignSystemDocument.defaultRelativePath) does not exist, so this project declares no design system. Nothing was examined."
        )
    case .documentUnreadable(let detail):
        return RuleResult(
            outcome: .inconclusive,
            summary: "the design system could not be read: \(detail)",
            limitations: ["Nothing was examined, so no absence of a defect is established."]
        )
    case .documentInvalid(let detail):
        return RuleResult(
            outcome: .inconclusive,
            summary: "the design system is not valid: \(detail)",
            limitations: ["Nothing was examined, so no absence of a defect is established."]
        )
    case .noTokenFiles:
        return .notApplicable("the design system names no token document, so there is nothing to resolve")
    }
}

/// Reports every design observation the auditor classified as a defect.
///
/// Deliberately one rule over the defect-class checks rather than one rule per
/// check: the fingerprint carries the check id, so a baseline is still precise,
/// and a project that wants to gate on one class names the check in
/// `ruleSettings` instead of needing a rule per class.
public struct DesignTokenIntegrityRule: SentinelRule {
    public init() {}

    public static let descriptor = RuleDescriptor(
        id: "design.unresolved-token",
        version: 1,
        title: "A declared design token does not resolve",
        description: """
        Parses the DTCG documents .apex/design.json names, resolves every alias \
        and reports each token that did not resolve: an alias naming a token \
        nothing declares, a reference cycle, an alias to a token of another \
        type, a value whose shape does not match its declared type, a unit this \
        build does not accept, and a colour in a space APEX will not convert \
        from. A token the owner declared and APEX could not resolve is a \
        confirmed defect in the document, not a judgement about the design.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json naming at least one DTCG token document",
        limitations: [
            "A resolved token is a value the documents declare. Whether the application uses it, and what it renders as, is not established here.",
            "APEX parses the subset of DTCG 2025.10 documented in Documentation/design/dtcg-subset.md. A token of a type outside that subset is reported as unsupported, which is also not a pass.",
        ],
        remediation: """
        Fix the reference the message names, or remove the token. Where a token \
        is genuinely in a type or unit APEX does not implement, keep it out of \
        the documents .apex/design.json names until it is supported, rather than \
        leaving it unresolved.
        """,
        requiresConfiguration: true,
        references: [
            "Documentation/design/token-schema.md",
            "https://www.designtokens.org/tr/2025.10/",
        ]
    )

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = DesignEvidence.shared(context: context)
        if let problem = evidence.problem { return outcomeForMissingEvidence(problem) }
        guard let report = evidence.report(checks: [.tokenResolution, .brandProtection]) else {
            return .notApplicable("the design system produced no resolution to examine")
        }
        var findings: [Finding] = []
        for observation in report.defects {
            findings.append(finding(
                context: context,
                path: observation.source ?? DesignSystemDocument.defaultRelativePath,
                token: "\(observation.check.rawValue)|\(observation.subject)",
                message: observation.message,
                locator: observation.subject,
                evidence: observation.evidence,
                severity: observation.severity,
                extraLimitations: observation.limitations
            ))
        }
        var limitations = evidence.unreadable.map { "not read: \($0)" }
        if !findings.isEmpty {
            limitations.append("Each finding names the token and the document that declared it.")
        }
        let outcome: RuleOutcome
        if !evidence.unreadable.isEmpty {
            outcome = .inconclusive
        } else if findings.isEmpty {
            outcome = .passed
        } else {
            outcome = .findings
        }
        return RuleResult(
            outcome: outcome,
            findings: findings,
            summary: outcome == .passed
                ? "\(report.resolution.resolvedCount) of \(report.resolution.declaredCount) declared tokens resolved"
                : "\(findings.count) tokens did not resolve",
            limitations: limitations,
            inspectedPaths: evidence.inspectedPaths
        )
    }
}

/// Reports the declared colour pairs whose contrast falls below the standard
/// the owner chose for them.
///
/// The ratio comes from `ApexExperience.ContrastCalculator`: there is one
/// contrast implementation in APEX and this is a caller of it. The finding is a
/// policy violation rather than a confirmed defect because the standard, the
/// pairing and the font size are all the owner's declarations.
public struct DesignContrastRule: SentinelRule {
    public init() {}

    public static let descriptor = RuleDescriptor(
        id: "design.contrast-violation",
        version: 1,
        title: "A declared colour pair is below its declared contrast standard",
        description: """
        Resolves each colour pair .apex/design.json declares, in the base theme \
        and in every theme the pair names, computes the WCAG 2.2 relative \
        luminance contrast ratio and compares it with the threshold the declared \
        standard gives. Reports the pairs below it, and the pairs that could not \
        be evaluated at all — a translucent background, a font size in a unit \
        WCAG's large-text rule is not written in, a token that is not a colour.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .derived,
        requiredEvidence: ".apex/design.json declaring at least one colour pair whose tokens resolve",
        limitations: [
            "Computed from two declared sRGB values. It is not the contrast of anything rendered: a gradient, an image, an overlay, a blur, a blend mode or a wide-gamut display behind these colours changes the answer and none of them is declared in a token file.",
            "A palette satisfying every declared pair does not make an application WCAG-conformant. Conformance is a property of rendered content, and most of an application's colour combinations are not in this list.",
            "APEX pairs no tokens by itself. A combination the owner did not declare was not examined, so absence of a finding covers only the declared pairs.",
        ],
        remediation: """
        Change one of the two tokens, or declare the pair against the standard \
        that actually applies to it: WCAG's large-text allowance needs a size in \
        CSS units, and a non-text element is judged against SC 1.4.11 rather \
        than 1.4.3.
        """,
        requiresConfiguration: true,
        references: [
            "https://www.w3.org/TR/WCAG22/#contrast-minimum",
            "Documentation/design/color.md",
        ]
    )

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = DesignEvidence.shared(context: context)
        if let problem = evidence.problem { return outcomeForMissingEvidence(problem) }
        guard let report = evidence.report(checks: [.colorContrast]) else {
            return .notApplicable("the design system produced no resolution to examine")
        }
        guard let evaluation = report.evaluations.first(where: { $0.check == .colorContrast }) else {
            return .notApplicable("the contrast check did not run")
        }
        switch evaluation.outcome {
        case .notApplicable:
            return .notApplicable(evaluation.summary)
        case .inconclusive:
            return RuleResult(
                outcome: .inconclusive,
                summary: evaluation.summary,
                limitations: evaluation.limitations,
                inspectedPaths: evidence.inspectedPaths
            )
        default:
            break
        }
        var findings: [Finding] = []
        for observation in evaluation.defects {
            findings.append(finding(
                context: context,
                path: DesignSystemDocument.defaultRelativePath,
                token: "contrast|\(observation.subject)",
                message: observation.message,
                locator: observation.subject,
                evidence: observation.evidence,
                severity: observation.severity,
                extraLimitations: observation.limitations
            ))
        }
        return RuleResult(
            outcome: findings.isEmpty ? .passed : .findings,
            findings: findings,
            summary: evaluation.summary,
            limitations: evidence.unreadable.map { "not read: \($0)" },
            inspectedPaths: evidence.inspectedPaths
        )
    }
}

/// Reports a component contract that does not declare a state it says it
/// requires, and a component state naming a token that does not resolve.
public struct DesignComponentContractRule: SentinelRule {
    public init() {}

    public static let descriptor = RuleDescriptor(
        id: "design.component-contract",
        version: 1,
        title: "A component does not declare a state it requires",
        description: """
        Reads the component contracts in .apex/design.json and reports each \
        required state with no declaration, each state slot naming a token that \
        does not resolve, each motion slot naming a token that is not a \
        duration, and each icon reference the registry does not declare. Only \
        the states a contract lists as required are checked: a card with no \
        pressed state is not a defect.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring at least one component contract",
        limitations: [
            "A declared state is not an implemented state. Whether the built component renders it, announces it to a screen reader or can be reached by keyboard needs the application and a device.",
            "APEX reads no view code. A component implemented without its declared tokens is not visible here.",
        ],
        remediation: """
        Declare the missing state's tokens, or remove the state from \
        requiredStates where the component genuinely does not have it.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/components.md"]
    )

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = DesignEvidence.shared(context: context)
        if let problem = evidence.problem { return outcomeForMissingEvidence(problem) }
        guard let report = evidence.report(checks: [.componentStates, .iconRegistry, .flowGraphs]) else {
            return .notApplicable("the design system produced no resolution to examine")
        }
        let relevant = report.evaluations.filter {
            $0.check == .componentStates || $0.check == .iconRegistry || $0.check == .flowGraphs
        }
        guard relevant.contains(where: { $0.outcome != .notApplicable }) else {
            return .notApplicable("the design system declares no component, icon or flow contract")
        }
        var findings: [Finding] = []
        for evaluation in relevant {
            for observation in evaluation.defects {
                findings.append(finding(
                    context: context,
                    path: DesignSystemDocument.defaultRelativePath,
                    token: "\(observation.check.rawValue)|\(observation.subject)",
                    message: observation.message,
                    locator: observation.subject,
                    evidence: observation.evidence,
                    severity: observation.severity,
                    extraLimitations: observation.limitations
                ))
            }
        }
        return RuleResult(
            outcome: findings.isEmpty ? .passed : .findings,
            findings: findings,
            summary: relevant.map(\.summary).joined(separator: "; "),
            limitations: evidence.unreadable.map { "not read: \($0)" },
            inspectedPaths: evidence.inspectedPaths
        )
    }
}

/// Reports a dimension used by a contract for one platform but written in
/// another platform's unit.
public struct DesignPlatformUnitRule: SentinelRule {
    public init() {}

    public static let descriptor = RuleDescriptor(
        id: "design.incompatible-unit",
        version: 1,
        title: "A declared dimension is in another platform's unit",
        description: """
        Reports a typography contract for one platform whose token is sized in \
        another platform's unit, and a touch target sized in a unit its declared \
        standard is not written in. Apple points, Android dp, Android sp and CSS \
        pixels are four different quantities; APEX converts between none of them, \
        so a contract that mixes them is comparing numbers that do not mean the \
        same thing.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring a platform and at least one contract that uses a dimension token",
        limitations: [
            "This is about the unit a token is written in, not about the size anything renders at. A device's scale factor, which decides the physical size, is not in a token file.",
        ],
        remediation: """
        Write the token in the unit its platform uses, or move the contract to \
        the platform whose unit it is written in. Do not convert: an Apple point \
        and an Android dp are different fractions of an inch, and sp additionally \
        carries the user's font-scale preference.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/layout.md"]
    )

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = DesignEvidence.shared(context: context)
        if let problem = evidence.problem { return outcomeForMissingEvidence(problem) }
        guard let report = evidence.report(checks: [.platformUnits, .typographyContracts, .touchTargets]) else {
            return .notApplicable("the design system produced no resolution to examine")
        }
        let relevant = report.evaluations.filter {
            $0.check == .platformUnits || $0.check == .typographyContracts || $0.check == .touchTargets
        }
        guard relevant.contains(where: { $0.outcome != .notApplicable }) else {
            return .notApplicable("the design system declares no platform-bound contract")
        }
        var findings: [Finding] = []
        for evaluation in relevant {
            for observation in evaluation.defects {
                findings.append(finding(
                    context: context,
                    path: DesignSystemDocument.defaultRelativePath,
                    token: "\(observation.check.rawValue)|\(observation.subject)",
                    message: observation.message,
                    locator: observation.subject,
                    evidence: observation.evidence,
                    severity: observation.severity,
                    extraLimitations: observation.limitations
                ))
            }
        }
        return RuleResult(
            outcome: findings.isEmpty ? .passed : .findings,
            findings: findings,
            summary: relevant.map(\.summary).joined(separator: "; "),
            limitations: evidence.unreadable.map { "not read: \($0)" },
            inspectedPaths: evidence.inspectedPaths
        )
    }
}

/// Reports visual evidence a design system names and does not have, or has and
/// is internally inconsistent.
///
/// This is the rule that stops a missing screenshot record reading as a pass.
public struct DesignEvidenceIntegrityRule: SentinelRule {
    public init() {}

    public static let descriptor = RuleDescriptor(
        id: "design.missing-evidence",
        version: 1,
        title: "Declared visual evidence is missing or inconsistent",
        description: """
        Checks that each screenshot evidence record .apex/design.json names \
        exists, is within the project, parses, and is internally consistent: a \
        positive viewport and density, a build revision, a well-formed digest, \
        masked regions inside the viewport, and no two captures sharing an id. A \
        record the document names and APEX could not read is reported; it is \
        never treated as absent.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .medium,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json naming at least one visual evidence record",
        limitations: [
            "This validates metadata. APEX captured nothing, decoded no image and compared no pixels.",
            "A consistent record is not a good screenshot, and a pixel-identical capture is not evidence of good design.",
        ],
        remediation: """
        Produce the record from the platform's own capture mechanism, or remove \
        the path from .apex/design.json. Do not hand-write a capture record: a \
        record that claims a capture nobody took is worse than none.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/visual-regression.md"]
    )

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = DesignEvidence.shared(context: context)
        if let problem = evidence.problem { return outcomeForMissingEvidence(problem) }
        guard let document = evidence.document else {
            return .notApplicable("the design system produced nothing to examine")
        }
        guard !document.visualEvidence.isEmpty else {
            return .notApplicable("the design system names no visual evidence record")
        }
        var findings: [Finding] = []
        for detail in evidence.unreadable {
            findings.append(finding(
                context: context,
                path: DesignSystemDocument.defaultRelativePath,
                token: "evidence|\(detail)",
                message: "declared visual evidence was not read: \(detail)",
                locator: detail
            ))
        }
        guard let report = evidence.report(checks: [.visualEvidence]),
              let evaluation = report.evaluations.first(where: { $0.check == .visualEvidence }) else {
            return RuleResult(
                outcome: .notExecuted,
                findings: findings,
                summary: "\(document.visualEvidence.count) evidence records are declared and none was loaded",
                limitations: ["Missing evidence is not a pass."],
                inspectedPaths: evidence.inspectedPaths
            )
        }
        for observation in evaluation.defects {
            findings.append(finding(
                context: context,
                path: observation.source ?? DesignSystemDocument.defaultRelativePath,
                token: "evidence|\(observation.subject)",
                message: observation.message,
                locator: observation.subject,
                severity: observation.severity,
                extraLimitations: observation.limitations
            ))
        }
        if evaluation.outcome == .notExecuted {
            return RuleResult(
                outcome: .notExecuted,
                findings: findings,
                summary: evaluation.summary,
                limitations: evaluation.limitations,
                inspectedPaths: evidence.inspectedPaths
            )
        }
        return RuleResult(
            outcome: findings.isEmpty ? .passed : .findings,
            findings: findings,
            summary: evaluation.summary,
            inspectedPaths: evidence.inspectedPaths
        )
    }
}

/// The design rules this build ships. Composed into the engine by the CLI,
/// which is the one place that knows every module in the build.
public enum DesignSentinelRules {
    public static let all: [any SentinelRule] = [
        DesignTokenIntegrityRule(),
        DesignContrastRule(),
        DesignComponentContractRule(),
        DesignPlatformUnitRule(),
        DesignEvidenceIntegrityRule(),
    ]
}
