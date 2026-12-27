import Foundation
import Testing

@testable import Core

private let monday = LocalDate("2026-03-16")!

private func run(_ kind: RunKind, _ km: Double, on day: LocalDate) -> Run {
    Run(
        id: "\(day)", day: day, start: Date(timeIntervalSince1970: Double(day.days(since: monday)) * 86_400),
        minutes: km * 6, km: km, kind: kind)
}

/// Monday's pick for someone who wants a long run, two hard ones and some easy ones, and ran the same in each of
/// the last 12 weeks, from Monday on.
private func pick(
    after usual: [(weekday: Int, kind: RunKind, km: Double)], and other: Run? = nil, easy: Int = 1,
    step: Double = 0.1
) -> (week: [Workout], log: DayLog, config: Config) {
    var config = Config()
    config.plan.mix = Mix(long: 1, quality: 2, easy: easy)
    config.plan.weekStep = step
    var history = History(from: monday.adding(days: -89), through: monday, timeZone: "UTC")
    for week in 1...12 {
        for one in usual {
            history.runs.append(run(one.kind, one.km, on: monday.adding(days: one.weekday - 7 * week)))
        }
    }
    if let other {
        history.runs.removeAll { $0.day == other.day }
        history.runs.append(other)
    }
    var today = Today(at: LocalMoment(day: monday, hour: 7), trainingThrough: monday)
    today.wellbeing = [WellbeingDay(day: monday, feel: FeelAnswer(.fine, at: .distantPast))]
    let derived = derive(history, config: config)
    return (decide(derived, today, config: config).week.days.map(\.main), derived.log, config)
}

/// The second one gives way until the week is within its step, and no other day changes.
@Test(arguments: [15.0, 16, 18, 20, 22, 25, 30])
func theSecondHardRunKeepsTheWeekWithinItsStep(usual: Double) {
    let runs = [
        (0, RunKind.quality, usual * 0.2), (2, .quality, usual * 0.2), (4, .easy, usual * 0.2),
        (6, .long, usual * 0.4),
    ]
    let free = pick(after: runs, step: 1).week
    let held = pick(after: runs).week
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

/// The longest run of the last 30 days is over by the weekend, so how far the long run may go follows from the
/// hard ones. When the second one gives way, the long run gets shorter too.
@Test(arguments: [(4.4, 5.5), (4.8, 6)])
func noLaterRunGoesPastItsLimit(usual: Double, longest: Double) {
    let runs = [(0, RunKind.quality, usual), (1, .quality, usual), (2, .easy, usual), (3, .easy, usual)]
    var (week, log, config) = pick(
        after: runs, and: run(.easy, longest, on: monday.adding(days: -26)), easy: 2)
    for (offset, workout) in week.enumerated() {
        guard let kind = workout.kind.runKind, let km = workout.run?.km else { continue }
        let day = monday.adding(days: offset)
        log.plan(from: monday, through: day)
        #expect(km <= log.runCapKm(on: day, config: config.training) + 1e-6, "\(day)")
        log.add(runs: [run(kind, km, on: day)], config: config.training)
    }
    #expect(week.contains { $0.kind == .long && $0.run?.km ?? 0 < longest })
}
