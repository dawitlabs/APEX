import ApexCore
import Foundation
import Testing

@Suite("Configuration")
struct ConfigurationTests {
    @Test("A default configuration validates and round-trips without change")
    func defaultRoundTrips() throws {
        let configuration = try ApexConfiguration.makeDefault(projectName: "Example").validated()
        let decoded = try ApexConfiguration.decode(from: try configuration.encoded())
        #expect(decoded == configuration)
    }

    @Test("Execution of project-controlled code is off by default")
    func executionDefaultsToDenied() {
        let policy = ApexConfiguration.VerificationPolicy()
        #expect(policy.allowBuildExecution == false)
        #expect(policy.allowTestExecution == false)
        #expect(policy.allowManifestExecution == false)
    }

    @Test("An unsupported schema version fails with its own error, not a decoding error")
    func unsupportedSchemaVersion() throws {
        let json = #"{"schemaVersion": 99, "project": {"name": "X"}}"#
        #expect(throws: ApexError.unsupportedSchemaVersion(found: 99, supported: 3)) {
            try ApexConfiguration.decode(from: Data(json.utf8))
        }
    }

    @Test("Invalid JSON is reported as invalid configuration")
    func invalidJSON() throws {
        #expect(throws: ApexError.self) {
            try ApexConfiguration.decode(from: Data("{ not json".utf8))
        }
        do {
            _ = try ApexConfiguration.decode(from: Data("{ not json".utf8))
            Issue.record("expected a throw")
        } catch let error as ApexError {
            #expect(error.exitCode == .usageError)
        }
    }

    @Test("An empty project name is rejected")
    func emptyProjectName() {
        var configuration = ApexConfiguration.makeDefault(projectName: "ok")
        configuration.project.name = "   "
        #expect(throws: ApexError.self) { try configuration.validated() }
    }

    @Test(
        "A configured path that escapes the project root is rejected",
        arguments: ["/etc", "../../elsewhere", "Sources/../../escape"]
    )
    func rejectsEscapingPaths(path: String) {
        var configuration = ApexConfiguration.makeDefault(projectName: "ok")
        configuration.discovery.excludedDirectories = [path]
        #expect(throws: ApexError.self) { try configuration.validated() }
    }

    @Test("Non-positive numeric settings are rejected")
    func rejectsNonPositiveNumbers() {
        var configuration = ApexConfiguration.makeDefault(projectName: "ok")
        configuration.verification.timeoutSeconds = 0
        #expect(throws: ApexError.self) { try configuration.validated() }

        var other = ApexConfiguration.makeDefault(projectName: "ok")
        other.verification.maximumParallelProcesses = 0
        #expect(throws: ApexError.self) { try other.validated() }

        var third = ApexConfiguration.makeDefault(projectName: "ok")
        third.discovery.maximumFileCount = 0
        #expect(throws: ApexError.self) { try third.validated() }
    }

    @Test("Encoded configuration is byte-identical across encodes")
    func deterministicEncoding() throws {
        let configuration = ApexConfiguration.makeDefault(projectName: "Example")
        #expect(try configuration.encoded() == (try configuration.encoded()))
    }

    @Test("A missing configuration reads as nil rather than throwing")
    func missingConfiguration() throws {
        let directory = try TemporaryDirectory()
        let location = try directory.location()
        #expect(try location.loadConfiguration() == nil)
        #expect(throws: ApexError.self) { try location.requireConfiguration() }
    }

    @Test("A project root that does not exist is refused")
    func rejectsMissingRoot() {
        #expect(throws: ApexError.pathNotFound("/apex-does-not-exist")) {
            try ProjectLocation(path: "/apex-does-not-exist")
        }
    }

    @Test("A file is not a project root")
    func rejectsFileAsRoot() throws {
        let directory = try TemporaryDirectory()
        let file = try directory.write("x", to: "a-file.txt")
        #expect(throws: ApexError.notADirectory(file.path)) {
            try ProjectLocation(path: file.path)
        }
    }
}

@Suite("Decoding diagnostics")
struct DecodingDiagnosticTests {
    private struct Row: Decodable {
        let name: String
    }

    private struct Document: Decodable {
        let rows: [Row]
    }

    @Test("An array index reads as a subscript, not as the prose 'Index 1'")
    func arrayIndexPath() {
        // Swift renders an array index as a key whose stringValue is
        // "Index 1", which a reader cannot search their own document for.
        let data = Data(#"{"rows":[{"name":"a"},{"name":5}]}"#.utf8)
        do {
            _ = try JSONDecoder().decode(Document.self, from: data)
            Issue.record("the document should not have decoded")
        } catch let error as DecodingError {
            #expect(DecodingDiagnostic.describe(error) == "rows[1].name is not a String")
        } catch {
            Issue.record("expected a DecodingError, got \(error)")
        }
    }

    @Test("A missing key names the key and the path to it")
    func missingKeyPath() {
        let data = Data(#"{"rows":[{}]}"#.utf8)
        do {
            _ = try JSONDecoder().decode(Document.self, from: data)
            Issue.record("the document should not have decoded")
        } catch let error as DecodingError {
            #expect(DecodingDiagnostic.describe(error) == "rows[0] is missing the required key 'name'")
        } catch {
            Issue.record("expected a DecodingError, got \(error)")
        }
    }
}

@Suite("Redaction")
struct RedactionTests {
    @Test("Project and home paths become placeholders")
    func portablePaths() {
        let redactor = Redactor(projectRoot: "/work/project", homeDirectory: "/home/someone")
        #expect(redactor.portablePath("/work/project/Sources/A.swift") == "<project>/Sources/A.swift")
        #expect(redactor.portablePath("/work/project") == "<project>")
        #expect(redactor.portablePath("/home/someone/.cache") == "<home>/.cache")
        #expect(redactor.portablePath("/usr/bin/swiftc") == "/usr/bin/swiftc")
    }

    @Test("Credential-shaped arguments are redacted in both forms")
    func redactsCredentials() {
        let redactor = Redactor(projectRoot: nil, homeDirectory: nil)
        #expect(redactor.redact(arguments: ["--token=abc123"]) == ["--token=<redacted>"])
        #expect(redactor.redact(arguments: ["--api-key", "abc123"]) == ["--api-key", "<redacted>"])
        #expect(redactor.redact(arguments: ["build", "--jobs", "2"]) == ["build", "--jobs", "2"])
    }

    @Test("Absolute paths inside tool output are rewritten")
    func redactsOutputText() {
        let redactor = Redactor(projectRoot: "/work/project", homeDirectory: "/home/someone")
        let message = "/work/project/Tests/A.swift:3: error: failed"
        #expect(redactor.portableText(message) == "<project>/Tests/A.swift:3: error: failed")
    }

    @Test("Redaction can be disabled for local-only output")
    func disabled() {
        let redactor = Redactor(projectRoot: "/work/project", homeDirectory: nil, enabled: false)
        #expect(redactor.portablePath("/work/project/A.swift") == "/work/project/A.swift")
        #expect(redactor.redact(arguments: ["--token=abc"]) == ["--token=abc"])
    }

    @Test("A parsed diagnostic has its file and message made portable")
    func redactsDiagnostic() {
        let redactor = Redactor(projectRoot: "/work/project", homeDirectory: nil)
        let diagnostic = Diagnostic(
            severity: .error,
            file: "/work/project/A.swift",
            line: 2,
            message: "see /work/project/B.swift"
        )
        let redacted = redactor.redact(diagnostic)
        #expect(redacted.file == "<project>/A.swift")
        #expect(redacted.message == "see <project>/B.swift")
    }
}
