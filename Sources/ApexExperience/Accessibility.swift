import ApexCore
import Foundation

/// An sRGB colour with an alpha channel, each component in 0...1.
///
/// Decoded from either four numbers or a CSS-style hex string (`#RRGGBB` or
/// `#RRGGBBAA`). Nothing else: a named colour, a design-system token or a
/// gradient stop is not a colour APEX can evaluate, and guessing one would
/// produce a contrast figure for a colour nobody ships.
public struct ColorValue: Codable, Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    // Declared, not synthesized: this type writes both halves of its coding,
    // so the compiler generates no CodingKeys for it.
    enum CodingKeys: String, CodingKey {
        case red, green, blue, alpha
    }

    public init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           container.contains(.red) {
            red = try container.decode(Double.self, forKey: .red)
            green = try container.decode(Double.self, forKey: .green)
            blue = try container.decode(Double.self, forKey: .blue)
            alpha = try container.decodeIfPresent(Double.self, forKey: .alpha) ?? 1
            return
        }
        let single = try decoder.singleValueContainer()
        let text = try single.decode(String.self)
        guard let parsed = ColorValue.parseHex(text) else {
            throw DecodingError.dataCorruptedError(
                in: single,
                debugDescription: "'\(text)' is not #RRGGBB or #RRGGBBAA. APEX evaluates explicit sRGB values only."
            )
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(red, forKey: .red)
        try container.encode(green, forKey: .green)
        try container.encode(blue, forKey: .blue)
        try container.encode(alpha, forKey: .alpha)
    }

    public static func parseHex(_ raw: String) -> ColorValue? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text = String(text.dropFirst()) }
        // #rgb and #rgba are the shorthand CSS defines: each digit doubles, so
        // 'f' is 0xff and not 0xf0. Expanding here keeps one parser.
        if text.count == 3 || text.count == 4 {
            text = text.map { String(repeating: $0, count: 2) }.joined()
        }
        guard text.count == 6 || text.count == 8 else { return nil }
        var components: [Double] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            components.append(Double(byte) / 255)
            index = next
        }
        return ColorValue(
            red: components[0],
            green: components[1],
            blue: components[2],
            alpha: components.count == 4 ? components[3] : 1
        )
    }

    /// Every component in range and finite. An out-of-range component is
    /// rejected rather than clamped: a clamp would silently change the colour
    /// and report a contrast ratio for a different one.
    public var isWellFormed: Bool {
        let values = [red, green, blue, alpha]
        return values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }
    }

    public var isOpaque: Bool { alpha >= 1 }
}

/// Which published requirement a declaration is judged against. APEX ships no
/// threshold of its own.
public enum ContrastStandard: String, Codable, Sendable, CaseIterable {
    /// WCAG 2.2 SC 1.4.3 Contrast (Minimum), level AA: 4.5:1 for text,
    /// 3:1 for large-scale text.
    case wcag22AA = "wcag22_aa"
    /// WCAG 2.2 SC 1.4.6 Contrast (Enhanced), level AAA: 7:1 and 4.5:1.
    case wcag22AAA = "wcag22_aaa"
    /// WCAG 2.2 SC 1.4.11 Non-text Contrast, level AA: 3:1.
    case wcag22NonText = "wcag22_non_text"

    public var reference: String {
        switch self {
        case .wcag22AA: return "WCAG 2.2 SC 1.4.3 Contrast (Minimum), level AA"
        case .wcag22AAA: return "WCAG 2.2 SC 1.4.6 Contrast (Enhanced), level AAA"
        case .wcag22NonText: return "WCAG 2.2 SC 1.4.11 Non-text Contrast, level AA"
        }
    }
}

/// The unit a declared font size is in. WCAG's large-text rule is written in
/// CSS units, so it is applied only to those.
public enum FontSizeUnit: String, Codable, Sendable, CaseIterable {
    case cssPoints = "css_points"
    case cssPixels = "css_pixels"
    case iosPoints = "ios_points"
    case androidScaledPixels = "android_sp"

    /// Whether WCAG's 18pt / 14pt-bold threshold can be evaluated in this unit.
    var supportsLargeTextRule: Bool {
        self == .cssPoints || self == .cssPixels
    }
}

