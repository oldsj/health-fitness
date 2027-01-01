/// What an open issue means today.
public struct PainStatus: Hashable, Codable, Sendable {
    /// Things to say once. They never block anything.
    public enum Suggestion: Hashable, Codable, Sendable {
        /// "Still there after 6 weeks. Worth having someone look at it." The count goes up by one
        /// every 6 weeks, so a new count means saying it again.
        case stillThere(count: Int)
        /// Groin or deep hip pain for more than a week.
        case groinOrDeepHip
        case suddenStrain
    }

    public let issueID: String
    public let area: BodyArea
    public let side: BodySide?
    /// The limits in use. A bone question answered with yes, or a visit, can change it.
    public let tissue: Tissue
    public let day: LocalDate
    public let state: PainState
    public let since: LocalDate
    public let cause: PainCause
    /// Every sign that keeps it at `stop`. A visit has to cover all of them.
    public let stopSigns: [PainSign]
    /// The most pain that is fine during a session today.
    public let maxPain: Int
    /// This morning's check-in is missing. Ask first, and until then only easy running.
    public let needsCheckIn: Bool
    /// Ask for the hop check before a run: for a short sore strip on the shin, and after a sudden
    /// strain until it has had a good week.
    public let asksForHop: Bool
    /// Weight may go up on exercises that load the area.
    public let allowsWeightIncrease: Bool
    public let suggestions: [Suggestion]
    public let limits: Limits
    /// What the week is laid out with for the days after today, as long as nothing changes. Without
    /// what is only about today: a missing check-in, yesterday's run, a week that is used up.
    public let laterLimits: Limits
    /// The cap on 7 days counts running from this day on.
    public let weekCapFrom: LocalDate
    /// In `worse`, the user may still choose one short easy run by hand, up to `limits.maxRunKm`.
    /// Not on a bone, not right after a strain, and not when walking hurts.
    public let allowsShortRunByHand: Bool
    /// What still holds for a race in `watch` or `managed`. The app's own limits don't shorten one.
    public let raceLimits: Limits
    /// A doctor or physio said no speed. `nil` is no.
    public let isToldNoSpeed: Bool?
}

extension PainRecord {
    /// - Parameters:
    ///   - day: Everything in the record counts as known on this day, so leave out what happened
    ///     later when looking back.
    ///   - log: The running around it.
    public func status(on day: LocalDate, log: DayLog, config: Config) -> PainStatus {
        let context = PainContext(
            issue: issue, visits: counted, log: log, config: config.pain, training: config.training)
        return PainStatus(fold(through: day, log: log, config: config).last!, context, config)
    }

    /// One change of state, for the history of a sore spot.
    public struct Change: Hashable, Codable, Sendable {
        public let day: LocalDate
        public let state: PainState
        public let cause: PainCause
    }

    /// Every change through `day`, from what is known now.
    public func changes(through day: LocalDate, log: DayLog, config: Config) -> [Change] {
        var result: [Change] = []
        for entry in fold(through: day, log: log, config: config)
        where entry.state != result.last?.state || entry.since == entry.day {
            result.append(Change(day: entry.day, state: entry.state, cause: entry.cause))
        }
        return result
    }
}

