import ApexCore
import ApexExperience
import ApexSentinel
import Foundation

/// The design checks this build evaluates.
///
/// Each one is named so that a report can say which ran and which did not, and
/// so that `apex design audit --check` can select one. The list is closed: a
/// check nobody can act on is not worth a line in the report.
public enum DesignCheckID: String, Codable, Sendable, CaseIterable {
    case tokenResolution = "design.tokens.resolution"
    case brandProtection = "design.brand.protected-tokens"
    case colorContrast = "design.color.contrast"
    case typographyContracts = "design.typography.contracts"
    case platformUnits = "design.units.platform"
    case spacingRhythm = "design.layout.rhythm"
    case touchTargets = "design.layout.touch-targets"
    case iconRegistry = "design.icons.registry"
    case componentStates = "design.components.states"
    case flowGraphs = "design.flows.graph"
    case motionPolicy = "design.motion.policy"
    case visualEvidence = "design.evidence.visual"

    public var title: String {
        switch self {
        case .tokenResolution: return "Token resolution"
        case .brandProtection: return "Protected brand tokens"
        case .colorContrast: return "Declared colour-pair contrast"
        case .typographyContracts: return "Typography contracts"
        case .platformUnits: return "Platform unit compatibility"
        case .spacingRhythm: return "Spacing rhythm"
        case .touchTargets: return "Declared touch targets"
        case .iconRegistry: return "Icon registry and references"
        case .componentStates: return "Required component states"
        case .flowGraphs: return "Declared flow graphs"
        case .motionPolicy: return "Declared motion policy"
        case .visualEvidence: return "Visual evidence records"
        }
    }

