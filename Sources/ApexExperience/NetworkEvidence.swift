import ApexCore
import Foundation

// The HTTP and transport vocabulary a producer records beside an interaction
// event.
//
// APEX opens no socket, resolves no name, completes no TLS handshake and sends
// no request. Every value here was written into a trace by the application's
// own instrumentation, so each one is that application's account of what it
// did: a `transportSecurity` of `tls` is the producer saying it believes the
// connection was encrypted, and APEX did not observe the handshake
// (Documentation/network/limitations.md).
//
// There is no URL field anywhere, because a URL carries a query string and a
// query string carries session tokens, account identifiers and search terms.
// The producer supplies a path template and a digest of the cache key
// instead, for the same reason owner identifiers are printed as tokens.

/// Whether a method may be retried without the server seeing the effect twice.
///
/// The three values are the distinction that matters for retry safety, and
/// they are deliberately a property of the method rather than a judgement
/// APEX makes about a route: `POST /payments` and `POST /search` are the same
/// method and a different risk, which is why the contract decides and this
/// enum only reports what the specification says.
public enum MethodSafety: String, Codable, Sendable, CaseIterable {
    /// No intended effect on server state. A repeat is free.
    case safe
    /// May have an effect, and repeating it is specified to produce the same
    /// state as performing it once.
    case idempotent
    /// Repeating it may apply the effect again. Retrying one of these without
    /// an idempotency key is how a payment is taken twice.
    case unsafe
}

/// An HTTP method, with the safety the specification gives it.
///
/// Only the methods a mobile or desktop client actually sends. `CONNECT` and
/// `TRACE` are absent because a client that records sending one has a problem
/// this vocabulary would not help with.
public enum HTTPMethod: String, Codable, Sendable, CaseIterable {
    case get = "GET"
    case head = "HEAD"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
    case options = "OPTIONS"

    /// RFC 9110 §9.2.1 and §9.2.2. `POST` and `PATCH` are the two a client
    /// sends often and may not repeat blindly.
    public var safety: MethodSafety {
        switch self {
        case .get, .head, .options: return .safe
        case .put, .delete: return .idempotent
        case .post, .patch: return .unsafe
        }
    }

    /// True where repeating the request may apply its effect more than once.
    public var requiresIdempotencyKeyToRetrySafely: Bool { safety == .unsafe }
}

/// The class of a response status, as a value rather than as arithmetic on an
/// integer.
///
/// A rule reading `status / 100` cannot express "the producer recorded no
/// status", which is the state that matters: a request that failed before a
/// response has no status at all, and treating that as `0` would put it in a
/// class of its own by accident.
public enum HTTPStatusClass: String, Codable, Sendable, CaseIterable {
    case informational
    case successful
    case redirection
    case clientError = "client_error"
    case serverError = "server_error"
    /// A status outside 100–599. Recorded rather than coerced.
    case unrecognised

    public init(status: Int) {
        switch status {
        case 100..<200: self = .informational
        case 200..<300: self = .successful
        case 300..<400: self = .redirection
        case 400..<500: self = .clientError
        case 500..<600: self = .serverError
        default: self = .unrecognised
        }
    }

    /// Whether repeating the request could plausibly answer differently
    /// without anything else changing.
    ///
    /// Advisory, and it never decides an invariant, for the same reason
    /// `FailureCategory.changesWithoutIntervention` does not: a `409` is
    /// retryable on a collaborative document and not on a payment, and a `429`
    /// is retryable only after the interval the server named. The contract's
    /// `retryableStatuses` decides.
    public var mayAnswerDifferentlyUnretried: Bool {
        switch self {
        case .serverError: return true
        case .informational, .successful, .redirection, .clientError, .unrecognised: return false
        }
    }
}

/// What the producer says protected the connection.
///
/// `unknown` is a real answer and the default when a producer does not record
/// it: a trace that omits the field establishes nothing about the transport,
/// and reading that silence as `tls` is the mistake this enum exists to make
/// impossible.
public enum TransportSecurity: String, Codable, Sendable, CaseIterable {
    /// The producer recorded a plaintext connection.
    case cleartext
    /// The producer recorded a TLS connection. Not a verified certificate
    /// chain, not a pinned key, and not a protocol version APEX observed.
    case tls
    /// The producer did not record it.
    case unknown

