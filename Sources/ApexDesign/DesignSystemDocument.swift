import ApexCore
import ApexExperience
import Foundation

/// The appearance a theme is for. Names what the theme is, not what any
/// platform does with it.
public enum ThemeAppearance: String, Codable, Sendable, CaseIterable {
    case light
    case dark
    case increasedContrast = "increased_contrast"
    case unspecified
}

/// One theme: the tokens whose written value it replaces, and the
/// platform-specific replacements inside it.
///
/// An override is explicit. There is no inheritance by naming convention and
/// no implicit dark variant: a theme that does not override a token uses the
/// base document's value, and that is recorded in the resolved provenance.
public struct DesignTheme: Codable, Sendable, Equatable {
    public var id: String
    public var title: String?
    public var appearance: ThemeAppearance
    /// Token id to written `$value`, which may itself be an alias.
    public var overrides: [String: DesignJSON]
    /// Platform raw value to its overrides, applied after the theme's own, so a
    /// platform override is the most specific thing in the precedence order.
    public var platformOverrides: [String: [String: DesignJSON]]

    public init(
        id: String,
        title: String? = nil,
        appearance: ThemeAppearance = .unspecified,
        overrides: [String: DesignJSON] = [:],
        platformOverrides: [String: [String: DesignJSON]] = [:]
    ) {
        self.id = id
        self.title = title
        self.appearance = appearance
        self.overrides = overrides
        self.platformOverrides = platformOverrides
    }
}

/// What the owner considers the brand, so an export or a review can say when it
/// has been changed.
///
/// APEX makes no aesthetic judgement about a brand. It can say that a token the
/// owner declared protected is missing, has been redefined by a theme, or no
/// longer resolves, which is the part of brand preservation a tool can check.
public struct BrandIdentity: Codable, Sendable, Equatable {
    public var name: String
    public var statement: String?
    /// Tokens that carry the brand. A theme override of one is reported; it is
    /// not forbidden, because an increased-contrast theme legitimately does it.
    public var protectedTokens: [String]
    /// Project-relative asset paths, recorded so a review can find them. APEX
    /// does not open them.
    public var assets: [String]

    public init(name: String, statement: String? = nil, protectedTokens: [String] = [], assets: [String] = []) {
        self.name = name
        self.statement = statement
        self.protectedTokens = protectedTokens
        self.assets = assets
    }
}

/// What a typography contract declares about one text role.
public struct TypographyContract: Codable, Sendable, Equatable {
    public var id: String
    /// A `typography` token id.
    public var token: String
    public var platform: DesignPlatform
    /// The unit the font size must be in. A contract that declares one is how
    /// an Apple role is kept off `sp`.
    public var requiredFontSizeUnit: DimensionUnit?
    public var minimumLineHeight: Double?
    public var maximumLineHeight: Double?
    /// Whether the role is expected to scale with the user's text-size setting.
    /// APEX checks the declaration against the token's unit, which is all a
    /// token file can establish; whether the rendered text actually scales
    /// needs a device.
    public var scalesWithUserTextSize: Bool?

    public init(
        id: String,
        token: String,
        platform: DesignPlatform,
        requiredFontSizeUnit: DimensionUnit? = nil,
        minimumLineHeight: Double? = nil,
        maximumLineHeight: Double? = nil,
        scalesWithUserTextSize: Bool? = nil
    ) {
        self.id = id
        self.token = token
        self.platform = platform
        self.requiredFontSizeUnit = requiredFontSizeUnit
        self.minimumLineHeight = minimumLineHeight
        self.maximumLineHeight = maximumLineHeight
        self.scalesWithUserTextSize = scalesWithUserTextSize
    }
}

/// Whether a declared pair is judged as text or as a user-interface component.
public enum ColorPairPurpose: String, Codable, Sendable, CaseIterable {
    case text
    case nonText = "non_text"
}

