import Foundation

/// What the fold needs to know beside the check-ins.
struct PainContext {
    let issue: PainIssue
    /// Without the ones that were corrected, oldest first.
    let visits: [Visit]
    let log: DayLog
    let config: PainConfig
    let training: TrainingConfig
}

/// One issue, worked out day by day from the day it was opened.
struct PainFold: Sendable {
    private(set) var day: LocalDate
    private(set) var state: PainState
    /// The day `state` began.
    private(set) var since: LocalDate
    private(set) var cause: PainCause
    private(set) var tissue: Tissue
    /// Opened, or cleared by a visit. Time limits count from here.
    private(set) var start: LocalDate

    // Why it is `stop`. It ends when nothing is left.
    /// With the last time each was reported.
    private(set) var stopSigns: [PainSign: Date] = [:]
    private var stoppedByTime: PainCause?
    private(set) var isToldNotToRun = false
    private var isRidingOK = false
    private var noRunUntil: LocalDate?

    /// From the latest visit that named any.
    private var visitLimits: Visit.Limits?
    private var visitLimitsFrom: LocalDate?
    /// The last 14 days since `start`, one entry a day.
    private(set) var recent: [Facts] = []
    /// The last few sessions that load the area.
    private var sessions: [Session] = []
    private var settledMornings = 0
    /// `watch` or `worse` without a break, for the 21-day rule.
    private var unsettledSpell: Spell?
    private var worseSpell: Spell?

    /// Runs in a row within limits and settled by the next morning.
    private(set) var goodRuns = 0
    private(set) var painFreeRuns = 0
    private(set) var goodRunDays: [LocalDate] = []
    /// Runs before the issue was opened that hurt.
    private(set) var badRunDays: [LocalDate] = []
    /// Bone edge: runs over the limit that still hold the distance down.
    private(set) var overLimitRunDays: [LocalDate] = []
    private(set) var openedAsManaged = false
    /// Opened as `managed`, and the first 7 days haven't been passed yet.
    private(set) var isHeld: Bool
    private(set) var hasBeenWorse: Bool
    /// Cleared by a visit, or told not to run for a time that has passed.
    private var hasStartedOver = false
    /// Back after a stop of a week or more, and not `worse` since.
    private(set) var isBackFromTimeOff = false
    /// The day `worse` or `stop` ended. The first run after it is a short one.
    private(set) var limitsFirstRunFrom: LocalDate?
    /// The latest answer about walking was "no pain". A healing bone needs it before any run.
    private(set) var walksPainFree = false
    /// The last lift that loads the area stayed low, and is known to have settled by morning.
    private(set) var lastLiftWentWell = false
    // From the last answer about it. No answer today doesn't mean it's over.
    private(set) var walkingHurts = false
    /// Limping when running, since it got `worse`. Only a run could show that it's over, so this
    /// holds until `worse` ends.
    private(set) var limpsRunning = false
    private var isSwollen = false
    private var lastRideWasOver = false

    struct Facts: Sendable {
        let day: LocalDate
        var during: Int?
        var morning: Int?
        /// Over the limit, not settled, or with a sign.
        var isBad = false
        /// One check-in within limits and settled this morning. The evening after a session and the
        /// morning after it are one check-in, not two.
        var counts = false
        /// This morning's number and signs are in.
        var isAnswered = false
        /// Any sign that walking hurts, quiet or not.
        var hurtsWalking = false
        var isSwollen = false

        var worst: Int? { [during, morning].compactMap(\.self).max() }
    }

    private struct Session: Sendable {
        var id: String?
        var day: LocalDate
        var kind: PainSession.Kind?
        var during: Int?
        var isOver = false
        var hasSigns = false
        var signsAnswered = false
        /// A morning after it is known.
        var isJudged = false
        var isCounted = false

        static func mayBeLift(_ kind: PainSession.Kind?) -> Bool { kind == .lift || kind == nil }
    }

