import Foundation

/// A bounded, account-scoped cache for the clip thumbnails the feed shows.
///
/// The cost accounting is the application's own: it counts the bytes it was
/// handed, which is not the process's resident memory and is never reported as
/// one.
public final class MediaCache: @unchecked Sendable {
    private struct Entry {
        let accountID: String
        let bytes: Int
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var orderedKeys: [String] = []
    private let maximumCostBytes: Int

    public init(maximumCostBytes: Int = 4 * 1024 * 1024) {
        self.maximumCostBytes = maximumCostBytes
    }

    public var costBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.reduce(0) { $0 + $1.bytes }
    }

    public func admit(key: String, bytes: Int, accountID: String) {
        lock.lock()
        defer { lock.unlock() }
        if entries[key] == nil { orderedKeys.append(key) }
        entries[key] = Entry(accountID: accountID, bytes: bytes)
        evictLocked()
    }

    public func bytes(forKey key: String, accountID: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key], entry.accountID == accountID else { return nil }
        return entry.bytes
    }

    public func evictAll(accountID: String) {
        lock.lock()
        defer { lock.unlock() }
        for (key, entry) in entries where entry.accountID == accountID {
            entries[key] = nil
            orderedKeys.removeAll { $0 == key }
        }
    }

    private func evictLocked() {
        var total = entries.values.reduce(0) { $0 + $1.bytes }
        while total > maximumCostBytes, let oldest = orderedKeys.first {
            total -= entries[oldest]?.bytes ?? 0
            entries[oldest] = nil
            orderedKeys.removeFirst()
        }
    }
}