/// One explicitly declared foreground/background pair, by token.
///
/// Declared, never inferred. APEX does not pair every foreground token with
/// every background token: most of those pairs never appear together, and
/// reporting them as failures would bury the ones that do.
public struct DesignColorPair: Codable, Sendable, Equatable {
    public var id: String
    public var description: String?
    public var foregroundToken: String
    public var backgroundToken: String
    public var purpose: ColorPairPurpose
    public var standard: ContrastStandard
    /// Themes this pair must hold in. Empty means the base resolution only.
    public var themes: [String]
    public var fontSize: Double?
    public var fontSizeUnit: FontSizeUnit?
    public var bold: Bool

    public init(
        id: String,
        description: String? = nil,
        foregroundToken: String,
        backgroundToken: String,
        purpose: ColorPairPurpose = .text,
        standard: ContrastStandard = .wcag22AA,
        themes: [String] = [],
        fontSize: Double? = nil,
        fontSizeUnit: FontSizeUnit? = nil,
        bold: Bool = false
    ) {
        self.id = id
        self.description = description
        self.foregroundToken = foregroundToken
        self.backgroundToken = backgroundToken
        self.purpose = purpose
        self.standard = standard
        self.themes = themes
        self.fontSize = fontSize
        self.fontSizeUnit = fontSizeUnit
        self.bold = bold
    }
}

/// A declared spacing rhythm.
///
/// Membership of a grid is an observation, not a defect: a 4pt grid with a
/// deliberate 6pt optical correction is a design decision, and a tool that
/// called it an error would be wrong. `severityIsObservation` is fixed at true
/// for that reason and is not configurable.
public struct SpacingRhythm: Codable, Sendable, Equatable {
    /// The step, in the unit the tokens use.
    public var step: DimensionValue
    /// Token id prefix the rhythm applies to, such as `space`.
    public var tokenPrefix: String
    /// Tokens the owner has already decided are exceptions.
    public var allowedExceptions: [String]

    public let severityIsObservation = true

    public init(step: DimensionValue, tokenPrefix: String, allowedExceptions: [String] = []) {
        self.step = step
        self.tokenPrefix = tokenPrefix
        self.allowedExceptions = allowedExceptions
    }

    enum CodingKeys: String, CodingKey {
        case step, tokenPrefix, allowedExceptions
    }
}

/// A declared touch target, sized by token.
public struct TouchTargetDeclaration: Codable, Sendable, Equatable {
    public var id: String
    public var componentID: String?
    public var widthToken: String
    public var heightToken: String
    public var standard: TouchTargetStandard

    public init(
        id: String,
        componentID: String? = nil,
        widthToken: String,
        heightToken: String,
        standard: TouchTargetStandard
    ) {
        self.id = id
        self.componentID = componentID
        self.widthToken = widthToken
        self.heightToken = heightToken
        self.standard = standard
    }
}

/// The layout contracts a design system declares.
public struct LayoutPolicy: Codable, Sendable, Equatable {
    public var rhythms: [SpacingRhythm]
    public var touchTargets: [TouchTargetDeclaration]
    /// Tokens that must exist for safe-area and edge insets. A named token that
    /// is missing is a defect; what it renders as is not knowable here.
    public var requiredInsetTokens: [String]

    public init(
        rhythms: [SpacingRhythm] = [],
        touchTargets: [TouchTargetDeclaration] = [],
        requiredInsetTokens: [String] = []
    ) {
        self.rhythms = rhythms
        self.touchTargets = touchTargets
        self.requiredInsetTokens = requiredInsetTokens
    }
}

/// An icon's drawing variant.
public enum IconVariant: String, Codable, Sendable, CaseIterable {
    case outline
    case filled
}

