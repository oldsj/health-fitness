/// What the rules go by today, for the check of a week that the app didn't make (`WeekCheck` in `core/`).
public struct RulesToday: Hashable, Sendable {
    /// With all of today in it, and for the race if today is one. `plannedKm`, `plannedLoad` and `minutesNeeded` are
    /// about the app's own plan, so they say nothing about another one.
    public let input: DailyInput
    /// With the race's mix in place of the user's own, if there is a race.
    public let config: Config
    public let freeDays: [PlanConfig.FreeDay]
    /// The days that the user has off, and the rest days that they kept.
    public let daysOff: Set<LocalDate>
    public let maxTrainDays: Int

    /// From Monday until now. A day before today that nobody knows counts as at least one: unknown is not zero.
    public var runsThisWeek: Int {
        let (today, log) = (input.day, input.log)
        return (0...6).map { today.adding(days: -$0) }.filter { $0 >= today.weekStart }.reduce(0) {
            all, day in
            let isUnknown = day < today && (log[day] == nil || log.isOpen(day))
            return all + max(log[day]?.runs ?? 0, isUnknown ? 1 : 0)
        }
    }
}

extension PickInputs {
    public var rulesToday: RulesToday {
        let decision = Decision(snapshot.derived, today, snapshot.config)
        let level = decision.level.week
        var input = decision.input
        // Without the usual time of the weekday, which is in `freeDays`: only what was said for today is a limit.
        input.minutesAvailable = today.minutes
        let plan = decision.config.plan
        return RulesToday(
            input: input, config: decision.config,
            freeDays: plan.freeDays.map { day in
                var day = day
                if level == .relaxed { day.allowsTwo = false }
                return day
            },
            daysOff: today.daysOff.union(decision.past?.keptRest ?? []),
            maxTrainDays: level.trainDays(plan.maxTrainDays))
    }
}
