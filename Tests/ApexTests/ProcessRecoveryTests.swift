// A real process, really killed, and what the next process can read.
//
// `DurableWriteRecoveryTests` models an interruption by returning before the
// commit, and says so in its own known gaps: "the interruption is a return
// before the commit, not a killed process." This file closes that gap as far
// as a portable test honestly can. A child process starts a write, the parent
// sends it SIGKILL, and a second reader — the restarted process — sees what
// survived.
//
// SIGKILL is the point. It cannot be caught, blocked or handled, so no
// `defer`, no signal handler, no atexit and no flush runs in the child. What is
// on disk afterwards is what the kernel had already accepted.
//
// ## What this establishes
//
// That write-to-a-sibling-then-rename leaves the previous store readable when
// the writing process dies part-way, and that truncate-and-write-in-place does
// not, **on this filesystem, with this kernel, for a process killed between two
// ordinary `write` calls.**
//
// ## What it does not establish, and nothing here should be read as doing
//
//   - Durability. Nothing is fsync'd, no write barrier is tested, no device
//     write cache is involved and the power is never cut. A rename that
//     survives SIGKILL may still not survive power loss, and the trace these
//     tests record says so in its own known gaps.
//   - Anything about a mobile filesystem, a device, or an application. This is
//     a container's overlay or ext4 under a Linux kernel.
//   - That a `persistence.committed` event means anything more than the
//     producer believing a write is durable. APEX reads no filesystem journal.
//     Here the *observer* records the child's interruption, because a killed
//     process records nothing: the trace's known gaps name that asymmetry
//     rather than letting a reader assume the writer wrote its own epitaph.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

import ApexCore
import ApexExperience
import Foundation
import Testing

@Suite("Process termination and restart around a persistence boundary", .serialized)
struct ProcessRecoveryTests {
    /// What the child was asked to do, and what the parent saw it do.
    struct Killed {
        var exitStatus: Int32
        var terminatedBySignal: Bool
        var survivingStore: String?
        var leftoverTemporaries: [String]
    }

