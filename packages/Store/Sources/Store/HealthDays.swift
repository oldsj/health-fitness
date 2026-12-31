import GRDB

/// What Apple Health has of one kind on one day, such as the steps or the resting heart rate. Never a sample.
///
/// A record like any other for the user's own server, with one for each kind and day. No pick, no copy, no message to
/// the watch and no answer has it. Body weight is no record, see `isWeight`.
public struct HealthDay: RecordBody {
    /// The app's name of the kind. `Store` doesn't know the kinds.
    public let kind: String
    public let day: Day
    /// The sum, the average or whatever else a day of this kind is summed up as.
    public let value: Double
    /// Of the readings that an average or a last value was made from.
    public let min: Double?
    public let max: Double?
    public let unit: String

    public init(
        kind: String, day: Day, value: Double, min: Double? = nil, max: Double? = nil, unit: String
    ) {
        self.kind = kind
        self.day = day
        self.value = value
        self.min = min
        self.max = max
        self.unit = unit
    }

    public static let kind = Kind.healthDay
    public static let rule = MergeRule.latest
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("kind"), .text("day"), .real("value"), .real("min"), .real("max"), .text("unit"),
    ]
    public init(_ fields: Fields) throws {
        kind = try fields.need("kind")
        day = try fields.need("day")
        value = try fields.need("value")
        min = try fields.maybe("min")
        max = try fields.maybe("max")
        unit = try fields.need("unit")
    }
    public var json: JSON {
        .fields([
            "kind": kind.json, "day": day.json, "value": value.json, "min": min?.json, "max": max?.json,
            "unit": unit.json,
        ])
    }
    public var fixedID: RecordID? { .made(from: Self.kind.rawValue, kind, day.text) }
    public func check() throws {
        try require(Self.isName(kind), "kind")
        try require(!Self.isWeight(kind), "kind")
    }

    /// `[A-Za-z][A-Za-z0-9]{0,63}` as in the schema. Without a regex, because an update checks years of days at once.
    private static func isName(_ text: String) -> Bool {
        func isLetter(_ byte: UInt8) -> Bool { (0x41...0x5a).contains(byte & 0xdf) }
        func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
        return (1...64).contains(text.utf8.count) && isLetter(text.utf8.first!)
            && text.utf8.allSatisfy { isLetter($0) || isDigit($0) }
    }

    // MARK: Body weight

    /// The body weight, and what it can be worked out from together with another reading. They are in a table of their
    /// own on this phone and in no record, so nothing that is made of records can have them. The server refuses them
    /// too: `is_weight` in `server/crates/records/src/checks.rs`.
    public static func isWeight(_ kind: String) -> Bool { weight.contains(kind.lowercased()) }
    private static let weight: Set = ["bodymass", "bodymassindex", "leanbodymass", "bodyfatpercentage"]
    fileprivate static let weightTable = "weight_day"

    // MARK: Tables

    /// Of version 6, when none of them was a record.
    static let firstTable = """
        CREATE TABLE health_day (
            kind TEXT NOT NULL, day TEXT NOT NULL, value REAL NOT NULL, min REAL, max REAL, unit TEXT NOT NULL,
            PRIMARY KEY (kind, day)
        ) STRICT, WITHOUT ROWID
        """

    /// Version 9: every kind but the weight becomes a record. Their time is the start of their day, so it is before
    /// every edit, and the same whenever the app is updated.
    ///
    /// `read_here` is no part of the record: this phone's own Health had the value. Only then can its Health say that
    /// it was deleted. What a new phone got from the server stays, whatever its Health lacks.
    static func makeRecords(_ db: Database) throws {
        let isWeight = "lower(kind) IN ('bodymass', 'bodymassindex', 'leanbodymass', 'bodyfatpercentage')"
        try db.execute(
            sql: """
                ALTER TABLE health_day RENAME TO weight_day;
                CREATE TABLE health_day (
                    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
                    kind TEXT NOT NULL, day TEXT NOT NULL, value REAL NOT NULL, min REAL, max REAL,
                    unit TEXT NOT NULL, read_here INTEGER NOT NULL DEFAULT 0
                ) STRICT, WITHOUT ROWID;
                CREATE INDEX health_day_kind ON health_day (kind, day);
                """)
        // Without one the database is new, and has no days.
        guard let device = try String.fetchOne(db, sql: "SELECT id FROM device") else { return }
        let insert = try db.makeStatement(
            sql: "INSERT INTO health_day VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1)")
        let rows = try Row.fetchCursor(db, sql: "SELECT * FROM weight_day WHERE NOT \(isWeight)")
        while let row = try rows.next() {
            // One that no record can hold can't be a reading either. It must not keep the app from opening.
            guard let day = HealthDay(row)?.portable, (try? day.check()) != nil else { continue }
            try insert.execute(arguments: [
                day.fixedID!.text, "\(Swift.max(day.day.text, "1970-01-01"))T00:00:00.000Z", device, day.kind,
                day.day.text, day.value, day.min, day.max, day.unit,
            ])
        }
        try db.execute(sql: "DELETE FROM weight_day WHERE NOT \(isWeight)")
    }

    fileprivate init?(_ row: Row) {
        guard let day = Day(row["day"]) else { return nil }
        self.init(
            kind: row["kind"], day: day, value: row["value"], min: row["min"], max: row["max"],
            unit: row["unit"])
    }

    /// As a record can hold it. `nil` for a value that no reader could tell from its neighbors.
    fileprivate var portable: HealthDay? {
        func portable(_ value: Double?) -> Double? { value.flatMap { $0.json.isPortable ? $0 : nil } }
        return portable(value).map {
            HealthDay(kind: kind, day: day, value: $0, min: portable(min), max: portable(max), unit: unit)
        }
    }

    /// The same samples don't always add up to the same last digit. That is no change, or years of days would be sent
    /// again each time they are read.
    fileprivate func isSame(as other: HealthDay) -> Bool {
        func isSame(_ a: Double?, _ b: Double?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return abs(a - b) <= 1e-9 * Swift.max(abs(a), abs(b))
        }
        return unit == other.unit && isSame(value, other.value) && isSame(min, other.min)
            && isSame(max, other.max)
    }
}

