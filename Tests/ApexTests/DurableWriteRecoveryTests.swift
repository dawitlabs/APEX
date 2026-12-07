import ApexCore
import ApexExperience
import Foundation
import Testing

/// A real durable write, really interrupted, really recovered.
///
/// Everything else in the reliability suite builds a trace by hand. This
/// writes files in a temporary directory, interrupts a write part-way,
/// recovers from what survived, and records what happened with
/// ``TraceRecorder`` — so the events describe work that occurred rather than
/// work that was described. The recorded trace is then judged by
/// ``LifecycleVerifier`` with no special case: the same invariants, over
/// events a real sequence produced.
///
/// ## What this establishes, and what it does not
///
/// It establishes that the write-temporary-then-rename pattern leaves a
/// readable store after an interruption and that the in-place pattern does
/// not, **on this filesystem, in this process**. It establishes nothing about
/// power loss, `fsync` ordering, a device's write cache, or any mobile
/// filesystem: the process is not killed, the kernel is not involved beyond
/// ordinary file calls, and no barrier is tested. A crash between the write
/// and the rename is modelled by returning early.
///
/// ``ProcessRecoveryTests`` is the stronger version of the same two
/// strategies, where a child process really is killed with SIGKILL between the
/// two writes. It does not supersede this file — the invariants and metrics
/// here are driven over a much longer sequence than a killed child can record
/// — and it does not reach durability either, for the same reason: surviving
/// SIGKILL is not surviving power loss.
///
/// Everything happens inside a ``TemporaryDirectory`` and nothing outside it
/// is touched.
@Suite("Durable write recovery", .serialized)
struct DurableWriteRecoveryTests {
    /// One record of the store, so the store has structure to be left half of.
    struct Entry: Codable, Equatable {
        var id: String
        var distanceMetres: Int
    }

    /// Writes a JSON store, and can be interrupted part-way through.
    ///
    /// Two strategies, which is the whole point: `inPlace` truncates the real
    /// file and writes into it, `temporaryThenRename` writes a sibling and
    /// renames it over the target. An interruption during the first leaves the
    /// store truncated; during the second it leaves the store untouched and a
    /// temporary file behind.
    struct Store {
        enum Strategy { case inPlace, temporaryThenRename }

        let url: URL
        var clock: Int64 = 0
        var recorder: TraceRecorder

        /// Writes `entries`, stopping after `bytesBeforeInterruption` bytes
        /// when that is set. Returns whether it committed.
        mutating func write(
            _ entries: [Entry],
            strategy: Strategy,
            recordID: String,
            interruptAfter bytesBeforeInterruption: Int? = nil
        ) throws -> Bool {
            let payload = try ApexJSON.encoder().encode(entries)
            clock += 1_000_000
            recorder.record(.persistenceBegan, at: clock, recordID: recordID)

            let target = strategy == .inPlace ? url : url.appendingPathExtension("writing")
            if strategy == .inPlace {
                try Data().write(to: url)
            }

            if let limit = bytesBeforeInterruption {
                try payload.prefix(limit).write(to: target)
                clock += 1_000_000
                recorder.record(
                    .persistenceInterrupted, at: clock,
                    failureReason: "the process stopped after \(limit) of \(payload.count) bytes",
                    failureCategory: .interrupted,
                    recordID: recordID
                )
                return false
            }

            try payload.write(to: target)
            if strategy == .temporaryThenRename {
                // replaceItemAt requires the destination to exist, so the
                // first write of a new store has to move instead. The pattern
                // being tested is the rename; this branch is Foundation's
                // shape for it, not a second strategy.
                if FileManager.default.fileExists(atPath: url.path) {
                    _ = try FileManager.default.replaceItemAt(url, withItemAt: target)
                } else {
                    try FileManager.default.moveItem(at: target, to: url)
                }
            }
            clock += 1_000_000
            recorder.record(.persistenceCommitted, at: clock, recordID: recordID)
            return true
        }

        /// Reads the store back, recording a restore when it had to fall back.
        mutating func recover(recordID: String) -> [Entry]? {
            guard let data = try? Data(contentsOf: url),
                  let entries = try? ApexJSON.decoder().decode([Entry].self, from: data) else {
                return nil
            }
            clock += 1_000_000
            recorder.record(.checkpointRestored, at: clock, recordID: recordID)
            return entries
        }
    }

