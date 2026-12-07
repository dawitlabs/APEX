import ApexCore
import Foundation

/// The protocol revisions this server speaks.
///
/// Every revision listed here uses the `initialize` handshake and the
/// `tools/list` and `tools/call` shapes this server implements. The revision
/// published as current on 2026-07-28 replaces that handshake with a different
/// discovery lifecycle, so it is deliberately absent: claiming it while
/// answering `initialize` would be a false compatibility claim
/// (ADR 0022).
public enum MCPRevision {
    /// What this server answers with when it can choose.
    public static let preferred = "2025-11-25"
    /// Newest first, which is also the order the negotiation prefers.
    public static let supported = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// Named in the server's own limitation list rather than implemented.
    public static let knownUnsupported = ["2026-07-28"]
}

/// JSON-RPC 2.0 error codes, plus the one the specification names for a
/// revision this server cannot speak.
public enum MCPErrorCode: Int, Sendable {
    case parseError = -32700
    case invalidRequest = -32600
    case methodNotFound = -32601
    case invalidParams = -32602
    case internalError = -32603
}

/// A message the transport read, far enough decoded to route.
public struct MCPRequest: Sendable {
    public let id: JSONValue?
    public let method: String
    public let params: JSONValue

    public var isNotification: Bool { id == nil }

    /// Decodes one line. A line that is not a JSON object, or whose `method` is
    /// absent, is not a request: the caller answers with a parse or
    /// invalid-request error rather than guessing.
    public enum Decoded: Sendable {
        case request(MCPRequest)
        /// The line was not a request, and this is the answer to send.
        case rejected(MCPResponse)
    }

    public static func decode(line: String) -> Decoded {
        guard let data = line.data(using: .utf8),
              let value = try? ApexJSON.decoder().decode(JSONValue.self, from: data)
        else {
            return .rejected(.error(id: .null, code: .parseError, message: "the message is not valid JSON"))
        }
        guard let object = value.objectValue else {
            return .rejected(.error(id: .null, code: .invalidRequest, message: "the message is not a JSON object"))
        }
        // An id of null is not an id: the specification forbids it, and reading
        // it as one would make a response impossible to match.
        let id: JSONValue? = {
            guard let candidate = object["id"], !candidate.isNull else { return nil }
            return candidate
        }()
        guard let method = object["method"]?.stringValue else {
            return .rejected(.error(id: id ?? .null, code: .invalidRequest, message: "the message names no method"))
        }
        guard object["jsonrpc"]?.stringValue == "2.0" else {
            return .rejected(.error(id: id ?? .null, code: .invalidRequest, message: "jsonrpc must be \"2.0\""))
        }
        return .request(MCPRequest(id: id, method: method, params: object["params"] ?? .object([:])))
    }
}

/// A message to write back, or nothing when the request was a notification.
public struct MCPResponse: Sendable {
    public let value: JSONValue

    public static func result(id: JSONValue, _ result: JSONValue) -> MCPResponse {
        MCPResponse(value: .object(["jsonrpc": .string("2.0"), "id": id, "result": result]))
    }

    public static func error(
        id: JSONValue,
        code: MCPErrorCode,
        message: String,
        data: JSONValue? = nil
    ) -> MCPResponse {
        var error: [String: JSONValue] = [
            "code": .integer(code.rawValue),
            "message": .string(message),
        ]
        if let data { error["data"] = data }
        return MCPResponse(value: .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object(error),
        ]))
    }

    /// The single line this response is written as.
    public func line() throws -> String { try value.compactLine() }
}
