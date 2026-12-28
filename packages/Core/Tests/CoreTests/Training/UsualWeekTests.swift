import Foundation
import Testing

@testable import Core

// The usual week, guessed from an invented past. It is a Wednesday.

private let wednesday = LocalDate("2026-03-18")!

/// - Parameter weeks: What was done in each week of 7 days, the latest one first: the days before this one, from
///   1 to 7, with the kilometers of a run.
private func past(_ weeks: [[Int: Double]], lifts: Set<Int> = [], from: Int = 90) -> History {
    var history = History(from: wednesday.adding(days: -from), through: wednesday, timeZone: "UTC")
    for (week, runs) in weeks.enumerated() {
        func day(_ ago: Int) -> LocalDate { wednesday.adding(days: -ago - 7 * week) }
        history.runs += runs.map { ago, km in
            Run(
                id: "run \(week) \(ago)", day: day(ago),
                start: Date(timeIntervalSince1970: Double(day(ago).days(since: wednesday)) * 86_400),
                minutes: km * 6, km: km)
        }
        if !runs.isEmpty {
            history.lifts += lifts.map {
                Lift(
                    id: "lift \(week) \($0)", day: day($0), minutes: 140, sets: week == 0 ? nil : 12,
                    legs: .unknown)
            }
        }
    }
    return history
}

// Four days ago was a Saturday, three days ago a Sunday.
private let usual: [Int: Double] = [1: 5, 3: 12, 5: 5]

@Test func theUsualWeekComesFromWhatWasDone() throws {
    // One week with only one run, one on holiday, and a long run that was shorter two months ago.
    let weeks = [usual, [5: 5], usual, [:], usual, usual, [1: 5, 3: 8, 5: 5], usual]
    guard case .week(let week) = past(weeks, lifts: [2, 6]).usualWeek() else {
        Issue.record("nothing was said")
        return
    }
    #expect(week.weeks == 7)
    #expect(week.runs == .init(count: 3, weekdays: [2, 5, 7], minutes: 30))
    #expect(week.longRun == .init(count: 1, weekdays: [7], minutes: 72))
    #expect(week.lifts == .init(count: 2, weekdays: [1, 4], minutes: 36))
    #expect(week.rides == nil && week.walks == nil)
    // Once is no habit. Someone who trains on three days has no days off to speak of.
    #expect(week.daysOff == [3, 6])
    // A walk leaves the day off, unless they rate it hard.
    for (effort, off) in [(nil, [3, 6]), (Effort(8), [3])] {
        var walked = past(weeks, lifts: [2, 6])
        walked.walks = weeks.indices.map {
            Walk(id: "walk \($0)", day: wednesday.adding(days: -4 - 7 * $0), minutes: 150, effort: effort)
        }
        guard case .week(let week) = walked.usualWeek() else { continue }
        #expect(week.daysOff == off && week.walks?.weekdays == [6])
    }
    guard case .week(let little) = past(weeks).usualWeek() else { return }
    #expect(little.daysOff.isEmpty)
}

@Test func tooLittleIsNotAWeek() {
    #expect(History(from: nil, through: wednesday, timeZone: "UTC").usualWeek() == .unknown(weeks: 0))
    #expect(past([usual, usual, usual]).usualWeek() == .unknown(weeks: 3))
    // The days before the last four weeks aren't known, which doesn't make them days off.
    #expect(past(Array(repeating: usual, count: 8), from: 27).usualWeek() == .unknown(weeks: 3))
    // Nothing for the last two weeks. What was usual before that isn't now.
    #expect(past([[:], [:]] + Array(repeating: usual, count: 6)).usualWeek() == .unknown(weeks: 6))
    // Now and then a run on some day.
    #expect(past([[1: 5], [:], [4: 5], [:], [2: 5], [:], [:], [:]]).usualWeek() == .unknown(weeks: 3))
}
