import Foundation
import Testing

@testable import Core

private let config = Config()

/// An invented sore spot, with the training around it or with nothing known at all.
private func snapshot(
    _ spot: RandomHistory, knowsTraining: Bool = true, daysToRace: Int? = nil, before: Before = .asItWas
) -> DaySnapshot {
    let day = spot.day
    var history = History(
        from: knowsTraining ? RandomHistory.day(-60) : nil, through: day, timeZone: "UTC")
    if knowsTraining { (history.runs, history.lifts, history.rides) = (spot.runs, spot.lifts, spot.rides) }
    switch before {
    case .asItWas: break
    case .trainedSixDays:
        history.rides += (1...6).map {
            Ride(id: "daily\($0)", day: day.adding(days: -$0), minutes: 45, effort: nil, isPlanned: true)
        }
    case .racedYesterday:
        history.runs.append(
            Run(
                id: "race", day: day.adding(days: -1), start: RandomHistory.moment(spot.last - 1, 9),
                minutes: 60, km: 10, kind: .race))
    }
    history.pain = [spot.record]
    history.nights = (1...30).map {
        NightValues(
            day: day.adding(days: -$0), hoursAsleep: 7.5, rmssd: Double(48 + $0 % 5), sdnn: nil,
            sleepingHeartRate: Double(54 + $0 % 3))
    }
    history.targets = daysToRace.map { WeekTargets(.finish, raceDay: day.adding(days: $0), raceKm: 10) }
    return DaySnapshot(derive(history, config: config), config: config)
}

private func own(_ spot: RandomHistory, _ change: (inout Today) -> Void = { _ in }) -> OwnWorkouts {
    var today = Today(at: LocalMoment(day: spot.day, hour: 7), trainingThrough: spot.day)
    change(&today)
    return snapshot(spot).ownWorkouts(today)
}

/// The last days, besides what the invented history has.
private enum Before { case asItWas, trainedSixDays, racedYesterday }

/// How the user is, besides the sore spot.
private enum Health: CaseIterable {
    /// `runDown` is tired after a short night, with a very low recovery score.
    case notAsked, fine, tired, ill, backFromIll, emergency, backFromEmergency, runDown

    /// The day itself and the ones before it.
    func days(until day: LocalDate) -> [WellbeingDay] {
        let at = RandomHistory.start
        func felt(_ feel: Feel, ago: Int = 0) -> WellbeingDay {
            WellbeingDay(day: day.adding(days: -ago), feel: FeelAnswer(feel, at: at))
        }
        func sign(ago: Int, clearedAgo: Int? = nil) -> WellbeingDay {
            let cleared = clearedAgo.map {
                Report.Clearing(.doctor, day: day.adding(days: -$0), at: at.addingTimeInterval(3_600))
            }
            return WellbeingDay(
                day: day.adding(days: -ago),
                emergencies: [.chestPain: [Report(at: at, deviceID: "phone", cleared: cleared)]])
        }
        return switch self {
        case .notAsked: []
        case .fine: [felt(.fine)]
        case .tired, .runDown: [felt(.tired)]
        case .ill: [felt(.ill)]
        case .backFromIll:
            [
                WellbeingDay(
                    day: day.adding(days: -2),
                    ill: [
                        Report(at: at, deviceID: "phone", cleared: .init(.passed, day: day, at: at))
                    ]), felt(.fine),
            ]
        case .emergency: [sign(ago: 1)]
        case .backFromEmergency: [sign(ago: 3, clearedAgo: 1), felt(.fine)]
        }
    }
}

