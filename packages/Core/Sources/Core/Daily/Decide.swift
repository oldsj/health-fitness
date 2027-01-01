/// Picks today's workout. Runs on the watch or the phone.
///
/// The same input always gives the same answer. Call it again after every new answer, workout or
/// check-in, and on every new day: a pick is only for `today.day`.
public func decide(_ derived: Derived, _ today: Today, config: Config) -> Recommendation {
    Decision(derived, today, config).recommendation()
}

/// Everything known about today, with the rules and the week around it.
///
/// A class for the same reason as `WeekPlanner`: a background thread has little stack, and one of these is made
/// while another one is (`planBefore`).
final class Decision {
    /// With the race's mix in place of the user's own.
    let config: Config
    let own: Config
    let today: Today
    let day: LocalDate
    /// With what is new today.
    let log: DayLog
    let pain: [PainRecord]
    let hasRecovery: Bool
    let saved: SavedWeek?
    let past: PastPlan?
    /// What today and the days ahead had before today's workout was done, if anything held them, or before "Not
    /// today".
    let planBefore: PastPlan?
    let goal: GoalFacts?
    let targets: WeekTargets?
    /// What the week of a day asks for. For tomorrow, when that is in the next week.
    let targetsOf: (LocalDate, DayLog) -> WeekTargets?
    let recovery: RecoveryReport?
    /// How old `Derived` is, in days.
    let age: Int
    let minutes: Int?
    /// What the user has on this weekday.
    let usualMinutes: Int?
    let isRaceDay: Bool
    /// What the level that the user chose does today.
    let level: LevelToday
    /// The week without the daily rules, a sore spot or a break.
    let plain: WeekPlanner
    /// What the plan had for today, at full length.
    let planned: [Workout]
    let isDone: Bool
    /// What is left of a day with two, once one is done.
    let left: [WorkoutKind]?
    /// What the rules are asked with. On the day of a race, for the race.
    let input: DailyInput
    /// For everything but a race.
    let normalRules: DailyRules
    /// The race is what today is about: it is on, or the user chose it all the same.
    private(set) var isRacing = false
    /// The ones for the race itself. `nil` on any other day.
    private(set) var raceRules: DailyRules?
    /// The ones that today's pick is made with.
    private(set) var rules: DailyRules
    let planner: WeekPlanner

    convenience init(_ derived: Derived, _ today: Today, _ config: Config) {
        self.init(derived, today, config, planBefore: Self.planBefore(derived, today, config))
    }

    /// The plan from before today's workout was done, or from before "Not today", worked out again without that.
    /// After a missed day, and always with Keep my days, it holds the days ahead: so a workout that is done never
    /// adds one to them and never makes one longer, and "Not today" costs nothing that this morning's pick had.
    ///
    /// `nil` if there was nothing like that today, or if nothing holds the week.
    private static func planBefore(
        _ derived: Derived, _ today: Today, _ config: Config
    ) -> PastPlan? {
        guard derived.past != nil || today.past != nil else { return nil }
        let day = today.day
        var log = derived.log
        log.add(
            runs: today.runs, lifts: today.lifts, rides: today.rides, walks: today.walks,
            others: today.others ?? [], config: config.training)
        let done = log[day].flatMap { $0.isTraining ? $0 : nil }
        guard done != nil || today.choice == .notToday && config.plan.daysCanMove else { return nil }
        var (derived, before) = (derived, today)
        derived.log.forget(day)
        before.runs.removeAll { $0.day == day }
        before.lifts.removeAll { $0.day == day }
        before.rides.removeAll { $0.day == day }
        before.walks.removeAll { $0.day == day }
        before.others?.removeAll { $0.day == day }
        // What was chosen and not done says nothing about the days ahead.
        if let kind = today.choice?.kind, done?.kinds[kind] == nil,
            !kind.isRun || done?.unnamed.isEmpty != false
        {
            before.choice = nil
        }
        // One more after that is no plan for the day either.
        if let earlier = today.choice?.after { before.choice = earlier.choice.map { Choice($0) } }
        let decision = Decision(derived, before, config, planBefore: nil)
        guard decision.planner.hold != nil || done == nil else { return nil }
        let pick = decision.recommendation()
        return PastPlan(week: PastPlan.ahead(pick.week, from: day), madeRoom: pick.madeRoom)
    }

