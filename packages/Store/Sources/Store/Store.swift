import Foundation
import GRDB

/// The app's SQLite database.
///
/// Everything goes through `read` and `write`. One `write` is all or nothing, also if the app is
/// killed in the middle of it.
public struct Store: Sendable {
    let database: DatabaseQueue
    /// Names this database as the place an edit was made. Made up when the database is created.
    public let deviceID: RecordID

    /// Opens the database at `url` and creates it if needed. If it is from an older version of the
    /// app, keeps a copy of it first and then upgrades it. Without a good copy it doesn't upgrade.
    public init(url: URL) throws {
        try self.init(url: url, migrator: Migrations.all)
    }

    init(url: URL, migrator: DatabaseMigrator) throws {
        var configuration = Configuration()
        // A widget and the app can have it open at the same time.
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            // The default depends on the SQLite build. Saved data has to survive a power cut.
            if !db.configuration.readonly { try db.execute(sql: "PRAGMA synchronous = FULL") }
        }
        database = try DatabaseQueue(path: url.path, configuration: configuration)

        let (applied, isNewer, isCurrent) = try database.read { db in
            (
                try migrator.appliedMigrations(db), try migrator.hasBeenSuperseded(db),
                try migrator.hasCompletedMigrations(db)
            )
        }
        if isNewer { throw StoreError.fromNewerApp }
        if let version = applied.last, !isCurrent {
            try Self.keepCopy(of: database, version: version, beside: url)
        }
        try migrator.migrate(database)

        deviceID = try database.write { db in
            if let text = try String.fetchOne(db, sql: "SELECT id FROM device"), let id = RecordID(text) {
                return id
            }
            let id = RecordID.new()
            try db.execute(sql: "INSERT INTO device (id) VALUES (?)", arguments: [id.text])
            return id
        }
        try Self.excludeFromDeviceBackup(url)
    }

    /// Reads from one moment in time, even if something is written meanwhile.
    public func read<Value>(_ body: (Reader) throws -> Value) throws -> Value {
        try database.read { try body(Reader(db: $0)) }
    }

    /// Makes changes. If `body` throws, none of them is kept.
    ///
    /// Returns what changed as records, ready to send to the other device or the server.
    @discardableResult
    public func write(now: Date, _ body: (Writer) throws -> Void) throws -> [Record] {
        try database.write { db in
            let writer = Writer(db: db, now: Moment(now), deviceID: deviceID)
            try body(writer)
            return writer.changes
        }
    }

    // MARK: Copies made before an upgrade

    /// The copies made before upgrades, oldest version first. They are kept until the app deletes
    /// them, so deleting the user's data has to include them.
    public static func copies(beside url: URL) throws -> [URL] {
        let prefix = url.deletingPathExtension().lastPathComponent + "-before-upgrade-from-"
        return try FileManager.default
            .contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "sqlite" }
            .sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
    }

    private static func keepCopy(of database: DatabaseQueue, version: String, beside url: URL) throws {
        let name = url.deletingPathExtension().lastPathComponent
        let copy = url.deletingLastPathComponent()
            .appending(path: "\(name)-before-upgrade-from-\(version).sqlite")
        let unfinished = copy.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: unfinished)
        defer { try? FileManager.default.removeItem(at: unfinished) }

        try database.vacuum(into: unfinished.path)
        var readOnly = Configuration()
        readOnly.readonly = true
        let written = try DatabaseQueue(path: unfinished.path, configuration: readOnly)
        guard
            try written.read({ try String.fetchAll($0, sql: "PRAGMA quick_check") }) == ["ok"],
            try written.read(Self.rowCounts) == database.read(Self.rowCounts)
        else { throw StoreError.copyFailed }
        try written.close()

        let file = try FileHandle(forWritingTo: unfinished)
        try file.synchronize()
        try file.close()
        try excludeFromDeviceBackup(unfinished)
        // Takes the place of a copy from an earlier try in one step.
        guard rename(unfinished.path, copy.path) == 0 else { throw StoreError.copyFailed }
    }

    private static func rowCounts(_ db: Database) throws -> [String: Int] {
        let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'")
        return try Dictionary(
            uniqueKeysWithValues: tables.map { table in
                (table, try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table.quotedDatabaseIdentifier)")!)
            })
    }

    /// Apple doesn't allow health data in iCloud, and device backups can go there.
    private static func excludeFromDeviceBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
