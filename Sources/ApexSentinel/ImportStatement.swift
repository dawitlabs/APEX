import ApexCore
import Foundation

/// An import as it appears in a file's code.
public struct ImportStatement: Sendable, Equatable {
    /// The module or package path exactly as written, without the keyword,
    /// without an alias and without a trailing wildcard.
    public var module: String
    public var line: Int
    /// 1-based column of the first character of the module path.
    public var column: Int
    /// The whole line as written, for evidence.
    public var raw: String

    public init(module: String, line: Int, column: Int, raw: String) {
        self.module = module
        self.line = line
        self.column = column
        self.raw = raw
    }

    /// `com.example.foo.Bar` → `["com", "com.example", "com.example.foo", …]`,
    /// so a policy can forbid a package prefix without listing every class.
    public var prefixes: [String] {
        let parts = module.split(separator: ".")
        var result: [String] = []
        var current = ""
        for part in parts {
            current = current.isEmpty ? String(part) : current + "." + part
            result.append(current)
        }
        return result
    }
}

/// Pulls import statements out of code lines.
///
/// An import is the one construct where this is close to sound: in both
/// languages it is a top-level statement that cannot be produced by an
/// expression, and its operand is a dotted identifier. Everything else about a
/// source file is left to a compiler.
public enum ImportExtractor {
    /// Swift attributes and import kinds that may sit between the start of the
    /// line and the module name.
    private static let swiftLeadingAttributes = ["@testable", "@_exported", "@_implementationOnly", "@preconcurrency", "@_spi"]
    private static let swiftImportKinds = ["struct", "class", "enum", "protocol", "typealias", "func", "var", "let", "actor"]

    public static func imports(in lines: [CodeLine], language: SourceLexer.Language) -> [ImportStatement] {
        lines.compactMap { statement(in: $0, language: language) }
    }

    static func statement(in line: CodeLine, language: SourceLexer.Language) -> ImportStatement? {
        // Work on the blanked code, so an import inside a comment or a string
        // is simply not there to find.
        let characters = Array(line.code)
        var index = skipWhitespace(characters, from: 0)

        if language == .swift {
            // `@testable import Foo`, possibly `@_spi(X) import Foo`.
            while index < characters.count, characters[index] == "@" {
                let (word, next) = readToken(characters, from: index)
                let bare = word.split(separator: "(").first.map(String.init) ?? word
                guard swiftLeadingAttributes.contains(bare) else { return nil }
                index = skipWhitespace(characters, from: next)
            }
        }

        let (keyword, afterKeyword) = readToken(characters, from: index)
        guard keyword == "import" else { return nil }
        index = skipWhitespace(characters, from: afterKeyword)

        if language == .swift {
            // `import struct Foo.Bar` names a declaration inside a module.
            let (maybeKind, afterKind) = readToken(characters, from: index)
            if swiftImportKinds.contains(maybeKind) {
                index = skipWhitespace(characters, from: afterKind)
            }
        }

        let column = index + 1
        let (path, _) = readModulePath(characters, from: index)
        guard !path.isEmpty else { return nil }

        // `import com.example.*` forbids the package, not a module called `*`.
        var module = path
        if module.hasSuffix(".*") { module = String(module.dropLast(2)) }
        guard !module.isEmpty else { return nil }

        return ImportStatement(module: module, line: line.number, column: column, raw: line.raw)
    }

    private static func skipWhitespace(_ characters: [Character], from index: Int) -> Int {
        var i = index
        while i < characters.count, characters[i] == " " || characters[i] == "\t" { i += 1 }
        return i
    }

    /// Reads to the next whitespace. Used for keywords and attributes only.
    private static func readToken(_ characters: [Character], from index: Int) -> (String, Int) {
        var i = index
        var token = ""
        while i < characters.count, characters[i] != " ", characters[i] != "\t" {
            token.append(characters[i])
            i += 1
        }
        return (token, i)
    }

    /// A dotted identifier, allowing the Kotlin wildcard and backticked
    /// segments. Stops at anything else, so `import Foo as Bar` yields `Foo`
    /// and a trailing semicolon or brace is not part of the module.
    private static func readModulePath(_ characters: [Character], from index: Int) -> (String, Int) {
        var i = index
        var path = ""
        while i < characters.count {
            let character = characters[i]
            if character.isLetter || character.isNumber || character == "_" || character == "." || character == "*" || character == "`" {
                path.append(character)
                i += 1
                continue
            }
            break
        }
        while path.hasSuffix(".") { path = String(path.dropLast()) }
        return (path.replacingOccurrences(of: "`", with: ""), i)
    }
}
