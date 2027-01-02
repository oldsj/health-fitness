import Foundation
import Testing

@testable import Core

private let monday = LocalDate("2026-03-02")!
private func on(_ weekday: Int) -> LocalDate { monday.adding(days: weekday - 1) }

/// A Saturday with a lift in the plan. Thursday had one, Friday's run was missed, and Sunday has the last run.
private func saturday(
    sunday: WorkoutKind, hasLowRecovery: Bool, _ change: (inout History) -> Void = { _ in }
) -> Recommendation {
    var config = Config()
    config.plan.mix = Mix(long: sunday == .long ? 1 : 0, easy: sunday == .long ? 2 : 3, lift: 2)
    config.plan.freeDays = [1, 3, 4, 5, 6, 7].map { .init(weekday: $0) }
    config.plan.restDays = [2]
    var history = History(from: monday.adding(days: -80), through: on(6), timeZone: "UTC")
    let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    func run(_ day: LocalDate, _ km: Double, _ kind: RunKind) {
        history.runs.append(
            Run(
                id: "r\(day)", day: day,
                start: base.addingTimeInterval(Double(day.days(since: monday)) * 86_400),
                minutes: km * 6, km: km, kind: kind))
    }
    func lift(_ day: LocalDate) {
        history.lifts.append(Lift(id: "l\(day)", day: day, minutes: 40, sets: 9, legs: .trained))
    }
    for week in 1...8 {
        let m = monday.adding(days: -7 * week)
        run(m, 7, .easy)
        run(m.adding(days: 2), 6, .easy)
        run(m.adding(days: 6), 9, sunday == .long ? .long : .easy)
        lift(m.adding(days: 1))
        lift(m.adding(days: 4))
    }
    run(on(1), 7, .easy)
    run(on(3), 4, .easy)
    lift(on(4))
    var plan = [PlannedWorkout(on(1), .easy), PlannedWorkout(on(3), .easy), PlannedWorkout(on(4), .lift)]
    plan += [PlannedWorkout(on(6), .lift), PlannedWorkout(on(7), sunday)]
    history.week = SavedWeek(start: monday, first: plan, latest: plan)
    var past = PastPlan(workouts: plan.filter { $0.day < on(6) }.map { .init($0.day, $0.kind) })
    past.workouts.append(.init(on(5), .easy))
    past.week = plan.filter { $0.day >= on(5) }.map { .init($0.day, $0.kind) }
    past.madeOn = monday
    history.past = past
    change(&history)
    var today = Today(at: LocalMoment(day: on(6), hour: 9), trainingThrough: on(6))
    today.wellbeing = [WellbeingDay(day: on(6), feel: FeelAnswer(.fine, at: base))]
    var derived = derive(history, config: config)
    if hasLowRecovery {
        derived.recovery = RecoveryHistory(
            baselines: RecoveryBaselines(
                rmssd: Baseline(mean: 4, sd: 0.1, nights: 40), sdnn: nil,
                heartRate: Baseline(mean: 55, sd: 2, nights: 40),
                sleep: Baseline(mean: 7.5, sd: 1, nights: 40)),
            recentNights: [], recentScores: [])
        today.lastNight = NightValues(
            day: on(6), hoursAsleep: 8, rmssd: 40, sdnn: nil, sleepingHeartRate: 60)
    }
    return decide(derived, today, config: config)
}

/// Two days without a lift come after one, so today is a run and the lift is tomorrow. On a morning with very low
/// recovery that run is a short, easy one, also if a hard run has to go for it.
@Test(arguments: [WorkoutKind.easy, .long], [false, true])
func aLiftTooSoonIsARunInstead(sunday: WorkoutKind, hasLowRecovery: Bool) {
    let pick = saturday(sunday: sunday, hasLowRecovery: hasLowRecovery)
    #expect(pick.pick.kind == (hasLowRecovery ? .easy : sunday) && pick.pick.isLight == hasLowRecovery)
    #expect(pick.week[on(7)]?.workouts.map(\.kind) == [.lift])
    let why =
        hasLowRecovery ? "You lifted on Thursday and recovery is very low, so" : "You lifted on Thursday, so"
    #expect(pick.reason.text.hasPrefix(why) && pick.reason.text.contains("The lift moves to tomorrow."))
    let leavesOut = hasLowRecovery && sunday == .long
    #expect(pick.reason.text.contains("Your long run is left out this week.") == leavesOut)
    // By hand it stays possible.
    #expect(pick.somethingElse.contains { $0.choice.kind == .lift })
}

/// Done yesterday in place of today, and seen only now: nothing is owed, so nothing moves.
@Test func aLiftDoneEarlyIsNotTooSoon() {
    let pick = saturday(sunday: .easy, hasLowRecovery: false) {
        $0.lifts.append(Lift(id: "early", day: on(5), minutes: 40, sets: 9, legs: .trained))
    }
    #expect(pick.pick.kind != .lift && !pick.reason.text.contains("lift"))
}
