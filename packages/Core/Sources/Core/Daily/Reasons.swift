// Why, in one sentence. Each one is about the thing that decided the pick.
extension Decision {
    /// The first rule that ruled out what the plan had. If none did, the plan's own reason.
    func reason(
        _ pick: Workout, _ changes: [WorkoutChange], _ laid: LaidWeek, _ tomorrow: WeekDay
    ) -> Reason {
        // These have the first word, whatever the plan had.
        for fired in rules.fired where fired.rule == .emergency || fired.reasons.contains(.ill) {
            let cause = cause(fired)
            return Reason(text: cause.text, rule: .daily(fired.rule), uses: cause.uses)
        }
        if isDone { return Reason(text: "Done for today.", rule: .daily(.alreadyTrained), uses: [.week]) }
        if pick.kind == .race { return Reason(text: "Race day.", rule: .plan, uses: [.race]) }

        if let reason = liftRestReason(pick, laid) { return reason }
        guard let was = planned.first, !(was.kind == pick.kind && was.kind == .rest) else {
            return planReason(pick, laid, tomorrow)
        }
        if was.kind != pick.kind {
            var blocker = rules.fired.first { $0.limits.rulesOut(was) }
            if blocker == nil, was.kind == .lift, pick.kind == .easy || pick.kind == .ride {
                // On a day with caution signs these come before a lift.
                blocker = rules.fired.first {
                    $0.reasons.contains { if case .caution = $0 { true } else { false } }
                }
            }
            guard let blocker else {
                let left = planner.workout(was.kind, on: day, rules.limits, minutes: minutes, log)
                let isCut = pick.kind == .easy && left.map(planner.isCutShort) == true
                return (isCut ? shorterReason(was, pick) : nil) ?? planReason(pick, laid, tomorrow)
            }
            // The advice to see someone stands alone.
            let cause = cause(blocker)
            if blocker.rule == .stop {
                return Reason(text: cause.text, rule: .daily(.stop), uses: cause.uses)
            }
            let text = "\(cause.text), so \(outcome(was, pick)).\(moved(was, changes))"
            return Reason(text: text, rule: rule(blocker), uses: cause.uses)
        }
        return shorterReason(was, pick) ?? planReason(pick, laid, tomorrow)
    }

    /// Today was for a lift, and the last one was too short ago.
    private func liftRestReason(_ pick: Workout, _ laid: LaidWeek) -> Reason? {
        guard planner.isLiftTooEarly, planner.owed.lift > 0, pick.kind != .lift, let lifted = lastLift,
            // A sore spot, for example, says why there is no lift at all.
            !rules.fired.contains(where: { $0.limits.rulesOut(Workout(.lift, title: "")) })
        else { return nil }
        // The advice to see someone stands alone.
        if let stop = rules.fired.first(where: { $0.rule == .stop }) {
            let cause = cause(stop)
            return Reason(text: cause.text, rule: .daily(.stop), uses: cause.uses)
        }
        let when = day.days(since: lifted) == 1 ? "yesterday" : "on \(lifted.weekdayName)"
        var (because, uses) = ("You lifted \(when)", [DataKind.training])
        var what = outcome(Workout(.lift, title: ""), pick)
        if pick.isLight, let fired = rules.fired.first(where: { $0.rule == .takeItEasy }) {
            let cause = cause(fired)
            // "Recovery" is no name, and neither is "You".
            let text = "\(cause.text.prefix(1).lowercased())\(cause.text.dropFirst())"
            because += text.contains(" and ") ? ", \(text)" : " and \(text)"
            uses += cause.uses.filter { !uses.contains($0) }
            what = "today is a short, easy run"
        }
        let next = laid.days.first { $0.date > day && $0.cell.hasLift }?.date
        let then =
            !config.plan.daysCanMove
            ? "Your days stay as they are, so this lift is left out."
            : next.map { "The lift moves to \(name($0))." } ?? "No later day this week has room for the lift."
        let gone = laid.leftOutForLift.map { " Your \($0.name) is left out this week." } ?? ""
        return Reason(text: "\(because), so \(what). \(then)\(gone)", rule: .plan, uses: uses)
    }

    /// The last day with a lift, if it is too short ago for another one.
    private var lastLift: LocalDate? {
        (1...config.plan.liftRestDays).map { day.adding(days: -$0) }.first { log[$0]?.lifts ?? 0 > 0 }
    }

    private func rule(_ fired: FiredRule) -> ReasonRule {
        fired.reasons.contains { if case .runWalkStart = $0 { true } else { false } }
            ? .start : .daily(fired.rule)
    }

    private func outcome(_ was: Workout, _ pick: Workout) -> String {
        switch pick.kind {
        case .rest: "rest today"
        case .easy: was.kind.isRun ? "today is easy" : "today is an easy run"
        case .lift: pick.isLight && was.kind == .lift ? "today's lift is light" : "lift today"
        case .ride: "today is an easy ride"
        case .walk: "today is a walk"
        case .long, .quality, .race: "today is your \(pick.kind.name)"
        }
    }

    /// "Quality moves to tomorrow."
    private func moved(_ was: Workout, _ changes: [WorkoutChange]) -> String {
        guard let to = changes.first(where: { $0.kind == was.kind })?.to else { return "" }
        return " \(was.kind.subject) moves to \(name(to))."
    }

    private func name(_ date: LocalDate) -> String {
        date.days(since: day) == 1 ? "tomorrow" : date.weekdayName
    }

    // MARK: The same workout, but less of it