extension PainStatus {
    init(_ fold: PainFold, _ context: PainContext, _ config: Config) {
        let issue = context.issue
        let pain = config.pain
        issueID = issue.id
        area = issue.area
        side = issue.side
        tissue = fold.tissue
        day = fold.day
        state = fold.state
        since = fold.since
        cause = fold.cause
        stopSigns = PainSign.allCases.filter { fold.stopSigns[$0] != nil }
        maxPain = fold.maxPain(on: fold.day, pain)
        // On the first day the opening answers will do.
        needsCheckIn =
            fold.state != .resolved && fold.day > issue.openedOn && fold.recent.last?.isAnswered != true
        asksForHop =
            (issue.isShortStrip && fold.tissue == .boneEdge && [.managed, .watch].contains(fold.state))
            || (issue.strainedOn != nil && [.watch, .worse].contains(fold.state))
        allowsWeightIncrease =
            fold.state == .resolved
            || (fold.state == .managed && fold.lastLiftWentWell && fold.recent.last?.isBad != true)

        var suggestions: [Suggestion] = []
        if fold.state != .resolved, fold.state != .stop {
            let seen = context.visits.map(\.date).filter { $0 <= fold.day }.max()
            let since = [issue.alreadyHad?.since ?? issue.openedOn, seen].compactMap(\.self).max()!
            let weeks = fold.day.days(since: since) / pain.suggestVisitDays
            if weeks > 0 { suggestions.append(.stillThere(count: weeks)) }
            let isDeep = issue.area == .groin || (issue.area == .hip && fold.tissue != .tendon)
            if isDeep, seen == nil, fold.day.days(since: since) > pain.deepHipSuggestDays {
                suggestions.append(.groinOrDeepHip)
            }
            if issue.strainedOn != nil, seen == nil { suggestions.append(.suddenStrain) }
        }
        self.suggestions = suggestions

        var limits = Limits()
        if fold.state != .resolved {
            limits.areas[issue.area] =
                switch fold.state {
                case .stop: .stop
                case .worse: .avoid
                case .watch: .goEasy
                case .managed, .resolved: allowsWeightIncrease ? nil : .noIncrease
                }
            limits.avoidExercises = fold.limits(on: fold.day)?.avoidExercises ?? []
        }
        var laterLimits = limits
        if fold.state != .resolved, issue.area.affectsRunning {
            limits.tighten(with: Self.runLimits(fold, context, config, needsCheckIn: needsCheckIn))
            laterLimits.tighten(
                with: Self.runLimits(fold, context, config, needsCheckIn: false, isToday: false))
        }
        self.limits = limits
        self.laterLimits = laterLimits
        weekCapFrom = fold.isHeld ? issue.openedOn : fold.start
        allowsShortRunByHand =
            fold.state == .worse && fold.tissue != .boneStress && fold.tissue != .boneEdge
            && !fold.isStrained(issue, pain) && !fold.walkingHurts && !fold.limpsRunning
        var raceLimits = limits.liftPart
        if fold.state != .resolved, issue.area.affectsRunning {
            raceLimits.tighten(with: Self.raceLimits(fold, context))
        }
        self.raceLimits = raceLimits
        let isOpen = fold.state != .resolved && issue.area.affectsRunning
        isToldNoSpeed = isOpen && fold.limits(on: fold.day)?.noSpeed == true ? true : nil
    }

    /// A healing bone rules out a race the way `worse` does. Otherwise only what someone qualified
    /// said holds, and "no speed" means no race.
    ///
    /// - Parameter isToday: Otherwise a later day, and the runs of 7 days are others by then.
    private static func raceLimits(_ fold: PainFold, _ context: PainContext, isToday: Bool = true) -> Limits {
        let visit = fold.limits(on: fold.day)
        var limits = Limits()
        if fold.tissue == .boneStress || visit?.noSpeed == true { limits.blockedRuns = .all }
        // For the whole day, so a warm-up counts too.
        limits.maxRunKm = visit?.longestRunKm.map { context.log.left(of: $0, on: fold.day) }
        limits.runsPerWeek = visit?.runsPerWeek
        if isToday, limits.isWeekFull(on: fold.day, context.log) { limits.blockedRuns = .all }
        limits.noHills = visit?.noHills == true
        return limits
    }

