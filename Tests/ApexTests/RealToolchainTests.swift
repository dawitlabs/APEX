import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation
import Testing

/// These tests invoke the installed Swift compiler and SwiftPM. They are the
/// evidence that APEX's own verification works; nothing here is simulated.
/// They are skipped, never quietly passed, where no toolchain is present.
@Suite("Real toolchain verification", .serialized, .enabled(if: swiftToolchainAvailable))
struct RealToolchainTests {
    private func syntaxCheck(on directory: URL, projectName: String = "Fixture") async throws -> CheckEvidence {
        let location = try ProjectLocation(path: directory.path)
        let configuration = ApexConfiguration.makeDefault(projectName: projectName)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        return await SwiftSyntaxCheck(
            runner: SystemProcessRunner(),
            redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil)
        ).run(
            location: location,
            inventory: inventory,
            configuration: configuration,
            sourceRevision: nil,
            scratchDirectory: directory.appendingPathComponent(".apex/scratch"),
            timeout: 120
        )
    }

    @Test("Valid Swift sources parse, and the toolchain that parsed them is recorded")
    func validSourcesParse() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("struct A { let x: Int }\n", to: "Sources/Lib/A.swift")
        try directory.write("func f() -> Int { 1 }\n", to: "Sources/Lib/B.swift")

        let evidence = try await syntaxCheck(on: directory.url)
        #expect(evidence.outcome == .passed)
        #expect(evidence.files?.discovered == 2)
        #expect(evidence.files?.passed == 2)
        #expect(evidence.files?.failed == 0)
        #expect(evidence.toolchain?.versionDescription?.contains("Swift version") == true)
        #expect(evidence.toolchain?.targetTriple?.isEmpty == false)
    }

    @Test("Invalid Swift source makes the check fail with real compiler diagnostics")
    func invalidSourceFails() async throws {
        let directory = try TemporaryDirectory()
        let invalid = try String(
            contentsOf: Repository.fixtures.appendingPathComponent("SyntaxFixtures/InvalidSource.swift"),
            encoding: .utf8
        )
        try directory.write("struct Fine { let x: Int }\n", to: "Sources/Lib/Fine.swift")
        try directory.write(invalid, to: "Sources/Lib/Invalid.swift")

        let evidence = try await syntaxCheck(on: directory.url)
        #expect(evidence.outcome == .failed)
        #expect(evidence.files?.failed == 1)
        #expect(evidence.files?.passed == 1)
        #expect(evidence.errorDiagnostics.isEmpty == false)
        let diagnostic = try #require(evidence.errorDiagnostics.first)
        #expect(diagnostic.file?.hasPrefix("<project>") == true, "persisted paths must be portable")
        #expect(diagnostic.line != nil)
    }

    /// The distinction the whole evidence model rests on: this file parses here
    /// and still cannot be compiled without an Apple SDK.
    @Test("A UIKit-importing source parses on this host, and the check says parsing is not compilation")
    func appleImportingSourceParses() async throws {
        let directory = try TemporaryDirectory()
        let appleSource = try String(
            contentsOf: Repository.fixtures.appendingPathComponent("SyntaxFixtures/AppleImportingSource.swift"),
            encoding: .utf8
        )
        try directory.write(appleSource, to: "Sources/Lib/Apple.swift")

        let evidence = try await syntaxCheck(on: directory.url)
        #expect(evidence.outcome == .passed)
        #expect(evidence.limitations.contains { $0.contains("does not type-check") })
        #expect(evidence.limitations.contains { $0.contains("Apple SDK") })

        // Prove the claim: type-checking the same file fails on this host.
        let swiftc = try requireExecutable("swiftc")
        let typeCheck = try await SystemProcessRunner().run(ProcessInvocation(
            executable: swiftc,
            arguments: ["-typecheck", directory.url.appendingPathComponent("Sources/Lib/Apple.swift").path],
            workingDirectory: directory.url.path,
            timeout: 120
        ))
        if !EnvironmentProbe.platformSupportsAppleSDK {
            #expect(typeCheck.toolSucceeded == false, "a UIKit import must not type-check without an Apple SDK")
            #expect(typeCheck.combinedOutput.contains("UIKit"))
        }
    }

    @Test("A project with no Swift sources is skipped, not passed")
    func noSourcesIsSkipped() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("# nothing to see", to: "README.md")
        let evidence = try await syntaxCheck(on: directory.url)
        #expect(evidence.outcome == .skipped)
        #expect(evidence.outcome != .passed)
    }

    @Test("The compiler's parse arguments are discovered against the installed toolchain")
    func discoversParseArguments() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("let x = 1\n", to: "Sources/Lib/A.swift")
        let evidence = try await syntaxCheck(on: directory.url)
        let command = try #require(evidence.commands.first)
        #expect(SwiftSyntaxCheck.candidateArgumentSets.contains { command.arguments.starts(with: $0) })
    }

    @Test("Test sources are parsed too, and counted as discovered files")
    func parsesTestSources() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("struct A {}\n", to: "Sources/Lib/A.swift")
        try directory.write("struct ATests {}\n", to: "Tests/LibTests/ATests.swift")
        let evidence = try await syntaxCheck(on: directory.url)
        #expect(evidence.files?.discovered == 2)
    }
}