    /// Days in a row in `watch` or `worse`. Only days with enough check-ins around them count,
    /// so nobody is stopped for silence.
    private struct Spell: Sendable {
        let since: LocalDate
        var days = 0
        var firstCounted: LocalDate?
        var lastCounted: LocalDate?
        var duringSum = 0
        var duringCount = 0
        var morningSum = 0
        var morningCount = 0

        mutating func count(through day: LocalDate, _ facts: [Facts]) {
            var next = max(since, day.adding(days: -6))
            if let lastCounted { next = max(next, lastCounted.adding(days: 1)) }
            while next <= day {
                days += 1
                let first = firstCounted ?? next
                firstCounted = first
                lastCounted = next
                if next.days(since: first) < 7, let entry = facts.first(where: { $0.day == next }) {
                    if let value = entry.during {
                        (duringSum, duringCount) = (duringSum + value, duringCount + 1)
                    }
                    if let value = entry.morning {
                        (morningSum, morningCount) = (morningSum + value, morningCount + 1)
                    }
                }
                next = next.adding(days: 1)
            }
        }
    }

    // MARK: Opening

    init(opening context: PainContext, checkIns: [SeenCheckIn]) {
        let issue = context.issue
        let config = context.config
        day = issue.openedOn
        since = issue.openedOn
        start = issue.openedOn
        state = .watch
        cause = .new
        tissue = issue.area.tissue(for: issue.tissueAnswer)
        isHeld = false
        hasBeenWorse = false

        // A visit from before the issue was opened: the user saw someone and logs it now.
        for visit in context.visits where visit.date < issue.openedOn {
            tissue = visit.tissue ?? tissue
            takeLimits(of: visit)
            if case .noRunning(let until) = visit.result {
                isToldNotToRun = true
                noRunUntil = until
                isRidingOK = visit.ridingOK ?? false
            } else {
                isToldNotToRun = false
            }
        }

        let had = issue.alreadyHad
        let worst = had.map { max($0.usualDuring, $0.usualMorning) }
        var triggers: [PainCause] = []
        let signs = issue.signs.on(reportedOn: issue.openedOn)
        for (sign, at) in signs.sorted(by: { $0.key < $1.key })
        where !isQuiet(sign, on: issue.openedOn, .distantPast, pain: worst, context) {
            if sign.leads(to: issue.area) == .stop {
                stopSigns[sign] = at
            } else {
                triggers.append(.sign(sign))
            }
            if sign.suspectsBone(in: issue.area) { tissue = .boneStress }
        }
        if let worst, worst >= config.severe, stopSigns[.severePain] == nil {
            stopSigns[.severePain] = .distantPast
        }
        walkingHurts = signs.keys.contains(where: \.hurtsWalking)
        limpsRunning = signs.keys.contains(.limpRunning)
        isSwollen = signs.keys.contains(where: \.isSwelling)

        if let had {
            let limit = maxPain(on: issue.openedOn, config)
            let isOver = had.usualDuring > limit
            let isSettled = had.usualMorning <= settledMax(config)
            if had.trend == .worse { triggers.append(.gettingWorse) }
            if had.usualMorning > limit { triggers.append(.morningOverLimit) }
            if isOver, !isSettled { triggers.append(.overLimitNotSettled) }
            if issue.openedOn.days(since: had.since) >= config.knownMinDays, !isOver, isSettled,
                hasEnoughHistory(issue, config), tissue != .boneStress
            {
                state = .managed
                cause = .alreadyHad
                isHeld = true
                openedAsManaged = true
            } else if isOver || !isSettled {
                cause = .notWithinLimits
            } else {
                cause = .tooLittleToTell
            }
        }
        if isStopped { enterStop() }
        advance(to: issue.openedOn, checkIns, context, openedWith: triggers)
    }

    private func hasEnoughHistory(_ issue: PainIssue, _ config: PainConfig) -> Bool {
        let before = issue.before
        let (weeks, least) =
            issue.area.affectsRunning
            ? ([before.runDaysLastWeek, before.runDaysWeekBefore], config.knownMinRuns)
            : ([before.liftDaysLastWeek, before.liftDaysWeekBefore], config.knownMinLifts)
        return weeks.allSatisfy { ($0 ?? 0) >= least }
    }