/// One icon in the registry.
public struct IconDeclaration: Codable, Sendable, Equatable {
    public var id: String
    /// What the icon means, which is what a component references.
    public var semantic: String
    public var variants: [IconVariant]
    /// Platform raw value to the platform's own symbol name, where one exists.
    /// A platform with no entry is reported as unavailable rather than assumed
    /// present: SF Symbols and Material Symbols do not have the same inventory,
    /// and a symbol's availability also depends on the OS version, which this
    /// registry does not record.
    public var platformNames: [String: String]
    /// Minimum OS version per platform, as the owner wrote it. Recorded, never
    /// compared: APEX does not ship a symbol availability table.
    public var minimumOSVersions: [String: String]
    public var accessibilityLabel: String?
    public var mirrorsInRightToLeft: Bool
    /// A `dimension` token for the optical size, when the registry declares one.
    public var opticalSizeToken: String?
    /// A `dimension` token for the stroke width, so a registry with mixed
    /// stroke weights can be seen.
    public var strokeWidthToken: String?

    public init(
        id: String,
        semantic: String,
        variants: [IconVariant] = [.outline],
        platformNames: [String: String] = [:],
        minimumOSVersions: [String: String] = [:],
        accessibilityLabel: String? = nil,
        mirrorsInRightToLeft: Bool = false,
        opticalSizeToken: String? = nil,
        strokeWidthToken: String? = nil
    ) {
        self.id = id
        self.semantic = semantic
        self.variants = variants
        self.platformNames = platformNames
        self.minimumOSVersions = minimumOSVersions
        self.accessibilityLabel = accessibilityLabel
        self.mirrorsInRightToLeft = mirrorsInRightToLeft
        self.opticalSizeToken = opticalSizeToken
        self.strokeWidthToken = strokeWidthToken
    }
}

/// A component state. Not every component has every state, which is why a
/// contract declares the ones it requires.
public enum ComponentState: String, Codable, Sendable, CaseIterable {
    case `default`
    case pressed
    case focused
    case selected
    case disabled
    case loading
    case error
    case success
    case expanded
    case collapsed
}

/// What a component declares for one of its states.
public struct ComponentStateDeclaration: Codable, Sendable, Equatable {
    public var state: ComponentState
    /// Slot name to token id, such as `background` to `color.surface.raised`.
    public var tokens: [String: String]
    /// The icon semantic this state shows, when it shows one.
    public var icon: String?
    /// A `duration` token for the transition into this state.
    public var motionToken: String?
    /// The accessibility trait or announcement the owner declares for the
    /// state. Recorded for review; APEX cannot verify what a screen reader
    /// says.
    public var accessibilityValue: String?

    public init(
        state: ComponentState,
        tokens: [String: String] = [:],
        icon: String? = nil,
        motionToken: String? = nil,
        accessibilityValue: String? = nil
    ) {
        self.state = state
        self.tokens = tokens
        self.icon = icon
        self.motionToken = motionToken
        self.accessibilityValue = accessibilityValue
    }
}

/// One component's contract.
public struct ComponentContract: Codable, Sendable, Equatable {
    public var id: String
    /// What kind of component this is, as the owner names it. Free text: APEX
    /// ships no component taxonomy, because every design system draws the
    /// boundaries differently.
    public var kind: String
    public var platforms: [DesignPlatform]
    /// The states this component must declare. Only these are checked.
    public var requiredStates: [ComponentState]
    public var states: [ComponentStateDeclaration]
    /// Who owns the state: the component, its caller, or a store. Recorded for
    /// review, because a state owned in two places is a defect no token file
    /// shows.
    public var stateOwnership: String?
    public var accessibilityLabel: String?

    public init(
        id: String,
        kind: String,
        platforms: [DesignPlatform] = [],
        requiredStates: [ComponentState] = [.default],
        states: [ComponentStateDeclaration] = [],
        stateOwnership: String? = nil,
        accessibilityLabel: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.platforms = platforms
        self.requiredStates = requiredStates
        self.states = states
        self.stateOwnership = stateOwnership
        self.accessibilityLabel = accessibilityLabel
    }

    public func declaration(for state: ComponentState) -> ComponentStateDeclaration? {
        states.first { $0.state == state }
    }
}

/// The kind of thing a flow destination is, so a required recovery path can be
/// stated without APEX guessing at screen names.
public enum FlowDestinationKind: String, Codable, Sendable, CaseIterable {
    case screen
    case loading
    case empty
    case failure
    case offline
    case permission
    case confirmation
    case destructive
    case accountSwitch = "account_switch"
    case restoration
}

