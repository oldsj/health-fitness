/// Where a build-up starts from, and what a break or a sore spot does to it: "Falling behind" and
/// "An open injury changes the simulation" in `docs/recommendation.md`.
///
/// Distances are the ones that were run, up to last Sunday, so that a week keeps its plan from
/// Monday on. A sore spot and a break count as they are today.
struct RaceStart {
    /// What the next week builds on.
    var level: RaceLevel
    /// The most that was run in one of the last weeks, for a taper that has begun.
    var peak: RaceLevel
    /// What a break leaves of the taper, 1 without one, and how many days it was.
    var breakShare = 1.0
    var breakDays = 0
    /// Weeks with nothing but easy runs after another race, counted from this one, and what is left of
    /// the usual week in each.
    var recoverWeeks: [Int: RaceLevel] = [:]
    /// The first week that may be a lighter one: not right after those.
    var firstCutback = 0
    /// Weeks without a run.
    var weeksOff = 0
    /// The first week with runs, as it is. Growth goes on from there.
    var restart: RaceLevel?
    /// Weeks that stay at `level`.
    var weeksHeld = 0
    /// Weeks of the run-walk start that are left.
    var runWalkWeeks = 0
    /// On the way back to this, by `returnStep`. Then by the normal step.
    var old: RaceLevel?
    var returnStep = 1.0
    /// With a sore spot. `nil` is the normal step.
    var step: Double?
    var cutbackEvery: Int
    /// Weeks without a quality run, and the week from which one is fine again.
    var easyWeeks = 0
    var qualityFromWeekKm = 0.0
    /// What this week may come to, whatever the plan says.
    var mostThisWeekKm: Double?
    var isOnHold = false
    /// A healing bone rules out a race until it has closed: not before this day, and not before a week
    /// of `qualityFromWeekKm`.
    var healing: (area: BodyArea, until: LocalDate)?
    var heldBackBy: [BodyArea] = []

    /// - Parameter isFirst: The build-up starts this week, from the usual week.
    init(on day: LocalDate, room: RaceRoom, isFirst: Bool, log: DayLog, config: Config) {
        let runs = room.runs
        let monday = day.weekStart
        let sunday = monday.adding(days: -1)
        let startKm = config.plan.startRunMinutes / log.paceMinutes(on: day, config: config.plan)
        cutbackEvery = config.race.cutbackEvery

        let long = log.longestKm(on: sunday) ?? startKm
        let last = [1, 2].compactMap { log.calendarWeekKm($0, before: monday) }.max()
        let usual = log.baseKm(on: sunday)
        var week = (isFirst ? usual : last) ?? usual ?? 0
        if !config.training.isUsualWeek(week) {
            week = max(Double(runs) * startKm, long / config.plan.longShareMax)
        }
        level = RaceLevel(longKm: long, weekKm: min(week, Double(runs) * long))
        peak = RaceLevel(
            longKm: long,
            weekKm: max(week, (1...4).compactMap { log.calendarWeekKm($0, before: monday) }.max() ?? 0))

        // Judged by the calendar week, so that the plan is the same from Monday to Sunday. The first week
        // back is the one that has most of its first 7 days.
        if let gap = log.breakInRunning(on: day, config: config.training),
            let usual = log.baseKm(on: gap.lastRun),
            let shareKm = config.training.weekKm(gap.share, of: usual)
        {
            let before = RaceLevel(longKm: log.longestKm(on: gap.lastRun) ?? long, weekKm: usual)
            let first = RaceLevel(longKm: before.longKm * gap.share, weekKm: shareKm)
            let since = log.level(from: gap.back, before: monday)
            if monday.days(since: gap.back) < 4 {
                old = before
                restart = first
                // A day or two of running say nothing.
                level = level.raised(to: first)
            } else if monday.days(since: gap.back) < 7 {
                old = before
                level = since.raised(to: first)
            } else if since.weekKm < usual {
                old = before
                level = since.capped(by: level)
            }
            if old != nil { returnStep = config.pain.returnStep }
            if monday.days(since: gap.back) <= 14 { (breakShare, breakDays) = (gap.share, gap.days) }
        }
        recover(on: day, runs: runs, log: log, config: config)
    }