/// How much there is of one kind.
public struct HealthDaysHere: Hashable, Sendable {
    public let kind: String
    public let days: Int
    public let from: Day
}

extension Reader {
    /// The days of a kind that have a value, oldest first. A day that isn't there is unknown, not zero.
    public func healthDays(_ kind: String, days: ClosedRange<Day>? = nil) throws -> [HealthDay] {
        let table = HealthDay.isWeight(kind) ? HealthDay.weightTable : HealthDay.kind.rawValue
        return try Row.fetchAll(
            db,
            sql: """
                SELECT * FROM \(table)
                WHERE kind = ? AND day BETWEEN COALESCE(?, day) AND COALESCE(?, day) ORDER BY day
                """, arguments: [kind, days?.lowerBound.text, days?.upperBound.text]
        ).map { row in
            guard let day = HealthDay(row) else { throw StoreError.damaged("health_day") }
            return day
        }
    }

    public func healthDaysHere() throws -> [HealthDaysHere] {
        try [HealthDay.kind.rawValue, HealthDay.weightTable].flatMap { table in
            try Row.fetchAll(
                db, sql: "SELECT kind, COUNT(*) AS days, MIN(day) AS first FROM \(table) GROUP BY kind")
        }.map { row in
            guard let day = Day(row["first"]) else { throw StoreError.damaged("health_day") }
            return HealthDaysHere(kind: row["kind"], days: row["days"], from: day)
        }.sorted { $0.kind < $1.kind }
    }
}

extension Writer {
    /// What Health has of these kinds on these days, in place of everything that Health had here before. So reading
    /// the same days again changes nothing, and what was deleted in Health is gone here too, and on the server.
    ///
    /// - Parameter from: `nil` for every day until `through`.
    public func replaceHealthDays(of kinds: [String], from: Day?, through: Day, with new: [HealthDay]) throws
    {
        // The watch has no use for them, and its Health forgets after a week.
        guard role == .phone else { throw StoreError.refused("health_day") }
        var found: [String: [Day: HealthDay]] = [:]
        for day in new {
            guard kinds.contains(day.kind), from.map({ $0 <= day.day }) ?? true, day.day <= through,
                day.value.isFinite
            else { throw StoreError.refused("health_day") }
            found[day.kind, default: [:]][day.day] = day.portable
        }
        for kind in kinds {
            let days = found[kind, default: [:]].values.sorted { $0.day < $1.day }
            let range: StatementArguments = [kind, from?.text, through.text]
            if HealthDay.isWeight(kind) {
                try replaceWeight(range, with: days)
            } else {
                try replaceRecords(range, with: days)
            }
        }
    }

    private static let inRange = "WHERE kind = ? AND day BETWEEN COALESCE(?, day) AND ?"

    private func replaceWeight(_ range: StatementArguments, with days: [HealthDay]) throws {
        try db.execute(sql: "DELETE FROM \(HealthDay.weightTable) \(Self.inRange)", arguments: range)
        let insert = try db.makeStatement(
            sql: "INSERT INTO \(HealthDay.weightTable) VALUES (?, ?, ?, ?, ?, ?)")
        for day in days {
            try insert.execute(arguments: [day.kind, day.day.text, day.value, day.min, day.max, day.unit])
        }
    }

    /// Only what differs is an edit, so a day goes to the server again only if it changed.
    private func replaceRecords(_ range: StatementArguments, with days: [HealthDay]) throws {
        var here: [String: (id: String, day: HealthDay, isReadHere: Bool)] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM health_day \(Self.inRange)", arguments: range) {
            guard let day = HealthDay(row) else { throw StoreError.damaged("health_day") }
            here[day.day.text] = (row["id"], day, row["read_here"])
        }
        for day in days {
            let old = here.removeValue(forKey: day.day.text)
            if let old, old.isReadHere, old.day.isSame(as: day) { continue }
            let id = day.fixedID!
            if old?.day.isSame(as: day) != true { try put(day, id: id) }
            try db.cachedStatement(sql: "UPDATE health_day SET read_here = 1 WHERE id = ?")
                .execute(arguments: [id.text])
        }
        for (id, _, isReadHere) in here.values.sorted(by: { $0.day.day < $1.day.day }) where isReadHere {
            guard let id = RecordID(id) else { throw StoreError.damaged("health_day") }
            try remove(.healthDay, id)
        }
    }
}