    // MARK: One day

    /// Moves on to `day`, which is the day after `self.day`, or the opening day itself.
    mutating func advance(
        to day: LocalDate, _ checkIns: [SeenCheckIn], _ context: PainContext, openedWith: [PainCause] = []
    ) {
        self.day = day
        recent.append(Facts(day: day))
        recent.removeAll { day.days(since: $0.day) >= 14 }
        var triggers = openedWith
        endNoRunning(context)

        var left = checkIns
        for visit in context.visits where visit.date == day {
            take(left.filter { $0.at <= visit.at }, context, &triggers)
            left.removeAll { $0.at <= visit.at }
            if apply(visit, isBadDay: !triggers.isEmpty || recent.last!.isBad, context) { triggers = [] }
        }
        take(left, context, &triggers)
        endNoRunning(context)
        settle(triggers, context)
    }

    /// Works out the state at the end of the day.
    private mutating func settle(_ found: [PainCause], _ context: PainContext) {
        let config = context.config
        var triggers = found
        // Speed waits for new runs within limits.
        if !triggers.isEmpty || recent.last!.isBad { (goodRuns, painFreeRuns) = (0, 0) }
        if !isStopped {
            if averageUp(atLeast: config.minCheckIns).map({ $0 >= config.averageUpToWorse }) ?? false {
                triggers.append(.averageUp)
            }
            // The 5 days after a strain don't restart the wait for settled mornings.
            if !triggers.isEmpty {
                settledMornings = 0
            } else if let morning = recent.last?.morning, context.issue.strainedOn.map({ day > $0 }) ?? true {
                if morning > settledMax(config) {
                    settledMornings = 0
                } else if recent.last!.isAnswered {
                    settledMornings += 1
                }
            }
            if isStrained(context.issue, config) { triggers.append(.suddenStrain) }

            if let trigger = triggers.first {
                enter(.worse, trigger)
            } else if state == .worse {
                if settledMornings >= config.settledMornings {
                    enter(.watch, .settled)
                    limitsFirstRunFrom = day
                } else {
                    cause = .notYetSettled
                }
            } else {
                let calm = calmState(context)
                enter(calm.state, calm.cause)
                if state <= .managed, day.days(since: start) >= config.knownHoldDays { isHeld = false }
            }
            countSpells(context)
        }
        if isStopped { enterStop() }
        if state >= .worse { (hasBeenWorse, isBackFromTimeOff) = (true, false) } else { limpsRunning = false }
    }

    private var isStopped: Bool {
        !stopSigns.isEmpty || isToldNotToRun || stoppedByTime != nil
    }

    /// Someone said "no running, but riding is fine", and that is the only reason to stop.
    private var isOnlyRunningOut: Bool {
        isToldNotToRun && isRidingOK && stopSigns.isEmpty && stoppedByTime == nil
    }

    /// Whether a ride in this state may be planned, or only offered, or neither.
    var ride: RideLimit {
        let isOut = walkingHurts || isSwollen || lastRideWasOver
        return switch state {
        case .stop: isOnlyRunningOut && !isOut ? .planned : .none
        case .worse: isOut ? .none : .optional
        case .watch, .managed, .resolved: .planned
        }
    }

    private mutating func enterStop() {
        enter(
            .stop,
            stopSigns.keys.min { Self.order($0) < Self.order($1) }.map { .sign($0) } ?? stoppedByTime
                ?? .toldNotToRun)
        unsettledSpell = nil
        worseSpell = nil
    }

    /// The order to name them in: as listed in the rules, most serious first.
    private static func order(_ sign: PainSign) -> Int { PainSign.allCases.firstIndex(of: sign)! }

    private mutating func enter(_ state: PainState, _ cause: PainCause) {
        if state != self.state { since = day }
        self.state = state
        self.cause = cause
    }

