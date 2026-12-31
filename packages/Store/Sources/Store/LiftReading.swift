import Core
import Foundation
import GRDB

extension SavedGym: PlainBody {}
extension SavedExercise: PlainBody {}
extension RoutineVersion: PlainBody {}
extension TrackEvent: PlainBody {}

/// A lift in a list. `Reader.lift` has all of it.
public struct LiftSummary: Hashable, Sendable, Identifiable {
    public let id: RecordID
    public let day: Day
    public let startedAt: Moment
    public let endedAt: Moment?
    public let state: LiftSession.State
    public let asksAboutDiscard: Bool
    public let workoutID: RecordID
    public let workoutName: String
    /// Work sets of the plan, as in `LiftSession`.
    public let plannedSets: Int
    public let doneSets: Int
    /// As in `LiftSession`: with those that the user added.
    public let allDoneSets: Int
    public var hasWork: Bool { allDoneSets > 0 }
}

/// One exercise of a finished lift, with its work sets.
public struct DoneExercise: Hashable, Sendable {
    /// What an answer about it is kept under. It never changes.
    public let id: RecordID
    public let lift: RecordID
    public let exercise: RecordID
    public fileprivate(set) var entry: LiftedExercise
}

/// What a finished lift did to the weight of one exercise.
public struct LiftResult: Hashable, Sendable {
    /// The exercise in the lift.
    public let exercise: RecordID
    public let outcome: LiftOutcome
    public let suggestions: [LiftSuggestion]
    /// After it: the next weight, and why.
    public let track: LiftTrack
}

/// Two weights for what is one exercise from now on. The user says which one stays.
public struct TrackChoice: Hashable, Sendable {
    public let exercise: RecordID
    /// By track.
    public let tracks: [RecordID: LiftTrack]
}

/// Where a lift or a track event comes in the history of a track.
struct TrackPlace: Hashable, Comparable {
    let at: String
    let source: String

    static func < (a: TrackPlace, b: TrackPlace) -> Bool { (a.at, a.source) < (b.at, b.source) }
}

extension Reader {
    // MARK: Planning a lift

    /// The user's workouts now, in their order.
    public func workouts() throws -> [NamedWorkout] { try routine()?.body.workouts ?? [] }

    func routine() throws -> Saved<RoutineVersion>? {
        try all(RoutineVersion.self).max { Saved.isLater($1, $0) }
    }

    /// The gym of the last lift, or else the one that was saved first.
    public func usualGym() throws -> RecordID? {
        let gyms = try all(SavedGym.self).map(\.id)
        let last = try String.fetchOne(
            db,
            sql: """
                SELECT s.gym_id FROM lift_session s JOIN gym ON gym.id = s.gym_id
                ORDER BY s.started_at DESC, s.id DESC
                """
        ).flatMap(RecordID.init)
        return last ?? gyms.first
    }

    /// Everything `Core` needs to choose and plan a lift, as of now. `nil` without that gym.
    public func liftBook(gym: RecordID) throws -> LiftBook? {
        guard let gym = try self.gym(gym)?.body.gear else { return nil }
        let settings = try config()?.body.values["lifting"]
        return LiftBook(
            exercises: try all(SavedExercise.self).map { $0.body.exercise($0.id) },
            workouts: try workouts().map(\.workout), tracks: try tracks(), gym: gym,
            config: try LiftConfig(saved: settings))
    }

    /// For `LiftBook.nextWorkout`, oldest first.
    public func pastLifts() throws -> [PastLift] {
        try Row.fetchAll(
            db,
            sql:
                "SELECT * FROM lift_session s WHERE state = 'finished' AND \(Self.isShown) ORDER BY \(Self.order)"
        ).map { row in
            guard let day = Day(row["day"]) else { throw StoreError.damaged("lift_session") }
            return PastLift(
                workoutID: row["workout_id"], date: day.date, plannedSets: row["planned_sets"],
                doneSets: row["done_sets"],
                departure: try (row["departure_json"] as String?).flatMap {
                    Departure(json: try JSON(parsing: $0))
                })
        }
    }

