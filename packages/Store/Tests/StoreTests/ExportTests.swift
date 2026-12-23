import Foundation
import GRDB
import Testing

@testable import Store

@Test func exportImportExportGivesTheSameBytes() throws {
    let folder = try TestFolder()
    let first = try folder.store("a")
    try Samples.fill(first)
    let file = try first.export()

    let second = try folder.store("b")
    let result = try second.importFile(file)
    #expect(result.added == Samples.all.count + 1)
    #expect(try second.export() == file)
    #expect(second.deviceID != first.deviceID)

    // Again, over itself.
    let again = try second.importFile(file)
    #expect(again == .init(unchanged: result.added))
    #expect(try second.export() == file)

    // The order and layout of the file don't matter.
    let records = try ExportFile.read(file)
    var random = SeededRandom(2)
    let third = try folder.store("c")
    try third.importFile(ExportFile.write(records.shuffled(using: &random)))
    #expect(try third.export() == file)
}

@Test func emptyDatabaseExportsAndImports() throws {
    let folder = try TestFolder()
    let file = try folder.store("a").export()
    #expect(try folder.store("b").importFile(file) == .init())
}

/// Many invented picks, enough to push pages out to disk before the import is done.
private func largeFile(in folder: TestFolder) throws -> (Data, count: Int) {
    let store = try folder.store("large")
    let words = String(repeating: "invented ", count: 100)
    let picks = (0..<1000).map { number in
        var pick = Pick(
            day: day("2026-03-02"), kind: .rest, output: .array([.string(words), .number(Double(number))]),
            engineVersion: "1", configVersion: 1, madeOn: .phone, hasLastNight: false, inputCounter: 1)
        pick.inputsHash = Samples.hash
        return pick
    }
    try store.insert(picks, editedAt: moment("02T07:00"))
    try Samples.fill(store)
    return (try store.export(), picks.count + Samples.all.count + 1)
}

@Test func importThatFailsMidwayChangesNothing() throws {
    let folder = try TestFolder()
    let (file, count) = try largeFile(in: folder)
    let store = try folder.store()
    try store.write(now: at("01T07:00")) { try $0.saveFeel(.fine, on: day("2026-03-01")) }
    let before = try store.export()
    struct Stop: Error {}
    for stop in [1, count / 2, count] {
        #expect(throws: Stop.self) { try store.importFile(file) { if $0 == stop { throw Stop() } } }
        #expect(try store.export() == before)
        #expect(try store.read { try $0.painStatesDue() }.isEmpty)
    }
}

@Test func importKilledMidwayChangesNothing() async throws {
    let folder = try TestFolder()
    let (file, count) = try largeFile(in: folder)
    let filePath = folder.url.appending(path: "large.json").path
    try file.write(to: URL(filePath: filePath))
    let path = folder.file().path
    let before = try {
        let store = try folder.store()
        try store.write(now: at("01T07:00")) { try $0.saveFeel(.fine, on: day("2026-03-01")) }
        return try store.export()
    }()

    for stop in [1, count / 2, count] {
        await #expect(processExitsWith: .signal(SIGKILL)) {
            [path = path as String, filePath = filePath as String, stop = stop as Int] in
            let store = try Store(url: URL(filePath: path), as: .phone)
            // Little memory, so that half of the import is already in the file when it dies.
            try store.database.writeWithoutTransaction {
                try $0.execute(sql: "PRAGMA cache_size = 5; PRAGMA cache_spill = 5")
            }
            let file = try Data(contentsOf: URL(filePath: filePath))
            _ = try store.importFile(file) { if $0 == stop { kill(getpid(), SIGKILL) } }
        }
        if stop > 1 {
            // Proof that it died with unfinished work on disk.
            let size = try FileManager.default.attributesOfItem(atPath: path)[.size] as! Int
            #expect(size > 400_000, "\(size) bytes")
            #expect(FileManager.default.fileExists(atPath: path + "-journal"))
        }
        #expect(try folder.store().export() == before)
    }

    // And it can still be brought in.
    #expect(try folder.store().importFile(file).added == count)
}

