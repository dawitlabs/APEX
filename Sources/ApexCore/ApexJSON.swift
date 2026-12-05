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