    /// Runs a writer in a child process and kills it while it is mid-write.
    ///
    /// The child is `/bin/sh` rather than a re-exec of the test binary: the
    /// test binary cannot be relied on to be re-entrant, and the behaviour
    /// under test is the ordering of file operations, which a shell performs
    /// with the same system calls.
    ///
    /// The child blocks on `read` from a pipe the parent holds open and never
    /// writes to, rather than on `sleep`. `read` is a shell builtin, so the
    /// shell itself is what blocks and SIGKILL ends the whole thing at once;
    /// `sleep` is a forked child, and killing the shell left it orphaned with
    /// `waitUntilExit` sitting there for the full duration. The parent kills
    /// only after confirming the first write landed, so there is no race: if
    /// the window were ever missed, the assertions would report a surviving
    /// complete store rather than passing.
    private func killMidWrite(
        in directory: URL,
        script: String,
        firstWriteLands: @escaping (URL) -> Bool
    ) throws -> Killed {
        let store = directory.appendingPathComponent("store.json")
        try "OLD-AND-VALID".write(to: store, atomically: true, encoding: .utf8)

        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", script]
        child.currentDirectoryURL = directory
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        // Held open and never written to, so the child's `read` never returns.
        let stdin = Pipe()
        child.standardInput = stdin
        try child.run()

        // Wait for the first write to be observable before killing, so the
        // test is not racing the shell's own startup.
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !firstWriteLands(directory) { usleep(5000) }
        #expect(firstWriteLands(directory), "the child never reached its first write")

        kill(child.processIdentifier, SIGKILL)
        child.waitUntilExit()
        stdin.fileHandleForWriting.closeFile()

        let surviving = try? String(contentsOf: store, encoding: .utf8)
        let temporaries = (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?
            .filter { $0.hasSuffix(".tmp") }
            .sorted() ?? []

        return Killed(
            exitStatus: child.terminationStatus,
            terminatedBySignal: child.terminationReason == .uncaughtSignal,
            survivingStore: surviving,
            leftoverTemporaries: temporaries
        )
    }

    /// The trace an observer records about a child it killed. The producer is
    /// the observer, which is the honest label: the child recorded nothing
    /// because it was killed.
    private func observedTrace(
        recovered: Bool,
        interruptedAt: Int64 = 2_000_000,
        recoveredAt: Int64 = 5_000_000
    ) -> InteractionTrace {
        var recorder = TraceRecorder(
            traceID: "process-recovery",
            producer: TraceProducer(
                name: "ApexTests.ProcessRecovery",
                version: Apex.version,
                notes: ["Records what the parent observed of a child it killed with SIGKILL."]
            ),
            declaredProvenance: .recorded
        )
        recorder.beginScenario(
            id: "store.write",
            title: "A store write interrupted by SIGKILL",
            contractID: "store",
            environment: ScenarioEnvironment(
                platform: "portable",
                notes: ["A child process on the host filesystem. No device, no simulator, no power loss."]
            ),
            knownGaps: [
                "The writer was killed with SIGKILL and recorded nothing itself; every event here was recorded by the observing parent, which is why no persistence.committed appears for the interrupted attempt.",
                "Nothing was fsync'd and no write barrier was tested. Surviving SIGKILL is not surviving power loss.",
            ]
        )
        recorder.record(.persistenceBegan, at: 1_000_000, recordID: "activity-store")
        recorder.record(
            .persistenceInterrupted, at: interruptedAt,
            failureReason: "the writing process was killed with SIGKILL",
            failureCategory: .interrupted,
            recordID: "activity-store"
        )
        if recovered {
            recorder.record(.checkpointRestored, at: recoveredAt, recordID: "activity-store")
            recorder.record(.persistenceCommitted, at: recoveredAt + 1_000_000, recordID: "activity-store")
        }
        return recorder.finish(generatedAt: Date(timeIntervalSince1970: 0))
    }

    private static let contract = ScenarioContract(
        id: "store",
        description: "The activity store survives a killed writer",
        scenarios: [IdentityPattern("store.*")],
        records: [PersistenceContract(
            records: IdentityPattern("activity-store"),
            requireTerminalEvent: true,
            requireRecoveryAfterInterruption: true
        )]
    )

    private func verify(_ trace: InteractionTrace) throws -> ScenarioVerification {
        let scenario = try #require(trace.scenarios.first)
        return LifecycleVerifier.verify(
            scenario: scenario,
            contract: Self.contract,
            limits: .default,
            declaredProvenance: trace.declaredProvenance
        )
    }

    // MARK: The two strategies, under a real kill

    @Test("A writer killed while truncating in place leaves the previous store destroyed")
    func inPlaceWriteKilledLosesTheStore() throws {
        let temporary = try TemporaryDirectory()
        // Truncates the real file, writes the first half, then sleeps. The kill
        // lands in the gap, so the second half never arrives.
        let script = """
        : > store.json
        printf 'FIRST-HALF' >> store.json
        read blocked
        printf 'SECOND-HALF' >> store.json
        """
        let outcome = try killMidWrite(in: temporary.url, script: script) { directory in
            let path = directory.appendingPathComponent("store.json")
            return (try? String(contentsOf: path, encoding: .utf8)) == "FIRST-HALF"
        }

        #expect(outcome.terminatedBySignal, "SIGKILL, so the child cannot have exited normally")
        #expect(outcome.survivingStore == "FIRST-HALF", "the old store is gone and a half-written one is in its place")
        #expect(outcome.survivingStore != "OLD-AND-VALID")
        #expect(outcome.leftoverTemporaries.isEmpty, "nothing was written to a sibling, so nothing is left behind")

        // Nobody could recover: there is no previous store and no temporary.
        let verification = try verify(observedTrace(recovered: false))
        #expect(verification.violations.contains { $0.invariantID == "persistence.interruption-unrecovered" },
                "\(verification.violations.map(\.invariantID))")
    }

