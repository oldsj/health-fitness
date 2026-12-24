/// Picks today's workout. Runs on the watch or the phone.
///
/// The same input always gives the same answer. Call it again after every new answer, workout or
/// check-in, and on every new day: a pick is only for `today.day`.
public func decide(_ derived: Derived, _ today: Today, config: Config) -> Recommendation {
    var log = derived.log
    log.add(
        runs: today.runs, lifts: today.lifts, rides: today.rides, walks: today.walks, config: config.training)
    log.through = max(log.through, today.trainingThrough ?? log.through)
    var wellbeing = derived.wellbeing
    wellbeing.days += today.wellbeing
    let pain = derived.pain.map { record in
        var record = record
        record.add(checkIns: today.checkIns, visits: today.visits)
        return record
    }

    let day = today.day
    var input = DailyInput(
        day: day, log: log, wellbeing: wellbeing, pain: pain, hasNewSoreSpot: today.hasNewSoreSpot,
        plannedKm: 0)
    input.recovery = derived.recovery.map {
        RecoveryReport(at: today.moment, lastNight: today.lastNight, history: $0, config: config.recovery)
    }
    input.isRaceDay = today.isRaceDay
    let rules = DailyRules(input, config: config)

    // A first version, to build against: the first kind of the mix that is allowed today. The week
    // isn't laid out yet.
    let mix = config.plan.mix.inRange
    var pick = Workout.rest
    if rules.limits.lift != .none, !rules.limits.forbidsLifts, mix.lift > 0 {
        pick = Workout(.lift, title: "Lift", minutes: config.lifting.minutes)
        pick.lift = LiftDay(rules.limits, isLight: false)
    } else if rules.limits.allowsWalk, mix.walk > 0 {
        pick = Workout(.walk, title: "Walk", minutes: config.plan.walkMinutes)
    }
    let start = day.weekStart
    let week = (0..<7).map { offset in
        let date = start.adding(days: offset)
        return WeekDay(day: date, done: [], main: date == day ? pick : .rest)
    }
    return Recommendation(
        day: day, engineVersion: engineVersion, configVersion: config.version, pick: pick, isDone: false,
        isByHand: false, reason: Reason(text: "From your week.", rule: .plan, uses: [.week]), changes: [],
        wouldChange: [], alternatives: [], somethingElse: [],
        facts: Facts(recovery: input.recovery, done: [:], mix: mix), rulesFired: rules.fired,
        limits: rules.limits, pain: rules.pain, confidence: .low, missing: rules.missing,
        week: WeekPlan(start: start, days: week, cells: week.map(\.day)),
        tomorrow: WeekDay(day: day.adding(days: 1), done: [], main: .rest))
}
