/// The way to a race from what is known on `history.through`: the verdict, and every week until then.
///
/// Only the phone runs this. `derive` does it for `history.race`. Call it with another goal to see
/// what that would come to.
public func racePlan(for goal: RaceGoal, _ history: History, config: Config) -> RacePlan {
    let (day, log) = (history.through, DayLog(history, config.training))
    let planner = RacePlanner(goal, on: day, log: log, pain: history.pain, config: config)
    var plan = planner.plan()
    planner.addWeeksNeeded(to: &plan)
    let health = history.wellbeing.status(on: day, training: log, config: config.pain)
    plan.offers = planner.offers(for: plan)
    plan.advice = planner.advice(for: plan, isIll: health.isIll || health.needsEasyDay)
    plan.prediction = planner.prediction(from: history.results)
    return plan
}

/// "Building up" in `docs/recommendation.md`, week by week.
struct RacePlanner {
    let goal: RaceGoal
    let day: LocalDate
    let log: DayLog
    let pain: [(record: PainRecord, status: PainStatus)]
    /// With the race's mix in place of the user's own.
    let config: Config
    let own: Config
    let mix: Mix
    let least: RaceLevel
    let good: RaceLevel
    /// Which build week this one is, from 1. Lighter weeks are counted by it.
    let firstIndex: Int
    let calendar: Calendar

    /// The weeks there are, this one included.
    struct Calendar {
        /// Before the build-up starts.
        var steady: Int
        var builds: Int
        /// Shares of the biggest week, race week last.
        var tapers: [Double]
        /// A race before Thursday has the taper in the weeks before it, and a few days more.
        var hasShortRaceWeek: Bool
        var count: Int { steady + builds + tapers.count }
    }

    init(_ goal: RaceGoal, on day: LocalDate, log: DayLog, pain: [PainRecord], config: Config) {
        self.goal = goal
        self.day = day
        self.log = log
        mix = goal.raceMix(config.plan.mix)
        own = config
        var config = config
        config.plan.mix = mix
        self.config = config
        self.pain = pain.map { ($0, $0.status(on: day, log: log, config: config)) }

        let need = config.race.need(km: goal.km, isTarget: goal.isTarget && !goal.riskAccepted)
        // Reached the way that runs get there.
        func rounded(_ level: RaceLevel) -> RaceLevel {
            RaceLevel(
                longKm: config.plan.unit.roundedDown(km: level.longKm, isGrowing: true), weekKm: level.weekKm)
        }
        least = rounded(need.least)
        good = rounded(need.good)

        let monday = day.weekStart
        let start = goal.firstMonday
        firstIndex = max(1, monday.days(since: start) / 7 + 1)
        let isEarly = goal.day.weekday < 4
        let lastTaper = goal.day.weekStart.adding(days: isEarly ? -7 : 0)
        let count = max(0, lastTaper.days(since: monday) / 7 + 1)
        let tapers = Array(config.race.taper(km: goal.km).suffix(count))
        let steady = min(max(0, start.days(since: monday) / 7), count - tapers.count)
        calendar = Calendar(
            steady: steady, builds: count - tapers.count - steady, tapers: tapers, hasShortRaceWeek: isEarly)
    }

    // MARK: The plan

    func plan() -> RacePlan {
        let (starts, start) = (starts, starts.asItIs)
        var plan = RacePlan(
            goal: goal, verdict: .onHold, weeks: [], reached: start.level, least: least, good: good,
            weeksLeft: calendar.count, heldBackBy: start.heldBackBy)
        guard !start.isOnHold else { return plan }

        plan.verdict = verdict(reached(build(calendar.builds, from: starts), start))

        let levels = build(calendar.builds, from: starts, isBestEffort: goal.riskAccepted)
        plan.reached = reached(levels, start)
        plan.weeks = self.weeks(levels, start)
        return plan
    }

    func addWeeksNeeded(to plan: inout RacePlan) {
        guard plan.verdict != .onHold else { return }
        let starts = starts
        let extra = calendar.steady + config.race.taper(km: goal.km).count
        func weeks(for need: RaceLevel) -> Int? {
            // Two years. Whoever isn't there by then never gets there with this many runs.
            (0...104).first { reached(build($0, from: starts), starts.asItIs).reaches(need) }
                .map { $0 + extra }
        }
        plan.weeksForLeast = weeks(for: least)
        plan.weeksForGood = weeks(for: good)
        if plan.verdict < .onTrack {
            let more = Starts(self, runs: mix.runs + 1)
            let better = verdict(reached(build(calendar.builds, from: more), more.asItIs))
            if better > plan.verdict { plan.withAnotherRun = better }
        }
    }

