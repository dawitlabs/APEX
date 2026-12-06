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

/// What one design rule is: a descriptor, and the check whose defects it
/// reports.
///
/// One rule per check, not one rule over several, because a rule's remediation
/// is part of its descriptor: a flow finding under a component rule would print
/// "declare the missing state's tokens", which is advice about something else.
/// The evaluation is written once, below, and each rule supplies only what it
/// is about.
public protocol DesignRuleSpec: Sendable {
    static var descriptor: RuleDescriptor { get }
    /// The check this rule reports. The auditor runs this one and skips the
    /// rest, so an audit filtered to one rule does only that rule's work.
    static var check: DesignCheckID { get }
}

/// The one evaluation body every design rule uses.
public struct DesignCheckRule<Spec: DesignRuleSpec>: SentinelRule {
    public init() {}

    public static var descriptor: RuleDescriptor { Spec.descriptor }

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = DesignEvidence.shared(context: context)
        if let problem = evidence.problem { return outcomeForMissingEvidence(problem) }
        guard let report = evidence.report(checks: [Spec.check]),
              let evaluation = report.evaluations.first(where: { $0.check == Spec.check }) else {
            return .notApplicable("the design system produced nothing for \(Spec.check.rawValue) to examine")
        }

        var findings: [Finding] = []
        for observation in evaluation.defects {
            findings.append(finding(
                context: context,
                path: observation.source ?? DesignSystemDocument.defaultRelativePath,
                // The message is folded in, because one subject can carry
                // several distinct defects in one check: an icon declaring no
                // accessibility label and naming an unresolved size token are
                // two findings about `icon.x`, and a fingerprint over the
                // subject alone would make baselining the first accept the
                // second in silence. The price is that rewording a message
                // retires that baseline entry, which is the safer direction.
                token: "\(observation.check.rawValue)|\(observation.subject)|\(FindingFingerprint.hash(observation.message))",
                message: observation.message,
                locator: observation.subject,
                evidence: observation.evidence,
                severity: observation.severity,
                extraLimitations: observation.limitations
            ))
        }
        let unreadable = evidence.unreadable.map { "not read: \($0)" }

        // The auditor's outcome is already the right one: a check that found
        // nothing to look at is not_applicable there and here, and a check that
        // did not run is not_executed in both places. The only thing this
        // translates is an unreadable token document, which makes any clean
        // result inconclusive.
        var outcome = evaluation.outcome
        if !unreadable.isEmpty, outcome == .passed {
            outcome = .inconclusive
        }
        if outcome == .findings, findings.isEmpty {
            // The check produced observations only. An observation is a note
            // about a declared policy, not a finding: reporting it as one would
            // make the distinction meaningless.
            outcome = .passed
        }
        return RuleResult(
            outcome: outcome,
            findings: findings,
            summary: evaluation.summary,
            limitations: unreadable + evaluation.limitations,
            inspectedPaths: evidence.inspectedPaths
        )
    }
}

// MARK: the rules

private let tokenReferences = [
    "Documentation/design/token-schema.md",
    "https://www.designtokens.org/tr/2025.10/",
]

public enum UnresolvedTokenSpec: DesignRuleSpec {
    public static let check = DesignCheckID.tokenResolution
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
        from. A token the owner declared and APEX could not resolve is a defect \
        in the document, not a judgement about the design.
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
        references: tokenReferences
    )
}

public enum BrandTokenSpec: DesignRuleSpec {
    public static let check = DesignCheckID.brandProtection
    public static let descriptor = RuleDescriptor(
        id: "design.brand-token",
        version: 1,
        title: "A protected brand token is missing",
        description: """
        Checks that every token the brand identity lists as protected resolves, \
        in the base theme and in each declared theme. A theme that changes a \
        protected token's value is recorded as an observation rather than a \
        finding: an increased-contrast or dark theme has to change some of them.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring a brand identity with at least one protected token",
        limitations: [
            "Brand preservation beyond token identity — whether the result still looks like the brand — is a judgement and is not evaluated here.",
        ],
        remediation: """
        Restore the token, or take it off protectedTokens if it was deliberately \
        retired. A protected token that no longer exists is a brand decision \
        nobody recorded.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/design-system.md"]
    )
}