@Test func importNeverReplacesNewerWithOlder() throws {
    let folder = try TestFolder()
    let store = try folder.store("phone")
    let date = day("2026-03-04")
    let workout = RecordID.new()
    var run = Workout(
        type: "run", startedAt: moment("04T07:00"), endedAt: moment("04T07:30"), day: date, tz: "UTC",
        sourceBundle: "com.example.runs", km: 5)
    let free = Availability(date: date, minutes: 30, twoSessionsOK: false)
    try store.write(now: at("04T08:00")) {
        try $0.save(run, id: workout)
        try $0.save(free)
        try $0.saveConfig(["runs_per_week": .number(3)])
    }
    let old = try store.export()

    run.km = 5.2
    try store.write(now: at("04T09:00")) {
        try $0.save(run, id: workout)
        try $0.delete(Availability.self, free.fixedID!)
        try $0.saveConfig(["runs_per_week": .number(4)])
    }
    let new = try store.export()

    let result = try store.importFile(old)
    #expect(result.added == 0 && result.updated == 0)
    #expect(try store.export() == new)
    #expect(try store.read { try $0.config()?.body.version } == 2)

    // The other way round, the newer file wins, and the deletion comes along.
    let other = try folder.store("other")
    try other.importFile(old)
    #expect(try other.importFile(new).updated == 2)
    #expect(try other.export() == new)
}

@Test func aClockSetBackStillMakesLaterEdits() throws {
    let store = try TestFolder().store()
    let date = day("2026-03-04")
    try store.write(now: at("04T09:00")) {
        try $0.save(Availability(date: date, minutes: 30, twoSessionsOK: false))
    }
    let old = try store.export()
    try store.write(now: at("01T09:00")) {
        try $0.save(Availability(date: date, minutes: 45, twoSessionsOK: false))
    }
    try store.importFile(old)
    #expect(try store.read { try $0.all(Availability.self).first?.body.minutes } == 45)
}

@Test func refusesAFileItCannotTrustAndChangesNothing() throws {
    let folder = try TestFolder()
    let source = try folder.store("source")
    try Samples.fill(source)
    let good = String(decoding: try source.export(), as: UTF8.self)
    let store = try folder.store()

    func refused(_ text: String, _ check: (StoreError) -> Bool, line: Int = #line) throws {
        let error = #expect(throws: StoreError.self, "line \(line)") {
            try store.importFile(Data(text.utf8))
        }
        #expect(error.map(check) == true, "line \(line): \(String(describing: error))")
        #expect(try store.read { try $0.records() }.isEmpty)
    }
    func damaged(_ error: StoreError) -> Bool { if case .damaged = error { true } else { false } }

    // A copy that was cut off is one of ours, so don't tell the user they picked the wrong file.
    try refused(String(good.dropLast(200)), damaged)
    try refused(String(good.prefix(60)), damaged)
    try refused("", { $0 == .notAnExport })
    try refused("hello", { $0 == .notAnExport })
    try refused("{}", { $0 == .notAnExport })
    try refused(
        good.replacing(#""version":1,"records""#, with: #""version":2,"records""#), { $0 == .fromNewerApp })
    try refused(
        good.replacing(#""schema":1}"#, with: #""schema":2}"#, maxReplacements: 1), { $0 == .fromNewerApp })
    try refused(good.replacing(#""kind":"visit""#, with: #""kind":"goal""#), { $0 == .fromNewerApp })
    try refused(good.replacing(#""minutes":0"#, with: #""minutes":-1"#), damaged)
    try refused(good.replacing(#""question":"#, with: #""colour":1,"question":"#), damaged)
    // One day's record under another day's ID.
    try refused(
        good.replacing(#""date":"2026-03-04","minutes""#, with: #""date":"2026-03-05","minutes""#), damaged)
    // The message says where, not what.
    let error = #expect(throws: StoreError.self) {
        try store.importFile(Data(good.replacing(#""area":"knee""#, with: #""area":"Knee?""#).utf8))
    }
    let message = String(describing: error)
    #expect(message.contains("pain_issue: area") && !message.contains("Knee?"))
}

@Test func theLatestSettingsStayAfterAnOldFile() throws {
    let folder = try TestFolder()
    let old = try folder.store("old")
    for hour in 1...3 {
        try old.write(now: at("01T0\(hour):00")) { try $0.saveConfig(["step": .number(Double(hour))]) }
    }
    let new = try folder.store("new")
    try new.write(now: at("20T08:00")) { try $0.saveConfig(["step": .number(0.5)]) }
    try new.importFile(old.export())
    #expect(try new.read { try $0.config()?.body.values["step"] } == .number(0.5))
    #expect(try new.make("21T08:00") { try $0.saveConfig(["step": .number(0.6)]) } == 4)
    #expect(try new.read { try $0.config()?.body.values["step"] } == .number(0.6))
}
