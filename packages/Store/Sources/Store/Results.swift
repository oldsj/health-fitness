import Core
import GRDB

/// The best stretches of one run in Health, worked out on the phone. A run that can't be trusted has a row too, or it
/// would be read again and again.
///
/// Only `RecordLog` in `AppLogic` reads these. A pick never does.
public struct SavedRunEffort: RecordBody {
    /// The fastest time over one distance inside the run, by the clock.
    public struct Stretch: Hashable, FieldGroup {
        /// Such as `run_mile`.
        public let what: String
        public let seconds: Double

        public init(what: String, seconds: Double) {
            self.what = what
            self.seconds = seconds
        }

        public static let keys: Set = ["what", "seconds"]
        public init(_ fields: Fields) throws {
            what = try fields.need("what")
            seconds = try fields.need("seconds")
            try require(what.isName && seconds > 0, "efforts")
        }
        public var json: JSON { .object(["what": what.json, "seconds": seconds.json]) }
    }

    public let workoutUUID: RecordID
    public let day: Day
    /// How it was worked out. A row from an older method is worked out again.
    public let methodVersion: Int
    /// The samples add up to the run. Otherwise there are no stretches.
    public let trusted: Bool
    /// `nil` if Health doesn't say.
    public let indoor: Bool?
    /// By name, each once.
    public let efforts: [Stretch]

    public init(
        workoutUUID: RecordID, day: Day, methodVersion: Int, trusted: Bool, indoor: Bool?, efforts: [Stretch]
    ) {
        self.workoutUUID = workoutUUID
        self.day = day
        self.methodVersion = methodVersion
        self.trusted = trusted
        self.indoor = indoor
        self.efforts = efforts.sorted { $0.what < $1.what }
    }

    public static let kind = Kind.runEffort
    public static let rule = MergeRule.latest
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("workout_uuid"), .text("day"), .integer("method_version"), .bool("trusted"), .bool("indoor"),
        .json("efforts"),
    ]
    public init(_ fields: Fields) throws {
        workoutUUID = try fields.need("workout_uuid")
        day = try fields.need("day")
        methodVersion = try fields.need("method_version")
        trusted = try fields.need("trusted")
        indoor = try fields.maybe("indoor")
        efforts = try fields.need("efforts")
    }
    public var json: JSON {
        .fields([
            "workout_uuid": workoutUUID.json, "day": day.json, "method_version": methodVersion.json,
            "trusted": trusted.json, "indoor": indoor?.json, "efforts": efforts.json,
        ])
    }
    public var fixedID: RecordID? { Self.id(workout: workoutUUID) }
    public static func id(workout: RecordID) -> RecordID { .made(from: "run_effort", workout.text) }
    public func check() throws {
        try require(methodVersion >= 1, "method_version")
        try require(zip(efforts, efforts.dropFirst()).allSatisfy { $0.what < $1.what }, "efforts")
    }

    static let table = """
        CREATE TABLE run_effort (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            workout_uuid TEXT NOT NULL, day TEXT NOT NULL, method_version INTEGER NOT NULL,
            trusted INTEGER NOT NULL, indoor INTEGER, efforts_json TEXT NOT NULL
        ) STRICT;
        CREATE INDEX run_effort_day ON run_effort (day);
        """
}

/// A result that the user typed in, or that came from a file: a time, a lift or a jump. It says what happened, and
/// never changes a pick, a weight or a limit.
public struct SavedResult: RecordBody {
    /// What was typed in it. It is never converted.
    public enum Unit: String, FieldValue, CaseIterable { case s, cm, `in`, kg, lb }

    /// The longest time and the heaviest weight, in thousandths. Weight is as in `common.json`.
    private static let mostSeconds = 1_000_000_000
    private static let mostWeight = 10_000_000

    public var day: Day
    /// Such as `run_mile`, `jump_broad`, or `lift_` and the exercise. See docs/records.md.
    public var what: String
    /// Thousandths of the unit. Help on an exercise with the body is negative.
    public var valueMilli: Int
    public var unit: Unit
    /// Only for a lift.
    public var reps: Int?
    /// Such as `hand_timed`.
    public var method: String
    /// `nil` if it can't be one.
    public var race: Bool?
    /// The workout it belongs to, if that is known.
    public var workoutUUID: RecordID?
    /// The user's own exercise.
    public var exerciseID: RecordID?
    /// Where it was read from, and what it is there. Both or neither.
    public var source: String?
    public var sourceKey: String?
    public var note: String?

