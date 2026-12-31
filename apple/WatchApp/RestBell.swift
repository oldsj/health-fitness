import AppLogic
import Foundation
import Store
import UserNotifications
import WatchKit

/// The one reminder at the end of a rest, for those who asked for it.
///
/// `play` works with the wrist down only during a workout session. Without one, because Health was refused or another
/// app has it, a notification of the system takes its place. `RestAlarm` makes sure that it is one of the two.
@MainActor
final class RestBell: NSObject {
    private struct Waiting {
        let rest: LiftSession.Break
        let reminder: RestReminder
        let isMeasuring: Bool
    }

    private static let id = "rest"
    private let center = UNUserNotificationCenter.current()
    private var alarm = RestAlarm()
    private var waiting: Waiting?

    override init() {
        super.init()
        center.delegate = self
    }

    /// Call it whenever the rest, the choice or the recording changes. Without a rest nothing comes any more.
    ///
    /// - Parameter next: What comes after the rest.
    func wait(for rest: LiftSession.Break?, _ reminder: RestReminder, isMeasuring: Bool, next: String) {
        // The rest has just ended, and only the system can say so.
        if rest == nil, let waiting, !waiting.isMeasuring, !isInFront,
            abs(waiting.rest.end.timeIntervalSinceNow) < 2
        {
            return
        }
        cancel()
        guard let rest, reminder != .off else { return }
        waiting = Waiting(rest: rest, reminder: reminder, isMeasuring: isMeasuring)
        guard alarm.needsNotification(rest, isMeasuring: isMeasuring, now: .now) else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body) = ("Rest is over", next)
        content.sound = reminder == .sound ? .default : nil
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(0.1, rest.end.timeIntervalSinceNow), repeats: false)
        // Without permission nothing comes, as the user wants it.
        center.add(UNNotificationRequest(identifier: Self.id, content: content, trigger: trigger))
    }

    /// The lift's own timer says so.
    func restIsOver() { _ = remind(from: .timer) }

    func cancel() {
        waiting = nil
        center.removePendingNotificationRequests(withIdentifiers: [Self.id])
        center.removeDeliveredNotifications(withIdentifiers: [Self.id])
    }

    /// Also when it is chosen, to feel what it is like.
    func play(_ reminder: RestReminder) {
        let device = WKInterfaceDevice.current()
        switch reminder {
        case .off: break
        // The quietest one. Nothing turns off the tone of the others. One alone is easy to miss.
        case .tap:
            Task {
                for number in 0..<3 {
                    if number > 0 { try? await Task.sleep(for: .milliseconds(350)) }
                    device.play(.click)
                }
            }
        case .sound: device.play(.notification)
        }
    }

    /// The system asks once, and only somebody who chose a reminder.
    func askForPermission() async {
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    private var isInFront: Bool { WKApplication.shared().applicationState == .active }

    /// Whether the notification may show.
    private func remind(from source: RestAlarm.Source) -> Bool {
        guard let waiting else { return false }
        let way = alarm.remind(
            of: waiting.rest, from: source, isMeasuring: waiting.isMeasuring, isInFront: isInFront, now: .now)
        if way == .haptic { play(waiting.reminder) }
        return way == .notification
    }
}

extension RestBell: UNUserNotificationCenterDelegate {
    /// While the app runs, it decides itself.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        await remind(from: .notification) ? [.banner, .sound] : []
    }
}
