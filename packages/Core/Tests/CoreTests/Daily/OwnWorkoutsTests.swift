import Foundation
import Testing

@testable import Core

private let config = Config()

/// An invented sore spot, with the training around it or with nothing known at all.
private func look(
    _ spot: RandomHistory, knowsTraining: Bool = true, daysToRace: Int? = nil,
    _ change: (inout Today) -> Void = { _ in }
) -> (own: OwnWorkouts, day: Recommendation) {
    let day = spot.day
    var history = History(
        from: knowsTraining ? RandomHistory.day(-60) : nil, through: day, timeZone: "UTC")
    if knowsTraining { (history.runs, history.lifts, history.rides) = (spot.runs, spot.lifts, spot.rides) }
    history.pain = [spot.record]
    history.targets = daysToRace.map { WeekTargets(.finish, raceDay: day.adding(days: $0), raceKm: 10) }
    var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
    change(&today)
    let snapshot = DaySnapshot(derive(history, config: config), config: config)
    return (snapshot.ownWorkouts(today), snapshot.decide(today))
}

/// How the user is, besides the sore spot.
private enum Health: CaseIterable {
    case notAsked, fine, tired, ill, backFromIll, emergency, backFromEmergency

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
        case .tired: [felt(.tired)]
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

/// A lock hides advice, never a limit: nothing is offered without a pick that today's rules wouldn't let a
/// pick have. What the user may only do by going past advice isn't offered either.
@Test(arguments: 1...175)
func nothingIsLooserWithoutAPick(seed: Int) throws {
    var random = SeededRandom(seed)
    let spot = RandomHistory(seed: seed)
    let health = Health.allCases[seed % Health.allCases.count]
    let (isNew, knowsTraining) = (random.chance(0.05), random.chance(0.8))
    let daysToRace = random.pick([nil, nil, nil, 0, 1, 4])
    func change(_ today: inout Today) {
        today.wellbeing = health.days(until: spot.day)
        today.hasNewSoreSpot = isNew
    }
    let (own, day) = look(spot, knowsTraining: knowsTraining, daysToRace: daysToRace, change)
    // That something is done already is about the plan. Here there is one run and one lift a day.
    let limits = Limits.strictest(day.rulesFired.filter { $0.rule != .alreadyTrained }.map(\.limits))

    if let run = own.run {
        #expect(!limits.forbidsRuns && !limits.blockedRuns.contains(.easy))
        #expect(run.mostKm > 0 && run.mostKm <= limits.maxRunKm ?? .infinity)
        #expect(run.isEasyOnly || !limits.blockedRuns.contains(.quality))
        #expect(run.noHills || !limits.noHills)
        #expect(run.isRunWalk || !limits.isRunWalk)
        // Unknown isn't zero, and it isn't free either.
        if !knowsTraining { #expect(run.mostKm <= config.training.runCapFloorKm) }
        let back = day.rulesFired.first { $0.rule == .ill }?.reasons
        if back == [.easyDayAfterEmergency] {
            let easy = look(spot, knowsTraining: knowsTraining, daysToRace: daysToRace) {
                change(&$0)
                $0.choice = Choice(.easy)
            }.day
            #expect(run.mostKm <= easy.pick.run?.km ?? 0)
        }
        #expect(back == nil || own.runNote?.uses.contains(.illness) == true)
        let spots = day.pain.filter { $0.area.affectsRunning && $0.state != .resolved }
        #expect(spots.isEmpty || own.runNote?.uses.contains(.pain) == true)
    }
    #expect((own.race != nil) == (day.pick.kind == .race))
    #expect(own.run != nil || own.race != nil || own.runNote != nil)

    if let lift = own.lift {
        #expect(!limits.forbidsLifts && limits.lift != .none && daysToRace != 0)
        #expect(lift.mode == .light || limits.lift == .normal)
        #expect(limits.areas.allSatisfy { lift.areas[$0] ?? .noIncrease >= $1 })
        #expect(limits.avoidExercises.isSubset(of: lift.avoidExercises))
    } else {
        #expect(own.liftNote != nil)
    }
}

@Test func whatStopsTrainingStopsItWithoutAPickToo() {
    let well = (1...).lazy.map { RandomHistory(seed: $0, area: .shoulder, signs: false) }
        .first { look($0).own.run != nil && look($0).own.lift != nil }!
    let day = well.day
    let emergency = look(well) {
        $0.wellbeing = [
            WellbeingDay(
                day: day,
                emergencies: [.chestFaintOrBreath: [Report(at: RandomHistory.start, deviceID: "phone")]])
        ]
    }.own
    #expect(emergency.run == nil && emergency.lift == nil)
    #expect(emergency.runNote?.rule == .daily(.emergency) && emergency.liftNote?.rule == .daily(.emergency))

    let ill = look(well) {
        $0.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(.ill, at: RandomHistory.start))]
    }.own
    #expect(ill.run == nil && ill.lift == nil && ill.runNote?.rule == .daily(.ill))

    // Said on the watch, and not described yet: no run, but a lift.
    let new = look(well) { $0.hasNewSoreSpot = true }.own
    #expect(new.run == nil && new.lift != nil && new.runNote?.rule == .daily(.gettingWorse))
}
