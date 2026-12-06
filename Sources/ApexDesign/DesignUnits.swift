import ApexCore
import Foundation

/// The platform a value is expressed for.
///
/// Not a rendering target: a declaration's platform decides which units are
/// meaningful in it and which export may carry it, nothing more.
public enum DesignPlatform: String, Codable, Sendable, CaseIterable {
    case apple
    case android
    /// Expressed in units no platform owns, such as a unitless ratio.
    case portable

    public var label: String {
        switch self {
        case .apple: return "Apple"
        case .android: return "Android"
        case .portable: return "portable"
        }
    }

    public static func parse(_ raw: String) throws -> DesignPlatform {
        guard let platform = DesignPlatform(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown platform '\(raw)'. Available: \(DesignPlatform.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return platform
    }
}

/// The unit a dimension is written in.
///
/// Apple points, Android dp, Android sp and physical pixels are four different
/// things, and APEX converts between none of them. A point is not a dp
/// (`dp` is defined against a 160-dpi baseline, a point against a 72-dpi one,
/// and both are scaled by a device factor APEX cannot read from a token file);
/// `sp` additionally carries the user's font-scale preference, so it is not
/// interchangeable with `dp` even on one device. A declaration that mixes them
/// is reported, never normalised
/// ([ADR 0017](../../Documentation/decisions/0017-design-module-architecture.md)).
public enum DimensionUnit: String, Codable, Sendable, CaseIterable {
    /// DTCG `px`: a reference pixel. Physical on a 1x display only.
    case pixels = "px"
    /// DTCG `rem`: a multiple of the root font size, which no native platform
    /// publishes.
    case rem
    /// Apple points, as SwiftUI and UIKit use them.
    case points = "pt"
    /// Android density-independent pixels.
    case densityIndependentPixels = "dp"
    /// Android scaled pixels: dp multiplied by the user's font scale.
    case scaledPixels = "sp"

    /// Which units the Design Tokens Community Group format defines. The rest
    /// are APEX extensions, recorded as such wherever they are reported.
    public var isDTCG: Bool { self == .pixels || self == .rem }

    public var platform: DesignPlatform {
        switch self {
        case .points: return .apple
        case .densityIndependentPixels, .scaledPixels: return .android
        case .pixels, .rem: return .portable
        }
    }

    /// Whether the user's text-size preference scales a value in this unit.
    /// `sp` scales; `dp` does not; on Apple the scaling is applied to a text
    /// style rather than to the unit, so a point value says nothing on its own.
    public var scalesWithUserTextSize: Bool { self == .scaledPixels }

    /// True when two units describe the same quantity closely enough that a
    /// comparison between them means something. Only identity qualifies.
    public func isComparable(with other: DimensionUnit) -> Bool { self == other }

    public static func parse(_ raw: String) throws -> DimensionUnit {
        guard let unit = DimensionUnit(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown dimension unit '\(raw)'. Supported: \(DimensionUnit.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return unit
    }
}

/// A dimension: a number and the unit it is in, never one without the other.
public struct DimensionValue: Codable, Sendable, Equatable {
    public var value: Double
    public var unit: DimensionUnit

    public init(value: Double, unit: DimensionUnit) {
        self.value = value
        self.unit = unit
    }

    public var description: String { "\(DesignNumber.format(value))\(unit.rawValue)" }
}

/// The unit a duration is written in. DTCG defines both.
public enum DurationUnit: String, Codable, Sendable, CaseIterable {
    case milliseconds = "ms"
    case seconds = "s"

    public var inMilliseconds: Double { self == .seconds ? 1000 : 1 }
}

/// A duration. Converted to milliseconds only for comparison against a declared
/// policy, and the conversion is exact in both directions, which is why it is
/// allowed here and a dimension conversion is not.
public struct DurationValue: Codable, Sendable, Equatable {
    public var value: Double
    public var unit: DurationUnit

    public init(value: Double, unit: DurationUnit) {
        self.value = value
        self.unit = unit
    }

    public var milliseconds: Double { value * unit.inMilliseconds }

    public var description: String { "\(DesignNumber.format(value))\(unit.rawValue)" }
}

/// One number formatter, so a resolved value renders identically in a report,
/// in JSON and in generated source.
public enum DesignNumber {
    /// Shortest exact decimal: an integral value loses its `.0`, everything
    /// else keeps up to six fractional digits with trailing zeros removed.
    /// Deterministic, and never locale-dependent.
    public static func format(_ value: Double) -> String {
        guard value.isFinite else { return "invalid" }
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// A finite number, rejecting NaN and infinity rather than letting one
    /// reach an export or a comparison.
    public static func validated(_ value: Double, what: String) throws -> Double {
        guard value.isFinite else {
            throw ApexError.configurationInvalid(reason: "\(what) is not a finite number")
        }
        return value
    }
}
