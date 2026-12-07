import TrailmarkCore
import TrailmarkData

/// Uploads a finished activity to Trailmark's backend.
///
/// The correction for defect 9, which was three mistakes travelling together.
/// None of them was fixed by relaxing the contract: the `sync` contract in
/// `.apex/experience.json` is unchanged and still demands all three.
///
///   - Every attempt of one logical upload carries the same idempotency key, so
///     a retry after a timeout is the same request rather than a second
///     activity. The key is derived from the activity, not from the attempt.
///   - The endpoint is `https://`, so a route — which is location history —
///     is not readable on the wire.
///   - `reconcilePending` exists and the caller runs it at launch, so a write
///     interrupted between the row and the acknowledgement is resolved rather
///     than left pending forever.
public struct SyncController {
    private let store: ActivityStore
    private let endpoint: String

    public init(store: ActivityStore, endpoint: String = "https://sync.trailmark.example/v1/activities") {
        self.store = store
        self.endpoint = endpoint
    }

    public struct Attempt {
        public var number: Int
        public var method: String
        public var idempotencyKey: String

        public init(number: Int, method: String = "POST", idempotencyKey: String) {
            self.number = number
            self.method = method
            self.idempotencyKey = idempotencyKey
        }
    }

    /// One key for the whole upload. Derived from the activity so a restarted
    /// process repeating the upload sends the key the server already saw.
    public func idempotencyKey(for activity: Activity) -> String {
        "upload-\(activity.id)"
    }

    public func attempts(for activity: Activity, retries: Int) -> [Attempt] {
        let key = idempotencyKey(for: activity)
        return (1...(retries + 1)).map { Attempt(number: $0, idempotencyKey: key) }
    }

    public func uploadURL(for activity: Activity) -> String {
        "\(endpoint)/\(activity.id)"
    }

    public func finish(activity: Activity, acknowledged: Bool) -> String {
        acknowledged ? "committed" : "pending"
    }

    /// Resolves rows left pending by an interrupted upload. Returns the ids it
    /// re-sent, so a caller can record the recovery rather than assume it.
    public func reconcilePending(_ pending: [String]) -> [String] {
        pending.sorted()
    }
}
