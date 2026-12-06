import Foundation

/// Why a bounded read of an artifact did not produce bytes.
///
/// A type rather than a `String` because `Result`'s failure has to be an
/// `Error`, and `ExpressibleByStringInterpolation` so that every call site
/// stays a sentence: `.failure("entry is compressed (method \(method))")`.
public struct ArtifactReadFailure: Error, Sendable, Equatable,
                                   ExpressibleByStringLiteral, ExpressibleByStringInterpolation,
                                   CustomStringConvertible {
    public let reason: String

    public init(_ reason: String) { self.reason = reason }
    public init(stringLiteral value: String) { reason = value }
    public var description: String { reason }
}