/// One destination in a declared flow graph.
public struct FlowDestination: Codable, Sendable, Equatable {
    public var id: String
    public var title: String?
    public var kind: FlowDestinationKind
    /// Destination ids reachable from here.
    public var transitions: [String]
    /// Where back navigation goes, when the owner declares it.
    public var back: String?

    public init(
        id: String,
        title: String? = nil,
        kind: FlowDestinationKind = .screen,
        transitions: [String] = [],
        back: String? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.transitions = transitions
        self.back = back
    }
}

/// A declared user journey.
///
/// A connected graph is not an intuitive application. What this contract makes
/// checkable is narrower and real: that a destination named somewhere exists,
/// that a declared destination is reachable, and that the recovery paths the
/// owner says a flow needs are actually in it.
public struct FlowContract: Codable, Sendable, Equatable {
    public var id: String
    public var title: String?
    public var entryPoints: [String]
    public var destinations: [FlowDestination]
    /// Destination kinds this flow must contain, such as `failure` and
    /// `offline`. Opt-in: APEX requires none of them by itself.
    public var requiredKinds: [FlowDestinationKind]

    public init(
        id: String,
        title: String? = nil,
        entryPoints: [String] = [],
        destinations: [FlowDestination] = [],
        requiredKinds: [FlowDestinationKind] = []
    ) {
        self.id = id
        self.title = title
        self.entryPoints = entryPoints
        self.destinations = destinations
        self.requiredKinds = requiredKinds
    }
}

/// A declared motion policy for one interaction.
public struct MotionDeclaration: Codable, Sendable, Equatable {
    public var id: String
    /// A `duration` token id.
    public var durationToken: String
    /// A `cubicBezier` token id, when the owner declares a curve.
    public var easingToken: String?
    /// The longest nominal duration this interaction may declare, in
    /// milliseconds. Nominal: the token's number, not a measured animation.
    public var maximumNominalMilliseconds: Double?
    /// Whether the owner declares that this motion is suppressed under reduced
    /// motion. A declaration, not an observation.
    public var respectsReducedMotion: Bool?
    /// The `ApexExperience` scenario whose trace carries the measured timing,
    /// when there is one. Named here so a reader can find the measurement; the
    /// two numbers are never mixed.
    public var measuredScenarioID: String?

    public init(
        id: String,
        durationToken: String,
        easingToken: String? = nil,
        maximumNominalMilliseconds: Double? = nil,
        respectsReducedMotion: Bool? = nil,
        measuredScenarioID: String? = nil
    ) {
        self.id = id
        self.durationToken = durationToken
        self.easingToken = easingToken
        self.maximumNominalMilliseconds = maximumNominalMilliseconds
        self.respectsReducedMotion = respectsReducedMotion
        self.measuredScenarioID = measuredScenarioID
    }
}

