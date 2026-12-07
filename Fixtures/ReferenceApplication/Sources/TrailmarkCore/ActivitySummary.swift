import Foundation
import TrailmarkData

/// A rendered summary of one activity.
///
/// DEFECT 1, deliberate: the domain reaches into the storage layer to read the
/// account's unit preference, so a pure-domain calculation now needs a cache to
/// exist. `arch.forbidden-import` is the rule that finds this.
public struct ActivitySummary: Sendable {
    public let activity: Activity
    private let units: UnitPreferenceCache

    public init(activity: Activity, units: UnitPreferenceCache = UnitPreferenceCache.shared) {
        self.activity = activity
        self.units = units
    }

    public func headline() -> String {
        let imperial = units.prefersImperial(for: activity.accountID)
        let distance = imperial ? activity.distanceMetres / 1609.344 : activity.distanceMetres / 1000
        let unit = imperial ? "mi" : "km"
        return String(format: "%.2f %@", distance, unit)
    }
}
