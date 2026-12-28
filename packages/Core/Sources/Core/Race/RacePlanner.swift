/// The way to a race from what is known on `history.through`: the verdict, and every week until then.
///
/// Only the phone runs this. `derive` does it for `history.race`. Call it with another goal to see
/// what that would come to.
///
/// Ask `goal.refusal` first. A race that is too long has no weeks and no offers.
public func racePlan(for goal: RaceGoal, _ history: History, config: Config) -> RacePlan {
    let (day, log) = (history.through, DayLog(history, config.training))
    let planner = RacePlanner(goal, on: day, log: log, pain: history.pain, config: config)
    var plan = planner.plan()
    guard goal.refusal == nil else { return plan }
    planner.addWeeksNeeded(to: &plan)
    let health = history.wellbeing.status(on: day, training: log, config: config.pain)
    plan.offers = planner.offers(for: plan)
    plan.advice = planner.advice(
        for: plan, isIll: health.isIll || health.needsEasyDay, isEasyOnly: health.isEasyOnly)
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
    /// Minutes a km.
    let pace: Double
    let rooms: RaceRooms
    /// What a normal week on the way holds.
    let room: RaceRoom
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

    /// - Parameter rooms: From the planner of another goal, for the same day and settings.
    init(
        _ goal: RaceGoal, on day: LocalDate, log: DayLog, pain: [PainRecord], config: Config,
        rooms: RaceRooms? = nil
    ) {
        self.goal = goal
        self.day = day
        self.log = log
        mix = goal.raceMix(config.plan.mix)
        own = config
        var config = config
        config.plan.mix = mix
        self.config = config
        pace = log.paceMinutes(on: day, config: config.plan)
        self.rooms = rooms ?? RaceRooms(on: day, pace: pace, config: config)
        room = Self.room(for: mix, goal, self.rooms)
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

    /// Someone who only wants to finish has an easy run in place of a hard one for most of the way.
    private static func room(for mix: Mix, _ goal: RaceGoal, _ rooms: RaceRooms) -> RaceRoom {
        let isTarget = goal.isTarget && !goal.riskAccepted
        var mix = mix
        if !isTarget {
            mix.easy += mix.quality
            mix.quality = 0
        }
        return rooms.room(for: mix, isTarget: isTarget)
    }

    // MARK: The plan

    func plan() -> RacePlan {
        let (starts, start) = (starts, starts.asItIs)
        var plan = RacePlan(
            goal: goal, verdict: .onHold, weeks: [], reached: start.level, least: least, good: good,
            weeksLeft: calendar.count, heldBackBy: start.heldBackBy, runsAWeek: room.runs,
            runsLeftOut: mix.runs - room.runs, limit: room.limit)
        guard !start.isOnHold else { return plan }
        guard goal.refusal == nil else {
            plan.verdict = .tooTight
            return plan
        }

        let normal = build(calendar.builds, from: starts)
        plan.verdict = verdict(normal, start, by: goal.day)
        if !hasHealed(normal, start, by: goal.day) { plan.healingBone = start.healing?.area }
        if isBreakTooLate(start, builds: calendar.builds) { plan.lateBreakDays = start.breakDays }

        let levels = build(calendar.builds, from: starts, isBestEffort: goal.riskAccepted)
        plan.reached = reached(levels, start)
        plan.weeks = self.weeks(levels, start)
        return plan
    }

    func addWeeksNeeded(to plan: inout RacePlan) {
        guard plan.verdict != .onHold else { return }
        let starts = starts
        let extra = calendar.steady + config.race.taper(km: goal.km).count
        // Two years. Whoever isn't there by then never gets there with this many runs. Nobody knows how
        // long a bone takes, so then there is no date to promise.
        for count in 0...104 where plan.weeksForGood == nil && starts.asItIs.healing == nil {
            let day = goal.day.adding(days: 7 * (count + extra - calendar.count))
            let verdict = verdict(build(count, from: starts), starts.asItIs, by: day)
            if verdict >= .thin, plan.weeksForLeast == nil { plan.weeksForLeast = count + extra }
            if verdict == .onTrack { plan.weeksForGood = count + extra }
        }
        if plan.verdict < .onTrack {
            var mix = mix
            mix.easy += 1
            let room = Self.room(for: mix, goal, rooms)
            guard room.runs > self.room.runs else { return }
            let more = Starts(self, room, mix)
            let better = verdict(build(calendar.builds, from: more), more.asItIs, by: goal.day)
            if better > plan.verdict { plan.withAnotherRun = better }
        }
    }

    /// - Parameter weeks: From `build`, up to the taper.
    private func verdict(_ weeks: [Built], _ start: RaceStart, by day: LocalDate) -> RaceVerdict {
        let builds = weeks.count - calendar.steady
        if isBreakTooLate(start, builds: builds) { return .tooTight }
        let level = reached(weeks, start)
        var verdict: RaceVerdict = level.reaches(good) ? .onTrack : level.reaches(least) ? .thin : .tooTight
        // What was run before a break still counts, but it isn't as if there had been none.
        if start.breakDays > 0, builds <= 1 || !built(weeks, start).reaches(good) {
            verdict = min(verdict, .thin)
        }
        if start.healing != nil {
            verdict = min(verdict, hasHealed(weeks, start, by: day) ? .thin : .tooTight)
        }
        return verdict
    }

    private func isBreakTooLate(_ start: RaceStart, builds: Int) -> Bool {
        builds <= 1 && start.breakDays >= config.race.lateBreakDays
    }

    /// Whether a healing bone can have closed by then: after 14 good days, with half of the old week back.
    private func hasHealed(_ weeks: [Built], _ start: RaceStart, by day: LocalDate) -> Bool {
        guard let healing = start.healing else { return true }
        let half = start.qualityFromWeekKm - 1e-6
        return healing.until <= day
            && ((start.restart == nil && start.level.weekKm >= half)
                || weeks.contains { $0.counts && $0.level.weekKm >= half })
    }

    /// With the runs that a week holds.
    struct Starts {
        /// What the race makes of the user's week, whether or not it fits, and what does.
        let mix: Mix
        let room: RaceRoom
        let asItIs: RaceStart
        /// As if there were no sore spot.
        let healthy: RaceStart

        init(_ planner: RacePlanner, _ room: RaceRoom, _ mix: Mix) {
            (self.room, self.mix) = (room, mix)
            let (day, log, config) = (planner.day, planner.log, planner.config)
            func start(_ hurt: [(record: PainRecord, status: PainStatus)]) -> RaceStart {
                var start = RaceStart(
                    on: day, room: room, isFirst: planner.firstIndex == 1, log: log, config: config)
                for (record, status) in hurt { start.add(record, status, log: log, config: config) }
                if let week = log.runWalkStart(
                    on: day, pain: hurt.map(\.record), statuses: hurt.map(\.status), config: config)
                {
                    // With a sore spot each of them is done twice.
                    start.runWalkWeeks =
                        (config.plan.runWalkWeeks.count - week + 1) * (start.heldBackBy.isEmpty ? 1 : 2)
                }
                start.level =
                    planner.week(
                        .build, start.level, at: planner.calendar.steady, of: planner.calendar.builds, start,
                        mix
                    ).level
                return start
            }
            healthy = start([])
            asItIs = planner.pain.isEmpty ? healthy : start(planner.pain)
        }
    }

    private var starts: Starts { Starts(self, room, mix) }

    // MARK: Week by week

    /// A week on the way: its runs, what its quality run is, and what is left of `level` with them. A
    /// quality run is as long as its session, whatever the long run is.
    ///
    /// - Parameters:
    ///   - index: Counted from this week.
    ///   - builds: Weeks from the start of the build-up to the taper.
    ///   - own: The race's mix, before the phase changes it.
    private func week(
        _ phase: RaceWeek.Phase, _ level: RaceLevel, at index: Int, of builds: Int, _ start: RaceStart,
        _ own: Mix, days: Int = 7
    ) -> (level: RaceLevel, mix: Mix, quality: QualitySession?) {
        let isTarget = goal.isTarget && !goal.riskAccepted
        var mix = mix(own, phase, level, number: firstIndex + index - calendar.steady, start, days: days)
        func fit(_ mix: Mix) -> (level: RaceLevel, mix: Mix, quality: QualitySession?) {
            let room = rooms.room(for: mix, isTarget: isTarget)
            let session =
                room.mix.quality > 0 ? quality(phase, left: calendar.steady + builds - index) : nil
            // Race week has no long run, and easy weeks after a race have their own distance.
            guard phase != .race, phase != .recover else { return (level, room.mix, session) }
            var sessions = Array(repeating: QualitySession.light, count: room.mix.quality)
            if let session { sessions[0] = session }
            let sizes = sessions.map { rooms.sizes(of: $0, isTarget: isTarget) }
            let held = room.held(level, sessions: sizes)
            return (held, room.mix, sizes.first.map { room.session($0, in: held) })
        }
        let week = fit(mix)
        guard !goal.isTarget, week.quality != nil, phase != .race else { return week }
        // Whoever only wants to finish needs the distance more. Rounding aside.
        (mix.easy, mix.quality) = (mix.easy + mix.quality, 0)
        let easy = fit(mix)
        return week.level.reaches(easy.level.scaled(0.98)) ? week : easy
    }

    struct Built {
        var phase: RaceWeek.Phase
        var level: RaceLevel
        /// Growth goes on from here, and it counts as reached.
        var counts = false
    }

    /// The weeks before the taper.
    private func build(_ count: Int, from starts: Starts, isBestEffort: Bool = false) -> [Built] {
        let healthy = simulate(starts.healthy, count, starts, isBestEffort: isBestEffort)
        guard !pain.isEmpty else { return healthy }
        // Other weeks may be the lighter ones, but no week gets further than without the sore spot.
        var most = RaceLevel(longKm: 0, weekKm: 0)
        return zip(
            simulate(starts.asItIs, count, starts, isBestEffort: isBestEffort), healthy
        ).map { hurt, healthy in
            most = most.raised(to: healthy.level)
            var week = hurt
            week.level = week.level.capped(by: most)
            return week
        }
    }

    private func simulate(
        _ start: RaceStart, _ count: Int, _ starts: Starts, isBestEffort: Bool
    ) -> [Built] {
        let room = starts.room
        let unit = config.plan.unit
        let startKm = config.plan.startRunMinutes / pace
        var level = start.level
        var weeks = (0..<calendar.steady).map { index in
            start.recoverWeeks[index].map { Built(phase: .recover, level: $0) }
                ?? Built(phase: .steady, level: level)
        }
        var (restart, held, runWalk) = (start.restart, start.weeksHeld, start.runWalkWeeks)
        /// With the quality run of that week. Short days leave less beside the long run, and then that is
        /// shorter too, to stay inside its share of what is left.
        func fitted(_ level: RaceLevel) -> RaceLevel {
            var level = level
            while true {
                let left = week(.build, level, at: weeks.count, of: count, start, starts.mix).level
                level = left
                level.longKm = min(
                    left.longKm,
                    unit.roundedDown(
                        km: room.mostLongKm(beside: left.weekKm - left.longKm), isGrowing: true))
                if level == left { return left }
            }
        }
        /// The cap on a single run knows the last 30 days only, so after a break or easy weeks it is lower.
        /// A sore spot has its own way back.
        func mostKm() -> Double {
            guard start.heldBackBy.isEmpty else { return .infinity }
            let sunday = day.weekStart.adding(days: 7 * weeks.count + 6)
            let known = max(
                log.knownLongKm(on: sunday, before: day.weekStart),
                weeks.suffix(4).map(\.level.longKm).max() ?? 0)
            let step = isBestEffort ? config.training.runStepRiskAccepted : config.training.runStep
            return max(known * (1 + step), config.training.runCapFloorKm)
        }
        for index in 0..<max(0, count) {
            if index < start.weeksOff {
                weeks.append(Built(phase: .steady, level: RaceLevel(longKm: 0, weekKm: 0)))
                continue
            }
            if let easy = start.recoverWeeks[weeks.count] {
                weeks.append(Built(phase: .recover, level: easy))
                continue
            }
            if let back = restart {
                restart = nil
                level = back.capped(by: start.level)
                level.longKm = unit.roundedDown(
                    km: min(level.longKm, room.mostLongKm(ofWeek: level.weekKm), mostKm()), isGrowing: true)
                level = fitted(level)
                weeks.append(Built(phase: .build, level: level, counts: true))
                continue
            }
            if held > 0 {
                held -= 1
                weeks.append(Built(phase: .steady, level: level, counts: true))
                continue
            }
            if runWalk > 0 {
                runWalk -= 1
                level = RaceLevel(longKm: startKm, weekKm: startKm * Double(room.runs))
                weeks.append(Built(phase: .build, level: level))
                continue
            }
            let number = firstIndex + weeks.count - calendar.steady
            let isLast = weeks.count - calendar.steady == count - 1
            if number % start.cutbackEvery == 0, !isLast, weeks.count >= start.firstCutback {
                let light = RaceLevel(
                    longKm: unit.roundedDown(
                        km: level.longKm * config.race.cutbackLongShare, isGrowing: true),
                    weekKm: level.weekKm * config.race.cutbackWeekShare)
                weeks.append(Built(phase: .cutback, level: light))
                continue
            }
            level = fitted(grown(level, start, room, mostKm: mostKm(), isBestEffort: isBestEffort))
            weeks.append(Built(phase: .build, level: level, counts: true))
        }
        return weeks
    }

    private func grown(
        _ level: RaceLevel, _ start: RaceStart, _ room: RaceRoom, mostKm: Double, isBestEffort: Bool
    ) -> RaceLevel {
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
        next.longKm = min(next.longKm, mostKm)
        // A single run grows as a long run does.
        if room.runs == 1 { next.weekKm = next.longKm }
        next.longKm = min(next.longKm, room.mostLongKm(ofWeek: next.weekKm))
        // The runs can't go further than they are rounded to. What is over the longest run stays.
        next.longKm = plan.unit.roundedDown(km: next.longKm, isGrowing: true)
        return next
    }

    /// What counts by race day. That is also what was run before a short break.
    private func reached(_ weeks: [Built], _ start: RaceStart) -> RaceLevel {
        let built = built(weeks, start)
        let isShort = (1..<config.race.lateBreakDays).contains(start.breakDays)
        return isShort && start.runWalkWeeks == 0 ? built.raised(to: start.peak) : built
    }

    /// What the weeks before the taper come to, or what there is when none of them is left.
    private func built(_ weeks: [Built], _ start: RaceStart) -> RaceLevel {
        var best = RaceLevel(longKm: 0, weekKm: 0)
        if weeks.count == calendar.steady {
            // What was run was run, also when a break or a sore spot takes some of the taper.
            if start.runWalkWeeks == 0 { best = start.peak }
        } else if start.weeksOff == 0, start.restart == nil, start.runWalkWeeks == 0 {
            best = start.level
        }
        return weeks.filter(\.counts).reduce(best) { $0.raised(to: $1.level) }
    }

    // MARK: The weeks as they are shown and planned

    private func weeks(_ levels: [Built], _ start: RaceStart) -> [RaceWeek] {
        let monday = day.weekStart
        let peak = built(levels, start).scaled(calendar.builds == 0 ? start.breakShare : 1)
        var weeks: [RaceWeek] = []
        func add(_ phase: RaceWeek.Phase, _ level: RaceLevel, days: Int = 7) {
            let index = weeks.count
            var (phase, level) = (phase, level.capped(by: room.most))
            if phase == .taper, let easy = start.recoverWeeks[index] {
                (phase, level) = (.recover, easy.capped(by: level))
            }
            if index < start.weeksOff { level = RaceLevel(longKm: 0, weekKm: 0) }
            if index == 0, let most = start.mostThisWeekKm, level.weekKm > most {
                level = RaceLevel(longKm: min(level.longKm, room.mostLongKm(ofWeek: most)), weekKm: most)
            }
            let made = week(phase, level, at: index, of: calendar.builds, start, mix, days: days)
            // Easy runs of a lighter week are cut like the week, and only a long run by more.
            if made.mix.long > 0 || made.mix.runs == 1 { level = made.level }
            weeks.append(
                RaceWeek(
                    start: monday.adding(days: 7 * index), phase: phase, weekKm: level.weekKm,
                    longKm: level.longKm, mix: made.mix, quality: made.quality,
                    endsAtRacePace: made.mix.long > 0
                        && endsAtRacePace(phase, left: calendar.steady + calendar.builds - index)))
        }
        for week in levels { add(week.phase, week.level) }
        for (index, share) in calendar.tapers.enumerated() {
            let isRaceWeek = index == calendar.tapers.count - 1 && !calendar.hasShortRaceWeek
            var level = peak.scaled(share)
            level.longKm = config.plan.unit.roundedDown(
                km: min(level.longKm, room.mostLongKm(ofWeek: level.weekKm)), isGrowing: true)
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
        _ own: Mix, _ phase: RaceWeek.Phase, _ level: RaceLevel, number: Int, _ start: RaceStart, days: Int
    ) -> Mix {
        var mix = own
        if phase == .recover {
            (mix.easy, mix.long, mix.quality) = (min(6, mix.runs), 0, 0)
            return mix
        }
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
