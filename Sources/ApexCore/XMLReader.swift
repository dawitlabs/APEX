import Foundation

/// Why a document was refused. Every case is a refusal, never a partial parse:
/// a test report APEX cannot read in full is not evidence.
public enum XMLReaderError: Error, CustomStringConvertible, Equatable {
    case tooLarge(bytes: Int, limit: Int)
    case notUTF8
    case doctypeRefused
    case markupDeclarationRefused(String)
    case unsupportedEntityReference(String)
    case tooDeep(limit: Int)
    case tooManyElements(limit: Int)
    case tooManyAttributes(element: String, limit: Int)
    case textTooLong(element: String, limit: Int)
    case malformed(reason: String)
    case trailingContent

    public var description: String {
        switch self {
        case .tooLarge(let bytes, let limit):
            return "document is \(bytes) bytes, above the \(limit)-byte limit"
        case .notUTF8:
            return "document is not valid UTF-8"
        case .doctypeRefused:
            return "a DOCTYPE declaration was refused: APEX resolves no DTD, internal or external"
        case .markupDeclarationRefused(let text):
            return "markup declaration '\(text)' was refused; entity declarations are never processed"
        case .unsupportedEntityReference(let name):
            return "entity reference '&\(name);' was refused: only lt, gt, amp, quot, apos and numeric character references are accepted"
        case .tooDeep(let limit):
            return "element nesting exceeded \(limit) levels"
        case .tooManyElements(let limit):
            return "document holds more than \(limit) elements"
        case .tooManyAttributes(let element, let limit):
            return "element '\(element)' has more than \(limit) attributes"
        case .textTooLong(let element, let limit):
            return "text inside '\(element)' exceeded \(limit) bytes"
        case .malformed(let reason):
            return "malformed XML: \(reason)"
        case .trailingContent:
            return "content follows the root element"
        }
    }
}

public struct XMLReaderLimits: Sendable {
    public var maximumBytes: Int
    public var maximumDepth: Int
    public var maximumElements: Int
    public var maximumAttributeCount: Int
    public var maximumTextCharacters: Int
    public var maximumEntityReferences: Int

    public init(
        maximumBytes: Int = 8 << 20,
        maximumDepth: Int = 32,
        maximumElements: Int = 50_000,
        maximumAttributeCount: Int = 64,
        maximumTextCharacters: Int = 64 << 10,
        maximumEntityReferences: Int = 100_000
    ) {
        self.maximumBytes = maximumBytes
        self.maximumDepth = maximumDepth
        self.maximumElements = maximumElements
        self.maximumAttributeCount = maximumAttributeCount
        self.maximumTextCharacters = maximumTextCharacters
        self.maximumEntityReferences = maximumEntityReferences
    }
}

public struct XMLNode: Sendable, Equatable {
    public var name: String
    public var attributes: [String: String]
    public var children: [XMLNode]
    public var text: String

    public init(name: String, attributes: [String: String] = [:], children: [XMLNode] = [], text: String = "") {
        self.name = name
        self.attributes = attributes
        self.children = children
        self.text = text
    }

    public func children(named name: String) -> [XMLNode] {
        children.filter { $0.name == name }
    }

    public func attribute(_ name: String) -> String? {
        attributes[name]
    }

    public func integer(_ name: String) -> Int? {
        attributes[name].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    public func double(_ name: String) -> Double? {
        attributes[name].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }
}

/// A small XML reader for the one document shape APEX consumes: JUnit test
/// results.
///
/// It is deliberately not a general XML processor. There is no DTD support, no
/// entity declaration, no external reference of any kind, and therefore no path
/// by which reading a test report can reach the network or the filesystem. The
/// five predefined entities and numeric character references are the only
/// expansions performed, so a billion-laughs document is refused rather than
/// expanded. Size, depth, element count, attribute count and text length are
/// all bounded.
public enum XMLReader {
    private static let predefinedEntities: [String: Character] = [
        "lt": "<", "gt": ">", "amp": "&", "quot": "\"", "apos": "'",
    ]

    public static func parse(_ data: Data, limits: XMLReaderLimits = XMLReaderLimits()) throws -> XMLNode {
        guard data.count <= limits.maximumBytes else {
            throw XMLReaderError.tooLarge(bytes: data.count, limit: limits.maximumBytes)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw XMLReaderError.notUTF8
        }
        var parser = Parser(characters: Array(text), limits: limits)
        let root = try parser.parseDocument()
        return root
    }

    public static func parse(contentsOf url: URL, limits: XMLReaderLimits = XMLReaderLimits()) throws -> XMLNode {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size <= limits.maximumBytes else {
            throw XMLReaderError.tooLarge(bytes: size, limit: limits.maximumBytes)
        }
        return try parse(Data(contentsOf: url), limits: limits)
    }

    private struct Parser {
        let characters: [Character]
        let limits: XMLReaderLimits
        var index = 0
        var elementCount = 0
        var entityCount = 0

