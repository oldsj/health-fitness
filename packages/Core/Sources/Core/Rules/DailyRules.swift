/// The daily rules, in the order of the table in `docs/recommendation.md`.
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
    /// Not in the table: what the phone last sent is more than a week old.
    case oldData = "old"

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
    /// A doctor allowed only easy training after an emergency sign.
    case easyOnly
    case soreSpot(issueID: String, area: BodyArea, state: PainState, cause: PainCause)
    /// A new sore spot was reported on the watch and hasn't been described on the phone.
    case soreSpotNotDescribed
    /// This morning's check-in on an open issue is missing.
    case noCheckIn(issueID: String)
    case doneForToday
    case afterRace(DayLog.AfterRace)
    case daysInRow(Int)
    case caution(points: Int, [CautionSign])
    /// The score alone, because of how much the user chose to train. On Normal it would have done less.
    case recoveryForLevel(RecoveryCaution, TrainingLevel)
    /// No heart measure from last night, and the user didn't say they feel fine.
    case nothingSaysFine
    case hardRunYesterday
    case heavyLegsYesterday
    case yesterdayUnknown
    case runCap(km: Double, longestKm: Double?)
    case backFromBreak(DayLog.RunBreak)
    /// There are less than 30 days of history, and the user hasn't said how far they ran this month.
    case longestRunNotSaid
    /// Which of the weeks of the run-walk start this is, from 1.
    case runWalkStart(week: Int)
    case raceSoon(days: Int)
    case shortOfTime(minutes: Int, needed: Int)
    case oldData(days: Int)
}

extension PainStatus {
    /// A calf that is swollen, warm or red, and nobody has looked at it yet.
    public var isPossibleClot: Bool { stopSigns.contains(.clotSigns) }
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
    /// No score, or one from sleep alone.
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
    /// The same for the load of all training.
    public var plannedLoad = 0.0
    /// `nil` when nothing could be read. A report for another day is not used.
    public var recovery: RecoveryReport?
    /// The user marked today's run as a race. Nothing may shorten it, so these are the rules for the
    /// race alone. Anything else on that day goes by the rules without this.
    public var isRaceDay = false
    /// Today's planned sessions are all done.
    public var isDone = false
    /// The user accepted the risk of a short build-up.
    public var riskAccepted = false
    /// Days until the race that the user trains for.
    public var daysToRace: Int?
    public var minutesAvailable: Int?
    public var minutesNeeded: Int?
    /// How old `Derived` is.
    public var daysSinceDerived = 0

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
    /// In table order. How far one of them lets a run go is what is left of it for one more run today.
    public private(set) var fired: [FiredRule]
    /// The strictest of everything that fired.
    public private(set) var limits = Limits()
    /// What the user can't go past by choosing something else, or the lighter part of the day off.
    /// Sore spots, the distance cap, a break and the time still count, with the kinds, the distance
    /// and the walking breaks they allow. Rest days, spacing, caution and being ill don't.
    public private(set) var byHand = Limits()
    /// What the days after today are laid out with, as long as nothing changes.
    let later: Limits
    /// The part of `later` that comes from a break or from being new to running.
    let start: Limits
    /// Which week of the run-walk start today is in.
    let startWeek: Int?
    /// The easy day after an emergency sign is still to come. No race before that.
    let isBackFromEmergency: Bool
    /// Every day is easy, also by hand, until a doctor allows everything.
    let isEasyOnly: Bool
    /// Being ill, the easy days after it, and how the user feels.
    let wellbeing: Wellbeing
    /// How far the first run after being ill for days may go, until there was one.
    let firstRunKm: Double?
    /// R4 leaves one short easy run a day at most, for someone who chooses it, and there was none yet.
    let isShortRunLeft: Bool
    public let caution: Caution
    public let pain: [PainStatus]
    /// Before any other limit, for the "today's cap" line.
    public let runCapKm: Double
    /// What was run today. `nil` if nobody knows how far.
    let kmToday: Double?
    public let acwr: Double?
    public let missing: [MissingInput]

