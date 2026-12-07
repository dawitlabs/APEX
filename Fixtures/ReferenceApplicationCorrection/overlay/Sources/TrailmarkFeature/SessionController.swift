import Foundation
import TrailmarkCore
import TrailmarkData

/// Owns one live session and the save that ends it.
///
/// Correction for DEFECT 2: `finishSync` compares the generation the result
/// belongs to against the newest intent and discards a superseded one. The
/// discard is reported to the caller so that it can be recorded as a cancelled
/// operation rather than disappearing.
public final class SessionController: @unchecked Sendable {
    public enum SyncOutcome: Equatable, Sendable {
        case applied
        case discardedAsSuperseded(generation: Int, newest: Int)
    }

    private let store: ActivityStore
    private let lock = NSLock()
    private var clock = SessionClock()
    private var generation = 0

    public private(set) var savedRows: [ActivityStore.ActivityRow] = []

    public init(store: ActivityStore) {
        self.store = store
    }

    public func start(at reading: Double) {
        lock.lock()
        defer { lock.unlock() }
        clock.start(at: reading)
    }

    public func pause(at reading: Double) {
        lock.lock()
        defer { lock.unlock() }
        clock.pause(at: reading)
    }

    public func elapsed(at reading: Double) -> Double {
        lock.lock()
        defer { lock.unlock() }
        return clock.elapsed(at: reading)
    }

    /// Starts a save and returns the generation it belongs to.
    public func beginSync() -> Int {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        return generation
    }

    @discardableResult
    public func finishSync(
        generation: Int,
        row: ActivityStore.ActivityRow,
        accountID: String
    ) -> SyncOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard generation == self.generation else {
            return .discardedAsSuperseded(generation: generation, newest: self.generation)
        }
        store.upsert(row, accountID: accountID)
        savedRows.append(row)
        return .applied
    }

    public var currentGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }
}