    public var isCleartext: Bool { self == .cleartext }
}

/// Why a cache lookup answered the way it did.
///
/// Separate from the event kind so that one `cache.hit` can say whether the
/// entry was fresh or was served stale on purpose, which is the difference
/// between a working cache and a stale read.
public enum CacheDisposition: String, Codable, Sendable, CaseIterable {
    /// Served from cache inside its freshness lifetime.
    case fresh
    /// Served from cache past its freshness lifetime.
    case stale
    /// Revalidated with the origin, which answered that the entry was still
    /// good. A conditional request the origin answered 304.
    case revalidated
    /// Nothing in cache for the key.
    case absent
    /// The producer did not record it.
    case unknown
}

/// How a queued operation left a bounded queue.
public enum QueueDropReason: String, Codable, Sendable, CaseIterable {
    /// The queue was at capacity and this entry was refused or evicted.
    case capacity
    /// The entry outlived the time the owner allows it to wait.
    case expiry
    /// A later entry replaced it, which is the right behaviour for a
    /// last-write-wins sync and the wrong one for an append-only log.
    case superseded
    /// The owner's conflict resolution discarded it.
    case conflict
    /// The producer did not record it. A drop with no reason is work that
    /// disappeared, which is why the invariant reports it.
    case unknown
}

/// The network fields of one event.
///
/// A nested value rather than fifteen more properties on ``EventAttributes``:
/// the attributes type is already the widest in the format, its memberwise
/// initializer is already long, and a reader asking "what did this request
/// do?" wants one object rather than a search through a flat list. Every
/// field is optional because a producer records what it has, and an absent
/// field is reported as absent rather than defaulted.
public struct NetworkAttributes: Codable, Sendable, Equatable {
    /// The method the producer recorded sending.
    public var method: HTTPMethod?
    /// The status the producer recorded receiving. Absent where the attempt
    /// never reached a response, which is not status `0`.
    public var status: Int?
    /// A path template, never a URL: `/v1/activities/{id}`. Supplied by the
    /// producer so that a query string — and whatever it carries — never
    /// enters a trace.
    public var endpoint: String?
    /// `https`, `http`, `wss`, `ws`. The scheme alone, with no host, because
    /// a host is an identifier of the deployment and often of the customer.
    public var scheme: String?
    public var transportSecurity: TransportSecurity?
    /// What the producer says negotiated the connection, such as `TLS1.3`. A
    /// claim; APEX observed no handshake and does not parse this.
    public var tlsProtocolDescription: String?
    /// The identifier that ties this event to the same work elsewhere — a
    /// trace id, a request id, the value of a correlation header.
    public var correlationID: String?
    public var requestBytes: Int?
    public var responseBytes: Int?
    /// A digest of the cache key, never the key. A cache key routinely
    /// contains an account id and a query, and a report naming one would leak
    /// both.
    public var cacheKeyDigest: String?
    public var cacheDisposition: CacheDisposition?
    /// True where the attempt carried `If-None-Match` or
    /// `If-Modified-Since`. The thing that makes a revalidation cheap.
    public var conditionalRequest: Bool?
    /// True where the response carried an entity tag. Presence only: APEX
    /// never sees the tag, because an `ETag` can encode a record version a
    /// reader should not have.
    public var entityTagPresent: Bool?
    /// How long the producer considered the entry fresh for.
    public var freshnessLifetimeNanoseconds: Int64?
    /// How old the entry was when it was used.
    public var ageNanoseconds: Int64?
    /// True where this attempt was satisfied by an in-flight request for the
    /// same key rather than by a new one.
    public var coalesced: Bool?
    /// The scheme a redirect started from, and the one it went to.
    public var redirectFromScheme: String?
    public var redirectToScheme: String?
    /// True where the redirect crossed to a different origin. The producer
    /// decides; APEX holds no host and cannot compare two it never saw.
    public var redirectCrossOrigin: Bool?
    /// True where the client carried its credential to the redirect target.
    /// Across an origin that is a credential handed to somebody else.
    public var credentialForwarded: Bool?
    /// How many redirects this attempt had followed when the event was
    /// recorded.
    public var redirectDepth: Int?
    /// A stream's position, for resumption and ordering. Monotonic within one
    /// stream if the producer's delivery is.
    public var streamOffset: Int64?
    public var queueDepth: Int?
    public var queueCapacity: Int?
    public var queueDropReason: QueueDropReason?
    /// The producer's own bandwidth estimate. An imported figure, not a
    /// measurement APEX took, and never comparable with a host-process one.
    public var bandwidthEstimateBitsPerSecond: Int64?
    /// The quality level an adaptive selector chose, as the producer names it.
    /// A label, deliberately not a number: APEX ships no ladder and ranks no
    /// two levels.
    public var qualityLevel: String?