    /// `managed`, `watch` or `resolved`, when nothing points to `worse`.
    private func calmState(_ context: PainContext) -> (state: PainState, cause: PainCause) {
        let config = context.config
        let calmMax = tissue == .boneStress ? 0 : config.resolvedMax
        if state == .resolved, !isLimitedByVisit(config), let now = recent.last, !now.isBad,
            (now.worst ?? 0) <= calmMax
        {
            return (.resolved, .calm)
        }
        let daysIn = day.days(since: start)
        let isCalm = recent.allSatisfy { !$0.isBad && ($0.worst ?? 0) <= calmMax }
        if daysIn >= config.resolvedAfterDays, isCalm, recent.count(where: \.counts) >= config.minCheckIns,
            canClose(context)
        {
            return (.resolved, .calm)
        }

        let week = recent.filter { day.days(since: $0.day) < 7 }
        // The first week of an issue opened as managed is judged as a whole.
        let window = isHeld && state == .managed ? recent : week
        if window.contains(where: \.isBad) { return (.watch, .notWithinLimits) }
        if let up = averageUp(atLeast: 1), up > config.averageUpToWatch { return (.watch, .notWithinLimits) }
        if isHeld, state == .managed, daysIn < config.knownHoldDays { return (.managed, .alreadyHad) }
        let needed = state == .managed && !isHeld ? 1 : config.minCheckIns
        if daysIn >= config.managedAfterDays, window.count(where: \.counts) >= needed {
            return (.managed, .withinLimits)
        }
        return (.watch, state == .watch && daysIn < config.managedAfterDays ? cause : .tooLittleToTell)
    }

    /// Two weeks of calm close an issue, but not before its last limits have run out.
    private func canClose(_ context: PainContext) -> Bool {
        let config = context.config
        if isLimitedByVisit(config) { return false }
        switch tissue {
        case .boneEdge: return managedDays >= config.boneEdgeQualityAfterDays
        case .boneStress:
            let before = context.issue.before
            if context.training.isUsualWeek(before.usualWeekKm) { return isBackToHalf(context) }
            // No week to come back to, or nobody knows it. Running has to have gone well then,
            // unless there was none for a long time.
            return managedDays >= config.boneEdgeQualityAfterDays
                && (before.hasRunIn90Days == false || goodRuns >= config.runsBeforeQuality)
        case .tendon, .joint, .muscle: return true
        }
    }

    /// Someone qualified set limits that still hold. Without an end date they hold until the
    /// issue closes, which takes as long after a visit as after a bad day.
    private func isLimitedByVisit(_ config: PainConfig) -> Bool {
        guard let limits = limits(on: day), let visitLimitsFrom else { return false }
        return limits.until != nil || day.days(since: visitLimitsFrom) < config.resolvedAfterDays
    }

    /// Days in a row `managed`, up to today.
    var managedDays: Int { state == .managed ? day.days(since: since) : 0 }

    /// A healing bone: this week's running is back to half the old week. A race doesn't count,
    /// and unknown is no.
    func isBackToHalf(_ context: PainContext) -> Bool {
        guard let week = context.log.weekKm(on: day, races: false),
            let old = context.issue.before.usualWeekKm, context.training.isUsualWeek(old)
        else { return false }
        return week >= old * context.config.boneStressQualityShare
    }

    /// The last 14 days, all at 0, with enough check-ins to know.
    func isPainFreeFortnight(_ config: PainConfig) -> Bool {
        day.days(since: start) >= config.resolvedAfterDays
            && recent.allSatisfy { !$0.isBad && ($0.worst ?? 0) == 0 }
            && recent.count(where: \.counts) >= config.minCheckIns
    }

    // MARK: Check-ins

