import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation
import Testing

@Suite("Check selection")
struct CheckSelectionTests {
    @Test("'all' expands to every implemented check")
    func allKeyword() throws {
        let resolved = try VerificationEngine.resolveCheckIDs(requested: ["all"], configured: [])
        #expect(resolved == VerificationEngine.availableCheckIDs)
    }

    @Test("An unknown check id is refused before anything runs")
    func unknownCheck() {
        #expect(throws: ApexError.self) {
            try VerificationEngine.resolveCheckIDs(requested: ["swift.syntex"], configured: [])
        }
    }

    @Test("Without a request, the configured checks are used")
    func fallsBackToConfiguration() throws {
        let resolved = try VerificationEngine.resolveCheckIDs(requested: nil, configured: ["swift.syntax"])
        #expect(resolved == ["swift.syntax"])
    }

    @Test("Duplicates are collapsed, so a check is not run twice")
    func collapsesDuplicates() throws {
        let resolved = try VerificationEngine.resolveCheckIDs(
            requested: ["swift.syntax", "swift.syntax"],
            configured: []
        )
        #expect(resolved == ["swift.syntax"])
    }
}

@Suite("Zero-test and inconclusive classification")
struct ZeroTestClassificationTests {
    private func context(_ directory: TemporaryDirectory) throws -> SwiftPMChecks.Context {
        let location = try directory.location()
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        try directory.write("import XCTest", to: "Tests/LibTests/ATests.swift")
        let inventory = try ProjectScanner(location: location, configuration: nil).scan()
        return SwiftPMChecks.Context(
            location: location,
            inventory: inventory,
            configuration: ApexConfiguration.makeDefault(projectName: "Fixture"),
            sourceRevision: nil,
            scratchDirectory: directory.url.appendingPathComponent("scratch"),
            timeout: 30
        )
    }

    private func runTest(_ runner: FakeProcessRunner, _ directory: TemporaryDirectory) async throws -> CheckEvidence {
        try await SwiftPMChecks(runner: runner, redactor: Redactor(projectRoot: directory.url.path, homeDirectory: nil))
            .runTest(context: try context(directory), authorized: true)
    }

    @Test("A test command exiting 0 with zero executed tests is inconclusive, never passed")
    func zeroTestsIsInconclusive() async throws {
        let directory = try TemporaryDirectory()
        let evidence = try await runTest(
            FakeProcessRunner(exitCode: 0, standardOutput: TestOutputParserTests.zeroTests),
            directory
        )
        #expect(evidence.outcome == .inconclusive)
        #expect(evidence.outcome != .passed)
        #expect(evidence.testCounts?.executed == 0)
        #expect(evidence.commands.first?.exitCode == 0, "the tool really did succeed; the verdict is separate")
        #expect(evidence.limitations.contains { $0.contains("zero tests") })
    }

    @Test("Unparseable output with a zero exit status is inconclusive with an unknown count")
    func unparseableIsInconclusive() async throws {
        let directory = try TemporaryDirectory()
        let evidence = try await runTest(
            FakeProcessRunner(exitCode: 0, standardOutput: "a future runner reports success\n"),
            directory
        )
        #expect(evidence.outcome == .inconclusive)
        #expect(evidence.testCounts?.executed == nil)
    }

    @Test("An interrupted test run is inconclusive, not a failure of the project")
    func interruptedIsInconclusive() async throws {
        let directory = try TemporaryDirectory()
        let evidence = try await runTest(
            FakeProcessRunner(
                exitCode: 15,
                standardOutput: "Test Case 'A.testOne' passed (0.1 seconds)\n",
                timedOut: true
            ),
            directory
        )
        #expect(evidence.outcome == .inconclusive)
        #expect(evidence.limitations.contains { $0.contains("interrupted") })
    }

    @Test("Truncated output is recorded as a limitation on the counts")
    func truncatedOutputIsFlagged() async throws {
        let directory = try TemporaryDirectory()
        let evidence = try await runTest(
            FakeProcessRunner(
                exitCode: 0,
                standardOutput: TestOutputParserTests.xctestPassing,
                truncated: true
            ),
            directory
        )
        #expect(evidence.limitations.contains { $0.contains("capture limit") })
    }

    @Test("A real failing suite is reported as failed with its counts")
    func failingSuiteFails() async throws {
        let directory = try TemporaryDirectory()
        let evidence = try await runTest(
            FakeProcessRunner(exitCode: 1, standardOutput: TestOutputParserTests.bothFailing),
            directory
        )
        #expect(evidence.outcome == .failed)
        #expect(evidence.testCounts?.executed == 4)
        #expect(evidence.testCounts?.failed == 2)
    }

    @Test("A passing suite is passed, and the file count stays separate from the test count")
    func passingSuitePasses() async throws {
        let directory = try TemporaryDirectory()
        let evidence = try await runTest(
            FakeProcessRunner(
                exitCode: 0,
                standardOutput: TestOutputParserTests.xctestPassing + "\n" + TestOutputParserTests.swiftTestingPassing
            ),
            directory
        )
        #expect(evidence.outcome == .passed)
        #expect(evidence.testCounts?.executed == 4)
        #expect(evidence.testCounts?.testFilesDiscovered == 1)
    }

