import Testing

@testable import Core

private let day = LocalDate("2026-03-18")!

/// Someone with this many days of training, and nights since then or not at all.
private func steps(
    days: Int?, nights: Int? = nil, nightsAgo: Int? = nil, usualKm: Double? = 20,
    nothingOlder: Set<PastSource> = [], config: Config = Config()
) -> PastSteps {
    PastSteps(
        PastFacts(
            from: days.map { day.adding(days: 1 - $0) }, nights: nights,
            firstNight: (nightsAgo ?? nights).map { day.adding(days: -$0) }, nothingOlder: nothingOlder),
        usualWeekKm: usualKm, on: day, config: config)
}

/// Each stays locked one day short of its step, says that one is left, and opens on it.
@Test(arguments: [
    (PastStep.score, 14), (.settledScore, 28), (.plan, 28), (.load, 28), (.range, 60), (.trends, 90),
])
func aStepOpensOnItsDayAndNotBefore(step: PastStep, needed: Int) throws {
    let countsNights = [.score, .settledScore, .range].contains(step)
    func after(_ count: Int) -> PastSteps {
        countsNights ? steps(days: 5, nights: count) : steps(days: count)
    }
    let before = after(needed - 1)
    #expect(!before.open.contains(step))
    #expect(before.waits.first { $0.step == step }?.left == 1)
    #expect(after(needed).open.contains(step))
    #expect(!after(needed).waits.contains { $0.step == step })
}

/// It opens the pick, and nothing that is made of days or nights that nobody has.
@Test func nothingOlderOpensOnlyThePick() {
    let all = Set(PastSource.allCases)
    for nights in [nil, 0, 13] {
        let said = steps(days: nil, nights: nights, nothingOlder: all)
        #expect(said.open == [.plan])
        #expect(steps(days: nil, nights: nights, nothingOlder: [.nights]).open.isEmpty)
    }
}

@Test func theNextStepIsTheNearestOne() {
    let new = steps(days: nil, usualKm: nil)
    #expect(new.open.isEmpty && new.next?.step == .plan && new.next?.left == 28)
    let some = steps(days: 10, nights: 5)
    #expect(some.next == .init(step: .score, left: 9, needed: 14, countsNights: true))
    #expect(steps(days: 90, nights: 80).waits.isEmpty)
    #expect(steps(days: 90, nights: 20).isScoreEarly && !steps(days: 90, nights: 28).isScoreEarly)
    // No number of days brings the load to someone who runs little, or not at all.
    #expect(steps(days: 40, usualKm: 7.9).waits.map(\.step) == [.trends])
    var lifter = Config()
    lifter.plan.mix = Mix(lift: 3)
    #expect(steps(days: 5, config: lifter).waits.map(\.step) == [.plan, .trends])
}
