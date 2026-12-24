import Foundation

/// A moment as a local date and hour, for a time zone the caller passes in.
///
/// Only the zone's offset comes from Foundation. The date is worked out here, so no
/// calendar or locale is involved and Linux gives the same answer.
public struct LocalMoment: Hashable, Codable, Sendable {
    public let day: LocalDate
    /// 0 to 23.
    public let hour: Int

    public init(day: LocalDate, hour: Int) {
        self.day = day
        self.hour = hour
    }

    /// Returns `nil` outside the years 1 to 9999.
    public init?(_ moment: Date, in timeZone: TimeZone) {
        let seconds = moment.timeIntervalSince1970.rounded(.down)
        guard abs(seconds) < 1e12 else { return nil }
        let local = Int(seconds) + timeZone.secondsFromGMT(for: moment)
        let (days, secondOfDay) = Self.divide(local, by: 86_400)

        // 719_468 is 1970-01-01 in days since 0000-03-01.
        guard let day = LocalDate(dayNumber: days + 719_468) else { return nil }
        self.init(day: day, hour: secondOfDay / 3_600)
    }

    /// Division that rounds down, so moments before 1970 work too.
    private static func divide(_ value: Int, by divisor: Int) -> (quotient: Int, remainder: Int) {
        let (quotient, remainder) = value.quotientAndRemainder(dividingBy: divisor)
        return remainder < 0 ? (quotient - 1, remainder + divisor) : (quotient, remainder)
    }
}