    private init(
        _ derived: Derived, _ today: Today, _ config: Config, planBefore: PastPlan?
    ) {
        self.today = today
        self.planBefore = planBefore
        let day = today.day
        self.day = day

        var log = derived.log
        log.add(
            runs: derived.race?.goal.marked(today.runs) ?? today.runs, lifts: today.lifts, rides: today.rides,
            walks: today.walks, others: today.others ?? [], config: config.training)
        log.through = max(log.through, today.trainingThrough ?? log.through)
        log.forget(before: day.adding(days: 1 - DayLog.daysKept))
        self.log = log
        var wellbeing = derived.wellbeing
        wellbeing.days += today.wellbeing
        let pain = derived.pain.map { record in
            var record = record
            record.add(checkIns: today.checkIns, visits: today.visits)
            return record
        }
        self.pain = pain
        saved = (today.week ?? derived.week).flatMap { $0.start == day.weekStart ? $0 : nil }
        // This week's plan says what was missed in it.
        past =
            today.past ?? derived.past
            ?? saved.map { saved in
                PastPlan(
                    workouts: saved.latest.map { .init($0.day, $0.kind) },
                    week: (config.plan.daysCanMove ? saved.latest : saved.first).map {
                        .init($0.day, $0.kind)
                    },
                    madeOn: saved.first.isEmpty ? nil : saved.start)
            }
        // While a race is on, its week takes the place of the user's own.
        let isStopped =
            derived.race == nil
            ? false : pain.contains { $0.status(on: day, log: log, config: config).stopsRacePlan }
        let outlook = isStopped ? derived.race?.onHold : derived.race
        targetsOf = { day, log in
            guard let outlook else { return derived.targets }
            return outlook.targets(on: day, log: log, asOf: derived.asOf, config: config)
        }
        targets = targetsOf(day, log)
        goal = outlook.flatMap { race in
            guard day <= race.goal.day else { return nil }
            return GoalFacts(
                km: race.goal.km, name: race.goal.name, day: race.goal.day, verdict: race.verdict,
                isBestEffort: race.isBestEffort, daysLeft: race.goal.day.days(since: day),
                phase: race.weeks.first { $0.start == day.weekStart }?.phase)
        }
        let own = config
        let config = own.with(targets)
        self.own = own
        self.config = config
        hasRecovery = derived.recovery != nil
        recovery = derived.recovery.map {
            RecoveryReport(at: today.moment, lastNight: today.lastNight, history: $0, config: config.recovery)
        }
        age = max(0, day.days(since: derived.asOf))
        isRaceDay = today.isRaceDay || targets?.raceDay == day

        // The rules need to know what the plan has for today, and the plan needs a few of the rules.
        var input = DailyInput(
            day: day, log: log, wellbeing: wellbeing, pain: pain, hasNewSoreSpot: today.hasNewSoreSpot,
            plannedKm: 0)
        input.recovery = recovery
        input.daysSinceDerived = age
        input.riskAccepted = targets?.isBestEffort == true
        input.daysToRace = targets?.raceDay?.days(since: day)
        let first = DailyRules(input, config: config)
        let kept = today.daysOff.union(past?.keptRest ?? [])
        let isRaceWeek = goal.map { [.taper, .race, .recover].contains($0.phase) } ?? false
        var level = LevelToday(
            config.plan, config.training, first, recovery, log, keptRest: kept,
            hasRuns: WeekPlanner.mix(config.plan).runs > 0, isRaceWeek: isRaceWeek)
        let usual = UsualWeeks(of: day, level.week, config)
        let plainWeek = { [saved, past, targets] (level: LevelToday) -> WeekPlanner in
            .at(level) {
                WeekPlanner(
                    day: day, log: log, bounds: .init(), startWeek: first.startWeek, saved: saved, past: past,
                    targets: targets, daysOff: today.daysOff, choice: today.choice,
                    planBefore: planBefore?.week,
                    level: $0, normal: $1, usual: usual, config: config)
            }
        }
        var plain = plainWeek(level)
        // What a rest day would get counts too. If that is much more than usual, the day stays one.
        if level.opensToday,
            Self.isTooMuch(plain.lay().days.first?.workouts ?? [], input, config)
        {
            level.staysClosed()
            plain = plainWeek(level)
        }
        self.level = level
        self.plain = plain
        // A rest day that is open has the time of the day that was missed.
        usualMinutes = plain.config.plan.freeDay(day)?.minutes
        minutes = today.minutes ?? usualMinutes
        // The one workout of the easy day after an emergency sign can have been a short run too.
        let isEasyDayOver = first.isBackFromEmergency && log.hasRun(from: day, through: day)
        (isDone, left) =
            isEasyDayOver
            ? (true, nil)
            : Self.whatIsLeft(
                plain.done.kinds(on: day), log[day], saved, today.choice?.kind, day, isRaceDay: isRaceDay,
                hasOne: first.isBackFromEmergency || level.week == .relaxed && !isRaceDay)
        let kinds = Self.plannedKinds(plain, saved, left, isRaceDay: isRaceDay, isDone: isDone)
        planned = kinds.compactMap { [plain, usualMinutes] in
            plain.workout($0, on: day, Limits(), minutes: usualMinutes, log)
        }

        input.plannedKm = planned.first { $0.kind.isRun }?.run?.km ?? 0
        input.plannedLoad = planned.reduce(0) { $0 + $1.load(config.training, usualSets: log.usualLiftSets) }
        input.isDone = isDone
        input.minutesAvailable = minutes
        input.minutesNeeded = planned.compactMap(\.minutes).max()
        var normalRules = DailyRules(input, config: config)
        let rules = normalRules
        planner = .at(level) { [saved, past, targets] in
            WeekPlanner(
                day: day, log: log, bounds: Self.bounds(rules, pain, log, config, raceDay: targets?.raceDay),
                startWeek: rules.startWeek, saved: saved, past: past, targets: targets,
                daysOff: today.daysOff, choice: today.choice, planBefore: planBefore?.week,
                ask: Self.ask(rules, today.minutes ?? config.plan.freeDay(day)?.minutes, config),
                level: $0, normal: $1, usual: usual, config: config)
        }
        // The share of a week that has no runs planned may be next to nothing. Then it is one short run.
        normalRules.setWeek(
            km: planner.lengths.shareOfKm, least: planner.mix.runs > 0 ? 0 : config.training.runCapFloorKm)
        self.normalRules = normalRules
        self.rules = normalRules
        input.isRaceDay = isRaceDay
        self.input = input

        guard isRaceDay else { return }
        let raceRules = DailyRules(input, config: config)
        self.raceRules = raceRules
        guard !isDone else { return }
        if let choice = openChoice, workout(for: choice) != nil {
            isRacing = choice.kind == .race
        } else {
            isRacing = race(raceRules.limits).map { raceRules.limits.allows($0) } ?? false
        }
        if isRacing { self.rules = raceRules }
    }

