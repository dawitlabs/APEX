import ApexCore
import Foundation

/// Parses the Swift compiler's `file:line:column: severity: message` diagnostics.
public enum DiagnosticParser {
    public static func parse(_ output: String, redactor: Redactor, limit: Int = 200) -> [Diagnostic] {
        var diagnostics: [Diagnostic] = []
        for rawLine in output.split(separator: "\n") {
            guard diagnostics.count < limit else { break }
            let line = String(rawLine)
            guard let severity = severity(in: line) else { continue }
            guard let marker = line.range(of: ": \(severity.rawValue): ") else { continue }
            let location = String(line[line.startIndex..<marker.lowerBound])
            let message = String(line[marker.upperBound...])
            let parts = location.split(separator: ":").map(String.init)
            guard parts.count >= 3,
                  let lineNumber = Int(parts[parts.count - 2]),
                  let column = Int(parts[parts.count - 1]) else {
                diagnostics.append(Diagnostic(severity: severity, message: redactor.portableText(message)))
                continue
            }
            let file = parts[0..<(parts.count - 2)].joined(separator: ":")
            diagnostics.append(Diagnostic(
                severity: severity,
                file: redactor.portablePath(file),
                line: lineNumber,
                column: column,
                message: redactor.portableText(message)
            ))
        }
        return diagnostics
    }

    private static func severity(in line: String) -> Diagnostic.Severity? {
        if line.contains(": error: ") { return .error }
        if line.contains(": warning: ") { return .warning }
        if line.contains(": note: ") { return .note }
        return nil
    }
}
