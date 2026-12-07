import Foundation

/// One recorded activity, as the domain understands it.
public struct Activity: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case run
        case ride
        case walk
    }

    public let id: String
    public let accountID: String
    public let kind: Kind
    public let elapsedSeconds: Double
    public let distanceMetres: Double

    public init(
        id: String,
        accountID: String,
        kind: Kind,
        elapsedSeconds: Double,
        distanceMetres: Double
    ) {
        self.id = id
        self.accountID = accountID
        self.kind = kind
        self.elapsedSeconds = elapsedSeconds
        self.distanceMetres = distanceMetres
    }

    /// Metres per second, or nil where the elapsed time cannot support a rate.
    public var averageSpeed: Double? {
        guard elapsedSeconds > 0 else { return nil }
        return distanceMetres / elapsedSeconds
    }
}