    /// After another race: easy weeks first, then back up to the week before it. What was run in the easy
    /// weeks says nothing about what the user can do.
    private mutating func recover(on day: LocalDate, runs: Int, log: DayLog, config: Config) {
        let monday = day.weekStart
        guard let race = log.days.last(where: { $0.raceKm > 0 && $0.day < day }),
            let rule = config.training.raceRecovery(km: race.raceKm),
            let usual = log.baseKm(on: race.day.adding(days: -1)), config.training.isUsualWeek(usual)
        else { return }
        // Whole weeks after the race. With an easy Saturday there is no room for a long run.
        let lastEasy = race.day.adding(days: rule.easyUntilDay)
        let after = race.day.weekStart.adding(days: 7)
        let easy = (0..<6).map { after.adding(days: 7 * $0) }.filter { $0.adding(days: 5) <= lastEasy }
        guard let next = easy.last?.adding(days: 7) else { return }
        firstCutback = next.days(since: monday) / 7 + 2

        let easyKm = config.plan.unit.roundedDown(
            km: min(
                usual * config.race.recoverWeekShare / Double(max(1, runs)),
                config.plan.noLongMaxMinutes / log.paceMinutes(on: day, config: config.plan)), isGrowing: true
        )
        let week = easyKm * Double(runs)
        for start in easy where start >= monday {
            let days = (0..<7).count { start.adding(days: $0).days(since: race.day) > rule.restDays }
            let km = week * Double(days) / 7
            recoverWeeks[start.days(since: monday) / 7] = RaceLevel(longKm: min(km, easyKm), weekKm: km)
        }
        // After a break the way back starts from there. And later on it is clear what was run since.
        guard old == nil, monday.days(since: next) < 21 else { return }
        // What is left of the time before the race when growth goes on.
        let weeks = (1...4).filter { monday.adding(days: -7 * $0) >= after }
        let reached = RaceLevel(
            longKm: max(easyKm, log.knownLongKm(on: next.adding(days: 6), before: monday)),
            weekKm: max(week, weeks.compactMap { log.calendarWeekKm($0, before: monday) }.max() ?? 0))
        peak = reached
        guard next >= monday else { return }
        level = reached
        old = RaceLevel(longKm: reached.longKm, weekKm: usual)
        returnStep = config.pain.returnStep
    }

    /// The strictest of all sore spots. One more never makes the way shorter.
    mutating func add(_ record: PainRecord, _ status: PainStatus, log: DayLog, config: Config) {
        let day = status.day
        guard status.area.affectsRunning else { return }
        if status.state == .resolved {
            if day.days(since: status.since) <= 7 * config.race.injuredWeeks {
                cutbackEvery = min(cutbackEvery, config.race.cutbackEveryInjured)
            }
            return
        }
        cutbackEvery = min(cutbackEvery, config.race.cutbackEveryInjured)
        if !heldBackBy.contains(status.area) { heldBackBy.append(status.area) }
        if status.stopsRacePlan {
            isOnHold = true
            return
        }
        let (race, pain) = (config.race, config.pain)
        let issue = record.issue
        let before = RaceLevel(
            longKm: issue.before.longestKm.flatMap { $0 > 0 ? $0 : nil } ?? level.longKm,
            weekKm: issue.before.usualWeekKm.flatMap { config.training.isUsualWeek($0) ? $0 : nil }
                ?? level.weekKm)
        let isBone = status.tissue == .boneEdge || status.tissue == .boneStress
        let share: Double =
            switch status.tissue {
            case .boneStress: pain.boneStressWeekShare
            case .boneEdge: pain.boneEdgeWeekShare
            default: issue.strainedOn != nil ? race.strainShare : race.worseShare
            }
        func comeBack(to level: RaceLevel) {
            old = old.map { $0.capped(by: before) } ?? before
            returnStep = min(returnStep, isBone ? pain.boneReturnStep : pain.returnStep)
            restart = restart.map { $0.capped(by: level) } ?? level
            peak = peak.capped(by: level)
        }
        /// What was run since the spot let them, but at least the share it starts again with.
        func since(_ first: LocalDate) -> RaceLevel {
            log.level(from: first, before: day.weekStart).raised(to: before.scaled(share))
        }
        if isBone { step = min(step ?? pain.step, pain.step) }
        if let most = status.laterLimits.maxWeekKm { mostThisWeekKm = min(mostThisWeekKm ?? most, most) }

        // The day after the last time it was `worse`.
        let changes = record.changes(through: day, log: log, config: config)
        let resumed = changes.lastIndex { $0.state >= .worse }.flatMap {
            $0 + 1 < changes.count ? changes[$0 + 1].day : nil
        }
        switch status.state {
        case .worse:
            weeksOff = max(weeksOff, race.worseHoldWeeks)
            comeBack(to: before.scaled(share))
            if isBone { easyWeeks = max(easyWeeks, race.worseHoldWeeks + race.boneEdgeEasyWeeks) }
        case .watch where isBone:
            comeBack(to: since(resumed ?? issue.openedOn))
            if status.tissue == .boneEdge { easyWeeks = max(easyWeeks, race.boneEdgeEasyWeeks) }
        case .watch, .managed:
            step = min(step ?? pain.step, pain.step)
            let isHeld = issue.alreadyHad != nil && status.laterLimits.weekStep == 0
            if let resumed {
                old = old.map { $0.capped(by: before) } ?? before
                returnStep = min(returnStep, isBone ? pain.boneReturnStep : pain.returnStep)
                level = level.capped(by: since(resumed))
            } else if isBone, !isHeld, issue.alreadyHad == nil {
                old = old.map { $0.capped(by: before) } ?? before
                returnStep = min(returnStep, pain.boneReturnStep)
                level = level.capped(by: since(issue.openedOn))
            } else if isHeld {
                level = level.capped(
                    by: RaceLevel(
                        longKm: issue.before.longestKm ?? level.longKm,
                        weekKm: issue.before.twoWeekAverageKm ?? level.weekKm))
            }
            if isHeld || status.state == .watch { weeksHeld = max(weeksHeld, 1) }
        case .resolved, .stop: break
        }
        if status.tissue == .boneStress {
            qualityFromWeekKm = max(qualityFromWeekKm, before.weekKm * pain.boneStressQualityShare)
            // The 14 days start again when it was worse, and when someone cleared it.
            let cleared = changes.last { $0.cause == .clearedByVisit }?.day
            let start = max(issue.openedOn, resumed ?? issue.openedOn, cleared ?? issue.openedOn)
            var until = start.adding(days: pain.resolvedAfterDays)
            if !config.training.isUsualWeek(issue.before.usualWeekKm) {
                // Without a week to come back to, it has to go well for longer.
                let managed = status.state == .managed ? status.since : day
                until = max(until, managed.adding(days: pain.boneEdgeQualityAfterDays))
            }
            until = max(until, day.adding(days: 1), healing?.until ?? until)
            healing = (status.area, until)
        }
    }
}

