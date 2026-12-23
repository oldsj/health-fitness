import Foundation
import Testing

@testable import Store

private let monday = day("2026-03-02")
private let quality = RecordID("0c0c0c0c-0000-4000-8000-000000000011")!
private let rest = RecordID("0c0c0c0c-0000-4000-8000-000000000012")!

private func session(_ date: String, _ kind: SessionKind, _ minutes: Int?) -> PlannedSession {
    PlannedSession(weekStart: monday, date: day(date), kind: kind, minutes: minutes)
}
private func week(_ revision: Int) -> PlanWeek {
    PlanWeek(weekStart: monday, revision: revision, phase: .steady)
}
private func kinds(_ plan: FirstPlan?) -> [String] {
    plan?.sessions.map { "\($0.date.text) \($0.kind.rawValue) \($0.minutes ?? 0)" } ?? []
}

@Test func keepsTheWeekAsItStoodWhenItBegan() throws {
    let store = try TestFolder().store()
    func first() throws -> [String] { kinds(try store.read { try $0.firstPlan(weekStart: monday) }) }

    // Planned the week before, then changed before it began. Only the last of these counts.
    try store.write(now: at("01T18:00")) { writer in
        let sunday = day("2026-03-01")
        try writer.savePlan(
            week(0), sessions: [quality: session("2026-03-03", .runQuality, 40)], today: sunday)
        try writer.savePlan(
            week(1),
            sessions: [
                quality: session("2026-03-04", .runQuality, 45), rest: session("2026-03-05", .rest, nil),
            ], today: sunday)
    }
    let planned = ["2026-03-04 run_quality 45", "2026-03-05 rest 0"]
    #expect(try first() == planned)
    #expect(try store.read { try $0.all(FirstPlan.self) }.isEmpty)

    // During the week it becomes an easy run on another day.
    try store.write(now: at("03T18:00")) { writer in
        try writer.savePlan(
            week(2), sessions: [quality: session("2026-03-05", .runEasy, 30)], today: day("2026-03-03"))
        try writer.editSession(quality, today: day("2026-03-05")) { $0.state = .done }
    }
    #expect(try first() == planned)
    #expect(try store.read { try $0.sessions(weekStart: monday) }.map(\.body.kind) == [.runEasy])

    // What is done stays done.
    #expect(throws: StoreError.self) {
        try store.write(now: at("06T18:00")) {
            try $0.savePlan(
                week(3), sessions: [quality: session("2026-03-06", .runLong, 90)], today: day("2026-03-06"))
        }
    }
    try store.write(now: at("06T18:00")) {
        try $0.savePlan(week(3), sessions: [:], today: day("2026-03-06"))
    }
    #expect(try store.read { try $0.sessions(weekStart: monday) }.map(\.body.state) == [.done])
}

@Test func aWeekThatStartsInTheMiddleKeepsItsFirstPlan() throws {
    let store = try TestFolder().store()
    let thursday = day("2026-03-05")
    try store.write(now: at("05T08:00")) { writer in
        try writer.savePlan(
            week(0), sessions: [quality: session("2026-03-06", .runEasy, 25)], today: thursday)
        try writer.savePlan(week(1), sessions: [quality: session("2026-03-07", .walk, 20)], today: thursday)
    }
    #expect(kinds(try store.read { try $0.firstPlan(weekStart: monday) }) == ["2026-03-06 run_easy 25"])
}

@Test func movesByHandOutliveANewLayout() throws {
    let store = try TestFolder().store()
    func moves() throws -> [String] {
        try store.read { try $0.handMoves(weekStart: monday) }.map {
            "\($0.body.kind.rawValue) \($0.body.fromDate.text) \($0.body.toDate.text)"
        }
    }
    let sunday = day("2026-03-01")
    try store.write(now: at("01T18:00")) { writer in
        try writer.savePlan(
            week(0), sessions: [quality: session("2026-03-03", .runQuality, 40)], today: sunday)
        try writer.keepHandMove(session: quality, to: day("2026-03-05"))
        try writer.savePlan(
            week(1), sessions: [quality: session("2026-03-05", .runQuality, 40)], today: sunday)
        try writer.keepHandMove(session: quality, to: day("2026-03-06"))
        // A new layout with new sessions.
        try writer.savePlan(week(2), sessions: [rest: session("2026-03-03", .rest, nil)], today: sunday)
    }
    #expect(try moves() == ["run_quality 2026-03-03 2026-03-06"])
    try store.write(now: at("01T19:00")) { try $0.putBack(session: quality) }
    #expect(try moves().isEmpty)
}