    private func shorterReason(_ was: Workout, _ pick: Workout) -> Reason? {
        if pick.kind == .lift, pick.isLight, !was.isLight,
            let fired = rules.fired.first(where: { $0.limits.lift == .light })
        {
            let cause = cause(fired)
            return Reason(
                text: "\(cause.text), so today's lift is light.", rule: rule(fired), uses: cause.uses)
        }
        func size(_ workout: Workout?) -> Double {
            guard let workout else { return 0 }
            return workout.run?.km ?? Double(workout.minutes ?? 0)
        }
        guard size(pick) < size(was) - 0.01 else { return nil }
        func size(under limits: Limits) -> Double {
            size(planner.workout(was.kind, on: day, limits, minutes: usualMinutes, log))
        }
        // In the first weeks of running that is what decides, unless something shortens it more.
        if rules.startWeek != nil, size(pick) >= size(under: rules.start) - 0.01 { return nil }
        // The rule that leaves the least. If none does by itself, the whole week got smaller.
        let full = size(under: Limits())
        let fired =
            rules.fired.map { (fired: $0, size: size(under: $0.limits)) }.filter { $0.size < full - 0.01 }
            .min { $0.size < $1.size }?.fired
            ?? rules.fired.first { fired in
                fired.rule == .backFromBreak || (fired.rule == .painLimits && fired.limits.weekStep != nil)
            }
        guard let fired else { return nil }
        let cause = cause(fired)
        switch fired.rule {
        // This says how far the cap lets it go, and the week can leave less.
        case .distanceCap where size(pick) < size(under: fired.limits) - 0.01: return nil
        case .distanceCap: return capReason(pick)
        default:
            return Reason(
                text: "\(cause.text), so today's \(pick.kind.isRun ? "run" : pick.kind.name) is shorter.",
                rule: rule(fired), uses: cause.uses)
        }
    }

    private func capReason(_ pick: Workout) -> Reason? {
        guard let km = pick.run?.km else { return nil }
        // With a sore spot the longest run grows by smaller steps, and that is why it is this far.
        let isGrowing = km > log.longestKm(on: day) ?? 0
        if let spot = rules.pain.first(where: { $0.state == .managed && $0.limits.runStep != nil }) {
            return Reason(
                text:
                    "\(spot.area.yours.sentence) has settled by each morning, so the \(pick.kind.name) stays\(isGrowing ? ", growing slowly" : "").",
                rule: .daily(.painLimits), uses: [.pain, .running])
        }
        let text = config.plan.unit.text(km: km)
        let longest = log.longestKm(on: day)
        return Reason(
            text: longest == nil
                ? "\(text) today, because short is the way to start."
                : isGrowing
                    ? "\(text) today: a little past your longest run this month."
                    : "\(text) today: no further than your longest run this month.",
            rule: .daily(.distanceCap), uses: [.running])
    }

    // MARK: The plan's own reason

    private func planReason(_ pick: Workout, _ laid: LaidWeek, _ tomorrow: WeekDay) -> Reason {
        if let run = madeRoom(laid), run.to == nil,
            let lift = laid.days.first?.workouts.first(where: { $0.kind == .lift })
        {
            let first = lift.isLight ? "a light one comes first today" : "today's comes first"
            return Reason(
                text: "No lift for two weeks, so \(first). Your \(run.kind.name) is left out this week.",
                rule: .plan, uses: [.week, .training])
        }
        if laid.gaveWayOn == day || isSecondShorter(pick, laid) {
            let text =
                switch pick.kind {
                case .quality: "Your second hard run this week is shorter"
                case .easy: "An easy run in place of a second hard one"
                default: "No second hard run this week"
                }
            return Reason(
                text: "\(text), so that the week doesn't grow too fast.", rule: .plan,
                uses: [.week, .running])
        }
        if let reason = levelReason(pick, laid) { return reason }
        switch pick.kind {
        case .rest: return restReason(laid, tomorrow)
        case .quality, .long:
            if let goal {
                return Reason(
                    text: "\(pick.kind == .long ? "Long run" : "Quality") day: \(goal.countdown).",
                    rule: .plan, uses: [.week, .race])
            }
            guard pick.kind == .quality else {
                return Reason(text: "This is your long run day.", rule: .plan, uses: [.week])
            }
            // Sleep alone can't say that.
            let isReady =
                recovery?.score?.band == .ready && recovery?.score?.heartBand != nil
                && normalRules.wellbeing.feel != .tired
            return Reason(
                text: isReady
                    ? "You're recovered, and this is your quality day." : "This is your quality day.",
                rule: .plan, uses: isReady ? [.recovery, .week] : [.week])
        case .easy where rules.startWeek != nil: return startReason(week: rules.startWeek ?? 1)
        case .lift where pick.isLight && rules.limits.lift == .normal:
            return Self.firstLifts
        default: break
        }
        func isSame(_ kind: WorkoutKind) -> Bool { kind == pick.kind || (kind.isRun && pick.kind.isRun) }
        let done = planner.done.byDay.values.joined().count(where: isSame)
        let all = done + laid.days.flatMap(\.workouts).count { isSame($0.kind) }
        let text =
            all <= 1 || done >= Words.ordinals.count || all >= Words.numbers.count
            ? "This week's \(pick.kind.isRun ? "run" : pick.kind.name)."
            : "\(Words.ordinals[done]) of \(Words.numbers[all]) \(pick.kind.plural) this week."
        return Reason(text: text, rule: .plan, uses: [.week])
    }