    private mutating func take(
        _ checkIns: [SeenCheckIn], _ context: PainContext, _ triggers: inout [PainCause]
    ) {
        guard !checkIns.isEmpty else { return }
        let config = context.config
        let limit = maxPain(on: day, config)
        let settled = settledMax(config)
        let now = recent.count - 1

        // Signs first. They count whatever the numbers say.
        var hasSigns: [Bool] = []
        for checkIn in checkIns {
            var counted: [PainSign] = []
            for (sign, reportedAt) in checkIn.signs.sorted(by: { Self.order($0.key) < Self.order($1.key) })
            where !isCovered(sign, reportedAt, checkIn, context) {
                if sign.leads(to: context.issue.area) == .stop {
                    stopSigns[sign] = max(reportedAt, stopSigns[sign] ?? .distantPast)
                    if sign.suspectsBone(in: context.issue.area) { tissue = .boneStress }
                } else {
                    triggers.append(.sign(sign))
                }
                counted.append(sign)
            }
            hasSigns.append(!counted.isEmpty)
            if checkIn.signs.keys.contains(where: \.hurtsWalking) {
                walksPainFree = false
                recent[now].hurtsWalking = true
            }
            if checkIn.signs.keys.contains(where: \.isSwelling) { recent[now].isSwollen = true }
            if checkIn.signs.keys.contains(.limpRunning) { limpsRunning = true }
        }
        if !stopSigns.isEmpty { enterStop() }

        let seen = Array(zip(checkIns, hasSigns))
        if hasSigns.contains(true) { recent[now].isBad = true }

        // This morning, and the session before it.
        for (checkIn, signs) in seen where checkIn.isMorning {
            guard let during = checkIn.during else { continue }
            let index =
                find(checkIn.session)
                ?? begin(
                    checkIn.session?.id, on: min(checkIn.session?.day ?? day.adding(days: -1), day),
                    checkIn.session?.kind)
            note(
                during.value, limit, at: index, signs: signs, answered: checkIn.signsAnswered, &triggers,
                context)
        }
        if let morning = seen.compactMap({ $0.0.thisMorning?.value }).max() {
            let mornings = seen.filter { $0.0.thisMorning != nil }
            let isClear = !mornings.contains { $0.1 || !$0.0.signsAnswered }
            recent[now].morning = max(morning, recent[now].morning ?? 0)
            recent[now].isAnswered = recent[now].isAnswered || mornings.contains { $0.0.signsAnswered }
            if morning > limit { triggers.append(.morningOverLimit) }
            if morning > settled { recent[now].isBad = true }
            if morning > 0 {
                walksPainFree = false
            } else if isClear, !recent[now].hurtsWalking {
                walksPainFree = true
            }
            if isClear, !recent[now].isBad { recent[now].counts = true }
            judge(morning, isClear: isClear, context, &triggers)
        }

        // Sessions since then.
        for (checkIn, signs) in seen where !checkIn.isMorning {
            let index = begin(
                checkIn.session?.id, on: min(checkIn.session?.day ?? day, day), checkIn.session?.kind)
            if signs {
                sessions[index].hasSigns = true
                goodRuns = 0
                painFreeRuns = 0
            }
            if let during = checkIn.during {
                note(
                    during.value, limit, at: index, signs: signs, answered: checkIn.signsAnswered, &triggers,
                    context)
            }
        }

        // What today's answers say stays until the next day with an answer. The opening is one too.
        let today = recent[now]
        let isNews = today.isAnswered && day > context.issue.openedOn
        walkingHurts = today.hurtsWalking || (walkingHurts && !isNews)
        isSwollen = today.isSwollen || (isSwollen && !isNews)
        // A session nobody can name may have been a ride. Two on one day have no known order.
        let rides = sessions.filter {
            $0.during != nil && ($0.kind == .ride || ($0.kind == nil && $0.isOver))
        }
        if let last = rides.map(\.day).max() {
            lastRideWasOver = rides.contains { $0.day == last && $0.isOver }
        }
    }

    /// The session a morning check-in is about, if it is known already.
    private func find(_ about: PainSession?) -> Int? {
        guard let about else { return sessions.indices.last { !sessions[$0].isJudged } }
        return sessions.indices.last {
            let known = sessions[$0]
            if let id = about.id, let knownID = known.id { return id == knownID }
            return about.day == known.day && (known.kind == nil || known.kind == about.kind)
        }
    }

    private mutating func begin(_ id: String?, on day: LocalDate, _ kind: PainSession.Kind?) -> Int {
        // Not known until the next morning.
        if Session.mayBeLift(kind) { lastLiftWentWell = false }
        sessions = sessions.suffix(5) + [Session(id: id, day: day, kind: kind)]
        return sessions.count - 1
    }

