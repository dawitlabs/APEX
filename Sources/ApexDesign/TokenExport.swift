import ApexCore
import ApexExperience
import Foundation

/// What an export produces.
public enum ExportTarget: String, Codable, Sendable, CaseIterable {
    /// Swift with no framework import: the only target this host can compile,
    /// and the one the test suite does compile.
    case swift
    /// Swift that imports SwiftUI. Generated, never compiled here: there is no
    /// Xcode, no iOS SDK and no SwiftUI on this host.
    case swiftUI = "swiftui"
    /// Kotlin with no framework import. Generated, never compiled: there is no
    /// kotlinc, no Gradle and no JVM on this host
    /// ([ADR 0010](../../Documentation/decisions/0010-kotlin-toolchain-strategy.md)).
    case kotlin
    /// Kotlin that imports Compose. Generated, never compiled.
    case compose
    /// The resolved tokens, as JSON.
    case json

    public var fileName: String {
        switch self {
        case .swift: return "DesignTokens.swift"
        case .swiftUI: return "DesignTokens+SwiftUI.swift"
        case .kotlin: return "DesignTokens.kt"
        case .compose: return "DesignTokensCompose.kt"
        case .json: return "design-tokens.json"
        }
    }

    /// Whether anything in this repository has ever compiled this output.
    public var isCompiledByThisBuild: Bool { self == .swift }

    /// Whether the target carries a token in any unit, or only its own.
    ///
    /// The JSON export names each unit rather than declaring a typed constant
    /// in it, so nothing is lost by carrying all of them and an Apple system's
    /// export would otherwise be nearly empty. A source target declares a
    /// `CGFloat` or a `Dp`, which is a platform's own unit, so a foreign one is
    /// excluded rather than converted.
    public var carriesEveryUnit: Bool { self == .json }

    /// The units this target can carry. An export refuses a token in a unit
    /// its platform does not have rather than converting it.
    public var platform: DesignPlatform {
        switch self {
        case .swift, .swiftUI: return .apple
        case .kotlin, .compose: return .android
        case .json: return .portable
        }
    }