    /// R2, R4 and R10 for one issue in the back, hip or legs.
    private static func runLimits(
        _ fold: PainFold, _ context: PainContext, _ config: Config, needsCheckIn: Bool, isToday: Bool = true
    ) -> Limits {
        let pain = config.pain
        let issue = context.issue
        let log = context.log
        let visit = fold.limits(on: fold.day)
        var limits = Limits()
        // Also in `watch`: a state that is more serious never allows a longer step.
        limits.runStep = pain.step
        limits.allowsWalk = fold.state != .stop && !fold.walkingHurts
        limits.ride = fold.ride
        // Halving a short run again and again would end at 0 km, and nobody could show it is over.
        let floor = config.training.runCapFloorKm
        let shortestKm = floor * pain.afterWorseShare
        func firstRunKm(from first: LocalDate) -> Double {
            let fine = log.lastFineKm(before: first, floor: floor) { day in
                day < issue.openedOn
                    ? !fold.badRunDays.contains(day) && day != issue.strainedOn
                    : fold.goodRunDays.contains(day)
            }
            return max(fine * pain.afterWorseShare, shortestKm)
        }

        switch fold.state {
        case .stop:
            limits.blockedRuns = .all
            limits.forbidsRuns = true
            return limits
        case .worse:
            limits.blockedRuns = .all
            limits.plannedShare = pain.watchShare
            // Only for a run that the user chooses all the same.
            limits.maxRunKm = min(
                firstRunKm(from: fold.day.adding(days: 1)), visit?.longestRunKm ?? .infinity)
            limits.runsPerWeek = visit?.runsPerWeek
            limits.noHills = visit?.noHills == true
            return limits
        case .watch:
            limits.blockedRuns = .hard
            limits.plannedShare = pain.watchShare
            limits.weekStep = 0
        case .managed, .resolved:
            limits.weekStep = pain.step
        }

        // Speed comes back last.
        let isBoneEdgeSteady = fold.managedDays >= pain.boneEdgeQualityAfterDays
        let isTendonQuiet = !fold.recent.contains {
            fold.day.days(since: $0.day) < 7 && ($0.worst ?? 0) > pain.tendonQuietMax
        }
        var allowsQuality = fold.goodRuns >= pain.runsBeforeQuality && !fold.isHeld && visit?.noSpeed != true
        limits.noHills = fold.isHeld || visit?.noHills == true
        switch fold.tissue {
        case .tendon:
            allowsQuality = allowsQuality && isTendonQuiet
            limits.noHills = limits.noHills || !isTendonQuiet
        case .joint:
            // A length from the visit replaces the app's own.
            if visit?.longestRunKm == nil { limits.maxShareOfWeek = pain.jointMaxShareOfWeek }
        case .muscle:
            allowsQuality = allowsQuality && fold.painFreeRuns >= pain.runsBeforeQuality
        case .boneEdge:
            allowsQuality = allowsQuality && isBoneEdgeSteady
            limits.noHills = limits.noHills || !isBoneEdgeSteady
            limits.qualityPerWeek = 1
            limits.restDayBetweenRuns = true
        case .boneStress:
            allowsQuality = allowsQuality && fold.isBackToHalf(context)
            limits.noHills = limits.noHills || !fold.isBackToHalf(context)
            limits.qualityPerWeek = 1
            limits.restDayBetweenRuns = true
            limits.isRunWalk = !fold.isBackToHalf(context)
        }
        if !allowsQuality { limits.blockedRuns.insert(.quality) }
        if needsCheckIn { limits.blockedRuns.formUnion(.hard) }
        limits.blockedRuns.formUnion(
            raceLimits(fold, context, isToday: isToday).blockedRuns.intersection(.race))

        // How far.
        limits.maxRunKm = visit?.longestRunKm
        limits.runsPerWeek = visit?.runsPerWeek
        if fold.tissue == .boneStress {
            limits.startSmall(without: issue.before.usualWeekKm, config.training)
        }
        if fold.isHeld {
            limits.tighten(maxRunKm: issue.before.longestKm ?? floor)
            limits.tighten(maxWeekKm: issue.before.twoWeekAverageKm)
            limits.weekStep = 0
        }
        let isBone = fold.tissue == .boneEdge || fold.tissue == .boneStress
        if let old = issue.before.usualWeekKm, let week = log.weekKm(on: fold.day), week < old,
            fold.state == .managed, !fold.isHeld, isBone || fold.isBackFromTimeOff
        {
            // On the way back to the old week.
            limits.weekStep = isBone ? pain.boneReturnStep : pain.returnStep
        }
        if fold.tissue == .boneEdge, !fold.overLimitRunDays.isEmpty {
            // Unknown distance: go by the floor.
            for day in fold.overLimitRunDays {
                limits.tighten(
                    maxRunKm: max((log.runKm(on: day) ?? floor) * pain.boneEdgeAfterOverShare, shortestKm))
            }
            limits.weekStep = 0
        }
        if isBone { limits.tightenBoneWeek(fold, context, config) }
        // Today's run lifts it for tomorrow, not for a second one today.
        let through = isToday ? fold.day.adding(days: -1) : fold.day
        if let from = fold.limitsFirstRunFrom, !log.hasRun(from: from, through: through) {
            limits.tighten(maxRunKm: firstRunKm(from: from))
        }

        if isToday, let week = limits.maxWeekKm {
            let since = fold.isHeld ? issue.openedOn : fold.start
            limits.tighten(maxRunKm: log.kmLeft(on: fold.day, of: week, since: since))
        }

        // Whether to run at all.
        if isToday {
            if limits.maxRunKm == 0 { limits.blockedRuns.formUnion(.training) }
            // Yesterday may not have synced. A day before anything is known would rule out running for good.
            limits.spaceRuns(on: fold.day, log, unknownWasRun: log.from.map { $0 < fold.day } ?? false)
        }
        if fold.tissue == .boneStress, !fold.walksPainFree { limits.blockedRuns.formUnion(.training) }
        if issue.waitsUntilPainFree, !fold.isPainFreeFortnight(pain) {
            limits.blockedRuns.formUnion(.training)
        }
        return limits
    }
}