    public init(_ input: DailyInput, config: Config) {
        self.init(asOfNow: input, config: config)
        // Nobody runs part of a race, and its warm-up is part of it. Only what someone qualified said is for the
        // whole day then too, and that is in `raceLimits`.
        if !input.isRaceDay, input.log.hasRun(from: day, through: day) {
            var morning = input
            morning.log.forget(day)
            hold(to: DailyRules(asOfNow: morning, config: config))
        }
        settle()
    }

    /// The one place that works out what is left for one more run today: what this morning's limits allowed, less
    /// what was run since. So a run never lifts a limit for the next one on the same day.
    private mutating func hold(to morning: DailyRules) {
        for rule in [RuleID.ill, .gettingWorse, .painLimits, .distanceCap, .backFromBreak] {
            let now = fired.first { $0.rule == rule }
            guard let before = morning.fired.first(where: { $0.rule == rule }) ?? now else { continue }
            var limits = before.limits
            limits.maxRunKm = limits.maxRunKm.map(left)
            if let now { limits.tighten(with: now.limits) }
            fired.removeAll { $0.rule == rule }
            fired.append(FiredRule(rule: rule, reasons: (now ?? before).reasons, limits: limits))
        }
        fired.sort { $0.rule < $1.rule }
    }

    private func left(of km: Double) -> Double { kmToday.map { max(0, km - $0) } ?? 0 }

    /// A share of the week as a distance, `least` at least. The plan knows how long the week is, and it needs the
    /// rules first.
    mutating func setWeek(km: Double, least: Double) {
        for (index, rule) in fired.enumerated() {
            guard let share = rule.limits.maxShareOfWeek else { continue }
            var limits = rule.limits
            limits.maxRunKm = Limits.lowest(limits.maxRunKm, left(of: max(least, share * km)))
            fired[index] = FiredRule(rule: rule.rule, reasons: rule.reasons, limits: limits)
        }
        settle()
    }

    private mutating func settle() {
        limits = .strictest(fired.map(\.limits))
        byHand = .strictest(
            fired.compactMap { entry in
                switch entry.rule {
                case .emergency, .stop, .painLimits, .distanceCap, .backFromBreak, .time, .raceWeek:
                    return entry.limits
                case .gettingWorse:
                    var limits = entry.limits
                    if isShortRunLeft { limits.blockedRuns = [.long, .quality, .race] }
                    return limits
                case .ill:
                    // The easy day after an emergency sign is the end of that, also for someone who is
                    // ill by now, and so is what a doctor said. Being ill is advice, but for how far the first run
                    // after it goes.
                    var limits = isBackFromEmergency || isEasyOnly ? Self.easyDay : Limits()
                    limits.maxRunKm = entry.limits.maxRunKm
                    return limits
                case .alreadyTrained, .afterRace, .restDue, .runDown, .takeItEasy, .spacing, .oldData:
                    return nil
                }
            })
    }

    /// The first day after being ill or after an emergency sign, and every day while a doctor allows nothing more.
    /// For someone who is or was ill a race is still their choice.
    private static let easyDay: Limits = {
        var limits = Limits.easy
        limits.blockedRuns.insert(.race)
        return limits
    }()

    private init(asOfNow input: DailyInput, config: Config) {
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
            loadRatio: log.loadRatioAtLeast(on: day, planned: input.plannedLoad, config: training),
            pain: pain, config)

        let away = log.runBreak(on: day, config: training)
        let startWeek = log.runWalkStart(on: day, pain: input.pain, statuses: pain, config: config)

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