    /// Whether these workouts bring a caution sign to a day that has none without them.
    private static func isTooMuch(_ workouts: [Workout], _ input: DailyInput, _ config: Config) -> Bool {
        var input = input
        input.plannedKm = workouts.reduce(0) { $0 + ($1.run?.km ?? 0) }
        input.plannedLoad = workouts.reduce(0) {
            $0 + $1.load(config.training, usualSets: input.log.usualLiftSets)
        }
        return DailyRules(input, config: config).caution.points > 0
    }

    private func race(_ limits: Limits) -> Workout? {
        planner.workout(.race, on: day, limits, minutes: nil, log)
    }

    /// Whether today's workout is done, and the other one of a day with two if not.
    ///
    /// - Parameter hasOne: The easy day after an emergency sign has one workout, whatever it was, and so has any day
    ///   on Relaxed.
    private static func whatIsLeft(
        _ done: [WorkoutKind], _ entry: TrainingDay?, _ saved: SavedWeek?, _ choice: WorkoutKind?,
        _ day: LocalDate, isRaceDay: Bool, hasOne: Bool
    ) -> (isDone: Bool, left: [WorkoutKind]?) {
        let trained = entry?.isTraining == true
        if hasOne, trained { return (true, nil) }
        // Only something else than the week has: today has had its training, and the week still owes the rest. A walk
        // is no race either.
        guard done.contains(where: { $0 != .walk || !isRaceDay }) else { return (trained && !isRaceDay, nil) }
        if let choice, done.contains(choice) { return (true, nil) }
        let planned = saved?.latest.filter { $0.day == day }.map(\.kind) ?? []
        guard planned.count == 2 else { return (trained || planned.first.map(done.contains) ?? false, nil) }
        var left = planned
        for kind in done {
            if let index = left.firstIndex(where: { $0 == kind || ($0.isRun && kind.isRun) }) {
                left.remove(at: index)
            }
        }
        return left.count == 1 ? (false, left) : (left.isEmpty || trained, nil)
    }

    private static func plannedKinds(
        _ plain: WeekPlanner, _ saved: SavedWeek?, _ left: [WorkoutKind]?, isRaceDay: Bool, isDone: Bool
    ) -> [WorkoutKind] {
        if isDone { return [] }
        if isRaceDay { return [.race] }
        // A quality or long run that was missed is due on the next day that has room for it.
        let isOverdue = [WorkoutKind.quality, .long].contains { kind in
            plain.owed[kind] > 0
                && saved?.latest.contains { $0.kind == kind && $0.day < plain.day } == true
                && saved?.latest.contains { $0.kind == kind && $0.day >= plain.day } == false
        }
        if left == nil, isOverdue {
            var ask = WeekPlanner.Ask()
            ask.ignoresYesterday = true
            return plain.lay(ask).kinds(on: plain.day)
        }
        let kinds = left ?? saved?.latest.filter { $0.day == plain.day }.map(\.kind) ?? []
        // The plan as it was saved, unless the week has had that since. On the day that made it, it is made
        // again, or today's own rules would be asked about what they chose themselves.
        if !plain.isNew, !kinds.isEmpty, kinds.allSatisfy({ plain.owed[$0] > 0 }) { return kinds }
        return plain.lay().kinds(on: plain.day)
    }

    private static func bounds(
        _ rules: DailyRules, _ pain: [PainRecord], _ log: DayLog, _ config: Config,
        raceDay: LocalDate? = nil
    ) -> WeekPlanner.Bounds {
        var bounds = WeekPlanner.Bounds(later: rules.later)
        // Near enough to share 7 days with this week or, on a Sunday, the next one.
        if let raceDay, (1...13).contains(raceDay.days(since: rules.day)) {
            bounds.runsWithRace = zip(pain, rules.pain).compactMap { record, status in
                // It may have ended by then.
                status.raceLimits.runsPerWeek == nil
                    ? nil : record.status(on: raceDay, log: log, config: config).raceLimits.runsPerWeek
            }.min()
        }
        for status in rules.pain where status.area.affectsRunning {
            // While one is open, its two weeks have yet to start.
            let from = status.state == .resolved ? status.since : rules.day
            let until = from.adding(days: DayLog.feelDaysAfterBreak)
            bounds.feelBefore = max(bounds.feelBefore ?? until, until)
        }
        for (record, status) in zip(pain, rules.pain) where status.state != .resolved {
            if let km = status.laterLimits.maxWeekKm { bounds.weekCaps.append((km, status.weekCapFrom)) }
            if status.laterLimits.maxShareOfWeek != nil, let usual = record.issue.before.usualWeekKm {
                bounds.jointWeekKm = min(bounds.jointWeekKm ?? usual, usual)
            }
            if status.tissue == .boneStress, status.laterLimits.isRunWalk {
                bounds.healing = (status.weekCapFrom, record.issue.openedOn)
            }
        }
        if let km = rules.start.maxWeekKm {
            let hasOldWeek = log.runBreak(on: rules.day, config: config.training)?.maxWeekKm != nil
            bounds.weekCaps.append((km, hasOldWeek ? nil : log.from))
        }
        let wellbeing = rules.wellbeing
        if wellbeing.isIll {
            // Today isn't one of the easy days yet.
            bounds.easyDays = (WellbeingLog.easyDays(after: wellbeing.daysIll), rules.day.adding(days: 1))
        } else if wellbeing.needsEasyDay {
            bounds.easyDays = (wellbeing.easyDaysLeft, rules.day)
        }
        bounds.firstRunKm = rules.firstRunKm
        return bounds
    }

    // MARK: The pick

    /// Runs are part of this week. If not, nothing may mention running.
    var hasRuns: Bool {
        WeekPlanner.mix(config.plan).runs > 0 || isRaceDay || targets?.raceDay != nil
            || today.choice?.kind.isRun == true
            || planner.done.byDay.values.contains { $0.contains(where: \.isRun) }
    }