    func verdict(_ level: RaceLevel) -> RaceVerdict {
        level.reaches(good) ? .onTrack : level.reaches(least) ? .thin : .tooTight
    }

    /// With this many runs a week.
    struct Starts {
        let runs: Int
        let asItIs: RaceStart
        /// As if there were no sore spot.
        let healthy: RaceStart

        init(_ planner: RacePlanner, runs: Int) {
            self.runs = runs
            let (day, log, config) = (planner.day, planner.log, planner.config)
            func start(_ hurt: [(record: PainRecord, status: PainStatus)]) -> RaceStart {
                var start = RaceStart(
                    on: day, runs: runs, isFirst: planner.firstIndex == 1, log: log, config: config)
                for (record, status) in hurt { start.add(record, status, log: log, config: config) }
                if let week = log.runWalkStart(
                    on: day, pain: hurt.map(\.record), statuses: hurt.map(\.status), config: config)
                {
                    // With a sore spot each of them is done twice.
                    start.runWalkWeeks =
                        (config.plan.runWalkWeeks.count - week + 1) * (start.heldBackBy.isEmpty ? 1 : 2)
                }
                return start
            }
            healthy = start([])
            asItIs = planner.pain.isEmpty ? healthy : start(planner.pain)
        }
    }

    private var starts: Starts { Starts(self, runs: mix.runs) }

    // MARK: Week by week

    struct Built {
        var phase: RaceWeek.Phase
        var level: RaceLevel
        /// Growth goes on from here, and it counts as reached.
        var counts = false
    }

    /// The weeks before the taper.
    private func build(_ count: Int, from starts: Starts, isBestEffort: Bool = false) -> [Built] {
        let healthy = simulate(starts.healthy, count, runs: starts.runs, isBestEffort: isBestEffort)
        guard !pain.isEmpty else { return healthy }
        // Other weeks may be the lighter ones, but no week gets further than without the sore spot.
        var most = RaceLevel(longKm: 0, weekKm: 0)
        return zip(
            simulate(starts.asItIs, count, runs: starts.runs, isBestEffort: isBestEffort), healthy
        ).map { hurt, healthy in
            most = most.raised(to: healthy.level)
            var week = hurt
            week.level = week.level.capped(by: most)
            return week
        }
    }

    private func simulate(_ start: RaceStart, _ count: Int, runs: Int, isBestEffort: Bool) -> [Built] {
        let unit = config.plan.unit
        let startKm = config.plan.startRunMinutes / log.paceMinutes(on: day, config: config.plan)
        var level = start.level
        var weeks = Array(repeating: Built(phase: .steady, level: level), count: calendar.steady)
        for index in 0..<max(0, count) {
            var index = index
            if index < start.weeksOff {
                weeks.append(Built(phase: .steady, level: RaceLevel(longKm: 0, weekKm: 0)))
                continue
            }
            index -= start.weeksOff
            if let restart = start.restart {
                if index == 0 {
                    level = restart.capped(by: start.level)
                    level.longKm = unit.roundedDown(
                        km: min(level.longKm, level.weekKm * config.plan.longShareMax), isGrowing: true)
                    weeks.append(Built(phase: .build, level: level, counts: true))
                    continue
                }
                index -= 1
            }
            if index < start.weeksHeld {
                weeks.append(Built(phase: .steady, level: level, counts: true))
                continue
            }
            index -= start.weeksHeld
            if index < start.runWalkWeeks {
                level = RaceLevel(longKm: startKm, weekKm: startKm * Double(runs))
                weeks.append(Built(phase: .build, level: level))
                continue
            }
            let number = firstIndex + weeks.count - calendar.steady
            let isLast = weeks.count - calendar.steady == count - 1
            if number % start.cutbackEvery == 0, !isLast {
                let light = RaceLevel(
                    longKm: unit.roundedDown(
                        km: level.longKm * config.race.cutbackLongShare, isGrowing: true),
                    weekKm: level.weekKm * config.race.cutbackWeekShare)
                weeks.append(Built(phase: .cutback, level: light))
                continue
            }
            level = grown(level, start, runs: runs, isBestEffort: isBestEffort)
            weeks.append(Built(phase: .build, level: level, counts: true))
        }
        return weeks
    }

