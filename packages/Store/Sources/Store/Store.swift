import Foundation
import GRDB

/// The app's SQLite database.
///
/// Everything goes through `read` and `write`. One `write` is all or nothing, also if the app is
/// killed in the middle of it.
public struct Store: Sendable {
    /// Who opens the database.
    public enum Role: Sendable {
        /// The phone app. Only it opens and changes sore spots.
        case phone
        /// The watch app.
        case watch
        /// A widget or another extension. It can't create or upgrade the database.
        case helper
    }

    let database: DatabaseQueue
    public let role: Role
    /// Names this database as the place an edit was made. Made up when the database is created.
    public let deviceID: RecordID

    /// Opens the database at `url`. An app creates it if needed. If it is from an older version, the
    /// app keeps a copy of it first and then upgrades it. Without a good copy it doesn't upgrade.
    ///
    /// - Parameter now: Noted when the database is created, see `Writer.startServerOver`. It is about this installation,
    ///   so it is in no export and in no record.
    public init(url: URL, as role: Role, now: Date = Date()) throws {
        do {
            try self.init(url: url, as: role, now: now, migrator: Migrations.all)
        } catch let error as DatabaseError where error.resultCode == .SQLITE_FULL {
            throw StoreError.noSpace
        }
    }

    /// - Parameter hasRoom: Whether so many bytes fit in a folder.
    init(
        url: URL, as role: Role, now: Date = Date(), migrator: DatabaseMigrator,
        hasRoom: (Int64, URL) -> Bool = { Store.hasRoom(for: $0, in: $1) }
    ) throws {
        self.role = role
        guard role != .helper || FileManager.default.fileExists(atPath: url.path) else {
            throw StoreError.needsApp
        }
        var configuration = Configuration()
        // A widget and the app can have it open at the same time.
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            // Saved data has to survive a power cut. On Apple's systems that needs `fullfsync` too.
            if !db.configuration.readonly {
                try db.execute(sql: "PRAGMA synchronous = FULL; PRAGMA fullfsync = ON")
            }
        }
        database = try DatabaseQueue(path: url.path, configuration: configuration)

        if role == .helper {
            let (isNewer, isCurrent) = try database.read {
                (try migrator.hasBeenSuperseded($0), try migrator.hasCompletedMigrations($0))
            }
            if isNewer { throw StoreError.fromNewerApp }
            guard isCurrent, let id = try database.read(Self.deviceID) else { throw StoreError.needsApp }
            deviceID = id
            return
        }
        deviceID = try Self.oneAtATime(in: url.deletingLastPathComponent()) { [database] in
            let (applied, isNewer, isCurrent) = try database.read { db in
                (
                    try migrator.appliedMigrations(db), try migrator.hasBeenSuperseded(db),
                    try migrator.hasCompletedMigrations(db)
                )
            }
            if isNewer { throw StoreError.fromNewerApp }
            if let version = applied.last, !isCurrent {
                // Before anything is written, so that the user hears of it while all is as it was.
                guard hasRoom(Self.bytesToUpgrade(url), url.deletingLastPathComponent()) else {
                    throw StoreError.noSpace
                }
                try Self.keepCopy(of: database, version: version, migrator: migrator, beside: url)
            }
            try migrator.migrate(database)
            return try database.write { db in
                if let id = try Self.deviceID(db) { return id }
                let id = RecordID.new()
                try db.execute(
                    sql: "INSERT INTO device (id, input_counter, created_at) VALUES (?, 1, ?)",
                    arguments: [id.text, Moment(now).text])
                return id
            }
        }
        try Self.excludeFromDeviceBackup(url)
    }

    static func deviceID(_ db: Database) throws -> RecordID? {
        try String.fetchOne(db, sql: "SELECT id FROM device").flatMap(RecordID.init)
    }

    /// Two openers must not upgrade at the same time, or one could copy what the other upgraded.
    private static func oneAtATime<Value>(in folder: URL, _ body: () throws -> Value) throws -> Value {
        let lock = open(folder.path, O_RDONLY)
        guard lock >= 0, flock(lock, LOCK_EX) == 0 else { throw StoreError.copyFailed }
        defer { close(lock) }
        return try body()
    }

    /// Reads from one moment in time, even if something is written meanwhile.
    public func read<Value>(_ body: (Reader) throws -> Value) throws -> Value {
        try database.read { try body(Reader(db: $0)) }
    }

    /// Makes changes. If `body` throws, none of them is kept.
    ///
    /// Returns what changed as records. What still has to be sent is in `Reader.unsent`.
    @discardableResult
    public func write(now: Date, _ body: (Writer) throws -> Void) throws -> [Record] {
        try database.write { db in
            let writer = Writer(db: db, now: Moment(now), deviceID: deviceID, role: role)
            try body(writer)
            return writer.changes
        }
    }

    // MARK: Copies made before an upgrade

    /// The copy, a table that is made anew, and what SQLite keeps meanwhile to go back to.
    private static func bytesToUpgrade(_ url: URL) -> Int64 {
        let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64
        return 5 * (size ?? 0) + 20_000_000
    }

    /// Asks for the room, in a file that is gone at once. Reading how much is free would need a reason in the apps'
    /// privacy manifest, and they have none. Any other trouble is for SQLite to tell.
    private static func hasRoom(for bytes: Int64, in folder: URL) -> Bool {
        let path = folder.appending(path: ".room-\(UUID().uuidString)").path
        let file = open(path, O_CREAT | O_EXCL | O_RDWR, 0o600)
        guard file >= 0 else { return errno != ENOSPC }
        defer { close(file) }
        unlink(path)
        var room = fstore_t(
            fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: bytes,
            fst_bytesalloc: 0)
        return fcntl(file, F_PREALLOCATE, &room) != -1 || errno != ENOSPC
    }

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

    private static func keepCopy(
        of database: DatabaseQueue, version: String, migrator: DatabaseMigrator, beside url: URL
    ) throws {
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
            try written.read(migrator.appliedMigrations).last == version,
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
