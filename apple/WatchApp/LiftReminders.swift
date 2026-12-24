import AppLogic
import Foundation
import Store
import UserNotifications

/// Notifications for a lift that work when the app doesn't: the end of a rest, and a lift that nobody
/// finished.
@MainActor
struct LiftReminders {
    private enum Name: String, CaseIterable {
        case restOver = "lift-rest-over"
        case forgotten = "lift-forgotten"
    }
    /// The app plays a haptic when the rest ends and takes the notification back, so it only comes if the app
    /// couldn't.
    private static let delay = 2.0
    private static let afterLastSet = 5.0 * 60

    private var center: UNUserNotificationCenter { .current() }

    func isUndecided() async -> Bool {
        await center.notificationSettings().authorizationStatus == .notDetermined
    }

    func ask() async { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }

    /// In place of those from before.
    ///
    /// - Parameter isOver: No set is left, only the finish.
    func set(restEnd: Date?, next: String?, lastSet: Date, isOver: Bool) {
        cancel()
        if let restEnd {
            add(.restOver, "Rest is over", next ?? "", at: restEnd + Self.delay)
        }
        if isOver {
            add(
                .forgotten, "All sets done", "Open the app to finish the lift.",
                at: lastSet + Self.afterLastSet)
        } else {
            add(
                .forgotten, "Still lifting?", "An hour without a set. Open the app to finish the lift.",
                at: lastSet + LiftSession.forgottenAfter)
        }
    }

    func cancel() {
        let names = Name.allCases.map(\.rawValue)
        center.removePendingNotificationRequests(withIdentifiers: names)
        center.removeDeliveredNotifications(withIdentifiers: names)
    }

    private func add(_ name: Name, _ title: String, _ text: String, at date: Date) {
        let wait = date.timeIntervalSinceNow
        guard wait > 0 else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (title, text, .default)
        center.add(
            UNNotificationRequest(
                identifier: name.rawValue, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }
}