/// The result of one contrast computation, with the inputs it actually used.
public struct ContrastResult: Codable, Sendable, Equatable {
    public var ratio: Double?
    /// The foreground after compositing, where the declared foreground had
    /// alpha below 1.
    public var compositedForeground: ColorValue?
    public var foregroundLuminance: Double?
    public var backgroundLuminance: Double?
    public var limitations: [String]
    /// Set when no ratio could be computed, naming why.
    public var rejection: String?

    public init(
        ratio: Double? = nil,
        compositedForeground: ColorValue? = nil,
        foregroundLuminance: Double? = nil,
        backgroundLuminance: Double? = nil,
        limitations: [String] = [],
        rejection: String? = nil
    ) {
        self.ratio = ratio
        self.compositedForeground = compositedForeground
        self.foregroundLuminance = foregroundLuminance
        self.backgroundLuminance = backgroundLuminance
        self.limitations = limitations
        self.rejection = rejection
    }
}

/// WCAG relative luminance and contrast ratio, over explicit sRGB values.
public enum ContrastCalculator {
    /// The linearisation threshold.
    ///
    /// WCAG 2.0 printed 0.03928; WCAG 2.1 and 2.2 print 0.04045, which is the
    /// value the sRGB specification gives. The two differ only for an 8-bit
    /// channel value of exactly 10 (0.0392), where the resulting luminance
    /// differs by under 2e-6 and no contrast verdict in the AA or AAA bands
    /// can turn on it. APEX uses the current value and records which.
    static let linearisationThreshold = 0.04045

    public static let formulaReference =
        "WCAG 2.2 relative luminance, linearisation threshold \(linearisationThreshold), contrast ratio (L_lighter + 0.05) / (L_darker + 0.05)."

    static func linearise(_ component: Double) -> Double {
        if component <= linearisationThreshold { return component / 12.92 }
        return pow((component + 0.055) / 1.055, 2.4)
    }

    public static func relativeLuminance(_ color: ColorValue) -> Double {
        let red = linearise(color.red)
        let green = linearise(color.green)
        let blue = linearise(color.blue)
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// Source-over compositing of a translucent foreground onto an opaque
    /// background.
    static func composite(foreground: ColorValue, over background: ColorValue) -> ColorValue {
        let alpha = foreground.alpha
        let inverse = 1 - alpha
        return ColorValue(
            red: foreground.red * alpha + background.red * inverse,
            green: foreground.green * alpha + background.green * inverse,
            blue: foreground.blue * alpha + background.blue * inverse,
            alpha: 1
        )
    }

    /// The contrast ratio between two declared colours.
    ///
    /// A translucent foreground is composited onto the background, which is
    /// correct only when nothing else sits between them. A translucent
    /// background is refused outright: what is behind it decides the answer,
    /// and a trace does not say.
    public static func ratio(foreground: ColorValue, background: ColorValue) -> ContrastResult {
        guard foreground.isWellFormed else {
            return ContrastResult(rejection: "the foreground colour has a component outside 0...1 or not a finite number")
        }
        guard background.isWellFormed else {
            return ContrastResult(rejection: "the background colour has a component outside 0...1 or not a finite number")
        }
        guard background.isOpaque else {
            return ContrastResult(
                rejection: "the background colour has alpha \(background.alpha). What is behind it determines the composited colour, and the declaration does not say, so no ratio is computed"
            )
        }

        var limitations = [
            formulaReference,
            "Computed from two declared sRGB values. It is not the contrast of anything rendered: a gradient, an image, an overlay, a blur, a blend mode, a wide-gamut display or a dark-mode substitution behind these colours all change the answer and none of them is declared here.",
        ]
        var effectiveForeground = foreground
        if !foreground.isOpaque {
            effectiveForeground = composite(foreground: foreground, over: background)
            limitations.append(
                "The foreground's alpha of \(foreground.alpha) was composited source-over onto the declared background. That is the right answer only if nothing sits between them."
            )
        }

        let foregroundLuminance = relativeLuminance(effectiveForeground)
        let backgroundLuminance = relativeLuminance(background)
        let lighter = max(foregroundLuminance, backgroundLuminance)
        let darker = min(foregroundLuminance, backgroundLuminance)
        let ratio = (lighter + 0.05) / (darker + 0.05)

        return ContrastResult(
            ratio: ratio,
            compositedForeground: foreground.isOpaque ? nil : effectiveForeground,
            foregroundLuminance: foregroundLuminance,
            backgroundLuminance: backgroundLuminance,
            limitations: limitations
        )
    }
}

/// One declared text colour pair to be judged.
public struct TextContrastRequirement: Codable, Sendable, Equatable {
    public var id: String
    public var description: String?
    public var foreground: ColorValue
    public var background: ColorValue
    public var fontSize: Double?
    public var fontSizeUnit: FontSizeUnit?
    public var bold: Bool
    public var standard: ContrastStandard
    /// An explicit threshold, which overrides whatever the standard would
    /// derive. Needed wherever the declaration is in a platform unit the
    /// standard does not define.
    public var minimumRatio: Double?

