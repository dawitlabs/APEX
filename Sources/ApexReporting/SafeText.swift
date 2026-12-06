import Foundation

/// Keeps text APEX did not write from becoming structure in a report.
///
/// Almost everything in an APEX report comes out of the inspected project: file
/// paths, identifiers, token names, rule messages built from source text, a
/// trace producer's notes, a capability rationale, a model id. All of it is
/// attacker-adjacent — a pull request can add a file whose name is
/// `` `x`](http://example.invalid) `` — and a Markdown report is routinely
/// attached to a pull request or pasted into an issue.
///
/// ## What this does
///
/// Two things, in order. It removes characters that control a renderer or a
/// terminal rather than appearing in it: the C0 and C1 ranges, the delete
/// character, the Unicode line and paragraph separators, the zero-width
/// characters and the bidirectional overrides. A right-to-left override inside
/// a path is enough to make a report read as the opposite of what it says, and
/// it is invisible. Then it backslash-escapes the inline Markdown
/// metacharacters, `|` included, because an unescaped pipe inside a table cell
/// silently adds a column.
///
/// ## What this does not do
///
/// **Escaping Markdown does not make a report safe to render.** It makes the
/// text APEX emits unable to *introduce* Markdown or HTML structure. It says
/// nothing about what a particular renderer does downstream: a renderer with
/// its own extensions, a template engine that interpolates the output again, a
/// chat client that linkifies bare text, or a viewer that resolves a relative
/// reference will each behave in ways this function cannot anticipate. Treat a
/// report as untrusted content wherever it lands, and do not render one as HTML
/// without a sanitizer.
///
/// JSON output is not escaped here and does not need to be: `JSONEncoder`
/// encodes a string as a string, and the control characters are removed from
/// the Markdown path only because Markdown has no way to represent them.
public enum SafeText {
    /// Characters that act on the renderer instead of appearing in it.
    static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F, 0x80...0x9F: return true
        // Line and paragraph separators: a line break Markdown cannot show.
        case 0x2028, 0x2029: return true
        // Zero-width and directional formatting. Invisible, and enough to
        // reverse how a path reads.
        case 0x200B...0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF: return true
        default: return false
        }
    }

    /// Inline Markdown metacharacters. `|` is here because of tables; `<` and
    /// `>` because a Markdown renderer may pass raw HTML through.
    private static let escapable: Set<Character> = [
        "\\", "`", "*", "_", "[", "]", "<", ">", "|", "~",
    ]

    /// Strips the control characters and folds tabs and newlines to spaces.
    /// Used where the output is plain text rather than Markdown.
    public static func plain(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        for character in raw {
            if character == "\n" || character == "\r" || character == "\t" {
                result.append(" ")
                continue
            }
            if character.unicodeScalars.contains(where: isControl) { continue }
            result.append(character)
        }
        return result
    }

    /// Strips the control characters, then escapes inline Markdown structure.
    public static func markdown(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        for character in plain(raw) {
            if escapable.contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }
}

/// One line of a Markdown report, with every interpolated value escaped.
///
/// The point of the type is that it cannot be built from a `String` variable:
/// `lines.append(someUntrustedValue)` does not compile, and
/// `lines.append("\(someUntrustedValue)")` escapes it. The literal parts of the
/// interpolation are the renderer's own structure and pass through untouched,
/// so a renderer becomes safe by changing one declaration rather than by
/// remembering to wrap every value.
///
/// A value that genuinely must emit structure uses `\(raw:)`, which is
/// deliberately ugly to write and easy to grep for.
public struct MarkdownLine: Sendable, Equatable, ExpressibleByStringLiteral,
                            ExpressibleByStringInterpolation {
    public let text: String

    public init(stringLiteral value: String) {
        // A literal in a renderer's own source is the renderer's structure.
        text = value
    }

    public init(stringInterpolation: Interpolation) {
        text = stringInterpolation.accumulated
    }

    /// For a value already built as safe Markdown, or for a static label.
    public init(raw: String) {
        text = raw
    }

    public struct Interpolation: StringInterpolationProtocol, Sendable {
        var accumulated = ""

        public init(literalCapacity: Int, interpolationCount: Int) {
            accumulated.reserveCapacity(literalCapacity + interpolationCount * 16)
        }

        public mutating func appendLiteral(_ literal: String) {
            accumulated += literal
        }

        /// The case that matters: every string from the inspected project.
        public mutating func appendInterpolation(_ value: String) {
            accumulated += SafeText.markdown(value)
        }

        public mutating func appendInterpolation(_ value: String?) {
            accumulated += value.map(SafeText.markdown) ?? ""
        }

        /// Numbers, booleans, dates and enumeration cases. APEX produces these
        /// itself and none of them can carry Markdown structure.
        public mutating func appendInterpolation<Value>(_ value: Value) {
            accumulated += String(describing: value)
        }

        /// Structure the renderer builds on purpose. Grep for `raw:` to review
        /// every one of them.
        public mutating func appendInterpolation(raw value: String) {
            accumulated += value
        }
    }
}

public extension Array where Element == MarkdownLine {
    /// The rendered document.
    func joinedDocument() -> String {
        map(\.text).joined(separator: "\n")
    }
}
