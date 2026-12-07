import ApexCore
import Foundation

/// A JSON document as a value, because the MCP wire format carries shapes no
/// single Swift type describes: a tool's input schema, the arguments a client
/// sent and the structured result a tool returns are all "some JSON", and
/// APEX adds no dependency that would model them for it
/// (ADR 0022).
///
/// Encoding is deterministic: object keys sort, and `compactLine` additionally
/// guarantees the result holds no newline and no other control character, which
/// is what the stdio transport requires of every message it frames.
public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case integer(Int)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var isNull: Bool { self == .null }

    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case let .integer(value): return value
        case let .number(value) where value == value.rounded(): return Int(value)
        default: return nil
        }
    }

    public var objectValue: [String: JSONValue]? {
        if case let .object(value) = self { return value }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    public static func strings(_ values: [String]) -> JSONValue {
        .array(values.map { .string($0) })
    }
}

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not JSON")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }
}

public extension JSONValue {
    /// Encodes any `Encodable` into a value, so an engine's own report type
    /// becomes a tool's structured result without a second hand-written model.
    static func encoding<T: Encodable>(_ value: T) throws -> JSONValue {
        let data = try ApexJSON.encoder(prettyPrinted: false).encode(value)
        return try ApexJSON.decoder().decode(JSONValue.self, from: data)
    }

    /// One line of JSON, with every object key sorted and no control character
    /// anywhere in it.
    ///
    /// The stdio transport frames messages by newline and forbids an embedded
    /// one, so this is the only function that turns a message into bytes. A
    /// control character surviving `JSONEncoder`'s own string escaping would be
    /// a defect in the encoder rather than in the data, and it is checked
    /// anyway: the cost is one pass over the bytes, and the failure it would
    /// otherwise cause is a desynchronised stream the client cannot recover
    /// from.
    func compactLine() throws -> String {
        let data = try ApexJSON.encoder(prettyPrinted: false).encode(self)
        if let offending = data.first(where: { $0 < 0x20 }) {
            throw ApexError.configurationInvalid(
                reason: "a protocol message would carry the control byte 0x\(String(offending, radix: 16))"
            )
        }
        return String(decoding: data, as: UTF8.self)
    }
}