        init(characters: [Character], limits: XMLReaderLimits) {
            self.characters = characters
            self.limits = limits
        }

        var atEnd: Bool { index >= characters.count }

        mutating func parseDocument() throws -> XMLNode {
            try skipProlog()
            guard !atEnd else { throw XMLReaderError.malformed(reason: "no root element") }
            let root = try parseElement(depth: 1)
            try skipProlog()
            guard atEnd else { throw XMLReaderError.trailingContent }
            return root
        }

        /// Whitespace, comments, processing instructions, and a DOCTYPE with
        /// no internal subset.
        ///
        /// A DOCTYPE used to be refused outright, which was stricter than the
        /// security property needs and wrong in practice: every XML property
        /// list Apple's tools write opens with
        /// `<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" ...>`, so
        /// refusing the declaration meant refusing every real `Info.plist`,
        /// `.entitlements` and `.xcprivacy` document. No fixture in this
        /// repository carried the line, so nothing caught it until an artifact
        /// built by Xcode was read.
        ///
        /// The property that matters is that **no DTD is ever resolved and no
        /// entity is ever declared**. An external identifier is not resolved —
        /// APEX reaches no network and reads no DTD file — so a DOCTYPE
        /// without an internal subset can be skipped as the comment-shaped
        /// thing it is. An internal subset, which is where `<!ENTITY>` lives
        /// and with it both XXE and billion-laughs, is still refused.
        mutating func skipProlog() throws {
            while !atEnd {
                if characters[index].isWhitespace {
                    index += 1
                    continue
                }
                guard matches("<!") || matches("<?") else { return }
                if matches("<!--") {
                    try skip(until: "-->")
                    continue
                }
                if matches("<?") {
                    try skip(until: "?>")
                    continue
                }
                if matchesCaseInsensitive("<!DOCTYPE") {
                    try skipDoctype()
                    continue
                }
                throw XMLReaderError.markupDeclarationRefused(peek(9))
            }
        }

        /// Steps over a DOCTYPE declaration, refusing one that opens an
        /// internal subset. Nothing inside it is interpreted and nothing it
        /// names is fetched.
        mutating func skipDoctype() throws {
            index += 9
            var quote: Character?
            while !atEnd {
                let character = characters[index]
                if let open = quote {
                    if character == open { quote = nil }
                    index += 1
                    continue
                }
                switch character {
                case "\"", "'":
                    quote = character
                case "[":
                    // The internal subset: entity declarations live here, and
                    // an entity is the one thing a bounded reader must not
                    // accept.
                    throw XMLReaderError.doctypeRefused
                case ">":
                    index += 1
                    return
                default:
                    break
                }
                index += 1
            }
            throw XMLReaderError.malformed(reason: "unterminated DOCTYPE declaration")
        }

        mutating func parseElement(depth: Int) throws -> XMLNode {
            guard depth <= limits.maximumDepth else { throw XMLReaderError.tooDeep(limit: limits.maximumDepth) }
            elementCount += 1
            guard elementCount <= limits.maximumElements else {
                throw XMLReaderError.tooManyElements(limit: limits.maximumElements)
            }
            try expect("<")
            let name = try parseName()
            var attributes: [String: String] = [:]

            while true {
                skipWhitespace()
                if matches("/>") {
                    index += 2
                    return XMLNode(name: name, attributes: attributes)
                }
                if matches(">") {
                    index += 1
                    break
                }
                guard !atEnd else { throw XMLReaderError.malformed(reason: "unterminated start tag '\(name)'") }
                let attributeName = try parseName()
                skipWhitespace()
                try expect("=")
                skipWhitespace()
                let value = try parseAttributeValue(element: name)
                attributes[attributeName] = value
                guard attributes.count <= limits.maximumAttributeCount else {
                    throw XMLReaderError.tooManyAttributes(element: name, limit: limits.maximumAttributeCount)
                }
            }

            var children: [XMLNode] = []
            var text = ""
            while true {
                guard !atEnd else { throw XMLReaderError.malformed(reason: "unclosed element '\(name)'") }
                if matches("</") {
                    index += 2
                    let closing = try parseName()
                    skipWhitespace()
                    try expect(">")
                    guard closing == name else {
                        throw XMLReaderError.malformed(reason: "'\(name)' closed by '\(closing)'")
                    }
                    return XMLNode(name: name, attributes: attributes, children: children, text: text)
                }
                if matches("<![CDATA[") {
                    index += 9
                    text += try readCDATA(element: name)
                    continue
                }
                if matches("<!--") {
                    try skip(until: "-->")
                    continue
                }
                if matches("<?") {
                    try skip(until: "?>")
                    continue
                }
                if matchesCaseInsensitive("<!DOCTYPE") {
                    throw XMLReaderError.doctypeRefused
                }
                if matches("<!") {
                    throw XMLReaderError.markupDeclarationRefused(peek(9))
                }
                if matches("<") {
                    children.append(try parseElement(depth: depth + 1))
                    continue
                }
                text += try readText(element: name, upTo: "<")
                guard text.count <= limits.maximumTextCharacters else {
                    throw XMLReaderError.textTooLong(element: name, limit: limits.maximumTextCharacters)
                }
            }
        }