/// `.apex/design.json`: the design system, its policies and the evidence it
/// names.
public struct DesignSystemDocument: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/design.json"

    public var schemaVersion: Int
    public var id: String
    public var name: String
    /// The design system's own version, as its owner numbers it. APEX does not
    /// interpret it; it is recorded on every export and every evidence record
    /// so a generated file can be traced to the system it came from.
    public var version: String
    public var brand: BrandIdentity?
    /// Project-relative DTCG documents, read in this order.
    public var tokenFiles: [String]
    public var themes: [DesignTheme]
    /// Platforms this system targets, which bounds the exports it can produce.
    public var platforms: [DesignPlatform]
    public var typography: [TypographyContract]
    public var colorPairs: [DesignColorPair]
    public var layout: LayoutPolicy
    public var icons: [IconDeclaration]
    public var components: [ComponentContract]
    public var flows: [FlowContract]
    public var motion: [MotionDeclaration]
    /// Screenshot evidence records, project-relative.
    public var visualEvidence: [String]
    public var limits: ResolutionLimits

    public init(
        schemaVersion: Int = DesignSystemDocument.currentSchemaVersion,
        id: String,
        name: String,
        version: String,
        brand: BrandIdentity? = nil,
        tokenFiles: [String] = [],
        themes: [DesignTheme] = [],
        platforms: [DesignPlatform] = [],
        typography: [TypographyContract] = [],
        colorPairs: [DesignColorPair] = [],
        layout: LayoutPolicy = LayoutPolicy(),
        icons: [IconDeclaration] = [],
        components: [ComponentContract] = [],
        flows: [FlowContract] = [],
        motion: [MotionDeclaration] = [],
        visualEvidence: [String] = [],
        limits: ResolutionLimits = .default
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.version = version
        self.brand = brand
        self.tokenFiles = tokenFiles
        self.themes = themes
        self.platforms = platforms
        self.typography = typography
        self.colorPairs = colorPairs
        self.layout = layout
        self.icons = icons
        self.components = components
        self.flows = flows
        self.motion = motion
        self.visualEvidence = visualEvidence
        self.limits = limits
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        version = try container.decode(String.self, forKey: .version)
        brand = try container.decodeIfPresent(BrandIdentity.self, forKey: .brand)
        tokenFiles = try container.decodeIfPresent([String].self, forKey: .tokenFiles) ?? []
        themes = try container.decodeIfPresent([DesignTheme].self, forKey: .themes) ?? []
        platforms = try container.decodeIfPresent([DesignPlatform].self, forKey: .platforms) ?? []
        typography = try container.decodeIfPresent([TypographyContract].self, forKey: .typography) ?? []
        colorPairs = try container.decodeIfPresent([DesignColorPair].self, forKey: .colorPairs) ?? []
        layout = try container.decodeIfPresent(LayoutPolicy.self, forKey: .layout) ?? LayoutPolicy()
        icons = try container.decodeIfPresent([IconDeclaration].self, forKey: .icons) ?? []
        components = try container.decodeIfPresent([ComponentContract].self, forKey: .components) ?? []
        flows = try container.decodeIfPresent([FlowContract].self, forKey: .flows) ?? []
        motion = try container.decodeIfPresent([MotionDeclaration].self, forKey: .motion) ?? []
        visualEvidence = try container.decodeIfPresent([String].self, forKey: .visualEvidence) ?? []
        limits = try container.decodeIfPresent(ResolutionLimits.self, forKey: .limits) ?? .default
    }

    public func theme(id: String) -> DesignTheme? { themes.first { $0.id == id } }
    public func component(id: String) -> ComponentContract? { components.first { $0.id == id } }
    public func icon(semantic: String) -> IconDeclaration? { icons.first { $0.semantic == semantic } }

    /// Rejects a document APEX would otherwise half-evaluate: an unsupported
    /// schema, a duplicate identity, or a path that leaves the project.
    public func validated() throws -> DesignSystemDocument {
        guard Self.supportedSchemaVersions.contains(schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        guard !id.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ApexError.configurationInvalid(reason: "the design system needs an id")
        }
        try requireUnique(themes.map(\.id), what: "theme")
        try requireUnique(components.map(\.id), what: "component")
        try requireUnique(icons.map(\.id), what: "icon")
        try requireUnique(icons.map(\.semantic), what: "icon semantic")
        try requireUnique(colorPairs.map(\.id), what: "colour pair")
        try requireUnique(typography.map(\.id), what: "typography contract")
        try requireUnique(flows.map(\.id), what: "flow")
        try requireUnique(motion.map(\.id), what: "motion declaration")
        for path in tokenFiles + visualEvidence + (brand?.assets ?? []) {
            try DesignPath.requireInsideProject(path)
        }
        for contract in components {
            try requireUnique(contract.states.map(\.state.rawValue), what: "state of component '\(contract.id)'")
        }
        for flow in flows {
            try requireUnique(flow.destinations.map(\.id), what: "destination of flow '\(flow.id)'")
        }
        return self
    }

    private func requireUnique(_ ids: [String], what: String) throws {
        var seen: Set<String> = []
        for id in ids where !seen.insert(id).inserted {
            throw ApexError.configurationInvalid(reason: "two \(what) entries share the id '\(id)'")
        }
    }

    /// Reads `.apex/design.json`, or nil when the project declares none.
    public static func load(projectRoot: URL, relativePath: String = DesignSystemDocument.defaultRelativePath) throws -> DesignSystemDocument? {
        guard FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent(relativePath).path) else {
            return nil
        }
        let url = try DesignPath.resolveInsideProject(relativePath, projectRoot: projectRoot)
        let data = try Data(contentsOf: url)
        do {
            let document = try JSONDecoder().decode(DesignSystemDocument.self, from: data)
            return try document.validated()
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(
                reason: "\(relativePath) is malformed: \(DecodingDiagnostic.describe(error))"
            )
        }
    }
}

