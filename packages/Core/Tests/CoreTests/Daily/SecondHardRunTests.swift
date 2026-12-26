import Foundation
import Testing

@testable import Core

private let monday = LocalDate("2026-03-16")!

/// The week of someone who ran this far in each of the last 12 weeks, with a long run, two hard ones and an
/// easy one.
private func week(usualKm: Double, step: Double = 0.1) -> [Workout] {
    var config = Config()
    config.plan.mix = Mix(long: 1, quality: 2, easy: 1)
    config.plan.weekStep = step
    var history = History(from: monday.adding(days: -89), through: monday, timeZone: "UTC")
    for week in 1...12 {
        for (weekday, share, kind) in [
            (0, 0.2, RunKind.quality), (2, 0.2, .quality), (4, 0.2, .easy), (6, 0.4, .long),
        ] {
            let day = monday.adding(days: weekday - 7 * week)
            history.runs.append(
                Run(
                    id: "\(day)", day: day,
                    start: Date(timeIntervalSince1970: Double(day.days(since: monday)) * 86_400),
                    minutes: usualKm * share * 6, km: usualKm * share, kind: kind))
        }
    }
    var today = Today(at: LocalMoment(day: monday, hour: 7), trainingThrough: monday)
    today.wellbeing = [WellbeingDay(day: monday, feel: FeelAnswer(.fine, at: .distantPast))]
    return decide(derive(history, config: config), today, config: config).week.days.map(\.main)
}

/// The second one gives way until the week is within its step, and no other day changes.
@Test(arguments: [15.0, 16, 18, 20, 22, 25, 30])
func theSecondHardRunKeepsTheWeekWithinItsStep(usual: Double) {
    let free = week(usualKm: usual, step: 1)
    let held = week(usualKm: usual)
    let km = held.reduce(0) { $0 + ($1.run?.km ?? 0) }
    #expect(km <= usual + max(usual * 0.1, 1.5) + 1e-6)

    let hard = free.indices.filter { free[$0].kind == .quality }
    #expect(hard.count == 2)
    for index in free.indices where index != hard.last { #expect(held[index] == free[index]) }
    #expect(!held[hard.last!].isMore(than: .init(monday, free[hard.last!])))
    // The example in the docs: 22.3 km would be 0.3 too many.
    if usual == 20 { #expect(free[hard.last!].run?.km == 6.4 && held[hard.last!].run?.km == 5.4) }
    if usual == 15 { #expect(held[hard.last!].kind == .easy) }
}
