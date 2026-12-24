import SwiftUI
import Testing

@testable import Design

/// Every point of the week lies in exactly one piece: no gap and no overlap at a tab, and nothing
/// sticks out of the straight outside.
@Test func piecesFitTogether() {
    func placed(_ cut: (Weekday) -> Path) -> [Path] {
        Weekday.allCases.map { day in
            let at = Honeycomb.middle(day)
            return cut(day).offsetBy(dx: at.x, dy: at.y)
        }
    }
    let pieces = placed { Honeycomb.outline($0) }
    let cells = placed { _ in Honeycomb.outline(nil) }
    var wrong: [CGPoint] = []
    for x in stride(from: -160.13, through: 160, by: 1.37) {
        for y in stride(from: -140.17, through: 140, by: 1.37) {
            let point = CGPoint(x: x, y: y)
            let isInside = cells.contains { $0.contains(point) }
            if pieces.count(where: { $0.contains(point) }) != (isInside ? 1 : 0) { wrong.append(point) }
        }
    }
    #expect(wrong.isEmpty)
}

@Test func aWeekAlwaysHasSevenDays() {
    let week = WeekPiece(days: [DayPiece(.friday, .lift), DayPiece(.monday, .lift), DayPiece(.monday, .walk)])
    #expect(week.days.map(\.weekday) == Weekday.allCases)
    #expect(week.days.map(\.kind) == [.lift, .rest, .rest, .rest, .lift, .rest, .rest])
}