/// Path rules shared by the document, the exports and the evidence reader.
public enum DesignPath {
    /// A project-relative path with no `..` and no absolute prefix.
    ///
    /// The same rule the experience suite applies to a trace path, for the same
    /// reason: a design document is project-controlled input, and a path it
    /// names is read.
    public static func requireInsideProject(_ path: String) throws {
        guard !path.isEmpty else {
            throw ApexError.configurationInvalid(reason: "a declared path must not be empty")
        }
        guard !path.hasPrefix("/"), !path.hasPrefix("~") else {
            throw ApexError.configurationInvalid(
                reason: "the path '\(path)' must be relative to the project root"
            )
        }
        guard !path.split(separator: "/").contains("..") else {
            throw ApexError.configurationInvalid(
                reason: "the path '\(path)' must not contain '..'"
            )
        }
    }

    /// The URL a declared path names, if it is still inside the project once
    /// symlinks are resolved.
    ///
    /// `requireInsideProject` rejects the paths a document can write; this
    /// rejects the one it cannot: a symlink committed in the repository whose
    /// target is outside the root. Without it a document could name
    /// `tokens/link.json`, pass every textual check, and have APEX read and
    /// print a JSON file from elsewhere on the machine — which in CI means
    /// whatever that machine holds, in a report somebody publishes.
    public static func resolveInsideProject(_ path: String, projectRoot: URL) throws -> URL {
        try requireInsideProject(path)
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = projectRoot.appendingPathComponent(path)
        // A path that does not exist yet resolves to itself, so an export
        // directory is judged by the deepest ancestor that does exist.
        let resolved: URL
        if FileManager.default.fileExists(atPath: candidate.path) {
            resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        } else {
            let parent = candidate.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            resolved = parent.appendingPathComponent(candidate.lastPathComponent).standardizedFileURL
        }
        guard resolved.path == root.path || resolved.path.hasPrefix(root.path + "/") else {
            throw ApexError.configurationInvalid(
                reason: "the path '\(path)' resolves to \(resolved.path), outside the project root"
            )
        }
        return resolved
    }
}

// MARK: decoding with declared defaults
//
// Each of these is hand-written for one reason: a synthesized `Decodable`
// requires every key, so a design document that leaves out an empty list would
// be rejected rather than read. A missing collection means empty, a missing
// enum means the documented default, and anything the owner did write is read
// exactly as written.

public extension DesignTheme {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            appearance: try container.decodeIfPresent(ThemeAppearance.self, forKey: .appearance) ?? .unspecified,
            overrides: try container.decodeIfPresent([String: DesignJSON].self, forKey: .overrides) ?? [:],
            platformOverrides: try container.decodeIfPresent(
                [String: [String: DesignJSON]].self, forKey: .platformOverrides
            ) ?? [:]
        )
    }
}

public extension BrandIdentity {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            statement: try container.decodeIfPresent(String.self, forKey: .statement),
            protectedTokens: try container.decodeIfPresent([String].self, forKey: .protectedTokens) ?? [],
            assets: try container.decodeIfPresent([String].self, forKey: .assets) ?? []
        )
    }
}

public extension SpacingRhythm {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            step: try container.decode(DimensionValue.self, forKey: .step),
            tokenPrefix: try container.decode(String.self, forKey: .tokenPrefix),
            allowedExceptions: try container.decodeIfPresent([String].self, forKey: .allowedExceptions) ?? []
        )
    }
}

