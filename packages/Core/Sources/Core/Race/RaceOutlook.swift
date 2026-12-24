/// The part of the race plan that travels with the day snapshot: the verdict, and what the weeks
/// from this one on ask for.
public struct RaceOutlook: Hashable, Codable, Sendable {
    public let goal: RaceGoal
    public private(set) var verdict: RaceVerdict
    public private(set) var isBestEffort: Bool
    /// This week and the two after it, enough for as long as a snapshot is used.
    public private(set) var weeks: [RaceWeek]
    /// With a best-effort plan: for the long runs and the race.
    public let walkBreaks: PlanConfig.RunWalk?
    /// Seconds a km for the parts at race pace. `nil` goes by feel.
    public let racePace: Double?

    init(_ plan: RacePlan, racePace: Double?) {
        goal = plan.goal
        verdict = plan.verdict
        isBestEffort = plan.isBestEffort
        weeks = Array(plan.weeks.prefix(3))
        walkBreaks = plan.walkBreaks
        self.racePace = racePace
    }

    /// With a `stop` that came after the plan was made, on the watch for example.
    var onHold: RaceOutlook {
        var race = self
        (race.verdict, race.isBestEffort, race.weeks) = (.onHold, false, [])
        return race
    }

    /// What the week of `day` should come to. `nil` once the race and its easy days are over: then the
    /// user's own week is back.
    func targets(on day: LocalDate, log: DayLog, asOf: LocalDate, config: Config) -> WeekTargets? {
        if day > goal.day {
            // Until then easy runs only, as many as the race had.
            guard log.afterRace(on: day, config: config.training) != nil else { return nil }
            var targets = WeekTargets(nil)
            var mix = goal.raceMix(config.plan.mix)
            (mix.easy, mix.long, mix.quality) = (min(6, mix.runs), 0, 0)
            targets.mix = mix
            return targets
        }
        var targets = WeekTargets(
            goal.isTarget && !goal.riskAccepted ? .target : .finish, raceDay: goal.day, raceKm: goal.km)
        targets.walkBreaks = walkBreaks
        targets.isBestEffort = goal.riskAccepted
        targets.mix = goal.raceMix(config.plan.mix)
        guard let week = weeks.first(where: { $0.start == day.weekStart }) else { return targets }
        targets.mix = week.mix
        if week.phase == .steady, day < goal.firstMonday {
            // The week that the goal was set in goes on as it was.
            (targets.mix, targets.walkBreaks, targets.isBestEffort) = (nil, nil, false)
            return targets
        }
        guard week.weekKm > 0 else { return targets }
        targets.weekKm = week.weekKm
        targets.longKm = week.longKm
        targets.quality = week.quality
        targets.racePace = racePace
        targets.endsAtRacePace = week.endsAtRacePace
        if week.start > asOf, week.phase == .build,
            // What was run in the easy weeks after a race says nothing.
            weeks.first(where: { $0.start == week.start.adding(days: -7) })?.phase != .recover,
            let last = [1, 2].compactMap({ log.calendarWeekKm($0, before: week.start) }).max(),
            config.training.isUsualWeek(last)
        {
            // Worked out before last week was over. A new week starts from what was really run.
            let plan = config.plan
            targets.weekKm = min(week.weekKm, max(last * (1 + plan.weekStep), last + plan.weekStepKm))
        }
        return targets
    }
}