    @Test("A writer killed between writing a sibling and renaming it leaves the previous store intact")
    func renameKilledKeepsTheStore() throws {
        let temporary = try TemporaryDirectory()
        // Writes a sibling, sleeps, then renames. The kill lands before the
        // rename, so store.json is untouched and the sibling is orphaned.
        let script = """
        printf 'FIRST-HALF' > store.json.tmp
        read blocked
        printf 'SECOND-HALF' >> store.json.tmp
        mv store.json.tmp store.json
        """
        let outcome = try killMidWrite(in: temporary.url, script: script) { directory in
            let path = directory.appendingPathComponent("store.json.tmp")
            return (try? String(contentsOf: path, encoding: .utf8)) == "FIRST-HALF"
        }

        #expect(outcome.terminatedBySignal)
        #expect(outcome.survivingStore == "OLD-AND-VALID", "the rename never ran, so the store is exactly as it was")
        #expect(outcome.leftoverTemporaries == ["store.json.tmp"], "the partial write is identifiable and discardable")

        // The restarted process reads the intact store and discards the
        // orphan: a recovery actually happened.
        let recovered = try String(contentsOf: temporary.url.appendingPathComponent("store.json"), encoding: .utf8)
        #expect(recovered == "OLD-AND-VALID")
        try FileManager.default.removeItem(at: temporary.url.appendingPathComponent("store.json.tmp"))

        let verification = try verify(observedTrace(recovered: true))
        #expect(verification.violations.isEmpty, "\(verification.violations.map(\.invariantID))")
        #expect(verification.evaluatedInvariants.contains("persistence.interruption-unrecovered"),
                "the invariant was evaluated and held, which is a pass rather than a silence")
    }

    // MARK: The harness is not fooling itself

    @Test("A child that is never killed finishes, so the kill is what produced the interruption")
    func unkilledChildCompletes() throws {
        let temporary = try TemporaryDirectory()
        let store = temporary.url.appendingPathComponent("store.json")
        try "OLD-AND-VALID".write(to: store, atomically: true, encoding: .utf8)

        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", """
        printf 'FIRST-HALF' > store.json.tmp
        printf 'SECOND-HALF' >> store.json.tmp
        mv store.json.tmp store.json
        """]
        child.currentDirectoryURL = temporary.url
        try child.run()
        child.waitUntilExit()

        #expect(child.terminationStatus == 0)
        #expect(child.terminationReason == .exit, "nothing signalled this one")
        #expect(try String(contentsOf: store, encoding: .utf8) == "FIRST-HALFSECOND-HALF")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: temporary.url.path)
            .filter { $0.hasSuffix(".tmp") }
        #expect(leftovers.isEmpty, "a completed rename leaves no sibling")
    }

    @Test("The observed trace is structurally valid and names the asymmetry it was recorded under")
    func theObservedTraceIsHonest() throws {
        let trace = observedTrace(recovered: true)
        // A declared known gap is itself reported, which is the design: a
        // producer that admits a hole has that hole carried into the report
        // rather than quietly accepted. Asserting "no defects" would have
        // meant asserting the gaps had been swallowed.
        let defects = TraceValidator.validate(trace, limits: TraceLimits.default)
        #expect(defects.allSatisfy { $0.code == .producerDeclaredGap },
                "the only defects are the two gaps this producer declared: \(defects.map(\.code))")
        #expect(defects.count == 2)
        #expect(trace.declaredProvenance == .recorded)
        let gaps = try #require(trace.scenarios.first).knownGaps
        #expect(gaps.contains { $0.contains("SIGKILL") && $0.contains("recorded nothing itself") })
        #expect(gaps.contains { $0.contains("power loss") },
                "a reader must not take surviving SIGKILL for durability")
        let kinds = try #require(trace.scenarios.first).events.map(\.kind)
        #expect(kinds.filter { $0 == .persistenceCommitted }.count == 1,
                "the interrupted attempt has no commit of its own; only the recovery does")
    }
}
