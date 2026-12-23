import Foundation
import Testing

@testable import ProbeLogic

private func hours(_ start: Double, _ end: Double) -> DateInterval {
    DateInterval(
        start: Date(timeIntervalSince1970: start * 3600), end: Date(timeIntervalSince1970: end * 3600))
}

@Test func theLongestStretchOfSleepWins() {
    // A nap, then a night with an hour awake in it, out of order.
    let night = sleepWindow(asleep: [hours(26, 30), hours(14, 15), hours(22, 25)])
    #expect(night == hours(22, 30))
    #expect(sleepWindow(asleep: []) == nil)
}

@Test func timedStepsAreFoundInOrder() {
    let planned: [TimeInterval?] = [180, 60, 60, nil]
    #expect(timedStepsFound(planned: planned, found: [181, 60, 59, 140]) == (3, 3))
    // A split of another length in between doesn't matter. A missing step does.
    #expect(timedStepsFound(planned: planned, found: [180, 402, 60]) == (2, 3))
    #expect(timedStepsFound(planned: planned, found: []) == (0, 3))
}

@Test func dayTotals() {
    func verdict(
        _ samples: [String: Double], _ statistics: [String: Double], _ merged: Double?
    ) -> DayTotal.Verdict {
        DayTotal(samples: samples, statistics: statistics, merged: merged).verdict
    }
    #expect(verdict([:], [:], nil) == .empty)
    #expect(verdict(["watch": 4000, "phone": 3000], ["watch": 4000, "phone": 3000], 4600) == .match)
    #expect(verdict(["watch": 4000], [:], nil) == .missing)
    #expect(verdict(["watch": 4000], ["watch": 2500], 2500) == .differs)
    #expect(verdict(["watch": 4000, "phone": 3000], ["watch": 4000, "phone": 3000], 3500) == .differs)
}

@Test func aSamplePastMidnightIsSharedOut() {
    #expect(amount(100, of: hours(23, 25), in: hours(0, 24)) == 50)
    #expect(amount(100, of: hours(24, 24), in: hours(0, 24)) == 0)
    #expect(amount(100, of: hours(24, 24), in: hours(24, 48)) == 100)
}
