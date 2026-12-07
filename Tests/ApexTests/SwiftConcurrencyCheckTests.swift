import ApexCore
import ApexSwift
import ApexVerification
import Foundation
import Testing

/// The concurrency check's language mode, and the negative control that makes
/// its verdict mean anything.
///
/// The control is the point of the suite. A compiler that ignores
/// `-swift-version 6 -strict-concurrency=complete` would accept everything and
/// the check would report a pass over sources nobody checked, which is
/// precisely the shape of defect the repository has been bitten by before. So
/// the first two tests make the control fire with a fake compiler, rather than
/// trusting that it would.
@Suite("Swift concurrency check")
struct SwiftConcurrencyCheckTests {
    private func writePackage(_ directory: TemporaryDirectory, languageModes: String) throws {
        _ = try directory.write(
            """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(
                name: "Probe",
                targets: [.target(name: "Probe", swiftSettings: [])],
                swiftLanguageModes: [\(languageModes)]
            )
            """,
            to: "Package.swift"
        )
        _ = try directory.write("public enum Probe { public static let value = 1 }\n", to: "Sources/Probe/Probe.swift")
    }

    // MARK: the negative control

    @Test("A compiler that accepts a probe the mode must reject is an infrastructure error, not a pass")
    func modeNotInEffectIsRefused() async throws {
        let directory = try TemporaryDirectory()
        try writePackage(directory, languageModes: ".v6")
        // Accepts everything, which is what a compiler ignoring the flags
        // looks like from here.
        let context = try makeContext(directory, runner: FakeProcessRunner(exitCode: 0))
        let evidence = await SwiftConcurrencyCheck().run(context: context)
        #expect(evidence.outcome == .infrastructureError)
        #expect(evidence.limitations.contains { $0.contains("did not take effect") })
        // And no file is reported as having passed.
        #expect(evidence.files?.passed ?? 0 == 0)
    }

    @Test("A compiler that rejects a correct actor is an infrastructure error too")
    func brokenInvocationIsRefused() async throws {
        let directory = try TemporaryDirectory()
        try writePackage(directory, languageModes: ".v6")
        let context = try makeContext(directory, runner: FakeProcessRunner(
            exitCode: 1, standardError: "error: unknown argument '-strict-concurrency'"
        ))
        let evidence = await SwiftConcurrencyCheck().run(context: context)
        #expect(evidence.outcome == .infrastructureError)
        #expect(evidence.limitations.contains { $0.contains("trivially correct actor") })
    }

    @Test("With no compiler the outcome is unsupported, which is not a pass and not a failure")
    func noCompilerIsUnsupported() async throws {
        // Asserted through the descriptor rather than by hiding PATH: the
        // check declares swiftc as a required capability, so a host without
        // one is reported as unable rather than as clean.
        let required = SwiftConcurrencyCheck.descriptor.requiredCapabilities.map(\.id)
        #expect(required == ["swiftc"])
        #expect(!SwiftConcurrencyCheck.descriptor.executesProjectCode)
    }

    // MARK: the language mode is read, not assumed

    @Test("A manifest declaring only Swift 5 mode is checked at 5, and the verdict says so")
    func swiftFiveManifest() async throws {
        let directory = try TemporaryDirectory()
        try writePackage(directory, languageModes: ".v5")
        let context = try makeContext(directory, runner: FakeProcessRunner(exitCode: 0))
        let evidence = await SwiftConcurrencyCheck().run(context: context)
        // The control still fires, because the fake accepts everything. What
        // this test establishes is which mode it claimed.
        #expect(evidence.outcome == .infrastructureError)
        #expect(evidence.limitations.contains { $0.contains("Swift 5 language mode") })
        #expect(!evidence.limitations.contains { $0.contains("Swift 6 language mode") })
    }

    @Test("A manifest listing both modes is checked at 6: the stricter claim is not assumed away")
    func bothModesChecksAtSix() async throws {
        let directory = try TemporaryDirectory()
        try writePackage(directory, languageModes: ".v6, .v5")
        let context = try makeContext(directory, runner: FakeProcessRunner(exitCode: 0))
        let evidence = await SwiftConcurrencyCheck().run(context: context)
        #expect(evidence.limitations.contains { $0.contains("Swift 6 language mode") })
    }

    @Test("A project with no declared mode is checked at 6 rather than quietly at 5")
    func noDeclaredMode() async throws {
        let directory = try TemporaryDirectory()
        _ = try directory.write(
            """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "Probe", targets: [.target(name: "Probe")])
            """,
            to: "Package.swift"
        )
        _ = try directory.write("public enum Probe { public static let value = 1 }\n", to: "Sources/Probe/Probe.swift")
        let context = try makeContext(directory, runner: FakeProcessRunner(exitCode: 0))
        let evidence = await SwiftConcurrencyCheck().run(context: context)
        #expect(evidence.limitations.contains { $0.contains("Swift 6 language mode") })
    }

    // MARK: the real compiler

    @Test(
        "The real compiler rejects the Swift 6 probe and accepts the actor",
        .enabled(if: swiftToolchainAvailable)
    )
    func realCompilerAppliesTheMode() async throws {
        let directory = try TemporaryDirectory()
        try writePackage(directory, languageModes: ".v6")
        let context = try makeContext(directory, timeout: 120)
        let evidence = await SwiftConcurrencyCheck().run(context: context)
        // The control passed, so the outcome is about the sources rather than
        // about the toolchain.
        #expect(evidence.outcome != .infrastructureError, "\(evidence.summary)")
        #expect(evidence.outcome == .passed, "\(evidence.summary)")
        #expect(evidence.limitations.contains { $0.contains("not freedom from data races") })
    }

    @Test(
        "A real data-race violation under Swift 6 mode fails the check",
        .enabled(if: swiftToolchainAvailable)
    )
    func realViolationFails() async throws {
        let directory = try TemporaryDirectory()
        try writePackage(directory, languageModes: ".v6")
        // Mutable global state: an error under Swift 6's data-race checking.
        // This is the positive side of the control — the check is shown to
        // fail on something real before a pass from it is believed.
        _ = try directory.write(
            """
            public var probeCounter = 0
            public func probeRead() -> Int { probeCounter }

            """,
            to: "Sources/Probe/Racy.swift"
        )
        let context = try makeContext(directory, timeout: 120)
        let evidence = await SwiftConcurrencyCheck().run(context: context)
        #expect(evidence.outcome == .failed, "\(evidence.summary)")
        #expect(evidence.files?.failed ?? 0 > 0)
        #expect(!evidence.diagnostics.isEmpty)
    }
}
