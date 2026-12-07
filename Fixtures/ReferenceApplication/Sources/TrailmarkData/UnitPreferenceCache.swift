import Foundation

/// The account's distance-unit preference, cached in memory.
public final class UnitPreferenceCache: @unchecked Sendable {
    public static let shared = UnitPreferenceCache()

    private let lock = NSLock()
    private var imperialAccounts: Set<String> = []

    public init() {}

    public func set(prefersImperial: Bool, for accountID: String) {
        lock.lock()
        defer { lock.unlock() }
        if prefersImperial {
            imperialAccounts.insert(accountID)
        } else {
            imperialAccounts.remove(accountID)
        }
    }

    public func prefersImperial(for accountID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return imperialAccounts.contains(accountID)
    }
}
