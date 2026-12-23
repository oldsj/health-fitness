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
}

extension PainRecord {
    /// - Parameters:
    ///   - day: Everything in the record counts as known on this day, so leave out what happened
    ///     later when looking back.
    ///   - log: The running around it. Without it a healing bone never closes by itself.
    public func status(on day: LocalDate, log: DayLog, config: Config = Config()) -> PainStatus {
        let context = PainContext(issue: issue, visits: counted, log: log, config: config.pain)
        return PainStatus(fold(through: day, log: log, config: config.pain).last!, context, config)
    }

    /// One change of state, for the history of a sore spot.
    public struct Change: Hashable, Codable, Sendable {
        public let day: LocalDate
        public let state: PainState
        public let cause: PainCause
    }

    /// Every change through `day`, from what is known now. A compacted record starts later.
    public func changes(through day: LocalDate, log: DayLog, config: Config = Config()) -> [Change] {
        var result: [Change] = []
        for entry in fold(through: day, log: log, config: config.pain)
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
        stopSigns = PainSign.allCases.filter(fold.stopSigns.contains)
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
            if issue.area.affectsRunning {
                limits.tighten(
                    with: Self.runLimits(fold, context, config, needsCheckIn: needsCheckIn))
            }
        }
        self.limits = limits
    }

    /// R2, R4 and R10 for one issue in the back, hip or legs.
    private static func runLimits(
        _ fold: PainFold, _ context: PainContext, _ config: Config, needsCheckIn: Bool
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

        switch fold.state {
        case .stop:
            limits.blockedRuns = .all
            limits.forbidsRuns = true
            return limits
        case .worse:
            limits.blockedRuns = .all
            limits.plannedShare = pain.watchShare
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

        // How far.
        let floor = config.training.runCapFloorKm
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
        if let old = issue.before.usualWeekKm, let week = log.weekKm(on: fold.day), week < old,
            fold.state == .managed, !fold.isHeld, fold.limitsFirstRunFrom != nil || fold.tissue == .boneEdge
        {
            // On the way back to the old week.
            limits.weekStep = fold.tissue == .boneEdge ? pain.boneEdgeReturnStep : pain.returnStep
        }
        if fold.state == .watch {
            switch fold.tissue {
            case .boneEdge where fold.openedAsManaged && !fold.hasBeenWorse:
                // Held at the distance they were running, not half.
                limits.tighten(maxWeekKm: issue.before.twoWeekAverageKm)
            case .boneEdge:
                limits.tightenWeek(
                    to: pain.boneEdgeWeekShare, of: issue.before.usualWeekKm, config.training)
            case .boneStress:
                limits.tightenWeek(
                    to: pain.boneStressWeekShare, of: issue.before.usualWeekKm, config.training)
            case .tendon, .joint, .muscle: break
            }
        }
        if fold.tissue == .boneEdge, !fold.overLimitRunDays.isEmpty {
            // Unknown distance: go by the floor.
            for day in fold.overLimitRunDays {
                limits.tighten(maxRunKm: (log.runKm(on: day) ?? floor) * pain.boneEdgeAfterOverShare)
            }
            limits.weekStep = 0
        }
        if let from = fold.limitsFirstRunFrom, visit?.longestRunKm == nil,
            !log.hasRun(from: from, through: fold.day)
        {
            let fine = log.lastFineKm(before: from, floor: floor) { day in
                day < issue.openedOn
                    ? !fold.badRunDays.contains(day) && day != issue.strainedOn
                    : fold.goodRunDays.contains(day)
            }
            limits.tighten(maxRunKm: fine * pain.afterWorseShare)
        }

        if let week = limits.maxWeekKm {
            let since = fold.isHeld ? issue.openedOn : fold.start
            limits.tighten(maxRunKm: log.kmLeft(on: fold.day, of: week, since: since))
        }

        // Whether to run at all.
        if limits.maxRunKm == 0 { limits.blockedRuns.formUnion(.training) }
        limits.spaceRuns(on: fold.day, log, unknownWasRun: true)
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

    /// Without an old week there is nothing to take a share of, so runs stay short and few.
    fileprivate mutating func tightenWeek(
        to share: Double, of week: Double?, _ training: TrainingConfig
    ) {
        if let week, week > 0 {
            tighten(maxWeekKm: week * share)
        } else {
            tighten(maxRunKm: training.runCapFloorKm)
            startSmall(without: week, training)
        }
    }

    /// Someone without an old week starts running with a few runs a week.
    fileprivate mutating func startSmall(without week: Double?, _ training: TrainingConfig) {
        guard week ?? 0 == 0 else { return }
        runsPerWeek = min(runsPerWeek ?? .max, training.startRunsPerWeek)
    }
}