    public static func parse(_ raw: String) throws -> DesignCheckID {
        let normalized = raw.hasPrefix("design.") ? raw : "design." + raw
        guard let check = DesignCheckID(rawValue: normalized) else {
            throw ApexError.invalidArgument(
                "unknown design check '\(raw)'. Available: \(DesignCheckID.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return check
    }
}

/// Whether an observation is a defect or a policy note.
///
/// The distinction is the whole reason this type exists. A token that does not
/// resolve is a defect: something references a value that is not there. A
/// spacing token off the declared grid is an observation: a six-point optical
/// correction on a four-point grid is a decision, not a bug, and a tool that
/// called it a failure would teach its owner to stop reading the report.
public enum DesignObservationKind: String, Codable, Sendable, CaseIterable {
    case defect
    case observation
}

/// One thing the design audit found.
public struct DesignObservation: Codable, Sendable, Equatable {
    public var check: DesignCheckID
    public var kind: DesignObservationKind
    public var severity: FindingSeverity
    /// What it is about: a token id, a component id, a pair id.
    public var subject: String
    public var message: String
    /// The figures behind the message, when there are any.
    public var evidence: String?
    /// Where the subject was declared.
    public var source: String?
    public var limitations: [String]

    public init(
        check: DesignCheckID,
        kind: DesignObservationKind,
        severity: FindingSeverity,
        subject: String,
        message: String,
        evidence: String? = nil,
        source: String? = nil,
        limitations: [String] = []
    ) {
        self.check = check
        self.kind = kind
        self.severity = severity
        self.subject = subject
        self.message = message
        self.evidence = evidence
        self.source = source
        self.limitations = limitations
    }
}

/// What one check established.
///
/// The outcome type is `ApexSentinel.RuleOutcome`, not a new one: the seven
/// states a rule can be in are exactly the seven a design check can be in, and
/// a second enum would be a second place for `not_executed` to be rounded up
/// to a pass.
public struct DesignEvaluation: Codable, Sendable, Equatable {
    public var check: DesignCheckID
    public var outcome: RuleOutcome
    public var summary: String
    public var observations: [DesignObservation]
    public var limitations: [String]
    /// How many subjects the check actually looked at, so `passed` over zero
    /// subjects cannot be mistaken for coverage.
    public var inspectedCount: Int

    public init(
        check: DesignCheckID,
        outcome: RuleOutcome,
        summary: String,
        observations: [DesignObservation] = [],
        limitations: [String] = [],
        inspectedCount: Int = 0
    ) {
        self.check = check
        self.outcome = outcome
        self.summary = summary
        self.observations = observations
        self.limitations = limitations
        self.inspectedCount = inspectedCount
    }

    public var defects: [DesignObservation] { observations.filter { $0.kind == .defect } }
}

/// The whole design audit.
public struct DesignAuditReport: Codable, Sendable, Equatable {
    public var systemID: String
    /// Where this report came from: project, revision, inputs, policy, the
    /// producer and whether the run finished.
    ///
    /// Written by the CLI after the engine has produced the report, because
    /// the identity of the inputs needs a SHA-256 and no engine here may spawn
    /// the tool that computes one. Absent on a report written by an APEX older
    /// than this field, and a reader classifies that as legacy evidence rather
    /// than filling the fields in from whatever it is being compared against
    /// ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
    public var evidence: EvidenceEnvelope?
    public var systemName: String
    public var systemVersion: String
    public var evaluations: [DesignEvaluation]
    /// The base resolution, so a reader can see what the checks were run over.
    public var resolution: TokenResolutionSummary
    public var themeResolutions: [TokenResolutionSummary]
    public var limitations: [String]

    public init(
        systemID: String,
        systemName: String,
        systemVersion: String,
        evaluations: [DesignEvaluation],
        resolution: TokenResolutionSummary,
        themeResolutions: [TokenResolutionSummary] = [],
        limitations: [String] = []
    ) {
        self.systemID = systemID
        self.systemName = systemName
        self.systemVersion = systemVersion
        self.evaluations = evaluations
        self.resolution = resolution
        self.themeResolutions = themeResolutions
        self.limitations = limitations
    }

    public var defects: [DesignObservation] {
        evaluations.flatMap(\.defects)
    }

    public var observations: [DesignObservation] {
        evaluations.flatMap { $0.observations.filter { $0.kind == .observation } }
    }

    /// Checks that did not complete, which is what stops this report being read
    /// as a clean design system.
    public var incomplete: [DesignEvaluation] {
        evaluations.filter { $0.outcome.isIncomplete }
    }

    /// A defect fails. An observation never does: it is a note about a policy
    /// the owner chose, and failing a build on one would make the distinction
    /// meaningless. An incomplete check does not fail here either — the gate
    /// for that is a mandatory Sentinel rule, which is where a project states
    /// what it insists on.
    public var exitCode: ApexExitCode {
        defects.isEmpty ? .success : .verificationFailed
    }
}

/// A resolution reduced to its counts, for the audit report.
public struct TokenResolutionSummary: Codable, Sendable, Equatable {
    public var theme: String?
    public var platform: DesignPlatform?
    public var outcome: ResolutionOutcome
    public var declaredCount: Int
    public var resolvedCount: Int
    public var aliasCount: Int
    public var errorCount: Int

    public init(_ resolution: TokenResolution) {
        theme = resolution.theme
        platform = resolution.platform
        outcome = resolution.outcome
        declaredCount = resolution.declaredCount
        resolvedCount = resolution.tokens.count
        aliasCount = resolution.aliasCount
        errorCount = resolution.diagnostics.count(where: \.isError)
    }
}

/// Evaluates a design system against what it declares about itself.
///
/// Nothing here renders, measures or opens an image. Every verdict is about a
/// declaration, and the report says so once at the top and again on every
/// evaluation that could be mistaken for more.
public struct DesignAuditor: Sendable {
    public let document: DesignSystemDocument
    public let base: TokenResolution
    /// One resolution per declared theme, keyed by theme id.
    public let themed: [String: TokenResolution]
    /// Evidence records the caller read. The auditor has no file reader of its
    /// own, so a document that names records and supplies none reports
    /// `not_executed` rather than a pass.
    public let loadedEvidence: [ScreenshotEvidence]

    public init(
        document: DesignSystemDocument,
        base: TokenResolution,
        themed: [String: TokenResolution] = [:],
        loadedEvidence: [ScreenshotEvidence] = []
    ) {
        self.document = document
        self.base = base
        self.themed = themed
        self.loadedEvidence = loadedEvidence
    }

    public static let standingLimitations = [
        "Every verdict is about what .apex/design.json and the token documents declare. APEX rendered no screen, opened no image, ran no simulator and ran no assistive technology.",
        "A design system that passes every check here can still be hard to use: composition, hierarchy, density, iconographic consistency and perceived responsiveness are judgements, and Documentation/design/visual-review.md is the workflow for them.",
        "Absence of an observation is never a pass for a check reported not_applicable, skipped or not_executed.",
    ]

    public func audit(checks: Set<DesignCheckID> = Set(DesignCheckID.allCases)) -> DesignAuditReport {
        var evaluations: [DesignEvaluation] = []
        for check in DesignCheckID.allCases {
            guard checks.contains(check) else {
                evaluations.append(DesignEvaluation(
                    check: check,
                    outcome: .skipped,
                    summary: "not selected by this invocation"
                ))
                continue
            }
            evaluations.append(evaluate(check))
        }
        return DesignAuditReport(
            systemID: document.id,
            systemName: document.name,
            systemVersion: document.version,
            evaluations: evaluations,
            resolution: TokenResolutionSummary(base),
            themeResolutions: themed.keys.sorted().compactMap { themed[$0] }.map(TokenResolutionSummary.init),
            limitations: Self.standingLimitations
        )
    }

    func evaluate(_ check: DesignCheckID) -> DesignEvaluation {
        switch check {
        case .tokenResolution: return tokenResolution()
        case .brandProtection: return brandProtection()
        case .colorContrast: return colorContrast()
        case .typographyContracts: return typographyContracts()
        case .platformUnits: return platformUnits()
        case .spacingRhythm: return spacingRhythm()
        case .touchTargets: return touchTargets()
        case .iconRegistry: return iconRegistry()
        case .componentStates: return componentStates()
        case .flowGraphs: return flowGraphs()
        case .motionPolicy: return motionPolicy()
        case .visualEvidence: return visualEvidence()
        }
    }

    // MARK: tokens

    func tokenResolution() -> DesignEvaluation {
        let check = DesignCheckID.tokenResolution
        guard base.declaredCount > 0 else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no token document declared a token"
            )
        }
        var observations: [DesignObservation] = []
        for diagnostic in base.diagnostics where diagnostic.isError {
            observations.append(DesignObservation(
                check: check,
                kind: .defect,
                severity: diagnostic.code == .duplicateToken ? .medium : .high,
                subject: diagnostic.tokenID ?? diagnostic.pointer,
                message: "\(diagnostic.code.rawValue): \(diagnostic.message)",
                source: diagnostic.source
            ))
        }
        for (themeID, resolution) in themed.sorted(by: { $0.key < $1.key }) {
            for diagnostic in resolution.diagnostics where diagnostic.isError && !base.diagnostics.contains(diagnostic) {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: diagnostic.tokenID ?? diagnostic.pointer,
                    message: "in theme '\(themeID)': \(diagnostic.code.rawValue): \(diagnostic.message)",
                    source: diagnostic.source
                ))
            }
        }
        let outcome: RuleOutcome = observations.isEmpty ? .passed : .findings
        return DesignEvaluation(
            check: check,
            outcome: outcome,
            summary: observations.isEmpty
                ? "\(base.tokens.count) of \(base.declaredCount) tokens resolved, \(base.aliasCount) through an alias"
                : "\(observations.count) tokens did not resolve",
            observations: observations,
            limitations: [
                "A resolved value is the value the documents declare. Whether the application uses it is not knowable from a token file.",
            ],
            inspectedCount: base.declaredCount
        )
    }

    func brandProtection() -> DesignEvaluation {
        let check = DesignCheckID.brandProtection
        guard let brand = document.brand, !brand.protectedTokens.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no brand identity declares a protected token"
            )
        }
        var observations: [DesignObservation] = []
        for id in brand.protectedTokens.sorted() {
            guard let token = base.token(id: id) else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: id,
                    message: "declared a protected brand token but it does not resolve in the base theme"
                ))
                continue
            }
            for (themeID, resolution) in themed.sorted(by: { $0.key < $1.key }) {
                guard let themedToken = resolution.token(id: id) else {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: id,
                        message: "protected brand token does not resolve in theme '\(themeID)'"
                    ))
                    continue
                }
                guard themedToken.value != token.value else { continue }
                observations.append(DesignObservation(
                    check: check,
                    kind: .observation,
                    severity: .low,
                    subject: id,
                    message: "theme '\(themeID)' changes a protected brand token",
                    evidence: "base \(token.value.display), theme \(themedToken.value.display)",
                    limitations: [
                        "Overriding a brand token in a theme is often correct: an increased-contrast or dark theme has to. This is recorded so the change is visible, not because it is wrong.",
                    ]
                ))
            }
        }
        let defects = observations.contains { $0.kind == .defect }
        return DesignEvaluation(
            check: check,
            outcome: defects ? .findings : (observations.isEmpty ? .passed : .findings),
            summary: "\(tally(brand.protectedTokens.count, "protected token")) checked across \(tally(themed.count, "theme"))",
            observations: observations,
            limitations: [
                "Brand preservation beyond token identity — whether the result still looks like the brand — is a judgement and is not evaluated here.",
            ],
            inspectedCount: brand.protectedTokens.count
        )
    }

    // MARK: colour

    func colorContrast() -> DesignEvaluation {
        let check = DesignCheckID.colorContrast
        guard !document.colorPairs.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no colour pair declared. APEX does not pair tokens by itself: most combinations never appear together."
            )
        }
        var observations: [DesignObservation] = []
        var inspected = 0
        var text: [TextContrastRequirement] = []
        var nonText: [NonTextContrastRequirement] = []
        var pairThemes: [String: String] = [:]

        for pair in document.colorPairs.sorted(by: { $0.id < $1.id }) {
            let themeIDs = pair.themes.isEmpty ? [nil] : pair.themes.map { Optional($0) }
            for themeID in themeIDs {
                let resolution: TokenResolution?
                if let themeID {
                    resolution = themed[themeID]
                } else {
                    resolution = base
                }
                let requirementID = themeID.map { "\(pair.id)@\($0)" } ?? pair.id
                guard let resolution else {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .medium,
                        subject: requirementID,
                        message: "names theme '\(themeID ?? "")', which the design system does not declare"
                    ))
                    continue
                }
                guard let foreground = colorValue(pair.foregroundToken, in: resolution) else {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: requirementID,
                        message: "foreground token '\(pair.foregroundToken)' is not a resolved colour token\(themeID.map { " in theme '\($0)'" } ?? "")"
                    ))
                    continue
                }
                guard let background = colorValue(pair.backgroundToken, in: resolution) else {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: requirementID,
                        message: "background token '\(pair.backgroundToken)' is not a resolved colour token\(themeID.map { " in theme '\($0)'" } ?? "")"
                    ))
                    continue
                }
                inspected += 1
                pairThemes[requirementID] = themeID ?? "base"
                switch pair.purpose {
                case .text:
                    text.append(TextContrastRequirement(
                        id: requirementID,
                        description: pair.description,
                        foreground: foreground,
                        background: background,
                        fontSize: pair.fontSize,
                        fontSizeUnit: pair.fontSizeUnit,
                        bold: pair.bold,
                        standard: pair.standard
                    ))
                case .nonText:
                    nonText.append(NonTextContrastRequirement(
                        id: requirementID,
                        description: pair.description,
                        foreground: foreground,
                        background: background
                    ))
                }
            }
        }

        // The ratio, the threshold and the large-text determination all come
        // from ApexExperience. There is one contrast implementation in APEX and
        // this is a caller of it.
        let report = AccessibilityEvaluator.evaluate(
            AccessibilityPolicy(textContrast: text, nonTextContrast: nonText)
        )
        for evaluation in report.evaluations {
            switch evaluation.outcome {
            case .satisfied:
                continue
            case .violated:
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: evaluation.requirementID,
                    message: evaluation.summary,
                    evidence: ratioEvidence(evaluation),
                    limitations: evaluation.limitations
                ))
            case .unsupportedInput:
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: evaluation.requirementID,
                    message: evaluation.summary,
                    limitations: evaluation.limitations
                ))
            case .requiresNativeVerification:
                observations.append(DesignObservation(
                    check: check,
                    kind: .observation,
                    severity: .informational,
                    subject: evaluation.requirementID,
                    message: evaluation.summary,
                    limitations: evaluation.limitations
                ))
            }
        }

        let declaredPairs = document.colorPairs.count
        let outcome: RuleOutcome
        if observations.contains(where: { $0.kind == .defect }) {
            // A pair that could not be evaluated is itself a defect, so this
            // comes first: an audit where nothing was computable and everything
            // was reported is findings, not an inconclusive run.
            outcome = .findings
        } else if inspected == 0 {
            outcome = .inconclusive
        } else {
            outcome = .passed
        }
        return DesignEvaluation(
            check: check,
            outcome: outcome,
            summary: "\(tally(inspected, "declared pair")) evaluated from \(tally(declaredPairs, "declaration"))",
            observations: observations,
            limitations: report.limitations + [
                "A palette that satisfies every declared pair does not make the application WCAG-conformant: conformance is a property of rendered content, and most of an application's colour combinations are not in this list.",
            ],
            inspectedCount: inspected
        )
    }

    private func ratioEvidence(_ evaluation: AccessibilityEvaluation) -> String? {
        guard let observed = evaluation.observedValue else { return nil }
        guard let threshold = evaluation.threshold else {
            return "ratio \(DesignNumber.format(observed))"
        }
        return "ratio \(DesignNumber.format(observed)) against \(DesignNumber.format(threshold)) (\(evaluation.standardReference))"
    }

    /// The observed figure against its threshold, without naming what the
    /// figure is: the evaluation's own summary already says.
    private func figureEvidence(_ evaluation: AccessibilityEvaluation) -> String? {
        guard let observed = evaluation.observedValue else { return nil }
        guard let threshold = evaluation.threshold else { return DesignNumber.format(observed) }
        return "\(DesignNumber.format(observed)) against \(DesignNumber.format(threshold)) (\(evaluation.standardReference))"
    }

    private func colorValue(_ id: String, in resolution: TokenResolution) -> ColorValue? {
        guard let token = resolution.token(id: id) else { return nil }
        guard case .color(let value) = token.value else { return nil }
        return value
    }

    // MARK: typography

    func typographyContracts() -> DesignEvaluation {
        let check = DesignCheckID.typographyContracts
        guard !document.typography.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no typography contract declared. APEX prescribes no type scale."
            )
        }
        var observations: [DesignObservation] = []
        for contract in document.typography.sorted(by: { $0.id < $1.id }) {
            guard let token = base.token(id: contract.token) else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: contract.id,
                    message: "names token '\(contract.token)', which does not resolve"
                ))
                continue
            }
            guard case .typography(let typography) = token.value else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: contract.id,
                    message: "names token '\(contract.token)', which is \(token.type.rawValue), not typography"
                ))
                continue
            }
            if let required = contract.requiredFontSizeUnit, !typography.fontSize.unit.isComparable(with: required) {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: contract.id,
                    message: "requires \(required.rawValue) but the token's font size is in \(typography.fontSize.unit.rawValue)",
                    evidence: "\(typography.fontSize.description) on \(contract.platform.label)",
                    limitations: [
                        "APEX does not convert between these units: the conversion depends on a device scale factor a token file does not carry.",
                    ]
                ))
            }
            if let minimum = contract.minimumLineHeight, typography.lineHeight < minimum {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: contract.id,
                    message: "line height \(DesignNumber.format(typography.lineHeight)) is below the declared minimum \(DesignNumber.format(minimum))"
                ))
            }
            if let maximum = contract.maximumLineHeight, typography.lineHeight > maximum {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: contract.id,
                    message: "line height \(DesignNumber.format(typography.lineHeight)) is above the declared maximum \(DesignNumber.format(maximum))"
                ))
            }
            if let expected = contract.scalesWithUserTextSize {
                let unitScales = typography.fontSize.unit.scalesWithUserTextSize
                if expected, contract.platform == .android, !unitScales {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: contract.id,
                        message: "is declared to scale with the user's text size but its font size is in \(typography.fontSize.unit.rawValue); on Android only sp scales"
                    ))
                } else if !expected, unitScales {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .observation,
                        severity: .low,
                        subject: contract.id,
                        message: "is declared not to scale, but sp scales with the user's text-size setting"
                    ))
                } else if expected, contract.platform == .apple {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .observation,
                        severity: .informational,
                        subject: contract.id,
                        message: "Dynamic Type cannot be established from a point value: on Apple platforms scaling is a property of the text style the view uses",
                        limitations: [
                            "Whether this role scales needs the built application. The review scenario for it is in Documentation/design/typography.md.",
                        ]
                    ))
                }
            }
        }
        return DesignEvaluation(
            check: check,
            outcome: observations.contains(where: { $0.kind == .defect }) ? .findings : .passed,
            summary: "\(tally(document.typography.count, "typography contract")) evaluated",
            observations: observations,
            limitations: [
                "A valid typography token is not readable text. Rendered line length, hyphenation, the font's actual metrics, localized expansion and the font being installed at all are outside a token file.",
                "APEX does not check that a declared family exists on any device.",
            ],
            inspectedCount: document.typography.count
        )
    }

    // MARK: units

    func platformUnits() -> DesignEvaluation {
        let check = DesignCheckID.platformUnits
        guard !document.platforms.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "the design system declares no platform, so no unit expectation follows"
            )
        }
        var observations: [DesignObservation] = []
        var inspected = 0
        for contract in document.typography.sorted(by: { $0.id < $1.id }) {
            guard let token = base.token(id: contract.token) else { continue }
            for (slot, dimension) in token.value.dimensions {
                inspected += 1
                let unitPlatform = dimension.unit.platform
                guard unitPlatform != .portable, unitPlatform != contract.platform else { continue }
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: "\(contract.id)/\(token.id)\(slot.isEmpty ? "" : "." + slot)",
                    message: "a \(contract.platform.label) contract uses \(dimension.unit.rawValue), which is \(unitPlatform.label)",
                    evidence: dimension.description,
                    limitations: [
                        "Apple points, Android dp and Android sp are not interchangeable and APEX converts between none of them.",
                    ]
                ))
            }
        }
        for declaration in document.layout.touchTargets.sorted(by: { $0.id < $1.id }) {
            // A square target names the same token twice; reporting its unit
            // twice would be one defect counted two ways.
            var tokenIDs = [declaration.widthToken]
            if declaration.heightToken != declaration.widthToken { tokenIDs.append(declaration.heightToken) }
            for id in tokenIDs {
                guard let token = base.token(id: id), case .dimension(let dimension) = token.value else { continue }
                inspected += 1
                guard let standardUnit = declaration.standard.unit, touchUnit(dimension.unit) != standardUnit else { continue }
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: "\(declaration.id)/\(id)",
                    message: "is \(dimension.unit.rawValue) but \(declaration.standard.rawValue) is written in \(standardUnit.rawValue)",
                    evidence: dimension.description
                ))
            }
        }
        return DesignEvaluation(
            check: check,
            outcome: inspected == 0 ? .notApplicable : (observations.isEmpty ? .passed : .findings),
            summary: "\(tally(inspected, "dimension")) checked against the platform their contract declares",
            observations: observations,
            inspectedCount: inspected
        )
    }

    private func touchUnit(_ unit: DimensionUnit) -> TouchTargetUnit? {
        switch unit {
        case .points: return .iosPoints
        case .densityIndependentPixels: return .androidDensityIndependentPixels
        case .pixels: return .cssPixels
        case .scaledPixels, .rem: return nil
        }
    }

    // MARK: layout

    func spacingRhythm() -> DesignEvaluation {
        let check = DesignCheckID.spacingRhythm
        guard !document.layout.rhythms.isEmpty || !document.layout.requiredInsetTokens.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no spacing rhythm and no required inset token declared. APEX requires no grid: a four-point and an eight-point system are both correct, and so is neither."
            )
        }
        var observations: [DesignObservation] = []
        var inspected = 0
        for rhythm in document.layout.rhythms {
            guard rhythm.step.value > 0 else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: rhythm.tokenPrefix,
                    message: "declares a step of \(rhythm.step.description), which cannot divide anything"
                ))
                continue
            }
            let matching = base.tokens.filter { $0.id.hasPrefix(rhythm.tokenPrefix) }
            for token in matching {
                guard case .dimension(let dimension) = token.value else { continue }
                inspected += 1
                guard !rhythm.allowedExceptions.contains(token.id) else { continue }
                if !dimension.unit.isComparable(with: rhythm.step.unit) {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: token.id,
                        message: "is in \(dimension.unit.rawValue) but the rhythm's step is in \(rhythm.step.unit.rawValue), so the two cannot be compared",
                        evidence: "\(dimension.description) against a \(rhythm.step.description) step"
                    ))
                    continue
                }
                let multiple = dimension.value / rhythm.step.value
                guard abs(multiple - multiple.rounded()) > 1e-9 else { continue }
                observations.append(DesignObservation(
                    check: check,
                    kind: .observation,
                    severity: .low,
                    subject: token.id,
                    message: "is not a whole multiple of the declared \(rhythm.step.description) step",
                    evidence: "\(dimension.description) is \(DesignNumber.format(multiple)) steps",
                    limitations: [
                        "This is a policy observation, not a defect. A deliberate optical correction is off-grid on purpose; add the token to allowedExceptions to record that decision.",
                    ]
                ))
            }
        }
        for id in document.layout.requiredInsetTokens.sorted() {
            inspected += 1
            guard base.token(id: id) == nil else { continue }
            observations.append(DesignObservation(
                check: check,
                kind: .defect,
                severity: .high,
                subject: id,
                message: "is declared a required inset token but does not resolve"
            ))
        }
        return DesignEvaluation(
            check: check,
            outcome: inspected == 0 ? .notApplicable : (observations.contains(where: { $0.kind == .defect }) ? .findings : .passed),
            summary: "\(tally(inspected, "spacing and inset token")) checked",
            observations: observations,
            limitations: [
                "Alignment, density, visual hierarchy and whether a layout actually breathes are not computable from spacing tokens. Overflow and clipping need rendered geometry, which APEX does not have.",
            ],
            inspectedCount: inspected
        )
    }

    func touchTargets() -> DesignEvaluation {
        let check = DesignCheckID.touchTargets
        guard !document.layout.touchTargets.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no touch target declared"
            )
        }
        var observations: [DesignObservation] = []
        var requirements: [TouchTargetRequirement] = []
        for declaration in document.layout.touchTargets.sorted(by: { $0.id < $1.id }) {
            if let componentID = declaration.componentID, document.component(id: componentID) == nil {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: declaration.id,
                    message: "names component '\(componentID)', which the design system does not declare"
                ))
            }
            guard let width = dimensionValue(declaration.widthToken), let height = dimensionValue(declaration.heightToken) else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: declaration.id,
                    message: "names size tokens '\(declaration.widthToken)' and '\(declaration.heightToken)'; at least one does not resolve to a dimension"
                ))
                continue
            }
            guard width.unit.isComparable(with: height.unit) else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: declaration.id,
                    message: "declares a width in \(width.unit.rawValue) and a height in \(height.unit.rawValue)"
                ))
                continue
            }
            guard let unit = touchUnit(width.unit) else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: declaration.id,
                    message: "is sized in \(width.unit.rawValue), which is not a unit any touch-target standard is written in",
                    limitations: [
                        "sp carries the user's font scale and rem is relative to a root font size; neither is a hit-target size.",
                    ]
                ))
                continue
            }
            requirements.append(TouchTargetRequirement(
                id: declaration.id,
                width: width.value,
                height: height.value,
                unit: unit,
                standard: declaration.standard
            ))
        }
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy(touchTargets: requirements))
        for evaluation in report.evaluations where evaluation.outcome != .satisfied {
            observations.append(DesignObservation(
                check: check,
                kind: evaluation.outcome == .violated ? .defect : .observation,
                severity: evaluation.outcome == .violated ? .high : .low,
                subject: evaluation.requirementID,
                message: evaluation.summary,
                evidence: figureEvidence(evaluation),
                limitations: evaluation.limitations
            ))
        }
        return DesignEvaluation(
            check: check,
            outcome: requirements.isEmpty ? .inconclusive : (observations.contains(where: { $0.kind == .defect }) ? .findings : .passed),
            summary: "\(tally(requirements.count, "touch target")) evaluated from \(tally(document.layout.touchTargets.count, "declaration"))",
            observations: observations,
            limitations: report.limitations + [
                "A declared size is not a hit area: a view's gesture region, its insets and anything overlapping it decide what a finger can reach, and none of that is in a token file.",
            ],
            inspectedCount: document.layout.touchTargets.count
        )
    }

    private func dimensionValue(_ id: String) -> DimensionValue? {
        guard let token = base.token(id: id), case .dimension(let value) = token.value else { return nil }
        return value
    }

    // MARK: icons

    func iconRegistry() -> DesignEvaluation {
        let check = DesignCheckID.iconRegistry
        let referenced = document.components.flatMap { contract in contract.states.compactMap(\.icon) }
        guard !document.icons.isEmpty || !referenced.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no icon declared and none referenced"
            )
        }
        var observations: [DesignObservation] = []
        for contract in document.components.sorted(by: { $0.id < $1.id }) {
            for state in contract.states.sorted(by: { $0.state.rawValue < $1.state.rawValue }) {
                guard let semantic = state.icon else { continue }
                guard document.icon(semantic: semantic) == nil else { continue }
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: "\(contract.id)/\(state.state.rawValue)",
                    message: "shows icon '\(semantic)', which the registry does not declare"
                ))
            }
        }
        var strokeTokens: Set<String> = []
        for icon in document.icons.sorted(by: { $0.id < $1.id }) {
            if icon.accessibilityLabel == nil {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: icon.id,
                    message: "declares no accessibility label. An icon that carries meaning needs one; a decorative icon should be declared with an empty label rather than none."
                ))
            }
            for platform in document.platforms where icon.platformNames[platform.rawValue] == nil {
                observations.append(DesignObservation(
                    check: check,
                    kind: .observation,
                    severity: .low,
                    subject: icon.id,
                    message: "no \(platform.label) symbol name is declared for this icon",
                    limitations: [
                        "APEX ships no symbol inventory. Whether a given SF Symbol or Material Symbol exists depends on the OS version, and a guessed availability table would be wrong on some device.",
                    ]
                ))
            }
            for id in [icon.opticalSizeToken, icon.strokeWidthToken] {
                guard let id else { continue }
                guard base.token(id: id) != nil else {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: icon.id,
                        message: "names token '\(id)', which does not resolve"
                    ))
                    continue
                }
                if id == icon.strokeWidthToken { strokeTokens.insert(id) }
            }
        }
        if strokeTokens.count > 1 {
            observations.append(DesignObservation(
                check: check,
                kind: .observation,
                severity: .low,
                subject: "icons",
                message: "the registry declares \(strokeTokens.count) different stroke-width tokens",
                evidence: strokeTokens.sorted().joined(separator: ", "),
                limitations: [
                    "Declared stroke widths being equal is not optical consistency, and differing widths are not inconsistency: optical weight depends on the drawing. This needs the visual review in Documentation/design/iconography.md.",
                ]
            ))
        }
        return DesignEvaluation(
            check: check,
            outcome: observations.contains(where: { $0.kind == .defect }) ? .findings : .passed,
            summary: "\(tally(document.icons.count, "icon")) declared, \(Set(referenced).count) referenced by components",
            observations: observations,
            inspectedCount: document.icons.count
        )
    }

    // MARK: components

    func componentStates() -> DesignEvaluation {
        let check = DesignCheckID.componentStates
        guard !document.components.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no component contract declared"
            )
        }
        var observations: [DesignObservation] = []
        var inspected = 0
        for contract in document.components.sorted(by: { $0.id < $1.id }) {
            // Only the states this contract requires. A card with no pressed
            // state is not a defect; a button that requires one and does not
            // declare it is.
            for state in contract.requiredStates {
                inspected += 1
                guard contract.declaration(for: state) == nil else { continue }
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: contract.id,
                    message: "requires the '\(state.rawValue)' state but declares no tokens for it"
                ))
            }
            for declaration in contract.states.sorted(by: { $0.state.rawValue < $1.state.rawValue }) {
                for slot in declaration.tokens.keys.sorted() {
                    guard let id = declaration.tokens[slot] else { continue }
                    guard base.token(id: id) == nil else { continue }
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: "\(contract.id)/\(declaration.state.rawValue)/\(slot)",
                        message: "names token '\(id)', which does not resolve"
                    ))
                }
                guard let motionToken = declaration.motionToken else { continue }
                guard let token = base.token(id: motionToken) else {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: "\(contract.id)/\(declaration.state.rawValue)",
                        message: "names motion token '\(motionToken)', which does not resolve"
                    ))
                    continue
                }
                guard token.type != .duration else { continue }
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: "\(contract.id)/\(declaration.state.rawValue)",
                    message: "names motion token '\(motionToken)', which is \(token.type.rawValue), not duration"
                ))
            }
            if contract.stateOwnership == nil, contract.requiredStates.count > 1 {
                observations.append(DesignObservation(
                    check: check,
                    kind: .observation,
                    severity: .informational,
                    subject: contract.id,
                    message: "declares \(contract.requiredStates.count) required states but names no state owner",
                    limitations: [
                        "State owned in two places is a defect no token file shows. This is a prompt for the review, not a finding.",
                    ]
                ))
            }
        }
        return DesignEvaluation(
            check: check,
            outcome: observations.contains(where: { $0.kind == .defect }) ? .findings : .passed,
            summary: "\(tally(document.components.count, "component")), \(tally(inspected, "required state")) checked",
            observations: observations,
            limitations: [
                "A declared state is not an implemented state. Whether the built component renders it, announces it or can be reached by keyboard needs the application.",
            ],
            inspectedCount: inspected
        )
    }

    // MARK: flows

    func flowGraphs() -> DesignEvaluation {
        let check = DesignCheckID.flowGraphs
        guard !document.flows.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no flow contract declared"
            )
        }
        var observations: [DesignObservation] = []
        for flow in document.flows.sorted(by: { $0.id < $1.id }) {
            var ids: Set<String> = []
            for destination in flow.destinations { ids.insert(destination.id) }

            for entry in flow.entryPoints where !ids.contains(entry) {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: "\(flow.id)/\(entry)",
                    message: "is an entry point that names no declared destination"
                ))
            }
            for destination in flow.destinations.sorted(by: { $0.id < $1.id }) {
                for target in destination.transitions where !ids.contains(target) {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: "\(flow.id)/\(destination.id)",
                        message: "transitions to '\(target)', which the flow does not declare"
                    ))
                }
                if let back = destination.back, !ids.contains(back) {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: "\(flow.id)/\(destination.id)",
                        message: "declares back navigation to '\(back)', which the flow does not declare"
                    ))
                }
            }
            // Reachability from the declared entry points. A destination
            // nothing can reach is either dead or missing an edge, and both are
            // worth saying.
            var reached: Set<String> = []
            var queue = flow.entryPoints.filter { ids.contains($0) }
            while let next = queue.popLast() {
                guard reached.insert(next).inserted else { continue }
                guard let destination = flow.destinations.first(where: { $0.id == next }) else { continue }
                queue += destination.transitions.filter { ids.contains($0) }
                if let back = destination.back, ids.contains(back) { queue.append(back) }
            }
            if !flow.entryPoints.isEmpty {
                for destination in flow.destinations.sorted(by: { $0.id < $1.id }) where !reached.contains(destination.id) {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .medium,
                        subject: "\(flow.id)/\(destination.id)",
                        message: "is declared but cannot be reached from any entry point"
                    ))
                }
            }
            var kinds: Set<FlowDestinationKind> = []
            for destination in flow.destinations { kinds.insert(destination.kind) }
            for required in flow.requiredKinds where !kinds.contains(required) {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: flow.id,
                    message: "requires a destination of kind '\(required.rawValue)' and declares none"
                ))
            }
        }
        return DesignEvaluation(
            check: check,
            outcome: observations.isEmpty ? .passed : .findings,
            summary: "\(tally(document.flows.count, "flow")) checked for missing references, unreachable destinations and the recovery paths they require",
            observations: observations,
            limitations: [
                "A connected graph is not an intuitive application. Discoverability, cognitive load and task completion need users; the review guidance is in Documentation/design/ux-flows.md.",
                "This graph is what the owner declared, not what the application does. APEX did not read the navigation code.",
            ],
            inspectedCount: document.flows.count
        )
    }

    // MARK: motion

    func motionPolicy() -> DesignEvaluation {
        let check = DesignCheckID.motionPolicy
        guard !document.motion.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "no motion declaration. APEX prescribes no duration or spring: one animation curve for every interface is a worse default than none."
            )
        }
        var observations: [DesignObservation] = []
        for declaration in document.motion.sorted(by: { $0.id < $1.id }) {
            guard let token = base.token(id: declaration.durationToken) else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: declaration.id,
                    message: "names duration token '\(declaration.durationToken)', which does not resolve"
                ))
                continue
            }
            guard case .duration(let duration) = token.value else {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .high,
                    subject: declaration.id,
                    message: "names '\(declaration.durationToken)', which is \(token.type.rawValue), not duration"
                ))
                continue
            }
            if let maximum = declaration.maximumNominalMilliseconds, duration.milliseconds > maximum {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: declaration.id,
                    message: "declares a nominal \(DesignNumber.format(duration.milliseconds)) ms, over its own \(DesignNumber.format(maximum)) ms maximum",
                    evidence: duration.description,
                    limitations: [
                        "Nominal, not measured: this is the number in the token, not the time an animation took on a device. A measured figure comes from an ApexExperience trace.",
                    ]
                ))
            }
            if let easing = declaration.easingToken {
                if let easingToken = base.token(id: easing) {
                    if easingToken.type != .cubicBezier {
                        observations.append(DesignObservation(
                            check: check,
                            kind: .defect,
                            severity: .medium,
                            subject: declaration.id,
                            message: "names easing token '\(easing)', which is \(easingToken.type.rawValue), not cubicBezier"
                        ))
                    }
                } else {
                    observations.append(DesignObservation(
                        check: check,
                        kind: .defect,
                        severity: .high,
                        subject: declaration.id,
                        message: "names easing token '\(easing)', which does not resolve"
                    ))
                }
            }
            if declaration.respectsReducedMotion == nil {
                observations.append(DesignObservation(
                    check: check,
                    kind: .observation,
                    severity: .low,
                    subject: declaration.id,
                    message: "does not say whether it is suppressed under reduced motion",
                    limitations: [
                        "Either way this is a declaration. Whether the built application honours the setting needs the application.",
                    ]
                ))
            }
        }
        return DesignEvaluation(
            check: check,
            outcome: observations.contains(where: { $0.kind == .defect }) ? .findings : .passed,
            summary: "\(tally(document.motion.count, "motion declaration")) evaluated against their own nominal limits",
            observations: observations,
            limitations: [
                "No verdict here is about smoothness. A dropped frame is not visible in a duration token, and APEX ships no rule that a frame over any threshold was dropped.",
            ],
            inspectedCount: document.motion.count
        )
    }

    // MARK: visual evidence

    func visualEvidence() -> DesignEvaluation {
        let check = DesignCheckID.visualEvidence
        guard !document.visualEvidence.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notApplicable,
                summary: "the design system names no visual evidence record"
            )
        }
        guard !loadedEvidence.isEmpty else {
            return DesignEvaluation(
                check: check,
                outcome: .notExecuted,
                summary: "\(document.visualEvidence.count) evidence records are declared and none was loaded",
                limitations: [
                    "Missing evidence is not a pass. Run 'apex design compare' with the records, or remove them from .apex/design.json.",
                ]
            )
        }
        var observations: [DesignObservation] = []
        var captures = 0
        for record in loadedEvidence {
            captures += record.captures.count
            for problem in record.validate() {
                observations.append(DesignObservation(
                    check: check,
                    kind: .defect,
                    severity: .medium,
                    subject: problem.subject,
                    message: problem.message,
                    source: record.source
                ))
            }
        }
        return DesignEvaluation(
            check: check,
            outcome: observations.isEmpty ? .passed : .findings,
            summary: "\(tally(captures, "capture")) across \(tally(loadedEvidence.count, "record")) validated for internal consistency",
            observations: observations,
            limitations: [
                "This validates the metadata a capture declares. APEX captured nothing, and a pixel-identical screenshot is not evidence of good design.",
            ],
            inspectedCount: captures
        )
    }
}

/// "1 theme", "2 themes". A summary that says "1 themes" is read as carelessness
/// about the number too.
func tally(_ number: Int, _ singular: String, plural: String? = nil) -> String {
    "\(number) \(number == 1 ? singular : plural ?? singular + "s")"
}