    public static func parse(_ raw: String) throws -> ExportTarget {
        guard let target = ExportTarget(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown export target '\(raw)'. Available: \(ExportTarget.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return target
    }
}

/// Why a token was left out of an export.
public struct ExportExclusion: Codable, Sendable, Equatable {
    public var tokenID: String
    public var reason: String

    public init(tokenID: String, reason: String) {
        self.tokenID = tokenID
        self.reason = reason
    }
}

/// One generated file, before it is written anywhere.
public struct ExportedFile: Codable, Sendable, Equatable {
    public var target: ExportTarget
    public var fileName: String
    public var contents: String
    /// Tokens that reached the file.
    public var tokenCount: Int
    /// Tokens deliberately left out, each with the reason.
    public var exclusions: [ExportExclusion]
    /// What this file is not. Printed in the file's own header too.
    public var limitations: [String]

    public init(
        target: ExportTarget,
        fileName: String,
        contents: String,
        tokenCount: Int,
        exclusions: [ExportExclusion] = [],
        limitations: [String] = []
    ) {
        self.target = target
        self.fileName = fileName
        self.contents = contents
        self.tokenCount = tokenCount
        self.exclusions = exclusions
        self.limitations = limitations
    }
}

/// Turns a token id into an identifier, or refuses.
///
/// A sanitiser that cannot fail is how two tokens silently become one constant.
/// This one detects the collision and reports both ids, which is the behaviour
/// one of the mutation controls removes to prove the test catches it.
public enum IdentifierBuilder {
    /// Reserved words in either language, plus the words the generated
    /// container itself uses. A token named `default` has to be escaped, not
    /// renamed.
    static let reserved: Set<String> = [
        // Swift
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import",
        "init", "inout", "internal", "let", "open", "operator", "private", "protocol", "public",
        "rethrows", "static", "struct", "subscript", "typealias", "var", "break", "case", "continue",
        "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat",
        "return", "switch", "where", "while", "as", "false", "is", "nil", "self", "super", "throw",
        "throws", "true", "try", "any", "some",
        // Kotlin
        "object", "fun", "val", "when", "typeof", "this", "null", "interface", "package",
    ]

    /// `color.surface.raised` becomes `colorSurfaceRaised`.
    ///
    /// Only ASCII letters and digits survive; every other character is a word
    /// boundary. A name that produces nothing, or that starts with a digit, is
    /// refused rather than prefixed: a generated `_1` tells a reader nothing
    /// about which token it came from.
    public static func identifier(for tokenID: String) throws -> String {
        var words: [String] = []
        var current = ""
        for character in tokenID {
            if character.isASCII, character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        guard !words.isEmpty else {
            throw ApexError.configurationInvalid(
                reason: "the token id '\(tokenID)' contains no ASCII letter or digit, so no identifier can be generated for it"
            )
        }
        guard let first = words[0].first, first.isLetter else {
            throw ApexError.configurationInvalid(
                reason: "the token id '\(tokenID)' begins with '\(words[0])', so the identifier would start with a digit"
            )
        }
        var identifier = words[0].prefix(1).lowercased() + words[0].dropFirst()
        for word in words.dropFirst() {
            identifier += word.prefix(1).uppercased() + word.dropFirst()
        }
        return identifier
    }

    /// Identifiers for a whole token set, refusing on the first collision and
    /// naming both tokens.
    public static func identifiers(for tokenIDs: [String]) throws -> [String: String] {
        var byIdentifier: [String: String] = [:]
        var result: [String: String] = [:]
        for tokenID in tokenIDs.sorted() {
            let identifier = try Self.identifier(for: tokenID)
            if let existing = byIdentifier[identifier] {
                throw ApexError.configurationInvalid(
                    reason: "'\(existing)' and '\(tokenID)' both generate the identifier '\(identifier)'. Rename one: APEX will not emit one constant for two tokens."
                )
            }
            byIdentifier[identifier] = tokenID
            result[tokenID] = identifier
        }
        return result
    }

    /// An identifier safe to write into source, escaping a reserved word in
    /// the target's own way.
    public static func escaped(_ identifier: String, for target: ExportTarget) -> String {
        guard reserved.contains(identifier) else { return identifier }
        switch target {
        case .swift, .swiftUI: return "`\(identifier)`"
        case .kotlin, .compose: return "`\(identifier)`"
        case .json: return identifier
        }
    }
}

/// Escapes a string for a generated literal.
///
/// A token's `$description` and a font family name are both project-controlled
/// text that lands inside a quoted literal. An unescaped quote or backslash
/// there does not produce a broken build in the interesting case: it produces a
/// literal that closes early and code after it that the author never wrote.
/// Interpolation is escaped in both languages for the same reason.
public enum SourceLiteral {
    public static func quoted(_ text: String, for target: ExportTarget) -> String {
        var output = ""
        for character in text {
            switch character {
            case "\\": output += "\\\\"
            case "\"": output += "\\\""
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case "\0": output += "\\0"
            case "$":
                // Kotlin interpolates "$name" and "${expr}" inside a literal;
                // Swift does not interpolate a bare dollar.
                switch target {
                case .kotlin, .compose: output += "${'$'}"
                case .swift, .swiftUI, .json: output.append(character)
                }
            default:
                if let scalar = character.unicodeScalars.first,
                   character.unicodeScalars.count == 1,
                   scalar.value < 0x20 || scalar.value == 0x7F || isInvisible(scalar) {
                    output += String(format: "\\u{%02X}", scalar.value)
                } else {
                    output.append(character)
                }
            }
        }
        return "\"\(output)\""
    }

    /// A comment line, with anything that could end the comment, start a new
    /// directive, or make the line read differently than it is, removed.
    ///
    /// The last of those is the reason for more than `*/`: a bidirectional
    /// override or an invisible formatting character inside a comment makes
    /// generated source display in an order it does not have, which is the
    /// Trojan Source class of defect (CVE-2021-42574). A reviewer reading a
    /// generated file is the only check on it, so nothing here may mislead
    /// one.
    public static func comment(_ text: String) -> String {
        var output = ""
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F || isInvisible(scalar) {
                output += String(format: "U+%04X", scalar.value)
            } else {
                output.unicodeScalars.append(scalar)
            }
        }
        return output.replacingOccurrences(of: "*/", with: "* /")
    }

    /// Characters that change how following text is displayed without being
    /// visible themselves: the bidirectional overrides and isolates, the
    /// zero-width marks, and the byte-order mark.
    static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200B...0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF: return true
        default: return false
        }
    }
}

