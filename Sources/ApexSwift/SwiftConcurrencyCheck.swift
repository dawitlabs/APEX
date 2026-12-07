import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// Compiles Swift sources under a recorded language mode with data-race
/// checking on, using the real compiler.
///
/// This is `swift.typecheck` with two differences that matter. It passes
/// `-swift-version` and `-strict-concurrency=complete` explicitly and **records
/// which mode produced the verdict**, because "it compiles" means something
/// different in Swift 5 mode and Swift 6 mode, and a result that does not say
/// which is not a result. And it refuses to report at all unless a negative
/// control has shown the mode is actually in effect: under Swift 5 mode a
/// mutable global is a warning, under Swift 6 it is an error, so a probe that
/// should fail and does not means the flags were ignored and every verdict
/// from the run would be meaningless.
///
/// The grouping, the import analysis and the reasons for skipping are
/// ``SwiftTypeCheck``'s — the same code, because the question "can the compiler
/// resolve this file without a build system" has one answer and two callers.
///
/// ## What a pass establishes
///
/// That the files in the attempted groups carry no diagnostic the compiler
/// raises under the recorded mode. It does not establish that the project is
/// free of data races: the compiler's checking is static and sound only for the
/// code it sees, `nonisolated(unsafe)`, `@unchecked Sendable` and `@preconcurrency`
/// all silence it by design, and nothing here runs a thread.
public struct SwiftConcurrencyCheck: Sendable {
    public static let checkID = "swift.concurrency"
    public static let checkVersion = 1

    public static let descriptor = CheckDescriptor(
        id: checkID,
        title: "Swift concurrency check",
        ecosystem: .swift,
        executesProjectCode: false,
        requiredCapabilities: [
            RequiredCapability(id: "swiftc", reason: "the compiler performs the concurrency checking"),
        ],
        synopsis: "Compile Swift sources with data-race checking under a recorded language mode. Bounded, and says which mode."
    )

    /// The language mode a run was performed under.
    ///
    /// Read from the project's manifest where `apex inspect` found one, and
    /// otherwise 6: a check that quietly fell back to 5 and reported a pass
    /// would be the defect this type exists to prevent.
    public enum LanguageMode: String, Sendable {
        case five = "5"
        case six = "6"

        var compilerArguments: [String] {
            ["-swift-version", rawValue, "-strict-concurrency=complete"]
        }

        var description: String {
            "Swift \(rawValue) language mode with -strict-concurrency=complete"
        }
    }

    public init() {}

