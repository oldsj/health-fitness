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
        // A second lock, for a kind that the list below doesn't have yet.
        try require(unit.lowercased() != "kg", "unit")
    }

    /// `[A-Za-z][A-Za-z0-9]{0,63}` as in the schema. Without a regex, because an update checks years of days at once.
    private static func isName(_ text: String) -> Bool {
        func isLetter(_ byte: UInt8) -> Bool { (0x41...0x5a).contains(byte & 0xdf) }
        func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
        return (1...64).contains(text.utf8.count) && isLetter(text.utf8.first!)
            && text.utf8.allSatisfy { isLetter($0) || isDigit($0) }
    }

    // MARK: Body weight

    /// The body weight, and what gives it to within about a tenth, alone or with something else that goes to the
    /// server: with the height, or with how far and how fast somebody ran. They are in a table of their own on this
    /// phone and in no record, so nothing that is made of records can have them. The server refuses them too:
    /// `is_weight` in `server/crates/records/src/checks.rs`. Why each is here: `docs/health.md`.
    public static func isWeight(_ kind: String) -> Bool { weight.contains(kind.lowercased()) }
    private static let weight: Set = [
        "bodymass", "bodymassindex", "leanbodymass", "bodyfatpercentage", "waistcircumference",
        "hipcircumference", "basalenergyburned", "activeenergyburned", "physicaleffort", "runningpower",
    ]
    static let weightTable = "weight_day"

    // MARK: What Health has to do with it

    /// What this phone's own Health says about a value that is here. No part of the record.
    enum InHealth: Int {
        /// It came from the server, and Health here has another one that doesn't count. See `Writer.isOlderHere`.
        case another = -1
        /// It came from the server and was never in this Health. So nothing follows from it not being there.
        case never = 0
        case there = 1
        /// It was there and isn't any more. `Writer.settleHealthDays` decides what that means.
        case gone = 2
        /// The user is asked whether it goes here and on the server too.
        case asked = 3
        /// The user said that it stays. Health has no more say in it, unless it has the same value again.
        case kept = 4
    }

    // MARK: Tables

    /// Of version 6, when none of them was a record.
    static let firstTable = """
        CREATE TABLE health_day (
            kind TEXT NOT NULL, day TEXT NOT NULL, value REAL NOT NULL, min REAL, max REAL, unit TEXT NOT NULL,
            PRIMARY KEY (kind, day)
        ) STRICT, WITHOUT ROWID
        """

    /// Version 9: every kind but the weight becomes a record. Their time is the start of their day, so it is before
    /// every edit, and the same whenever the app is updated. All that is here was in this phone's Health.
    ///
    /// `health_said` has what this phone's Health said last of a day that was changed or deleted elsewhere, such as on a
    /// second phone. As long as it says the same, that is no edit, or two phones would go on correcting each other.
    /// Without a value, Health here lacks it, and whatever it has next is new.
    static func makeRecords(_ db: Database) throws {
        let isWeight = """
            lower(kind) IN ('bodymass', 'bodymassindex', 'leanbodymass', 'bodyfatpercentage', 'waistcircumference',
            'hipcircumference', 'basalenergyburned', 'activeenergyburned', 'physicaleffort', 'runningpower')
            """
        try db.execute(
            sql: """
                ALTER TABLE health_day RENAME TO weight_day;
                ALTER TABLE weight_day ADD COLUMN in_health INTEGER NOT NULL DEFAULT 1;
                CREATE TABLE health_day (
                    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
                    kind TEXT NOT NULL, day TEXT NOT NULL, value REAL NOT NULL, min REAL, max REAL,
                    unit TEXT NOT NULL, in_health INTEGER NOT NULL DEFAULT 0
                ) STRICT, WITHOUT ROWID;
                CREATE INDEX health_day_kind ON health_day (kind, day);
                CREATE INDEX health_day_open ON health_day (in_health) WHERE in_health > 1;
                CREATE INDEX weight_day_open ON weight_day (in_health) WHERE in_health > 1;
                CREATE TABLE health_said (
                    id TEXT PRIMARY KEY, kind TEXT, day TEXT, value REAL, min REAL, max REAL, unit TEXT
                ) STRICT, WITHOUT ROWID;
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
        guard let day = Day(row["day"]), let value = row["value"] as Double? else { return nil }
        self.init(
            kind: row["kind"], day: day, value: value, min: row["min"], max: row["max"], unit: row["unit"])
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

/// What Health had before, or the server has, and Health on this phone doesn't. The user is asked what becomes of it.
public struct MissingHealthDays: Hashable, Sendable {
    /// The kinds, each with how many days, those with the most first.
    public let kinds: [HealthDaysHere]
    public let from: Day
    public let through: Day
    public var days: Int { kinds.reduce(0) { $0 + $1.days } }
}

extension Reader {
    /// The readings that Health doesn't have and the user chose to keep. They are in no other place that would bring
    /// them back but the server, so a saved copy has them. Not the weight, which no record can hold.
    func keptHealthDays() throws -> [Record] {
        try fetch(.healthDay, where: "in_health = ?", [HealthDay.InHealth.kept.rawValue])
    }

    fileprivate static let dayTables = [HealthDay.kind.rawValue, HealthDay.weightTable]

    /// `nil` if there is nothing to ask.
    public func missingHealthDays() throws -> MissingHealthDays? {
        try missingHealthDays(.asked)
    }

    fileprivate func missingHealthDays(_ state: HealthDay.InHealth) throws -> MissingHealthDays? {
        let rows = try Self.dayTables.flatMap { table in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT kind, COUNT(*) AS days, MIN(day) AS first, MAX(day) AS last FROM \(table)
                    WHERE in_health > 1 AND in_health = ? GROUP BY kind
                    """, arguments: [state.rawValue])
        }
        let kinds = try rows.map { row in
            guard let day = Day(row["first"]) else { throw StoreError.damaged("health_day") }
            return HealthDaysHere(kind: row["kind"], days: row["days"], from: day)
        }
        guard let from = kinds.map(\.from).min(),
            let through = rows.compactMap({ Day($0["last"]) }).max()
        else { return nil }
        return MissingHealthDays(
            kinds: kinds.sorted { ($1.days, $0.kind) < ($0.days, $1.kind) }, from: from, through: through)
    }

    /// Whether so much is missing at once that nobody deleted it one by one: more than about a month of days, or all
    /// of several kinds. Health can be emptied by a new Apple account, a reset or an app that cleans up.
    ///
    /// - Parameter kinds: The names that belong together, such as the stages of the sleep. They count once.
    public func isMuchMissing(of kinds: [[String]]) throws -> Bool {
        guard let missing = try missingHealthDays(.gone) else { return false }
        let days = Dictionary(uniqueKeysWithValues: missing.kinds.map { ($0.kind, $0.days) })
        let together = Set(kinds.joined())
        let groups =
            kinds.filter { $0.contains { days[$0] != nil } }
            + days.keys.filter { !together.contains($0) }.map { [$0] }
        let count = groups.reduce(0) { $0 + $1.compactMap { days[$0] }.max()! }
        if count > HealthDay.mostGoneUnasked { return true }
        return try groups.count { names in try names.allSatisfy { try !hasHealthDay($0) } }
            >= HealthDay.kindsGoneToAsk
    }

    /// Whether Health still has one of this kind.
    private func hasHealthDay(_ kind: String) throws -> Bool {
        let table = HealthDay.isWeight(kind) ? HealthDay.weightTable : HealthDay.kind.rawValue
        return try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM \(table) WHERE kind = ? AND in_health = ?)",
            arguments: [kind, HealthDay.InHealth.there.rawValue])!
    }
}