extension Limits {
    fileprivate mutating func tighten(maxRunKm km: Double?) {
        guard let km else { return }
        maxRunKm = min(km, maxRunKm ?? km)
    }

    fileprivate mutating func tighten(maxWeekKm km: Double?) {
        guard let km else { return }
        maxWeekKm = min(km, maxWeekKm ?? km)
    }

    /// A bone gets a limit on the week for as long as its issue is open: what it starts from, or
    /// once `managed` one step more than the last weeks really came to, if that is more.
    fileprivate mutating func tightenBoneWeek(_ fold: PainFold, _ context: PainContext, _ config: Config) {
        let training = config.training
        let before = context.issue.before
        let share = fold.tissue == .boneEdge ? config.pain.boneEdgeWeekShare : config.pain.boneStressWeekShare
        var start: Double
        if fold.tissue == .boneEdge, fold.openedAsManaged, !fold.hasBeenWorse,
            let held = before.twoWeekAverageKm
        {
            // Held at the distance they were running, not half.
            start = held
        } else if let km = training.weekKm(share, of: before.usualWeekKm) {
            start = min(km, before.knownDaysWeekKm.map { max($0 * share, training.runCapFloorKm) } ?? km)
        } else {
            // Without an old week, runs stay short and few.
            start = training.runCapFloorKm * Double(training.startRunsPerWeek)
            if fold.state == .watch {
                tighten(maxRunKm: training.runCapFloorKm)
                startSmall(without: before.usualWeekKm, training)
            }
        }
        if fold.state == .managed, !fold.isHeld {
            // Only weeks since the limit began, and without races.
            let from = fold.limitsFirstRunFrom ?? context.issue.openedOn
            func week(endingDaysAgo ago: Int) -> Double {
                let last = fold.day.adding(days: -ago)
                return context.log.km(from: max(from, last.adding(days: -6)), through: last, races: false)
            }
            // The one before that too, after a lighter week, if it was all `managed`.
            let isSteady = fold.day.days(since: fold.since) >= 20
            let real = max(week(endingDaysAgo: 7), isSteady ? week(endingDaysAgo: 14) : 0)
            start = max(start, real * (1 + (weekStep ?? 0)))
        }
        // Back from a break, the old week isn't the one to take a share of yet.
        if let back = context.log.weekAfterBreak(on: fold.day, config: training) {
            start = min(start, max(back.mostKm * (1 + (weekStep ?? 0)), training.runCapFloorKm))
        }
        tighten(maxWeekKm: start)
    }

    /// Someone without an old week starts running with a few runs a week.
    fileprivate mutating func startSmall(without week: Double?, _ training: TrainingConfig) {
        guard !training.isUsualWeek(week) else { return }
        runsPerWeek = min(runsPerWeek ?? .max, training.startRunsPerWeek)
    }
}