    public init(
        id: String,
        description: String? = nil,
        foreground: ColorValue,
        background: ColorValue,
        fontSize: Double? = nil,
        fontSizeUnit: FontSizeUnit? = nil,
        bold: Bool = false,
        standard: ContrastStandard = .wcag22AA,
        minimumRatio: Double? = nil
    ) {
        self.id = id
        self.description = description
        self.foreground = foreground
        self.background = background
        self.fontSize = fontSize
        self.fontSizeUnit = fontSizeUnit
        self.bold = bold
        self.standard = standard
        self.minimumRatio = minimumRatio
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        foreground = try container.decode(ColorValue.self, forKey: .foreground)
        background = try container.decode(ColorValue.self, forKey: .background)
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize)
        fontSizeUnit = try container.decodeIfPresent(FontSizeUnit.self, forKey: .fontSizeUnit)
        bold = try container.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        standard = try container.decodeIfPresent(ContrastStandard.self, forKey: .standard) ?? .wcag22AA
        minimumRatio = try container.decodeIfPresent(Double.self, forKey: .minimumRatio)
    }

    /// Whether WCAG's large-scale-text allowance applies, and why.
    ///
    /// WCAG 2.2 defines large scale as at least 18 point, or 14 point bold.
    /// That is written in CSS units. A size declared in iOS points or Android
    /// scaled pixels is not evaluated against it: those units are not CSS
    /// points, the user's own text-size setting changes them at runtime, and
    /// the stricter normal-text threshold is the safe direction.
    func largeTextDetermination() -> (isLarge: Bool, note: String) {
        guard let fontSize, let fontSizeUnit else {
            return (false, "No font size was declared, so the normal-text threshold was applied.")
        }
        guard fontSizeUnit.supportsLargeTextRule else {
            return (
                false,
                "The size is declared in \(fontSizeUnit.rawValue), and WCAG's 18pt / 14pt-bold rule is defined in CSS units. The normal-text threshold was applied; state minimumRatio to judge it another way."
            )
        }
        let points = fontSizeUnit == .cssPixels ? fontSize * 0.75 : fontSize
        let threshold = bold ? 14.0 : 18.0
        if points >= threshold {
            return (
                true,
                "\(fontSize) \(fontSizeUnit.rawValue) is \(points) CSS points, at or above WCAG's \(threshold)-point large-scale threshold for \(bold ? "bold" : "regular") text."
            )
        }
        return (
            false,
            "\(fontSize) \(fontSizeUnit.rawValue) is \(points) CSS points, below WCAG's \(threshold)-point large-scale threshold for \(bold ? "bold" : "regular") text."
        )
    }

    func derivedThreshold() -> Double {
        if let minimumRatio { return minimumRatio }
        let large = largeTextDetermination().isLarge
        switch standard {
        case .wcag22AA: return large ? 3.0 : 4.5
        case .wcag22AAA: return large ? 4.5 : 7.0
        case .wcag22NonText: return 3.0
        }
    }
}

/// A declared non-text colour pair: a control boundary, a focus ring, a chart
/// series against its plot area.
public struct NonTextContrastRequirement: Codable, Sendable, Equatable {
    public var id: String
    public var description: String?
    public var foreground: ColorValue
    public var background: ColorValue
    public var minimumRatio: Double?

    public init(
        id: String,
        description: String? = nil,
        foreground: ColorValue,
        background: ColorValue,
        minimumRatio: Double? = nil
    ) {
        self.id = id
        self.description = description
        self.foreground = foreground
        self.background = background
        self.minimumRatio = minimumRatio
    }