    public init(
        day: Day, what: String, valueMilli: Int, unit: Unit, reps: Int? = nil, method: String,
        race: Bool? = nil, workoutUUID: RecordID? = nil, exerciseID: RecordID? = nil, source: String? = nil,
        sourceKey: String? = nil, note: String? = nil
    ) {
        self.day = day
        self.what = what
        self.valueMilli = valueMilli
        self.unit = unit
        self.reps = reps
        self.method = method
        self.race = race
        self.workoutUUID = workoutUUID
        self.exerciseID = exerciseID
        self.source = source
        self.sourceKey = sourceKey
        self.note = note
    }

    public static let kind = Kind.result
    public static let rule = MergeRule.latest
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("day"), .text("what"), .integer("value_milli"), .text("unit"), .integer("reps"),
        .text("method"), .bool("race"), .text("workout_uuid"), .text("exercise_id"), .text("source"),
        .text("source_key"), .text("note"),
    ]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        what = try fields.need("what")
        valueMilli = try fields.need("value_milli")
        unit = try fields.need("unit")
        reps = try fields.maybe("reps")
        method = try fields.need("method")
        race = try fields.maybe("race")
        workoutUUID = try fields.maybe("workout_uuid")
        exerciseID = try fields.maybe("exercise_id")
        source = try fields.maybe("source")
        sourceKey = try fields.maybe("source_key")
        note = try fields.maybe("note")
    }
    public var json: JSON {
        .fields([
            "day": day.json, "what": what.json, "value_milli": valueMilli.json, "unit": unit.json,
            "reps": reps?.json, "method": method.json, "race": race?.json,
            "workout_uuid": workoutUUID?.json, "exercise_id": exerciseID?.json, "source": source?.json,
            "source_key": sourceKey?.json, "note": note?.json,
        ])
    }
    /// The same file read twice adds nothing. A typed one has an ID of its own.
    public var fixedID: RecordID? {
        guard let source, let sourceKey else { return nil }
        return .made(from: "result", source, sourceKey)
    }
    public func check() throws {
        try require(what.isName, "what")
        try require(method.isName, "method")
        try require((1...999).contains(reps ?? 1), "reps")
        try require(source?.isName ?? true, "source")
        try require((source == nil) == (sourceKey == nil), "source_key")
        let isWeight = unit == .kg || unit == .lb
        try require(
            isWeight
                ? (-Self.mostWeight...Self.mostWeight).contains(valueMilli)
                : (1...Self.mostSeconds).contains(valueMilli), "value_milli")
    }

    static let table = """
        CREATE TABLE result (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            day TEXT NOT NULL, what TEXT NOT NULL, value_milli INTEGER NOT NULL, unit TEXT NOT NULL,
            reps INTEGER, method TEXT NOT NULL, race INTEGER, workout_uuid TEXT, exercise_id TEXT,
            source TEXT, source_key TEXT, note TEXT
        ) STRICT;
        CREATE INDEX result_day ON result (day);
        """
}

extension SavedRunEffort: PlainBody, WholeBody {}
extension SavedResult: PlainBody, WholeBody {}

/// One exercise of a finished lift.
public struct DoneExercise: Hashable, Sendable {
    /// What an answer about it is kept under. It never changes.
    public let id: RecordID
    public let lift: RecordID
    public let exercise: RecordID
}

extension Reader {
    /// The runs that count and have no best stretches yet, or only from an older method, the newest first.
    ///
    /// - Parameters:
    ///   - first: Only from this day on.
    ///   - fresh: From this day on, one that couldn't be trusted is there again: more of it may have come in.
    public func runsWithoutEfforts(method: Int, from first: Day? = nil, fresh: Day) throws -> [Saved<Workout>]
    {
        try fetch(
            Workout.self,
            where: """
                type = 'run' AND counts AND day >= ? AND NOT EXISTS (
                    SELECT 1 FROM run_effort e WHERE e.workout_uuid = workout.id AND e.method_version >= ?
                    AND (e.trusted OR workout.day < ?))
                """, [first?.text ?? "", method, fresh.text]
        ).sorted { ($0.body.startedAt, $0.id) > ($1.body.startedAt, $1.id) }
    }

    /// Every exercise with a work set in a finished lift, oldest first.
    public func exercisesDone() throws -> [DoneExercise] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT e.id, e.session_id, e.exercise_id FROM session_exercise e
                JOIN lift_session s ON s.id = e.session_id
                WHERE s.state = 'finished' AND EXISTS (SELECT 1 FROM lift_set l WHERE l.session_id = e.session_id
                AND l.exercise_position = e.position AND l.state = 'done' AND l.role <> 'warmup')
                ORDER BY s.started_at, s.id, e.position
                """
        ).map { row in
            guard let id = RecordID(row["id"]), let lift = RecordID(row["session_id"]),
                let exercise = RecordID(row["exercise_id"])
            else { throw StoreError.damaged("session_exercise") }
            return DoneExercise(id: id, lift: lift, exercise: exercise)
        }
    }
}
