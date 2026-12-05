import ApexCore
import ApexDiscovery
import ApexSwift
import ApexVerification
import Foundation
import Testing

@Suite("Check selection")
struct CheckSelectionTests {
    private let engine = VerificationEngine(registry: testRegistry)

    @Test("'all' expands to every check the shipped adapters declare")
    func allKeyword() throws {
        let resolved = try engine.resolveCheckIDs(requested: ["all"], configured: [])
        #expect(resolved == engine.availableCheckIDs)
        #expect(resolved.contains("swift.syntax"))
        #expect(resolved.contains("kotlin.gradle.test"))
    }

    @Test("An unknown check id is refused before anything runs")
    func unknownCheck() {
        #expect(throws: ApexError.self) {
            try engine.resolveCheckIDs(requested: ["swift.syntex"], configured: [])
        }
    }

    @Test("Without a request, the configured checks are used")
    func fallsBackToConfiguration() throws {
        let resolved = try engine.resolveCheckIDs(requested: nil, configured: ["swift.syntax"])
        #expect(resolved == ["swift.syntax"])
    }

    @Test("Duplicates are collapsed, so a check is not run twice")
    func collapsesDuplicates() throws {
        let resolved = try engine.resolveCheckIDs(
            requested: ["swift.syntax", "swift.syntax"],
            configured: []
        )
        #expect(resolved == ["swift.syntax"])
    }

    @Test("Every declared check id is unique across adapters")
    func uniqueCheckIDs() {
        let ids = testRegistry.checkIDs
        #expect(Set(ids).count == ids.count)
    }

    @Test("Every check that executes project code declares it")
    func executionIsDeclared() {
        for descriptor in testRegistry.descriptors {
            let looksExecuting = ["swiftpm.build", "swiftpm.test", "swiftpm.manifest",
                                  "kotlin.gradle.compile", "kotlin.gradle.test"].contains(descriptor.id)
            #expect(descriptor.executesProjectCode == looksExecuting, "\(descriptor.id)")
        }
    }
}

@Suite("Zero-test and inconclusive classification")
struct ZeroTestClassificationTests {
    private func runTest(_ runner: FakeProcessRunner, _ directory: TemporaryDirectory) async throws -> CheckEvidence {
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        try directory.write("import XCTest", to: "Tests/LibTests/ATests.swift")
        let context = try makeContext(directory, runner: runner, authorization: ExecutionAuthorization(test: true))
        return await SwiftPMChecks().runTest(context: context)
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
    private func context(_ directory: TemporaryDirectory) throws -> CheckContext {
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        return try makeContext(directory, runner: refusingRunner)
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
        let evidence = await SwiftPMChecks().runBuild(context: try context(directory))
        #expect(evidence.outcome == .notExecuted)
        #expect(evidence.commands.isEmpty)
        #expect(evidence.limitations.contains { $0.contains("--allow-build") })
    }

    @Test("An unauthorized test run is 'not executed' and runs no process")
    func testNeedsAuthorization() async throws {
        let directory = try TemporaryDirectory()
        let evidence = await SwiftPMChecks().runTest(context: try context(directory))
        #expect(evidence.outcome == .notExecuted)
        #expect(evidence.commands.isEmpty)
        #expect(evidence.testCounts?.executed == nil, "no tests ran, so the count is unknown and not zero")
    }

    @Test("An unauthorized manifest evaluation is 'not executed' and runs no process")
    func manifestNeedsAuthorization() async throws {
        let directory = try TemporaryDirectory()
        let evidence = await SwiftPMChecks().runManifest(context: try context(directory))
        #expect(evidence.outcome == .notExecuted)
        #expect(evidence.commands.isEmpty)
    }

    @Test("A project that is not a Swift package skips the SwiftPM checks")
    func skipsWhenNotAPackage() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("let x = 1", to: "loose.swift")
        let context = try makeContext(
            directory,
            runner: refusingRunner,
            authorization: ExecutionAuthorization(manifest: true, build: true, test: true)
        )
        #expect(await SwiftPMChecks().runBuild(context: context).outcome == .skipped)
        #expect(await SwiftPMChecks().runTest(context: context).outcome == .skipped)
    }

    /// Authorization is granted per operation. Authorizing a build must not let
    /// a test run, and the refusing runner proves no process was started.
    @Test("Authorizing one operation does not authorize another")
    func authorizationDoesNotLeak() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        let buildOnly = try makeContext(
            directory,
            runner: refusingRunner,
            authorization: ExecutionAuthorization(build: true)
        )
        #expect(await SwiftPMChecks().runTest(context: buildOnly).outcome == .notExecuted)
        #expect(await SwiftPMChecks().runManifest(context: buildOnly).outcome == .notExecuted)
    }

    @Test("A per-component policy can authorize without a command-line flag")
    func componentPolicyAuthorizes() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        var configuration = ApexConfiguration.makeDefault(projectName: "Fixture")
        configuration.verification.components = [
            ApexConfiguration.ComponentPolicy(id: "swiftpm:.", allowManifestExecution: true)
        ]
        let location = try directory.location()
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let component = try #require(inventory.component(id: "swiftpm:."))
        let context = try makeContext(directory, configuration: configuration, component: component, runner: refusingRunner)
        #expect(context.authorization(for: SwiftPMChecks.manifestDescriptor))
        #expect(context.authorization(for: SwiftPMChecks.testDescriptor) == false)
    }
}