/// Generates native constants from a resolution.
///
/// Three rules it keeps: the output is a pure function of the resolution and
/// the target, so two runs produce identical bytes; a token whose unit the
/// target's platform does not have is excluded with its reason rather than
/// converted; and nothing from a token document is ever emitted as code — a
/// `$extensions` block is not read here at all.
public struct TokenExporter: Sendable {
    public let systemID: String
    public let systemName: String
    public let systemVersion: String

    public init(systemID: String, systemName: String, systemVersion: String) {
        self.systemID = systemID
        self.systemName = systemName
        self.systemVersion = systemVersion
    }

    public func export(_ resolution: TokenResolution, to target: ExportTarget) throws -> ExportedFile {
        let identifiers = try IdentifierBuilder.identifiers(for: resolution.tokens.map(\.id))
        var included: [ResolvedToken] = []
        var exclusions: [ExportExclusion] = []

        for token in resolution.tokens {
            let foreignUnits: [(slot: String, value: DimensionValue)]
            if target.carriesEveryUnit {
                foreignUnits = []
            } else {
                foreignUnits = token.value.dimensions.filter { dimension in
                    let platform = dimension.value.unit.platform
                    return platform != .portable && platform != target.platform
                }
            }
            guard foreignUnits.isEmpty else {
                // Deduplicated: a shadow with eight dimensions in points used
                // to read "is in pt, pt, pt, pt, pt, pt, pt, pt".
                var distinct: Set<String> = []
                for dimension in foreignUnits { distinct.insert(dimension.value.unit.rawValue) }
                let units = distinct.sorted().joined(separator: ", ")
                exclusions.append(ExportExclusion(
                    tokenID: token.id,
                    reason: "is in \(units), which \(target.platform.label) does not have. APEX does not convert between point, dp, sp and px."
                ))
                continue
            }
            included.append(token)
        }

        let contents: String
        switch target {
        case .swift: contents = swiftSource(included, identifiers: identifiers, exclusions: exclusions)
        case .swiftUI: contents = swiftUISource(included, identifiers: identifiers, exclusions: exclusions)
        case .kotlin: contents = kotlinSource(included, identifiers: identifiers, exclusions: exclusions, compose: false)
        case .compose: contents = kotlinSource(included, identifiers: identifiers, exclusions: exclusions, compose: true)
        case .json: contents = try jsonSource(included, resolution: resolution)
        }
        return ExportedFile(
            target: target,
            fileName: target.fileName,
            contents: contents,
            tokenCount: included.count,
            exclusions: exclusions,
            limitations: limitations(for: target)
        )
    }

    func limitations(for target: ExportTarget) -> [String] {
        var limitations = [
            "Generated from \(systemName) \(systemVersion). Regenerate it; editing it by hand is lost on the next export.",
            "A generated constant is the value the token documents declare. Whether the application uses it is not established by this file.",
        ]
        switch target {
        case .swift:
            limitations.append("This file imports no framework, so the repository's own test suite compiles it with the real Swift compiler.")
        case .swiftUI:
            limitations.append("This file has never been compiled. There is no Xcode, no iOS SDK and no SwiftUI on the host that generated it.")
        case .kotlin, .compose:
            limitations.append("This file has never been compiled. There is no kotlinc, no Gradle and no JVM on the host that generated it.")
        case .json:
            limitations.append("Resolved values only. The written form, including every alias, is in the token documents.")
        }
        return limitations
    }

    // MARK: Swift

