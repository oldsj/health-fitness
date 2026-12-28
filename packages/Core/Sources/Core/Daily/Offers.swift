// What Aggressive offers on top of the plan. Nobody owes it, and nothing is said when it is skipped.
extension Decision {
    /// Something easy after a lift or on a day of rest, that every limit of today has room for. What the user likes
    /// comes first, and what is only needed never comes. After a very low score it is a walk. Done, it counts like any
    /// other ride, run or walk.
    func offer(_ laid: LaidWeek, _ pick: Workout) -> Workout? {
        if pick.kind == .rest, !isDone,
            rules.fired.contains(where: {
                $0.reasons.contains(.recoveryForLevel(.recoveryVeryLow, .aggressive))
            })
        {
            return rules.limits.allowsWalk
                ? planner.workout(.walk, on: day, rules.limits, minutes: restMinutes(minutes), log) : nil
        }
        // The sign of much more training than usual counts what today's plan adds, so it is asked again here.
        guard level.offers, rules.caution.points == 0 else { return nil }
        let entry = log[day]
        let hasOnlyLifted = entry.map { $0.lifts > 0 && $0.sessions.count == $0.lifts } ?? false
        let isFree = entry?.sessions.isEmpty ?? true
        let isAfterLift: Bool
        if isDone, hasOnlyLifted {
            isAfterLift = true
        } else if !isDone, isFree, pick.kind == .lift, laid.days.first?.workouts.count == 1 {
            isAfterLift = true
        } else if !isDone, isFree, pick.kind == .rest,
            config.plan.freeDay(day) != nil || config.plan.isRestDay(day)
        {
            isAfterLift = false
        } else {
            return nil
        }

        // Only a daily rule that says the day is done is left out: this comes after that.
        let limits = Limits.strictest(rules.fired.filter { $0.rule != .alreadyTrained }.map(\.limits))
        var time = min(minutes ?? .max, TrainingLevel.offerMinutes)
        if isAfterLift, let minutes {
            let lift = planner.workout(.lift, on: day, Limits(), minutes: nil, log)?.minutes ?? 0
            time = min(time, max(0, minutes - (pick.kind == .lift ? pick.minutes ?? lift : lift)))
        }
        // Without a usual week nobody can say how much more is a step and how much is a jump.
        let load = min(time, loadMinutes(laid) ?? 0, minutesIn7Days(laid) ?? 0)
        let plan = config.plan
        func workout(_ part: PlanConfig.Part) -> Workout? {
            switch part {
            case .rides:
                let rides =
                    plan.mix.ride > 0 || plan.restActivity == .ride || plan.liked.contains(.rides)
                    || log.days.contains {
                        $0.longestRideMinutes > 0 && day.days(since: $0.day) < DayLog.usualWeekDays
                    }
                guard rides, limits.ride != .none else { return nil }
                return planner.workout(.ride, on: day, limits, minutes: load, log)
            case .runs:
                // On a day of rest it would use up a training day, and a race has its own distances.
                guard isAfterLift, targets == nil, WeekPlanner.mix(plan).runs > 0 else { return nil }
                return easyRun(limits, minutes: load, laid)
            case .walks:
                return limits.allowsWalk ? planner.workout(.walk, on: day, limits, minutes: time, log) : nil
            case .lifts: return nil
            }
        }
        let parts = [PlanConfig.Part.rides, .runs, .walks].filter { !plan.onlyNeeded.contains($0) }
        let liked = parts.filter(plan.liked.contains)
        return (liked + parts.filter { !liked.contains($0) }).lazy.compactMap(workout)
            .first { limits.allows($0, isOptional: true) }
    }

    /// One more run has to fit under the step of the week too, not only under the limits of the day.
    private func easyRun(_ limits: Limits, minutes: Int, _ laid: LaidWeek) -> Workout? {
        // A run without a distance isn't one of 0 km. The last 7 days have all of this week in them.
        guard limits.allows(.easy), log.knowsKm(from: day.adding(days: -6), through: day) else { return nil }
        let last = day.weekStart.adding(days: 6)
        let week = laid.log.km(from: day.weekStart, through: last, races: false)
        var limits = limits
        limits.maxRunKm = Limits.lowest(limits.maxRunKm, max(0, planner.lengths.mostWeekKm - week))
        guard let run = planner.workout(.easy, on: day, limits, minutes: minutes, log),
            Double(run.minutes ?? 0) >= config.plan.runMinutes, let km = run.run?.km
        else { return nil }
        let ratio = log.acwrAtLeast(on: day, plannedKm: km, config: config.training)
        return ratio ?? 0 <= config.training.acwrHigh ? run : nil
    }

    /// Minutes of easy riding or running until the week is at what its level allows. `nil` on Normal, or if nobody
    /// knows what is usual. 0 if some of this week isn't known, because it may have been a lot.
    func loadMinutes(_ laid: LaidWeek) -> Int? {
        guard let share = level.week.loadOfUsual,
            let usual = log.usualLoad(inWeekOf: day, config: config.training)
        else { return nil }
        guard log.knowsLoad(from: day.weekStart, through: day) else { return 0 }
        let week = laid.log.load(from: day.weekStart, through: day.weekStart.adding(days: 6))
        return max(0, Int((share * usual - week) / config.training.easyEffort + 1e-9))
    }

    /// The same until the last 7 days are much more than usual, with what today still has in it.
    private func minutesIn7Days(_ laid: LaidWeek) -> Int? {
        guard let usual = log.usualLoad(on: day, config: config.training) else { return nil }
        let planned =
            laid.days.first?.workouts.reduce(0) {
                $0 + $1.load(config.training, usualSets: log.usualLiftSets)
            } ?? 0
        let done = log.load(from: day.adding(days: -6), through: day)
        return max(
            0, Int((config.training.acwrHigh * usual - done - planned) / config.training.easyEffort + 1e-9))
    }

    // MARK: Why

    /// What the level did to today, if the day would be another one on Normal. A daily rule that comes from the level
    /// says so itself.
    func levelReason(_ pick: Workout, _ laid: LaidWeek) -> Reason? {
        if level.opensToday, pick.kind.isTraining {
            let what =
                pick.kind == .easy || pick.kind == .ride ? "an \(easyName(pick))" : "your \(pick.kind.name)"
            return Reason(
                text: "You're recovered and on Aggressive, so your usual rest day has room for \(what).",
                rule: .plan, uses: [.recovery, .week])
        }
        if pick.kind == .rest, let stays = level.restStays, config.plan.isRestDay(day),
            planner.config.plan.freeDay(day) == nil
        {
            let text =
                switch stays {
                case .noScore: "No recovery score today, so your usual rest day stays."
                case .waiting: "Last night isn't in yet, so your usual rest day stays for now."
                case .low: "Recovery is low, so your usual rest day stays."
                }
            return Reason(text: text, rule: .plan, uses: [.recovery, .week])
        }
        guard level.week == .relaxed, let normal = planner.normal?.lay(ask).days.first?.workouts.first else {
            return nil
        }
        if pick.kind == .rest {
            return Reason(
                text: "You're on Relaxed, so today stays a day of rest.", rule: .plan, uses: [.week])
        }
        guard pick.kind == normal.kind, pick.minutes ?? 0 < normal.minutes ?? 0 else { return nil }
        return Reason(
            text:
                "On Relaxed the week stays at your usual load, so today's \(pick.kind.isRun ? "run" : pick.kind.name) is shorter.",
            rule: .plan, uses: [.week, .training])
    }

    private func easyName(_ pick: Workout) -> String { pick.kind == .ride ? "easy ride" : pick.kind.name }
}
