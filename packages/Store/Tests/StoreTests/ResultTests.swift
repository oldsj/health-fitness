import Foundation
import GRDB
import Testing

@testable import Store

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: repo.appending(path: "vectors/store/\(name)"))
}

/// The columns of every table.
private func columns(_ url: URL) throws -> [String: [String]] {
    let database = try DatabaseQueue(path: url.path)
    defer { try? database.close() }
    return try database.read { db in
        let names = try String.fetchAll(
            db,
            sql: """
                SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
                AND name <> 'grdb_migrations'
                """)
        return try Dictionary(
            uniqueKeysWithValues: names.map { ($0, try db.columns(in: $0).map(\.name)) })
    }
}

/// Every row of these columns, as text.
private func rows(_ url: URL, of columns: [String: [String]]) throws -> [String: [String]] {
    let database = try DatabaseQueue(path: url.path)
    defer { try? database.close() }
    return try database.read { db in
        try Dictionary(
            uniqueKeysWithValues: columns.map { table, names in
                let sql = "SELECT \(names.map { "\"\($0)\"" }.joined(separator: ", ")) FROM \(table)"
                return (table, try Row.fetchAll(db, sql: sql).map(\.debugDescription).sorted())
            })
    }
}

/// The phones that get this version have real lifts on them.
@Test func theUpgradeForRecordsOnlyAdds() throws {
    let folder = try TestFolder()
    let sql = String(decoding: try fixture("database-7.sql"), as: UTF8.self)
    let old = try DatabaseQueue(path: folder.file().path)
    try old.writeWithoutTransaction { try $0.execute(sql: sql) }
    try old.close()
    // Version 9 makes records of the readings, see `theReadingsOfTheVersionBeforeBecomeRecords`.
    let oldColumns = try columns(folder.file()).filter { $0.key != "health_day" }
    let before = try rows(folder.file(), of: oldColumns)
    #expect(before["lift_event"]?.isEmpty == false && before["lift_set"]?.isEmpty == false)

    _ = try folder.store()
    // A table may have a new column, but each old one still holds what it held.
    #expect(try rows(folder.file(), of: oldColumns) == before)
    let new = try columns(folder.file()).filter { ["run_effort", "result"].contains($0.key) }
    #expect(try rows(folder.file(), of: new) == ["run_effort": [], "result": []])
}

@Test func resultsOfTwoDevicesBecomeOne() throws {
    let pair = try Pair("new phone", as: .phone)
    let run = RecordID.new()
    func effort(_ seconds: Double, method: Int = 1) -> SavedRunEffort {
        SavedRunEffort(
            workoutUUID: run, day: day("2026-03-04"), methodVersion: method, trusted: true, indoor: false,
            efforts: [.init(what: "run_mile", seconds: seconds)])
    }
    var jump = SavedResult(
        day: day("2026-03-04"), what: "jump_broad", valueMilli: 210_000, unit: .cm, method: "tape")
    let lift = SavedResult(
        day: day("2026-03-04"), what: "lift_squat", valueMilli: 90_000, unit: .kg, reps: 5, method: "lifted")

    // Both phones read the same run, and only one of them has the newer method.
    try pair.phone.write(now: at("04T08:00")) { try $0.save(effort(500)) }
    try pair.watch.write(now: at("04T09:00")) { try $0.save(effort(498, method: 2)) }
    let ids = try pair.phone.make("04T10:00") { [try $0.save(jump), try $0.save(lift)] }
    try pair.sync()
    #expect(try pair.phone.read { try $0.all(SavedRunEffort.self) }.map(\.body) == [effort(498, method: 2)])
    let copy = try pair.phone.export()

    // One is corrected on one phone, and the other deleted on the other.
    jump.valueMilli = 212_000
    try pair.phone.write(now: at("04T11:00")) { try $0.save(jump, id: ids[0]) }
    try pair.watch.write(now: at("04T11:30")) {
        try $0.delete(SavedResult.self, ids[1])
        try $0.delete(SavedRunEffort.self, SavedRunEffort.id(workout: run))
    }
    try pair.sync()
    // The copy from before that brings nothing back.
    try pair.phone.importFile(copy)
    #expect(try pair.phone.read { try $0.all(SavedResult.self) }.map(\.body) == [jump])
    #expect(try pair.phone.read { try $0.all(SavedRunEffort.self) }.isEmpty)
}

/// Saved here or on the other phone, what is said about records makes no pick old. Another answer does.
@Test func nothingAboutRecordsMakesAPickOld() throws {
    let pair = try Pair("new phone", as: .phone)
    func counters() throws -> [Int] {
        try [pair.phone, pair.watch].map { try $0.read { try $0.inputCounter() } }
    }
    let before = try counters()
    try pair.phone.write(now: at("04T08:00")) { writer in
        try writer.save(
            SavedResult(
                day: day("2026-03-04"), what: "run_mile", valueMilli: 425_000, unit: .s, method: "hand_timed")
        )
        for question in [Answer.notARecord, Answer.runPlace] {
            try writer.save(
                Answer(day: day("2026-03-04"), question: question, workoutUUID: .new(), value: .bool(true)))
        }
    }
    try pair.sync()
    #expect(try counters() == before)
    try pair.phone.write(now: at("04T08:00")) {
        try $0.save(
            Answer(day: day("2026-03-04"), question: "was_race", workoutUUID: .new(), value: .bool(true)))
    }
    try pair.sync()
    #expect(try zip(counters(), before).allSatisfy { $0 > $1 })
}

/// A copy from version 7 knows nothing of results, and takes none away.
@Test func anOlderCopyLeavesTheResults() throws {
    let store = try TestFolder().store()
    let result = SavedResult(
        day: day("2026-03-04"), what: "run_mile", valueMilli: 425_000, unit: .s, method: "hand_timed")
    let id = try store.make("04T08:00") { try $0.save(result) }

    try store.importFile(try fixture("export-7.json"))
    #expect(try store.read { try $0.find(SavedResult.self, id) }?.body == result)

    let restored = try TestFolder().store()
    try restored.importFile(store.export())
    #expect(try restored.read { try $0.find(SavedResult.self, id) }?.body == result)
    #expect(try restored.export() == store.export())
}