    var threshold: Double { minimumRatio ?? 3.0 }
}

/// The unit a touch target's size is declared in. There is no conversion
/// between these: an iOS point, an Android density-independent pixel and a CSS
/// pixel are three different fractions of an inch, and a millimetre is a
/// physical length. Converting between them to satisfy one standard with
/// another's number is exactly the invention this type prevents.
public enum TouchTargetUnit: String, Codable, Sendable, CaseIterable {
    case iosPoints = "ios_points"
    case androidDensityIndependentPixels = "android_dp"
    case cssPixels = "css_pixels"
    case millimetres
}

/// Which published requirement a target is judged against.
public enum TouchTargetStandard: String, Codable, Sendable, CaseIterable {
    /// Apple's Human Interface Guidelines: a 44x44 point minimum hit target.
    case appleHIG = "apple_hig"
    /// Material Design's accessibility guidance: a 48x48 dp minimum.
    case materialDesign = "material_design"
    /// WCAG 2.2 SC 2.5.8 Target Size (Minimum), level AA: 24x24 CSS pixels.
    case wcag22Minimum = "wcag22_minimum"
    /// WCAG 2.2 SC 2.5.5 Target Size (Enhanced), level AAA: 44x44 CSS pixels.
    case wcag22Enhanced = "wcag22_enhanced"
    /// The owner states the figure and the unit. APEX ships no physical-size
    /// standard, so a target declared in millimetres must use this.
    case projectDeclared = "project_declared"

    /// The unit the standard's own figure is written in.
    public var unit: TouchTargetUnit? {
        switch self {
        case .appleHIG: return .iosPoints
        case .materialDesign: return .androidDensityIndependentPixels
        case .wcag22Minimum, .wcag22Enhanced: return .cssPixels
        case .projectDeclared: return nil
        }
    }

    public var minimum: Double? {
        switch self {
        case .appleHIG: return 44
        case .materialDesign: return 48
        case .wcag22Minimum: return 24
        case .wcag22Enhanced: return 44
        case .projectDeclared: return nil
        }
    }

    var reference: String {
        switch self {
        case .appleHIG: return "Apple Human Interface Guidelines, 44x44 pt minimum hit target"
        case .materialDesign: return "Material Design accessibility guidance, 48x48 dp minimum touch target"
        case .wcag22Minimum: return "WCAG 2.2 SC 2.5.8 Target Size (Minimum), level AA, 24x24 CSS pixels"
        case .wcag22Enhanced: return "WCAG 2.2 SC 2.5.5 Target Size (Enhanced), level AAA, 44x44 CSS pixels"
        case .projectDeclared: return "a figure this project declared"
        }
    }
}

public struct TouchTargetRequirement: Codable, Sendable, Equatable {
    public var id: String
    public var description: String?
    public var width: Double
    public var height: Double
    public var unit: TouchTargetUnit
    public var standard: TouchTargetStandard
    /// Required for `project_declared`, and an override elsewhere.
    public var minimum: Double?

    public init(
        id: String,
        description: String? = nil,
        width: Double,
        height: Double,
        unit: TouchTargetUnit,
        standard: TouchTargetStandard,
        minimum: Double? = nil
    ) {
        self.id = id
        self.description = description
        self.width = width
        self.height = height
        self.unit = unit
        self.standard = standard
        self.minimum = minimum
    }
}

/// An accessibility property that cannot be established without running the
/// platform's own assistive technology on a real build.
public enum NativeAccessibilityCapability: String, Codable, Sendable, CaseIterable {
    case screenReaderInteraction = "screen_reader_interaction"
    case semanticLabels = "semantic_labels"
    case accessibilityActions = "accessibility_actions"
    case focusRestoration = "focus_restoration"
    case dynamicTextSizing = "dynamic_text_sizing"
    case colourIndependence = "colour_independence"
    case keyboardAccess = "keyboard_access"
    case reducedMotionAlternative = "reduced_motion_alternative"
}

public enum AccessibilityPlatform: String, Codable, Sendable, CaseIterable {
    case apple
    case android
}

