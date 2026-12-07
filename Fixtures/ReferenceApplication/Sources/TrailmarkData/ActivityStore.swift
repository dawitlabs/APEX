import Foundation

/// Activities held per account.
///
/// Reads and writes name the account, so a switch cannot hand one account's
/// rows to another. The interaction trace in `traces/` is where that claim is
/// checked against what the application recorded at runtime.
public final class ActivityStore: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [String: [String: ActivityRow]] = [:]

    public struct ActivityRow: Sendable, Equatable {
        public let id: String
        public let kind: String
        public let elapsedSeconds: Double
        public let distanceMetres: Double

        public init(id: String, kind: String, elapsedSeconds: Double, distanceMetres: Double) {
            self.id = id
            self.kind = kind
            self.elapsedSeconds = elapsedSeconds
            self.distanceMetres = distanceMetres
        }
    }

    public init() {}

    public func upsert(_ row: ActivityRow, accountID: String) {
        lock.lock()
        defer { lock.unlock() }
        rows[accountID, default: [:]][row.id] = row
    }

    public func activities(accountID: String) -> [ActivityRow] {
        lock.lock()
        defer { lock.unlock() }
        return (rows[accountID] ?? [:]).values.sorted { $0.id < $1.id }
    }

    public func removeAll(accountID: String) {
        lock.lock()
        defer { lock.unlock() }
        rows[accountID] = nil
    }
}