    private func grown(_ level: RaceLevel, _ start: RaceStart, runs: Int, isBestEffort: Bool) -> RaceLevel {
        let plan = config.plan
        var most = good.raised(to: level)
        var next = RaceLevel(
            longKm: level.longKm * (1 + (start.step ?? plan.weekStep)),
            weekKm: start.step.map { level.weekKm * (1 + $0) }
                ?? max(level.weekKm * (1 + plan.weekStep), level.weekKm + plan.weekStepKm))
        if let old = start.old {
            next = next.raised(to: level.scaled(1 + start.returnStep).capped(by: old))
            most = most.raised(to: old)
        }
        if isBestEffort, start.heldBackBy.isEmpty {
            next.longKm = level.longKm * (1 + config.training.runStepRiskAccepted)
        }
        next.longKm = max(next.longKm, config.training.runCapFloorKm)
        next = next.capped(by: most)
        if runs > 1 { next.longKm = min(next.longKm, next.weekKm * plan.longShareMax) }
        // The runs can't go further than they are rounded to. What is over the longest run stays.
        next.longKm = plan.unit.roundedDown(km: next.longKm, isGrowing: true)
        next.weekKm = min(next.weekKm, Double(max(1, runs)) * next.longKm)
        return next
    }

    /// What the weeks before the taper come to, or what there is when none of them is left.
    private func reached(_ weeks: [Built], _ start: RaceStart) -> RaceLevel {
        var best = RaceLevel(longKm: 0, weekKm: 0)
        if start.weeksOff == 0, start.restart == nil, start.runWalkWeeks == 0 {
            best = calendar.builds > 0 ? start.level : start.peak
        }
        return weeks.filter(\.counts).reduce(best) { $0.raised(to: $1.level) }
    }

    // MARK: The weeks as they are shown and planned

    private func weeks(_ levels: [Built], _ start: RaceStart) -> [RaceWeek] {
        let monday = day.weekStart
        let peak = reached(levels, start)
        var weeks: [RaceWeek] = []
        func add(_ phase: RaceWeek.Phase, _ level: RaceLevel, days: Int = 7) {
            let index = weeks.count
            var level = level
            if index < start.weeksOff { level = RaceLevel(longKm: 0, weekKm: 0) }
            if index == 0, let most = start.mostThisWeekKm, level.weekKm > most {
                level = RaceLevel(longKm: min(level.longKm, most * config.plan.longShareMax), weekKm: most)
            }
            weeks.append(
                RaceWeek(
                    start: monday.adding(days: 7 * index), phase: phase, weekKm: level.weekKm,
                    longKm: level.longKm,
                    mix: mix(phase, level, number: firstIndex + index - calendar.steady, start, days: days)))
        }
        for week in levels { add(week.phase, week.level) }
        for (index, share) in calendar.tapers.enumerated() {
            let isRaceWeek = index == calendar.tapers.count - 1 && !calendar.hasShortRaceWeek
            var level = peak.scaled(share)
            level.longKm = config.plan.unit.roundedDown(
                km: min(level.longKm, level.weekKm * config.plan.longShareMax), isGrowing: true)
            if isRaceWeek { level.longKm = 0 }
            add(isRaceWeek ? .race : .taper, level)
        }
        if calendar.hasShortRaceWeek {
            let days = goal.day.weekday - 1
            let share = (config.race.taper(km: goal.km).last ?? 1) * Double(days) / 7
            add(.race, RaceLevel(longKm: 0, weekKm: peak.weekKm * share), days: days)
        }
        return weeks
    }

    /// The race's week as one of its weeks has it: with or without a quality run, and in race week
    /// with the race in place of the long run.
    private func mix(
        _ phase: RaceWeek.Phase, _ level: RaceLevel, number: Int, _ start: RaceStart, days: Int
    ) -> Mix {
        var mix = mix
        if phase == .race {
            if mix.long > 0 { mix.long -= 1 } else if mix.easy > 0 { mix.easy -= 1 }
            // Two days are too few for more than one run before the race.
            if days < 3 { (mix.quality, mix.easy) = (0, min(days, 1)) }
        }
        let isEasy =
            goal.riskAccepted || number - firstIndex < start.easyWeeks
            || level.weekKm < start.qualityFromWeekKm
            || (!goal.isTarget && (number <= config.race.finishQualityAfterWeeks || phase == .cutback))
        let hasRoomForTwo =
            goal.isTarget && phase == .build && mix.runs >= config.race.secondQualityRuns
            && level.weekKm >= config.race.secondQualityWeekKm
        let most = isEasy ? 0 : hasRoomForTwo ? 2 : 1
        if mix.quality > most {
            mix.easy += mix.quality - most
            mix.quality = most
        }
        return mix
    }
}
