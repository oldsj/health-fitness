import Foundation
import GRDB
import Testing

@testable import Store

/// For each version of the database, `vectors/store/` has a database of that version as SQL, and
/// the export that this app must read from it. Never change a pair after its version shipped.
private let versions = Migrations.all.migrations
private func fixture(_ name: String) -> URL { repo.appending(path: "vectors/store/\(name)") }

private func makeDatabase(version: String, at url: URL) throws {
    let database = try DatabaseQueue(path: url.path)
    try database.writeWithoutTransaction {
        try $0.execute(sql: String(contentsOf: fixture("database-\(version).sql"), encoding: .utf8))
    }
    try database.close()
}

private func tables(_ database: DatabaseQueue) throws -> [String] {
    try database.read {
        try String.fetchAll(
            $0, sql: "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY type DESC, name")
    }
}

/// Makes the pair for a new version: `NEW_FIXTURES=1 make store`. Never replaces one.
@Test(.enabled(if: ProcessInfo.processInfo.environment["NEW_FIXTURES"] != nil)) func makeFixtures() throws {
    let version = versions.last!
    guard !FileManager.default.fileExists(atPath: fixture("database-\(version).sql").path) else { return }
    let folder = try TestFolder()
    let export = try {
        let store = try folder.store()
        try Samples.fill(store)
        return try store.exportAll()
    }()
    let dump = Process()
    dump.executableURL = URL(filePath: "/usr/bin/sqlite3")
    dump.arguments = [folder.file().path, ".dump"]
    let output = Pipe()
    dump.standardOutput = output
    try dump.run()
    let sql = try output.fileHandleForReading.readToEnd()!
    dump.waitUntilExit()
    try FileManager.default.createDirectory(at: fixture(""), withIntermediateDirectories: true)
    try sql.write(to: fixture("database-\(version).sql"))
    try export.write(to: fixture("export-\(version).json"))
}