    // MARK: Lifts

    /// A lift with all that is known of it now. Its plates look as they do in the gym now.
    public func lift(_ id: RecordID) throws -> LiftSession? {
        var lift = LiftSession(id, try fetch(LiftEvent.self, where: "session_id = ?", [id.text]))
        if let start = lift?.start, let gym = start.gymID {
            lift?.start.gym = try withLooks(start.gym, of: gym)
        }
        return lift
    }

    /// The lift under way. Ask for it at every launch: after a crash it is as it was, with the same
    /// current set and rest. If there are two, it's the one that began on this device.
    public func liveLift() throws -> LiftSession? {
        let me = try Store.deviceID(db)
        let live = try lifts(where: "state = 'live'")
        let mine = try live.last { try lift($0.id)?.deviceID == me }
        return try (mine ?? live.last).flatMap { try lift($0.id) }
    }

    /// How many lifts have a set in them, logged or imported.
    public func liftCount() throws -> Int {
        try Int.fetchOne(
            db, sql: "SELECT COUNT(*) FROM lift_session WHERE state <> 'discarded' AND logged_sets > 0") ?? 0
    }

    /// Every lift that wasn't discarded, oldest first, or those of some days.
    public func lifts(days: ClosedRange<Day>? = nil) throws -> [LiftSummary] {
        guard let days else { return try lifts(where: "1") }
        return try lifts(where: "day BETWEEN ? AND ?", [days.lowerBound.text, days.upperBound.text])
    }

