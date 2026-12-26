import Foundation
import Testing

@testable import Core

private let config = Config()

/// An invented sore spot, with the training around it or with nothing known at all.
private func look(
    _ spot: RandomHistory, knowsTraining: Bool = true, _ change: (inout Today) -> Void = { _ in }
) -> (own: OwnWorkouts, day: Recommendation) {
    let day = spot.day
    var history = History(
        from: knowsTraining ? RandomHistory.day(-60) : nil, through: day, timeZone: "UTC")
    if knowsTraining { (history.runs, history.lifts, history.rides) = (spot.runs, spot.lifts, spot.rides) }
    history.pain = [spot.record]
    var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
    change(&today)
    let snapshot = DaySnapshot(derive(history, config: config), config: config)
    return (snapshot.ownWorkouts(today), snapshot.decide(today))
}

/// Whatever is known, a run without a plan is never longer than one that the user chooses by hand, and one
/// that isn't there says why.
@Test(arguments: 1...60, [true, false])
func aRunWithoutAPlanKeepsTheLimits(seed: Int, knowsTraining: Bool) throws {
    let spot = RandomHistory(seed: seed)
    let (own, day) = look(spot, knowsTraining: knowsTraining)
    let states = day.pain.filter { $0.area.affectsRunning }
    if let run = own.run {
        #expect(!states.contains { $0.state == .stop })
        #expect(run.mostKm > 0 && states.allSatisfy { run.mostKm <= $0.limits.maxRunKm ?? .infinity })
        #expect(states.allSatisfy { !$0.limits.noHills || run.noHills })
        #expect(states.allSatisfy { !$0.limits.isRunWalk || run.isRunWalk })
        // Unknown isn't zero, and it isn't free either.
        if !knowsTraining { #expect(run.mostKm <= config.training.runCapFloorKm) }
    } else {
        #expect(own.runNote != nil)
    }
    if own.lift == nil { #expect(own.liftNote != nil) }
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
