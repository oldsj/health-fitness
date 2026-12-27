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

/// A match on the day of the long run: today has had its training, and the week still owes the run.
@Test func anotherSportEndsTheDayAndFillsNothing() {
    let saturday = today.weekStart.adding(days: 5)
    var config = Config()
    config.plan.mix = Mix(long: 1, easy: 2)
    config.plan.freeDays = [2, 4, 6, 7].map { PlanConfig.FreeDay(weekday: $0) }
    var history = History(from: saturday.adding(days: -80), through: saturday, timeZone: "UTC")
    for week in 0...8 {
        let monday = saturday.weekStart.adding(days: -7 * week)
        for (weekday, km) in [(2, 6.0), (4, 6), (6, 12)] where week > 0 || weekday < 6 {
            let ago = today.days(since: monday.adding(days: weekday - 1))
            history.runs.append(run(ago, km, km > 6 ? .long : .easy))
        }
    }
    var now = Today(at: LocalMoment(day: saturday, hour: 15), trainingThrough: saturday)
    now.wellbeing = [WellbeingDay(day: saturday, feel: FeelAnswer(.fine, at: at("2026-02-20 07:00")))]
    let before = decide(derive(history, config: config), now, config: config)
    #expect(before.pick.kind == .long)

    history.others = [OtherWorkout(id: "match", day: saturday, minutes: 60, effort: Effort(5))]
    let after = decide(derive(history, config: config), now, config: config)
    #expect(after.isDone && after.pick.kind == .rest && after.facts.done == before.facts.done)
    #expect(after.tomorrow.main.kind == .long)

    // One that nobody rated may have been hard. The evening says that already, like the next morning.
    history.others![0].effort = nil
    let evening = decide(derive(history, config: config), now, config: config)
    history.through = saturday.adding(days: 1)
    var morning = Today(at: LocalMoment(day: history.through, hour: 7), trainingThrough: history.through)
    morning.wellbeing = [WellbeingDay(day: morning.day, feel: now.wellbeing[0].feel)]
    let next = decide(derive(history, config: config), morning, config: config).pick.kind
    #expect(evening.tomorrow.main.kind == next && !next.isHardRun)
    history.through = saturday

    // Loosening up in the water before a race doesn't take the race away.
    now.isRaceDay = true
    #expect(decide(derive(history, config: config), now, config: config).pick.kind == .race)
}