/// A workflow somebody has to run on a device, recorded so that it is visible
/// as unexecuted rather than absent.
///
/// APEX never reports one of these as satisfied. It has no VoiceOver, no
/// TalkBack, no Accessibility Inspector and no device, and source inspection
/// establishes none of them.
public struct NativeAccessibilityRequirement: Codable, Sendable, Equatable {
    public var id: String
    public var platform: AccessibilityPlatform
    public var capability: NativeAccessibilityCapability
    /// The steps a person performs, in their own words.
    public var workflow: String

    public init(
        id: String,
        platform: AccessibilityPlatform,
        capability: NativeAccessibilityCapability,
        workflow: String
    ) {
        self.id = id
        self.platform = platform
        self.capability = capability
        self.workflow = workflow
    }
}

public struct AccessibilityPolicy: Codable, Sendable, Equatable {
    public var textContrast: [TextContrastRequirement]
    public var nonTextContrast: [NonTextContrastRequirement]
    public var touchTargets: [TouchTargetRequirement]
    public var nativeVerification: [NativeAccessibilityRequirement]

    public init(
        textContrast: [TextContrastRequirement] = [],
        nonTextContrast: [NonTextContrastRequirement] = [],
        touchTargets: [TouchTargetRequirement] = [],
        nativeVerification: [NativeAccessibilityRequirement] = []
    ) {
        self.textContrast = textContrast
        self.nonTextContrast = nonTextContrast
        self.touchTargets = touchTargets
        self.nativeVerification = nativeVerification
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        textContrast = try container.decodeIfPresent([TextContrastRequirement].self, forKey: .textContrast) ?? []
        nonTextContrast = try container.decodeIfPresent(
            [NonTextContrastRequirement].self, forKey: .nonTextContrast
        ) ?? []
        touchTargets = try container.decodeIfPresent([TouchTargetRequirement].self, forKey: .touchTargets) ?? []
        nativeVerification = try container.decodeIfPresent(
            [NativeAccessibilityRequirement].self, forKey: .nativeVerification
        ) ?? []
    }

    public var isConfigured: Bool {
        !textContrast.isEmpty || !nonTextContrast.isEmpty || !touchTargets.isEmpty || !nativeVerification.isEmpty
    }

    public func validated() throws -> AccessibilityPolicy {
        var seen: Set<String> = []
        let allIDs = textContrast.map(\.id) + nonTextContrast.map(\.id)
            + touchTargets.map(\.id) + nativeVerification.map(\.id)
        for id in allIDs {
            guard !id.isEmpty else {
                throw ApexError.configurationInvalid(reason: "an accessibility requirement has an empty id")
            }
            guard seen.insert(id).inserted else {
                throw ApexError.configurationInvalid(reason: "two accessibility requirements share the id '\(id)'")
            }
        }
        for requirement in touchTargets where requirement.standard == .projectDeclared && requirement.minimum == nil {
            throw ApexError.configurationInvalid(
                reason: "touch target '\(requirement.id)' declares the project_declared standard but states no minimum. APEX ships no universal touch-target figure"
            )
        }
        for requirement in textContrast {
            if let ratio = requirement.minimumRatio, !(ratio.isFinite && ratio >= 1) {
                throw ApexError.configurationInvalid(
                    reason: "text contrast '\(requirement.id)': minimumRatio must be a finite number of at least 1"
                )
            }
        }
        return self
    }
}

/// What one accessibility requirement established.
public enum AccessibilityOutcome: String, Codable, Sendable, CaseIterable {
    case satisfied
    case violated
    /// The declaration cannot be evaluated: a translucent background, a unit
    /// the standard does not define, a non-finite number.
    case unsupportedInput = "unsupported_input"
    /// Cannot be established here at all, and the workflow to establish it is
    /// recorded. This is what every native requirement reports.
    case requiresNativeVerification = "requires_native_verification"

    public var isSatisfied: Bool { self == .satisfied }

    /// Outcomes that must stop anybody describing the policy as met.
    public var withholdsAssurance: Bool { self != .satisfied }
}

public struct AccessibilityEvaluation: Codable, Sendable, Equatable {
    public var requirementID: String
    public var kind: String
    public var outcome: AccessibilityOutcome
    public var summary: String
    public var observedValue: Double?
    public var threshold: Double?
    public var standardReference: String
    public var limitations: [String]

