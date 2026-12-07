import ApexAgent
import ApexCore
import Foundation
import Testing

/// The boundary that makes every MCP tool safe: one project root, established
/// when the process starts, and every path a client names confined to it.
@Suite("Agent scope confinement")
struct AgentScopeTests {
    private func scope(_ directory: TemporaryDirectory) throws -> AgentScope {
        try AgentScope(root: directory.url)
    }

    @Test("A relative path inside the root resolves")
    func insideRoot() throws {
        let directory = try TemporaryDirectory()
        try directory.write("{}", to: ".apex/evidence/run.json")
        let resolved = try scope(directory).resolve(".apex/evidence/run.json")
        #expect(resolved.lastPathComponent == "run.json")
    }

    @Test("An absolute path outside the root is refused as outside_root")
    func absoluteOutside() throws {
        let directory = try TemporaryDirectory()
        let error = #expect(throws: ScopeError.self) {
            try scope(directory).resolve("/etc/passwd")
        }
        #expect(error?.refusal == .outsideRoot)
    }

    @Test("A parent traversal is refused, however it is spelled", arguments: [
        "../outside.json",
        "../../outside.json",
        ".apex/../../outside.json",
        "a/b/../../../outside.json",
        "./../outside.json",
    ])
    func traversal(_ requested: String) throws {
        let directory = try TemporaryDirectory()
        let error = #expect(throws: ScopeError.self) {
            try scope(directory).resolve(requested)
        }
        #expect(error?.refusal == .parentTraversal)
    }

    @Test("A symbolic link leading outside the root is refused")
    func symbolicLinkEscape() throws {
        let directory = try TemporaryDirectory()
        let outside = try TemporaryDirectory()
        try outside.write("secret", to: "secret.json")
        let link = directory.url.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.url)

        let error = #expect(throws: ScopeError.self) {
            try scope(directory).resolve("escape/secret.json")
        }
        #expect(error?.refusal == .symbolicLinkEscape)
    }

    @Test("A symbolic link inside the root is followed")
    func symbolicLinkInside() throws {
        let directory = try TemporaryDirectory()
        try directory.write("{}", to: "real/run.json")
        let link = directory.url.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: directory.url.appendingPathComponent("real")
        )
        let resolved = try scope(directory).resolve("linked/run.json")
        #expect(resolved.path.hasSuffix("real/run.json"))
    }

    @Test("An empty path and a path holding NUL are malformed")
    func malformed() throws {
        let directory = try TemporaryDirectory()
        for requested in ["", "a\0b"] {
            let error = #expect(throws: ScopeError.self) {
                try scope(directory).resolve(requested)
            }
            #expect(error?.refusal == .malformed)
        }
    }

    /// A string prefix test would accept this. The containment check is
    /// component-wise precisely so that it does not.
    @Test("A sibling directory whose name begins with the root's name is outside")
    func siblingPrefix() throws {
        let parent = try TemporaryDirectory()
        let root = try parent.makeDirectory("project")
        _ = try parent.write("secret", to: "project-secrets/secret.json")
        let scope = try AgentScope(root: root)
        let error = #expect(throws: ScopeError.self) {
            try scope.resolve(parent.url.appendingPathComponent("project-secrets/secret.json").path)
        }
        #expect(error?.refusal == .outsideRoot)
    }

    @Test("A file larger than the read budget is refused rather than truncated")
    func readBudget() throws {
        let directory = try TemporaryDirectory()
        try directory.write(String(repeating: "x", count: 4096), to: "big.json")
        let scope = try AgentScope(root: directory.url, limits: AgentLimits(
            maximumRequestBytes: 1024,
            maximumReadBytes: 512,
            defaultContextBytes: 2048,
            maximumContextBytes: 4096,
            maximumToolCalls: 10
        ))
        #expect(throws: ApexError.self) { try scope.read("big.json") }
    }

    @Test("A relative path is reported, never the operator's filesystem layout")
    func relativeReporting() throws {
        let directory = try TemporaryDirectory()
        let scope = try scope(directory)
        let url = directory.url.appendingPathComponent(".apex/evidence/run.json")
        #expect(scope.relativePath(of: url) == ".apex/evidence/run.json")
    }

    /// The field exists so that a request cannot carry authorization. Nothing
    /// in this build sets it, and the default must stay false: a scope that
    /// defaulted to allowing execution would make every other guard decorative.
    @Test("Execution is refused by default")
    func executionRefusedByDefault() throws {
        let directory = try TemporaryDirectory()
        #expect(try scope(directory).allowsExecution == false)
    }
}
