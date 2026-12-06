import ApexCore
import ApexExperience
import Foundation

/// The token types this build understands.
///
/// Ten of the Design Tokens Community Group's types, chosen because each one
/// can be parsed and validated without guessing: a value APEX cannot check is
/// worse than one it refuses. The format's remaining types — `strokeStyle`,
/// `transition`, `gradient` and `typography`'s open extensions among them — are
/// recognised as names and reported `unsupported`, never discarded and never
/// treated as valid
/// ([Documentation/design/dtcg-subset.md](../../Documentation/design/dtcg-subset.md)).
public enum DesignTokenType: String, Codable, Sendable, CaseIterable {
    case color
    case dimension
    case number
    case fontFamily
    case fontWeight
    case duration
    case cubicBezier
    case typography
    case shadow
    case border

    /// Type names the DTCG format defines that this build does not implement.
    /// Listed so a document using one gets a diagnostic naming the type rather
    /// than a generic parse error.
    public static let recognisedButUnsupported: [String] = [
        "gradient", "strokeStyle", "transition",
    ]

    /// A composite type's value is an object whose slots are themselves tokens.
    public var isComposite: Bool {
        switch self {
        case .typography, .shadow, .border: return true
        case .color, .dimension, .number, .fontFamily, .fontWeight, .duration, .cubicBezier: return false
        }
    }

    /// Whether a token of this type may alias a token of the other. DTCG
    /// requires an alias to resolve to the same type; APEX enforces it, because
    /// a dimension standing in for a duration is a defect a silent coercion
    /// would hide.
    public func accepts(_ other: DesignTokenType) -> Bool { self == other }
}

/// A font weight. DTCG allows a number in 1...1000 or one of its named
/// aliases; both are kept, so an export can emit the number and a report can
/// print the name the author wrote.
public struct FontWeightValue: Codable, Sendable, Equatable {
    public var numeric: Int
    /// The name as written, when the author wrote one.
    public var name: String?

    public init(numeric: Int, name: String? = nil) {
        self.numeric = numeric
        self.name = name
    }

    /// The names the format defines, and nothing else: an unlisted name is a
    /// diagnostic, not a guess at a weight.
    public static let namedWeights: [String: Int] = [
        "thin": 100, "hairline": 100,
        "extra-light": 200, "ultra-light": 200,
        "light": 300,
        "normal": 400, "regular": 400, "book": 400,
        "medium": 500,
        "semi-bold": 600, "demi-bold": 600,
        "bold": 700,
        "extra-bold": 800, "ultra-bold": 800,
        "black": 900, "heavy": 900,
        "extra-black": 950, "ultra-black": 950,
    ]

    public var description: String {
        guard let name else { return String(numeric) }
        return "\(numeric) (\(name))"
    }
}

/// A cubic Bézier easing curve: the two control points DTCG defines.
public struct CubicBezierValue: Codable, Sendable, Equatable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    public var description: String {
        "cubic-bezier(\(DesignNumber.format(x1)), \(DesignNumber.format(y1)), \(DesignNumber.format(x2)), \(DesignNumber.format(y2)))"
    }
}

/// A typography composite: the five slots DTCG defines, each required.
public struct TypographyValue: Codable, Sendable, Equatable {
    public var fontFamily: [String]
    public var fontSize: DimensionValue
    public var fontWeight: FontWeightValue
    public var letterSpacing: DimensionValue
    /// DTCG's `lineHeight` is a unitless multiple of the font size, not a
    /// dimension. Kept that way: a line height in points means something
    /// different and no conversion is possible without the font's metrics.
    public var lineHeight: Double

    public init(
        fontFamily: [String],
        fontSize: DimensionValue,
        fontWeight: FontWeightValue,
        letterSpacing: DimensionValue,
        lineHeight: Double
    ) {
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.letterSpacing = letterSpacing
        self.lineHeight = lineHeight
    }
}

/// One shadow layer. DTCG's `shadow` is this object or an array of them.
public struct ShadowValue: Codable, Sendable, Equatable {
    public var color: ColorValue
    public var offsetX: DimensionValue
    public var offsetY: DimensionValue
    public var blur: DimensionValue
    public var spread: DimensionValue
    public var inset: Bool

    public init(
        color: ColorValue,
        offsetX: DimensionValue,
        offsetY: DimensionValue,
        blur: DimensionValue,
        spread: DimensionValue,
        inset: Bool = false
    ) {
        self.color = color
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.blur = blur
        self.spread = spread
        self.inset = inset
    }
}

/// A border composite. DTCG's `style` slot admits a `strokeStyle`, which this
/// build does not implement, so only the keyword form is accepted and anything
/// else is a diagnostic.
public struct BorderValue: Codable, Sendable, Equatable {
    public var color: ColorValue
    public var width: DimensionValue
    public var style: String

    public static let supportedStyles = [
        "solid", "dashed", "dotted", "double", "groove", "ridge", "outset", "inset",
    ]

    public init(color: ColorValue, width: DimensionValue, style: String) {
        self.color = color
        self.width = width
        self.style = style
    }
}

/// A fully resolved token value: no alias anywhere under it.
public enum DesignTokenValue: Sendable, Equatable {
    case color(ColorValue)
    case dimension(DimensionValue)
    case number(Double)
    case fontFamily([String])
    case fontWeight(FontWeightValue)
    case duration(DurationValue)
    case cubicBezier(CubicBezierValue)
    case typography(TypographyValue)
    case shadow([ShadowValue])
    case border(BorderValue)

