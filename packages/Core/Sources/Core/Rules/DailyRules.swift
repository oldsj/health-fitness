/// The daily rules, in the order of the table in `docs/recommendation.md`. R13, race week,
/// comes with the race plan.
public enum RuleID: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    case emergency = "R0"
    case ill = "R1"
    case stop = "R2"
    case alreadyTrained = "R3"
    case gettingWorse = "R4"
    case afterRace = "R5"
    case restDue = "R6"
    case runDown = "R7"
    case takeItEasy = "R8"
    case spacing = "R9"
    case painLimits = "R10"
    case distanceCap = "R11"
    case backFromBreak = "R12"
    case raceWeek = "R13"
    case time = "R14"

    public static func < (a: RuleID, b: RuleID) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// Why a rule fired, with the values that did it.
public enum RuleReason: Hashable, Codable, Sendable {
    case emergency([EmergencySign], isCleared: Bool)
    case ill
    case easyDayAfterIll
    case easyDayAfterEmergency
    case soreSpot(issueID: String, area: BodyArea, state: PainState, cause: PainCause)
    /// A new sore spot was reported on the watch and hasn't been described on the phone.
    case soreSpotNotDescribed
    /// This morning's check-in on an open issue is missing.
    case noCheckIn(issueID: String)
    case doneForToday
    case afterRace(DayLog.AfterRace)
    case daysInRow(Int)
    case caution(points: Int, [CautionSign])
    /// No recovery score, and the user didn't say they feel fine.
    case nothingSaysFine
    case hardRunYesterday
    case heavyLegsYesterday
    case yesterdayUnknown
    case runCap(km: Double, longestKm: Double?)
    case backFromBreak(DayLog.RunBreak)
    case shortOfTime(minutes: Int, needed: Int)
}

extension RuleReason {
    static func soreSpot(_ status: PainStatus) -> RuleReason {
        .soreSpot(
            issueID: status.issueID, area: status.area, state: status.state, cause: status.cause)
    }
}

public struct FiredRule: Hashable, Codable, Sendable {
    public let rule: RuleID
    public let reasons: [RuleReason]
    public let limits: Limits
}

/// Something the rules had to do without. Unknown never counts as zero, and the answer's
/// confidence drops.
public enum MissingInput: Hashable, Codable, Sendable {
    case recoveryScore
    case hoursAsleep
    case feel
    case painCheckIn(issueID: String)
    /// Training on some of the last 7 days.
    case training
    /// 30 days of runs, or the user's own answer about the longest one.
    case longestRun
}

/// What the daily rules look at. Everything that can rule out training has to be passed in,
/// because leaving it out would look like "nothing wrong".
public struct DailyInput: Hashable, Sendable {
    public var day: LocalDate
    /// Through now, with today's sessions.
    public var log: DayLog
    public var wellbeing: WellbeingLog
    /// Every open issue.
    public var pain: [PainRecord]
    /// A new sore spot was reported today on the watch, which can't describe it (the answer
    /// `new_sore_spot`). No run today.
    public var hasNewSoreSpot: Bool
    /// The distance planned for today, for the ratio of this week to the usual week. 0 without a
    /// run in the plan.
    public var plannedKm: Double
    /// `nil` when nothing could be read. A report for another day is not used.
    public var recovery: RecoveryReport?
    /// The user marked today's run as a race. Nothing may shorten it.
    public var isRaceDay = false
    /// Today's planned sessions are all done.
    public var isDone = false
    /// The user accepted the risk of a short build-up.
    public var riskAccepted = false
    public var minutesAvailable: Int?
    public var minutesNeeded: Int?

    public init(
        day: LocalDate, log: DayLog, wellbeing: WellbeingLog, pain: [PainRecord], hasNewSoreSpot: Bool,
        plannedKm: Double
    ) {
        self.day = day
        self.log = log
        self.wellbeing = wellbeing
        self.pain = pain
        self.hasNewSoreSpot = hasNewSoreSpot
        self.plannedKm = plannedKm
    }
}

