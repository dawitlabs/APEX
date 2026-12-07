import Foundation

/// Deterministic JSON coding. Keys are sorted and dates are ISO-8601 so that
/// two runs over identical inputs produce byte-identical reports.
public enum ApexJSON {
    public static func encoder(prettyPrinted: Bool = true) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                                                 : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func string<T: Encodable>(_ value: T, prettyPrinted: Bool = true) throws -> String {
        let data = try encoder(prettyPrinted: prettyPrinted).encode(value)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Turns a `DecodingError` into one sentence naming the field and the problem.
///
/// `String(describing:)` on a `DecodingError` prints the enumeration's
/// synthesized description — `typeMismatch(Swift.Dictionary<...>,
/// Swift.DecodingError.Context(codingPath: [CodingKeys(stringValue: ...` — and
/// a reader cannot find the field in their own document from that. Every
/// document loader in APEX converts here, so one malformed key reads the same
/// way whichever document it was in.
public enum DecodingDiagnostic {
    public static func describe(_ error: DecodingError) -> String {
        switch error {
        case .typeMismatch(let type, let context):
            return "\(path(context)) is not a \(type)"
        case .valueNotFound(let type, let context):
            return "\(path(context)) is missing a required \(type)"
        case .keyNotFound(let key, let context):
            return "\(path(context)) is missing the required key '\(key.stringValue)'"
        case .dataCorrupted(let context):
            return "\(path(context)): \(context.debugDescription)"
        @unknown default:
            return "the document could not be decoded"
        }
    }

    private static func path(_ context: DecodingError.Context) -> String {
        var rendered = ""
        for key in context.codingPath {
            // An array index arrives as a key whose stringValue is the prose
            // "Index 3", which a reader cannot search their document for.
            if let index = key.intValue {
                rendered += "[\(index)]"
            } else {
                rendered += rendered.isEmpty ? key.stringValue : ".\(key.stringValue)"
            }
        }
        return rendered.isEmpty ? "the document" : rendered
    }
}