    private func lifts(
        where condition: String, _ arguments: StatementArguments = []
    ) throws -> [LiftSummary] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT *, (SELECT count(*) FROM lift_set x WHERE x.session_id = s.id AND x.state = 'done'
                AND x.role <> 'warmup') AS all_done_sets
                FROM lift_session s WHERE \(condition) AND state <> 'discarded' AND \(Self.isShown)
                ORDER BY \(Self.order)
                """, arguments: arguments
        ).map { row in
            guard let id = RecordID(row["id"]), let day = Day(row["day"]),
                let start = Moment(row["started_at"] as String),
                let state = LiftSession.State(rawValue: row["state"]),
                let workout = RecordID(row["workout_id"])
            else { throw StoreError.damaged("lift_session") }
            return LiftSummary(
                id: id, day: day, startedAt: start,
                endedAt: (row["ended_at"] as String?).flatMap { Moment($0) },
                state: state, asksAboutDiscard: row["asks_about_discard"], workoutID: workout,
                workoutName: row["workout_name"], plannedSets: row["planned_sets"],
                doneSets: row["done_sets"],
                allDoneSets: row["all_done_sets"])
        }
    }

    private static let order = "started_at, id"

    /// Whether the lifts `a` and `b` are the same one, started on two devices that didn't know of each
    /// other. Each device starts its own pick of the day, so the same workout can have two plans.
    private static func areTwins(_ a: String, _ b: String) -> String {
        """
        (\(a).device_id <> \(b).device_id AND \(a).state <> 'discarded' AND \(b).state <> 'discarded'
        AND (\(a).planned_session_id = \(b).planned_session_id
        OR (\(a).workout_id = \(b).workout_id AND \(a).day = \(b).day))
        AND \(a).started_at <= COALESCE(\(b).ended_at, '9') AND \(b).started_at <= COALESCE(\(a).ended_at, '9'))
        """
    }

    /// A lift without a set isn't shown when its twin has one. If neither has, the first stays.
    private static let isShown = """
        NOT (s.logged_sets = 0 AND EXISTS (SELECT 1 FROM lift_session t WHERE \(areTwins("s", "t"))
        AND (t.logged_sets > 0 OR (t.started_at, t.id) < (s.started_at, s.id))))
        """

    /// The other lifts that `lift` is one with.
    func twins(of lift: RecordID) throws -> [RecordID] {
        try String.fetchAll(
            db,
            sql: """
                SELECT t.id FROM lift_session s JOIN lift_session t ON \(Self.areTwins("s", "t"))
                WHERE s.id = ? ORDER BY t.started_at, t.id
                """, arguments: [lift.text]
        ).compactMap(RecordID.init)
    }

    /// Lifts to offer to put together: the phone and the watch both started the same planned lift while
    /// they were apart, and both have sets. Until the user says yes to `Writer.mergeLift`, both stay.
    public func liftsToMerge() throws -> [(first: LiftSession, second: LiftSession)] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT s.id AS first, t.id AS second FROM lift_session s
                JOIN lift_session t ON \(Self.areTwins("s", "t")) AND (s.started_at, s.id) < (t.started_at, t.id)
                WHERE s.logged_sets > 0 AND t.logged_sets > 0 ORDER BY s.started_at, s.id, t.started_at, t.id
                """
        ).compactMap { row in
            guard let first = try RecordID(row["first"]).flatMap(lift),
                let second = try RecordID(row["second"]).flatMap(lift), second.fits(into: first)
            else { return nil }
            return (first, second)
        }
    }

    /// How many events there are of a lift, and those of them that `peer` hasn't confirmed, oldest first. An event is
    /// never changed or deleted, so two devices with the same number that have confirmed each other's have the same lift.
    public func liftEvents(of lift: RecordID, unsentTo peer: RecordID) throws -> (all: Int, unsent: [Moment])
    {
        let all = try Int.fetchOne(
            db, sql: "SELECT COUNT(*) FROM lift_event WHERE session_id = ?", arguments: [lift.text])!
        let unsent = try String.fetchAll(
            db,
            sql: """
                SELECT e.edited_at FROM unsent u JOIN lift_event e ON e.id = u.id
                WHERE u.peer_id = ? AND u.kind = 'lift_event' AND e.session_id = ? ORDER BY e.edited_at
                """, arguments: [peer.text, lift.text])
        return (all, unsent.compactMap { Moment($0) })
    }

    /// Every time an exercise was done, oldest first, for its history and `LiftBests`. Whether a sore
    /// spot was over its limit and the body weight aren't in it.
    public func history(of exercise: RecordID) throws -> [LiftedExercise] {
        try exercisesDone(where: "e.exercise_id = ?", [exercise.text]).map(\.entry)
    }

    /// The same for every exercise of some lifts.
    public func exercisesDone(in lifts: [RecordID]) throws -> [DoneExercise] {
        try exercisesDone(
            where: "s.id IN (\(databaseQuestionMarks(count: lifts.count)))",
            StatementArguments(lifts.map(\.text)))
    }

    private func exercisesDone(where condition: String, _ arguments: StatementArguments) throws
        -> [DoneExercise]
    {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT s.id AS lift, s.day, e.id AS done, e.exercise_id AS exercise, e.position AS place,
                e.is_seconds, e.is_light, l.*,
                EXISTS (SELECT 1 FROM lift_event v WHERE v.session_id = s.id AND \(ImportMark.isMarked("v"))) AS is_imported
                FROM session_exercise e
                JOIN lift_session s ON s.id = e.session_id
                JOIN lift_set l ON l.session_id = e.session_id AND l.exercise_position = e.position
                WHERE \(condition) AND s.state = 'finished' AND l.state = 'done' AND l.role <> 'warmup'
                ORDER BY s.started_at, s.id, e.position, l.position
                """, arguments: arguments)
        var result: [DoneExercise] = []
        var last: (String, Int)?
        for row in rows {
            guard let day = Day(row["day"]), let role = SetRole(rawValue: row["role"]),
                let id = RecordID(row["done"]), let lift = RecordID(row["lift"]),
                let exercise = RecordID(row["exercise"])
            else { throw StoreError.damaged("lift_set") }
            func weight(_ number: String, _ unit: String) -> Weight? {
                guard let milli = row[number] as Int?,
                    let unit = (row[unit] as String?).flatMap(WeightUnit.init(rawValue:))
                else { return nil }
                return Weight(milli: milli, unit: unit)
            }
            let set = LiftSetResult(
                role, planned: weight("planned_milli", "planned_unit"), weight: weight("milli", "unit"),
                reps: row["reps"], otherSideReps: row["other_side_reps"])
            let place: (String, Int) = (lift.text, row["place"])
            if let last, last == place {
                result[result.count - 1].entry.sets.append(set)
            } else {
                result.append(
                    DoneExercise(
                        id: id, lift: lift, exercise: exercise,
                        entry: LiftedExercise(
                            exerciseID: exercise.text, workoutID: lift.text, day: day.date, sets: [set],
                            isSeconds: row["is_seconds"], isLight: row["is_light"],
                            origin: row["is_imported"] ? .imported : .logged)))
                last = place
            }
        }
        return result
    }

    // MARK: Tracks

    /// Every track as it stands now.
    func tracks() throws -> [String: LiftTrack] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT track_id, state_json FROM track_state t WHERE NOT EXISTS (SELECT 1 FROM track_state n
                WHERE n.track_id = t.track_id AND (n.at, n.source_id, n.position) > (t.at, t.source_id, t.position))
                """)
        return try Dictionary(
            uniqueKeysWithValues: rows.map { ($0["track_id"], try LiftTrack(stored: $0["state_json"])) })
    }

    /// A track as it was before `place`, or as it is now.
    func track(_ id: RecordID, before place: TrackPlace? = nil) throws -> LiftTrack? {
        try String.fetchOne(
            db,
            sql: """
                SELECT state_json FROM track_state WHERE track_id = ? AND (? IS NULL OR (at, source_id) < (?, ?))
                ORDER BY at DESC, source_id DESC, position DESC LIMIT 1
                """, arguments: [id.text, place?.at, place?.at, place?.source]
        ).map(LiftTrack.init(stored:))
    }

    /// What a finished lift changed, for its summary: "Squat 100 kg, next time 102.5". One for each
    /// exercise of the lift, in order. Empty if it changes nothing, for example without a set.
    public func results(of lift: RecordID) throws -> [LiftResult] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT e.id, t.* FROM track_state t JOIN session_exercise e
                ON e.session_id = t.source_id AND e.position = t.position WHERE t.source_id = ? ORDER BY t.position
                """, arguments: [lift.text]
        ).map { row in
            guard let exercise = RecordID(row["id"]), let outcome = LiftOutcome(rawValue: row["outcome"])
            else {
                throw StoreError.damaged("track_state")
            }
            let suggestions = Data((row["suggestions_json"] as String).utf8)
            return LiftResult(
                exercise: exercise, outcome: outcome,
                suggestions: try JSONDecoder().decode([LiftSuggestion].self, from: suggestions),
                track: try LiftTrack(stored: row["state_json"]))
        }
    }

    /// What to ask before `Writer.saveRoutine` with these workouts. Usually nothing.
    public func trackChoices(for workouts: [NamedWorkout]) throws -> [TrackChoice] {
        try trackGroups(for: workouts).filter { $0.old.count > 1 }.map { group in
            TrackChoice(
                exercise: group.exercise,
                tracks: try Dictionary(
                    uniqueKeysWithValues: group.old.map { ($0, try track($0) ?? LiftTrack()) }))
        }
    }
}

extension LiftConfig {
    /// The usual settings, with what the user changed. `Core` reads both.
    init(saved: JSON?) throws {
        self = LiftConfig()
        guard let saved else { return }
        let all = Data(JSON.object(["lifting": saved]).text.utf8)
        self = try JSONDecoder().decode(Core::Config.self, from: all).lifting
    }
}

extension LiftTrack {
    init(stored: String) throws {
        guard let track = try? JSONDecoder().decode(LiftTrack.self, from: Data(stored.utf8)) else {
            throw StoreError.damaged("track_state")
        }
        self = track
    }
}