    @Test("Reported failures decide the outcome even when the runner exits 0")
    func failuresBeatAZeroExit() async throws {
        let directory = try TemporaryDirectory()
        let evidence = try await runTest(
            FakeProcessRunner(exitCode: 0, standardOutput: TestOutputParserTests.bothFailing),
            directory
        )
        #expect(evidence.outcome == .failed)
        #expect(evidence.limitations.contains { $0.contains("exited 0 while reporting") })
    }
}

@Suite("Execution authorization")
struct AuthorizationTests {
    private func context(_ directory: TemporaryDirectory) throws -> SwiftPMChecks.Context {
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        let location = try directory.location()
        return SwiftPMChecks.Context(
            location: location,
            inventory: try ProjectScanner(location: location, configuration: nil).scan(),
            configuration: ApexConfiguration.makeDefault(projectName: "Fixture"),
            sourceRevision: nil,
            scratchDirectory: directory.url.appendingPathComponent("scratch"),
            timeout: 30
        )
    }

    /// A runner that fails the test if it is ever asked to run anything.
    private var refusingRunner: FakeProcessRunner {
        FakeProcessRunner { invocation in
            Issue.record("an unauthorized check executed \(invocation.executable) \(invocation.arguments.joined(separator: " "))")
            throw ApexError.executableNotFound("should not run")
        }
    }

    @Test("An unauthorized build is 'not executed' and runs no process")
    func buildNeedsAuthorization() async throws {
        let directory = try TemporaryDirectory()
        let checks = SwiftPMChecks(runner: refusingRunner, redactor: Redactor(projectRoot: directory.url.path, homeDirectory: nil))
        let evidence = await checks.runBuild(context: try context(directory), authorized: false)
        #expect(evidence.outcome == .notExecuted)
        #expect(evidence.commands.isEmpty)
        #expect(evidence.limitations.contains { $0.contains("--allow-build") })
    }

    @Test("An unauthorized test run is 'not executed' and runs no process")
    func testNeedsAuthorization() async throws {
        let directory = try TemporaryDirectory()
        let checks = SwiftPMChecks(runner: refusingRunner, redactor: Redactor(projectRoot: directory.url.path, homeDirectory: nil))
        let evidence = await checks.runTest(context: try context(directory), authorized: false)
        #expect(evidence.outcome == .notExecuted)
        #expect(evidence.commands.isEmpty)
        #expect(evidence.testCounts?.executed == nil, "no tests ran, so the count is unknown and not zero")
    }

    @Test("An unauthorized manifest evaluation is 'not executed' and runs no process")
    func manifestNeedsAuthorization() async throws {
        let directory = try TemporaryDirectory()
        let checks = SwiftPMChecks(runner: refusingRunner, redactor: Redactor(projectRoot: directory.url.path, homeDirectory: nil))
        let evidence = await checks.runManifest(context: try context(directory), authorized: false)
        #expect(evidence.outcome == .notExecuted)
        #expect(evidence.commands.isEmpty)
    }

    @Test("A project that is not a Swift package skips the SwiftPM checks")
    func skipsWhenNotAPackage() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("let x = 1", to: "loose.swift")
        let location = try directory.location()
        let context = SwiftPMChecks.Context(
            location: location,
            inventory: try ProjectScanner(location: location, configuration: nil).scan(),
            configuration: ApexConfiguration.makeDefault(projectName: "Fixture"),
            sourceRevision: nil,
            scratchDirectory: directory.url.appendingPathComponent("scratch"),
            timeout: 30
        )
        let checks = SwiftPMChecks(runner: refusingRunner, redactor: Redactor(projectRoot: directory.url.path, homeDirectory: nil))
        #expect(await checks.runBuild(context: context, authorized: true).outcome == .skipped)
        #expect(await checks.runTest(context: context, authorized: true).outcome == .skipped)
    }
}

@Suite("Apple SDK availability")
struct AppleSDKTests {
    @Test("On a host without an Apple SDK the check is unsupported, not failed")
    func unsupportedOffApple() async throws {
        let directory = try TemporaryDirectory()
        let location = try directory.location()
        let environment = await EnvironmentProbe().run(workingDirectory: location.root.path)
        let evidence = AppleSDKCheck(redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil))
            .run(location: location, environment: environment, sourceRevision: nil)

        if EnvironmentProbe.platformSupportsAppleSDK {
            #expect(evidence.outcome == .unsupported || evidence.outcome == .skipped)
        } else {
            #expect(evidence.outcome == .unsupported)
            #expect(evidence.outcome != .failed, "a Linux host is not a project defect")
            #expect(evidence.limitations.contains { $0.contains("limitation of the host") })
        }
    }

    @Test("Apple capabilities are reported as unsupported on this platform, with a reason")
    func capabilityStates() async throws {
        let report = await EnvironmentProbe().run()
        guard !EnvironmentProbe.platformSupportsAppleSDK else { return }
        for id in ["xcode", "xcodebuild", "apple.sdk", "cocoapods"] {
            let capability = try #require(report.capability(id))
            #expect(capability.state == .unsupportedOnPlatform)
            #expect(capability.notes.isEmpty == false)
        }
        #expect(report.appleVerificationAvailable == false)
    }

    @Test("A tool that exists but fails its version command is not reported as available")
    func presentButFailing() async throws {
        let directory = try TemporaryDirectory()
        let probe = EnvironmentProbe(runner: FakeProcessRunner(exitCode: 127, standardError: "broken"))
        let report = await probe.run(workingDirectory: directory.url.path)
        let git = try #require(report.capability("git"))
        #expect(git.state == .presentButFailing || git.state == .missing)
        #expect(git.state != .available)
    }
}
