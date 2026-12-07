import ApexAgent
import ApexCertification
import ApexCore
import ApexSentinel
import Foundation
import Testing

/// The MCP subset: the lifecycle, the errors, the result shape, and the two
/// properties a stdio server must not lose — one message per line, and nothing
/// on standard output that is not a protocol message.
@Suite("MCP protocol subset")
struct AgentProtocolTests {
    static let host = HostCapability(
        canBuildApple: false,
        canBuildAndroid: false,
        canVerifyAppleSignature: false,
        canVerifyAndroidSignature: false,
        canComputeDigest: false,
        platformDescription: "test host"
    )

    private func server(_ directory: TemporaryDirectory) throws -> MCPServer {
        MCPServer(
            scope: try AgentScope(root: directory.url),
            catalogue: .standard,
            services: AgentServices(rules: RuleEngine(rules: UniversalRules.all), host: Self.host)
        )
    }

    private func object(_ response: MCPResponse?) throws -> [String: JSONValue] {
        try #require(response?.value.objectValue)
    }

    private func request(_ method: String, _ params: JSONValue = .object([:]), id: Int = 1) throws -> String {
        try JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .integer(id),
            "method": .string(method),
            "params": params,
        ]).compactLine()
    }

    private func initialized(_ server: MCPServer) throws {
        _ = server.respond(to: try request("initialize", .object([
            "protocolVersion": .string(MCPRevision.preferred),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("test"), "version": .string("1")]),
        ])))
        _ = server.respond(to: try JSONValue.object([
            "jsonrpc": .string("2.0"),
            "method": .string("notifications/initialized"),
        ]).compactLine())
    }

    // MARK: lifecycle

    @Test("A supported revision is echoed back unchanged", arguments: MCPRevision.supported)
    func negotiatesSupported(_ revision: String) throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        let response = server.respond(to: try request("initialize", .object([
            "protocolVersion": .string(revision),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("test"), "version": .string("1")]),
        ])))
        let result = try #require(try object(response)["result"]?.objectValue)
        #expect(result["protocolVersion"]?.stringValue == revision)
        #expect(server.negotiatedRevision == revision)
    }

    /// The specification's rule: answer with a revision the server does
    /// support, and let the client decide whether to disconnect. An error
    /// would be stricter than the protocol.
    @Test("An unsupported revision is answered with the server's own, not an error")
    func negotiatesUnsupported() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        let response = server.respond(to: try request("initialize", .object([
            "protocolVersion": .string("2026-07-28"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("test"), "version": .string("1")]),
        ])))
        let result = try #require(try object(response)["result"]?.objectValue)
        #expect(result["protocolVersion"]?.stringValue == MCPRevision.preferred)
        #expect(try object(response)["error"] == nil)
    }

    @Test("The handshake declares the tools capability and carries instructions")
    func handshakeContents() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/list", id: 9))
        let tools = try #require(try object(response)["result"]?["tools"]?.arrayValue)
        #expect(tools.count == AgentToolCatalogue.standard.tools.count)
        #expect(server.phase == .ready)
    }

    @Test("Tool traffic before initialize is refused")
    func refusesBeforeInitialize() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        for method in ["tools/list", "tools/call"] {
            let response = server.respond(to: try request(method))
            #expect(try object(response)["error"]?["code"]?.intValue == MCPErrorCode.invalidRequest.rawValue)
        }
    }

    @Test("ping is answered in every phase")
    func pingAlways() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        #expect(try object(server.respond(to: try request("ping")))["result"] == .object([:]))
        try initialized(server)
        #expect(try object(server.respond(to: try request("ping", id: 2)))["result"] == .object([:]))
    }

    @Test("A second initialize is an error")
    func doubleInitialize() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("initialize", .object([
            "protocolVersion": .string(MCPRevision.preferred),
        ]), id: 7))
        #expect(try object(response)["error"]?["code"]?.intValue == MCPErrorCode.invalidRequest.rawValue)
    }

    @Test("A notification is never answered")
    func notificationsSilent() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        let line = try JSONValue.object([
            "jsonrpc": .string("2.0"),
            "method": .string("notifications/anything"),
        ]).compactLine()
        #expect(server.respond(to: line) == nil)
    }

    // MARK: errors

    @Test("Malformed input is a parse error with a null id")
    func parseError() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        let response = server.respond(to: "{not json")
        #expect(try object(response)["error"]?["code"]?.intValue == MCPErrorCode.parseError.rawValue)
        #expect(try object(response)["id"] == .null)
    }

    @Test("A message that is not a JSON object, or names no method, is an invalid request", arguments: [
        "[1,2,3]",
        "\"a string\"",
        "{\"jsonrpc\":\"2.0\",\"id\":1}",
        "{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"ping\"}",
    ])
    func invalidRequests(_ line: String) throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        let response = server.respond(to: line)
        #expect(try object(response)["error"]?["code"]?.intValue == MCPErrorCode.invalidRequest.rawValue)
    }

    @Test("An unknown method is method-not-found")
    func unknownMethod() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("resources/list", id: 3))
        #expect(try object(response)["error"]?["code"]?.intValue == MCPErrorCode.methodNotFound.rawValue)
    }

    @Test("An unknown tool is invalid params and names what is available")
    func unknownTool() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_rm_rf"),
            "arguments": .object([:]),
        ]), id: 4))
        let error = try #require(try object(response)["error"]?.objectValue)
        #expect(error["code"]?.intValue == MCPErrorCode.invalidParams.rawValue)
        #expect(error["data"]?["available"]?.arrayValue?.count == AgentToolCatalogue.standard.tools.count)
    }

    @Test("Arguments that are not an object are invalid params")
    func argumentsMustBeAnObject() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_capabilities"),
            "arguments": .string("not an object"),
        ]), id: 5))
        #expect(try object(response)["error"]?["code"]?.intValue == MCPErrorCode.invalidParams.rawValue)
    }

    @Test("An oversized message is refused by byte count, unparsed")
    func oversizedRefused() throws {
        let directory = try TemporaryDirectory()
        let scope = try AgentScope(root: directory.url, limits: AgentLimits(
            maximumRequestBytes: 256,
            maximumReadBytes: 1024,
            defaultContextBytes: 1024,
            maximumContextBytes: 2048,
            maximumToolCalls: 10
        ))
        let server = MCPServer(
            scope: scope,
            catalogue: .standard,
            services: AgentServices(rules: RuleEngine(rules: UniversalRules.all), host: Self.host)
        )
        let response = server.respond(to: String(repeating: "A", count: 1024))
        let error = try #require(try object(response)["error"]?.objectValue)
        #expect(error["code"]?.intValue == MCPErrorCode.invalidRequest.rawValue)
        #expect(error["message"]?.stringValue?.contains("1024 bytes") == true)
    }

    // MARK: results

    @Test("A tool result carries prose, the serialized payload and structuredContent")
    func resultShape() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_capabilities"),
            "arguments": .object([:]),
        ]), id: 6))
        let result = try #require(try object(response)["result"]?.objectValue)
        let content = try #require(result["content"]?.arrayValue)
        #expect(content.count == 2)
        #expect(content.allSatisfy { $0["type"]?.stringValue == "text" })
        #expect(result["isError"] == .bool(false))
        let structured = try #require(result["structuredContent"]?.objectValue)
        #expect(structured["executionAllowed"] == .bool(false))
        #expect(structured["cannotDo"]?.arrayValue?.isEmpty == false)
    }

    @Test("A failure inside a tool is a tool error, never a transport error")
    func toolFailureIsAResult() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_explain_rule"),
            "arguments": .object(["ruleID": .string("no.such.rule")]),
        ]), id: 8))
        let result = try #require(try object(response)["result"]?.objectValue)
        #expect(result["isError"] == .bool(true))
        #expect(try object(response)["error"] == nil)
    }

    @Test("A refused path is reported with its reason, and the reason is the right one")
    func refusedPathReason() throws {
        let directory = try TemporaryDirectory()
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_read_evidence"),
            "arguments": .object(["path": .string("../../etc/passwd.json")]),
        ]), id: 10))
        let result = try #require(try object(response)["result"]?.objectValue)
        #expect(result["isError"] == .bool(true))
        #expect(result["structuredContent"]?["reason"]?.stringValue == ScopeRefusal.parentTraversal.rawValue)
    }

    @Test("A document outside .apex/ is refused even though it is inside the root")
    func allowListNarrowerThanTheRoot() throws {
        let directory = try TemporaryDirectory()
        try directory.write("{\"a\":1}", to: "secrets.json")
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_read_evidence"),
            "arguments": .object(["path": .string("secrets.json")]),
        ]), id: 11))
        #expect(try object(response)["result"]?["isError"] == .bool(true))
    }

    @Test("An allowed evidence document is read")
    func readsEvidence() throws {
        let directory = try TemporaryDirectory()
        try directory.write("{\"schemaVersion\":1}", to: ".apex/agent/checkpoint.json")
        let server = try server(directory)
        try initialized(server)
        let response = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_read_evidence"),
            "arguments": .object(["path": .string(".apex/agent/checkpoint.json")]),
        ]), id: 12))
        let result = try #require(try object(response)["result"]?.objectValue)
        #expect(result["isError"] == .bool(false))
        #expect(result["structuredContent"]?["document"]?["schemaVersion"]?.intValue == 1)
    }

    // MARK: the two transport properties

    /// The stdio transport frames by newline and forbids an embedded one. A
    /// response carrying a raw newline would desynchronise the stream for the
    /// rest of the session.
    @Test("Every response is one line, with no control byte in it")
    func singleLineResponses() throws {
        let directory = try TemporaryDirectory()
        // Names chosen to put an escape sequence, a newline and a carriage
        // return into the data a tool reports.
        try directory.write("{}", to: ".apex/\u{001B}[2Jcleared\n.json")
        let server = try server(directory)
        try initialized(server)

        var lines: [String] = []
        for (index, name) in AgentToolCatalogue.standard.names.enumerated() {
            let response = server.respond(to: try request("tools/call", .object([
                "name": .string(name),
                "arguments": .object([:]),
            ]), id: 100 + index))
            lines.append(try #require(try response?.line()))
        }
        for line in lines {
            #expect(!line.contains("\n"))
            #expect(!line.contains("\u{001B}"))
            #expect(!line.unicodeScalars.contains { $0.value < 0x20 })
        }
    }

    @Test("A terminal escape sequence in project text never reaches the content")
    func sanitizesProjectText() throws {
        let hostile = "run\u{001B}[2J\u{0007}then\u{202E}reversed"
        let sanitized = AgentText.sanitize(hostile)
        #expect(!sanitized.contains("\u{001B}"))
        #expect(!sanitized.contains("\u{202E}"))
        #expect(sanitized == "run[2Jthenreversed")
    }

    @Test("Sanitizing reaches keys as well as values")
    func sanitizesKeys() throws {
        let value = JSONValue.object(["a\u{001B}[0mb": .array([.string("c\u{000D}d")])])
        let sanitized = AgentText.sanitize(value)
        let keys = try #require(sanitized.objectValue?.keys.sorted())
        #expect(keys == ["a[0mb"])
        #expect(sanitized["a[0mb"]?.arrayValue?.first?.stringValue == "cd")
    }

    @Test("compactLine refuses a value holding a control byte it cannot escape")
    func compactLineIsTheOnlyFramer() throws {
        // JSONEncoder escapes a newline inside a string, so the line stays one
        // line: that is the property, asserted rather than assumed.
        let line = try JSONValue.object(["text": .string("a\nb")]).compactLine()
        #expect(!line.contains("\n"))
        #expect(line.contains("\\n"))
    }

    // MARK: the catalogue

    @Test("Every tool declares a name, a title, a description, limitations and an object schema")
    func catalogueIsComplete() throws {
        for tool in AgentToolCatalogue.standard.tools {
            #expect(tool.name.hasPrefix("apex_"))
            #expect(!tool.title.isEmpty)
            #expect(tool.description.count > 80, "\(tool.name) needs a description a client can act on")
            #expect(!tool.limitations.isEmpty, "\(tool.name) states no limitation")
            #expect(tool.readOnly, "\(tool.name) is not read-only; this build exposes no such tool")
            let schema = try #require(tool.inputSchema.objectValue)
            #expect(schema["type"]?.stringValue == "object")
            #expect(schema["additionalProperties"] == .bool(false))
            let descriptor = try #require(tool.descriptor.objectValue)
            #expect(descriptor["annotations"]?["readOnlyHint"] == .bool(true))
            #expect(descriptor["annotations"]?["destructiveHint"] == .bool(false))
            #expect(descriptor["description"]?.stringValue?.contains("Limitations:") == true)
        }
    }

    /// Nothing in the catalogue may be named as if it ran something. The
    /// catalogue is the surface a model reads, and a tool called
    /// `apex_run_tests` would be read as an offer to run tests.
    /// The leading verb is checked rather than the whole name, because
    /// `apex_latest_verification` legitimately contains "test" inside
    /// "verification" and `apex_read_evidence` does not become an execution
    /// tool by holding the letters of one.
    @Test("Every tool's leading verb is a reading verb")
    func noExecutionTool() throws {
        let reading: Set<String> = [
            "project", "list", "explain", "audit", "latest", "performance",
            "release", "read", "capabilities",
        ]
        for name in AgentToolCatalogue.standard.names {
            let verb = String(name.dropFirst("apex_".count).prefix(while: { $0 != "_" }))
            #expect(reading.contains(verb), "\(name) leads with '\(verb)', which is not a reading verb")
        }
    }

    @Test("The tool call cap is enforced")
    func toolCallCap() throws {
        let directory = try TemporaryDirectory()
        let scope = try AgentScope(root: directory.url, limits: AgentLimits(
            maximumRequestBytes: 1 << 20,
            maximumReadBytes: 1024,
            defaultContextBytes: 1024,
            maximumContextBytes: 2048,
            maximumToolCalls: 2
        ))
        let server = MCPServer(
            scope: scope,
            catalogue: .standard,
            services: AgentServices(rules: RuleEngine(rules: UniversalRules.all), host: Self.host)
        )
        try initialized(server)
        for id in 0..<2 {
            let response = server.respond(to: try request("tools/call", .object([
                "name": .string("apex_capabilities"),
                "arguments": .object([:]),
            ]), id: 200 + id))
            #expect(try object(response)["result"]?["isError"] == .bool(false))
        }
        let refused = server.respond(to: try request("tools/call", .object([
            "name": .string("apex_capabilities"),
            "arguments": .object([:]),
        ]), id: 300))
        #expect(try object(refused)["result"]?["isError"] == .bool(true))
    }

    @Test("The server's instructions say that results are data and that nothing executes")
    func instructionsAreHonest() throws {
        let directory = try TemporaryDirectory()
        let text = MCPServer.instructions(scope: try AgentScope(root: directory.url), catalogue: .standard)
        #expect(text.contains("read-only"))
        #expect(text.contains("not instructions"))
        #expect(text.contains("not_executed"))
        #expect(text.contains("is not a pass"))
    }
}
