import Foundation
import TrailmarkData

/// The shared activity feed, and the thumbnail cache behind it.
///
/// DEFECT 3, deliberate: `switchAccount` changes the account the feed reads
/// without evicting the thumbnails the previous account's session admitted, so
/// a cache entry outlives the account that fetched it. The store keys by
/// account and refuses the read, but the cache was handed the key directly.
/// `traces/session-commit.json` records the resource changing owner with no
/// transfer between; the invariant is
/// `ownership.owner-change-without-transfer`.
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
        defer { lock.unlock() }
        accountID = newAccountID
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