    /// Writes down the pain during a session. A second answer can only raise it.
    private mutating func note(
        _ during: Int, _ limit: Int, at index: Int, signs: Bool, answered: Bool,
        _ triggers: inout [PainCause], _ context: PainContext
    ) {
        let now = recent.count - 1
        recent[now].during = max(during, recent[now].during ?? 0)
        var noted = sessions[index]
        defer { sessions[index] = noted }
        noted.during = max(during, noted.during ?? 0)
        noted.hasSigns = noted.hasSigns || signs
        noted.signsAnswered = noted.signsAnswered || answered
        if during > limit {
            recent[now].isBad = true
            if !noted.isOver {
                noted.isOver = true
                noted.isJudged = false
                if wasOverBefore(index) { triggers.append(.overLimitTwice) }
                if tissue == .boneStress { triggers.append(.painOnHealingBone) }
                if noted.kind == .run || noted.kind == nil { overLimitRunDays.append(noted.day) }
            }
        }
        if noted.isOver || noted.hasSigns {
            goodRuns = 0
            painFreeRuns = 0
            if noted.day < context.issue.openedOn { badRunDays.append(noted.day) }
        }
        if Session.mayBeLift(noted.kind), during > context.config.settledMax { lastLiftWentWell = false }
    }

    /// The session before was over the limit too. Two on one day have no known order, so they
    /// stand together. A session nobody rated doesn't break the row.
    private func wasOverBefore(_ index: Int) -> Bool {
        let others = sessions.indices.filter { $0 != index && sessions[$0].during != nil }.map {
            sessions[$0]
        }
        let day = sessions[index].day
        guard let before = others.filter({ $0.day < day }).map(\.day).max() else {
            return others.contains { $0.day == day && $0.isOver }
        }
        return others.contains { $0.isOver && ($0.day == day || $0.day == before) }
    }

    /// The first known morning after a session says whether it settled.
    private mutating func judge(
        _ morning: Int, isClear: Bool, _ context: PainContext, _ triggers: inout [PainCause]
    ) {
        let isSettled = morning <= settledMax(context.config)
        for index in sessions.indices where !sessions[index].isJudged && sessions[index].day < day {
            sessions[index].isJudged = true
            let judged = sessions[index]
            if !isSettled {
                goodRuns = 0
                painFreeRuns = 0
                if judged.isOver { triggers.append(.overLimitNotSettled) }
                if judged.day < context.issue.openedOn { badRunDays.append(judged.day) }
            }
            // Only the morning right after can show that it settled by morning.
            let isGood =
                isSettled && isClear && judged.during != nil && !judged.isOver && !judged.hasSigns
                && judged.signsAnswered && day.days(since: judged.day) == 1
            if Session.mayBeLift(judged.kind) {
                lastLiftWentWell = isGood && judged.during! <= context.config.settledMax
            }
            guard isGood, !judged.isCounted else { continue }
            sessions[index].isCounted = true
            guard judged.kind == .run else { continue }
            goodRuns += 1
            painFreeRuns = judged.during == 0 ? painFreeRuns + 1 : 0
            if goodRuns >= context.config.boneEdgeRunsAfterOver { overLimitRunDays = [] }
            goodRunDays = Array((goodRunDays + [judged.day]).suffix(5))
        }
    }

    /// Looked at in a visit before it was reported here, or kept quiet by one.
    private func isCovered(
        _ sign: PainSign, _ reportedAt: Date, _ checkIn: SeenCheckIn, _ context: PainContext
    ) -> Bool {
        if isQuiet(sign, on: checkIn.day, reportedAt, pain: checkIn.worst, context) { return true }
        return context.visits.contains { visit in
            // The visit has been applied already, and the check-in was edited later.
            guard visit.signs.contains(sign), visit.date == day, visit.at < checkIn.at else { return false }
            return checkIn.day < visit.date || (checkIn.day == visit.date && reportedAt <= visit.at)
        }
    }