    /// The week's second hard run, which has no room for its full length. In a week that is held in place it
    /// was already shorter this morning.
    private func isSecondShorter(_ pick: Workout, _ laid: LaidWeek) -> Bool {
        let ahead = laid.days.dropFirst().contains { $0.workouts.contains { $0.kind == .quality } }
        guard pick.kind == .quality, planner.done.mix.quality > 0, !ahead, let km = pick.run?.km,
            let full = planner.workout(.quality, on: day, rules.limits, minutes: minutes, log)?.run?.km
        else { return false }
        let last = day.weekStart.adding(days: 6)
        let week = laid.log.km(from: day.weekStart, through: last, races: false)
        return full > km + 0.01 && week - km + full > planner.lengths.mostWeekKm + 1e-6
    }

    private static let firstLifts = Reason(
        text: "Your first lifts are light, to start small.", rule: .start, uses: [.training])

    private func startReason(week: Int) -> Reason {
        let pattern = config.plan.runWalkWeeks[min(week, config.plan.runWalkWeeks.count) - 1]
        let minutes = pattern.run == 1 ? "1 minute" : "\(pattern.run) minutes"
        return Reason(
            text: "Week \(week) of starting to run: run \(minutes), walk \(pattern.walk).", rule: .start,
            uses: [.running])
    }

    private func restReason(_ laid: LaidWeek, _ tomorrow: WeekDay) -> Reason {
        let trained = planner.weekDays.count { $0 < day && log[$0]?.usesTrainingDay == true }
        let open = leftOver(laid)
        let text: String
        if minutes.map({ Double($0) < config.plan.runMinutes }) == true {
            return Reason(text: "No time today, so rest.", rule: .daily(.time), uses: [.time])
        } else if trained >= level.week.trainDays(config.plan.maxTrainDays) {
            text = "You've trained \(Words.days(trained)) this week, so rest today."
        } else if let held = heldBack(from: open) {
            return held
        } else if tomorrow.main.kind != .rest {
            text = "Rest today, \(tomorrow.main.kind.name) tomorrow."
        } else if let next = laid.days.first(where: { $0.date > day && !$0.workouts.isEmpty }) {
            text = "Rest today. Next is your \(next.workouts[0].kind.name) on \(next.date.weekdayName)."
        } else if !open.isEmpty, !hasTimeToday {
            text = "Today is one of your days off, so rest."
        } else if let kind = open.first {
            text = "No day this week has room for another \(kind.name), so rest today."
        } else {
            text = "This week has all it needs, so rest today."
        }
        return Reason(text: text, rule: .plan, uses: [.week])
    }

    private var hasTimeToday: Bool {
        !today.daysOff.contains(day) && planner.config.plan.freeDay(day) != nil || today.minutes ?? 0 > 0
    }

    /// What this week still owes and has no day for any more.
    private func leftOver(_ laid: LaidWeek) -> [WorkoutKind] {
        let owed = planner.owed(ask)
        let ahead = laid.days.flatMap(\.workouts).map(\.kind)
        return WorkoutKind.allCases.filter { kind in
            // Another run can stand in for one.
            guard !kind.isRun || owed.runs > ahead.count(where: \.isRun) else { return false }
            return owed[kind] > ahead.count { $0 == kind }
        }
    }

    /// Why today can't have one of these, which have no other day: the first rule that rules it out, as for a
    /// workout that the plan had for today. The plan looks at yesterday by itself, so it may have none.
    private func heldBack(from open: [WorkoutKind]) -> Reason? {
        guard !open.isEmpty else { return nil }
        var kind = planned.first { $0.kind != .rest }?.kind
        if kind == nil {
            var free = WeekPlanner.Ask(limits: Limits(), minutes: usualMinutes)
            (free.isAfterRest, free.kept) = (true, ask.kept)
            kind = plain.lay(free).kinds(on: day).first
        }
        // A hard run can be an easy one by now.
        guard let had = kind,
            let kind = open.contains(had) ? had : open.first(where: { $0.isRun && had.isRun })
        else { return nil }
        func workout(under limits: Limits) -> Workout? {
            planner.workout(kind, on: day, limits, minutes: usualMinutes, log)
        }
        guard let full = workout(under: Limits()) else { return nil }
        let fired =
            rules.fired.first { $0.limits.rulesOut(full) }
            // Too little is left of it, though the kind is fine.
            ?? rules.fired.first { workout(under: $0.limits) == nil }
        if let fired {
            let cause = cause(fired)
            // The advice to see someone stands alone.
            let text = fired.rule == .stop ? cause.text : "\(cause.text), so rest today."
            return Reason(text: text, rule: rule(fired), uses: cause.uses)
        }
        // How far two lifts are apart is a rule of the week.
        guard kind == .lift, let lastLift else { return nil }
        let lifted = day.days(since: lastLift) == 1 ? "yesterday" : "on \(lastLift.weekdayName)"
        return Reason(text: "You lifted \(lifted), so rest today.", rule: .plan, uses: [.training])
    }

    // MARK: What a rule saw

    private func line(_ cause: (text: String, uses: [DataKind])) -> String {
        cause.text.hasSuffix(".") ? cause.text : "\(cause.text)."
    }

