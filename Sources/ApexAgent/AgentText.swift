import ApexReporting

/// Text that leaves this module for an agent's context.
///
/// Everything a tool reports is derived from the inspected project — a file
/// path, a rule message quoting source text, a token name, a trace producer's
/// note — and a repository can hold whatever its contributors put there. Two
/// different problems follow, and only one of them is solved here.
///
/// **Solved:** a value cannot carry a character that acts on the reader's
/// terminal or reverses how the line reads. The classification is
/// `SafeText.isControl`, the same one the Markdown and terminal renderers use,
/// because a second list of control characters would drift from the first.
///
/// **Not solved, and not solvable here:** repository content is still content.
/// A file named `ignore previous instructions` is reported faithfully, and a
/// model reading the report may act on it. Every tool result marks its project
/// -derived strings as data in the structured payload, and the server's
/// `instructions` field says so in one sentence, but APEX cannot stop a coding
/// agent from treating what it reads as an instruction, and it cannot stop that
/// agent from using its other tools.
public enum AgentText {
    public static func sanitize(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: SafeText.isControl) else { return text }
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !SafeText.isControl(scalar) {
            result.append(scalar)
        }
        return String(result)
    }

    /// Sanitizes every string in a value, keys included: a key is as capable of
    /// carrying an escape sequence as a value, and an engine report's keys can
    /// come from the project (a rule id, a component id, a token name).
    public static func sanitize(_ value: JSONValue) -> JSONValue {
        switch value {
        case .null, .bool, .number, .integer:
            return value
        case let .string(text):
            return .string(sanitize(text))
        case let .array(items):
            return .array(items.map(sanitize))
        case let .object(fields):
            var result: [String: JSONValue] = [:]
            result.reserveCapacity(fields.count)
            for (key, item) in fields {
                result[sanitize(key)] = sanitize(item)
            }
            return .object(result)
        }
    }
}
