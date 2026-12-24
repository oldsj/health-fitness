import Testing

@testable import Store

@Test func theLastRaceSetIsTheOneThatCounts() throws {
    let folder = try TestFolder()
    let risk = Goal.AcceptedRisk(shownText: "Exactly this. \"Really\" 1.6 ×", at: moment("03T08:00"))
    let first = Goal(setOn: day("2026-03-02"), raceDay: day("2026-05-10"), km: 10, targetSeconds: 3_000)
    var second = first
    second.raceDay = day("2026-04-12")
    second.risk = risk
    do {
        let store = try folder.store()
        try store.write(now: at("03T07:00")) { try $0.setGoal(first) }
        // The clock was set back.
        try store.write(now: at("02T07:00")) { try $0.setGoal(second) }
        #expect(try store.read { try $0.goal() }?.body == second)
    }
    // From the file, and in a copy.
    let store = try folder.store()
    #expect(try store.read { try $0.goal() }?.body.risk == risk)
    let copy = try folder.store("copy")
    _ = try copy.importFile(store.export())
    #expect(try copy.read { try $0.goal() }?.body == second)

    try store.write(now: at("04T07:00")) { try $0.endGoal() }
    #expect(try store.read { try $0.goal() } == nil)
    #expect(try store.read { try $0.all(Goal.self) }.map(\.body.state) == [.ended, .ended])
}
