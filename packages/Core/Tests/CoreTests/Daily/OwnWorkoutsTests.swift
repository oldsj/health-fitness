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

    // With a pick too, the easy day after an emergency sign has one workout. Then there is a walk.
    if day.isEasyDayOver {
        let pick = snapshot.decide(today)
        #expect(!pick.pick.kind.isTraining)
        #expect(!(pick.alternatives + pick.somethingElse).contains { $0.choice.kind.isTraining })
    }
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