/// Real SwiftPM runs against the sample packages in Fixtures/. Each one builds
/// a small package, so this suite is the slowest part of the test run.
@Suite("Real SwiftPM verification", .serialized, .enabled(if: swiftToolchainAvailable))
struct RealSwiftPMTests {
    private func run(
        fixture: String,
        _ body: (SwiftPMChecks, SwiftPMChecks.Context) async -> CheckEvidence
    ) async throws -> CheckEvidence {
        let directory = try TemporaryDirectory()
        let package = try Repository.copyFixture(fixture, into: directory)
        let location = try ProjectLocation(path: package.path)
        let configuration = ApexConfiguration.makeDefault(projectName: fixture)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let context = SwiftPMChecks.Context(
            location: location,
            inventory: inventory,
            configuration: configuration,
            sourceRevision: nil,
            scratchDirectory: directory.url.appendingPathComponent("scratch", isDirectory: true),
            timeout: 600
        )
        let checks = SwiftPMChecks(
            runner: SystemProcessRunner(),
            redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil)
        )
        return await body(checks, context)
    }

    @Test("The sample package builds")
    func samplePackageBuilds() async throws {
        let evidence = try await run(fixture: "SamplePackage") { checks, context in
            await checks.runBuild(context: context, authorized: true)
        }
        #expect(evidence.outcome == .passed)
        #expect(evidence.commands.first?.exitCode == 0)
        #expect(evidence.limitations.contains { $0.contains("Apple-platform-only") })
    }

    @Test("The sample package's manifest evaluation reports its declared targets")
    func manifestEvaluation() async throws {
        let evidence = try await run(fixture: "SamplePackage") { checks, context in
            await checks.runManifest(context: context, authorized: true)
        }
        #expect(evidence.outcome == .passed)
        #expect(evidence.summary.contains("SamplePackage"))
        #expect(evidence.summary.contains("SamplePackageTests"))
    }

    @Test("The sample package's tests pass, counting XCTest and Swift Testing once each")
    func samplePackageTestsPass() async throws {
        let evidence = try await run(fixture: "SamplePackage") { checks, context in
            await checks.runTest(context: context, authorized: true)
        }
        #expect(evidence.outcome == .passed)
        #expect(evidence.testCounts?.executed == 4, "2 XCTest cases plus 2 Swift Testing cases")
        #expect(evidence.testCounts?.failed == 0)
        #expect(Set(evidence.testCounts?.frameworks.map(\.framework) ?? []) == ["XCTest", "SwiftTesting"])
    }

    @Test("A genuinely failing test suite is reported as failed, with the failures located")
    func failingPackageIsReportedFailed() async throws {
        let evidence = try await run(fixture: "FailingTestsPackage") { checks, context in
            await checks.runTest(context: context, authorized: true)
        }
        #expect(evidence.outcome == .failed)
        #expect(evidence.testCounts?.executed == 4)
        #expect(evidence.testCounts?.failed == 2)
        #expect(evidence.errorDiagnostics.isEmpty == false)
    }

    /// The acceptance criterion this project exists for: `swift test` exits 0
    /// here, and APEX still refuses to call it a passing suite.
    @Test("A real package whose test command exits 0 with zero tests is never a pass")
    func zeroTestsPackageIsNotAPass() async throws {
        let evidence = try await run(fixture: "ZeroTestsPackage") { checks, context in
            await checks.runTest(context: context, authorized: true)
        }
        #expect(evidence.commands.first?.exitCode == 0, "swift test really does succeed on this package")
        #expect(evidence.outcome == .inconclusive)
        #expect(evidence.outcome != .passed)
        #expect(evidence.testCounts?.executed == 0)
        #expect(evidence.limitations.contains { $0.contains("zero tests") })
    }
}