    /// The first half of the sentence, without an end.
    func cause(_ fired: FiredRule) -> (text: String, uses: [DataKind]) {
        // A sore spot says more than the check-in it is missing.
        for reason in fired.reasons {
            switch reason {
            case .emergency(_, let isCleared):
                return (
                    isCleared
                        ? "No training on the day of a warning sign, even with a doctor's OK."
                        : "Stop. Call 911 or your local emergency number.", [.illness]
                )
            case .ill: return ("You're sick, so rest until it has passed.", [.illness])
            case .easyDayAfterIll:
                return (
                    normalRules.wellbeing.isFirstDayBack
                        ? "This is your first day back after being sick"
                        : "You're only just back from being sick",
                    [.illness]
                )
            case .easyDayAfterEmergency:
                return ("This is your first day back after a warning sign", [.illness])
            case .easyOnly: return ("Your doctor said only easy for now", [.illness])
            case .soreSpot(let id, _, let state, _):
                guard let spot = rules.pain.first(where: { $0.issueID == id }) else { continue }
                if state == .managed, fired.reasons.contains(.noCheckIn(issueID: id)) { continue }
                return (soreSpot(spot), [.pain])
            case .soreSpotNotDescribed:
                return (
                    "You have a new sore spot that isn't described on your phone yet", [.pain]
                )
            case .noCheckIn(let id):
                guard let spot = rules.pain.first(where: { $0.issueID == id }) else { continue }
                return ("There's no check-in for \(spot.area.yours) this morning", [.pain])
            case .doneForToday: return ("You've already trained today", [.week])
            case .afterRace(let race) where race.isOnlyPossible:
                let run =
                    race.daysSince == 0
                    ? "Today's run"
                    : race.daysSince == 1 ? "Yesterday's run" : "Your run \(race.daysSince) days ago"
                return ("\(run) may have been a race", [.training, .race])
            case .afterRace(let race):
                return (
                    race.daysSince == 0
                        ? "You raced today"
                        : race.daysSince == 1
                            ? "You raced yesterday" : "You raced \(race.daysSince) days ago",
                    [.training, .race]
                )
            case .daysInRow(let count): return ("You've trained \(Words.days(count)) in a row", [.training])
            case .caution(_, let signs): return self.signs(signs)
            case .recoveryForLevel(let sign, let level):
                let line = recoveryLine(sign)
                return ("\(line.text.sentence) and you're on \(level.name)", line.uses)
            case .nothingSaysFine:
                let known = recovery?.score == nil ? "There's no recovery score" : "Only your sleep is known"
                let feel = rules.missing.contains(.feel) ? "you haven't said you feel fine" : "you feel tired"
                return ("\(known), and \(feel)", [.recovery, .feel])
            case .hardRunYesterday:
                let isGuess = log[day.adding(days: -1)]?.isHardGuess == true
                return (
                    isGuess
                        ? "Yesterday's workout may have been a hard one"
                        : isSureOfYesterday
                            ? "Yesterday was a hard one" : "Yesterday's run may have been a hard one",
                    [.training]
                )
            case .heavyLegsYesterday: return ("You lifted yesterday", [.training])
            case .yesterdayUnknown: return ("Yesterday hasn't synced yet", [.training])
            case .runCap: return ("Runs grow in small steps", [.running])
            case .backFromBreak(let away):
                return (
                    away.daysOff.map { "You're coming back from \(Words.days($0)) without a run" }
                        ?? (log.hasRun(from: day.adding(days: -6), through: day)
                            ? "There's less than a week of running to go by"
                            : "There's no recent running to go by"),
                    [.running]
                )
            case .longestRunNotSaid:
                return ("You haven't said what your longest run was this month", [.running])
            case .runWalkStart: return ("You're just starting to run", [.running])
            case .raceSoon(let days):
                return (days == 1 ? "Your race is tomorrow" : "Your race is in \(days) days", [.race])
            case .shortOfTime(let minutes, _): return ("You have \(minutes) minutes today", [.time])
            case .oldData(let days):
                return ("Your training was last updated \(Words.days(days)) ago", [.training])
            }
        }
        return ("A rule asks for it", [.week])
    }

    /// A run that nobody named or rated only may have been hard.
    private var isSureOfYesterday: Bool {
        let yesterday = day.adding(days: -1)
        guard let entry = log[yesterday], entry.unnamed.contains(where: { $0.isHard == nil }) else {
            return true
        }
        return entry.kinds.keys.contains(where: \.isHardRun)
            || entry.unnamed.contains { log.look(of: $0, on: yesterday) != .easy }
    }

    func soreSpot(_ spot: PainStatus) -> String {
        let yours = spot.area.yours.sentence
        switch spot.state {
        case .stop:
            if spot.isPossibleClot { return PainStatus.possibleClot }
            let next = hasRuns ? "before you run again" : "before you load it again"
            if spot.tissue == .boneStress {
                return "This pattern can be a bone stress injury. Please see a doctor or physio \(next)."
            }
            if spot.cause == .toldNotToRun {
                return hasRuns
                    ? "You were told not to run on \(spot.area.yours) yet." : "\(yours) isn't cleared yet."
            }
            return "\(yours) needs a look from a doctor or physio \(next)."
        case .worse:
            switch spot.cause {
            case .suddenStrain: return "\(yours) needs a few days after the strain"
            case .notYetSettled: return "\(yours) hasn't settled yet"
            case .sign(.swelling): return "\(yours) is swollen"
            default: return "\(yours) is getting worse"
            }
        case .watch: return enoughRuns(spot.limits, spot) ?? "\(yours) is still settling"
        case .managed, .resolved:
            if let enough = enoughRuns(spot.limits, spot) { return enough }
            guard spot.limits.allowsNoRun else {
                return enoughKm(spot) ?? "\(yours) isn't ready for hard running yet"
            }
            let yesterday = day.adding(days: -1)
            if spot.limits.restDayBetweenRuns,
                log.hasRun(from: yesterday, through: day) || log.isOpen(yesterday)
            {
                return "\(yours) needs a day between runs"
            }
            return enoughKm(spot) ?? "\(yours) isn't ready for running yet"
        }
    }

