import ApexCore
import Foundation

/// A JSON value as it was written, kept for one round of substitution.
///
/// A DTCG token's `$value` is type-dependent, and a composite token's slots may
/// themselves be aliases, so the parser cannot decide a token's Swift type
/// until every alias under it has been substituted. Holding the written shape
/// for one pass is what lets alias substitution and type checking be one
/// implementation each instead of one per token type.
///
/// Object key order is not preserved: every rendering and every traversal here
/// sorts keys, because a resolution APEX reports has to be byte-identical
/// across runs and `Dictionary` is not ordered.
public enum DesignJSON: Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: DesignJSON])
    case array([DesignJSON])
    case null

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: DesignJSON]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var arrayValue: [DesignJSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    /// What to call this shape in a diagnostic.
    public var typeName: String {
        switch self {
        case .string: return "string"
        case .number: return "number"
        case .bool: return "boolean"
        case .object: return "object"
        case .array: return "array"
        case .null: return "null"
        }
    }
}

extension DesignJSON: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([DesignJSON].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: DesignJSON].self) {
            self = .object(value)
        } else {
            // The commonest way to get here is a number outside Double's range,
            // such as 1e400: JSONDecoder refuses it rather than rounding it to
            // infinity, and so does this.
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "not a JSON value APEX can read. A number outside Double's range is refused rather than rounded."
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

public extension DesignJSON {
    /// Parses one document, bounded. The bound is on the decoded text, because
    /// a token file is input the inspected project controls.
    static func parse(_ text: String, maximumBytes: Int = 4_194_304) throws -> DesignJSON {
        let data = Data(text.utf8)
        guard data.count <= maximumBytes else {
            throw ApexError.configurationInvalid(
                reason: "the token document is \(data.count) bytes, over the \(maximumBytes)-byte parse limit"
            )
        }
        return try JSONDecoder().decode(DesignJSON.self, from: data)
    }
}