public extension LayoutPolicy {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            rhythms: try container.decodeIfPresent([SpacingRhythm].self, forKey: .rhythms) ?? [],
            touchTargets: try container.decodeIfPresent([TouchTargetDeclaration].self, forKey: .touchTargets) ?? [],
            requiredInsetTokens: try container.decodeIfPresent([String].self, forKey: .requiredInsetTokens) ?? []
        )
    }
}

public extension DesignColorPair {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            description: try container.decodeIfPresent(String.self, forKey: .description),
            foregroundToken: try container.decode(String.self, forKey: .foregroundToken),
            backgroundToken: try container.decode(String.self, forKey: .backgroundToken),
            purpose: try container.decodeIfPresent(ColorPairPurpose.self, forKey: .purpose) ?? .text,
            standard: try container.decodeIfPresent(ContrastStandard.self, forKey: .standard) ?? .wcag22AA,
            themes: try container.decodeIfPresent([String].self, forKey: .themes) ?? [],
            fontSize: try container.decodeIfPresent(Double.self, forKey: .fontSize),
            fontSizeUnit: try container.decodeIfPresent(FontSizeUnit.self, forKey: .fontSizeUnit),
            bold: try container.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        )
    }
}

public extension IconDeclaration {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            semantic: try container.decode(String.self, forKey: .semantic),
            variants: try container.decodeIfPresent([IconVariant].self, forKey: .variants) ?? [.outline],
            platformNames: try container.decodeIfPresent([String: String].self, forKey: .platformNames) ?? [:],
            minimumOSVersions: try container.decodeIfPresent([String: String].self, forKey: .minimumOSVersions) ?? [:],
            accessibilityLabel: try container.decodeIfPresent(String.self, forKey: .accessibilityLabel),
            mirrorsInRightToLeft: try container.decodeIfPresent(Bool.self, forKey: .mirrorsInRightToLeft) ?? false,
            opticalSizeToken: try container.decodeIfPresent(String.self, forKey: .opticalSizeToken),
            strokeWidthToken: try container.decodeIfPresent(String.self, forKey: .strokeWidthToken)
        )
    }
}

public extension ComponentStateDeclaration {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            state: try container.decode(ComponentState.self, forKey: .state),
            tokens: try container.decodeIfPresent([String: String].self, forKey: .tokens) ?? [:],
            icon: try container.decodeIfPresent(String.self, forKey: .icon),
            motionToken: try container.decodeIfPresent(String.self, forKey: .motionToken),
            accessibilityValue: try container.decodeIfPresent(String.self, forKey: .accessibilityValue)
        )
    }
}

public extension ComponentContract {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            kind: try container.decode(String.self, forKey: .kind),
            platforms: try container.decodeIfPresent([DesignPlatform].self, forKey: .platforms) ?? [],
            requiredStates: try container.decodeIfPresent([ComponentState].self, forKey: .requiredStates) ?? [.default],
            states: try container.decodeIfPresent([ComponentStateDeclaration].self, forKey: .states) ?? [],
            stateOwnership: try container.decodeIfPresent(String.self, forKey: .stateOwnership),
            accessibilityLabel: try container.decodeIfPresent(String.self, forKey: .accessibilityLabel)
        )
    }
}

public extension FlowDestination {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            kind: try container.decodeIfPresent(FlowDestinationKind.self, forKey: .kind) ?? .screen,
            transitions: try container.decodeIfPresent([String].self, forKey: .transitions) ?? [],
            back: try container.decodeIfPresent(String.self, forKey: .back)
        )
    }
}

public extension FlowContract {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            entryPoints: try container.decodeIfPresent([String].self, forKey: .entryPoints) ?? [],
            destinations: try container.decodeIfPresent([FlowDestination].self, forKey: .destinations) ?? [],
            requiredKinds: try container.decodeIfPresent([FlowDestinationKind].self, forKey: .requiredKinds) ?? []
        )
    }
}
