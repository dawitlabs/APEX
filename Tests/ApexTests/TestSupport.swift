import ApexCore
import ApexDiscovery
import ApexKotlin
import ApexSwift
import ApexVerification
import Foundation
import Testing

/// A directory under the system temporary location, removed when released.
/// Every test that touches the filesystem works inside one of these.
final class TemporaryDirectory: @unchecked Sendable {
    let url: URL

    init(name: String = UUID().uuidString) throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("apex-tests-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func makeDirectory(_ relativePath: String) throws -> URL {
        let directory = url.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @discardableResult
    func write(_ contents: String, to relativePath: String) throws -> URL {
        let file = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try contents.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func location() throws -> ProjectLocation {
        try ProjectLocation(path: url.path)
    }
}

/// Repository paths, derived from this file's location so tests do not depend
/// on the working directory they are launched from.
enum Repository {
    static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // ApexTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repository root
    }

    static var fixtures: URL { root.appendingPathComponent("Fixtures", isDirectory: true) }

    /// Copies a fixture out of the repository so building or testing it cannot
    /// leave artifacts behind in the working tree.
    static func copyFixture(_ name: String, into directory: TemporaryDirectory) throws -> URL {
        let source = fixtures.appendingPathComponent(name, isDirectory: true)
        let destination = directory.url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}

/// A deterministic stand-in for the real process runner, so check logic can be
/// tested without spawning anything.
struct FakeProcessRunner: ProcessRunning {
    let handler: @Sendable (ProcessInvocation) async throws -> ProcessResult

    init(handler: @escaping @Sendable (ProcessInvocation) async throws -> ProcessResult) {
        self.handler = handler
    }

    /// Replies to every invocation with the same canned result.
    init(
        exitCode: Int32 = 0,
        standardOutput: String = "",
        standardError: String = "",
        timedOut: Bool = false,
        truncated: Bool = false
    ) {
        self.handler = { invocation in
            ProcessResult(
                invocation: invocation,
                exitCode: exitCode,
                terminatedBySignal: false,
                standardOutput: CapturedStream(
                    text: standardOutput,
                    totalBytes: standardOutput.utf8.count,
                    truncated: truncated
                ),
                standardError: CapturedStream(
                    text: standardError,
                    totalBytes: standardError.utf8.count,
                    truncated: false
                ),
                duration: 0.01,
                timedOut: timedOut
            )
        }
    }

    func run(_ invocation: ProcessInvocation) async throws -> ProcessResult {
        try await handler(invocation)
    }
}

/// `true` when a native Swift toolchain is on PATH. Tests that need a real
/// compiler are skipped, not silently passed, where there is none.
var swiftToolchainAvailable: Bool {
    SystemProcessRunner.resolve(executable: "swiftc") != nil
        && SystemProcessRunner.resolve(executable: "swift") != nil
}

func requireExecutable(_ name: String) throws -> String {
    try #require(SystemProcessRunner.resolve(executable: name), "\(name) is required by this test")
}

/// The adapter set the tests verify against, matching what the CLI composes.
let testRegistry = AdapterRegistry(adapters: [SwiftAdapter(), KotlinAdapter()])

/// A minimal environment report, for checks that read capabilities but are not
/// themselves probing the host.
func emptyEnvironment(
    operatingSystem: String = EnvironmentProbe.currentOperatingSystem,
    capabilities: [Capability] = []
) -> EnvironmentReport {
    EnvironmentReport(
        generatedAt: Date(),
        operatingSystem: operatingSystem,
        operatingSystemVersion: "test",
        architecture: EnvironmentProbe.currentArchitecture,
        capabilities: capabilities,
        appleVerificationAvailable: false,
        notes: []
    )
}

/// Builds a check context for a directory, so a test states only what it cares
/// about. The scratch directory is inside the temporary directory, never the
/// inspected project.
func makeContext(
    _ directory: TemporaryDirectory,
    root: URL? = nil,
    configuration: ApexConfiguration? = nil,
    component: ProjectComponent? = nil,
    runner: ProcessRunning = SystemProcessRunner(),
    authorization: ExecutionAuthorization = .none,
    timeout: TimeInterval = 30,
    environment: EnvironmentReport? = nil,
    runStartedAt: Date = Date(),
    captureDirectory: URL? = nil
) throws -> CheckContext {
    let location = try ProjectLocation(path: (root ?? directory.url).path)
    let effective = configuration ?? ApexConfiguration.makeDefault(projectName: location.displayName)
    let inventory = try ProjectScanner(location: location, configuration: effective).scan()
    return CheckContext(
        location: location,
        configuration: effective,
        inventory: inventory,
        component: component,
        sourceRevision: nil,
        scratchDirectory: directory.url.appendingPathComponent("apex-scratch", isDirectory: true),
        captureDirectory: captureDirectory,
        timeout: timeout,
        authorization: authorization,
        environment: environment ?? emptyEnvironment(),
        runner: runner,
        redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil),
        runStartedAt: runStartedAt
    )
}

/// Counts what a check actually executed. A mutation test proves a guard works
/// by asserting this stays at zero.
final class RecordingRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [ProcessInvocation] = []
    private let reply: @Sendable (ProcessInvocation) -> ProcessResult

