import ApexCore
import ApexExperience
import Foundation

/// Turns a fully substituted `$value` into a typed value, or says why it
/// cannot.
///
/// Every failure here appends a diagnostic naming the token and returns nil.
/// Nothing is coerced: a dimension written as a bare number has no unit, and a
/// unit APEX picked would be a number the author never wrote.
enum TokenValueChecker {
    static func check(
        _ node: DesignJSON,
        as type: DesignTokenType,
        token: ParsedToken,
        diagnostics: inout [TokenDiagnostic]
    ) -> DesignTokenValue? {
        var local: [TokenDiagnostic] = []
        let value = convert(node, as: type, token: token, slot: "", diagnostics: &local)
        diagnostics += local
        return value
    }

    private static func fail(
        _ code: TokenDiagnosticCode,
        _ message: String,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> DesignTokenValue? {
        diagnostics.append(TokenDiagnostic(
            code: code,
            tokenID: token.id,
            source: token.provenance.source,
            pointer: token.provenance.pointer + (slot.isEmpty ? "" : "/" + slot),
            message: slot.isEmpty ? message : "\(slot): \(message)"
        ))
        return nil
    }

    static func convert(
        _ node: DesignJSON,
        as type: DesignTokenType,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> DesignTokenValue? {
        switch type {
        case .color:
            guard let color = color(node, token: token, slot: slot, diagnostics: &diagnostics) else { return nil }
            return .color(color)
        case .dimension:
            guard let dimension = dimension(node, token: token, slot: slot, diagnostics: &diagnostics) else { return nil }
            return .dimension(dimension)
        case .number:
            guard let number = node.numberValue else {
                return fail(.invalidValue, "expected a number, found \(node.typeName)", token: token, slot: slot, diagnostics: &diagnostics)
            }
            guard number.isFinite else {
                return fail(.invalidValue, "is not a finite number", token: token, slot: slot, diagnostics: &diagnostics)
            }
            return .number(number)
        case .fontFamily:
            guard let families = fontFamily(node, token: token, slot: slot, diagnostics: &diagnostics) else { return nil }
            return .fontFamily(families)
        case .fontWeight:
            guard let weight = fontWeight(node, token: token, slot: slot, diagnostics: &diagnostics) else { return nil }
            return .fontWeight(weight)
        case .duration:
            guard let duration = duration(node, token: token, slot: slot, diagnostics: &diagnostics) else { return nil }
            return .duration(duration)
        case .cubicBezier:
            guard let curve = cubicBezier(node, token: token, slot: slot, diagnostics: &diagnostics) else { return nil }
            return .cubicBezier(curve)
        case .typography:
            guard let typography = typography(node, token: token, diagnostics: &diagnostics) else { return nil }
            return .typography(typography)
        case .shadow:
            guard let layers = shadow(node, token: token, diagnostics: &diagnostics) else { return nil }
            return .shadow(layers)
        case .border:
            guard let border = border(node, token: token, diagnostics: &diagnostics) else { return nil }
            return .border(border)
        }
    }

    // MARK: scalars

    /// DTCG 2025.10 writes a colour as an object carrying its colour space; the
    /// widely deployed earlier form is a hex string. Both are read. A space
    /// other than sRGB is refused rather than converted: the conversion needs a
    /// white point and a transfer function the document does not state, and a
    /// guessed one produces a contrast ratio for a colour nobody ships.
    static func color(
        _ node: DesignJSON,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> ColorValue? {
        if let text = node.stringValue {
            guard let parsed = ColorValue.parseHex(text) else {
                _ = fail(.invalidValue, "'\(text)' is not #RGB, #RGBA, #RRGGBB or #RRGGBBAA", token: token, slot: slot, diagnostics: &diagnostics)
                return nil
            }
            return parsed
        }
        guard let object = node.objectValue else {
            _ = fail(.invalidValue, "expected a hex string or a colour object, found \(node.typeName)", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let space = object["colorSpace"]?.stringValue else {
            _ = fail(.invalidValue, "a colour object must declare colorSpace", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard space == "srgb" else {
            _ = fail(
                .unsupportedColorSpace,
                "colorSpace '\(space)' is not sRGB. APEX computes luminance and contrast in sRGB only and will not convert from another space: the conversion needs a white point and transfer function the document does not state.",
                token: token,
                slot: slot,
                diagnostics: &diagnostics
            )
            return nil
        }
        guard let components = object["components"]?.arrayValue, components.count == 3 else {
            _ = fail(.invalidValue, "an sRGB colour needs three components", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        var channels: [Double] = []
        for component in components {
            guard let number = component.numberValue, number.isFinite, number >= 0, number <= 1 else {
                _ = fail(.invalidValue, "every sRGB component must be a finite number in 0...1", token: token, slot: slot, diagnostics: &diagnostics)
                return nil
            }
            channels.append(number)
        }
        var alpha = 1.0
        if let declared = object["alpha"] {
            guard let number = declared.numberValue, number.isFinite, number >= 0, number <= 1 else {
                _ = fail(.invalidValue, "alpha must be a finite number in 0...1", token: token, slot: slot, diagnostics: &diagnostics)
                return nil
            }
            alpha = number
        }
        return ColorValue(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
    }

    static func dimension(
        _ node: DesignJSON,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> DimensionValue? {
        guard let object = node.objectValue else {
            if node.numberValue != nil {
                _ = fail(
                    .invalidUnit,
                    "a dimension must be written as {\"value\": n, \"unit\": u}. A bare number has no unit and APEX will not choose one.",
                    token: token,
                    slot: slot,
                    diagnostics: &diagnostics
                )
                return nil
            }
            _ = fail(.invalidValue, "expected a dimension object, found \(node.typeName)", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let number = object["value"]?.numberValue, number.isFinite else {
            _ = fail(.invalidValue, "a dimension's value must be a finite number", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let rawUnit = object["unit"]?.stringValue else {
            _ = fail(.invalidUnit, "a dimension must declare a unit", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let unit = DimensionUnit(rawValue: rawUnit) else {
            _ = fail(
                .invalidUnit,
                "'\(rawUnit)' is not a unit this build accepts. Supported: \(DimensionUnit.allCases.map(\.rawValue).joined(separator: ", ")).",
                token: token,
                slot: slot,
                diagnostics: &diagnostics
            )
            return nil
        }
        return DimensionValue(value: number, unit: unit)
    }

    static func fontFamily(
        _ node: DesignJSON,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> [String]? {
        if let single = node.stringValue {
            guard !single.trimmingCharacters(in: .whitespaces).isEmpty else {
                _ = fail(.invalidValue, "a font family must not be empty", token: token, slot: slot, diagnostics: &diagnostics)
                return nil
            }
            return [single]
        }
        guard let items = node.arrayValue, !items.isEmpty else {
            _ = fail(.invalidValue, "expected a font family name or a non-empty array of them, found \(node.typeName)", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        var names: [String] = []
        for item in items {
            guard let name = item.stringValue, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
                _ = fail(.invalidValue, "every font family entry must be a non-empty string", token: token, slot: slot, diagnostics: &diagnostics)
                return nil
            }
            names.append(name)
        }
        return names
    }

    static func fontWeight(
        _ node: DesignJSON,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> FontWeightValue? {
        if let number = node.numberValue {
            guard number == number.rounded(), number >= 1, number <= 1000 else {
                _ = fail(.invalidValue, "a numeric font weight must be a whole number in 1...1000", token: token, slot: slot, diagnostics: &diagnostics)
                return nil
            }
            return FontWeightValue(numeric: Int(number))
        }
        guard let name = node.stringValue else {
            _ = fail(.invalidValue, "expected a weight number or one of the DTCG weight names, found \(node.typeName)", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let numeric = FontWeightValue.namedWeights[name.lowercased()] else {
            _ = fail(
                .invalidValue,
                "'\(name)' is not a DTCG font weight name. Supported: \(FontWeightValue.namedWeights.keys.sorted().joined(separator: ", ")).",
                token: token,
                slot: slot,
                diagnostics: &diagnostics
            )
            return nil
        }
        return FontWeightValue(numeric: numeric, name: name)
    }

    static func duration(
        _ node: DesignJSON,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> DurationValue? {
        guard let object = node.objectValue else {
            _ = fail(.invalidValue, "a duration must be written as {\"value\": n, \"unit\": \"ms\"|\"s\"}", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let number = object["value"]?.numberValue, number.isFinite, number >= 0 else {
            _ = fail(.invalidValue, "a duration's value must be a finite number of at least 0", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let rawUnit = object["unit"]?.stringValue else {
            _ = fail(.invalidUnit, "a duration must declare a unit", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        guard let unit = DurationUnit(rawValue: rawUnit) else {
            _ = fail(.invalidUnit, "'\(rawUnit)' is not a duration unit. Supported: ms, s.", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        return DurationValue(value: number, unit: unit)
    }

    static func cubicBezier(
        _ node: DesignJSON,
        token: ParsedToken,
        slot: String,
        diagnostics: inout [TokenDiagnostic]
    ) -> CubicBezierValue? {
        guard let items = node.arrayValue, items.count == 4 else {
            _ = fail(.invalidValue, "a cubic Bezier is four numbers [x1, y1, x2, y2]", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        var numbers: [Double] = []
        for item in items {
            guard let number = item.numberValue, number.isFinite else {
                _ = fail(.invalidValue, "every cubic Bezier coordinate must be a finite number", token: token, slot: slot, diagnostics: &diagnostics)
                return nil
            }
            numbers.append(number)
        }
        // The format bounds the two x coordinates to 0...1 and leaves y free,
        // which is what allows an overshooting curve.
        guard numbers[0] >= 0, numbers[0] <= 1, numbers[2] >= 0, numbers[2] <= 1 else {
            _ = fail(.invalidValue, "a cubic Bezier's x coordinates must be in 0...1; y may overshoot", token: token, slot: slot, diagnostics: &diagnostics)
            return nil
        }
        return CubicBezierValue(x1: numbers[0], y1: numbers[1], x2: numbers[2], y2: numbers[3])
    }

    // MARK: composites

    static func typography(
        _ node: DesignJSON,
        token: ParsedToken,
        diagnostics: inout [TokenDiagnostic]
    ) -> TypographyValue? {
        guard let object = node.objectValue else {
            _ = fail(.invalidValue, "a typography token's value is an object", token: token, slot: "", diagnostics: &diagnostics)
            return nil
        }
        let required = ["fontFamily", "fontSize", "fontWeight", "letterSpacing", "lineHeight"]
        let missing = required.filter { object[$0] == nil }
        guard missing.isEmpty else {
            _ = fail(
                .invalidValue,
                "a typography token needs every slot DTCG defines; missing: \(missing.joined(separator: ", "))",
                token: token,
                slot: "",
                diagnostics: &diagnostics
            )
            return nil
        }
        guard let families = fontFamily(object["fontFamily"] ?? .null, token: token, slot: "fontFamily", diagnostics: &diagnostics),
              let size = dimension(object["fontSize"] ?? .null, token: token, slot: "fontSize", diagnostics: &diagnostics),
              let weight = fontWeight(object["fontWeight"] ?? .null, token: token, slot: "fontWeight", diagnostics: &diagnostics),
              let tracking = dimension(object["letterSpacing"] ?? .null, token: token, slot: "letterSpacing", diagnostics: &diagnostics)
        else { return nil }
        guard let lineHeight = (object["lineHeight"] ?? .null).numberValue, lineHeight.isFinite, lineHeight > 0 else {
            _ = fail(
                .invalidValue,
                "lineHeight is a unitless multiple of the font size and must be a finite number above 0",
                token: token,
                slot: "lineHeight",
                diagnostics: &diagnostics
            )
            return nil
        }
        return TypographyValue(
            fontFamily: families,
            fontSize: size,
            fontWeight: weight,
            letterSpacing: tracking,
            lineHeight: lineHeight
        )
    }

    static func shadow(
        _ node: DesignJSON,
        token: ParsedToken,
        diagnostics: inout [TokenDiagnostic]
    ) -> [ShadowValue]? {
        var objects: [DesignJSON] = []
        if let array = node.arrayValue {
            guard !array.isEmpty else {
                _ = fail(.invalidValue, "a shadow array must hold at least one layer", token: token, slot: "", diagnostics: &diagnostics)
                return nil
            }
            objects = array
        } else {
            objects = [node]
        }
        var layers: [ShadowValue] = []
        for (index, entry) in objects.enumerated() {
            let slotPrefix = objects.count == 1 ? "" : "[\(index)]."
            guard let object = entry.objectValue else {
                _ = fail(.invalidValue, "a shadow layer is an object", token: token, slot: "\(slotPrefix)", diagnostics: &diagnostics)
                return nil
            }
            let required = ["color", "offsetX", "offsetY", "blur", "spread"]
            let missing = required.filter { object[$0] == nil }
            guard missing.isEmpty else {
                _ = fail(
                    .invalidValue,
                    "a shadow layer needs every slot DTCG defines; missing: \(missing.joined(separator: ", "))",
                    token: token,
                    slot: "\(slotPrefix)",
                    diagnostics: &diagnostics
                )
                return nil
            }
            guard let color = color(object["color"] ?? .null, token: token, slot: "\(slotPrefix)color", diagnostics: &diagnostics),
                  let offsetX = dimension(object["offsetX"] ?? .null, token: token, slot: "\(slotPrefix)offsetX", diagnostics: &diagnostics),
                  let offsetY = dimension(object["offsetY"] ?? .null, token: token, slot: "\(slotPrefix)offsetY", diagnostics: &diagnostics),
                  let blur = dimension(object["blur"] ?? .null, token: token, slot: "\(slotPrefix)blur", diagnostics: &diagnostics),
                  let spread = dimension(object["spread"] ?? .null, token: token, slot: "\(slotPrefix)spread", diagnostics: &diagnostics)
            else { return nil }
            var inset = false
            if let declared = object["inset"] {
                guard case .bool(let flag) = declared else {
                    _ = fail(.invalidValue, "inset is a boolean", token: token, slot: "\(slotPrefix)inset", diagnostics: &diagnostics)
                    return nil
                }
                inset = flag
            }
            layers.append(ShadowValue(
                color: color,
                offsetX: offsetX,
                offsetY: offsetY,
                blur: blur,
                spread: spread,
                inset: inset
            ))
        }
        return layers
    }

    static func border(
        _ node: DesignJSON,
        token: ParsedToken,
        diagnostics: inout [TokenDiagnostic]
    ) -> BorderValue? {
        guard let object = node.objectValue else {
            _ = fail(.invalidValue, "a border token's value is an object", token: token, slot: "", diagnostics: &diagnostics)
            return nil
        }
        let required = ["color", "width", "style"]
        let missing = required.filter { object[$0] == nil }
        guard missing.isEmpty else {
            _ = fail(
                .invalidValue,
                "a border needs every slot DTCG defines; missing: \(missing.joined(separator: ", "))",
                token: token,
                slot: "",
                diagnostics: &diagnostics
            )
            return nil
        }
        guard let color = color(object["color"] ?? .null, token: token, slot: "color", diagnostics: &diagnostics),
              let width = dimension(object["width"] ?? .null, token: token, slot: "width", diagnostics: &diagnostics)
        else { return nil }
        guard let style = object["style"]?.stringValue else {
            _ = fail(
                .unsupportedType,
                "style must be one of DTCG's keywords. The strokeStyle object form is a DTCG type this build does not implement.",
                token: token,
                slot: "style",
                diagnostics: &diagnostics
            )
            return nil
        }
        guard BorderValue.supportedStyles.contains(style) else {
            _ = fail(
                .invalidValue,
                "'\(style)' is not a DTCG stroke-style keyword. Supported: \(BorderValue.supportedStyles.joined(separator: ", ")).",
                token: token,
                slot: "style",
                diagnostics: &diagnostics
            )
            return nil
        }
        return BorderValue(color: color, width: width, style: style)
    }
}