public enum ContrastViolationSpec: DesignRuleSpec {
    public static let check = DesignCheckID.colorContrast
    public static let descriptor = RuleDescriptor(
        id: "design.contrast-violation",
        version: 1,
        title: "A declared colour pair is below its declared contrast standard",
        description: """
        Resolves each colour pair .apex/design.json declares, in the base theme \
        and in every theme the pair names, computes the WCAG 2.2 relative \
        luminance contrast ratio and compares it with the threshold the declared \
        standard gives. Reports the pairs below it, and the pairs that could not \
        be evaluated at all: a translucent background, a font size in a unit \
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
}

public enum TypographyContractSpec: DesignRuleSpec {
    public static let check = DesignCheckID.typographyContracts
    public static let descriptor = RuleDescriptor(
        id: "design.typography-contract",
        version: 1,
        title: "A typography contract is not satisfied by its token",
        description: """
        Checks each typography contract against the token it names: that the \
        token exists and is a typography token, that its font size is in the \
        unit the contract requires, that its line height is inside the declared \
        bounds, and that a role declared to scale with the user's text size is \
        in a unit that can.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring at least one typography contract",
        limitations: [
            "A valid typography token is not readable text. Rendered line length, hyphenation, the font's actual metrics, localized expansion and the font being installed at all are outside a token file.",
            "APEX does not check that a declared family exists on any device, and Dynamic Type cannot be established from a point value: on Apple platforms scaling is a property of the text style the view uses.",
        ],
        remediation: """
        Change the token, or change the contract. APEX ships no type scale and \
        prescribes no line height: every bound reported here is one this project \
        declared for itself.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/typography.md"]
    )
}

public enum IncompatibleUnitSpec: DesignRuleSpec {
    public static let check = DesignCheckID.platformUnits
    public static let descriptor = RuleDescriptor(
        id: "design.incompatible-unit",
        version: 1,
        title: "A declared dimension is in another platform's unit",
        description: """
        Reports a contract for one platform whose dimension token is written in \
        another platform's unit. Apple points, Android dp, Android sp and CSS \
        pixels are four different quantities; APEX converts between none of \
        them, so a contract that mixes them is comparing numbers that do not \
        mean the same thing.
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
}

public enum TouchTargetSpec: DesignRuleSpec {
    public static let check = DesignCheckID.touchTargets
    public static let descriptor = RuleDescriptor(
        id: "design.touch-target",
        version: 1,
        title: "A declared touch target is below its declared standard",
        description: """
        Resolves the size tokens each declared touch target names and compares \
        them with the minimum its declared standard gives: Apple's 44 pt, \
        Material's 48 dp, WCAG 2.2's 24 or 44 CSS pixels, or a figure the \
        project states itself. A target sized in a unit no standard is written \
        in is reported as unevaluable rather than converted.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .derived,
        requiredEvidence: ".apex/design.json declaring at least one touch target whose size tokens resolve",
        limitations: [
            "A declared size is not a hit area: a view's gesture region, its insets and anything overlapping it decide what a finger can reach, and none of that is in a token file.",
            "Apple, Material and WCAG state their minima in units that do not convert. APEX compares each declaration only against the standard it names.",
        ],
        remediation: """
        Enlarge the size tokens, or enlarge the hit area in the view without \
        changing the visual size — which is the usual answer, and is not \
        something a token file can record.
        """,
        requiresConfiguration: true,
        references: [
            "https://www.w3.org/TR/WCAG22/#target-size-minimum",
            "Documentation/design/layout.md",
        ]
    )
}

public enum LayoutPolicySpec: DesignRuleSpec {
    public static let check = DesignCheckID.spacingRhythm
    public static let descriptor = RuleDescriptor(
        id: "design.layout-policy",
        version: 1,
        title: "A required layout token is missing, or a spacing token cannot be compared with the declared rhythm",
        description: """
        Checks the layout policy: that every token the project lists as a \
        required inset resolves, and that each spacing token is in the same unit \
        as the declared rhythm's step. A spacing token off the grid is an \
        observation rather than a finding — a deliberate optical correction is \
        off-grid on purpose — so this rule reports only the missing tokens and \
        the unit mismatches.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring a spacing rhythm or a required inset token",
        limitations: [
            "Alignment, density, visual hierarchy and whether a layout actually breathes are not computable from spacing tokens. Overflow and clipping need rendered geometry, which APEX does not have.",
            "APEX requires no grid. A four-point and an eight-point system are both correct, and so is neither.",
        ],
        remediation: """
        Declare the missing token, or take it off requiredInsetTokens. For a unit \
        mismatch, write the token in the rhythm's unit: a dp spacing token cannot \
        be a multiple of a point step.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/layout.md"]
    )
}

public enum IconReferenceSpec: DesignRuleSpec {
    public static let check = DesignCheckID.iconRegistry
    public static let descriptor = RuleDescriptor(
        id: "design.icon-reference",
        version: 1,
        title: "An icon reference or declaration is incomplete",
        description: """
        Reports a component state showing an icon the registry does not declare, \
        an icon declaring no accessibility label at all, and an icon naming an \
        optical-size or stroke-width token that does not resolve. A platform with \
        no symbol name declared is an observation, not a finding: APEX ships no \
        symbol inventory.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring an icon registry or a component that references an icon",
        limitations: [
            "Declared stroke widths being equal is not optical consistency, and differing widths are not inconsistency: optical weight depends on the drawing.",
            "APEX does not know whether a named SF Symbol or Material Symbol exists: availability depends on the OS version, and a guessed table would be wrong on some device.",
        ],
        remediation: """
        Add the icon to the registry, or change the reference. An icon that \
        carries meaning needs an accessibility label; a decorative one is \
        declared with an empty label rather than none, so that the decision is \
        recorded.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/iconography.md"]
    )
}

public enum ComponentContractSpec: DesignRuleSpec {
    public static let check = DesignCheckID.componentStates
    public static let descriptor = RuleDescriptor(
        id: "design.component-contract",
        version: 1,
        title: "A component does not declare a state it requires",
        description: """
        Reads the component contracts in .apex/design.json and reports each \
        required state with no declaration, each state slot naming a token that \
        does not resolve, and each motion slot naming a token that is not a \
        duration. Only the states a contract lists as required are checked: a \
        card with no pressed state is not a defect.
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
}

public enum FlowContractSpec: DesignRuleSpec {
    public static let check = DesignCheckID.flowGraphs
    public static let descriptor = RuleDescriptor(
        id: "design.flow-contract",
        version: 1,
        title: "A declared flow names a destination it does not declare, or lacks a recovery path it requires",
        description: """
        Checks each declared flow graph: that every entry point, transition and \
        back destination names a declared destination, that every declared \
        destination can be reached from an entry point, and that the destination \
        kinds the flow says it requires are present.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring at least one flow contract",
        limitations: [
            "A connected graph is not an intuitive application. Discoverability, cognitive load and task completion need users.",
            "This graph is what the owner declared, not what the application does. APEX did not read the navigation code.",
        ],
        remediation: """
        Declare the destination the flow names, remove the dangling reference, or \
        add the recovery path the flow requires. A required kind the flow does \
        not have is usually a screen nobody designed: an offline state, a \
        failure, a confirmation.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/ux-flows.md"]
    )
}

public enum MotionPolicySpec: DesignRuleSpec {
    public static let check = DesignCheckID.motionPolicy
    public static let descriptor = RuleDescriptor(
        id: "design.motion-policy",
        version: 1,
        title: "A motion declaration names the wrong kind of token, or exceeds its own nominal limit",
        description: """
        Checks each motion declaration: that its duration token resolves and is \
        a duration, that its easing token is a cubic Bezier, and that the \
        nominal duration is inside the maximum the declaration sets for itself.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .medium,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/design.json declaring at least one motion declaration",
        limitations: [
            "Nominal, not measured: a duration token is the number in the file, not the time an animation took on a device. A measured figure comes from an ApexExperience trace.",
            "No verdict here is about smoothness. A dropped frame is not visible in a duration token, and APEX ships no rule that a frame over any threshold was dropped.",
        ],
        remediation: """
        Point the declaration at a duration token, or raise its own maximum. APEX \
        prescribes no duration and no spring: one animation curve for every \
        interface is a worse default than none.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/motion.md"]
    )
}

public enum MissingEvidenceSpec: DesignRuleSpec {
    public static let check = DesignCheckID.visualEvidence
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
        the path from .apex/design.json. Do not hand-write a capture record: one \
        that claims a capture nobody took is worse than none.
        """,
        requiresConfiguration: true,
        references: ["Documentation/design/visual-regression.md"]
    )
}

/// The design rules this build ships. Composed into the engine by the CLI,
/// which is the one place that knows every module in the build.
public enum DesignSentinelRules {
    public static let all: [any SentinelRule] = [
        DesignCheckRule<UnresolvedTokenSpec>(),
        DesignCheckRule<BrandTokenSpec>(),
        DesignCheckRule<ContrastViolationSpec>(),
        DesignCheckRule<TypographyContractSpec>(),
        DesignCheckRule<IncompatibleUnitSpec>(),
        DesignCheckRule<TouchTargetSpec>(),
        DesignCheckRule<LayoutPolicySpec>(),
        DesignCheckRule<IconReferenceSpec>(),
        DesignCheckRule<ComponentContractSpec>(),
        DesignCheckRule<FlowContractSpec>(),
        DesignCheckRule<MotionPolicySpec>(),
        DesignCheckRule<MissingEvidenceSpec>(),
    ]
}