@Suite("Apple SDK availability")
struct AppleSDKTests {
    @Test("On a host without an Apple SDK the check is unsupported, not failed")
    func unsupportedOffApple() async throws {
        let directory = try TemporaryDirectory()
        let location = try directory.location()
        let environment = await EnvironmentProbe().run(workingDirectory: location.root.path)
        let context = try makeContext(directory, environment: environment)
        let evidence = AppleSDKCheck().run(context: context)
        _ = location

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

@Suite("Container image identity")
struct DockerImageProbeTests {
    @Test("A registry digest list is parsed, and a non-list yields nothing")
    func parsesRepoDigests() {
        #expect(EnvironmentProbe.repoDigests("[\"swift@sha256:abc\",\"swift@sha256:def\"]")
            == ["swift@sha256:abc", "swift@sha256:def"])
        #expect(EnvironmentProbe.repoDigests("[]").isEmpty)
        #expect(EnvironmentProbe.repoDigests("null").isEmpty)
        #expect(EnvironmentProbe.repoDigests("").isEmpty)
    }

    @Test("A configured digest that matches neither identity is incompatible, not available")
    func mismatchedDigestIsIncompatible() async throws {
        let directory = try TemporaryDirectory()
        var configuration = ApexConfiguration.makeDefault(projectName: "Fixture")
        configuration.verification.dockerImage = "swift:6.1"
        configuration.verification.dockerImageDigest = "sha256:0000000000000000000000000000000000000000000000000000000000000000"
        let runner = FakeProcessRunner(
            exitCode: 0,
            standardOutput: "sha256:5dae70886ecaff388f6f97d5a9448a1104171784626009d0a7b80a923cd1a91f\t[\"swift@sha256:e38e277944fab5b019177455679ffc4fdb2b19dd7eecf37698e5b6c5e58a1710\"]\n"
        )
        let report = await EnvironmentProbe(runner: runner).run(
            configuration: configuration,
            workingDirectory: directory.url.path
        )
        guard let image = report.capability("docker.image"), image.state != .missing else { return }
        #expect(image.state == .incompatible)
        #expect(image.state != .available)
    }

    /// The five identities the brief separates, and the one rule that decides
    /// between them: the descriptor's media type, not whether two values match.
    ///
    /// `id` here is the real value this repository's `swift:6.1` reports, and
    /// `amd64` is the platform manifest the registry lists inside that index.
    private static let id = "sha256:5dae70886ecaff388f6f97d5a9448a1104171784626009d0a7b80a923cd1a91f"
    private static let amd64 = "sha256:e38e277944fab5b019177455679ffc4fdb2b19dd7eecf37698e5b6c5e58a1710"

    /// The defect this replaces: the probe inferred bad metadata from the local
    /// id and the registry digest being equal. Under the containerd image store
    /// they are equal because `.Id` is the digest of the pulled index, and
    /// `docker manifest inspect swift@sha256:5dae7088…` resolves it.
    @Test("An id that is the pulled index's digest is reported as a pinnable registry digest")
    func indexDigestIsAPinnableDigest() {
        let notes = EnvironmentProbe.imageIdentityNotes(
            image: "swift:6.1",
            imageID: Self.id,
            repoDigests: ["swift@\(Self.id)"],
            descriptorJSON: """
            {"mediaType":"application/vnd.oci.image.index.v1+json","digest":"\(Self.id)","size":2625}
            """
        )
        #expect(notes.contains { $0.contains("can be pinned as one") })
        #expect(notes.contains { $0.contains("multi-platform index") })
        #expect(notes.contains { $0.contains("must not be pinned") } == false)
    }

    @Test("A platform-specific manifest digest is named as such, not as an index")
    func platformManifestDigestIsDistinguished() {
        let notes = EnvironmentProbe.imageIdentityNotes(
            image: "swift:6.1",
            imageID: Self.amd64,
            repoDigests: ["swift@\(Self.amd64)"],
            descriptorJSON: """
            {"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"\(Self.amd64)","size":1729}
            """
        )
        #expect(notes.contains { $0.contains("platform-specific manifest") })
        #expect(notes.contains { $0.contains("multi-platform index") } == false)
    }

    /// The classic image store, where `.Id` is the image config digest. There
    /// the equality genuinely is unexplained, so the probe says it cannot be
    /// established rather than either trusting or condemning the value.
    @Test("With no descriptor to explain it, an id-shaped digest is called unestablished, not invalid")
    func withoutADescriptorTheClaimIsWithheld() {
        let notes = EnvironmentProbe.imageIdentityNotes(
            image: "swift:6.1",
            imageID: Self.id,
            repoDigests: ["swift@\(Self.id)"],
            descriptorJSON: ""
        )
        #expect(notes.contains { $0.contains("cannot be established that this value is pullable") })
        #expect(notes.contains { $0.contains("docker manifest inspect swift:6.1@\(Self.id)") })
    }

    @Test("A descriptor whose digest is not the image id does not vouch for the id")
    func mismatchedDescriptorDoesNotVouch() {
        let notes = EnvironmentProbe.imageIdentityNotes(
            image: "swift:6.1",
            imageID: Self.id,
            repoDigests: ["swift@\(Self.id)"],
            descriptorJSON: """
            {"mediaType":"application/vnd.oci.image.index.v1+json","digest":"\(Self.amd64)","size":2625}
            """
        )
        #expect(notes.contains { $0.contains("can be pinned as one") } == false)
    }

    @Test("An image with no registry digest at all says only its local id is comparable")
    func noRegistryDigest() {
        let notes = EnvironmentProbe.imageIdentityNotes(
            image: "swift:6.1", imageID: Self.id, repoDigests: [], descriptorJSON: ""
        )
        #expect(notes.contains { $0.contains("no registry digest locally") })
    }
}