    init(exitCode: Int32 = 0, standardOutput: String = "", standardError: String = "") {
        reply = { invocation in
            ProcessResult(
                invocation: invocation,
                exitCode: exitCode,
                terminatedBySignal: false,
                standardOutput: CapturedStream(text: standardOutput, totalBytes: standardOutput.utf8.count, truncated: false),
                standardError: CapturedStream(text: standardError, totalBytes: standardError.utf8.count, truncated: false),
                duration: 0.01,
                timedOut: false
            )
        }
    }

    var invocations: [ProcessInvocation] { lock.withLock { recorded } }

    var count: Int { invocations.count }

    func run(_ invocation: ProcessInvocation) async throws -> ProcessResult {
        lock.withLock { recorded.append(invocation) }
        return reply(invocation)
    }
}

var kotlinToolchainAvailable: Bool {
    SystemProcessRunner.resolve(executable: "kotlinc") != nil
        && SystemProcessRunner.resolve(executable: "java") != nil
}

var gradleAvailable: Bool {
    SystemProcessRunner.resolve(executable: "gradle") != nil
}

/// Set by the CI lane whose whole purpose is to run the Kotlin integration
/// tests. Where a toolchain is deliberately absent the integration suites
/// skip, which is correct; in that lane a skip would be a green run that
/// verified nothing, so it is turned into a failure instead.
var kotlinIntegrationRequired: Bool {
    ProcessInfo.processInfo.environment["APEX_REQUIRE_KOTLIN_INTEGRATION"] == "1"
}

/// Sets a file's modification time, so a test can age a test report rather
/// than wait for the clock.
func setModificationDate(_ date: Date, of url: URL) throws {
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
}

/// The gate that stops a Kotlin integration lane passing by skipping.
///
/// `.enabled(if:)` is the right behaviour for a host that has no Kotlin
/// toolchain, and the wrong behaviour for a job that exists to exercise one:
/// there a skip is indistinguishable from a pass. This suite always runs, and
/// asserts only when `APEX_REQUIRE_KOTLIN_INTEGRATION=1` says the toolchain was
/// meant to be provisioned.
@Suite("Kotlin integration requirement")
struct KotlinIntegrationRequirementTests {
    @Test("A lane that requires the Kotlin toolchain actually has one")
    func requiredToolchainIsPresent() {
        guard kotlinIntegrationRequired else { return }
        #expect(
            kotlinToolchainAvailable,
            "APEX_REQUIRE_KOTLIN_INTEGRATION=1 but kotlinc or java is missing, so every Kotlin integration test would have skipped and this lane would have gone green having verified no Kotlin at all."
        )
        #expect(
            gradleAvailable,
            "APEX_REQUIRE_KOTLIN_INTEGRATION=1 but gradle is missing, so the real Gradle compile and test checks could not have run."
        )
    }

    @Test("The requirement flag is off by default, so an ordinary host still skips")
    func defaultHostStillSkips() {
        guard ProcessInfo.processInfo.environment["APEX_REQUIRE_KOTLIN_INTEGRATION"] == nil else { return }
        #expect(kotlinIntegrationRequired == false)
    }
}