        // R0. A possible blood clot is one too, until someone has looked at it: the pain rules only stop what loads
        // the calf.
        let clots = pain.filter(\.isPossibleClot)
        if !wellbeing.emergencies.isEmpty || !clots.isEmpty {
            var limits = Limits.rest
            limits.blockedRuns = .all
            limits.forbidsRuns = true
            limits.forbidsLifts = true
            limits.ride = .none
            limits.allowsWalk = false
            let signs: [RuleReason] =
                wellbeing.emergencies.isEmpty
                ? [] : [.emergency(wellbeing.emergencies, isCleared: wellbeing.isCleared)]
            fire(.emergency, signs + clots.map(RuleReason.soreSpot), limits)
        }
        // R1
        var firstRunKm: Double?
        if wellbeing.isFirstRunShort || wellbeing.isIll && wellbeing.daysIll >= WellbeingLog.longIllDays {
            let isRunWalk =
                startWeek != nil || away?.isRunWalk == true || pain.contains { $0.limits.isRunWalk }
            let pace = isRunWalk ? RunLengths.walkPace : log.paceMinutes(on: day, config: config.plan)
            firstRunKm = WellbeingLog.firstRunMinutes / pace
        }
        if wellbeing.isIll {
            var limits = Limits.rest
            limits.blockedRuns = .all
            limits.ride = .none
            limits.allowsWalk = false
            fire(.ill, [.ill], limits)
        } else if wellbeing.needsEasyDay || wellbeing.isEasyOnly || wellbeing.isFirstRunShort {
            var limits = wellbeing.needsEasyDay || wellbeing.isEasyOnly ? Self.easyDay : Limits()
            limits.maxRunKm = firstRunKm
            fire(
                .ill,
                [
                    wellbeing.wasEmergency
                        ? .easyDayAfterEmergency : wellbeing.isEasyOnly ? .easyOnly : .easyDayAfterIll
                ], limits)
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

        // R12, for today and for the days after it.
        var startLimits = Limits()
        var startReasons: [RuleReason] = []
        if let away {
            startReasons.append(.backFromBreak(away))
            startLimits.blockedRuns = .quality
            startLimits.isRunWalk = away.isRunWalk
            startLimits.maxWeekKm = away.maxWeekKm
        }
        if let startWeek {
            startReasons.append(.runWalkStart(week: startWeek))
            startLimits.blockedRuns = .hard
            startLimits.isRunWalk = true
        }
        if log.needsLongestRun(on: day) {
            startReasons.append(.longestRunNotSaid)
            startLimits.blockedRuns.formUnion(.hard)
        }
        if startWeek != nil || (away != nil && away?.maxWeekKm == nil) {
            startLimits.runsPerWeek = training.startRunsPerWeek
            startLimits.restDayBetweenRuns = true
            // Three short runs, or the week that the longest run is the usual share of.
            startLimits.maxWeekKm = Limits.lowest(
                startLimits.maxWeekKm,
                max(
                    training.runCapFloorKm * Double(training.startRunsPerWeek),
                    (log.longestKm(on: day) ?? 0) / config.plan.longShareMax))
        }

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
            let row = log.daysInRow(before: day, config: training)
            if row >= training.maxDaysInRow { fire(.restDue, [.daysInRow(row)], .rest) }
            // R7 and R8
            let isRunDown = caution.points >= config.caution.rest
            let isCautious = caution.points >= config.caution.easy
            if isRunDown {
                var limits = Limits.rest
                limits.ride = .none
                fire(.runDown, [.caution(points: caution.points, caution.signs)], limits)
            }
            // A level only adds to what the points do.
            let level = config.plan.level
            let asksRest = !isRunDown && level.isRest(after: recovery)
            if asksRest {
                var limits = Limits.rest
                limits.ride = .none
                fire(.runDown, [.recoveryForLevel(.recoveryVeryLow, level)], limits)
            }
            let asksEasy = !isCautious && !asksRest && level.isEasy(after: recovery)
            var easy = isCautious && !isRunDown || asksEasy ? Limits.easy : Limits()
            var reasons: [RuleReason] = []
            if isCautious, !isRunDown {
                reasons.append(.caution(points: caution.points, caution.signs))
            } else if asksEasy {
                reasons.append(.recoveryForLevel(.recoveryLow, level))
            }
            // Early in the morning the plan stands, and the pick is made again once the night is in.
            let isWaiting = recovery?.status == .waiting && wellbeing.feel == nil
            if recovery?.score?.heartBand == nil, wellbeing.feel != .fine, !isWaiting {
                easy.blockedRuns.insert(.quality)
                reasons.append(.nothingSaysFine)
            }
            if !reasons.isEmpty { fire(.takeItEasy, reasons, easy) }
            // R9
            let yesterday = day.adding(days: -1)
            var spacing: [RuleReason] = []
            if log.hasHardRun(on: yesterday) { spacing.append(.hardRunYesterday) }
            if log[yesterday]?.hasHeavyLegs == true { spacing.append(.heavyLegsYesterday) }
            // What was seen says more than what may be missing.
            if spacing.isEmpty, log[yesterday] == nil || log.isOpen(yesterday) {
                spacing.append(.yesterdayUnknown)
            }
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
            if !startReasons.isEmpty {
                var limits = startLimits
                if let week = limits.maxWeekKm {
                    // Before anything is known there is nothing to count.
                    limits.maxRunKm = log.kmLeft(
                        on: day, of: week, since: away?.maxWeekKm == nil ? log.from : nil)
                    if limits.maxRunKm == 0 { limits.blockedRuns.formUnion(.training) }
                }
                // A day that hasn't synced may have had a run. One from before anything is known
                // would rule out running for good.
                limits.spaceRuns(on: day, log, unknownWasRun: log.from.map { $0 < day } ?? false)
                fire(.backFromBreak, startReasons, limits)
            }
            // R13. The week's distances are the taper's. Until the app knows what is in a lift, every one
            // counts as leg lifting.
            if let days = input.daysToRace, (1...7).contains(days) {
                fire(.raceWeek, [.raceSoon(days: days)], .raceWeek(days: days))
            }
            // R14
            if let available = input.minutesAvailable, let needed = input.minutesNeeded, available < needed {
                var limits = Limits()
                limits.maxMinutes = available
                fire(.time, [.shortOfTime(minutes: available, needed: needed)], limits)
            }
            if input.daysSinceDerived > config.plan.derivedMaxDays {
                fire(.oldData, [.oldData(days: input.daysSinceDerived)], .easy)
            }
        }