    private static func ask(_ rules: DailyRules, _ minutes: Int?, _ config: Config) -> WeekPlanner.Ask {
        var ask = WeekPlanner.Ask(limits: rules.limits, minutes: minutes)
        ask.hasCaution =
            rules.caution.points >= config.caution.easy
            || rules.fired.contains { $0.reasons.contains(.recoveryForLevel(.recoveryLow, .relaxed)) }
        ask.hasOne = rules.isBackFromEmergency
        return ask
    }

    /// What the week is asked with. On a rest day that the score opened the time is only the plan's guess, and with it
    /// the day would look free on Normal too.
    private var askedMinutes: Int? { level.opensToday ? today.minutes : minutes }

    var ask: WeekPlanner.Ask {
        var ask = Self.ask(rules, askedMinutes, config)
        ask.only = left
        if isDone { ask.fixed = [] }
        if isRacing {
            ask.fixed = race(rules.limits).map { [$0] }
        } else {
            ask.limits?.blockedRuns.insert(.race)
        }
        // Only a move by hand holds the rest in place. Otherwise the same week always comes out.
        if let saved, !saved.moves.isEmpty {
            ask.kept = saved.latest
        } else if !config.plan.daysCanMove, planner.hold == nil {
            ask.kept = planner.usualWeek
        }
        return ask
    }

    func recommendation() -> Recommendation {
        var limits = rules.limits
        var laid = planner.lay(ask)
        var chosen: Workout?
        if let choice = openChoice, let workout = workout(for: choice) {
            chosen = workout
            limits = self.limits(for: choice)
            var ask = ask
            ask.fixed = workout.kind == .rest ? [] : [workout]
            laid = planner.lay(ask)
        }
        // The last check. Whatever went wrong before it, nothing outside the limits gets out.
        let isInside = (laid.days.first?.workouts ?? []).allSatisfy {
            limits.allows($0, isOptional: chosen != nil)
                && ($0.own != nil || $0.minutes ?? 0 <= minutes ?? .max)
        }
        if !isInside {
            var ask = ask
            ask.fixed = []
            chosen = nil
            laid = planner.lay(ask)
        }
        let workouts = laid.days.first?.workouts ?? []
        let pick = workouts.first ?? .rest
        let changes = changes(laid)
        let extra = extra(laid)
        let week = weekPlan(laid)
        let tomorrow = tomorrow(laid, week)

        let options = options(pick, isByHand: chosen != nil)
        let yourOwn = yourOwn(pick, options)
        let offered = [pick] + (options.near + options.other + (yourOwn ?? [])).map(\.workout)
        var result = Recommendation(
            day: day, engineVersion: engineVersion, configVersion: config.version, pick: pick,
            second: workouts.dropFirst().first.map { SecondWorkout($0, after: pick) },
            isDone: isDone && chosen == nil,
            isByHand: chosen != nil, isExtra: isDone && chosen != nil ? true : nil, optional: nil,
            reason: chosen.map { byHandReason($0, changes) }
                ?? reason(pick, changes, laid, tomorrow),
            changes: changes, madeRoom: madeRoom(laid), missedDay: missedDay(laid, extra),
            wouldChange: chosen == nil ? wouldChange(pick, changes) : [],
            alternatives: options.near, somethingElse: options.other, yourOwn: yourOwn,
            leftOut: leftOut(from: offered, chosen),
            safety: safety(for: workouts), facts: facts, goal: goal,
            rulesFired: rulesFired,
            limits: limits, pain: rules.pain, confidence: confidence, missing: missing, week: week,
            tomorrow: tomorrow)
        if let extra {
            result.alternatives = [extra] + options.near.filter { $0.choice != extra.choice }.prefix(1)
            result.somethingElse.removeAll { $0.choice == extra.choice }
        }
        if chosen == nil { result.optional = optional(laid, pick) }
        return result
    }

    /// What the level offers on top, or what the user likes on days off.
    private func optional(_ laid: LaidWeek, _ pick: Workout) -> Workout? {
        if let offer = offer(laid, pick) { return offer }
        return pick.kind == .rest && !isDone ? restActivity(on: day, atMost: loadMinutes(laid)) : nil
    }

    /// - Parameter load: The minutes that the week has room for on this level.
    private func restActivity(on date: LocalDate, atMost load: Int? = nil) -> Workout? {
        let limits = date == day ? rules.limits : planner.limits(on: date, log)
        let minutes = restMinutes(date == day ? minutes : config.plan.freeDay(date)?.minutes)
        switch config.plan.restActivity {
        case .nothing: return nil
        case .walk:
            return limits.allowsWalk ? planner.workout(.walk, on: date, limits, minutes: minutes, log) : nil
        case .ride:
            return limits.ride != .none
                ? planner.workout(.ride, on: date, limits, minutes: min(minutes, load ?? .max), log) : nil
        }
    }

    /// A longer ride would use up a training day, and a longer walk is more than something for a day off.
    func restMinutes(_ minutes: Int?) -> Int {
        min(minutes ?? .max, Int(config.training.restRideMaxMinutes))
    }

    // MARK: By hand

    /// What the user chose, until it is done. After a workout, "Not today" has nothing left to say.
    private var openChoice: Choice? {
        guard let choice = today.choice else { return nil }
        let isOver = doneToday(like: choice.kind) > choice.after?.count ?? 0
        return isOver || (isDone && choice.kind == .rest) ? nil : choice
    }

    /// With the short runs: who chose a run and had one has done what they chose, also if the day isn't over.
    private func doneToday(like kind: WorkoutKind) -> Int {
        let short = kind.isRun ? log[day]?.unnamed.count { $0.isShort == true } ?? 0 : 0
        return short + planner.done.kinds(on: day).count { $0 == kind || $0.isRun && kind.isRun }
    }