@Test(arguments: versions) func opensADatabaseFromEveryEarlierVersion(version: String) throws {
    let folder = try TestFolder()
    try makeDatabase(version: version, at: folder.file())
    let store = try folder.store()
    // The same records, each in the format of now. For this app's own version, that is the same file.
    let file = try Data(contentsOf: fixture("export-\(version).json"))
    let here = try store.exportAll()
    #expect(try here == ExportFile.write(ExportFile.read(file)))
    if version == versions.last { #expect(here == file) }
    // The weight is in none of them, and still here.
    let weight = try store.read { try $0.healthDays("bodyMass") }
    #expect(weight.map(\.value) == (Int(version)! >= 6 ? [70] : []))
    #expect(try store.read { try $0.painStates(issue: $0.knee!.id) }.map(\.state) == [.managed])
    #expect(try Store.copies(beside: folder.file()).count == (version == versions.last ? 0 : 1))
}

@Test(arguments: versions) func liftsWorkInADatabaseFromEveryEarlierVersion(version: String) throws {
    let folder = try TestFolder()
    try makeDatabase(version: version, at: folder.file())
    let store = try folder.store()
    if Int(version)! >= 3 {
        let lift = try #require(try store.read { try $0.lift(Samples.lift) })
        #expect(lift.exercises[0].sets.contains { $0.state == .done })
        #expect(try store.read { try $0.liftBook(gym: Samples.gym) }?.tracks.isEmpty == false)
        return
    }
    for (id, body) in Samples.lifts.prefix(5) { try store.insert(body, id: id) }
    let lift = try store.make("05T07:00") { writer in
        let book = try writer.reader.liftBook(gym: Samples.gym)!
        let plan = try #require(book.plan(Samples.workout.text, on: day("2026-03-05").date))
        let lift = try writer.startLift(plan, from: book, gym: Samples.gym, day: day("2026-03-05"), tz: "UTC")
        return try writer.logSet(lift.current!.id, in: lift.id, reps: 5, weight: .kg(60))
    }
    #expect(try folder.store().read { try $0.liveLift() } == lift)
}

@Test(arguments: versions) func aShippedMigrationIsNeverEdited(version: String) throws {
    let folder = try TestFolder()
    try makeDatabase(version: version, at: folder.file("old"))
    let fresh = try DatabaseQueue()
    try Migrations.all.migrate(fresh, upTo: version)
    #expect(try tables(fresh) == tables(DatabaseQueue(path: folder.file("old").path)))
}

@Test(arguments: versions) func importsAnExportFromEveryEarlierVersion(version: String) throws {
    let file = try Data(contentsOf: fixture("export-\(version).json"))
    let store = try TestFolder().store()
    #expect(try store.importFile(file).added == ExportFile.read(file).count)
    if version == versions.last { #expect(try store.exportAll() == file) }
}

/// This app's database, with one more version after it.
private func nextVersion(_ change: @escaping @Sendable (Database) throws -> Void) -> DatabaseMigrator {
    var migrator = Migrations.all
    migrator.registerMigration("next", migrate: change)
    return migrator
}

@Test func keepsACopyBeforeAnUpgrade() throws {
    let folder = try TestFolder()
    let url = folder.file()
    let before = try {
        let store = try folder.store()
        try Samples.fill(store)
        return try store.export()
    }()

    // Opening it again without a new version makes no copy.
    _ = try folder.store()
    #expect(try Store.copies(beside: url).isEmpty)

    let upgraded = try Store(
        url: url, as: .phone, migrator: nextVersion { try $0.execute(sql: "DELETE FROM pick") })
    #expect(try upgraded.read { try $0.all(Pick.self) }.isEmpty)
    let copies = try Store.copies(beside: url)
    #expect(copies.map(\.lastPathComponent) == ["store-before-upgrade-from-\(versions.last!).sqlite"])
    #expect(try copies[0].resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

    // The copy is a whole database of the old version.
    #expect(try Store(url: copies[0], as: .phone).export() == before)
}

@Test func anUpgradeThatFailsLosesNothing() async throws {
    let folder = try TestFolder()
    let url = folder.file()
    let before = try {
        let store = try folder.store()
        try Samples.fill(store)
        return try store.export()
    }()
    struct Broken: Error {}
    #expect(throws: Broken.self) {
        try Store(
            url: url, as: .phone,
            migrator: nextVersion {
                try $0.execute(sql: "DROP TABLE pain_check")
                throw Broken()
            })
    }
    #expect(try folder.store().export() == before)

    let path = url.path
    await #expect(processExitsWith: .signal(SIGKILL)) { [path = path as String] in
        _ = try Store(
            url: URL(filePath: path), as: .phone,
            migrator: nextVersion {
                try $0.execute(
                    sql:
                        "PRAGMA cache_size = 5; PRAGMA cache_spill = 5; DROP TABLE pain_check; DELETE FROM workout"
                )
                die()
            })
    }
    #expect(try folder.store().export() == before)
    #expect(try Store(url: Store.copies(beside: url)[0], as: .phone).export() == before)
}

@Test func doesNotUpgradeWithoutACopy() throws {
    let folder = try TestFolder()
    _ = try folder.store()
    // Something is in the way of the copy.
    let copy = folder.url.appending(path: "store-before-upgrade-from-\(versions.last!).sqlite/x")
    try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
    #expect(throws: StoreError.copyFailed) {
        try Store(
            url: folder.file(), as: .phone, migrator: nextVersion { try $0.execute(sql: "DROP TABLE pick") })
    }
    _ = try folder.store().export()
}

