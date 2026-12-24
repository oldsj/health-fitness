/// A calendar date with no time and no time zone, such as `2026-03-01`.
///
/// `Core` never asks what day it is. Callers turn a moment and a time zone into
/// a `LocalDate` and pass it in. Day math here counts calendar days, so it is not
/// affected by days that are 23 or 25 hours long.
public struct LocalDate: Hashable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Returns `nil` if there is no such date, or the year is outside 1 to 9999.
    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month),
            day >= 1, day <= Self.daysIn(month: month, year: year)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Reads exactly `yyyy-mm-dd`.
    public init?(_ text: String) {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-")
        else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for byte in bytes[range] {
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
                value = value * 10 + Int(byte - UInt8(ascii: "0"))
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// Whole calendar days from `other` to this date. Negative if this date is earlier.
    public func days(since other: LocalDate) -> Int {
        dayNumber - other.dayNumber
    }

    /// The date this many calendar days later, or earlier if negative.
    ///
    /// Stops at the first and last date there is, years 1 and 9999.
    public func adding(days: Int) -> LocalDate {
        LocalDate(dayNumber: dayNumber + days)
            ?? (days < 0
                ? LocalDate(year: 1, month: 1, day: 1)! : LocalDate(year: 9999, month: 12, day: 31)!)
    }

    /// 1 is Monday, 7 is Sunday.
    public var weekday: Int { (dayNumber + 2) % 7 + 1 }

    /// The Monday of this date's week.
    public var weekStart: LocalDate { adding(days: 1 - weekday) }

    /// The inverse of `dayNumber`. Returns `nil` outside the years 1 to 9999.
    init?(dayNumber: Int) {
        // 146_097 is the days in 400 years. Round down, so days before the start work too.
        let era = (dayNumber >= 0 ? dayNumber : dayNumber - 146_096) / 146_097
        let dayOfEra = dayNumber - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let marchMonth = (5 * dayOfYear + 2) / 153
        let month = marchMonth < 10 ? marchMonth + 3 : marchMonth - 9
        self.init(
            year: era * 400 + yearOfEra + (month <= 2 ? 1 : 0), month: month,
            day: dayOfYear - (153 * marchMonth + 2) / 5 + 1)
    }

    /// Days since 0000-03-01. Counting years from March puts the leap day last.
    private var dayNumber: Int {
        let y = month > 2 ? year : year - 1
        let m = month > 2 ? month - 3 : month + 9
        return y * 365 + y / 4 - y / 100 + y / 400 + (m * 153 + 2) / 5 + day - 1
    }

    private static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }
}

extension LocalDate: Comparable {
    public static func < (a: LocalDate, b: LocalDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}
