import Foundation
import Testing

@testable import Core

/// What must hold whatever happened before, on a few invented histories. The rules themselves have
/// their own tests with written-out answers.
@Test func worseOrUnknownNeverLoosensToday() {
    func rules(_ history: RandomHistory, _ log: DayLog? = nil, _ record: PainRecord? = nil) -> DailyRules {
        var input = DailyInput(
            day: history.day, log: log ?? history.log, pain: [record ?? history.record])
        input.plannedKm = 8
        return DailyRules(input)
    }
    for seed in 0..<40 {
        var random = SeededRandom(seed &+ 1_000_000)
        let history = RandomHistory(seed: seed)
        let at = RandomHistory.moment(history.last, random.pick([7, 20]))
        var before = history
        before.checkIns.removeAll { $0.day == history.day && $0.moment == .morning }
        let unanswered = rules(before)
        var checkIn = PainCheckIn(
            issueID: "issue", day: history.day, moment: .morning,
            during: PainLevel(random.int(0...4), at: at),
            thisMorning: PainLevel(random.int(0...4), at: at), signsAnswered: true)
        before.checkIns.append(checkIn)

        // More pain, or a sign.
        switch random.int(0...2) {
        case 0: checkIn.thisMorning!.value = random.int(checkIn.thisMorning!.value...10)
        case 1: checkIn.during!.value = random.int(checkIn.during!.value...10)
        default: checkIn.signs = reports([random.pick(PainSign.allCases)], at: at)
        }
        var after = before
        after.checkIns[after.checkIns.count - 1] = checkIn
        let (old, new) = (rules(before), rules(after))
        #expect(new.pain[0].state >= old.pain[0].state, "seed \(seed)")
        #expect(new.limits.isAtLeastAsStrict(as: old.limits), "seed \(seed)")

        // No answer today, against the best one. Time limits and averages need 3 check-ins in a
        // week, and one more can be the third.
        checkIn.signs = [:]
        checkIn.during = nil
        checkIn.thisMorning = PainLevel(0, at: at)
        after.checkIns[after.checkIns.count - 1] = checkIn
        let best = rules(after)
        if ![.worseTooLong, .notImproving, .averageUp].contains(best.pain[0].cause) {
            #expect(unanswered.limits.isAtLeastAsStrict(as: best.limits), "seed \(seed)")
        }

        // The last days haven't synced, against days off.
        let last = history.day.adding(days: -1 - seed % 6)
        var off = DayLog(
            runs: history.runs.filter { $0.day <= last }, lifts: history.lifts.filter { $0.day <= last },
            rides: history.rides.filter { $0.day <= last }, from: history.log.from, through: history.day)
        let known = rules(history, off)
        off.through = last
        #expect(rules(history, off).limits.isAtLeastAsStrict(as: known.limits), "seed \(seed)")

        // From two devices, in any order and more than once.
        var record = PainRecord(issue: history.issue)
        for checkIn in history.checkIns.shuffled(using: &random) { record.add(checkIns: [checkIn, checkIn]) }
        record.add(visits: history.visits.shuffled(using: &random) + history.visits)
        #expect(rules(history, nil, record) == rules(history), "seed \(seed)")
    }
}
