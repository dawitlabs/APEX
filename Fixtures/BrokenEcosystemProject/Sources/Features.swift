import CoreLocation
import Foundation
import StoreKit
import UserNotifications

/// A fixture whose declared capabilities and declared models are both wrong, so
/// that the gates have something to fail on.
///
/// Three distinct policy failures are declared here on purpose: a required
/// capability nothing in the repository mentions, a required capability with a
/// framework import and no configuration key, and two prohibited capabilities
/// this file imports anyway. Nothing here is built or run.
enum Features {
    static let names = ["sessions", "summaries"]
}
