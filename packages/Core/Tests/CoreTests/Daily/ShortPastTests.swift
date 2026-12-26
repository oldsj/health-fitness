import Foundation
import Testing

@testable import Core

private let day = LocalDate("2026-03-18")!

/// Health was read for 90 days, and the first run in it is this many days back, with one every other day.
private func derived(known: Int, saysNothingOlder: Bool, longestKm: Double? = nil) -> Derived {
    var history = History(from: nil, through: day, timeZone: "UTC")
    history.runs = stride(from: known - 1, through: 1, by: -2).map { ago in
        Run(
            id: "run\(ago)", day: day.adding(days: -ago),
            start: Date(timeIntervalSince1970: Double(-ago) * 86_400), minutes: 36, km: 6, kind: nil)
    }
    history.statedLongestKm = longestKm
    history.know(
        from: day.adding(days: -89),
        PastFacts(
            from: day.adding(days: 1 - known), nothingOlder: saysNothingOlder ? [.workouts] : []), on: day)
    return derive(history, config: Config())
}

private func log(known: Int, saysNothingOlder: Bool) -> DayLog {
    derived(known: known, saysNothingOlder: saysNothingOlder).log
}

/// The days before the first run aren't a break until the user says so, and what they ran this month still
/// counts then.
@Test(arguments: [5, 12, 27]) func aShortPastIsNoBreak(known: Int) throws {
    let training = TrainingConfig()
    func daysOff(_ log: DayLog) -> Int { log.runBreak(on: day, config: training)?.daysOff ?? 0 }

    let open = log(known: known, saysNothingOlder: false)
    #expect(open.from == day.adding(days: 1 - known) && open.needsLongestRun(on: day))
    #expect(daysOff(open) == 0)

    let said = log(known: known, saysNothingOlder: true)
    #expect(said.from == day.adding(days: -89) && said.needsLongestRun(on: day))
    #expect((daysOff(said) > 80) == (known == 5))

    for isSaid in [false, true] {
        let answered = derived(known: known, saysNothingOlder: isSaid, longestKm: 10)
        let ran = answered.log
        #expect(!ran.needsLongestRun(on: day) && daysOff(ran) == 0)
        #expect(ran.runCapKm(on: day, config: training) == 11)
        let today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
        let run = DaySnapshot(answered, config: Config()).ownWorkouts(today).run
        #expect(try #require(run).isRunWalk == false)
        // Then the days that nobody recorded aren't days without a run.
        #expect(ran.from == open.from)
    }
    let never = derived(known: known, saysNothingOlder: true, longestKm: 0).log
    #expect(never.from == said.from && !never.needsLongestRun(on: day))
}

@Test func after28DaysTheEmptyDaysBeforeCount() {
    let settled = log(known: 28, saysNothingOlder: false)
    #expect(settled.from == day.adding(days: -89) && !settled.needsLongestRun(on: day))
}

/// Lifts of ours from before the first workout that Health has are still days of training.
@Test func restIsDueAfterLiftsFromBeforeTheKnownDays() {
    var log = DayLog(from: day.adding(days: -2), through: day, config: TrainingConfig())
    for from in [day.adding(days: -2), nil] {
        log.from = from
        log.add(
            lifts: (1...6).map { Lift(id: "\($0)", day: day.adding(days: -$0), minutes: 45, legs: .none) },
            config: TrainingConfig())
        #expect(log.daysInRow(before: day, config: TrainingConfig()) == 6)
    }
}

/// Neither the wait for more of the past nor the answer about the longest run gives a sore spot more room than
/// it has with those days unknown.
@Test(arguments: [5, 12, 27]) func aShortPastLoosensNoLimitOfASoreSpot(known: Int) {
    for seed in 0..<40 {
        let spot = RandomHistory(seed: seed, days: 0...20)
        let first = spot.day.adding(days: 1 - known)
        func limits(_ change: (inout History) -> Void) -> Limits {
            var history = History(from: first, through: spot.day, timeZone: "UTC")
            history.runs = spot.runs.filter { $0.day >= first }
            history.lifts = spot.lifts.filter { $0.day >= first }
            history.rides = spot.rides.filter { $0.day >= first }
            change(&history)
            let log = derive(history, config: Config()).log
            var issue = spot.issue
            issue.before = log.runningBefore(issue.openedOn, config: TrainingConfig())
            return PainRecord(issue: issue, checkIns: spot.checkIns, visits: spot.visits)
                .status(on: spot.day, log: log, config: Config()).limits
        }
        let read = spot.day.adding(days: -89)
        let waiting = limits { $0.know(from: read, PastFacts(from: first), on: spot.day) }
        #expect(waiting.isAtLeastAsStrict(as: limits { _ in }), "seed \(seed)")
        let answered = limits {
            $0.statedLongestKm = 10
            $0.know(from: read, PastFacts(from: first, nothingOlder: [.workouts]), on: spot.day)
        }
        #expect(answered.isAtLeastAsStrict(as: limits { $0.statedLongestKm = 10 }), "seed \(seed)")
    }
}
