import Foundation
import Testing

@testable import Core

private func feel(_ ago: Int, _ feel: Feel, hour: Double = 8, hasPassed: Bool = false) -> FeelEntry {
    FeelEntry(
        day: today.adding(days: -ago), feel: feel,
        at: at("2026-02-20 00:00").addingTimeInterval((Double(-ago) * 24 + hour) * 3_600),
        illHasPassed: hasPassed)
}

private func moment(_ ago: Int, _ hour: Double) -> Date { feel(ago, .fine, hour: hour).at }

private func report(_ ago: Int, hour: Double = 9, takenBackAfter seconds: Double? = nil) -> EmergencyReport {
    let at = moment(ago, hour)
    return EmergencyReport(
        id: "e\(ago)", day: today.adding(days: -ago), at: at, sign: .chestPain,
        takenBackAt: seconds.map { at.addingTimeInterval($0) })
}

private func cleared(_ ago: Int, hour: Double = 12) -> DoctorClearance {
    DoctorClearance(day: today.adding(days: -ago), at: moment(ago, hour))
}

@Suite struct WellbeingRules {
    private func status(
        _ feels: [FeelEntry] = [], _ emergencies: [EmergencyReport] = [],
        _ clearances: [DoctorClearance] = [],
        runs: [Run] = [], known: Int? = 60
    ) -> Wellbeing {
        WellbeingLog(feels: feels, emergencies: emergencies, clearances: clearances)
            .status(on: today, training: log(runs, known: known))
    }

    @Test func illLastsUntilTheUserSaysItHasPassed() {
        #expect(status([feel(9, .ill)]).isIll)
        #expect(status([feel(9, .ill), feel(3, .tired)]).isIll, "tired isn't passed")
        #expect(!status([feel(9, .ill), feel(0, .tired, hasPassed: true)]).isIll)
        #expect(!status([feel(9, .ill), feel(0, .fine)]).isIll)
        // One easy day first, and it has to be a day with training.
        #expect(status([feel(9, .ill), feel(0, .fine)]).needsEasyDay)
        #expect(status([feel(9, .ill), feel(4, .fine)]).needsEasyDay)
        #expect(!status([feel(9, .ill), feel(4, .fine)], runs: [run(2, 5)]).needsEasyDay)
        #expect(status([feel(9, .ill), feel(4, .fine)], runs: [run(5, 5)]).needsEasyDay)
        #expect(status([feel(9, .ill), feel(4, .fine)], runs: [run(0, 5)]).needsEasyDay)
        #expect(!status([feel(4, .fine)]).needsEasyDay)
    }

    @Test func theLatestFeelOfADayCounts() {
        #expect(status([feel(0, .ill, hour: 7), feel(0, .fine, hour: 9)]).feel == .fine)
        #expect(status([feel(0, .fine, hour: 9), feel(0, .ill, hour: 7)]).feel == .fine)
        #expect(status([feel(0, .fine), feel(0, .ill)]).isIll, "at the same moment, the careful one")
        #expect(status([feel(1, .fine)]).feel == nil, "yesterday's is never used")
    }

    @Test func anEmergencyLastsUntilADoctorSaysOK() {
        #expect(status([], [report(0)]).emergencies == [.chestPain])
        #expect(status([feel(0, .fine)], [report(50)]).emergencies == [.chestPain], "fine isn't enough")
        #expect(status([], [report(5)], [cleared(6)]).emergencies == [.chestPain], "from before it")
        #expect(status([], [report(5)], [cleared(5, hour: 8)]).emergencies == [.chestPain])
        #expect(status([], [report(5)], [cleared(3)]).emergencies.isEmpty)
        #expect(status([], [report(5), report(2)], [cleared(3)]).emergencies == [.chestPain])
        // Still nothing on the day itself.
        #expect(status([], [report(0)], [cleared(0)]).emergencies == [.chestPain])
        // Then one easy day.
        #expect(status([], [report(5)], [cleared(3)]).needsEasyDay)
        #expect(status([], [report(5)], [cleared(3)], runs: [run(4, 5)]).needsEasyDay)
        #expect(!status([], [report(5)], [cleared(3)], runs: [run(1, 5)]).needsEasyDay)
    }

    @Test func aMistapCountsOnlyAtOnce() {
        #expect(status([], [report(0, takenBackAfter: 60)]) == Wellbeing())
        #expect(status([], [report(0), report(0, takenBackAfter: 60)]) == Wellbeing(), "either copy")
        #expect(status([], [report(0, takenBackAfter: 601)]).emergencies == [.chestPain])
        #expect(status([], [report(3, takenBackAfter: 86_400)]).emergencies == [.chestPain])
        #expect(status([], [report(0, takenBackAfter: -60)]).emergencies == [.chestPain])
    }

    /// Whatever else happened, nobody trains between an emergency sign and a doctor's OK.
    @Test func noTrainingBeforeADoctorSaysOK() {
        for seed in 0..<500 {
            var random = SeededRandom(seed)
            let ago = random.int(0...40)
            var input = DailyInput(
                day: today, log: log((1...30).filter { _ in random.chance(0.4) }.map { run($0, 5) }))
            input.wellbeing.feels = (0...40).filter { _ in random.chance(0.5) }.map {
                feel($0, random.pick([.fine, .tired, .ill]), hasPassed: random.chance(0.5))
            }
            input.wellbeing.emergencies = [report(ago)]
            input.wellbeing.clearances = (ago...60).filter { _ in random.chance(0.1) }.map {
                cleared($0, hour: 6)
            }
            input.isRaceDay = random.chance(0.3)
            let blocked = DailyRules(input)
            #expect(blocked.fired.first?.rule == .emergency, "seed \(seed)")
            #expect(blocked.limits.blockedRuns == .all && blocked.limits.forbidsRuns, "seed \(seed)")
            #expect(blocked.limits.lift == .none && blocked.limits.forbidsLifts, "seed \(seed)")

            guard ago > 0 else { continue }
            input.wellbeing.clearances.append(cleared(random.int(0...ago), hour: 12))
            #expect(!DailyRules(input).fired.contains { $0.rule == .emergency }, "seed \(seed)")
        }
    }
}
