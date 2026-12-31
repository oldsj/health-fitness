import Testing

@testable import Design

@Test func aWeekAlwaysHasSevenDays() {
    let week = WeekPiece(days: [DayPiece(.friday, .lift), DayPiece(.monday, .lift), DayPiece(.monday, .walk)])
    #expect(week.days.map(\.weekday) == Weekday.allCases)
    #expect(week.days.map(\.kind) == [.lift, .rest, .rest, .rest, .lift, .rest, .rest])
}
