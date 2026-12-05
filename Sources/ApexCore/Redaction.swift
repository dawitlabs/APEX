import Foundation

/// Keeps private paths and credential-shaped values out of persisted reports.
public struct Redactor: Sendable {
    public static let placeholder = "<redacted>"
    public static let projectPlaceholder = "<project>"
    public static let homePlaceholder = "<home>"

    /// Matched against the argument with separators stripped, so `--api-key`,
    /// `--api_key` and `--apikey` are all caught by one entry.
    private static let sensitiveFragments = [
        "apikey", "auth", "bearer", "credential", "passphrase", "password",
        "passwd", "privatekey", "secret", "session", "token",
    ]

    public let projectRoot: String?
    public let homeDirectory: String?
    public let enabled: Bool

    public init(projectRoot: String?, homeDirectory: String? = ProcessInfo.processInfo.environment["HOME"], enabled: Bool = true) {
        self.projectRoot = projectRoot
        self.homeDirectory = homeDirectory
        self.enabled = enabled
    }

    /// Rewrites absolute paths inside the project root or the user's home as placeholders.
    public func portablePath(_ path: String) -> String {
        guard enabled else { return path }
        if let root = projectRoot, !root.isEmpty {
            if path == root { return Self.projectPlaceholder }
            if path.hasPrefix(root + "/") {
                return Self.projectPlaceholder + "/" + String(path.dropFirst(root.count + 1))
            }
        }
        if let home = homeDirectory, !home.isEmpty, home != "/" {
            if path == home { return Self.homePlaceholder }
            if path.hasPrefix(home + "/") {
                return Self.homePlaceholder + "/" + String(path.dropFirst(home.count + 1))
            }
        }
        return path
    }

    /// Replaces absolute paths that appear anywhere inside free text, such as compiler output.
    public func portableText(_ text: String) -> String {
        guard enabled else { return text }
        var result = text
        if let root = projectRoot, !root.isEmpty {
            result = result.replacingOccurrences(of: root, with: Self.projectPlaceholder)
        }
        if let home = homeDirectory, !home.isEmpty, home != "/" {
            result = result.replacingOccurrences(of: home, with: Self.homePlaceholder)
        }
        return result
    }

    /// Redacts `--flag=value` pairs and the value following a credential-shaped flag.
    public func redact(arguments: [String]) -> [String] {
        guard enabled else { return arguments }
        var result: [String] = []
        result.reserveCapacity(arguments.count)
        var redactNext = false
        for argument in arguments {
            if redactNext {
                result.append(Self.placeholder)
                redactNext = false
                continue
            }
            if let separator = argument.firstIndex(of: "="), argument.hasPrefix("-") {
                let key = String(argument[argument.startIndex..<separator])
                if Self.isSensitive(key) {
                    result.append(key + "=" + Self.placeholder)
                    continue
                }
            }
            if argument.hasPrefix("-"), Self.isSensitive(argument) {
                result.append(argument)
                redactNext = true
                continue
            }
            result.append(portablePath(argument))
        }
        return result
    }

    /// Diagnostics parsed out of tool output carry whatever paths the tool
    /// printed, so they are rewritten before they reach a persisted report.
    public func redact(_ diagnostic: Diagnostic) -> Diagnostic {
        var result = diagnostic
        result.file = diagnostic.file.map(portablePath)
        result.message = portableText(diagnostic.message)
        return result
    }

    static func isSensitive(_ text: String) -> Bool {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
        return sensitiveFragments.contains { normalized.contains($0) }
    }

    /// Environment variables are never persisted; this filter exists for the few
    /// values APEX reports deliberately, such as a container image name.
    public static func isSensitiveEnvironmentKey(_ key: String) -> Bool {
        isSensitive(key)
    }
}
