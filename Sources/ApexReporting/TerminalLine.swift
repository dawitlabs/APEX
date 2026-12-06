import Foundation

/// One line of terminal output, with every interpolated value sanitized.
///
/// ## The defect this closes
///
/// Until Round 07 the Markdown path was the only one with a boundary. Terminal
/// rendering interpolated project text straight into `[String]` and the
/// renderers wrote their own ANSI into the same strings, so an escape sequence
/// arriving from the inspected project was indistinguishable at the write
/// boundary from an escape sequence the renderer meant. A file named
/// `a\u{001B}[2J` cleared the screen; `\u{001B}[1;1H` repositioned the cursor
/// over output already printed; an OSC 8 sequence put a hyperlink on a finding;
/// OSC 52 reached the clipboard; a carriage return overwrote the line that had
/// just been printed; and a bidirectional override reversed how a path read
/// while staying invisible.
///
/// ## How it closes
///
/// Trust is separated by type rather than by discipline, exactly as
/// ``MarkdownLine`` separates it. A string literal in a renderer's own source
/// is the renderer's structure and passes through untouched; every interpolated
/// `String` goes through ``SafeText/plain(_:)``, which removes the C0 range
/// (`ESC` with it, so no CSI, OSC, DCS or any other escape sequence can be
/// introduced), the C1 range (the 8-bit `CSI` at 0x9B and `OSC` at 0x9D with
/// it), DEL, the line and paragraph separators, the zero-width characters and
/// the bidirectional controls, and folds a tab, a carriage return or a newline
/// to a single space so neither the line nor the surrounding layout can be
/// rewritten.
///
/// `lines.append(someProjectValue)` does not compile. `lines.append("\(someProjectValue)")`
/// compiles and sanitizes. That is the whole mechanism: a renderer becomes safe
/// by changing one declaration rather than by remembering to wrap each value.
///
/// ## Styling is applied to sanitized text, never to untrusted text
///
/// Every renderer's colour helper takes a `String`, sanitizes it and returns a
/// ``TerminalLine`` carrying the ANSI itself. ANSI therefore only ever enters
/// the output from a renderer's own `\u{001B}[…m` literal, applied around text
/// that has already been through `SafeText.plain`. With `--no-color` the helper
/// emits no ANSI at all and the sanitizing is unchanged, so plain output is
/// safe for the same reason rather than by accident.
///
/// ## What this does not do
///
/// It does not make terminal output safe to pipe into a program that
/// reinterprets it, and it says nothing about what a multiplexer, a log
/// collector or a CI web renderer does with the ANSI APEX emits on purpose.
/// `--no-color` removes that too, and `--json` emits no terminal text at all.
///
/// Legitimate Unicode is preserved: an accented path, a CJK component name and
/// an emoji in a commit subject all survive, because none of them controls a
/// terminal.
public struct TerminalLine: Sendable, Equatable, ExpressibleByStringLiteral,
                            ExpressibleByStringInterpolation {
    public let text: String

    public init(stringLiteral value: String) {
        // A literal in a renderer's own source is the renderer's structure.
        text = value
    }

    public init(stringInterpolation: Interpolation) {
        text = stringInterpolation.accumulated
    }

    /// For text already sanitized, or for ANSI the renderer is emitting itself.
    /// Deliberately ugly to write and easy to grep for.
    public init(raw: String) {
        text = raw
    }

    /// Sanitizes a value that arrived as a `String`, with no styling.
    public init(value: String) {
        text = SafeText.plain(value)
    }

    public static func + (lhs: TerminalLine, rhs: TerminalLine) -> TerminalLine {
        TerminalLine(raw: lhs.text + rhs.text)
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
            accumulated += SafeText.plain(value)
        }

        public mutating func appendInterpolation(_ value: String?) {
            accumulated += value.map(SafeText.plain) ?? ""
        }

        /// A line already built through this type, such as a styled label.
        public mutating func appendInterpolation(_ value: TerminalLine) {
            accumulated += value.text
        }

        /// Numbers, booleans, dates and enumeration cases. APEX produces these
        /// itself and none of them can carry a control character.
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

public extension TerminalLine {
    /// Wraps already-sanitized text in an ANSI SGR pair, or returns it
    /// unstyled. The one place ANSI enters terminal output.
    static func styled(_ value: String, _ code: String, color: Bool) -> TerminalLine {
        let safe = SafeText.plain(value)
        return color ? TerminalLine(raw: "\u{001B}[\(code)m\(safe)\u{001B}[0m") : TerminalLine(raw: safe)
    }
}

public extension Array where Element == TerminalLine {
    /// The rendered document. The declared point at which the type-level
    /// guarantee becomes a plain `String`: everything in it has been through
    /// either a renderer literal or `SafeText.plain`.
    func joinedDocument() -> String {
        map(\.text).joined(separator: "\n")
    }
}