    /// What the user gets to choose. After one of its kind it says so, or it would count as done.
    private func offered(_ choice: Choice) -> Choice {
        let count = doneToday(like: choice.kind)
        guard count > 0 else { return choice }
        var choice = choice
        choice.after = Choice.Earlier(count: count, choice: openChoice == nil ? today.choice?.kind : nil)
        return choice
    }

    /// What holds for a workout that the user chooses. A lift on a day without one is light.
    func byHand(_ kind: WorkoutKind) -> Limits {
        var limits = normalRules.byHand
        if limits.lift != .none { limits.lift = max(limits.lift, min(normalRules.limits.lift, .light)) }
        // A long run may still be chosen on a day without quality, but then it has no fast finish.
        if kind == .long, !normalRules.limits.allows(.quality) { limits.blockedRuns.insert(.quality) }
        // So may a quality run, also before any is due, but then it is the light one. Even for a race.
        if kind == .quality,
            !normalRules.limits.allows(.quality) || !log.isQualityDue(inWeekOf: day, config: config.plan)
        {
            limits.qualityPerWeek = 1
        }
        guard kind == .race else { return limits }
        // The app writes no race. Its advice is in the reason. Only an emergency with the easy day after
        // it, `stop`, a new sore spot that nobody has described yet, a healing bone and what someone
        // qualified said hold.
        let firm = normalRules.fired.filter { $0.rule == .emergency || $0.rule == .stop }.map(\.limits)
        limits = .strictest(firm + normalRules.pain.map(\.raceLimits))
        if today.hasNewSoreSpot || normalRules.isBackFromEmergency || normalRules.isEasyOnly {
            limits.blockedRuns = .all
        }
        return limits
    }

    /// The easy day after an emergency sign has one workout. This one has had it.
    var isEasyDayOver: Bool { normalRules.isBackFromEmergency && isDone }

    private func limits(for choice: Choice) -> Limits {
        guard choice.own != nil else { return byHand(choice.kind) }
        guard choice.kind == .quality else { return ownLimits }
        var limits = normalRules.byHand
        limits.maxMinutes = nil
        return limits
    }

    /// `nil` if the user may not choose it.
    func workout(for choice: Choice) -> Workout? {
        if isEasyDayOver, choice.kind.isTraining { return nil }
        if choice.own != nil { return ownWorkout(for: choice) }
        // Nobody runs the same race twice.
        if choice.kind == .race, !isRaceDay || planner.done.kinds(on: day).contains(.race) { return nil }
        // The extra is never more than it was offered as, whatever was said since. Ruled out, it is gone.
        if !choice.isLight, missedBefore?.kind == choice.kind { return extraWorkout?.workout }
        let limits = byHand(choice.kind)
        guard
            let workout = planner.workout(
                choice.kind, on: day, limits, minutes: minutes, isLight: choice.isLight, log),
            limits.allows(workout, isOptional: true), choice.isLight || !planner.isCutShort(workout)
        else { return nil }
        return workout
    }

    /// Up to 2 that today's limits have room for, the easier one first, and all others.
    private func options(_ pick: Workout, isByHand: Bool) -> (near: [Option], other: [Option]) {
        let mix = WeekPlanner.mix(config.plan)
        let kinds: [WorkoutKind] = [.quality, .long, .easy, .lift, .ride, .walk]
        let limits = normalRules.limits
        var near: [Option] = []
        func isInside(_ option: Option) -> Bool {
            // A ride is offered in place of a run that is ruled out.
            limits.allows(option.workout, isOptional: true) && limits.allows(option.choice.kind)
                || (option.choice.kind == .ride && limits.ride == .optional
                    && planned.contains { $0.kind.isRun })
        }
        func option(_ kind: WorkoutKind, isLight: Bool = false) -> Option? {
            let choice = offered(Choice(kind, isLight: isLight))
            return workout(for: choice).map { Option(choice: choice, workout: $0, note: note(kind)) }
        }
        if !isDone, !limits.allowsNothing {
            if pick.kind.isTraining, !pick.isLight, !pick.kind.isHardRun,
                let lighter = option(pick.kind, isLight: true),
                lighter.workout != pick, isInside(lighter)
            {
                near.append(lighter)
            }
            // Something else that the week still owes and that fits today. Or an easy run in place of a
            // hard one, and a ride in place of a run that is ruled out.
            var ask = WeekPlanner.Ask(limits: limits, minutes: askedMinutes)
            ask.isByHand = true
            let layout = planner.layout(ask)
            let swaps = [WorkoutKind.easy, .ride, .lift, .walk].filter { kind in
                kind != pick.kind
                    && (layout.fitsToday(kind) || (kind == .easy && pick.kind.isHardRun)
                        || (kind == .ride && limits.allowsNoRun && planned.contains { $0.kind.isRun }))
            }
            for kind in pick.kind == .rest ? [WorkoutKind.walk] : swaps where near.count < 2 {
                if let swap = option(kind), isInside(swap) { near.append(swap) }
            }
        }
        let taken = Set(near.filter { !$0.choice.isLight }.map(\.choice.kind) + [pick.kind])
        let other = kinds.filter { kind in
            !taken.contains(kind)
                && (mix[kind] > 0 || kind == .ride || kind == .walk || (kind.isRun && mix.runs > 0))
        }.compactMap { option($0) }
        return (near, other + (isRaceDay && pick.kind != .race ? [option(.race)].compactMap(\.self) : []))
    }

    // MARK: The user's own