    private func header(_ comment: String, exclusions: [ExportExclusion], target: ExportTarget) -> [String] {
        var lines = [
            "\(comment) Generated by APEX \(Apex.version) from the \(SourceLiteral.comment(systemName)) design system, version \(SourceLiteral.comment(systemVersion)).",
            "\(comment) Design system id: \(SourceLiteral.comment(systemID))",
            "\(comment)",
            "\(comment) Do not edit. Run 'apex design export' again instead.",
        ]
        for limitation in limitations(for: target) {
            lines.append("\(comment) - \(SourceLiteral.comment(limitation))")
        }
        if !exclusions.isEmpty {
            lines.append("\(comment)")
            lines.append("\(comment) \(exclusions.count) tokens were excluded:")
            for exclusion in exclusions.sorted(by: { $0.tokenID < $1.tokenID }) {
                lines.append("\(comment) - \(SourceLiteral.comment(exclusion.tokenID)): \(SourceLiteral.comment(exclusion.reason))")
            }
        }
        lines.append("")
        return lines
    }

    /// The support types the portable Swift export needs, emitted in the same
    /// file so that the output compiles with nothing but a Swift compiler.
    private static let swiftSupportTypes = """
    /// An sRGB colour, each component in 0...1.
    public struct DesignColor: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
        public let alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }
    }

    /// A length and the unit it is in. Apple points here; the exporter refuses
    /// a token in a unit this platform does not have rather than converting it.
    public struct DesignLength: Equatable, Sendable {
        public let value: Double
        public let unit: String

        public init(value: Double, unit: String) {
            self.value = value
            self.unit = unit
        }
    }

    /// A duration in seconds, which is the unit Apple's animation APIs take.
    /// The conversion from milliseconds is exact.
    public struct DesignDuration: Equatable, Sendable {
        public let seconds: Double

        public init(seconds: Double) {
            self.seconds = seconds
        }
    }

    public struct DesignCubicBezier: Equatable, Sendable {
        public let x1: Double
        public let y1: Double
        public let x2: Double
        public let y2: Double

        public init(x1: Double, y1: Double, x2: Double, y2: Double) {
            self.x1 = x1
            self.y1 = y1
            self.x2 = x2
            self.y2 = y2
        }
    }

    public struct DesignTypography: Equatable, Sendable {
        public let fontFamily: [String]
        public let fontSize: DesignLength
        public let fontWeight: Int
        public let letterSpacing: DesignLength
        public let lineHeightMultiple: Double

        public init(
            fontFamily: [String],
            fontSize: DesignLength,
            fontWeight: Int,
            letterSpacing: DesignLength,
            lineHeightMultiple: Double
        ) {
            self.fontFamily = fontFamily
            self.fontSize = fontSize
            self.fontWeight = fontWeight
            self.letterSpacing = letterSpacing
            self.lineHeightMultiple = lineHeightMultiple
        }
    }

    public struct DesignShadowLayer: Equatable, Sendable {
        public let color: DesignColor
        public let offsetX: DesignLength
        public let offsetY: DesignLength
        public let blur: DesignLength
        public let spread: DesignLength
        public let isInset: Bool

        public init(
            color: DesignColor,
            offsetX: DesignLength,
            offsetY: DesignLength,
            blur: DesignLength,
            spread: DesignLength,
            isInset: Bool
        ) {
            self.color = color
            self.offsetX = offsetX
            self.offsetY = offsetY
            self.blur = blur
            self.spread = spread
            self.isInset = isInset
        }
    }

    public struct DesignBorder: Equatable, Sendable {
        public let color: DesignColor
        public let width: DesignLength
        public let style: String

        public init(color: DesignColor, width: DesignLength, style: String) {
            self.color = color
            self.width = width
            self.style = style
        }
    }
    """

