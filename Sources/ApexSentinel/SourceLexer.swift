import ApexCore
import Foundation

/// A code line, with the comment and string content removed.
public struct CodeLine: Sendable, Equatable {
    /// 1-based line number in the original file.
    public var number: Int
    /// The line with every comment and every string literal's contents blanked
    /// out, positions preserved so a column in `code` is a column in the file.
    public var code: String
    /// The line with comments blanked out but string literals kept. A URL in a
    /// Gradle script lives inside a string, so a rule looking for one needs
    /// this view; a rule looking for an import needs `code`, where a string
    /// containing the word `import` is already gone.
    public var codeAndStrings: String
    /// The line exactly as it appears in the file, for evidence.
    public var raw: String

    public init(number: Int, code: String, codeAndStrings: String = "", raw: String) {
        self.number = number
        self.code = code
        self.codeAndStrings = codeAndStrings.isEmpty ? code : codeAndStrings
        self.raw = raw
    }

    public var isBlank: Bool { code.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Splits a source file into code, comments and string literals, for Swift and
/// Kotlin.
///
/// This exists because the alternative is matching a token against raw text,
/// which finds it in a comment, in a doc comment's code block, and in a URL
/// inside a string. See
/// [ADR 0013](../../Documentation/decisions/0013-lexical-source-analysis-boundary.md)
/// for what a result from this lexer licenses a rule to claim, which is only
/// that a token appears in a file's code.
///
/// It does not evaluate `#if`: a line inside conditional compilation is code,
/// and a rule reporting it says so in the finding's limitations.
public struct SourceLexer: Sendable {
    /// Blanking character for removed content. A space keeps every column
    /// position identical to the original file, which is what makes a reported
    /// column trustworthy.
    private static let blank: Character = " "

    public enum Language: Sendable {
        case swift
        case kotlin

        /// Swift's raw strings are `#"..."#` with any number of pounds. Kotlin
        /// has no pound-delimited raw string; its raw string is `"""`.
        var hasPoundRawStrings: Bool { self == .swift }
        /// Kotlin has character literals; Swift does not.
        var hasCharacterLiterals: Bool { self == .kotlin }
        /// Swift nests block comments; Kotlin does not.
        var nestsBlockComments: Bool { self == .swift }
    }

    public let language: Language

    public init(language: Language) {
        self.language = language
    }

    public static func language(for source: SourceLanguage) -> Language? {
        switch source {
        case .swift: return .swift
        case .kotlin: return .kotlin
        case .java, .unknown: return nil
        }
    }

    /// One pass over the text, carrying comment and string state across lines.
    ///
    /// Deliberately character-by-character rather than regex: a multiline
    /// string and a nested block comment are both states that span lines, which
    /// a line-at-a-time regex cannot represent.
    public func codeLines(of text: String) -> [CodeLine] {
        var result: [CodeLine] = []
        var blockCommentDepth = 0
        var inMultilineString = false
        // Pounds on the open delimiter of a multi-line raw string, so the
        // matching close needs the same number.
        var rawStringPounds = 0

        for (index, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = Array(rawLine)
            var code = [Character](repeating: Self.blank, count: line.count)
            var withStrings = [Character](repeating: Self.blank, count: line.count)
            var i = 0

            // Copies a span into the strings-kept view. Called for string
            // content and for code; never for a comment.
            func keep(_ range: Range<Int>) {
                for k in range where k < line.count { withStrings[k] = line[k] }
            }

            while i < line.count {
                let character = line[i]

                if blockCommentDepth > 0 {
                    if character == "*", i + 1 < line.count, line[i + 1] == "/" {
                        blockCommentDepth -= 1
                        i += 2
                        continue
                    }
                    if language.nestsBlockComments, character == "/", i + 1 < line.count, line[i + 1] == "*" {
                        blockCommentDepth += 1
                        i += 2
                        continue
                    }
                    i += 1
                    continue
                }

                if inMultilineString {
                    if let after = Self.closesMultilineString(line, at: i, pounds: rawStringPounds) {
                        keep(i..<after)
                        inMultilineString = false
                        rawStringPounds = 0
                        i = after
                        continue
                    }
                    keep(i..<(i + 1))
                    i += 1
                    continue
                }

                // A line comment ends the line; nothing after it is code.
                if character == "/", i + 1 < line.count, line[i + 1] == "/" {
                    break
                }

                if character == "/", i + 1 < line.count, line[i + 1] == "*" {
                    blockCommentDepth = 1
                    i += 2
                    continue
                }

                // Swift raw string: one or more '#' then a quote. The pound
                // count decides what closes it, and inside it a backslash is
                // not an escape.
                if language.hasPoundRawStrings, character == "#" {
                    var pounds = 0
                    var j = i
                    while j < line.count, line[j] == "#" { pounds += 1; j += 1 }
                    if j < line.count, line[j] == "\"" {
                        if Self.isTripleQuote(line, at: j) {
                            if let after = Self.scanMultilineStringOpen(line, at: j, pounds: pounds) {
                                keep(i..<after)
                                i = after
                            } else {
                                keep(i..<line.count)
                                inMultilineString = true
                                rawStringPounds = pounds
                                i = line.count
                            }
                            continue
                        }
                        let after = Self.scanSingleLineString(line, from: j, pounds: pounds, escapes: false)
                        keep(i..<after)
                        i = after
                        continue
                    }
                    // Not a string: `#if`, `#selector`, a Swift attribute. The
                    // pounds themselves are code.
                    for k in i..<j { code[k] = line[k] }
                    keep(i..<j)
                    i = j
                    continue
                }

                if character == "\"" {
                    if Self.isTripleQuote(line, at: i) {
                        if let after = Self.scanMultilineStringOpen(line, at: i, pounds: 0) {
                            keep(i..<after)
                            i = after
                        } else {
                            keep(i..<line.count)
                            inMultilineString = true
                            rawStringPounds = 0
                            i = line.count
                        }
                        continue
                    }
                    let after = Self.scanSingleLineString(line, from: i, pounds: 0, escapes: true)
                    keep(i..<after)
                    i = after
                    continue
                }

                if language.hasCharacterLiterals, character == "'" {
                    let after = Self.scanCharacterLiteral(line, from: i)
                    keep(i..<after)
                    i = after
                    continue
                }

                code[i] = character
                withStrings[i] = character
                i += 1
            }

            result.append(
                CodeLine(
                    number: index + 1,
                    code: String(code),
                    codeAndStrings: String(withStrings),
                    raw: String(rawLine)
                )
            )
        }
        return result
    }

    private static func isTripleQuote(_ line: [Character], at index: Int) -> Bool {
        index + 2 < line.count && line[index] == "\"" && line[index + 1] == "\"" && line[index + 2] == "\""
    }

    /// Returns the index after the closing delimiter when a `"""` string opens
    /// and closes on the same line, or nil when it stays open.
    private static func scanMultilineStringOpen(_ line: [Character], at index: Int, pounds: Int) -> Int? {
        var i = index + 3
        while i < line.count {
            if let after = closesMultilineString(line, at: i, pounds: pounds) { return after }
            i += 1
        }
        return nil
    }

    /// A `"""` closes a multiline string, and in a raw string it must be
    /// followed by the same number of pounds the opener used.
    private static func closesMultilineString(_ line: [Character], at index: Int, pounds: Int) -> Int? {
        guard isTripleQuote(line, at: index) else { return nil }
        guard pounds > 0 else { return index + 3 }
        var i = index + 3
        var seen = 0
        while i < line.count, line[i] == "#", seen < pounds { seen += 1; i += 1 }
        return seen == pounds ? i : nil
    }

    /// Returns the index just past the string. An unterminated string ends at
    /// the end of the line rather than swallowing the rest of the file, so one
    /// stray quote cannot blind the lexer to everything after it.
    private static func scanSingleLineString(_ line: [Character], from index: Int, pounds: Int, escapes: Bool) -> Int {
        var i = index + 1
        while i < line.count {
            if escapes, line[i] == "\\" {
                i += 2
                continue
            }
            if line[i] == "\"" {
                guard pounds > 0 else { return i + 1 }
                var seen = 0
                var j = i + 1
                while j < line.count, line[j] == "#", seen < pounds { seen += 1; j += 1 }
                if seen == pounds { return j }
                i += 1
                continue
            }
            i += 1
        }
        return line.count
    }

    private static func scanCharacterLiteral(_ line: [Character], from index: Int) -> Int {
        var i = index + 1
        while i < line.count {
            if line[i] == "\\" { i += 2; continue }
            if line[i] == "'" { return i + 1 }
            i += 1
        }
        return line.count
    }
}
