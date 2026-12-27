import Testing

@testable import Core

/// A Sunday with one workout of the week still open. Monday is a day off, so nothing comes tomorrow either.
private struct LastDay {
    typealias Done = (weekday: Int, kind: WorkoutKind)

    var config = Config()
    var history: History
    var now: Today
    let sunday = today.weekStart.adding(days: 6)

    /// - Parameter done: What this week had. The 8 weeks before it had a full Running week with two easy runs.
    init(_ mix: Mix, _ done: [Done]) {
        (config.plan.mix, config.plan.maxTrainDays) = (mix, 6)
        config.plan.freeDays = (2...7).map { PlanConfig.FreeDay(weekday: $0) }
        history = History(from: sunday.adding(days: -80), through: sunday, timeZone: "UTC")
        now = Today(at: LocalMoment(day: sunday, hour: 7), trainingThrough: sunday)
        now.wellbeing = [WellbeingDay(day: sunday, feel: FeelAnswer(.fine, at: at("2026-02-20 07:00")))]
        let usual: [Done] = [(2, .lift), (3, .easy), (4, .quality), (5, .lift), (6, .easy), (7, .long)]
        for (week, workouts) in ([done] + Array(repeating: usual, count: 8)).enumerated() {
            for workout in workouts {
                let ago = today.weekday - workout.weekday + 7 * week
                if let kind = workout.kind.runKind {
                    history.runs.append(run(ago, kind == .long ? 12 : 6, kind))
                } else {
                    history.lifts.append(lift(ago, .unknown))
                }
            }
        }
    }

    func reason() -> String {
        let pick = decide(derive(history, config: config), now, config: config)
        #expect(pick.pick.kind == .rest)
        return "\(pick.reason.rule.name): \(pick.reason.text)"
    }
}

/// "Nothing is left" would be wrong while something is. The reason is what held it back.
@Test func restNamesWhatHeldTheLastWorkoutBack() {
    let mix = Mix(long: 1, quality: 1, easy: 2, lift: 2)
    let legs = LastDay(mix, [(2, .lift), (3, .easy), (4, .quality), (5, .easy), (6, .lift)])
    #expect(legs.reason() == "R9: You lifted yesterday, so rest today.")
    let hard = LastDay(mix, [(2, .lift), (3, .easy), (4, .lift), (5, .easy), (6, .quality)])
    #expect(hard.reason() == "R9: Yesterday was a hard one, so rest today.")
    // No daily rule keeps two lifts apart. The week does.
    let lifts = LastDay(mix, [(2, .easy), (3, .quality), (4, .easy), (5, .long), (6, .lift)])
    #expect(lifts.reason() == "plan: You lifted yesterday, so rest today.")

    var tired = LastDay(Mix(long: 1, quality: 1, easy: 1, lift: 2), [(2, .lift), (4, .quality), (5, .lift)])
    tired.history.runs.append(run(2, 30, id: "Wednesday"))
    tired.now.wellbeing[0].feel?.feel = .tired
    #expect(tired.reason() == "R8: You feel tired and you've run more than usual this week, so rest today.")

    let quality = [(2, .lift), (3, .easy), (4, .lift), (5, .easy)] as [LastDay.Done]
    var short = LastDay(Mix(quality: 1, easy: 2, lift: 2), quality)
    short.now.minutes = 20
    #expect(short.reason() == "R14: You have 20 minutes today, so rest today.")

    var row = LastDay(mix, [(4, .quality), (5, .easy), (6, .easy)])
    (row.config.plan.mix, row.config.training.maxDaysInRow) = (Mix(quality: 1, easy: 2, lift: 1), 3)
    #expect(row.reason() == "R6: You've trained 3 days in a row, so rest today.")

    var off = LastDay(mix, [(2, .lift), (3, .easy), (4, .quality), (5, .lift), (6, .easy)])
    off.config.plan.freeDays.removeLast()
    #expect(off.reason() == "plan: Today is one of your days off, so rest.")

    let done = LastDay(
        Mix(quality: 1, easy: 2, lift: 1), [(2, .lift), (3, .easy), (4, .quality), (5, .easy)])
    #expect(done.reason() == "plan: Nothing is left for this week, so rest today.")
}