    /// Reported after a visit that looked at it, not long ago, and it hurts no more than then.
    /// Unknown pain could be higher than at the visit, so then the sign counts.
    private func isQuiet(
        _ sign: PainSign, on day: LocalDate, _ reportedAt: Date, pain: Int?, _ context: PainContext
    ) -> Bool {
        guard sign.canBeQuiet, let pain else { return false }
        return context.visits.contains { visit in
            visit.signs.contains(sign) && visit.date <= self.day
                && (visit.date < day || (visit.date == day && visit.at < reportedAt))
                && day.days(since: visit.date) < context.config.reviewQuietDays
                && pain < visit.painThatDay + context.config.reviewExtraPain
        }
    }

    // MARK: Visits

    /// Returns whether the issue started fresh.
    private mutating func apply(_ visit: Visit, isBadDay: Bool, _ context: PainContext) -> Bool {
        let isNewBoneInjury = visit.tissue == .boneStress && tissue != .boneStress
        tissue = visit.tissue ?? tissue
        takeLimits(of: visit)
        // Not one that was reported after the visit, for an earlier day or at the opening.
        stopSigns = stopSigns.filter { sign, at in !visit.signs.contains(sign) || at > visit.at }
        stoppedByTime = nil
        switch visit.result {
        case .noRunning(let until):
            isToldNotToRun = true
            noRunUntil = until
            isRidingOK = visit.ridingOK ?? false
            return false
        case .ok, .withdrawn:
            isToldNotToRun = false
            noRunUntil = nil
            // A sign they didn't look at still stands.
            guard stopSigns.isEmpty else { return false }
            // Nothing to clear: it was going well.
            if state <= .managed, !isBadDay, !isNewBoneInjury { return false }
            startOver(context.config)
            return true
        }
    }

    /// Limits from an earlier visit stay when a later one names none.
    private mutating func takeLimits(of visit: Visit) {
        guard let limits = visit.limits, !limits.isEmpty else { return }
        visitLimits = limits
        visitLimitsFrom = visit.date
    }

    private mutating func endNoRunning(_ context: PainContext) {
        guard isToldNotToRun, let noRunUntil, day >= noRunUntil else { return }
        isToldNotToRun = false
        self.noRunUntil = nil
        if stopSigns.isEmpty, stoppedByTime == nil { startOver(context.config) }
    }

    /// Fresh in `watch`, with time limits counted from today. The hold on an issue that was
    /// opened as managed stays until its first good week.
    private mutating func startOver(_ config: PainConfig) {
        isBackFromTimeOff = state == .stop && day.days(since: since) >= config.timeOffDays
        enter(.watch, .clearedByVisit)
        since = day
        start = day
        limitsFirstRunFrom = day
        hasBeenWorse = true
        hasStartedOver = true
        recent = [
            Facts(
                day: day, isAnswered: recent.last?.isAnswered ?? false,
                hurtsWalking: recent.last?.hurtsWalking ?? false)
        ]
        sessions = []
        settledMornings = 0
        unsettledSpell = nil
        worseSpell = nil
        goodRuns = 0
        painFreeRuns = 0
        overLimitRunDays = []
        lastLiftWentWell = false
        lastRideWasOver = false
    }

    // MARK: Numbers

    /// The most pain that is fine during a session.
    func maxPain(on day: LocalDate, _ config: PainConfig) -> Int {
        if tissue == .boneStress { return 0 }
        if let theirs = limits(on: day)?.maxPain { return min(theirs, config.ceiling) }
        return switch tissue {
        case .tendon: config.tendonMax
        case .joint: config.jointMax
        case .muscle: config.muscleMax
        case .boneEdge: config.boneEdgeMax
        case .boneStress: 0
        }
    }

    func settledMax(_ config: PainConfig) -> Int { tissue == .boneStress ? 0 : config.settledMax }

    /// What someone qualified set, while it holds.
    func limits(on day: LocalDate) -> Visit.Limits? {
        visitLimits.flatMap { limits in limits.until.map { day < $0 } ?? true ? limits : nil }
    }