    public func run(context: CheckContext) async -> CheckEvidence {
        let builder = EvidenceBuilder(descriptor: Self.descriptor, checkVersion: Self.checkVersion, context: context)
        let mode = Self.declaredMode(context: context)
        var limitations = [
            "The verdict is for \(mode.description). The same sources under another mode are a different question, and this check never reports one mode's result as the other's.",
            "Bounded the same way as swift.typecheck: a group is attempted only where the compiler can resolve every module it imports without a build system, decided from imports before anything runs.",
            "A pass means the compiler raised no diagnostic under this mode. It is not freedom from data races: the checking is static, nonisolated(unsafe), @unchecked Sendable and @preconcurrency all silence it by design, and nothing here runs a thread.",
            "Warnings are not failures here. Under Swift 5 mode most concurrency diagnostics are warnings, which is exactly why the mode is recorded.",
        ]

        guard let compilerPath = SystemProcessRunner.resolve(executable: "swiftc") else {
            return builder.finish(
                outcome: .unsupported,
                summary: "No Swift compiler on PATH, so no concurrency checking could run.",
                limitations: limitations
            )
        }
        let toolchain = await SwiftToolchain.identify(compilerPath: compilerPath, context: context)

        // The negative control, before any verdict: if a mutable global is
        // accepted under the mode this run claims, the flags did not take and
        // nothing below would mean anything.
        if case .failed(let reason) = await verifyModeIsInEffect(
            compilerPath: compilerPath, mode: mode, context: context
        ) {
            return builder.finish(
                outcome: .infrastructureError,
                summary: "The compiler did not apply \(mode.description), so no concurrency verdict from it would mean anything.",
                toolchain: toolchain,
                limitations: limitations + [reason]
            )
        }

        let groups = SwiftTypeCheck().makeGroups(context: context)
        let discovered = groups.reduce(0) { $0 + $1.absolutePaths.count }
        guard discovered > 0 else {
            return builder.finish(
                outcome: .skipped,
                summary: "No Swift sources were discovered\(context.component.map { " under \($0.id)" } ?? ""), so there was nothing to check.",
                toolchain: toolchain,
                files: FileTally(),
                limitations: limitations
            )
        }

        let attemptable = groups.filter { $0.skipReason == nil }
        let skipped = groups.filter { $0.skipReason != nil }
        let skippedFileCount = skipped.reduce(0) { $0 + $1.absolutePaths.count }
        for group in skipped.prefix(20) {
            limitations.append("not checked — \(group.name) (\(group.absolutePaths.count) file\(group.absolutePaths.count == 1 ? "" : "s")): \(group.skipReason ?? "")")
        }
        if skipped.count > 20 {
            limitations.append("\(skipped.count - 20) further groups were skipped for the same kinds of reason.")
        }

        guard !attemptable.isEmpty else {
            return builder.finish(
                outcome: .skipped,
                summary: "None of the \(discovered) discovered Swift files could be checked in a context APEX can assemble.",
                toolchain: toolchain,
                files: FileTally(discovered: discovered, skipped: skippedFileCount),
                limitations: limitations
            )
        }

        var commands: [CommandRecord] = []
        var diagnostics: [Diagnostic] = []
        var passedFiles = 0
        var failedFiles = 0
        var failedGroups: [String] = []
        var infrastructureGroups: [String] = []

        for group in attemptable {
            do {
                let result = try await context.run(
                    compilerPath,
                    ["-typecheck"] + mode.compilerArguments + group.absolutePaths,
                    workingDirectory: context.location.root
                )
                commands.append(CommandRecord(result: result, redactor: context.redactor))
                diagnostics += DiagnosticParser.parse(result.combinedOutput, redactor: context.redactor)
                if result.timedOut {
                    infrastructureGroups.append(group.name)
                    limitations.append("\(group.name): the check was still running after \(Int(context.timeout))s and was terminated.")
                } else if result.toolSucceeded {
                    passedFiles += group.absolutePaths.count
                } else {
                    failedFiles += group.absolutePaths.count
                    failedGroups.append(group.name)
                }
            } catch {
                infrastructureGroups.append(group.name)
                limitations.append("\(group.name): could not be handed to the compiler: \(error)")
            }
        }

        let tally = FileTally(
            discovered: discovered,
            attempted: passedFiles + failedFiles,
            passed: passedFiles,
            failed: failedFiles,
            skipped: skippedFileCount
        )
        let scopeNote = "\(tally.attempted) of \(discovered) discovered Swift files were checked under \(mode.description); \(skippedFileCount) were skipped with a reason recorded."

        if !failedGroups.isEmpty {
            return builder.finish(
                outcome: .failed,
                summary: "Concurrency checking failed in \(failedGroups.count) of \(attemptable.count) groups (\(failedGroups.prefix(5).joined(separator: ", "))). \(scopeNote)",
                toolchain: toolchain,
                commands: Array(commands.prefix(12)),
                files: tally,
                diagnostics: diagnostics,
                limitations: limitations
            )
        }
        if !infrastructureGroups.isEmpty {
            return builder.finish(
                outcome: .infrastructureError,
                summary: "\(infrastructureGroups.count) of \(attemptable.count) groups could not be checked at all. \(scopeNote)",
                toolchain: toolchain,
                commands: Array(commands.prefix(12)),
                files: tally,
                diagnostics: diagnostics,
                limitations: limitations
            )
        }
        return builder.finish(
            outcome: .passed,
            summary: "\(attemptable.count) group\(attemptable.count == 1 ? "" : "s") raised no diagnostic under \(mode.description). \(scopeNote)",
            toolchain: toolchain,
            commands: Array(commands.prefix(3)),
            files: tally,
            diagnostics: diagnostics,
            limitations: limitations
        )
    }