    public init(
        requirementID: String,
        kind: String,
        outcome: AccessibilityOutcome,
        summary: String,
        observedValue: Double? = nil,
        threshold: Double? = nil,
        standardReference: String,
        limitations: [String] = []
    ) {
        self.requirementID = requirementID
        self.kind = kind
        self.outcome = outcome
        self.summary = summary
        self.observedValue = observedValue
        self.threshold = threshold
        self.standardReference = standardReference
        self.limitations = limitations
    }
}

public struct AccessibilityReport: Codable, Sendable, Equatable {
    public var evaluations: [AccessibilityEvaluation]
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
    public var limitations: [String]

    public init(evaluations: [AccessibilityEvaluation], limitations: [String] = []) {
        self.evaluations = evaluations
        self.limitations = limitations
    }

    public var violations: [AccessibilityEvaluation] {
        evaluations.filter { $0.outcome == .violated }
    }

    public var unsupported: [AccessibilityEvaluation] {
        evaluations.filter { $0.outcome == .unsupportedInput }
    }

    public var awaitingNativeVerification: [AccessibilityEvaluation] {
        evaluations.filter { $0.outcome == .requiresNativeVerification }
    }

    /// A violated or unevaluable declaration fails. An unexecuted native
    /// workflow does not fail the command: it was never claimed, and failing on
    /// it would make the command unusable on every project that has one.
    public var exitCode: ApexExitCode {
        if evaluations.isEmpty { return .success }
        if !violations.isEmpty || !unsupported.isEmpty { return .verificationFailed }
        return .success
    }
}

public enum AccessibilityEvaluator {
    public static func evaluate(_ policy: AccessibilityPolicy) -> AccessibilityReport {
        var evaluations: [AccessibilityEvaluation] = []
        evaluations += policy.textContrast.map(evaluateText)
        evaluations += policy.nonTextContrast.map(evaluateNonText)
        evaluations += policy.touchTargets.map(evaluateTouchTarget)
        evaluations += policy.nativeVerification.map(evaluateNative)
        let ordered = evaluations.sorted { $0.requirementID < $1.requirementID }
        return AccessibilityReport(
            evaluations: ordered,
            limitations: [
                "Every verdict here is about declared values. APEX rendered nothing, inspected no screen and ran no assistive technology.",
                "Reduced motion, focus restoration, screen-reader interaction and colour independence are not computable from colour tokens. They are recorded as native workflows and reported as unexecuted.",
            ]
        )
    }

    private static func evaluateText(_ requirement: TextContrastRequirement) -> AccessibilityEvaluation {
        let result = ContrastCalculator.ratio(
            foreground: requirement.foreground,
            background: requirement.background
        )
        let determination = requirement.largeTextDetermination()
        let threshold = requirement.derivedThreshold()
        var limitations = result.limitations
        limitations.append(determination.note)
        if requirement.minimumRatio != nil {
            limitations.append("The threshold is the project's declared minimumRatio, not one derived from the standard.")
        }

        guard let ratio = result.ratio else {
            return AccessibilityEvaluation(
                requirementID: requirement.id,
                kind: "text_contrast",
                outcome: .unsupportedInput,
                summary: result.rejection ?? "no contrast ratio could be computed",
                threshold: threshold,
                standardReference: requirement.standard.reference,
                limitations: limitations
            )
        }
        let satisfied = ratio >= threshold
        let formatted = String(format: "%.2f", ratio)
        let thresholdText = String(format: "%.1f", threshold)
        return AccessibilityEvaluation(
            requirementID: requirement.id,
            kind: "text_contrast",
            outcome: satisfied ? .satisfied : .violated,
            summary: satisfied
                ? "contrast \(formatted):1 meets the \(thresholdText):1 requirement"
                : "contrast \(formatted):1 is below the \(thresholdText):1 requirement",
            observedValue: ratio,
            threshold: threshold,
            standardReference: requirement.standard.reference,
            limitations: limitations
        )
    }