    /// The last 7 days have had as many runs as a sore spot may have, or may have had them. `nil` while there is
    /// room for one.
    private func enoughRuns(_ limits: Limits, _ spot: PainStatus) -> String? {
        guard let times = limits.runsPerWeek, limits.isWeekFull(on: day, log) else { return nil }
        // Only what someone qualified said holds for a race too.
        let isTold = spot.raceLimits.runsPerWeek == times
        let most =
            isTold
            ? toldRuns(times)
            : "For now \(spot.area.yours) is ready for at most \(times) runs a week"
        let open = log.openDays(before: day).filter { log[$0]?.runs ?? 0 == 0 }
        guard log.runsInWeek(on: day) - open.count < times else {
            return "\(most), and you\(isTold ? " have" : "'ve had them")"
        }
        return "\(most), and \(notSynced(open))"
    }

    /// The same for how far: what is left of 7 days is no run.
    private func enoughKm(_ spot: PainStatus) -> String? {
        guard let most = spot.limits.maxWeekKm,
            log.kmLeft(on: day, of: most, since: spot.weekCapFrom) < RunLengths.shortestKm
        else { return nil }
        let first = max(spot.weekCapFrom, day.adding(days: -6))
        let left = most - log.km(from: first, through: day, races: true)
        let open = log.openDays(before: day).filter { first <= $0 }
        // A day that hasn't synced is why, or the days from before anything is known.
        guard left < RunLengths.shortestKm else {
            return "\(spot.area.yours.sentence) is ready for only so much running in 7 days, and "
                + (open.isEmpty ? "not all of them are known" : notSynced(open))
        }
        return "You've run about as far in the last 7 days as \(spot.area.yours) is ready for"
    }

    private func notSynced(_ open: [LocalDate]) -> String {
        guard open.count == 1 else { return "some days haven't synced yet" }
        let missing = open[0] == day.adding(days: -1) ? "yesterday" : open[0].weekdayName
        return "\(missing) hasn't synced yet"
    }

    /// The two that say the most.
    private func signs(_ signs: [CautionSign]) -> (text: String, uses: [DataKind]) {
        var seen: [(points: Int, text: String, uses: [DataKind])] = []
        let isSecondMorning = signs.contains(.recovery(.veryLowTwoMornings))
        for sign in signs {
            switch sign {
            case .recovery(let sign):
                // The second very low morning says it for both.
                if sign == .recoveryVeryLow, isSecondMorning { continue }
                let line = recoveryLine(sign)
                seen.append((sign == .veryLowTwoMornings ? 4 : sign.points, line.text, line.uses))
            case .tired: seen.append((1, "you feel tired", [.feel]))
            case .highRatio:
                if hasRuns, rules.caution.hasRunMore {
                    seen.append((1, "you've run more than usual this week", [.running]))
                } else if rules.caution.hasTrainedMore {
                    seen.append((1, "you've trained more than usual this week", [.training]))
                }
            case .soreSpot:
                let worst = rules.pain.filter { $0.state >= .watch }.max { $0.state < $1.state }
                if let worst { seen.append((1, "\(worst.area.yours) is sore", [.pain])) }
            }
        }
        // In the order they came in, unless a later one weighs more.
        let two = seen.enumerated().sorted {
            ($1.element.points, $0.offset) < ($0.element.points, $1.offset)
        }
        .prefix(2).sorted { $0.offset < $1.offset }.map(\.element)
        guard let first = two.first else { return ("Several signs say to take it easy", [.recovery]) }
        // One that is enough for a day of rest by itself stands alone.
        if let most = two.first(where: { $0.points >= config.caution.rest }) {
            return (most.text.sentence, most.uses)
        }
        var uses = first.uses
        for kind in two.flatMap(\.uses) where !uses.contains(kind) { uses.append(kind) }
        return (two.map(\.text).joined(separator: " and ").sentence, uses)
    }

    /// The one place that puts last night into words. Sleep is named only when the score would be in
    /// a better band without it: "recovery is low after four short nights".
    private func recoveryLine(_ sign: RecoveryCaution) -> (text: String, uses: [DataKind]) {
        var (after, uses) = ("", [DataKind.recovery])
        if let score = recovery?.score, score.isLowFromSleep {
            after =
                score.shortNights == 1
                ? " after a short night"
                : " after \(Words.numbers[min(score.shortNights, Words.numbers.count - 1)]) short nights"
            uses.append(.sleep)
        }
        return switch sign {
        case .recoveryLow: ("recovery is low\(after)", uses)
        case .recoveryVeryLow: ("recovery is very low\(after)", uses)
        case .veryLowTwoMornings: ("recovery is very low for the second morning", [.recovery])
        case .sleptShort:
            ("you slept under \(Words.number(config.recovery.sleepShortHours)) hours", [.sleep])
        case .hrvTrendLow: ("your HRV has been low lately", [.recovery])
        }
    }

    // MARK: By hand

    func byHandReason(_ pick: Workout, _ changes: [WorkoutChange]) -> Reason {
        if pick.kind == .rest {
            let moves = planned.first.map { moved($0, changes) } ?? ""
            return Reason(text: "Not today.\(moves)", rule: .plan, uses: [.week])
        }
        if let note = pick.own == nil ? note(pick.kind) : note(own: pick) { return note }
        if pick.own == nil, pick.kind == .easy, let week = rules.startWeek { return startReason(week: week) }
        return Reason(text: "You picked this one.", rule: .plan, uses: [.week])
    }

    /// What the rules have against a workout that the user may choose all the same.
    func note(_ kind: WorkoutKind) -> Reason? {
        let workout =
            planner.workout(kind, on: day, byHand(kind), minutes: nil, log) ?? Workout(kind, title: "")
        let rules = kind == .race ? rules : normalRules
        // Whoever wants one more knows that they trained today.
        let against = rules.fired.first { $0.rule != .alreadyTrained && $0.limits.rulesOut(workout) }
        return withRace(secondHardRun(kind, against) ?? against.map { note(kind, $0) }, kind)
    }

