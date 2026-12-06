import ApexCore
import Foundation

/// Reads the subset of an XML property list these rules need.
///
/// Built on the bounded `XMLReader`, which refuses `<!DOCTYPE` outright and
/// expands only the five predefined entities, so reading a project's plist
/// cannot reach the filesystem or the network.
///
/// A **binary** plist is refused rather than guessed at. That matters: the
/// alternative is reporting "no arbitrary loads found" about a file whose
/// contents were never read.
public enum PropertyList {
    public enum Value: Equatable {
        case boolean(Bool)
        case string(String)
        case dictionary([String: Value])
        case array([Value])
        case other(String)

        public var booleanValue: Bool? {
            if case .boolean(let value) = self { return value }
            return nil
        }

        public var dictionaryValue: [String: Value]? {
            if case .dictionary(let value) = self { return value }
            return nil
        }
    }

    public enum ReadFailure: Error, Equatable {
        case binaryFormat
        case notAPropertyList(String)
        case refused(String)

        public var describe: String {
            switch self {
            case .binaryFormat:
                return "is a binary property list, which APEX does not parse, so nothing in it was read"
            case .notAPropertyList(let detail):
                return "is not a property list APEX can read: \(detail)"
            case .refused(let detail):
                return "was refused by the bounded XML reader: \(detail)"
            }
        }
    }

    public static func read(_ text: String) -> Result<[String: Value], ReadFailure> {
        if text.hasPrefix("bplist") { return .failure(.binaryFormat) }
        guard let data = text.data(using: .utf8) else {
            return .failure(.notAPropertyList("not valid UTF-8"))
        }
        let root: XMLNode
        do {
            root = try XMLReader.parse(data)
        } catch let error as XMLReaderError {
            return .failure(.refused(error.description))
        } catch {
            return .failure(.refused(String(describing: error)))
        }
        guard root.name == "plist" else {
            return .failure(.notAPropertyList("root element is '\(root.name)', not 'plist'"))
        }
        guard let dictionary = root.children.first(where: { $0.name == "dict" }) else {
            return .failure(.notAPropertyList("the plist holds no top-level dict"))
        }
        return .success(parseDictionary(dictionary))
    }

    /// A plist `<dict>` is a flat sequence of `<key>` followed by its value
    /// element, which is why this pairs adjacent children rather than nesting.
    public static func parseDictionary(_ node: XMLNode) -> [String: Value] {
        var result: [String: Value] = [:]
        var pendingKey: String?
        for child in node.children {
            if child.name == "key" {
                pendingKey = child.text
                continue
            }
            guard let key = pendingKey else { continue }
            result[key] = parseValue(child)
            pendingKey = nil
        }
        return result
    }

    public static func parseValue(_ node: XMLNode) -> Value {
        switch node.name {
        case "true": return .boolean(true)
        case "false": return .boolean(false)
        case "string": return .string(node.text)
        case "dict": return .dictionary(parseDictionary(node))
        case "array": return .array(node.children.map(parseValue))
        default: return .other(node.text)
        }
    }
}

public extension PropertyList.Value {
    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var arrayValue: [PropertyList.Value]? {
        if case .array(let value) = self { return value }
        return nil
    }

    /// A short, printable rendering for a report. Never the whole value: a
    /// property list in a repository can carry an API key, and an observation
    /// names the key, not what is under it.
    var shortDescription: String {
        switch self {
        case .boolean(let value): return value ? "true" : "false"
        case .string: return "<string>"
        case .dictionary(let value): return "<dict of \(value.count)>"
        case .array(let value): return "<array of \(value.count)>"
        case .other: return "<value>"
        }
    }
}
