import ActivityKit
import BackgroundTasks
import Foundation
import HealthKit
import UserNotifications
import WidgetKit

/// A routing destination a notification or a universal link may ask for.
///
/// This fixture exists so that APEX has a repository declaring real native
/// capabilities to detect. Nothing here is built or run: the file is parsed.
enum Destination {
    case sessionSummary(sessionID: String, accountID: String)
    case accountSettings(accountID: String)
}

/// The decision a route makes before it renders anything.
enum RouteDecision {
    case render(Destination)
    case requireAuthentication
    case refuse(reason: String)
}

struct NotificationRouter {
    let signedInAccountID: String?

    func decide(_ destination: Destination) -> RouteDecision {
        guard let signedInAccountID else { return .requireAuthentication }
        switch destination {
        case .sessionSummary(_, let accountID) where accountID != signedInAccountID:
            return .refuse(reason: "the notification belongs to another account")
        case .accountSettings(let accountID) where accountID != signedInAccountID:
            return .refuse(reason: "the link names another account")
        default:
            return .render(destination)
        }
    }
}