    /// Adds what a run today costs: a race of the next 6 days that would be over what someone qualified said.
    private func withRace(_ note: Reason?, _ kind: WorkoutKind) -> Reason? {
        guard kind.isRun, kind != .race, let room = planner.raceRoom,
            (1...6).contains(room.raceDay.days(since: day)), !room.isOut(),
            room.isOut(after: room.unknown + 1)
        else { return note }
        let would = room.isOut(after: 1) ? "would" : "could"
        let cost = "Your race \(on(room.raceDay)) \(would) be one run too many then."
        let uses = note?.uses ?? []
        return Reason(
            text: [note?.text, cost].compactMap(\.self).joined(separator: " "),
            rule: note?.rule ?? .daily(.painLimits),
            uses: uses + [.pain, .race].filter { !uses.contains($0) })
    }

    /// Why a race that is still to come is out: the runs before it.
    func noRaceAhead(after chosen: Workout?) -> Reason? {
        guard let room = planner.raceRoom, (1...6).contains(room.raceDay.days(since: day)) else { return nil }
        let isChosen = !room.isOut()
        guard !isChosen || chosen?.kind.isRun == true && room.isOut(after: 1) else { return nil }
        return Reason(
            text:
                "No race \(on(room.raceDay)). \(toldRuns(room.most)), and \(isChosen ? "with today's run " : "")you have.",
            rule: .daily(.painLimits), uses: [.pain, .race])
    }

    private func on(_ date: LocalDate) -> String {
        date.days(since: day) == 1 ? "tomorrow" : "on \(date.weekdayName)"
    }

    private func toldRuns(_ times: Int) -> String {
        "You were told to run at most \(times == 1 ? "once" : "\(times) times") a week"
    }

    /// Two hard runs on one day are too much, whatever yesterday was. Only what the body says comes before it.
    private func secondHardRun(_ kind: WorkoutKind, _ against: FiredRule?) -> Reason? {
        guard [.long, .quality].contains(kind), log.hasHardRun(on: day),
            against.map({ $0.rule > .alreadyTrained && ![.gettingWorse, .painLimits].contains($0.rule) })
                ?? true
        else { return nil }
        return Reason(text: "You've already trained today.", rule: .daily(.alreadyTrained), uses: [.week])
    }

    /// What a workout of the user's own is held against. That the day is done and its minutes are only about the plan.
    var rulesForOwn: [FiredRule] {
        normalRules.fired.filter { ![.alreadyTrained, .time].contains($0.rule) }
    }

    /// What today's rules have against a workout of the user's own, how they would have a run, and what it costs.
    func note(own workout: Workout) -> Reason? { withRace(advice(own: workout), workout.kind) }

    private func advice(own workout: Workout) -> Reason? {
        let against = rulesForOwn.first { $0.limits.rulesOut(workout) }
        let note = secondHardRun(workout.kind, against) ?? noteAgainst(own: workout)
        // The app writes a quality run, so that one has all of it.
        guard workout.kind.isRun, workout.kind != .quality else { return note ?? noteInFull(workout) }
        return withAdvice(note, for: workout)
    }

    /// The body comes first.
    private func noteAgainst(own workout: Workout) -> Reason? {
        let ofTheBody: Set<RuleID> = [.ill, .gettingWorse, .painLimits]
        let against = rulesForOwn.filter { $0.limits.rulesOut(workout) }
        if let first = against.first(where: { ofTheBody.contains($0.rule) }) ?? against.first {
            return note(workout.kind, first)
        }
        // Only how far. In a run without a plan the watch says that once, on the way, unless nothing is left.
        guard workout.kind.isRun, workout.run?.mostKm ?? 0 < RunLengths.shortestKm else { return nil }
        let km = workout.own?.km ?? RunLengths.shortestKm
        let tooFar = rulesForOwn.filter { $0.limits.maxRunKm.map { $0 + 1e-6 < km } ?? false }
        if tooFar.contains(where: { $0.rule == .painLimits }) {
            return Reason(
                text: "That's further than \(shortestSpot) is ready for.", rule: .daily(.painLimits),
                uses: [.pain, .running])
        }
        if tooFar.contains(where: { $0.rule == .ill }) {
            return Reason(
                text: "Your first run after being sick should be a short one.", rule: .daily(.ill),
                uses: [.illness, .running])
        }
        return tooFar.first.map {
            Reason(
                text: "That's further than your last month has prepared you for.", rule: .daily($0.rule),
                uses: [.running])
        }
    }

    /// "your knee": the sore spot that leaves a run the least.
    private var shortestSpot: String {
        func most(_ spot: PainStatus) -> Double {
            let share = spot.limits.maxShareOfWeek.map { $0 * planner.lengths.shareOfKm }
            return Limits.lowest(spot.limits.maxRunKm, share) ?? .infinity
        }
        let mild = normalRules.pain.filter { $0.state == .watch || $0.state == .managed }
        return mild.min { most($0) < most($1) }?.area.yours ?? "a sore spot"
    }

