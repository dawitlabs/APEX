import Foundation

/// A rendered summary of one activity.
///
/// Correction for DEFECT 1: the unit preference arrives as a value. The domain
/// no longer knows that a cache exists, so a summary can be computed in a test
/// with no storage at all, and `arch.forbidden-import` has nothing to find.
public struct ActivitySummary: Sendable {
    public let activity: Activity
    private let prefersImperial: Bool

    public init(activity: Activity, prefersImperial: Bool) {
        self.activity = activity
        self.prefersImperial = prefersImperial
    }

    public func headline() -> String {
        let distance = prefersImperial
            ? activity.distanceMetres / 1609.344
            : activity.distanceMetres / 1000
        let unit = prefersImperial ? "mi" : "km"
        return String(format: "%.2f %@", distance, unit)
    }
}