extension HealthDay {
    fileprivate static let mostGoneUnasked = 30
    fileprivate static let kindsGoneToAsk = 3
}

extension Writer {
    /// What Health has of these kinds on these days. Reading the same days again changes nothing. What Health had here
    /// before and lacks now is only marked, for `settleHealthDays`.
    ///
    /// - Parameter from: `nil` for every day until `through`.
    public func replaceHealthDays(of kinds: [String], from: Day?, through: Day, with new: [HealthDay]) throws
    {
        // The watch has no use for them, and its Health forgets after a week.
        guard role == .phone else { throw StoreError.refused("health_day") }
        var found: [String: [String: HealthDay]] = [:]
        for day in new {
            guard kinds.contains(day.kind), from.map({ $0 <= day.day }) ?? true, day.day <= through,
                day.value.isFinite
            else { throw StoreError.refused("health_day") }
            found[day.kind, default: [:]][day.day.text] = day.portable
        }
        for kind in kinds {
            let days = found[kind, default: [:]]
            try replaceHealthDays(of: kind, [kind, from?.text, through.text], with: days)
            try forgetSaid([kind, from?.text, through.text], but: days)
        }
    }

    private static let inRange = "WHERE kind = ? AND day BETWEEN COALESCE(?, day) AND ?"

    /// Only what differs is an edit, so a day goes to the server again only if it changed.
    private func replaceHealthDays(
        of kind: String, _ range: StatementArguments, with days: [String: HealthDay]
    ) throws {
        let isWeight = HealthDay.isWeight(kind)
        let table = isWeight ? HealthDay.weightTable : HealthDay.kind.rawValue
        var here: [String: (day: HealthDay, state: HealthDay.InHealth)] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM \(table) \(Self.inRange)", arguments: range) {
            guard let day = HealthDay(row), let state = HealthDay.InHealth(rawValue: row["in_health"]) else {
                throw StoreError.damaged("health_day")
            }
            here[day.day.text] = (day, state)
        }
        func mark(_ day: String, _ state: HealthDay.InHealth) throws {
            try db.cachedStatement(sql: "UPDATE \(table) SET in_health = ? WHERE kind = ? AND day = ?")
                .execute(arguments: [state.rawValue, kind, day])
        }
        for (text, day) in days.sorted(by: { $0.key < $1.key }) {
            let old = here.removeValue(forKey: text)
            if let old, old.day.isSame(as: day) {
                if old.state != .there { try mark(text, .there) }
                // What it said before that is over, or it would hide the next correction or deletion.
                if !isWeight { try forgetSaid(day.fixedID!) }
            } else if isWeight {
                try db.cachedStatement(
                    sql: "INSERT OR REPLACE INTO \(table) VALUES (?, ?, ?, ?, ?, ?, 1)"
                ).execute(arguments: [kind, text, day.value, day.min, day.max, day.unit])
            } else if let old, [.never, .another].contains(old.state), try isOlderHere(day.day) {
                if old.state == .never { try mark(text, .another) }
            } else if try isNew(day, isHere: old != nil) {
                try put(day, id: day.fixedID!)
                try mark(text, .there)
            }
        }
        for (text, old) in here {
            if old.state == .there { try mark(text, .gone) }
            if old.state == .another { try mark(text, .never) }
        }
    }

    // MARK: Changed or deleted elsewhere

    /// Whether the day is from before this phone sent anything. The Health of a new phone fills up over some days, and
    /// may never have all of it. So on these days the server's value stays, until Health here has had the same once.
    private func isOlderHere(_ day: Day) throws -> Bool {
        try String.fetchOne(db.cachedStatement(sql: "SELECT began_on FROM server")).map { day.text < $0 }
            ?? false
    }

    /// Whether Health says something else than the last time. What it said then can have been changed or deleted on
    /// another phone, and that it still says so is no reason to take that back.
    private func isNew(_ day: HealthDay, isHere: Bool) throws -> Bool {
        let id = day.fixedID!
        if let said = try said(id) { return said.map { !$0.isSame(as: day) } ?? true }
        guard !isHere, let deleter = try deleter(of: id), deleter != deviceID.text else { return true }
        // It was deleted before this phone had it, and nobody wrote down which value that was. So this one is held back,
        // until Health has another one or the user has all of it read again.
        try remember(day)
        return false
    }

    /// What Health said last, see `HealthDay.makeRecords`. The inner `nil` is that it lacks it.
    private func said(_ id: RecordID) throws -> HealthDay?? {
        let statement = try db.cachedStatement(sql: "SELECT * FROM health_said WHERE id = ?")
        guard let row = try Row.fetchOne(statement, arguments: [id.text]) else { return nil }
        return .some(row["value"] as Double? == nil ? nil : HealthDay(row))
    }

    /// The device that deleted it. `nil` if nobody did.
    private func deleter(of id: RecordID) throws -> String? {
        let statement = try db.cachedStatement(
            sql: "SELECT device_id FROM deleted_record WHERE kind = ? AND id = ?")
        return try String.fetchOne(statement, arguments: [Kind.healthDay.rawValue, id.text])
    }

    private func remember(_ day: HealthDay) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO health_said VALUES (?, ?, ?, ?, ?, ?, ?)",
            arguments: [day.fixedID!.text, day.kind, day.day.text, day.value, day.min, day.max, day.unit])
    }

    private func forgetSaid(_ id: RecordID) throws {
        try db.cachedStatement(sql: "DELETE FROM health_said WHERE id = ?").execute(arguments: [id.text])
    }

    /// Health here lacks them by now. Whatever comes there later is new.
    private func forgetSaid(_ range: StatementArguments, but days: [String: HealthDay]) throws {
        let said = try String.fetchAll(
            db, sql: "SELECT day FROM health_said \(Self.inRange) AND value IS NOT NULL", arguments: range)
        for day in said where days[day] == nil {
            try db.execute(
                sql: "UPDATE health_said SET value = NULL \(Self.inRange) AND day = ?",
                arguments: range + [day])
        }
    }

    /// The user wants all of Health read again. So what it has now counts, also what was held back because it had been
    /// deleted on another phone. What they deleted in this Health isn't there, so it can't come back by this.
    public func takeWhatHealthHas() throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO health_said (id) SELECT id FROM deleted_record
                WHERE kind = ? AND device_id <> ?
                """, arguments: [Kind.healthDay.rawValue, deviceID.text])
    }

    /// Before a reading is written that isn't from this phone: what its Health says is kept.
    func keepSaid(before record: Record) throws {
        guard record.deviceID != deviceID else { return try forgetSaid(record.id) }
        let said = try said(record.id)
        let row = try Row.fetchOne(
            db, sql: "SELECT * FROM health_day WHERE id = ?", arguments: [record.id.text])
        let state = (row?["in_health"]).flatMap(HealthDay.InHealth.init) ?? .never
        let here = row.flatMap(HealthDay.init)
        if let body = record.body {
            let new = try HealthDay.read(body)
            if let said {
                // Then the row says all there is to know.
                if said.map({ $0.isSame(as: new) }) ?? true { try forgetSaid(record.id) }
            } else if state == .there, let here, !here.isSame(as: new) {
                try remember(here)
            }
        } else if state == .there, said == nil, let here {
            try remember(here)
        } else if try state.rawValue > HealthDay.InHealth.there.rawValue
            || deleter(of: record.id) == deviceID.text
        {
            // Health here lacks it already, also if it was deleted here first.
            try db.execute(
                sql: "INSERT OR REPLACE INTO health_said (id) VALUES (?)", arguments: [record.id.text])
        }
    }

    /// After it: of a day that Health here has too, its deletion counts.
    func markSaid(_ id: RecordID) throws {
        try db.cachedStatement(
            sql: """
                UPDATE health_day SET in_health = ? WHERE id = ? AND in_health = ?
                AND EXISTS (SELECT 1 FROM health_said s WHERE s.id = health_day.id)
                """
        ).execute(arguments: [
            HealthDay.InHealth.there.rawValue, id.text, HealthDay.InHealth.never.rawValue,
        ])
    }

    /// What the server's copy of a reading does to the one here. `nil` for the usual rule: the later edit counts.
    ///
    /// - The same value on both sides is no edit, whoever read it first. So a new install sends none of its years again.
    /// - The first time that this phone meets the server's data, it hasn't seen any of it. So one that was deleted there
    ///   stays deleted, and one from before this phone sent anything stays as it is there (`isOlderHere`).
    func serverReading(_ incoming: Record, over old: Record?) throws -> Record? {
        guard incoming.kind == .healthDay, let old, let here = try old.body.map(HealthDay.read) else {
            return nil
        }
        let there = try incoming.body.map(HealthDay.read)
        if there?.isSame(as: here) == true { return incoming }
        let hasSeen = try Bool.fetchOne(
            db,
            sql: """
                SELECT EXISTS (SELECT 1 FROM server WHERE has_read_readings)
                OR EXISTS (SELECT 1 FROM server_version WHERE kind = ? AND id = ?)
                """, arguments: [incoming.kind.rawValue, incoming.id.text])!
        guard !hasSeen, incoming.deviceID != deviceID else { return nil }
        guard there != nil else { return incoming }
        guard try isOlderHere(here.day) else { return nil }
        try db.execute(
            sql: "UPDATE health_day SET in_health = ? WHERE id = ?",
            arguments: [HealthDay.InHealth.another.rawValue, incoming.id.text])
        return incoming
    }

    // MARK: Deleted in Health

    /// Decides what becomes of what Health lacks now. Call it once all that changed was read. A few values were deleted
    /// by the user, so they go here and on the server too. Many at once were not, so the user is asked first, and all of
    /// it stays until they answer.
    ///
    /// - Parameter kinds: As in `Reader.isMuchMissing`.
    public func settleHealthDays(of kinds: [[String]]) throws {
        guard try reader.missingHealthDays(.gone) != nil else { return }
        if try reader.isMuchMissing(of: kinds) || reader.missingHealthDays() != nil {
            try move(.gone, to: .asked)
        } else {
            try deleteHealthDays(.gone)
        }
    }

    /// The server has these, and Health on this phone never had them. They can have been deleted while the app wasn't
    /// here, so the user is asked once.
    ///
    /// - Parameter from: The first day of each kind that this phone's Health was read from.
    public func askAboutHealthDaysOnServer(from: [String: Day]) throws {
        for (kind, day) in from {
            let table = HealthDay.isWeight(kind) ? HealthDay.weightTable : HealthDay.kind.rawValue
            try db.execute(
                sql: "UPDATE \(table) SET in_health = ? WHERE kind = ? AND day >= ? AND in_health = ?",
                arguments: [
                    HealthDay.InHealth.asked.rawValue, kind, day.text, HealthDay.InHealth.never.rawValue,
                ])
        }
    }

    /// The user's answer about `Reader.missingHealthDays`. They aren't asked again about what they keep.
    public func answerMissingHealthDays(keep: Bool) throws {
        if keep { try move(.asked, to: .kept) } else { try deleteHealthDays(.asked) }
    }

    /// From a saved copy, so that they aren't asked about these again. One that Health has here goes on as it is.
    func markKept(_ ids: Set<RecordID>) throws {
        for id in ids {
            try db.execute(
                sql: "UPDATE health_day SET in_health = ? WHERE id = ? AND in_health = ?",
                arguments: [HealthDay.InHealth.kept.rawValue, id.text, HealthDay.InHealth.never.rawValue])
        }
    }

    private func move(_ old: HealthDay.InHealth, to new: HealthDay.InHealth) throws {
        for table in Reader.dayTables {
            try db.execute(
                sql: "UPDATE \(table) SET in_health = ? WHERE in_health > 1 AND in_health = ?",
                arguments: [new.rawValue, old.rawValue])
        }
    }

    private func deleteHealthDays(_ state: HealthDay.InHealth) throws {
        let ids = try String.fetchAll(
            db, sql: "SELECT id FROM health_day WHERE in_health > 1 AND in_health = ? ORDER BY day, kind",
            arguments: [state.rawValue])
        for id in ids {
            guard let id = RecordID(id) else { throw StoreError.damaged("health_day") }
            try remove(.healthDay, id)
        }
        try db.execute(
            sql: "DELETE FROM \(HealthDay.weightTable) WHERE in_health > 1 AND in_health = ?",
            arguments: [state.rawValue])
    }
}
