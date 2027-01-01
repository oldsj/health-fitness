// "Starting something new" in docs/recommendation.md: what a kind that is new allows.
extension DayLog {
    /// Which week of the run-walk start `day` is in, from 1. `nil` once it is over, and for someone
    /// who already ran before.
    ///
    /// A week counts when it had 2 runs, or the only one that the user wants in it, and none went over a sore
    /// spot's limit. With a sore spot each week is done twice. 28 days without a run start it again.
    func runWalkStart(
        on day: LocalDate, pain: [PainRecord], statuses: [PainStatus], config: Config
    ) -> Int? {
        guard let new = newRunner(on: day, config: config) else { return nil }
        let hurt = zip(pain, statuses).filter { $1.state != .resolved && $1.area.affectsRunning }
        let week = weeksDone(
            since: new.first, on: day,
            runs: config.plan.runsToCount(of: config.plan.mix.inRange),
            openedOn: hurt.map(\.0.issue.openedOn),
            overLimit: Set(
                hurt.flatMap { record, status in
                    record.checkIns.filter { $0.during?.value ?? 0 > status.maxPain }
                        .map { $0.session?.day ?? $0.day }
                }))
        return week < config.plan.runWalkWeeks.count ? week + 1 : nil
    }

    /// What the plan has for the week after this one of the run-walk start. `nil` outside of it, and in its last week.
    public func nextRunWalk(
        on day: LocalDate, pain: [PainRecord], statuses: [PainStatus], config: Config
    ) -> PlanConfig.RunWalk? {
        guard let week = runWalkStart(on: day, pain: pain, statuses: statuses, config: config),
            week < config.plan.runWalkWeeks.count
        else { return nil }
        return config.plan.runWalkWeeks[week]
    }

    /// Someone whose running started in the time that is known, with the first run. `nil` for anyone
    /// who ran before, or who told us how far they run.
    func newRunner(on day: LocalDate, config: Config) -> (first: LocalDate?, Void)? {
        // Nor is someone who runs more than the start would have them run.
        let training = config.training
        // "I haven't run": then the days before the known ones had no run, and the first one is new.
        let hadNotRun = statedLongestKm == 0
        guard !saysTheyRun(on: day),
            baseKm(on: day, unknownIsNone: hadNotRun) ?? 0
                < training.runCapFloorKm * Double(training.startRunsPerWeek)
        else { return nil }
        let runDays = days.filter { $0.runs > 0 && $0.day <= day }.map(\.day)
        let isLongGap = { (from: LocalDate, to: LocalDate) in to.days(since: from) > Self.newAfterDays }
        // The first run since the last long gap, and the last one before it.
        var first: LocalDate?
        var before = runDays.last
        if let last = before, !isLongGap(last, day) {
            var index = runDays.count - 1
            while index > 0, !isLongGap(runDays[index - 1], runDays[index]) { index -= 1 }
            first = runDays[index]
            before = index > 0 ? runDays[index - 1] : nil
        }
        if let before {
            // Someone with an old week comes back to that. The rule for a break has the limits.
            if config.training.isUsualWeek(baseKm(on: before)) { return nil }
        } else if !hadNotRun, let first, let from, !isLongGap(from.adding(days: -1), first) {
            // Running from the start of what is known. Whether it is new, nobody knows.
            return nil
        }
        return (first, ())
    }

    static let newAfterDays = 28

    /// Weeks that count since `first`, before the one that `day` is in.
    func weeksDone(
        since first: LocalDate?, on day: LocalDate, runs: Int, openedOn: [LocalDate] = [],
        overLimit: Set<LocalDate> = []
    ) -> Int {
        guard let first else { return 0 }
        var halves = 0
        for monday in stride(from: 0, to: day.weekStart.days(since: first.weekStart), by: 7)
            .map({ first.weekStart.adding(days: $0) })
        {
            let week = (0..<7).map { monday.adding(days: $0) }.filter { $0 >= first }
            guard week.reduce(0, { $0 + (self[$1]?.runs ?? 0) }) >= runs,
                overLimit.isDisjoint(with: week)
            else { continue }
            halves += openedOn.contains { $0 <= week.last! } ? 1 : 2
        }
        return halves / 2
    }

    /// Quality runs are due when enough of the last 6 weeks had 2 or more runs.
    func isQualityDue(inWeekOf day: LocalDate, config: PlanConfig) -> Bool {
        let weeks = (1...6).map { back in
            (0..<7).reduce(0) { $0 + (self[day.weekStart.adding(days: $1 - 7 * back)]?.runs ?? 0) }
        }
        return weeks.count { $0 >= 2 } >= config.qualityDueWeeks
    }

    /// Minutes of a planned ride: the user's own length, reached in small steps.
    func rideMinutes(on day: LocalDate, config: PlanConfig) -> Int {
        let recent = days.filter { (0...30).contains(day.days(since: $0.day)) }
        guard let longest = recent.map(\.longestRideMinutes).max(), longest > 0 else {
            return min(config.rideMinutes, config.rideStartMinutes)
        }
        let isNew = recent.contains { $0.longestRideMinutes == longest && day.days(since: $0.day) <= 6 }
        return min(config.rideMinutes, Int(longest) + (isNew ? 0 : config.rideStepMinutes))
    }

    /// Lifts are light until there are 2 in the last 28 days.
    public func isLiftNew(on day: LocalDate, config: PlanConfig) -> Bool {
        days.reduce(0) { (1...28).contains(day.days(since: $1.day)) ? $0 + $1.lifts : $0 }
            < config.liftsBeforeNormal
    }

    /// Two whole weeks without a lift, Monday to Sunday. A day that nobody has read may have had one.
    func hadNoLift(inTheTwoWeeksBefore day: LocalDate) -> Bool {
        (1...14).map { day.weekStart.adding(days: -$0) }.allSatisfy {
            isKnown($0) && !isOpen($0) && self[$0]?.lifts == 0
        }
    }

    /// Minutes a km, from the easy and long runs of the last 6 weeks.
    public func paceMinutes(on day: LocalDate, config: PlanConfig) -> Double {
        let recent = days.filter { (0...42).contains(day.days(since: $0.day)) }
        let km = recent.reduce(0) { $0 + $1.steadyKm }
        let minutes = recent.reduce(0) { $0 + $1.steadyMinutes }
        // Too little to go by, or a typing mistake.
        guard km >= 3, (3...20).contains(minutes / km) else { return config.paceMinutes }
        return minutes / km
    }
}