/// What today may hold at most. Laying out the week picks something inside `limits`.
public struct DailyRules: Hashable, Codable, Sendable {
    public let day: LocalDate
    /// In table order.
    public let fired: [FiredRule]
    /// The strictest of everything that fired.
    public let limits: Limits
    public let caution: Caution
    public let pain: [PainStatus]
    /// Before any other limit, for the "today's cap" line.
    public let runCapKm: Double
    public let acwr: Double?
    public let missing: [MissingInput]

    public init(_ input: DailyInput, config: Config) {
        let day = input.day
        let log = input.log
        let training = config.training
        let recovery = input.recovery.flatMap { $0.day == day ? $0 : nil }
        let wellbeing = input.wellbeing.status(on: day, training: log, config: config.pain)
        let pain = input.pain.map { $0.status(on: day, log: log, config: config) }
        let ratio = log.acwr(on: day, plannedKm: input.plannedKm, config: training)
        let caution = Caution(
            recovery: recovery, feel: wellbeing.feel,
            // Days that haven't synced can only make it higher.
            acwr: log.acwrAtLeast(on: day, plannedKm: input.plannedKm, config: training),
            pain: pain, config)

        var fired: [FiredRule] = []
        func fire(_ rule: RuleID, _ reasons: [RuleReason], _ limits: Limits) {
            fired.append(FiredRule(rule: rule, reasons: reasons, limits: limits))
        }
        func fire(
            _ rule: RuleID, for statuses: [PainStatus], and extra: Limits? = nil, _ more: [RuleReason] = []
        ) {
            guard !statuses.isEmpty || extra != nil else { return }
            fire(
                rule, statuses.map(RuleReason.soreSpot) + more,
                .strictest(statuses.map(\.limits) + (extra.map { [$0] } ?? [])))
        }

        // R0
        if !wellbeing.emergencies.isEmpty {
            var limits = Limits.rest
            limits.blockedRuns = .all
            limits.forbidsRuns = true
            limits.forbidsLifts = true
            limits.ride = .none
            limits.allowsWalk = false
            fire(
                .emergency, [.emergency(wellbeing.emergencies, isCleared: wellbeing.isCleared)], limits)
        }
        // R1. A race can still be run against this advice.
        if wellbeing.isIll {
            var limits = Limits.rest
            limits.blockedRuns = .all
            limits.ride = .none
            limits.allowsWalk = false
            fire(.ill, [.ill], limits)
        } else if wellbeing.needsEasyDay {
            var limits = Limits.easy
            limits.blockedRuns.insert(.race)
            fire(.ill, [wellbeing.wasEmergency ? .easyDayAfterEmergency : .easyDayAfterIll], limits)
        }
        // R2
        fire(.stop, for: pain.filter { $0.state == .stop })
        // R3
        if input.isDone {
            var limits = Limits.rest
            limits.blockedRuns = .all
            fire(.alreadyTrained, [.doneForToday], limits)
        }
        // R4
        var undescribed: Limits?
        if input.hasNewSoreSpot {
            undescribed = Limits()
            undescribed!.blockedRuns = .all
            // It may hurt when walking or riding.
            undescribed!.ride = .none
            undescribed!.allowsWalk = false
        }
        fire(
            .gettingWorse, for: pain.filter { $0.state == .worse }, and: undescribed,
            undescribed == nil ? [] : [.soreSpotNotDescribed])

        // How far a run may go. Shown even when nothing may be run.
        let painStep = pain.compactMap(\.limits.runStep).min()
        let step = min(
            input.riskAccepted ? training.runStepRiskAccepted : training.runStep, painStep ?? .infinity)
        let cap = log.runCapKm(on: day, step: step, config: training)

        // A race is not shortened by anything below, but for a healing bone and what someone
        // qualified said.
        let mild = pain.filter { $0.state == .watch || $0.state == .managed }
        if input.isRaceDay {
            let held = Limits.strictest(mild.map(\.raceLimits))
            if held != Limits() { fire(.painLimits, for: [], and: held, mild.map(RuleReason.soreSpot)) }
        } else {
            // R5
            if let after = log.afterRace(on: day, config: training) {
                fire(.afterRace, [.afterRace(after)], after.isRest ? .rest : .easy)
            }
            // R6
            let row = log.daysInRow(through: day.adding(days: -1))
            if row >= training.maxDaysInRow { fire(.restDue, [.daysInRow(row)], .rest) }
            // R7 and R8
            let isRunDown = caution.points >= config.caution.rest
            let isCautious = caution.points >= config.caution.easy
            if isRunDown {
                var limits = Limits.rest
                limits.ride = .none
                fire(.runDown, [.caution(points: caution.points, caution.signs)], limits)
            }
            var easy = isCautious && !isRunDown ? Limits.easy : Limits()
            var reasons: [RuleReason] = []
            if isCautious, !isRunDown {
                reasons.append(.caution(points: caution.points, caution.signs))
            }
            if recovery?.score == nil, wellbeing.feel != .fine {
                easy.blockedRuns.insert(.quality)
                reasons.append(.nothingSaysFine)
            }
            if !reasons.isEmpty { fire(.takeItEasy, reasons, easy) }
            // R9
            let yesterday = log[day.adding(days: -1)]
            var spacing: [RuleReason] = []
            if yesterday == nil { spacing.append(.yesterdayUnknown) }
            if yesterday?.hasHardRun == true { spacing.append(.hardRunYesterday) }
            if yesterday?.hasHeavyLegs == true { spacing.append(.heavyLegsYesterday) }
            if !spacing.isEmpty {
                var limits = Limits()
                limits.blockedRuns = .hard
                fire(.spacing, spacing, limits)
            }
            // R10
            fire(
                .painLimits, for: mild, and: nil,
                mild.filter(\.needsCheckIn).map { .noCheckIn(issueID: $0.issueID) })
            // R11
            var capped = Limits()
            capped.maxRunKm = cap
            fire(.distanceCap, [.runCap(km: cap, longestKm: log.longestKm(on: day))], capped)
            // R12
            if let away = log.runBreak(on: day, config: training) {
                var limits = Limits()
                limits.blockedRuns = .quality
                limits.isRunWalk = away.isRunWalk
                if let week = away.maxWeekKm {
                    limits.maxWeekKm = week
                    limits.maxRunKm = log.kmLeft(on: day, of: week)
                    if limits.maxRunKm == 0 { limits.blockedRuns.formUnion(.training) }
                } else {
                    limits.runsPerWeek = training.startRunsPerWeek
                    limits.restDayBetweenRuns = true
                    // A day that hasn't synced may have had a run. One from before anything is known
                    // would rule out running for good.
                    let isUnsynced = log.from.map { $0 < day } ?? false
                    limits.spaceRuns(on: day, log, unknownWasRun: isUnsynced)
                }
                fire(.backFromBreak, [.backFromBreak(away)], limits)
            }
            // R14
            if let available = input.minutesAvailable, let needed = input.minutesNeeded, available < needed {
                var limits = Limits()
                limits.maxMinutes = available
                fire(.time, [.shortOfTime(minutes: available, needed: needed)], limits)
            }
        }

        var missing: [MissingInput] = []
        if recovery?.score == nil { missing.append(.recoveryScore) }
        if recovery?.hoursAsleep == nil { missing.append(.hoursAsleep) }
        if wellbeing.feel == nil { missing.append(.feel) }
        missing += pain.filter(\.needsCheckIn).map { .painCheckIn(issueID: $0.issueID) }
        if log.weekKm(on: day) == nil { missing.append(.training) }
        if log.needsLongestRun(on: day) { missing.append(.longestRun) }

        self.day = day
        self.fired = fired
        self.limits = .strictest(fired.map(\.limits))
        self.caution = caution
        self.pain = pain
        self.runCapKm = cap
        self.acwr = ratio
        self.missing = missing
    }
}
