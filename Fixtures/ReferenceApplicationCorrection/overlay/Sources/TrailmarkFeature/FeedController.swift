import Foundation
import TrailmarkData

/// The shared activity feed, and the thumbnail cache behind it.
///
/// Correction for DEFECT 3: switching account evicts the thumbnails the
/// previous account admitted before the new account can read anything, so a
/// cache entry never outlives the account that fetched it.
public final class FeedController: @unchecked Sendable {
    private let store: ActivityStore
    private let media: MediaCache
    private let lock = NSLock()
    private var accountID: String

    public init(store: ActivityStore, media: MediaCache, accountID: String) {
        self.store = store
        self.media = media
        self.accountID = accountID
    }

    public var currentAccountID: String {
        lock.lock()
        defer { lock.unlock() }
        return accountID
    }

    public func switchAccount(to newAccountID: String) {
        lock.lock()
        let previous = accountID
        accountID = newAccountID
        lock.unlock()
        guard previous != newAccountID else { return }
        media.evictAll(accountID: previous)
    }

    public func page(limit: Int) -> [ActivityStore.ActivityRow] {
        let account = currentAccountID
        let rows = store.activities(accountID: account)
        return Array(rows.prefix(max(0, limit)))
    }

    public func admitThumbnail(key: String, bytes: Int) {
        media.admit(key: key, bytes: bytes, accountID: currentAccountID)
    }

    public func thumbnailBytes(forKey key: String) -> Int? {
        media.bytes(forKey: key, accountID: currentAccountID)
    }
}
