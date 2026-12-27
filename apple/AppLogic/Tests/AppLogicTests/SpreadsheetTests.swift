import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

/// Reads a file the way a spreadsheet does, each row by its column names.
private func rows(_ file: Spreadsheet, _ store: Store) throws -> [[String: String]] {
    let data = try store.read { try file.file($0, today: today) }
    #expect(data.starts(with: [0xEF, 0xBB, 0xBF]))
    var rows: [[String]] = [[""]]
    var isQuoted = false
    func append(_ scalar: Unicode.Scalar) {
        rows[rows.count - 1][rows[rows.count - 1].count - 1].unicodeScalars.append(scalar)
    }
    for scalar in String(decoding: data.dropFirst(3), as: UTF8.self).unicodeScalars {
        switch scalar {
        // Two of them inside quotes are one: the second opens them again.
        case "\"":
            isQuoted.toggle()
            if isQuoted, !rows[rows.count - 1].last!.isEmpty { append("\"") }
        case "," where !isQuoted: rows[rows.count - 1].append("")
        case "\r" where !isQuoted: break
        case "\n" where !isQuoted: rows.append([""])
        default: append(scalar)
        }
    }
    #expect(rows.last == [""])
    let header = try #require(rows.first)
    return try rows.dropFirst().dropLast().map { row in
        try #require(row.count == header.count)
        return Dictionary(uniqueKeysWithValues: zip(header, row))
    }
}

/// Nothing is there twice, nothing is missing, and no text turns into a formula.
@Test func theFilesForASpreadsheetHoldWhatTheRecordsHold() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    let health = try phone.store.read { try $0.all(Store::Workout.self) }
    let counted = health.filter(\.body.counts)
    #expect(counted.count < health.count)
    _ = try phone.start(.lb)
    let next = try #require(try phone.next(phone.liftDay()))

    // One lift that Health has from another app, and one that it doesn't have.
    let known = try #require(counted.last { $0.body.type == "lift" })
    // Something invisible comes first, and an accent after the closing quote.
    let note = "\u{200B}=1+1 \"slow\"\u{301},=2+2\nthen better"
    func doLift(at time: Date) throws -> LiftSession {
        var lift: LiftSession?
        try phone.store.write(now: time) { writer in
            var session = try writer.startLift(
                next.plan, from: next.book, gym: next.gymID, day: Day(today), tz: zone.identifier)
            for set in session.exercises.flatMap(\.sets).dropLast() {
                session = try writer.logSet(set.id, in: session.id, reps: set.plan.reps, weight: .lb(47.5))
            }
            try writer.saveNote(note, in: session.id)
            lift = try writer.finishLift(session.id)
        }
        return try #require(lift)
    }
    let twice = try doLift(at: known.body.startedAt.date + 300)
    let once = try doLift(at: now)

    // The same for runs. The one in Health is two parts of ours.
    let run = try #require(counted.last { $0.body.type == "run" })
    let ownRun = RecordID.new()
    let half = run.body.endedAt.date.timeIntervalSince(run.body.startedAt.date) / 2
    try phone.store.write(now: now) { writer in
        for (id, start, length) in [
            (RecordID.new(), run.body.startedAt.date, half), (.new(), run.body.startedAt.date + half, half),
            (ownRun, now - 3_600, 1_500),
        ] {
            try writer.save(
                RunSession(
                    startedAt: Moment(start), endedAt: Moment(start + length), day: Day(today),
                    tz: zone.identifier, indoor: false, activeSeconds: 1_470, km: 4.123, endedAs: .done),
                id: id)
        }
        try writer.answer(Question.leftOut, .bool(true), on: today, about: run.id)
    }

    let workouts = try rows(.workouts, phone.store)
    #expect(workouts.count == counted.count + 2)
    #expect(Set(workouts.map { $0["id"]! }) == Set((counted.map(\.id) + [once.id, ownRun]).map(\.text)))
    let km = workouts.compactMap { Double($0["distance_km"]!) }.reduce(0, +)
    #expect(abs(km - counted.compactMap(\.body.km).reduce(4.123, +)) < 1e-9)
    #expect(workouts.filter { $0["left_out"] == "true" }.map { $0["id"] } == [run.id.text])
    #expect(
        workouts.filter { !$0["note"]!.isEmpty }.map { [$0["id"], $0["note"]] }
            == [[known.id.text, "'" + note], [once.id.text, "'" + note]])
    let own = try #require(workouts.first { $0["id"] == once.id.text })
    #expect(own["start"] == "2026-03-18T12:00:00.000-05:00" && own["distance_km"] == "")

    let sets = try rows(.liftSets, phone.store)
    for (lift, id) in [(twice, known.id), (once, once.id)] {
        let done = lift.exercises.flatMap(\.sets).compactMap(\.result)
        #expect(done.count == lift.exercises.flatMap(\.sets).count - 1)
        let there = sets.filter { $0["workout_id"] == id.text }
        #expect(there.map { $0["reps"]! + $0["hold_s"]! } == done.map { String($0.reps) })
        #expect(there.allSatisfy { $0["weight_lb"] == "47.5" && $0["weight_kg"] == "21.545637575" })
    }
    #expect(sets.count == (twice.exercises + once.exercises).flatMap(\.sets).count { $0.state == .done })

    let bests = try rows(.bests, phone.store)
    #expect(bests.contains { $0["for_reps"] == "5" && $0["weight_lb"] == "47.5" })
    #expect(bests.last?["best"] == "Longest run")
    #expect(try rows(.nights, phone.store).isEmpty)
}
