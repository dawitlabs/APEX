import ApexCore
import ApexReporting
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// Writes command output. Styling is decided once, here, and machine-readable
/// output is never styled.
///
/// Human-facing output takes a ``TerminalLine`` rather than a `String`, so a
/// value from the inspected project cannot carry an escape sequence, a carriage
/// return or a bidirectional override into the terminal: a literal in this
/// repository's own source is structure, and anything interpolated is
/// sanitized. ``writeDocument(_:)`` is the one declared exception and takes
/// only a document a renderer has already assembled from ``TerminalLine`` or
/// ``MarkdownLine``.
struct Terminal: Sendable {
    let colorEnabled: Bool
    let quiet: Bool

    init(colorEnabled: Bool, quiet: Bool = false) {
        self.colorEnabled = colorEnabled
        self.quiet = quiet
    }

    /// Colour is used only on a real terminal, and only when nothing asks for
    /// plain output. NO_COLOR is honoured: https://no-color.org
    static func shouldUseColor(noColorFlag: Bool, jsonOutput: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if noColorFlag || jsonOutput { return false }
        if environment["NO_COLOR"] != nil { return false }
        if environment["TERM"] == "dumb" { return false }
        if environment["CI"] != nil { return false }
        return isatty(STDOUT_FILENO) == 1
    }

    func write(_ line: TerminalLine) {
        guard !quiet else { return }
        print(line.text)
    }

    /// A document a renderer assembled, or machine-readable output. Never
    /// suppressed by `--quiet` and never styled here.
    ///
    /// This is the declared seam where the type-level guarantee becomes a
    /// `String`. Everything reaching it is either JSON, which `JSONEncoder`
    /// encodes as data, or a document built from ``TerminalLine`` or
    /// ``MarkdownLine``; both have already sanitized every value they carry.
    func writeDocument(_ text: String) {
        print(text)
    }

    /// Machine-readable output: JSON APEX encoded itself.
    func writeData(_ text: String) {
        print(text)
    }

    /// Help text and other documents APEX owns outright, on stderr.
    func writeErrorDocument(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    func writeError(_ line: TerminalLine) {
        FileHandle.standardError.write(Data((line.text + "\n").utf8))
    }

    func note(_ line: TerminalLine) {
        guard !quiet else { return }
        writeError(colorEnabled ? TerminalLine(raw: "\u{001B}[90m\(line.text)\u{001B}[0m") : line)
    }

    func failure(_ line: TerminalLine) {
        writeError(colorEnabled
            ? TerminalLine(raw: "\u{001B}[31merror:\u{001B}[0m \(line.text)")
            : TerminalLine(raw: "error: \(line.text)"))
    }
}
