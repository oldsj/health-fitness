import GRDB

/// What Apple Health has of one kind on one day, such as the steps or the resting heart rate. Never a sample.
public struct HealthDay: Hashable, Sendable {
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

    /// On this phone only: not a record, so it is in no export, no copy, no message to the watch and nothing that
    /// goes to the server. It can be read from Health again at any time.
    static let table = """
        CREATE TABLE health_day (
            kind TEXT NOT NULL, day TEXT NOT NULL, value REAL NOT NULL, min REAL, max REAL, unit TEXT NOT NULL,
            PRIMARY KEY (kind, day)
        ) STRICT, WITHOUT ROWID
        """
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
        try Row.fetchAll(
            db,
            sql: """
                SELECT * FROM health_day
                WHERE kind = ? AND day BETWEEN COALESCE(?, day) AND COALESCE(?, day) ORDER BY day
                """, arguments: [kind, days?.lowerBound.text, days?.upperBound.text]
        ).map { row in
            guard let day = Day(row["day"]) else { throw StoreError.damaged("health_day") }
            return HealthDay(
                kind: row["kind"], day: day, value: row["value"], min: row["min"], max: row["max"],
                unit: row["unit"])
        }
    }

    public func healthDaysHere() throws -> [HealthDaysHere] {
        try Row.fetchAll(
            db, sql: "SELECT kind, COUNT(*) AS days, MIN(day) AS first FROM health_day GROUP BY kind"
        ).map { row in
            guard let day = Day(row["first"]) else { throw StoreError.damaged("health_day") }
            return HealthDaysHere(kind: row["kind"], days: row["days"], from: day)
        }
    }
}

extension Writer {
    /// What Health has of these kinds on these days, in place of everything that was here of them. So reading the
    /// same days again changes nothing, and what was deleted in Health is gone here too.
    ///
    /// - Parameter from: `nil` for every day until `through`.
    public func replaceHealthDays(of kinds: [String], from: Day?, through: Day, with new: [HealthDay]) throws
    {
        // The watch has no use for them, and its Health forgets after a week.
        guard role == .phone else { throw StoreError.refused("health_day") }
        for kind in kinds {
            try db.execute(
                sql: "DELETE FROM health_day WHERE kind = ? AND day BETWEEN COALESCE(?, day) AND ?",
                arguments: [kind, from?.text, through.text])
        }
        let insert = try db.makeStatement(sql: "INSERT INTO health_day VALUES (?, ?, ?, ?, ?, ?)")
        for day in new {
            guard kinds.contains(day.kind), from.map({ $0 <= day.day }) ?? true, day.day <= through,
                day.value.isFinite
            else { throw StoreError.refused("health_day") }
            try insert.execute(arguments: [
                day.kind, day.day.text, day.value, day.min.finite, day.max.finite, day.unit,
            ])
        }
    }
}

extension Double? {
    fileprivate var finite: Double? { flatMap { $0.isFinite ? $0 : nil } }
}
