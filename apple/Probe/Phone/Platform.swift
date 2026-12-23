import UIKit

/// The few things that differ between the phone and the watch.
@MainActor
enum Platform {
    static let deviceName = "phone"
    /// The watch sends its answers to the phone, not the other way round.
    static let sendsAnswers = false
    static let cleanUpText =
        "Removes every run this app listed and every workout it saved, here and on the watch."

    static var isInBackground: Bool { UIApplication.shared.applicationState == .background }

    /// Health data can't be read while this is true. It turns true about 10 seconds after locking.
    static var isLocked: Bool? { !UIApplication.shared.isProtectedDataAvailable }

    static func isPhoneLocked(_ connection: Connection) async -> Bool? { isLocked }
}