    /// What nobody can go past, also not with a run or a lift of their own. The rest of today's limits are advice
    /// then.
    private var ownLimits: Limits {
        let firm = normalRules.fired.filter { $0.rule == .emergency || $0.rule == .stop }.map(\.limits)
        // Sore spots still say what a lift leaves out.
        var limits = Limits.strictest(firm + normalRules.pain.map(\.limits.liftPart))
        // The first day after an emergency sign has what the app gives it. A new sore spot could be one to stop for.
        if today.hasNewSoreSpot || normalRules.isBackFromEmergency { limits.blockedRuns = .all }
        // What a doctor said holds too: easy runs, and no lift in full.
        if normalRules.isEasyOnly {
            limits.blockedRuns.formUnion([.long, .quality, .race])
            limits.maxRunKm = planner.easyRunKm
        }
        if normalRules.isBackFromEmergency || normalRules.isEasyOnly { limits.lift = .none }
        return limits
    }

    /// The furthest for a run without a plan. It holds on every day, also when no run is better. While a doctor allows
    /// only easy ones it is an easy run, because a long easy run is still a long one.
    var mostOfOwnRun: Double? {
        (rulesForOwn.map(\.limits.maxRunKm) + [normalRules.isEasyOnly ? planner.easyRunKm : nil])
            .compactMap(\.self).min()
    }

    /// No run is better today, none worth the name is left, or a doctor allows only easy ones.
    var isRunAgainstAdvice: Bool {
        if normalRules.isEasyOnly { return true }
        if let mostOfOwnRun, mostOfOwnRun < RunLengths.shortestKm { return true }
        let against = rulesForOwn.filter { $0.rule != .gettingWorse || !normalRules.isShortRunLeft }
        return Limits.strictest(against.map(\.limits)).allowsNoRun
    }

    private func ownWorkout(for choice: Choice) -> Workout? {
        guard let own = choice.own, choice.kind == .lift || choice.kind.isRun, choice.kind != .race else {
            return nil
        }
        let limits = limits(for: choice)
        var workout: Workout?
        if choice.kind == .quality {
            // Its steps are the app's. The first ones are light, whoever asks for them.
            guard log.isQualityDue(inWeekOf: day, config: config.plan) else { return nil }
            workout = planner.workout(.quality, on: day, limits, minutes: nil, log)
            workout?.own = own
        } else {
            workout = planner.own(own, choice.kind, on: day, limits, most: mostOfOwnRun, log)
            if isRunAgainstAdvice, workout?.isFree == true { workout?.run?.isAgainstAdvice = true }
        }
        return workout.flatMap { limits.allows($0) ? $0 : nil }
    }

    /// `nil` if there is none.
    private func yourOwn(_ pick: Workout, _ others: (near: [Option], other: [Option])) -> [Option]? {
        var choices: [Choice] = []
        if hasRuns || log.hasRun(from: day.adding(days: -27), through: day) {
            choices.append(Choice(.easy, own: Choice.Own()))
            choices += planner.recentRuns(before: day, log).map { Choice($0.kind, own: $0.own) }
        }
        // In full, where the app has none today or only a light one.
        let listed = [pick] + (others.near + others.other).map(\.workout)
        if WeekPlanner.mix(config.plan).runs > 0, !normalRules.limits.allows(.quality) {
            choices.append(Choice(.quality, own: Choice.Own()))
        }
        if !isRaceDay,
            !listed.contains(where: { $0.kind == .lift && !$0.isLight && $0.lift?.mostSets == nil })
        {
            choices.append(Choice(.lift, own: Choice.Own()))
        }
        let options = choices.map(offered).compactMap { choice in
            workout(for: choice).map { Option(choice: choice, workout: $0, note: note(own: $0)) }
        }.filter { option in
            option.choice.kind == .quality
                ? !listed.contains { $0.run?.blocks == option.workout.run?.blocks } : option.workout != pick
        }
        return options.isEmpty ? nil : options
    }

    /// What the user would look for in vain, a line for each reason. An emergency says it for the whole day.
    private func leftOut(from offered: [Workout], _ chosen: Workout?) -> [LeftOut]? {
        guard !normalRules.fired.contains(where: { $0.rule == .emergency }) else { return nil }
        var kinds: [WorkoutKind] = []
        if hasRuns || log.hasRun(from: day.adding(days: -27), through: day) { kinds.append(.easy) }
        if WeekPlanner.mix(config.plan).runs > 0 { kinds += [.long, .quality] }
        if isEasyDayOver { kinds += [.lift, .ride] }
        // Nobody runs the same race twice.
        if isRaceDay, !planner.done.kinds(on: day).contains(.race) { kinds.append(.race) }
        var causes: [(kinds: [WorkoutKind], cause: Reason)] = []
        for kind in kinds where !offered.contains(where: { $0.kind == kind }) {
            guard let cause = kind == .race ? whyNoRace() : whyNot(kind) else { continue }
            if let index = causes.firstIndex(where: { $0.cause.text == cause.text }) {
                causes[index].kinds.append(kind)
            } else {
                causes.append(([kind], cause))
            }
        }
        let today = causes.map { LeftOut(kinds: $0.kinds, reason: leftOut($0.kinds, $0.cause)) }
        let all = (noRaceAhead(after: chosen).map { [LeftOut(kinds: [.race], reason: $0)] } ?? []) + today
        return all.isEmpty ? nil : all
    }

    // MARK: A missed day

    /// `nil` if it changes nothing.
    private func missedDay(_ laid: LaidWeek, _ extra: Option?) -> MissedDay? {
        guard let rest = planner.restToMove.first else { return nil }
        var missed = MissedDay(
            rested: rest.missed.last!, restDay: rest.day, isOpen: planner.openRest.contains(rest.day))
        (missed.extra, missed.insteadOf) = (extra?.choice, extra == nil ? nil : extraWorkout?.insteadOf)
        if !config.plan.daysCanMove { return extra == nil ? nil : missed }
        // What next week has there isn't known yet.
        let isUsed = rest.day.weekStart != day.weekStart || !laid.kinds(on: rest.day).isEmpty
        return missed.isOpen && !isUsed ? nil : missed
    }