    /// Walking breaks, no hills and a shorter run are in what the app writes. In a run of the user's own they would be
    /// gone without a word.
    private func withAdvice(_ note: Reason?, for run: Workout) -> Reason? {
        func isLong(for fired: FiredRule) -> Bool {
            guard note == nil, fired.rule == .painLimits, fired.limits.plannedShare < 1 else { return false }
            let written = planner.workout(.easy, on: day, fired.limits, minutes: nil, log)?.run?.km ?? 0
            return run.own?.km.map { $0 > written + 1e-6 } ?? true
        }
        if normalRules.isEasyOnly, note == nil, run.isFree {
            return Reason(
                text: "Your doctor said only easy for now, so keep it easy.", rule: .daily(.ill),
                uses: [.illness])
        }
        let told = normalRules.pain.first { run.isFree && $0.isToldNoSpeed == true }
        var advice: [String] = []
        var asking: FiredRule?
        func add(_ what: String, if asks: (FiredRule) -> Bool) {
            guard let fired = rulesForOwn.first(where: asks) else { return }
            advice.append(what)
            asking = asking ?? fired
        }
        let start = note == nil ? normalRules.startWeek.map(startReason) : nil
        if start == nil { add("take walking breaks") { $0.limits.isRunWalk } }
        add("skip hills") { $0.limits.noHills }
        // Walking breaks are for someone who has no usual run now.
        if start == nil, !rulesForOwn.contains(where: \.limits.isRunWalk) {
            add("keep it shorter than usual", if: isLong)
        }
        var said = note ?? start
        if let told, note == nil {
            said = Reason(
                text: [start?.text, "You were told not to run fast on \(told.area.yours) yet."]
                    .compactMap(\.self).joined(separator: " "),
                rule: .daily(.painLimits), uses: [.pain])
        } else if told != nil {
            advice.append("keep it easy")
        }
        guard !advice.isEmpty else { return said }
        // There may be no run left today, and the choice is still theirs.
        let isBetterNot = note != nil && isRunAgainstAdvice
        let listed = advice.dropLast().joined(separator: ", ")
        let text =
            (isBetterNot ? "if you run, " : "")
            + [listed, advice.last ?? ""].filter { !$0.isEmpty }
            .joined(separator: " and ")
        if let said {
            return Reason(text: "\(said.text) \(text.sentence).", rule: said.rule, uses: said.uses)
        }
        guard let asking else { return nil }
        let cause = cause(asking)
        return Reason(
            text: "\(line(cause)) \(text.sentence).", rule: .daily(asking.rule), uses: cause.uses)
    }

    /// Why the app has only a light one today, or none.
    private func noteInFull(_ workout: Workout) -> Reason {
        if workout.kind == .lift, log.isLiftNew(on: day, config: config.plan) { return Self.firstLifts }
        if let fired = normalRules.fired.first(where: { $0.limits.rulesOut(workout) }) {
            return note(workout.kind, fired)
        }
        return Reason(text: "There's no \(workout.kind.name) in today's plan.", rule: .plan, uses: [.week])
    }

    /// What takes away a workout that the app would write. `nil` if no rule does.
    func whyNot(_ kind: WorkoutKind) -> Reason? {
        let fired = normalRules.fired
        func say(_ fired: FiredRule) -> Reason {
            if let ran = ranEnough(for: kind, fired) { return ran }
            let cause = cause(fired)
            return Reason(text: line(cause), rule: .daily(fired.rule), uses: cause.uses)
        }
        if normalRules.isBackFromEmergency || normalRules.isEasyOnly,
            let back = fired.first(where: { $0.rule == .ill })
        {
            return say(back)
        }
        // The ones that hold for a choice by hand too.
        let holding: Set<RuleID> = [.stop, .gettingWorse, .painLimits, .distanceCap, .backFromBreak, .time]
        // After being ill it is only how far the first run goes.
        let firm = fired.filter {
            holding.contains($0.rule) || $0.rule == .ill && $0.limits.maxRunKm != nil
        }
        if let first = firm.first(where: { $0.limits.rulesOut(Workout(kind, title: "")) }) {
            return say(first)
        }
        // It would be too short. So the time is too little, or the distance that is left.
        var limits = byHand(kind)
        limits.maxMinutes = nil
        if let minutes, let whole = planner.workout(kind, on: day, limits, minutes: nil, log),
            !planner.isCutShort(whole)
        {
            return Reason(text: "You have \(minutes) minutes today.", rule: .daily(.time), uses: [.time])
        }
        return firm.filter { $0.limits.maxRunKm != nil }.min { $0.limits.maxRunKm! < $1.limits.maxRunKm! }
            .map(say)
    }

    /// What was run today is why a rule has too little left. `nil` if it is something else.
    private func ranEnough(for kind: WorkoutKind, _ fired: FiredRule) -> Reason? {
        guard kind.isRun, log.hasRun(from: day, through: day), fired.limits.maxRunKm != nil,
            fired.limits.allows(kind)
        else { return nil }
        let text =
            normalRules.kmToday == nil
            ? "Nobody knows how far you've run today."
            : fired.rule == .painLimits
                ? "You've already run about as far as \(shortestSpot) is ready for."
                : "You've already run about as far as is good for one day."
        return Reason(
            text: text, rule: .daily(fired.rule),
            uses: fired.rule == .painLimits ? [.pain, .running] : [.running])
    }

    func leftOut(_ kinds: [WorkoutKind], _ cause: Reason) -> Reason {
        let runs = kinds.filter { $0 != .race }
        let what =
            kinds.contains(.lift)
            ? "training"
            : kinds.contains(.easy)
                ? "runs"
                : runs.map { $0 == .long ? "long" : "quality" }
                    .joined(separator: " or ") + " runs"
        let hasTrained = kinds.contains(.lift) || log.hasRun(from: day, through: day)
        var missing = runs.isEmpty ? [] : ["no \(hasTrained ? "more " : "")\(what)"]
        if kinds.contains(.race), !kinds.contains(.lift) { missing.insert("no race", at: 0) }
        return Reason(
            text: "\(missing.joined(separator: " and ").sentence) today. \(cause.text)", rule: cause.rule,
            uses: cause.uses)
    }