    func swiftSource(
        _ tokens: [ResolvedToken],
        identifiers: [String: String],
        exclusions: [ExportExclusion]
    ) -> String {
        var lines = header("//", exclusions: exclusions, target: .swift)
        lines.append(Self.swiftSupportTypes)
        lines.append("")
        lines.append("public enum DesignTokens {")
        for token in tokens {
            guard let identifier = identifiers[token.id] else { continue }
            if let description = token.description {
                lines.append("    /// \(SourceLiteral.comment(description))")
            }
            lines.append("    ///")
            lines.append("    /// Token `\(SourceLiteral.comment(token.id))`" + (token.referenceChain.isEmpty ? "." : " via \(SourceLiteral.comment(token.referenceChain.joined(separator: " -> ")))."))
            let name = IdentifierBuilder.escaped(identifier, for: .swift)
            lines.append("    public static let \(name) = \(swiftLiteral(token.value))")
            lines.append("")
        }
        if lines.last == "" { lines.removeLast() }
        lines.append("}")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private func swiftColor(_ color: ColorValue) -> String {
        "DesignColor(red: \(DesignNumber.format(color.red)), green: \(DesignNumber.format(color.green)), blue: \(DesignNumber.format(color.blue)), alpha: \(DesignNumber.format(color.alpha)))"
    }

    private func swiftLength(_ dimension: DimensionValue) -> String {
        "DesignLength(value: \(DesignNumber.format(dimension.value)), unit: \(SourceLiteral.quoted(dimension.unit.rawValue, for: .swift)))"
    }

    func swiftLiteral(_ value: DesignTokenValue) -> String {
        switch value {
        case .color(let color):
            return swiftColor(color)
        case .dimension(let dimension):
            return swiftLength(dimension)
        case .number(let number):
            return "Double(\(DesignNumber.format(number)))"
        case .fontFamily(let names):
            let quoted = names.map { SourceLiteral.quoted($0, for: .swift) }
            return "[\(quoted.joined(separator: ", "))]"
        case .fontWeight(let weight):
            return "Int(\(weight.numeric))"
        case .duration(let duration):
            return "DesignDuration(seconds: \(DesignNumber.format(duration.milliseconds / 1000)))"
        case .cubicBezier(let curve):
            return "DesignCubicBezier(x1: \(DesignNumber.format(curve.x1)), y1: \(DesignNumber.format(curve.y1)), x2: \(DesignNumber.format(curve.x2)), y2: \(DesignNumber.format(curve.y2)))"
        case .typography(let typography):
            let families = typography.fontFamily.map { SourceLiteral.quoted($0, for: .swift) }
            return "DesignTypography(fontFamily: [\(families.joined(separator: ", "))], fontSize: \(swiftLength(typography.fontSize)), fontWeight: \(typography.fontWeight.numeric), letterSpacing: \(swiftLength(typography.letterSpacing)), lineHeightMultiple: \(DesignNumber.format(typography.lineHeight)))"
        case .shadow(let layers):
            let rendered = layers.map { layer in
                "DesignShadowLayer(color: \(swiftColor(layer.color)), offsetX: \(swiftLength(layer.offsetX)), offsetY: \(swiftLength(layer.offsetY)), blur: \(swiftLength(layer.blur)), spread: \(swiftLength(layer.spread)), isInset: \(layer.inset))"
            }
            return "[\(rendered.joined(separator: ", "))]"
        case .border(let border):
            return "DesignBorder(color: \(swiftColor(border.color)), width: \(swiftLength(border.width)), style: \(SourceLiteral.quoted(border.style, for: .swift)))"
        }
    }

    func swiftUISource(
        _ tokens: [ResolvedToken],
        identifiers: [String: String],
        exclusions: [ExportExclusion]
    ) -> String {
        var lines = header("//", exclusions: exclusions, target: .swiftUI)
        lines.append("import SwiftUI")
        lines.append("")
        lines.append("public extension ShapeStyle where Self == Color {")
        var emitted = 0
        for token in tokens {
            guard case .color(let color) = token.value, let identifier = identifiers[token.id] else { continue }
            emitted += 1
            if let description = token.description {
                lines.append("    /// \(SourceLiteral.comment(description))")
            }
            let name = IdentifierBuilder.escaped(identifier, for: .swiftUI)
            lines.append("    static var \(name): Color {")
            lines.append("        Color(.sRGB, red: \(DesignNumber.format(color.red)), green: \(DesignNumber.format(color.green)), blue: \(DesignNumber.format(color.blue)), opacity: \(DesignNumber.format(color.alpha)))")
            lines.append("    }")
            lines.append("")
        }
        if emitted == 0 {
            lines.append("    // The resolution held no colour token.")
        }
        if lines.last == "" { lines.removeLast() }
        lines.append("}")
        lines.append("")
        lines.append("public enum DesignMetrics {")
        var metrics = 0
        for token in tokens {
            guard case .dimension(let dimension) = token.value, let identifier = identifiers[token.id] else { continue }
            metrics += 1
            let name = IdentifierBuilder.escaped(identifier, for: .swiftUI)
            lines.append("    /// Token `\(SourceLiteral.comment(token.id))`, declared in \(dimension.unit.rawValue).")
            lines.append("    public static let \(name): CGFloat = \(DesignNumber.format(dimension.value))")
        }
        if metrics == 0 {
            lines.append("    // The resolution held no dimension token in Apple points.")
        }
        lines.append("}")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: Kotlin

    func kotlinSource(
        _ tokens: [ResolvedToken],
        identifiers: [String: String],
        exclusions: [ExportExclusion],
        compose: Bool
    ) -> String {
        let target: ExportTarget = compose ? .compose : .kotlin
        var lines = header("//", exclusions: exclusions, target: target)
        if compose {
            lines.append("import androidx.compose.ui.graphics.Color")
            lines.append("import androidx.compose.ui.unit.dp")
            lines.append("import androidx.compose.ui.unit.sp")
            lines.append("")
            lines.append("object DesignTokens {")
            for token in tokens {
                guard let identifier = identifiers[token.id] else { continue }
                let name = IdentifierBuilder.escaped(identifier, for: target)
                switch token.value {
                case .color(let color):
                    lines.append("    val \(name): Color = Color(red = \(DesignNumber.format(color.red))f, green = \(DesignNumber.format(color.green))f, blue = \(DesignNumber.format(color.blue))f, alpha = \(DesignNumber.format(color.alpha))f)")
                case .dimension(let dimension):
                    let suffix = dimension.unit == .scaledPixels ? "sp" : "dp"
                    lines.append("    val \(name) = \(DesignNumber.format(dimension.value)).\(suffix)")
                default:
                    continue
                }
            }
            lines.append("}")
            lines.append("")
            return lines.joined(separator: "\n")
        }

        lines.append("object DesignTokens {")
        for token in tokens {
            guard let identifier = identifiers[token.id] else { continue }
            let name = IdentifierBuilder.escaped(identifier, for: target)
            if let description = token.description {
                lines.append("    /** \(SourceLiteral.comment(description)) */")
            }
            switch token.value {
            case .color(let color):
                // An ARGB integer, which is what Android's own colour APIs
                // take. The hex is in the comment so the value stays readable.
                lines.append("    /** Token `\(SourceLiteral.comment(token.id))`, \(DesignColor.hex(color)). */")
                lines.append("    const val \(name): Long = 0x\(argbHex(color))L")
            case .dimension(let dimension):
                lines.append("    /** Token `\(SourceLiteral.comment(token.id))`, declared in \(dimension.unit.rawValue). */")
                lines.append("    const val \(name): Double = \(DesignNumber.format(dimension.value))")
            case .number(let number):
                lines.append("    const val \(name): Double = \(DesignNumber.format(number))")
            case .fontWeight(let weight):
                lines.append("    const val \(name): Int = \(weight.numeric)")
            case .duration(let duration):
                lines.append("    /** Token `\(SourceLiteral.comment(token.id))`, in milliseconds. */")
                lines.append("    const val \(name): Long = \(DesignNumber.format(duration.milliseconds.rounded()))L")
            case .fontFamily(let names):
                let quoted = names.map { SourceLiteral.quoted($0, for: target) }
                lines.append("    val \(name): List<String> = listOf(\(quoted.joined(separator: ", ")))")
            case .cubicBezier(let curve):
                lines.append("    val \(name): FloatArray = floatArrayOf(\(DesignNumber.format(curve.x1))f, \(DesignNumber.format(curve.y1))f, \(DesignNumber.format(curve.x2))f, \(DesignNumber.format(curve.y2))f)")
            case .typography, .shadow, .border:
                // A composite needs a host type Android does not define for
                // us, and inventing one here would be a design decision APEX
                // does not get to make for somebody's project.
                continue
            }
        }
        lines.append("}")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private func argbHex(_ color: ColorValue) -> String {
        func byte(_ component: Double) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X%02X", byte(color.alpha), byte(color.red), byte(color.green), byte(color.blue))
    }

    // MARK: JSON

    /// The resolved tokens, each with its provenance and its reference chain.
    public struct JSONExport: Codable, Sendable, Equatable {
        /// Carries `ExportWriter.marker`, for the same reason the source
        /// targets carry it in a comment: without it a re-export of this file
        /// is refused as somebody else's work, and JSON has no comments.
        public var generator: String
        public var systemID: String
        public var systemName: String
        public var systemVersion: String
        public var apexVersion: String
        public var theme: String?
        public var platform: DesignPlatform?
        public var outcome: ResolutionOutcome
        public var tokens: [Entry]
        public var limitations: [String]

        public struct Entry: Codable, Sendable, Equatable {
            public var id: String
            public var type: DesignTokenType
            public var value: DesignTokenValue
            public var display: String
            public var referenceChain: [String]
            public var description: String?
            public var provenance: TokenProvenance
        }
    }

    func jsonSource(_ tokens: [ResolvedToken], resolution: TokenResolution) throws -> String {
        let entries = tokens.map { token in
            JSONExport.Entry(
                id: token.id,
                type: token.type,
                value: token.value,
                display: token.value.display,
                referenceChain: token.referenceChain,
                description: token.description,
                provenance: token.provenance
            )
        }
        let export = JSONExport(
            generator: "\(ExportWriter.marker) \(Apex.version)",
            systemID: systemID,
            systemName: systemName,
            systemVersion: systemVersion,
            apexVersion: Apex.version,
            theme: resolution.theme,
            platform: resolution.platform,
            outcome: resolution.outcome,
            tokens: entries,
            limitations: limitations(for: .json)
        )
        return try ApexJSON.string(export)
    }
}

/// Why an export was not written.
public enum ExportWriteRefusal: Sendable, Equatable {
    /// A file is there that APEX did not generate.
    case notGeneratedByApex(path: String)
    /// The output directory is outside the project root.
    case outsideProject(path: String)

    public var describe: String {
        switch self {
        case .notGeneratedByApex(let path):
            return "\(path) exists and does not carry APEX's generated header, so it was not overwritten. Choose another output directory, or delete the file yourself."
        case .outsideProject(let path):
            return "\(path) resolves outside the project root"
        }
    }
}

/// What a write did.
public struct ExportWriteResult: Sendable, Equatable {
    public var written: [String]
    public var refused: [ExportWriteRefusal]
    /// True when nothing was written because the caller asked to preview.
    public var previewOnly: Bool

    public init(written: [String], refused: [ExportWriteRefusal], previewOnly: Bool) {
        self.written = written
        self.refused = refused
        self.previewOnly = previewOnly
    }
}

/// Writes exports into a designated directory, and refuses to clobber a file it
/// did not generate.
///
/// The marker is the header line the exporter writes. A file carrying it was
/// produced here and is replaced; anything else is left alone and reported.
/// That is what keeps `apex design export` from being able to overwrite
/// handwritten application code.
public enum ExportWriter {
    public static let marker = "Generated by APEX"

    public static func write(
        _ files: [ExportedFile],
        projectRoot: URL,
        outputDirectory: String,
        preview: Bool
    ) throws -> ExportWriteResult {
        // A malformed path is the caller's mistake and throws; a path that is
        // well formed and still resolves outside the root is the project's, and
        // is refused like any other write it declines.
        try DesignPath.requireInsideProject(outputDirectory)
        guard let directory = try? DesignPath.resolveInsideProject(outputDirectory, projectRoot: projectRoot) else {
            return ExportWriteResult(written: [], refused: [.outsideProject(path: outputDirectory)], previewOnly: preview)
        }

        var written: [String] = []
        var refused: [ExportWriteRefusal] = []
        for file in files.sorted(by: { $0.fileName < $1.fileName }) {
            let url = directory.appendingPathComponent(file.fileName)
            let relative = outputDirectory + "/" + file.fileName
            if FileManager.default.fileExists(atPath: url.path) {
                let existing = try? String(contentsOf: url, encoding: .utf8)
                guard let existing, existing.contains(marker) else {
                    refused.append(.notGeneratedByApex(path: relative))
                    continue
                }
            }
            guard !preview else {
                written.append(relative)
                continue
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(file.contents.utf8).write(to: url, options: .atomic)
            written.append(relative)
        }
        return ExportWriteResult(written: written, refused: refused, previewOnly: preview)
    }
}