    /// With Keep my days, on a usual rest day: the workout that was missed before it.
    private var missedBefore: PastPlan.Workout? {
        guard !config.plan.daysCanMove, !isDone, let rest = planner.restToMove.first, rest.day == day else {
            return nil
        }
        return rest.missed.last.flatMap { past?.training(on: $0).first }
    }

    /// The one of this week's plan that it was, or else the next one of its kind.
    ///
    /// The week never has more than was planned. So one from before this week's plan takes the place of the next
    /// one, and is no more than that either.
    private func place(of missed: PastPlan.Workout) -> PastPlan.Workout? {
        let isOfThisPlan = missed.day >= past?.madeOn ?? day
        return (planner.hold?.slots ?? planner.lay(ask).plan).first {
            $0.kind == missed.kind && (isOfThisPlan ? $0.day == missed.day : $0.day >= day)
        }
    }

    /// What was missed as an extra for today, no longer and no harder than it was, if every limit of today
    /// allows it.
    private var extraWorkout: (workout: Workout, insteadOf: LocalDate?)? {
        let limits = normalRules.limits
        guard let missed = missedBefore,
            var extra = planner.workout(
                missed.kind, on: day, limits, minutes: minutes, isLight: missed.isLight == true, log)
        else { return nil }
        let place = place(of: missed)
        for most in [missed, place].compactMap(\.self) {
            guard let less = planner.less(of: extra, than: most, on: day, limits, minutes: minutes, log)
            else { return nil }
            extra = less
        }
        let load = log.acwrAtLeast(on: day, plannedKm: extra.run?.km ?? 0, config: config.training)
        guard extra.kind == missed.kind, limits.allows(extra), !planner.isCutShort(extra),
            !extra.kind.isRun || load ?? 0 <= config.training.acwrHigh
        else { return nil }
        return (extra, place.flatMap { $0.day > day ? $0.day : nil })
    }

    /// The same as something to choose, if the week has room for it.
    private func extra(_ laid: LaidWeek) -> Option? {
        guard today.choice == nil, laid.kinds(on: day).isEmpty, missedBefore.flatMap(place) != nil,
            let (workout, insteadOf) = extraWorkout, costsNothingElse(workout, insteadOf, laid)
        else { return nil }
        var ask = ask
        (ask.isByHand, ask.ignoresDeadlines) = (true, true)
        let later = laid.days.dropFirst().map { ahead in
            let kinds = ahead.cell.kinds.filter { ahead.date != insteadOf || $0 != workout.kind }
            return Cell(kinds.first ?? .rest, kinds.dropFirst().first)
        }
        // It isn't owed, so that no day has it is fine.
        let broken = planner.layout(ask).brokenRules([Cell(workout.kind)] + later).filter {
            ![.dailyRules, .freeDays].contains($0.rule)
        }
        guard broken.isEmpty else { return nil }
        return Option(choice: Choice(workout.kind), workout: workout, note: note(workout.kind))
    }

    /// Whether every day ahead keeps its workouts with the extra, except for the one that it takes the place of.
    /// It can leave too little distance for another run.
    private func costsNothingElse(_ extra: Workout, _ insteadOf: LocalDate?, _ laid: LaidWeek) -> Bool {
        var ask = ask
        ask.fixed = [extra]
        // As it will be once the extra is chosen.
        if planner.hold == nil { ask.kept = [] }
        let after = (planner.hold == nil ? planner.holding(laid.plan) : planner).lay(ask)
        return laid.days.dropFirst().allSatisfy { ahead in
            var kinds = ahead.workouts.map(\.kind)
            if ahead.date == insteadOf { kinds.removeAll { $0 == extra.kind } }
            return after.kinds(on: ahead.date) == kinds
        }
    }

    // MARK: What became of the plan

    private func changes(_ laid: LaidWeek) -> [WorkoutChange] {
        guard !isDone else { return [] }
        let base = plain.lay(plannedAsk)
        let now = laid.kinds(on: day)
        var changes: [WorkoutChange] = []
        for kind in planned.map(\.kind) where !now.contains(kind) {
            func days(_ week: LaidWeek) -> [LocalDate] {
                week.days.filter { $0.date > day && $0.workouts.contains { $0.kind == kind } }.map(\.date)
            }
            let (before, after) = (days(base), days(laid))
            // The same number as before without today's: this one is gone.
            let to = after.count > before.count ? after.first { !before.contains($0) } ?? after.last : nil
            changes.append(WorkoutChange(kind: kind, from: day, to: to))
        }
        return changes
    }

    /// The plan says it on the mornings after, because by then the run is simply somewhere else, or nowhere.
    func madeRoom(_ laid: LaidWeek) -> WorkoutChange? {
        let isHeld = !planner.isNew && past?.madeOn?.weekStart == day.weekStart
        guard config.plan.daysCanMove, saved?.moves.isEmpty != false,
            let change = laid.madeRoom ?? (planBefore ?? (isHeld ? past : nil))?.madeRoom
        else { return nil }
        func has(_ kind: WorkoutKind, after date: LocalDate) -> Bool {
            laid.days.contains { $0.date > date && $0.workouts.contains { $0.kind == kind } }
        }
        if let to = change.to {
            return laid.kinds(on: to).contains(change.kind) && has(.lift, after: to) ? change : nil
        }
        let runs = laid.plan.count { $0.kind == change.kind }
        let isLeftOut = planner.done.mix[change.kind] + runs < planner.mix[change.kind]
        let yesterday = day.adding(days: -1)
        return isLeftOut && planner.done.mix.lift == 0 && has(.lift, after: yesterday) ? change : nil
    }