/// Too little room is said before anything is written, and the next try goes on as if nothing had been.
@Test func anUpgradeWithoutRoomChangesNothing() throws {
    let folder = try TestFolder()
    let store = try folder.store()
    try Samples.fill(store)
    let (all, before) = (try store.export(), try Data(contentsOf: folder.file()))
    let next = nextVersion { try $0.execute(sql: "DELETE FROM pick") }
    #expect(throws: StoreError.noSpace) {
        try Store(url: folder.file(), as: .phone, migrator: next) { _, _ in false }
    }
    #expect(try Data(contentsOf: folder.file()) == before && Store.copies(beside: folder.file()).isEmpty)
    #expect(try folder.store().export() == all)
    #expect(try Store(url: folder.file(), as: .phone, migrator: next) { _, _ in true }.export() != all)
}

@Test func leavesADatabaseFromANewerAppAlone() throws {
    let folder = try TestFolder()
    _ = try Store(url: folder.file(), as: .phone, migrator: nextVersion { _ in })
    let before = try Data(contentsOf: folder.file())
    #expect(throws: StoreError.fromNewerApp) { try folder.store() }
    #expect(try Data(contentsOf: folder.file()) == before)
}

@Test func onlyTheAppCreatesOrUpgradesTheDatabase() throws {
    let folder = try TestFolder()
    let url = folder.file()
    #expect(throws: StoreError.needsApp) { try folder.store(as: .helper) }
    #expect(!FileManager.default.fileExists(atPath: url.path))

    let app = try folder.store()
    let widget = try folder.store(as: .helper)
    #expect(widget.deviceID == app.deviceID)
    try app.write(now: at("04T07:00")) { try $0.saveFeel(.fine, on: day("2026-03-04")) }
    #expect(try widget.export() == app.export())

    let next = nextVersion { try $0.execute(sql: "DELETE FROM day_feel") }
    let before = try Data(contentsOf: url)
    #expect(throws: StoreError.needsApp) { try Store(url: url, as: .helper, migrator: next) }
    #expect(try Data(contentsOf: url) == before)
    #expect(try Store.copies(beside: url).isEmpty)
}

@Test(arguments: 0..<5) func twoOpenersAtOnceKeepTheGoodCopy(round: Int) async throws {
    let folder = try TestFolder()
    let url = folder.file()
    let before = try {
        let store = try folder.store()
        try Samples.fill(store)
        return try store.export()
    }()
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<4 {
            group.addTask {
                _ = try Store(
                    url: url, as: .phone, migrator: nextVersion { try $0.execute(sql: "DELETE FROM pick") })
            }
        }
        try await group.waitForAll()
    }
    let copies = try Store.copies(beside: url)
    #expect(copies.count == 1)
    #expect(try Store(url: copies[0], as: .phone).export() == before)
}

@Test func anOldFormatDoesNotTakeANewField() throws {
    let night = Record(
        kind: .dailyMetric, id: .new(), editedAt: moment("02T07:00"), deviceID: Samples.device,
        body: DailyMetric(day: day("2026-03-02"), tz: "UTC", napMin: 25, methodVersion: 1).json)
    guard case .object(var file) = night.json else { return }
    file["id"] = DailyMetric(day: day("2026-03-02"), tz: "UTC", methodVersion: 1).fixedID!.json
    #expect(try Record(json: .object(file)).body == night.body)
    file["schema"] = .number(1)
    #expect(throws: StoreError.self) { try Record(json: .object(file)) }
}