    /// What takes the race away, in the order of `byHand`: the app's own limits never do.
    func whyNoRace() -> Reason? {
        let fired = normalRules.fired
        func say(_ fired: FiredRule) -> Reason {
            let cause = cause(fired)
            return Reason(text: line(cause), rule: .daily(fired.rule), uses: cause.uses)
        }
        if normalRules.isBackFromEmergency || normalRules.isEasyOnly,
            let back = fired.first(where: { $0.rule == .ill })
        {
            return say(back)
        }
        if let stop = fired.first(where: { $0.rule == .stop && $0.limits.allowsNoRun }) { return say(stop) }
        if today.hasNewSoreSpot, let new = fired.first(where: { $0.reasons.contains(.soreSpotNotDescribed) })
        {
            return say(new)
        }
        guard let race = planner.workout(.race, on: day, Limits(), minutes: nil, log),
            let spot = normalRules.pain.first(where: { $0.raceLimits.rulesOut(race) })
        else { return nil }
        return Reason(text: noRace(race, spot), rule: .daily(.painLimits), uses: [.pain, .race])
    }

    /// Only a healing bone and what someone qualified said take a race away.
    private func noRace(_ race: Workout, _ spot: PainStatus) -> String {
        let limits = spot.raceLimits
        if spot.isToldNoSpeed == true { return "You were told not to run fast on \(spot.area.yours) yet." }
        if let enough = enoughRuns(limits, spot) { return "\(enough)." }
        guard limits.blockedRuns.isEmpty, let left = limits.maxRunKm else {
            return line((soreSpot(spot), []))
        }
        // The warm-up counts too.
        if log.hasRun(from: day, through: day) {
            guard let ran = normalRules.kmToday else { return "Nobody knows how far you've run today." }
            if race.run?.km ?? 0 <= left + ran + 1e-6 {
                return "You've already run about as far as \(spot.area.yours) is ready for."
            }
        }
        return "You were told not to run that far on \(spot.area.yours) yet."
    }

    private func note(_ kind: WorkoutKind, _ fired: FiredRule) -> Reason {
        if let ran = ranEnough(for: kind, fired) { return ran }
        let cause = cause(fired)
        let text =
            switch fired.rule {
            case .spacing: "Legs may still be tired from yesterday."
            case .ill where fired.reasons.contains(.ill):
                kind.isRun || kind == .lift ? Self.withFever : "You're sick, and rest is the better choice."
            case .gettingWorse where kind.isRun:
                normalRules.isShortRunLeft
                    ? "\(cause.text). Keep it short, and stop if it hurts."
                    : "\(cause.text). It's better not to run today."
            default: line(cause)
            }
        return Reason(text: text, rule: .daily(fired.rule), uses: cause.uses)
    }

    /// Running with a fever can harm the heart, so it comes with every run and lift that is started all the same.
    static let withFever = "You're sick. With a fever, don't run, lift hard or race."

    // MARK: What would change it

    func wouldChange(_ pick: Workout, _ changes: [WorkoutChange]) -> [String] {
        guard !isDone else { return [] }
        var lines: [String] = []
        for fired in rules.fired {
            for reason in fired.reasons {
                switch reason {
                case .soreSpot(let id, let area, let state, _):
                    guard let spot = rules.pain.first(where: { $0.issueID == id }) else { continue }
                    switch state {
                    // A possible clot is in two rules.
                    case .stop where fired.rule == .emergency: continue
                    case .stop: lines.append("What a doctor or physio says about \(area.yours).")
                    case .worse:
                        lines.append(
                            hasRuns
                                ? "Two calm mornings for \(area.yours) bring back a short easy run."
                                : "Two calm mornings for \(area.yours) bring your plan back.")
                    case .watch, .managed, .resolved:
                        guard pick.kind.isRun || pick.kind == .ride else { continue }
                        lines.append(
                            "Over \(spot.maxPain) out of 10 during the \(pick.kind.isRun ? "run" : "ride"), or sore tomorrow morning."
                        )
                    }
                case .noCheckIn(let id):
                    guard let spot = rules.pain.first(where: { $0.issueID == id }) else { continue }
                    lines.append("How \(spot.area.yours) feels this morning.")
                case .soreSpotNotDescribed: lines.append("Describing the sore spot on your phone.")
                case .caution(let points, _) where points >= config.caution.rest:
                    lines.append(
                        hasRuns
                            ? "One normal night brings back easy running."
                            : "One normal night brings back your plan.")
                case .nothingSaysFine where rules.missing.contains(.feel):
                    lines.append("Saying that you feel fine.")
                case .longestRunNotSaid where hasRuns:
                    lines.append("Saying what your longest run was this month.")
                case .shortOfTime(_, let needed):
                    lines.append("With \(needed) minutes you could do all of it.")
                default: break
                }
            }
        }
        if case .waiting = recovery?.status { lines.append("Last night's data, once it is in.") }
        return Array(lines.prefix(2))
    }
}

extension Limits {
    static let shortestMinutes = 15

    /// Whether these alone leave no room for a workout of the plan.
    func rulesOut(_ workout: Workout) -> Bool {
        // Nobody runs part of a race.
        if workout.kind == .race { return !allows(workout) }
        if !allows(workout.kind) { return true }
        // A light one is as far as they go.
        if workout.kind == .lift, lift == .light, workout.lift?.mode == .normal { return true }
        if let most = maxMinutes, most < Self.shortestMinutes { return true }
        return workout.kind.isRun && maxRunKm.map { $0 < RunLengths.shortestKm } ?? false
    }
}
