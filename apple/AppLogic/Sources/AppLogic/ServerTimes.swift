import Foundation
import Store

/// When the app sends to the server after a save.
public enum ServerTimes {
    /// What comes with a save, or right after it, goes in the same request.
    static let gathering = 10.0
    /// A set is logged every few minutes, and is on the phone and the watch already.
    static let duringALift = 15 * 60.0
    /// Without a connection, or while the server can't answer.
    static let afterAFailure = 5 * 60.0
    /// The app comes to the front, and nothing here is new.
    static let betweenLooks = 5 * 60.0

    /// - Parameter lastTry: Also one that failed. `nil` since the app started.
    public static func next(after lastTry: Date?, isLifting: Bool, hasFailed: Bool, now: Date) -> Date {
        let soon = now.addingTimeInterval(gathering)
        // A time still to come is from before the clock was set back.
        guard let lastTry, lastTry <= now, isLifting || hasFailed else { return soon }
        return max(soon, lastTry.addingTimeInterval(isLifting ? duringALift : afterAFailure))
    }

    /// Whether to ask when the app comes to the front.
    public static func isDue(after lastTry: Date?, hasNew: Bool, now: Date) -> Bool {
        guard let lastTry, lastTry <= now else { return true }
        return hasNew || now.timeIntervalSince(lastTry) >= betweenLooks
    }
}

/// What the user has to know because it has been like this for 2 days.
public enum ServerWarning: Hashable, Sendable {
    case notAllSent
    case noBackup
}

extension ServerLink {
    static let daysUntilWarning = 2.0

    public func warnings(now: Date) -> [ServerWarning] {
        // The server's clock can be a little ahead. A date far ahead is from a wrong clock, and says nothing.
        func isLate(_ last: Date?) -> Bool {
            let dates = [last, beganAt].compactMap(\.self).filter { $0 <= now.addingTimeInterval(3_600) }
            return dates.max().map { now.timeIntervalSince($0) > Self.daysUntilWarning * 86_400 } ?? false
        }
        guard isOn else { return [] }
        return (isLate(sentAllAt) && !isSendingInParts(at: now) ? [.notAllSent] : [])
            + (isLate(backupAt) ? [.noBackup] : [])
    }

    /// Only readings are left, and some went today or yesterday. Years of them take some days, and nothing is wrong.
    public func isSendingInParts(at now: Date) -> Bool {
        guard newReadings > 0, waiting == newReadings, let readingsDay else { return false }
        return now.timeIntervalSince(Moment("\(readingsDay.text)T00:00:00.000Z")!.date) < 2 * 86_400
    }
}
