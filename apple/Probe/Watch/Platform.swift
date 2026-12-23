import WatchKit

/// The few things that differ between the phone and the watch.
@MainActor
enum Platform {
    static let deviceName = "watch"
    static let sendsAnswers = true
    static let cleanUpText = "Removes what this app made on the watch. The button on the phone does both."

    static var isInBackground: Bool { WKApplication.shared().applicationState == .background }

    /// Only the phone knows whether it is locked.
    static let isLocked: Bool? = nil

    static func isPhoneLocked(_ connection: Connection) async -> Bool? { await connection.isPhoneLocked() }
}