    static func recorder() -> TraceRecorder {
        var recorder = TraceRecorder(
            traceID: "durable-write",
            producer: TraceProducer(name: "ApexTests.DurableWriteRecovery", version: Apex.version),
            declaredProvenance: .recorded
        )
        recorder.beginScenario(
            id: "store.write",
            title: "Writing the activity store",
            contractID: "store",
            environment: ScenarioEnvironment(
                platform: "portable",
                notes: ["Ran in a temporary directory on the host filesystem. No device, no simulator, no power loss."]
            ),
            knownGaps: [
                "The interruption is a return before the commit, not a killed process. Nothing here exercises fsync ordering or a device write cache.",
            ]
        )
        return recorder
    }

    static let contract = ScenarioContract(
        id: "store",
        description: "The activity store survives an interrupted write",
        scenarios: [IdentityPattern("store.*")],
        records: [PersistenceContract(
            records: IdentityPattern("activity-store"),
            requireTerminalEvent: true,
            requireRecoveryAfterInterruption: true
        )]
    )

    private static let entries = [
        Entry(id: "a", distanceMetres: 4200),
        Entry(id: "b", distanceMetres: 8100),
    ]

    // MARK: the interruption is real

    @Test("An in-place write interrupted part-way leaves the store unreadable")
    func inPlaceWriteLosesTheStore() throws {
        let directory = try TemporaryDirectory()
        var store = Store(
            url: directory.url.appendingPathComponent("activities.json"),
            recorder: Self.recorder()
        )

        #expect(try store.write(Self.entries, strategy: .inPlace, recordID: "activity-store"))
        #expect(store.recover(recordID: "activity-store") == Self.entries)

        // Now interrupt one. The file on disk is a prefix of valid JSON, which
        // is not valid JSON.
        let committed = try store.write(
            Self.entries, strategy: .inPlace, recordID: "activity-store", interruptAfter: 20
        )
        #expect(!committed)
        let survived = try Data(contentsOf: store.url)
        #expect(survived.count == 20)
        #expect(store.recover(recordID: "activity-store") == nil)

        // And the trace of what happened fails the contract, because an
        // interruption nobody could recover from is exactly the finding.
        var recorder = store.recorder
        let trace = recorder.finish(generatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let verification = LifecycleVerifier.verify(
            scenario: trace.scenarios[0], contract: Self.contract,
            limits: .default, declaredProvenance: .recorded
        )
        #expect(verification.violations.contains {
            $0.invariantID == InvariantCatalogue.persistenceUnrecovered.id
        })
    }

    @Test("Writing a temporary file and renaming it leaves the previous store intact")
    func renameSurvivesTheInterruption() throws {
        let directory = try TemporaryDirectory()
        var store = Store(
            url: directory.url.appendingPathComponent("activities.json"),
            recorder: Self.recorder()
        )

        #expect(try store.write(Self.entries, strategy: .temporaryThenRename, recordID: "activity-store"))
        let interrupted = try store.write(
            [Entry(id: "c", distanceMetres: 100)],
            strategy: .temporaryThenRename, recordID: "activity-store", interruptAfter: 12
        )
        #expect(!interrupted)

        // The store still holds the committed entries: the rename never
        // happened, so nothing overwrote them.
        #expect(store.recover(recordID: "activity-store") == Self.entries)
        // And the half-written sibling is still there to be cleaned up, which
        // is the cost of the pattern and worth stating.
        #expect(FileManager.default.fileExists(atPath: store.url.appendingPathExtension("writing").path))

        var recorder = store.recorder
        let trace = recorder.finish(generatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let verification = LifecycleVerifier.verify(
            scenario: trace.scenarios[0], contract: Self.contract,
            limits: .default, declaredProvenance: .recorded
        )
        // The recovery was recorded, so the interruption invariant is
        // satisfied — and it was evaluated, which is the part that matters.
        #expect(verification.evaluatedInvariants.contains(InvariantCatalogue.persistenceUnrecovered.id))
        #expect(verification.violations.isEmpty, "\(verification.violations.map(\.invariantID))")
    }

    @Test("The recorded trace is structurally valid, and its provenance says it was recorded")
    func theTraceIsHonest() throws {
        let directory = try TemporaryDirectory()
        var store = Store(
            url: directory.url.appendingPathComponent("activities.json"),
            recorder: Self.recorder()
        )
        _ = try store.write(Self.entries, strategy: .temporaryThenRename, recordID: "activity-store")
        _ = store.recover(recordID: "activity-store")

        var recorder = store.recorder
        let trace = recorder.finish(generatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        // The only defect is the gap the producer declared itself, which the
        // validator surfaces rather than letting it sit in a field nobody
        // reads. Declaring a gap is honest and still costs something.
        let defects = TraceValidator.validate(trace)
        #expect(defects.allSatisfy { $0.code == .producerDeclaredGap })
        #expect(defects.count == 1)
        #expect(trace.declaredProvenance == .recorded)
        // Recorded by APEX's own test, and still not a device measurement. The
        // scenario says so in its own known gaps rather than in a comment
        // nobody reading the trace would see.
        #expect(trace.scenarios[0].knownGaps.contains { $0.contains("not a killed process") })
    }

    @Test("The recovery latency is measured from the interruption, and is unavailable when nobody recovered")
    func recoveryLatencyIsMeasured() throws {
        let directory = try TemporaryDirectory()
        var store = Store(
            url: directory.url.appendingPathComponent("activities.json"),
            recorder: Self.recorder()
        )
        _ = try store.write(Self.entries, strategy: .temporaryThenRename, recordID: "activity-store")
        _ = try store.write(
            Self.entries, strategy: .temporaryThenRename, recordID: "activity-store", interruptAfter: 12
        )
        _ = store.recover(recordID: "activity-store")

        var recorder = store.recorder
        let trace = recorder.finish(generatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let observations = ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: Self.contract)
        let latency = try #require(
            observations.first { $0.metricID == ExperienceMetricCatalogue.recoveryLatency.id }
        )
        // One millisecond per recorded step, by construction of the test's own
        // clock: this is the distance between two events, not a measurement of
        // how long a filesystem took.
        #expect(latency.value == 0.001)
        #expect(latency.method == .traceDerived)

        // With no interruption at all it is unavailable, naming why.
        var clean = Store(
            url: directory.url.appendingPathComponent("clean.json"), recorder: Self.recorder()
        )
        _ = try clean.write(Self.entries, strategy: .temporaryThenRename, recordID: "activity-store")
        var cleanRecorder = clean.recorder
        let cleanTrace = cleanRecorder.finish(generatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let cleanLatency = try #require(
            ScenarioMeasurement.derive(scenario: cleanTrace.scenarios[0], contract: Self.contract)
                .first { $0.metricID == ExperienceMetricCatalogue.recoveryLatency.id }
        )
        #expect(cleanLatency.value == nil)
        #expect(cleanLatency.detail?.contains("no persistence.interrupted") == true)
    }

    @Test("The commit ratio counts what settled, and a write still in progress is in neither term")
    func commitRatio() throws {
        let directory = try TemporaryDirectory()
        var store = Store(
            url: directory.url.appendingPathComponent("activities.json"),
            recorder: Self.recorder()
        )
        _ = try store.write(Self.entries, strategy: .temporaryThenRename, recordID: "activity-a")
        _ = try store.write(
            Self.entries, strategy: .temporaryThenRename, recordID: "activity-b", interruptAfter: 12
        )
        // A third that began and has not finished: recorded directly, because
        // the store has no way to begin a write and leave it open.
        var recorder = store.recorder
        recorder.record(.persistenceBegan, at: store.clock + 1_000_000, recordID: "activity-c")
        let trace = recorder.finish(generatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let ratio = try #require(
            ScenarioMeasurement.derive(scenario: trace.scenarios[0], contract: Self.contract)
                .first { $0.metricID == ExperienceMetricCatalogue.persistenceDurabilityRatio.id }
        )
        #expect(ratio.value == 0.5)
        #expect(ratio.detail?.contains("1 still in flight") == true)
    }
}