    public init(
        method: HTTPMethod? = nil,
        status: Int? = nil,
        endpoint: String? = nil,
        scheme: String? = nil,
        transportSecurity: TransportSecurity? = nil,
        tlsProtocolDescription: String? = nil,
        correlationID: String? = nil,
        requestBytes: Int? = nil,
        responseBytes: Int? = nil,
        cacheKeyDigest: String? = nil,
        cacheDisposition: CacheDisposition? = nil,
        conditionalRequest: Bool? = nil,
        entityTagPresent: Bool? = nil,
        freshnessLifetimeNanoseconds: Int64? = nil,
        ageNanoseconds: Int64? = nil,
        coalesced: Bool? = nil,
        redirectFromScheme: String? = nil,
        redirectToScheme: String? = nil,
        redirectCrossOrigin: Bool? = nil,
        credentialForwarded: Bool? = nil,
        redirectDepth: Int? = nil,
        streamOffset: Int64? = nil,
        queueDepth: Int? = nil,
        queueCapacity: Int? = nil,
        queueDropReason: QueueDropReason? = nil,
        bandwidthEstimateBitsPerSecond: Int64? = nil,
        qualityLevel: String? = nil
    ) {
        self.method = method
        self.status = status
        self.endpoint = endpoint
        self.scheme = scheme
        self.transportSecurity = transportSecurity
        self.tlsProtocolDescription = tlsProtocolDescription
        self.correlationID = correlationID
        self.requestBytes = requestBytes
        self.responseBytes = responseBytes
        self.cacheKeyDigest = cacheKeyDigest
        self.cacheDisposition = cacheDisposition
        self.conditionalRequest = conditionalRequest
        self.entityTagPresent = entityTagPresent
        self.freshnessLifetimeNanoseconds = freshnessLifetimeNanoseconds
        self.ageNanoseconds = ageNanoseconds
        self.coalesced = coalesced
        self.redirectFromScheme = redirectFromScheme
        self.redirectToScheme = redirectToScheme
        self.redirectCrossOrigin = redirectCrossOrigin
        self.credentialForwarded = credentialForwarded
        self.redirectDepth = redirectDepth
        self.streamOffset = streamOffset
        self.queueDepth = queueDepth
        self.queueCapacity = queueCapacity
        self.queueDropReason = queueDropReason
        self.bandwidthEstimateBitsPerSecond = bandwidthEstimateBitsPerSecond
        self.qualityLevel = qualityLevel
    }

    /// The class of the recorded status, or nil where no status was recorded.
    ///
    /// Nil rather than a class for "none", so a caller cannot accidentally
    /// group a failed attempt with a real response.
    public var statusClass: HTTPStatusClass? {
        guard let status else { return nil }
        return HTTPStatusClass(status: status)
    }

    /// True where the producer recorded a cleartext transport, or recorded a
    /// scheme that cannot be encrypted.
    ///
    /// The scheme is consulted because a producer that records
    /// `scheme: "http"` and omits `transportSecurity` has still told us the
    /// connection was plaintext. Neither field present is `false`: absence is
    /// not evidence, and the invariant reports it as undecided instead.
    public var recordsCleartext: Bool {
        if let transportSecurity, transportSecurity.isCleartext { return true }
        guard let scheme else { return false }
        return scheme == "http" || scheme == "ws"
    }

    /// True where the producer recorded enough to decide the transport either
    /// way.
    public var recordsTransport: Bool {
        if transportSecurity != nil { return true }
        guard let scheme else { return false }
        return ["http", "https", "ws", "wss"].contains(scheme)
    }
}