    /// The plan with what it had for today, to compare with.
    private var plannedAsk: WeekPlanner.Ask {
        var ask = WeekPlanner.Ask()
        ask.fixed = planned
        return ask
    }

    func weekPlan(_ laid: LaidWeek) -> WeekPlan {
        let days = planner.weekDays.map { date -> WeekDay in
            let workouts = laid.days.first { $0.date == date }?.workouts ?? []
            var result = weekDay(date, workouts, done: planner.done.kinds(on: date))
            if date == day, workouts.isEmpty, result.done.isEmpty {
                result.optional = offer(laid, .rest) ?? restActivity(on: day, atMost: loadMinutes(laid))
            }
            return result
        }
        return WeekPlan(start: day.weekStart, days: days)
    }

    private func weekDay(_ date: LocalDate, _ workouts: [Workout], done: [WorkoutKind]) -> WeekDay {
        let main = workouts.first ?? .rest
        let isOver = date < day || !done.isEmpty
        return WeekDay(
            day: date, done: done, main: main,
            second: workouts.dropFirst().first.map { SecondWorkout($0, after: main) },
            optional: main.kind == .rest && !isOver ? restActivity(on: date) : nil)
    }

    private func tomorrow(_ laid: LaidWeek, _ week: WeekPlan) -> WeekDay {
        let date = day.adding(days: 1)
        if let tomorrow = week[date] { return tomorrow }
        // It is Sunday: lay out the next week from what this one will have come to.
        var log = laid.log
        log.plan(from: day, through: day)
        let targets = targetsOf(date, log)
        let config = own.with(targets)
        let start = log.runWalkStart(on: date, pain: pain, statuses: rules.pain, config: config)
        let next = WeekPlanner.at(level.tomorrow) {
            WeekPlanner(
                day: date, log: log, bounds: planner.bounds, startWeek: start, saved: nil,
                past: past.map { past in
                    PastPlan(workouts: past.workouts, lastWeek: saved?.first ?? [], keptRest: past.keptRest)
                }, targets: targets, daysOff: today.daysOff, level: $0, normal: $1, config: config)
        }
        var ask = WeekPlanner.Ask()
        if !config.plan.daysCanMove { ask.kept = next.usualWeek }
        return weekDay(date, next.lay(ask).days.first?.workouts ?? [], done: [])
    }

    // MARK: Facts

    /// What to watch for, the most serious first. Not in the reason, which says why today is what it is. `nil` if there
    /// is nothing.
    func safety(for workouts: [Workout]) -> [String]? {
        let wellbeing = normalRules.wellbeing
        // The reason has all that matters then.
        guard normalRules.fired.first?.rule != .emergency, !wellbeing.isIll else { return nil }
        var lines: [String] = []
        if wellbeing.isFirstDayBack {
            lines.append("Stop with chest pain, a racing heart, dizziness or odd shortness of breath.")
        }
        let isRace = workouts.contains { $0.kind == .race }
        // It can be a sign of being sick before anything is felt.
        if isRace, let rate = recovery?.score?.heartRate, rate.z <= config.recovery.veryBadZ {
            lines.append(
                "Your heart rate was far above normal last night. If you feel sick or have a fever, don't race."
            )
        }
        if wellbeing.daysIll > WellbeingLog.askDoctorAfterDays {
            lines.append("Ask a doctor before you train hard.")
        }
        if isRace || workouts.contains(where: { $0.kind == .long }) {
            lines.append(
                "Hot? Go early and slow down. Dizzy, confused or staggering: stop, cool off, get help.")
        }
        // More than two, and nobody reads them.
        return lines.isEmpty ? nil : Array(lines.prefix(2))
    }

    private var facts: Facts {
        var done: [WorkoutKind: Int] = [:]
        for kind in planner.done.byDay.values.joined() { done[kind, default: 0] += 1 }
        var facts = Facts(recovery: recovery, done: done, mix: planner.mix)
        if hasRuns || log.hasRun(from: day.adding(days: -27), through: day) {
            facts.running = Facts.Running(
                weekKm: log.weekKm(on: day), usualWeekKm: log.usualWeekKm(on: day),
                longestKm: log.longestKm(on: day), capKm: rules.runCapKm, ratio: rules.acwr)
        }
        return facts
    }

    private var rulesFired: [FiredRule] {
        hasRuns
            ? rules.fired
            : rules.fired.filter { ![.spacing, .distanceCap, .backFromBreak].contains($0.rule) }
    }

    private var missing: [MissingInput] {
        rules.missing.filter {
            switch $0 {
            case .longestRun: hasRuns
            case .recoveryScore, .hoursAsleep: hasRecovery
            default: true
            }
        }
    }

    private var confidence: Recommendation.Confidence {
        if age > config.plan.derivedMaxDays || log.from == nil { return .low }
        var doubts = age > config.plan.derivedOKDays ? 1 : 0
        for input in missing {
            switch input {
            // Feeling fine says as much as a score.
            case .recoveryScore: doubts += rules.missing.contains(.feel) ? 1 : 0
            case .training, .longestRun, .painCheckIn: doubts += 1
            case .hoursAsleep, .feel: break
            }
        }
        return doubts == 0 ? .high : doubts == 1 ? .medium : .low
    }
}

extension Config {
    /// With the week that a race asks for.
    fileprivate func with(_ targets: WeekTargets?) -> Config {
        guard let mix = targets?.mix else { return self }
        var config = self
        config.plan.mix = mix
        return config
    }
}

extension Limits {
    /// Not even a walk.
    fileprivate var allowsNothing: Bool { allowsNoRun && lift == .none && ride == .none && !allowsWalk }
}
