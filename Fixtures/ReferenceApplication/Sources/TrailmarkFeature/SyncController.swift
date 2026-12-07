import TrailmarkCore
import TrailmarkData

/// Uploads a finished activity to Trailmark's backend.
///
/// Defect 9 lives here, and it is three mistakes that travel together because
/// they usually do: an upload that can be applied twice, sent in the clear, and
/// a local record that is never put right after the upload is interrupted.
///
///   - `upload` retries a POST without carrying an idempotency key, so a
///     response the client never saw cannot be told apart from a request the
///     server never received. The second attempt may create a second activity.
///   - `endpoint` is `http://`, so the activity — a person's route, with its
///     start time and location — crosses the network in the clear.
///   - `finish` marks the local record as pending and returns. Nothing
///     reconciles it, so an upload interrupted between the write and the
///     acknowledgement leaves a row no later run resolves.
///
/// The corrected version is in
/// `Fixtures/ReferenceApplicationCorrection/overlay/`, and it changes the
/// behaviour rather than the contract: a key per logical upload, TLS, and a
/// reconciliation pass on the next launch.
public struct SyncController {
    private let store: ActivityStore
    private let endpoint: String

    /// Defect 9: cleartext. A route is location history.
    public init(store: ActivityStore, endpoint: String = "http://sync.trailmark.example/v1/activities") {
        self.store = store
        self.endpoint = endpoint
    }

    public struct Attempt {
        public var number: Int
        public var method: String
        /// Defect 9: always nil. A retried POST with no key is a duplicate
        /// waiting for a timeout.
        public var idempotencyKey: String?

        public init(number: Int, method: String = "POST", idempotencyKey: String? = nil) {
            self.number = number
            self.method = method
            self.idempotencyKey = idempotencyKey
        }
    }

    /// Builds the attempt sequence for one activity. A 5xx is retried; nothing
    /// is keyed.
    public func attempts(for activity: Activity, retries: Int) -> [Attempt] {
        (1...(retries + 1)).map { Attempt(number: $0) }
    }

    public func uploadURL(for activity: Activity) -> String {
        "\(endpoint)/\(activity.id)"
    }

    /// Defect 9: the record is left pending and nothing resolves it. There is
    /// no `reconcilePending` on this type at all, which is the defect — not a
    /// call site that forgot to use one.
    public func finish(activity: Activity, acknowledged: Bool) -> String {
        acknowledged ? "committed" : "pending"
    }
}
