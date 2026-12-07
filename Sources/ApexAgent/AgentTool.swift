import ApexCertification
import ApexCore
import ApexSentinel
import Foundation

/// What a tool produced: a structured payload, one sentence of prose, and
/// whether the attempt failed.
///
/// `isError` is the protocol's tool-execution failure, not a JSON-RPC error: a
/// refused path, an unreadable document and a project that declares nothing are
/// all results, and the client sees why.
public struct AgentToolResult: Sendable {
    public var summary: String
    public var structured: JSONValue
    public var isError: Bool

    public init(summary: String, structured: JSONValue, isError: Bool = false) {
        self.summary = summary
        self.structured = structured
        self.isError = isError
    }

    public static func refusal(_ error: ScopeError) -> AgentToolResult {
        AgentToolResult(
            summary: error.description,
            structured: .object([
                "refused": .bool(true),
                "reason": .string(error.refusal.rawValue),
                "explanation": .string(error.refusal.explanation),
                "requested": .string(error.requested),
            ]),
            isError: true
        )
    }

    public static func failure(_ summary: String, detail: String? = nil) -> AgentToolResult {
        var fields: [String: JSONValue] = ["failed": .bool(true), "summary": .string(summary)]
        if let detail { fields["detail"] = .string(detail) }
        return AgentToolResult(summary: summary, structured: .object(fields), isError: true)
    }
}

/// Everything a tool needs that `ApexAgent` cannot compose for itself.
///
/// The rule registry and the host capability are both handed in by the CLI, for
/// the same reason the certification gate's digests are: this module links
/// neither ecosystem adapter and nothing that can run a process, so it cannot
/// discover either one. A test asserts the module names no process type.
public struct AgentServices: Sendable {
    public let rules: RuleEngine
    public let host: HostCapability
    public let apexVersion: String
    /// What the operator must run to make this server speak: the command the
    /// installer writes into an agent's configuration. Reported by
    /// `apex_capabilities` so an agent can tell a user how to reproduce a
    /// result on the command line.
    public let invocation: [String]

    public init(rules: RuleEngine, host: HostCapability, apexVersion: String = Apex.version, invocation: [String] = []) {
        self.rules = rules
        self.host = host
        self.apexVersion = apexVersion
        self.invocation = invocation
    }
}

public struct AgentToolInvocation: Sendable {
    public let arguments: JSONValue
    public let scope: AgentScope
    public let services: AgentServices

    public init(arguments: JSONValue, scope: AgentScope, services: AgentServices) {
        self.arguments = arguments
        self.scope = scope
        self.services = services
    }

    /// A string argument, sanitized. A tool never reads a raw client string:
    /// an argument is echoed into summaries and into refusal messages.
    public func string(_ name: String) -> String? {
        arguments[name]?.stringValue.map(AgentText.sanitize)
    }

    public func bool(_ name: String) -> Bool? { arguments[name]?.boolValue }

    public func integer(_ name: String) -> Int? { arguments[name]?.intValue }

    public func strings(_ name: String) -> [String] {
        (arguments[name]?.arrayValue ?? []).compactMap { $0.stringValue }.map(AgentText.sanitize)
    }
}

/// One tool, as advertised in `tools/list` and dispatched by `tools/call`.
///
/// `readOnly` is recorded for the catalogue's own documentation and for the
/// `readOnlyHint` annotation. It is not a permission: the specification says a
/// client must treat annotations as untrusted, and in this build the property
/// that actually holds is structural rather than advertised — `ApexAgent` links
/// no module that can spawn a process, and `AgentScope` refuses every path
/// outside the root the process was started with.
public struct AgentTool: Sendable {
    public let name: String
    public let title: String
    public let description: String
    public let limitations: [String]
    public let inputSchema: JSONValue
    public let readOnly: Bool
    let run: @Sendable (AgentToolInvocation) throws -> AgentToolResult

    public init(
        name: String,
        title: String,
        description: String,
        limitations: [String],
        inputSchema: JSONValue = AgentTool.schema(),
        readOnly: Bool = true,
        run: @escaping @Sendable (AgentToolInvocation) throws -> AgentToolResult
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.limitations = limitations
        self.readOnly = readOnly
        self.run = run
    }

    /// The `tools/list` entry. `annotations` carries the hints the revision
    /// defines; the description carries the limitations, because a limitation a
    /// client has to opt into reading is a limitation nobody reads.
    public var descriptor: JSONValue {
        var text = description
        if !limitations.isEmpty {
            text += "\n\nLimitations: " + limitations.joined(separator: " ")
        }
        return .object([
            "name": .string(name),
            "title": .string(title),
            "description": .string(text),
            "inputSchema": inputSchema,
            "annotations": .object([
                "title": .string(title),
                "readOnlyHint": .bool(readOnly),
                "destructiveHint": .bool(false),
                "idempotentHint": .bool(true),
                "openWorldHint": .bool(false),
            ]),
        ])
    }

    /// A schema for a tool whose arguments are all optional strings and flags.
    public static func schema(
        properties: [String: JSONValue] = [:],
        required: [String] = []
    ) -> JSONValue {
        var fields: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties),
            "additionalProperties": .bool(false),
        ]
        if !required.isEmpty { fields["required"] = .strings(required) }
        return .object(fields)
    }

    public static func property(_ type: String, _ description: String) -> JSONValue {
        .object(["type": .string(type), "description": .string(description)])
    }

    public static func enumeration(_ cases: [String], _ description: String) -> JSONValue {
        .object([
            "type": .string("string"),
            "enum": .strings(cases),
            "description": .string(description),
        ])
    }
}

/// The tools this server exposes, in a fixed order.
public struct AgentToolCatalogue: Sendable {
    public let tools: [AgentTool]

    public init(tools: [AgentTool]) {
        self.tools = tools
    }

    public func tool(named name: String) -> AgentTool? {
        tools.first { $0.name == name }
    }

    public var names: [String] { tools.map(\.name) }

    public func invoke(_ name: String, _ invocation: AgentToolInvocation) throws -> AgentToolResult {
        guard let tool = tool(named: name) else {
            throw ScopeError(refusal: .notAuthorized, requested: name)
        }
        return try tool.run(invocation)
    }
}