        var missing: [MissingInput] = []
        if recovery?.score?.heartBand == nil { missing.append(.recoveryScore) }
        if recovery?.hoursAsleep == nil { missing.append(.hoursAsleep) }
        if wellbeing.feel == nil { missing.append(.feel) }
        missing += pain.filter(\.needsCheckIn).map { .painCheckIn(issueID: $0.issueID) }
        if log.weekKm(on: day) == nil { missing.append(.training) }
        if log.needsLongestRun(on: day) { missing.append(.longestRun) }

        // If what someone qualified said has room for it.
        let worse = pain.filter { $0.state == .worse && $0.area.affectsRunning }
        let isShortRunLeft =
            undescribed == nil && !worse.isEmpty && worse.allSatisfy(\.allowsShortRunByHand)
            && !Limits.strictest(worse.map(\.limits)).isWeekFull(on: day, log)
            && !log.hasRun(from: day, through: day)

        self.day = day
        self.fired = fired
        self.isShortRunLeft = isShortRunLeft
        var later = Limits.strictest(pain.map(\.laterLimits) + [startLimits])
        if let first = fired.first, first.rule == .emergency { later.tighten(with: first.limits) }
        if wellbeing.isEasyOnly { later.tighten(with: Self.easyDay) }
        self.later = later
        self.start = startLimits
        self.startWeek = startWeek
        self.isBackFromEmergency = wellbeing.wasEmergency
        self.isEasyOnly = wellbeing.isEasyOnly
        self.wellbeing = wellbeing
        self.firstRunKm = firstRunKm
        self.caution = caution
        self.pain = pain
        self.runCapKm = cap
        self.kmToday = log.allKm(on: day)
        self.acwr = ratio
        self.missing = missing
    }
}