    public var type: DesignTokenType {
        switch self {
        case .color: return .color
        case .dimension: return .dimension
        case .number: return .number
        case .fontFamily: return .fontFamily
        case .fontWeight: return .fontWeight
        case .duration: return .duration
        case .cubicBezier: return .cubicBezier
        case .typography: return .typography
        case .shadow: return .shadow
        case .border: return .border
        }
    }

    /// Every dimension under this value, with the slot it came from, so a unit
    /// check reaches inside a composite instead of stopping at it.
    public var dimensions: [(slot: String, value: DimensionValue)] {
        switch self {
        case .dimension(let value):
            return [("", value)]
        case .typography(let value):
            return [("fontSize", value.fontSize), ("letterSpacing", value.letterSpacing)]
        case .shadow(let layers):
            var found: [(String, DimensionValue)] = []
            for (index, layer) in layers.enumerated() {
                found.append(("[\(index)].offsetX", layer.offsetX))
                found.append(("[\(index)].offsetY", layer.offsetY))
                found.append(("[\(index)].blur", layer.blur))
                found.append(("[\(index)].spread", layer.spread))
            }
            return found
        case .border(let value):
            return [("width", value.width)]
        case .color, .number, .fontFamily, .fontWeight, .duration, .cubicBezier:
            return []
        }
    }

    /// Every colour under this value, with its slot.
    public var colors: [(slot: String, value: ColorValue)] {
        switch self {
        case .color(let value):
            return [("", value)]
        case .shadow(let layers):
            var found: [(String, ColorValue)] = []
            for (index, layer) in layers.enumerated() {
                found.append(("[\(index)].color", layer.color))
            }
            return found
        case .border(let value):
            return [("color", value.color)]
        case .dimension, .number, .fontFamily, .fontWeight, .duration, .cubicBezier, .typography:
            return []
        }
    }

    /// A one-line rendering, used by the terminal report and the JSON export's
    /// `display` field. Never used as the exported value itself.
    public var display: String {
        switch self {
        case .color(let value):
            return DesignColor.hex(value)
        case .dimension(let value):
            return value.description
        case .number(let value):
            return DesignNumber.format(value)
        case .fontFamily(let names):
            return names.joined(separator: ", ")
        case .fontWeight(let value):
            return value.description
        case .duration(let value):
            return value.description
        case .cubicBezier(let value):
            return value.description
        case .typography(let value):
            return "\(value.fontFamily.joined(separator: ", ")) \(value.fontSize.description)/\(DesignNumber.format(value.lineHeight)) \(value.fontWeight.description) tracking \(value.letterSpacing.description)"
        case .shadow(let layers):
            return layers.map {
                "\(DesignColor.hex($0.color)) \($0.offsetX.description) \($0.offsetY.description) blur \($0.blur.description) spread \($0.spread.description)\($0.inset ? " inset" : "")"
            }.joined(separator: " / ")
        case .border(let value):
            return "\(value.width.description) \(value.style) \(DesignColor.hex(value.color))"
        }
    }
}

extension DesignTokenValue: Codable {
    enum CodingKeys: String, CodingKey {
        case type, value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(DesignTokenType.self, forKey: .type)
        switch type {
        case .color: self = .color(try container.decode(ColorValue.self, forKey: .value))
        case .dimension: self = .dimension(try container.decode(DimensionValue.self, forKey: .value))
        case .number: self = .number(try container.decode(Double.self, forKey: .value))
        case .fontFamily: self = .fontFamily(try container.decode([String].self, forKey: .value))
        case .fontWeight: self = .fontWeight(try container.decode(FontWeightValue.self, forKey: .value))
        case .duration: self = .duration(try container.decode(DurationValue.self, forKey: .value))
        case .cubicBezier: self = .cubicBezier(try container.decode(CubicBezierValue.self, forKey: .value))
        case .typography: self = .typography(try container.decode(TypographyValue.self, forKey: .value))
        case .shadow: self = .shadow(try container.decode([ShadowValue].self, forKey: .value))
        case .border: self = .border(try container.decode(BorderValue.self, forKey: .value))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        switch self {
        case .color(let value): try container.encode(value, forKey: .value)
        case .dimension(let value): try container.encode(value, forKey: .value)
        case .number(let value): try container.encode(value, forKey: .value)
        case .fontFamily(let value): try container.encode(value, forKey: .value)
        case .fontWeight(let value): try container.encode(value, forKey: .value)
        case .duration(let value): try container.encode(value, forKey: .value)
        case .cubicBezier(let value): try container.encode(value, forKey: .value)
        case .typography(let value): try container.encode(value, forKey: .value)
        case .shadow(let value): try container.encode(value, forKey: .value)
        case .border(let value): try container.encode(value, forKey: .value)
        }
    }
}

/// Renders a colour back to the hex form the format writes.
///
/// The parse direction already exists in `ApexExperience.ColorValue.parseHex`
/// and is not duplicated here; this is the other direction, which nothing else
/// needed until there was an export.
public enum DesignColor {
    public static func hex(_ color: ColorValue) -> String {
        func byte(_ component: Double) -> Int {
            Int((min(max(component, 0), 1) * 255).rounded())
        }
        let base = String(format: "#%02X%02X%02X", byte(color.red), byte(color.green), byte(color.blue))
        guard !color.isOpaque else { return base }
        return base + String(format: "%02X", byte(color.alpha))
    }
}