    /// A visit after the strain replaces the 5 days.
    func isStrained(_ issue: PainIssue, _ config: PainConfig) -> Bool {
        guard let strainedOn = issue.strainedOn, !hasStartedOver else { return false }
        return day.days(since: strainedOn) < config.muscleStrainDays
    }

    /// How much the 7-day average of morning pain is up on the week before. `nil` if either
    /// week has fewer mornings than asked for.
    private func averageUp(atLeast least: Int) -> Double? {
        func average(_ range: Range<Int>) -> Double? {
            let values = recent.filter { range.contains(day.days(since: $0.day)) }.compactMap(\.morning)
            return values.count >= max(1, least) ? Double(values.reduce(0, +)) / Double(values.count) : nil
        }
        guard let now = average(0..<7), let before = average(7..<14) else { return nil }
        return now - before
    }

    private mutating func countSpells(_ context: PainContext) {
        let config = context.config
        guard state == .watch || state == .worse else {
            unsettledSpell = nil
            worseSpell = nil
            return
        }
        var unsettled = unsettledSpell ?? Spell(since: day)
        var worse = state == .worse ? worseSpell ?? Spell(since: day) : nil
        defer { (unsettledSpell, worseSpell) = (unsettled, worse) }

        let week = recent.filter { day.days(since: $0.day) < 7 }
        guard week.count(where: \.isAnswered) >= config.minCheckIns else { return }
        unsettled.count(through: day, recent)
        worse?.count(through: day, recent)
        // Today is counted too, so 14 days have passed when the count is 15.
        if let worse, worse.days > config.worseDaysToStop {
            stoppedByTime = .worseTooLong
        } else if unsettled.days > config.watchDaysToStop,
            !isBetter(week, than: unsettled, by: config.betterBy)
        {
            stoppedByTime = .notImproving
        }
    }

    /// Better than in the first week: one of the two averages fell and the other didn't rise.
    private func isBetter(_ week: [Facts], than first: Spell, by step: Double) -> Bool {
        func change(_ values: [Int], _ sum: Int, _ count: Int) -> Double? {
            guard !values.isEmpty, count > 0 else { return nil }
            return Double(values.reduce(0, +)) / Double(values.count) - Double(sum) / Double(count)
        }
        let changes = [
            change(week.compactMap(\.during), first.duringSum, first.duringCount),
            change(week.compactMap(\.morning), first.morningSum, first.morningCount),
        ].compactMap(\.self)
        return changes.contains { $0 <= -step } && !changes.contains { $0 >= step }
    }
}

/// A merged check-in, on the day it is folded in.
struct SeenCheckIn: Sendable {
    /// The day it is about: after a session, the session's day, also when it was saved after
    /// midnight.
    let day: LocalDate
    let isMorning: Bool
    let session: PainSession?
    let during: PainLevel?
    let thisMorning: PainLevel?
    let signsAnswered: Bool
    /// The ones that are on, with the last time each was reported.
    let signs: [PainSign: Date]

    init(_ checkIn: PainCheckIn, severeAt: Date?) {
        var session = checkIn.session
        if case .afterSession(let id) = checkIn.moment, session?.id == nil {
            session = session.map { PainSession(id: id, day: $0.day, kind: $0.kind) }
        }
        isMorning = checkIn.moment == .morning
        day = isMorning ? checkIn.day : min(checkIn.day, session?.day ?? checkIn.day)
        self.session = session
        during = checkIn.during
        thisMorning = checkIn.thisMorning
        signsAnswered = checkIn.signsAnswered
        var signs = checkIn.signs.on(reportedOn: checkIn.day)
        if let severeAt { signs[.severePain] = max(severeAt, signs[.severePain] ?? .distantPast) }
        self.signs = signs
    }

    /// The latest answer in it.
    var at: Date { ([during?.at, thisMorning?.at].compactMap(\.self) + signs.values).max() ?? .distantPast }
    var worst: Int? { [during?.value, thisMorning?.value].compactMap(\.self).max() }
}