extension PainStatus {
    /// No race plan and no advice about dates until it's cleared.
    var stopsRacePlan: Bool {
        area.affectsRunning && (state == .stop || (tissue == .boneStress && state == .worse))
    }
}

extension DayLog {
    /// The last break and the first run after it, or `day` while it goes on, with its length and what it
    /// leaves of the usual week. The rest days that a race asks for are none.
    func breakInRunning(
        on day: LocalDate, config: TrainingConfig
    ) -> (lastRun: LocalDate, back: LocalDate, days: Int, share: Double)? {
        var ends = days.filter { $0.runs > 0 && $0.day <= day }.map(\.day)
        if ends.last != day { ends.append(day) }
        return zip(ends, ends.dropFirst()).reversed().lazy.compactMap { run, back in
            let race = self[run]?.raceKm ?? 0
            let rest = race > 0 ? config.raceRecovery(km: race)?.restDays ?? 0 : 0
            let off = back.days(since: run) - 1 - rest
            return config.breakRule(daysOff: off).map { (run, back, off, $0.share) }
        }.first
    }

    /// What the cap on a single run will still know on `day` of the runs before `monday`.
    func knownLongKm(on day: LocalDate, before monday: LocalDate) -> Double {
        let runs = days.filter { $0.day < monday && day.days(since: $0.day) < 30 }.map(\.longestRunKm)
        return max(runs.max() ?? 0, statedKm(on: day) ?? 0)
    }

    /// The running of a whole calendar week, race days left out. 1 is the last one before `monday`.
    func calendarWeekKm(_ weeksAgo: Int, before monday: LocalDate) -> Double? {
        let first = monday.adding(days: -7 * weeksAgo)
        let last = first.adding(days: 6)
        return isKnown(first) && isKnown(last) ? km(from: first, through: last, races: false) : nil
    }

    /// The bigger of the last two weeks and the longest run, counting only from `first` on.
    func level(from first: LocalDate, before monday: LocalDate) -> RaceLevel {
        let weeks = [1, 2].map { ago in
            let start = monday.adding(days: -7 * ago)
            return km(from: max(first, start), through: start.adding(days: 6), races: false)
        }
        let long = days.filter { first <= $0.day && $0.day < monday }.map(\.longestRunKm).max()
        return RaceLevel(longKm: long ?? 0, weekKm: weeks.max() ?? 0)
    }
}