    /// The language mode to check under.
    ///
    /// `swiftLanguageModes: [.v5]` in a manifest means the project has not
    /// adopted Swift 6, and reporting its sources against mode 6 would be
    /// reporting a migration it has not done. Anything else is checked at 6.
    static func declaredMode(context: CheckContext) -> LanguageMode {
        let manifests = context.inventory.manifests.map(\.path)
        for manifest in manifests {
            guard let text = EcosystemSignatures.readBoundedText(
                at: context.location.root.appendingPathComponent(manifest)
            ) else { continue }
            guard text.contains("swiftLanguageModes") else { continue }
            // The first mode listed is the one SwiftPM uses.
            if let range = text.range(of: "swiftLanguageModes"),
               let open = text.range(of: "[", range: range.upperBound..<text.endIndex),
               let close = text.range(of: "]", range: open.upperBound..<text.endIndex) {
                let listed = text[open.upperBound..<close.lowerBound]
                if listed.contains(".v5"), !listed.contains(".v6") { return .five }
            }
            return .six
        }
        return .six
    }

    // MARK: Negative control

    enum ProbeResult {
        case ok
        case failed(String)
    }

    /// Proves the language mode and data-race checking actually took effect.
    ///
    /// Two probes. A valid one must be accepted, so a broken invocation is not
    /// mistaken for a strict compiler. Then a probe the mode must reject: a
    /// mutable global reachable from concurrent code is an error under Swift 6
    /// and a warning under Swift 5, so under mode 6 it must fail, and under
    /// mode 5 a sendability violation that is an error in both is used
    /// instead. If the probe the mode should reject is accepted, the flags were
    /// ignored.
    func verifyModeIsInEffect(
        compilerPath: String,
        mode: LanguageMode,
        context: CheckContext
    ) async -> ProbeResult {
        guard let directory = try? context.makeScratch("concurrency-probe") else {
            return .failed("a scratch directory for the compiler probe could not be created")
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        let valid = directory.appendingPathComponent("ApexConcurrencyProbeValid.swift")
        let rejected = directory.appendingPathComponent("ApexConcurrencyProbeRejected.swift")
        let validSource = """
        actor ApexConcurrencyProbeValid {
            private var count = 0
            func increment() { count += 1 }
        }

        """
        // Mutable global state: an error under Swift 6's data-race checking,
        // and a warning under 5. Under mode 5 the probe is a non-Sendable
        // value captured by an @Sendable closure, which both modes reject
        // under -strict-concurrency=complete.
        let rejectedSource = mode == .six
            ? """
            var apexConcurrencyProbeGlobal = 0
            func apexConcurrencyProbeRead() -> Int { apexConcurrencyProbeGlobal }

            """
            : """
            final class ApexConcurrencyProbeUnsendable { var value = 0 }
            func apexConcurrencyProbeEscape(_ subject: ApexConcurrencyProbeUnsendable) {
                let closure: @Sendable () -> Int = { subject.value }
                _ = closure
            }

            """
        guard (try? validSource.write(to: valid, atomically: true, encoding: .utf8)) != nil,
              (try? rejectedSource.write(to: rejected, atomically: true, encoding: .utf8)) != nil else {
            return .failed("the compiler probe sources could not be written")
        }

        guard let validResult = try? await context.run(
            compilerPath, ["-typecheck"] + mode.compilerArguments + [valid.path], workingDirectory: directory
        ) else {
            return .failed("the compiler could not be run on a valid probe source")
        }
        guard validResult.toolSucceeded else {
            return .failed("the compiler rejected a trivially correct actor under \(mode.description) with exit \(validResult.exitCode), so this invocation is not usable: \(validResult.combinedOutput.prefix(400))")
        }
        guard let rejectedResult = try? await context.run(
            compilerPath, ["-typecheck"] + mode.compilerArguments + [rejected.path], workingDirectory: directory
        ) else {
            return .failed("the compiler could not be run on a probe the mode must reject")
        }
        guard !rejectedResult.toolSucceeded else {
            return .failed("the compiler accepted a probe that \(mode.description) must reject, so the language mode and data-race checking did not take effect and no verdict from this run would mean anything")
        }
        return .ok
    }
}
