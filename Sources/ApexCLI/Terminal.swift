import ApexCore
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// Writes command output. Styling is decided once, here, and machine-readable
/// output is never styled.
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

    func write(_ text: String) {
        guard !quiet else { return }
        print(text)
    }

    /// Machine-readable output, never suppressed by --quiet and never styled.
    func writeData(_ text: String) {
        print(text)
    }

    func writeError(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    func note(_ text: String) {
        guard !quiet else { return }
        writeError(colorEnabled ? "\u{001B}[90m\(text)\u{001B}[0m" : text)
    }

    func failure(_ text: String) {
        writeError(colorEnabled ? "\u{001B}[31merror:\u{001B}[0m \(text)" : "error: \(text)")
    }
}