    private static func evaluateNonText(_ requirement: NonTextContrastRequirement) -> AccessibilityEvaluation {
        let result = ContrastCalculator.ratio(
            foreground: requirement.foreground,
            background: requirement.background
        )
        let threshold = requirement.threshold
        guard let ratio = result.ratio else {
            return AccessibilityEvaluation(
                requirementID: requirement.id,
                kind: "non_text_contrast",
                outcome: .unsupportedInput,
                summary: result.rejection ?? "no contrast ratio could be computed",
                threshold: threshold,
                standardReference: ContrastStandard.wcag22NonText.reference,
                limitations: result.limitations
            )
        }
        let satisfied = ratio >= threshold
        let formatted = String(format: "%.2f", ratio)
        let thresholdText = String(format: "%.1f", threshold)
        return AccessibilityEvaluation(
            requirementID: requirement.id,
            kind: "non_text_contrast",
            outcome: satisfied ? .satisfied : .violated,
            summary: satisfied
                ? "contrast \(formatted):1 meets the \(thresholdText):1 requirement"
                : "contrast \(formatted):1 is below the \(thresholdText):1 requirement",
            observedValue: ratio,
            threshold: threshold,
            standardReference: ContrastStandard.wcag22NonText.reference,
            limitations: result.limitations
        )
    }

    private static func evaluateTouchTarget(_ requirement: TouchTargetRequirement) -> AccessibilityEvaluation {
        let reference = requirement.standard.reference
        let baseLimitations = [
            "A declared size is not a measured hit region. Insets, overlapping siblings, a transform and a parent's clipping all change the target a finger actually has, and none is declared here.",
        ]
        if let standardUnit = requirement.standard.unit, standardUnit != requirement.unit {
            return AccessibilityEvaluation(
                requirementID: requirement.id,
                kind: "touch_target",
                outcome: .unsupportedInput,
                summary: "the size is declared in \(requirement.unit.rawValue) and \(reference) is written in \(standardUnit.rawValue). APEX does not convert between platform logical units or to a physical length",
                standardReference: reference,
                limitations: baseLimitations
            )
        }
        guard let minimum = requirement.minimum ?? requirement.standard.minimum else {
            return AccessibilityEvaluation(
                requirementID: requirement.id,
                kind: "touch_target",
                outcome: .unsupportedInput,
                summary: "no minimum applies: the standard states none and the requirement declares none",
                standardReference: reference,
                limitations: baseLimitations
            )
        }
        guard requirement.width.isFinite, requirement.height.isFinite,
              requirement.width > 0, requirement.height > 0 else {
            return AccessibilityEvaluation(
                requirementID: requirement.id,
                kind: "touch_target",
                outcome: .unsupportedInput,
                summary: "width \(requirement.width) and height \(requirement.height) are not both positive finite numbers",
                threshold: minimum,
                standardReference: reference,
                limitations: baseLimitations
            )
        }
        let smallest = min(requirement.width, requirement.height)
        let satisfied = smallest >= minimum
        var limitations = baseLimitations
        if requirement.minimum != nil, requirement.standard != .projectDeclared {
            limitations.append("The threshold is the project's declared minimum, which overrides \(reference).")
        }
        return AccessibilityEvaluation(
            requirementID: requirement.id,
            kind: "touch_target",
            outcome: satisfied ? .satisfied : .violated,
            summary: satisfied
                ? "\(requirement.width)x\(requirement.height) \(requirement.unit.rawValue) meets the \(minimum) \(requirement.unit.rawValue) minimum"
                : "\(requirement.width)x\(requirement.height) \(requirement.unit.rawValue) has a \(smallest) \(requirement.unit.rawValue) side, below the \(minimum) \(requirement.unit.rawValue) minimum",
            observedValue: smallest,
            threshold: minimum,
            standardReference: reference,
            limitations: limitations
        )
    }

    private static func evaluateNative(_ requirement: NativeAccessibilityRequirement) -> AccessibilityEvaluation {
        AccessibilityEvaluation(
            requirementID: requirement.id,
            kind: "native_verification",
            outcome: .requiresNativeVerification,
            summary: "\(requirement.capability.rawValue) on \(requirement.platform.rawValue): \(requirement.workflow)",
            standardReference: requirement.platform == .apple
                ? "Apple: VoiceOver and the Accessibility Inspector, run on a device or simulator"
                : "Android: TalkBack and the Accessibility Scanner, run on a device or emulator",
            limitations: [
                "APEX did not run this. It has no VoiceOver, no TalkBack, no Accessibility Inspector and no device, and nothing in a source file or a colour token establishes any of these properties.",
            ]
        )
    }
}