/// A lock never makes a limit looser, and advice never makes recording impossible. Over many invented days:
/// what is firm is never offered, what is offered is never looser than the same workout chosen by hand on that
/// day, and what the app would advise against comes with that advice.
@Test(arguments: 1...120)
func withoutAPickLimitsHoldAndAdviceIsSaid(seed: Int) throws {
    var random = SeededRandom(seed)
    let spot = RandomHistory(seed: seed)
    let health = Health.allCases[seed % Health.allCases.count]
    let (isNew, knowsTraining) = (random.chance(0.05), random.chance(0.8))
    let daysToRace = random.pick([nil, nil, nil, 0, 1, 4])
    let before = random.pick([Before.asItWas, .asItWas, .trainedSixDays, .racedYesterday])
    let snapshot = snapshot(spot, knowsTraining: knowsTraining, daysToRace: daysToRace, before: before)
    var today = Today(at: LocalMoment(day: spot.day, hour: 7), trainingThrough: spot.day)
    today.wellbeing = health.days(until: spot.day)
    today.hasNewSoreSpot = isNew
    if health == .runDown {
        today.lastNight = NightValues(
            day: spot.day, hoursAsleep: 4.5, rmssd: 24, sdnn: nil, sleepingHeartRate: 68)
    }
    func byHand(_ kind: WorkoutKind) -> Recommendation {
        var today = today
        today.choice = Choice(kind)
        return snapshot.decide(today)
    }
    let own = snapshot.ownWorkouts(today)
    let day = Decision(snapshot.derived, today, config)
    let rules = day.normalRules.fired
    let advice: Set<RuleID> = [.afterRace, .restDue, .runDown, .takeItEasy, .spacing, .oldData]
    // That something is done already is about the plan. Here there is one run and one lift a day.
    let all = Limits.strictest(rules.filter { $0.rule != .alreadyTrained }.map(\.limits))
    let firm = Limits.strictest(
        rules.filter { $0.rule != .alreadyTrained && !advice.contains($0.rule) }.map(\.limits))
    let soft = Limits.strictest(rules.filter { advice.contains($0.rule) }.map(\.limits))
    let hasRun = knowsTraining && spot.runs.contains { $0.day == spot.day }
    if health == .runDown { #expect(rules.contains { $0.rule == .runDown }) }

    if let run = own.run {
        #expect(!firm.forbidsRuns && !firm.blockedRuns.contains(.easy))
        #expect((own.runAdvice != nil) == soft.blockedRuns.contains(.easy))
        #expect(run.mostKm > 0 && run.mostKm <= all.maxRunKm ?? .infinity)
        #expect(run.isEasyOnly || !all.blockedRuns.contains(.quality))
        #expect(run.noHills || !all.noHills)
        #expect(run.isRunWalk || !all.isRunWalk)
        let easy = byHand(.easy)
        #expect(easy.isByHand && easy.pick.kind == .easy)
        #expect(run.mostKm <= easy.limits.maxRunKm ?? .infinity)
        // Unknown isn't zero, and it isn't free either.
        if !knowsTraining { #expect(run.mostKm <= config.training.runCapFloorKm) }
        let back = rules.first { $0.rule == .ill }?.reasons
        if back == [.easyDayAfterEmergency] { #expect(run.mostKm <= easy.pick.run?.km ?? 0) }
        #expect(back == nil || own.runNote?.uses.contains(.illness) == true)
        let spots = day.normalRules.pain.filter { $0.area.affectsRunning && $0.state != .resolved }
        #expect(spots.isEmpty || own.runNote?.uses.contains(.pain) == true)
    } else if own.race == nil {
        // Only what is firm takes it away, or a run that was done.
        #expect(own.runNote != nil && own.runAdvice == nil)
        #expect(hasRun || day.isEasyDayOver || firm.forbidsRuns || firm.blockedRuns.contains(.easy))
    }

    if daysToRace != 0 { #expect(own.race == nil) }
    if daysToRace == 0, !hasRun { #expect((own.race != nil) == (byHand(.race).pick.kind == .race)) }
    if own.race != nil { #expect((own.runAdvice != nil) == (snapshot.decide(today).pick.kind != .race)) }

    if let lift = own.lift {
        #expect(!firm.forbidsLifts && firm.lift != .none)
        #expect((own.liftAdvice != nil) == (soft.lift == .none) && daysToRace != 0)
        #expect(lift.mode == .light || all.lift == .normal)
        #expect(all.areas.allSatisfy { lift.areas[$0] ?? .noIncrease >= $1 })
        #expect(all.avoidExercises.isSubset(of: lift.avoidExercises))
        let chosen = byHand(.lift)
        let needs = try #require(chosen.isByHand ? chosen.limits.liftNeeds : nil)
        #expect(lift.mode == .light || needs.mode == .normal)
        #expect(needs.areas.allSatisfy { lift.areas[$0] ?? .noIncrease >= $1 })
    } else {
        #expect(own.liftNote != nil && own.liftAdvice == nil)
        #expect(
            firm.forbidsLifts || firm.lift == .none || daysToRace == 0 || day.isEasyDayOver
                || knowsTraining && spot.lifts.contains { $0.day == spot.day })
    }

    // With a pick, the user's own workouts are beside it. A rule against one is a line, and never takes it away.
    // Only an emergency sign with the easy day after it, `stop` and a sore spot that isn't described yet do.
    let pick = snapshot.decide(today)
    let options = pick.yourOwn ?? []
    let isEmergency = rules.contains {
        $0.rule == .emergency || $0.reasons.contains(.easyDayAfterEmergency)
    }
    #expect(!isEmergency || options.isEmpty)
    #expect(options.contains { $0.choice.kind.isRun } == !(isEmergency || isNew || firm.forbidsRuns))
    // What gets worse leaves one short run a day at most, and none on a bone or right after a strain. Without one
    // nothing says how far, or to keep it short.
    let worse = day.normalRules.pain.filter { $0.state == .worse && $0.area.affectsRunning }
    let mayRunShort = !worse.isEmpty && worse.allSatisfy(\.allowsShortRunByHand) && !hasRun && !isNew
    let hasNoRun = rules.contains {
        $0.rule != .alreadyTrained && $0.limits.allowsNoRun && !($0.rule == .gettingWorse && mayRunShort)
    }
    // The furthest distance holds on every day, also when no run is better: then nothing sounds like leave to go far.
    let furthest = day.mostOfOwnRun ?? .infinity
    #expect(furthest <= day.normalRules.runCapKm)
    for run in options.map(\.workout) where run.isFree {
        #expect(run.run?.mostKm == furthest)
        #expect(!hasNoRun || run.run?.isAgainstAdvice == true)
    }
    #expect(mayRunShort || !options.contains { $0.note?.text.contains("Keep it short,") == true })
    #expect(
        worse.isEmpty || !hasRun
            || !pick.somethingElse.contains { $0.choice.kind.isRun && $0.choice.kind != .race })
    for option in options {
        today.choice = option.choice
        let chosen = snapshot.decide(today)
        #expect(chosen.pick == option.workout && chosen.isByHand)
        #expect(chosen.week[spot.day]?.main == option.workout)
        let isOpen = option.workout.run?.mostKm != nil || !option.choice.kind.isRun
        let km = isOpen ? 0 : option.choice.own?.km ?? RunLengths.shortestKm
        let isAgainst = rules.contains {
            ![.alreadyTrained, .time].contains($0.rule)
                && ($0.limits.rulesOut(option.workout) || km > ($0.limits.maxRunKm ?? .infinity) + 1e-6)
        }
        let isStart = option.choice.kind.isRun && day.normalRules.startWeek != nil
        // The app has that one only light today, or not at all.
        let isInFull = [.lift, .quality].contains(option.choice.kind)
        // What the app puts into its own runs and can't put into this one. A quality run is the app's.
        let isTheirs = option.choice.kind.isRun && option.choice.kind != .quality
        let note = option.note?.text ?? ""
        if isTheirs, all.noHills { #expect(note.contains("hills")) }
        if isTheirs, all.isRunWalk { #expect(note.contains("walk")) }
        let isAdvised = isTheirs && (all.noHills || all.isRunWalk || all.plannedShare < 1)
        #expect(option.note != nil || !(isAgainst || isStart || isInFull))
        #expect(option.note == nil || isAgainst || isStart || isInFull || isAdvised)
        if option.choice.kind == .lift {
            let avoided = option.workout.lift?.avoid ?? []
            #expect(all.areas.allSatisfy { $1 < .avoid || avoided.contains($0) })
        }
    }
    // They change nothing about what the app picks itself.
    #expect(pick.pick.own == nil && day.rules.limits.allows(pick.pick))

    // What the app writes for a choice stays under the cap with what was run today, and what is missing has a line.
    let written = (pick.alternatives + pick.somethingElse).map(\.workout)
    let left = day.normalRules.runCapKm - (day.log[spot.day]?.runKm ?? 0)
    #expect(written.allSatisfy { !$0.kind.isRun || $0.kind == .race || $0.run?.km ?? 0 <= left + 1e-6 })
    let there = ([pick.pick] + written + options.map(\.workout)).map(\.kind)
    let missing = [WorkoutKind.easy, .long, .quality].filter { !there.contains($0) }
    #expect(
        rules.contains { $0.rule == .emergency }
            || missing.allSatisfy { kind in pick.leftOut?.contains { $0.kinds.contains(kind) } == true })
}

/// Whatever was run today, one more run gets no more than this morning's limits had left, and none of them is lifted by
/// it before tomorrow. Nobody knows what is left after a run without a distance.
@Test(arguments: 1...120)
func oneMoreRunGetsWhatTodayHasLeft(seed: Int) throws {
    var random = SeededRandom(seed)
    let area = random.pick(BodyArea.allCases.filter(\.affectsRunning))
    let spot = RandomHistory(seed: seed, area: area, signs: random.chance(0.3))
    var snapshot = snapshot(spot)
    snapshot.derived.log.forget(spot.day)
    var today = Today(at: LocalMoment(day: spot.day, hour: 18), trainingThrough: spot.day)
    let morning = Decision(snapshot.derived, today, config).normalRules.byHand
    let km = random.chance(0.1) ? 0 : Double(random.int(1...6))
    today.runs = [
        Run(id: "today", day: spot.day, start: RandomHistory.moment(spot.last, 9), minutes: 30, km: km)
    ]
    let left = km == 0 ? 0 : max(0, (morning.maxRunKm ?? .infinity) - km)

    let pick = snapshot.decide(today)
    let written = (pick.alternatives + pick.somethingElse).filter { $0.choice.kind.isRun }
    for run in written.compactMap(\.workout.run) {
        #expect(run.km <= left + 1e-6)
        #expect(run.noHills || !morning.noHills)
        #expect(run.isRunWalk || !morning.isRunWalk)
    }
    for option in pick.yourOwn ?? [] where option.choice.kind.isRun {
        #expect(option.workout.run?.mostKm ?? 0 <= left + 1e-6)
        let isTooFar = option.choice.own?.km ?? RunLengths.shortestKm > left
        #expect(option.workout.run?.mostKm != nil || !isTooFar || option.note != nil)
    }
}

/// After today's workout there can be one more, of the same kind too. It is done once there are more than before, and
/// both count.
@Test func oneMoreIsOpenUntilItIsDone() throws {
    let spot = RandomHistory(seed: 25, area: .shoulder, signs: false)
    let day = spot.day
    var snapshot = snapshot(spot)
    snapshot.derived.log.forget(day)
    var today = Today(at: LocalMoment(day: day, hour: 18), trainingThrough: day)
    func run(_ hour: Double, _ km: Double) -> Run {
        Run(id: "at \(hour)", day: day, start: RandomHistory.moment(spot.last, hour), minutes: km * 6, km: km)
    }
    today.runs = [run(9, 5)]
    let done = snapshot.decide(today)
    let free = try #require(done.yourOwn?.first)
    #expect(done.isDone && free.workout.run?.blocks.isEmpty == true)
    let cap = Decision(snapshot.derived, today, config).normalRules.runCapKm
    #expect(free.workout.run?.mostKm == cap - 5, "What was already run today counts too")

    today.choice = free.choice
    let more = snapshot.decide(today)
    #expect(!more.isDone && more.isExtra == true && more.pick == free.workout)
    today.runs.append(run(17, 3))
    let after = snapshot.decide(today)
    #expect(after.isDone && after.isExtra == nil && after.pick.kind == .rest)
    #expect(Decision(snapshot.derived, today, config).log[day]?.runKm == 8)
}

/// Another app says nothing about the kind of a run. A long one stays a long one, with what the rules have against
/// it, and a hard one isn't offered again.
@Test func aRunThatNobodyNamedIsOfferedAsWhatItLooksLike() throws {
    let today = LocalDate("2026-03-02")!
    var history = History(from: today.adding(days: -60), through: today, timeZone: "UTC")
    history.runs = (1...8).flatMap { week in
        [(1, 15.0, 3.0), (3, 6, 3), (5, 5, 8)].map { ago, km, effort in
            let day = today.adding(days: ago - 7 * week + (ago == 1 ? 5 : 0))
            return Run(
                id: "\(day)", day: day,
                start: Date(timeIntervalSince1970: Double(day.days(since: today)) * 86_400),
                minutes: km * 6, km: km, effort: Effort(effort))
        }
    }
    let snapshot = DaySnapshot(derive(history, config: config), config: config)
    let pick = snapshot.decide(Today(at: LocalMoment(day: today, hour: 7), trainingThrough: today))
    let again = try #require(pick.yourOwn).filter { $0.choice.own?.like != nil }
    #expect(again.map(\.choice.kind) == [.long, .easy])
    #expect(again.map { $0.note?.rule } == [.daily(.spacing), nil])
}

@Test func whatStopsTrainingStopsItWithoutAPickToo() {
    let well = (1...).lazy.map { RandomHistory(seed: $0, area: .shoulder, signs: false) }
        .first { own($0).run != nil && own($0).lift != nil }!
    let day = well.day
    let emergency = own(well) {
        $0.wellbeing = [
            WellbeingDay(
                day: day,
                emergencies: [.chestFaintOrBreath: [Report(at: RandomHistory.start, deviceID: "phone")]])
        ]
    }
    #expect(emergency.run == nil && emergency.lift == nil)
    #expect(emergency.runNote?.rule == .daily(.emergency) && emergency.liftNote?.rule == .daily(.emergency))

    let ill = own(well) {
        $0.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(.ill, at: RandomHistory.start))]
    }
    #expect(ill.run == nil && ill.lift == nil && ill.runNote?.rule == .daily(.ill))

    // Said on the watch, and not described yet: no run, but a lift.
    let new = own(well) { $0.hasNewSoreSpot = true }
    #expect(new.run == nil && new.lift != nil && new.runNote?.rule == .daily(.gettingWorse))
}