        mutating func readCDATA(element: String) throws -> String {
            var result = ""
            while !atEnd {
                if matches("]]>") {
                    index += 3
                    guard result.count <= limits.maximumTextCharacters else {
                        throw XMLReaderError.textTooLong(element: element, limit: limits.maximumTextCharacters)
                    }
                    return result
                }
                result.append(characters[index])
                index += 1
                guard result.count <= limits.maximumTextCharacters else {
                    throw XMLReaderError.textTooLong(element: element, limit: limits.maximumTextCharacters)
                }
            }
            throw XMLReaderError.malformed(reason: "unterminated CDATA section in '\(element)'")
        }

        mutating func readText(element: String, upTo terminator: Character) throws -> String {
            var result = ""
            while !atEnd, characters[index] != terminator {
                if characters[index] == "&" {
                    result.append(try readEntity())
                    continue
                }
                result.append(characters[index])
                index += 1
            }
            return result
        }

        mutating func parseAttributeValue(element: String) throws -> String {
            guard !atEnd, characters[index] == "\"" || characters[index] == "'" else {
                throw XMLReaderError.malformed(reason: "attribute value in '\(element)' is not quoted")
            }
            let quote = characters[index]
            index += 1
            var result = ""
            while !atEnd, characters[index] != quote {
                if characters[index] == "&" {
                    result.append(try readEntity())
                    continue
                }
                if characters[index] == "<" {
                    throw XMLReaderError.malformed(reason: "'<' inside an attribute value of '\(element)'")
                }
                result.append(characters[index])
                index += 1
                guard result.count <= limits.maximumTextCharacters else {
                    throw XMLReaderError.textTooLong(element: element, limit: limits.maximumTextCharacters)
                }
            }
            guard !atEnd else { throw XMLReaderError.malformed(reason: "unterminated attribute value in '\(element)'") }
            index += 1
            return result
        }

        /// Only the five predefined entities and numeric character references.
        /// A reference to any declared entity is refused, which is what stops an
        /// external entity or a recursive expansion from ever being resolved.
        mutating func readEntity() throws -> Character {
            entityCount += 1
            guard entityCount <= limits.maximumEntityReferences else {
                throw XMLReaderError.tooManyElements(limit: limits.maximumEntityReferences)
            }
            index += 1
            var name = ""
            while !atEnd, characters[index] != ";", name.count < 32 {
                name.append(characters[index])
                index += 1
            }
            guard !atEnd, characters[index] == ";" else {
                throw XMLReaderError.malformed(reason: "unterminated entity reference '&\(name)'")
            }
            index += 1
            if let character = predefinedEntities[name] { return character }
            if name.hasPrefix("#") {
                let digits = String(name.dropFirst())
                let scalarValue: UInt32?
                if digits.lowercased().hasPrefix("x") {
                    scalarValue = UInt32(digits.dropFirst(), radix: 16)
                } else {
                    scalarValue = UInt32(digits)
                }
                guard let value = scalarValue, let scalar = Unicode.Scalar(value) else {
                    throw XMLReaderError.unsupportedEntityReference(name)
                }
                return Character(scalar)
            }
            throw XMLReaderError.unsupportedEntityReference(name)
        }

        mutating func parseName() throws -> String {
            var name = ""
            while !atEnd {
                let character = characters[index]
                guard character.isLetter || character.isNumber
                        || character == "_" || character == "-" || character == "." || character == ":" else { break }
                name.append(character)
                index += 1
            }
            guard !name.isEmpty else {
                throw XMLReaderError.malformed(reason: "expected a name at offset \(index)")
            }
            return name
        }

        mutating func skipWhitespace() {
            while !atEnd, characters[index].isWhitespace { index += 1 }
        }

        mutating func expect(_ text: String) throws {
            guard matches(text) else {
                throw XMLReaderError.malformed(reason: "expected '\(text)' at offset \(index)")
            }
            index += text.count
        }

        mutating func skip(until terminator: String) throws {
            while !atEnd {
                if matches(terminator) {
                    index += terminator.count
                    return
                }
                index += 1
            }
            throw XMLReaderError.malformed(reason: "unterminated '\(terminator)'")
        }

        func matches(_ text: String) -> Bool {
            let needle = Array(text)
            guard index + needle.count <= characters.count else { return false }
            for offset in 0..<needle.count where characters[index + offset] != needle[offset] {
                return false
            }
            return true
        }

        func matchesCaseInsensitive(_ text: String) -> Bool {
            let needle = Array(text.lowercased())
            guard index + needle.count <= characters.count else { return false }
            for offset in 0..<needle.count where Character(characters[index + offset].lowercased()) != needle[offset] {
                return false
            }
            return true
        }

        func peek(_ count: Int) -> String {
            String(characters[index..<min(index + count, characters.count)])
        }
    }
}
