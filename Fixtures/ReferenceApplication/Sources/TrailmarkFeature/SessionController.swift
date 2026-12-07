import Foundation
import TrailmarkCore
import TrailmarkData

/// Owns one live session and the save that ends it.
///
/// DEFECT 2, deliberate: `finishSync` applies whatever result arrives, without
/// checking that the generation it belongs to is still the newest intent. Tap
/// Save, change the activity's type, tap Save again, and the first response can
/// land last and overwrite the second. `traces/session-commit.json` records a
/// run where exactly that happened; the invariant that names it is
/// `ownership.stale-generation`.
public final class SessionController: @unchecked Sendable {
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

    public func finishSync(
        generation: Int,
        row: ActivityStore.ActivityRow,
        accountID: String
    ) {
        lock.lock()
        defer { lock.unlock() }
        store.upsert(row, accountID: accountID)
        savedRows.append(row)
    }

    public var currentGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }
}
