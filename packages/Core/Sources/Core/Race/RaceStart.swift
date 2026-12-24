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
    var heldBackBy: [BodyArea] = []

    /// - Parameter isFirst: The build-up starts this week, from the usual week.
    init(on day: LocalDate, runs: Int, isFirst: Bool, log: DayLog, config: Config) {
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

        if let gap = log.lastBreak(on: day, config.training), let match = gap.match, let run = gap.lastRun,
            let back = config.training.weekKm(match.share, of: log.baseKm(on: run))
        {
            // Now, or just before the first runs back.
            old = RaceLevel(
                longKm: log.longestKm(on: run) ?? long, weekKm: log.baseKm(on: run) ?? back)
            restart = RaceLevel(longKm: old!.longKm * match.share, weekKm: back)
            returnStep = config.pain.returnStep
        } else if let back = log.weekAfterBreak(on: monday, config: config.training),
            let oldKm = back.oldKm, config.training.isUsualWeek(oldKm)
        {
            let since = log.level(from: back.first, before: monday)
            if since.weekKm < oldKm {
                old = RaceLevel(
                    longKm: log.longestKm(on: back.first.adding(days: -1)) ?? long, weekKm: oldKm)
                level = since.capped(by: level)
                returnStep = config.pain.returnStep
            }
        }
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
        if status.state == .stop || (status.tissue == .boneStress && status.state == .worse) {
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
        }
    }
}

extension DayLog {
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