/// What a phone that is a day old or was upgraded suggests doesn't wait for the server's sore spots. If the clock was
/// changed, a phone waits when in doubt. How old it is goes nowhere else.
@Test func onlyAPhoneYoungerThanADayWaitsForTheServer() throws {
    let made = at("10T07:00")
    func waits(_ store: Store, _ now: Date, server: Date? = nil) throws -> Bool {
        try store.write(now: now) {
            try $0.turnOnServer(at: "example.com", sending: [.workout], build: "1")
            try $0.startServerOver(
                store: .new(), user: .new(), isEmpty: false, today: day("2026-03-10"), serverTime: server,
                sending: [.workout])
        }
        return try store.read { try $0.waitsForServer() }
    }
    let folder = try TestFolder()
    let cases: [(now: Date, server: Date?, waits: Bool)] = [
        (at("10T07:01"), nil, true), (at("11T06:59"), nil, true), (at("11T07:00"), nil, false),
        (at("11T07:00"), at("11T07:00"), false),
        // The phone's clock set back, set ahead, and a server's that is ahead.
        (at("02T07:00"), nil, true), (at("20T07:00"), at("10T08:00"), true),
        (at("10T08:00"), at("20T07:00"), true),
    ]
    for (number, one) in cases.enumerated() {
        let store = try Store(url: folder.file("\(number)"), as: .phone, now: made)
        #expect(try waits(store, one.now, server: one.server) == one.waits, "Case \(number)")
        #expect(try !String(decoding: store.export(), as: UTF8.self).contains(Moment(made).text))
    }
    // The versions before 9 didn't keep when a database was made, so it isn't new.
    for version in versions.prefix(while: { $0 != "9" }) {
        let url = folder.file("from-\(version)")
        try makeDatabase(version: version, at: url)
        #expect(try !waits(Store(url: url, as: .phone, now: made), made), "From \(version)")
    }
}

/// The version before had all of them in one table that was no record. Nothing is lost, nothing is sent by itself, and
/// the first read after it changes nothing.
@Test func theReadingsOfTheVersionBeforeBecomeRecords() throws {
    let folder = try TestFolder()
    let device = RecordID.new()
    let database = try DatabaseQueue(path: folder.file().path)
    try Migrations.all.migrate(database, upTo: "8")
    let old: [(kind: String, day: String, value: Double)] = [
        ("StepCount", "2026-03-01", 6_200), ("StepCount", "2026-03-02", 7_100.5),
        ("HeartRate", "2026-03-02", 71), ("StepCount", "1969-12-31", 12), ("BodyMass", "2026-03-02", 70),
        ("BodyFatPercentage", "2026-03-02", 20), ("BasalEnergyBurned", "2026-03-02", 1_600),
        ("StepCount", "2026-03-03", 1e300),
    ]
    try database.write { db in
        try db.execute(sql: "INSERT INTO device VALUES (?, 1)", arguments: [device.text])
        try db.execute(
            sql: """
                INSERT INTO server (one, is_on, host, turn, cursor, has_read_all, began_at, lifts_sent, app_build)
                VALUES (1, 1, 'example.com', ?, 0, 0, '2026-03-01T00:00:00.000Z', 0, '1')
                """, arguments: [RecordID.new().text])
        for (kind, day, value) in old {
            try db.execute(
                sql: "INSERT INTO health_day VALUES (?, ?, ?, NULL, NULL, 'count')",
                arguments: [kind, day, value])
        }
    }
    try database.close()

    let store = try folder.store()
    let records = try store.read { try $0.records() }
    #expect(records.map(\.kind) == Array(repeating: .healthDay, count: 4))
    #expect(records.allSatisfy { (try? Record(json: $0.json)) == $0 && $0.deviceID == device })
    #expect(try store.read { try $0.healthDays("StepCount") }.map(\.value) == [12, 6_200, 7_100.5])
    #expect(try store.read { try $0.healthDays("BodyMass") }.map(\.value) == [70])
    #expect(try store.read { try $0.healthDays("BodyFatPercentage") }.map(\.value) == [20])
    #expect(try store.read { try $0.healthDays("BasalEnergyBurned") }.map(\.value) == [1_600])
    let link = try #require(try store.read { try $0.server() })
    #expect(link.isOn && link.list == 1 && link.asksForMore && link.waiting == 0)

    let days = try store.read { try $0.healthDays("StepCount") }
    #expect(try store.readHealth("04T07:00", days, kind: "StepCount").isEmpty)
    // They were read here, so Health can still say that one was deleted.
    #expect(try store.readHealth("04T07:01", days.dropLast(), kind: "StepCount").map(\.body) == [nil])
}
