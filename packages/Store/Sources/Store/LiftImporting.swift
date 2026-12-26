import Core
import Foundation
import GRDB

// Lifts from another app's log. They are saved as the same events as our own, so everything that reads the log
// has them: the history, the bests, the next weight. What says where a lift came from is in the plan of each of
// its exercises, in the part that is any JSON. So nothing about the format changed for them.

/// A lift from another app's file, matched with the user's exercises.
public struct ImportedLift: Hashable, Sendable {
    public struct Exercise: Hashable, Sendable {
        /// As the file calls it, to match it in the same way the next time.
        public var name: String
        public var id: RecordID
        /// The reps are seconds.
        public var isSeconds: Bool
        /// Those that were done. A file doesn't say what was planned, so none was missed.
        public var sets: [Done]

        public init(name: String, id: RecordID, isSeconds: Bool, sets: [Done]) {
            self.name = name
            self.id = id
            self.isSeconds = isSeconds
            self.sets = sets
        }
    }
    public struct Done: Hashable, Sendable {
        public var reps: Int
        public var weight: Weight

        public init(reps: Int, weight: Weight) {
            self.reps = reps
            self.weight = weight
        }
    }

    /// What makes it this one in the file, such as its day and number. It stays the same when the file is
    /// exported again.
    public var key: String
    /// All that the file says about it, so that a change is noticed.
    public var content: String
    public var workoutName: String
    public var day: Day
    public var start: Moment
    /// The same as the start if the length isn't known.
    public var end: Moment
    /// Whether the file has the time of day. Otherwise only the day is known.
    public var isTimed: Bool
    public var note: String?
    public var exercises: [Exercise]
    /// The one that is here now and says something else.
    public var replaces: RecordID?
    /// The user said that it is none of the other lifts of its day.
    public var isAlone: Bool

    public init(
        key: String, content: String, workoutName: String, day: Day, start: Moment, end: Moment,
        isTimed: Bool, note: String?, exercises: [Exercise], replaces: RecordID?, isAlone: Bool = false
    ) {
        self.key = key
        self.content = content
        self.workoutName = workoutName
        self.day = day
        self.start = start
        self.end = end
        self.isTimed = isTimed
        self.note = note
        self.exercises = exercises
        self.replaces = replaces
        self.isAlone = isAlone
    }

    /// The workout that lifts of this name belong to while the user has none called that.
    public static func workoutID(named name: String, from source: String) -> RecordID {
        .made(from: "imported_workout", source, name.folded)
    }
    public static func slotID(of exercise: RecordID, in workout: RecordID) -> RecordID {
        .made(from: "imported_slot", workout.text, exercise.text)
    }
}

/// Where an imported lift came from. Saved with each of its exercises.
public struct ImportMark: Hashable, Sendable {
    /// The app, such as `stronglifts`.
    public let source: String
    /// Shared by everything that was added at once.
    public let batch: RecordID
    public let key: String
    let content: RecordID
    public let isTimed: Bool
    let replaces: RecordID?
    /// When the one that it replaces came. `nil` if it is the first.
    let since: Moment?
    public let isAlone: Bool

    fileprivate init(
        _ lift: ImportedLift, source: String, batch: RecordID, replaces: RecordID?, since: Moment?
    ) {
        self.source = source
        self.batch = batch
        key = lift.key
        content = Self.hash(lift.content)
        isTimed = lift.isTimed
        self.replaces = replaces
        self.since = since
        isAlone = lift.isAlone
    }

    fileprivate static func hash(_ content: String) -> RecordID { .made(from: "imported_content", content) }

    /// `nil` for a plan of our own.
    init?(core: JSON) {
        guard case .object(let core) = core, case .object(let fields) = core["imported"],
            let source = String(json: fields["source"] ?? .null),
            let batch = RecordID(json: fields["batch"] ?? .null),
            let key = String(json: fields["key"] ?? .null),
            let content = RecordID(json: fields["content"] ?? .null)
        else { return nil }
        self.source = source
        self.batch = batch
        self.key = key
        self.content = content
        isTimed = fields["timed"] == .bool(true)
        replaces = fields["replaces"].flatMap(RecordID.init(json:))
        since = fields["since"].flatMap(Moment.init(json:))
        isAlone = fields["alone"] == .bool(true)
    }

    fileprivate func core(name: String) -> JSON {
        .object([
            "imported": .fields([
                "source": source.json, "batch": batch.json, "key": key.json, "content": content.json,
                "timed": isTimed.json, "replaces": replaces?.json, "since": since?.json,
                "alone": isAlone ? isAlone.json : nil, "name": name.json,
            ])
        ])
    }

    /// The same in SQL, for the row of an event.
    static func isMarked(_ event: String) -> String {
        "(\(event).kind = 'started' AND \(event).payload_json LIKE '%\"imported\":%' AND \(field("source", event)) IS NOT NULL)"
    }
    fileprivate static func field(_ name: String, _ event: String) -> String {
        "json_extract(\(event).payload_json, '$.exercises[0].core.imported.\(name)')"
    }
}

/// When an imported lift was, to find the workout in Health that it is a copy of.
public struct ImportedSpan: Hashable, Sendable {
    public let id: RecordID
    public let day: Day
    /// `nil` if only the day is known.
    public let start: Moment?
    /// The same as the start if the length isn't known.
    public let end: Moment
    /// The user said that it is none of the others of that day.
    public let isAlone: Bool
}

/// Everything that was added from a file at once.
public struct LiftImport: Hashable, Sendable, Identifiable {
    public let id: RecordID
    public let source: String
    public let at: Moment
    public let lifts: Int
    public let days: ClosedRange<Day>
}

/// What adding a file or taking it back did.
public struct ImportResult: Sendable {
    /// The lifts that it added, by their key in the file.
    public internal(set) var added: [String: RecordID] = [:]
    /// The days of every lift that came or went.
    public internal(set) var days: ClosedRange<Day>?

    mutating func touch(_ day: Day) {
        days = min(days?.lowerBound ?? day, day)...max(days?.upperBound ?? day, day)
    }
}

extension ExercisePlan {
    /// What the file that it came from calls the exercise.
    public var importedName: String? {
        guard case .object(let core) = core, case .object(let fields) = core["imported"] else { return nil }
        return fields["name"].flatMap(String.init(json:))
    }
}

extension LiftSession {
    /// Only its day is known, so nothing may count hours from its start.
    public var isTimeUnknown: Bool { imported?.isTimed == false }
}

extension Reader {
    /// The lifts from this app's files that are here now, the first one first. Two can have the same key, because
    /// the other app can give a number again.
    public func importedLifts(from source: String) throws -> [LiftSession] {
        try importedIDs("s.state <> 'discarded' AND \(ImportMark.field("source", "e")) = ?", [source])
            .compactMap { try lift($0) }.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
    }

    /// The keys of the same, and what is in the lifts.
    fileprivate func importedKeys(from source: String) throws -> [String: Set<String>] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT \(ImportMark.field("key", "e")) AS key, \(ImportMark.field("content", "e")) AS content
                FROM lift_event e JOIN lift_session s ON s.id = e.session_id
                WHERE \(ImportMark.isMarked("e")) AND s.state <> 'discarded' AND \(ImportMark.field("source", "e")) = ?
                """, arguments: [source]
        ).reduce(into: [:]) { $0[$1["key"], default: []].insert($1["content"]) }
    }

    /// When every imported lift of some days that is here now was, the first one first.
    public func importedSpans(days: ClosedRange<Day>) throws -> [ImportedSpan] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT s.id, s.day, s.started_at, s.ended_at, MAX(\(ImportMark.field("timed", "e"))) AS timed,
                MAX(\(ImportMark.field("alone", "e"))) AS alone
                FROM lift_event e JOIN lift_session s ON s.id = e.session_id
                WHERE \(ImportMark.isMarked("e")) AND s.state = 'finished' AND s.day BETWEEN ? AND ?
                GROUP BY s.id ORDER BY s.started_at, s.id
                """, arguments: [days.lowerBound.text, days.upperBound.text]
        ).map { row in
            guard let id = RecordID(row["id"]), let day = Day(row["day"]),
                let start = Moment(row["started_at"] as String)
            else { throw StoreError.damaged("lift_session") }
            let end = (row["ended_at"] as String?).flatMap { Moment($0) }
            return ImportedSpan(
                id: id, day: day, start: (row["timed"] as Int?) == 1 ? start : nil, end: end ?? start,
                isAlone: (row["alone"] as Int?) == 1)
        }
    }

    /// How a lift stands. `nil` if nothing of it has arrived.
    public func state(of lift: RecordID) throws -> LiftSession.State? {
        try String.fetchOne(db, sql: "SELECT state FROM lift_session WHERE id = ?", arguments: [lift.text])
            .flatMap(LiftSession.State.init)
    }

    /// What was added from files and is still here, the newest first.
    public func liftImports() throws -> [LiftImport] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT \(ImportMark.field("batch", "e")) AS batch, \(ImportMark.field("source", "e")) AS source,
                MIN(e.edited_at) AS at, COUNT(DISTINCT s.id) AS lifts, MIN(s.day) AS first, MAX(s.day) AS last
                FROM lift_event e JOIN lift_session s ON s.id = e.session_id
                WHERE \(ImportMark.isMarked("e")) AND s.state <> 'discarded' GROUP BY 1 ORDER BY at DESC
                """
        ).map { row in
            guard let id = RecordID(row["batch"]), let at = Moment(row["at"] as String),
                let first = Day(row["first"]), let last = Day(row["last"])
            else { throw StoreError.damaged("import") }
            return LiftImport(id: id, source: row["source"], at: at, lifts: row["lifts"], days: first...last)
        }
    }

    /// The exercise that each name in this app's files was matched with the last time.
    public func importedNames(from source: String) throws -> [String: RecordID] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT json_extract(x.value, '$.core.imported.name') AS name,
                json_extract(x.value, '$.exercise_id') AS exercise
                FROM lift_event e JOIN lift_session s ON s.id = e.session_id, json_each(e.payload_json, '$.exercises') x
                WHERE \(ImportMark.isMarked("e")) AND s.state <> 'discarded'
                AND \(ImportMark.field("source", "e")) = ? ORDER BY e.edited_at
                """, arguments: [source]
        ).reduce(into: [:]) { names, row in
            if let name = row["name"] as String?, let id = RecordID(row["exercise"]) { names[name] = id }
        }
    }

    /// The next weight of a track, now.
    public func weight(of track: RecordID) throws -> Weight? { try self.track(track)?.weight }

    /// A track whose last change was an imported lift. `nil` if it is the user's own by now.
    public func importedTrack(_ id: RecordID) throws -> LiftTrack? {
        let source = try String.fetchOne(
            db,
            sql: """
                SELECT source_id FROM track_state WHERE track_id = ? ORDER BY at DESC, source_id DESC LIMIT 1
                """, arguments: [id.text])
        guard let lift = try source.flatMap(RecordID.init).flatMap(lift), lift.imported != nil else {
            return nil
        }
        return try track(id)
    }

    /// Whether a later file says something else about a lift than the one it came from.
    public func hasChanged(_ lift: LiftSession, content: String) -> Bool {
        lift.imported.map { $0.content != ImportMark.hash(content) } ?? false
    }

    /// Whether the user changed an imported lift here.
    public func isEdited(_ lift: LiftSession) throws -> Bool {
        try fetch(LiftEvent.self, where: "session_id = ?", [lift.id.text]).contains { event in
            switch event.body.what {
            case .discarded, .kept: false
            default: event.id != LiftEvent.importedID(event.body)
            }
        }
    }

    fileprivate func importedIDs(_ condition: String, _ arguments: StatementArguments) throws -> [RecordID] {
        try String.fetchAll(
            db,
            sql: """
                SELECT DISTINCT s.id FROM lift_event e JOIN lift_session s ON s.id = e.session_id
                WHERE \(ImportMark.isMarked("e")) AND \(condition) ORDER BY s.started_at, s.id
                """, arguments: arguments
        ).compactMap(RecordID.init)
    }

    /// The imported lifts that the next weight or the next workout depends on: those that say something about a
    /// track, and the last one of each workout.
    fileprivate func importsThatCount() throws -> Set<String> {
        let imported = Set(try importedIDs("1", []).map(\.text))
        guard !imported.isEmpty else { return [] }
        let needed = try String.fetchAll(
            db,
            sql: """
                SELECT source_id FROM track_state UNION
                SELECT id FROM lift_session s WHERE state = 'finished' AND NOT EXISTS
                (SELECT 1 FROM lift_session n WHERE n.state = 'finished' AND n.workout_id = s.workout_id
                AND (n.started_at, n.id) > (s.started_at, s.id))
                """)
        return imported.intersection(needed)
    }

    /// Where on these tracks an imported lift says what the next weight is.
    ///
    /// Each one starts the track anew, so of several in a row only the last one matters. And history that is added
    /// later never changes what came after it: one from before a lift or a weight of the user's own counts only if
    /// it was here by then.
    func importsThatMove(_ tracks: Set<RecordID>, _ events: [Saved<TrackEvent>]) throws -> [RecordID: Set<
        TrackPlace
    >] {
        let imported = Set(try importedIDs("s.state = 'finished'", []).map(\.text))
        guard !imported.isEmpty else { return [:] }
        var own: [RecordID: [TrackPlace]] = [:]
        var lifts: [RecordID: [TrackPlace]] = [:]
        for event in events {
            let place = TrackPlace(at: event.editedAt.text, source: event.id.text)
            own[event.body.trackID, default: []].append(place)
            if case .copied(let source) = event.body.what { own[source, default: []].append(place) }
        }
        let isDone =
            "EXISTS (SELECT 1 FROM lift_set l WHERE l.session_id = s.id AND l.state = 'done' AND l.role <> 'warmup'"
        for row in try Row.fetchAll(
            db,
            sql: """
                SELECT DISTINCT e.track_id, s.started_at, s.id, \(isDone)) AS is_done,
                \(isDone) AND l.exercise_position = e.position) AS is_in_it
                FROM json_each(?) t JOIN session_exercise e ON e.track_id = t.value
                JOIN lift_session s ON s.id = e.session_id WHERE s.state = 'finished'
                """, arguments: [tracks.map(\.text).json.text])
        {
            guard let track = RecordID(row["track_id"]) else { continue }
            let place = TrackPlace(at: row["started_at"], source: row["id"])
            if imported.contains(place.source) {
                if row["is_in_it"] { lifts[track, default: []].append(place) }
            } else if row["is_done"] {
                own[track, default: []].append(place)
            }
        }

        var result: [RecordID: Set<TrackPlace>] = [:]
        for track in tracks {
            guard let lifts = lifts[track]?.sorted(by: >) else { continue }
            let own = (own[track] ?? []).sorted(by: >)
            let presence = own.isEmpty ? [:] : try presence(of: lifts.map(\.source))
            /// How many of the user's own come after it.
            var after = 0
            var last: Int?
            for lift in lifts {
                while after < own.count, own[after] > lift { after += 1 }
                guard last != after,
                    own[..<after].reversed().allSatisfy({ presence[lift.source]?.wasHere(at: $0.at) == true })
                else { continue }
                result[track, default: []].insert(lift)
                last = after
            }
        }
        return result
    }

    /// The same, as it was worked out the last time.
    func importsThatMoved(_ tracks: Set<RecordID>) throws -> [RecordID: Set<TrackPlace>] {
        let imported = Set(try importedIDs("1", []).map(\.text))
        guard !imported.isEmpty else { return [:] }
        return try Row.fetchAll(
            db,
            sql: """
                SELECT DISTINCT track_id, at, source_id FROM json_each(?) t JOIN track_state ON track_id = t.value
                """, arguments: [tracks.map(\.text).json.text]
        ).reduce(into: [:]) { result, row in
            guard let track = RecordID(row["track_id"]), imported.contains(row["source_id"]) else { return }
            result[track, default: []].insert(TrackPlace(at: row["at"], source: row["source_id"]))
        }
    }

    /// When these imported lifts came and went.
    fileprivate func presence(of lifts: [String]) throws -> [String: Presence] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT e.session_id, e.kind, COALESCE(\(ImportMark.field("since", "e")), e.edited_at) AS at
                FROM json_each(?) t JOIN lift_event e ON e.session_id = t.value
                WHERE e.kind IN ('started', 'discarded', 'kept') ORDER BY e.counter, e.device_id, e.id
                """, arguments: [lifts.json.text]
        ).reduce(into: [:]) { result, row in
            result[row["session_id"], default: Presence()].changes.append(
                (row["at"], row["kind"] != "discarded"))
        }
    }
}

/// When an imported lift was here.
private struct Presence {
    var changes: [(at: String, isHere: Bool)] = []

    func wasHere(at moment: String) -> Bool { changes.last { $0.at <= moment }?.isHere ?? false }
    /// Since when it has been here without a break.
    var since: Moment? {
        changes.reversed().prefix(while: \.isHere).last.flatMap { Moment($0.at) }
    }
    /// The file it came with was taken back too, and not only this lift replaced.
    var isUndone: Bool { changes.count > 2 && changes.suffix(2).allSatisfy { !$0.isHere } }
}

extension LiftEvent {
    /// The same for the same event, so that adding a file twice, also on two phones, makes one lift.
    static func importedID(_ event: LiftEvent) -> RecordID { .made(from: "imported_event", event.json.text) }
}

extension Writer {
    /// Adds lifts from another app's file. Their exercises have to be saved. Call it with all of a file in one
    /// `Store.write`, so that either everything is in or nothing.
    ///
    /// A lift takes the weight of its exercise in the user's workout of the same name, or in another one. It
    /// moves no weight by the rules: each one only says what was lifted last. One that is here already is left as
    /// it is, unless it is replaced.
    ///
    /// - Parameters:
    ///   - batch: For `undoImport`.
    ///   - onProgress: Called with how many are done.
    @discardableResult
    public func importLifts(
        _ lifts: [ImportedLift], from source: String, batch: RecordID, tz: String,
        onProgress: (Int) -> Void = { _ in }
    ) throws -> ImportResult {
        let routine = try reader.workouts()
        let exercises = Dictionary(
            uniqueKeysWithValues: try reader.all(SavedExercise.self).map { ($0.id, $0.body) })
        let here = try reader.importedKeys(from: source)
        var result = ImportResult()
        for (index, lift) in lifts.enumerated() {
            // It came in since the preview.
            if here[lift.key]?.contains(ImportMark.hash(lift.content).text) == true { continue }
            var (replaces, since) = (lift.replaces, nil as Moment?)
            if let id = replaces, let old = try reader.lift(id), old.state != .discarded {
                since = try reader.presence(of: [id.text])[id.text]?.since
                try add(.discarded(seen: old.logs), to: id)
                result.touch(old.day)
            } else {
                replaces = nil
            }
            let mark = ImportMark(lift, source: source, batch: batch, replaces: replaces, since: since)
            // Its ID says what is in it, so that the same file on another phone makes the same lift. One that was
            // taken back and is the same comes back. Another one with the same content gets the next number.
            var number = 1
            while true {
                let id = RecordID.made(
                    from: "imported_lift", source, lift.day.text, lift.content, String(number))
                let start = try start(of: lift, id, mark, routine, exercises, tz: tz)
                guard let old = try reader.lift(id) else {
                    try add(lift, start, id: id)
                    result.added[lift.key] = id
                    break
                }
                if old.state == .discarded, old.start.isSame(as: start), try !reader.isEdited(old) {
                    try add(.kept, to: id)
                    result.added[lift.key] = id
                    break
                }
                number += 1
            }
            result.touch(lift.day)
            onProgress(index + 1)
        }
        try settleLifts()
        return result
    }

    /// Takes back everything that was added at once, also what the user changed in it since, and brings back what
    /// it had replaced, unless that was taken back itself. Everything else stays.
    @discardableResult
    public func undoImport(_ batch: RecordID) throws -> ImportResult {
        var result = ImportResult()
        for id in try reader.importedIDs("\(ImportMark.field("batch", "e")) = ?", [batch.text]) {
            guard let lift = try reader.lift(id) else { continue }
            // One that is gone because a later file replaced it is discarded once more. That is how an undo of the
            // later one knows not to bring it back.
            try add(.discarded(seen: lift.logs), to: id)
            guard lift.state != .discarded else { continue }
            result.touch(lift.day)
            var replaced = lift.imported?.replaces
            while let id = replaced, let old = try reader.lift(id), old.state == .discarded {
                if try reader.presence(of: [id.text])[id.text]?.isUndone == true {
                    replaced = old.imported?.replaces
                } else {
                    try add(.kept, to: id)
                    result.touch(old.day)
                    replaced = nil
                }
            }
        }
        try settleLifts()
        return result
    }

    /// Leaves on the list for `peer` only what it needs of the imported lifts. Hundreds of them would keep a watch
    /// busy for nothing.
    public func holdBackImports(from peer: RecordID) throws {
        guard
            try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM unsent WHERE peer_id = ? AND kind = 'lift_event')",
                arguments: [peer.text])!
        else { return }
        let counts = try reader.importsThatCount()
        let others = try reader.importedIDs("1", []).filter { !counts.contains($0.text) }
        // One that was needed before still has to be taken back there, and what was changed in it matters: only
        // those whose start is still on the list are held back.
        try db.execute(
            sql: """
                DELETE FROM unsent WHERE peer_id = :peer AND kind = 'lift_event' AND id IN
                (SELECT e.id FROM json_each(:lifts) t JOIN lift_event e ON e.session_id = t.value
                WHERE e.kind NOT IN ('discarded', 'kept') AND EXISTS (SELECT 1 FROM lift_event s JOIN unsent u
                ON u.id = s.id AND u.kind = 'lift_event' AND u.peer_id = :peer
                WHERE s.session_id = e.session_id AND s.kind = 'started'))
                """, arguments: ["peer": peer.text, "lifts": others.map(\.text).json.text])
    }

    /// Runs `body`, which brings lifts and tracks up to date. Others may need an imported lift after it that was
    /// held back from them until then, and it goes on their lists.
    func sendingImports(_ body: () throws -> Void) throws {
        // Only the phone holds any back. A set in a lift under way changes nothing about the past.
        let isPast =
            try role == .phone
            && (!unsettled.tracks.isEmpty
                || Bool.fetchOne(
                    db,
                    sql: """
                        SELECT EXISTS (SELECT 1 FROM json_each(?) t JOIN lift_event e ON e.session_id = t.value
                        WHERE e.kind IN ('finished', 'discarded'))
                        """, arguments: [unsettled.lifts.map(\.text).json.text])!)
        let before = isPast ? try reader.importsThatCount() : []
        try body()
        guard isPast else { return }
        for lift in try reader.importsThatCount().subtracting(before).sorted() {
            for event in try String.fetchAll(
                db, sql: "SELECT id FROM lift_event WHERE session_id = ? ORDER BY counter, id",
                arguments: [lift])
            {
                if let id = RecordID(event), let record = try reader.record(.liftEvent, id) {
                    try queue(record)
                }
            }
        }
    }

    // MARK: One lift

    private func add(_ what: LiftEvent.What, to lift: RecordID) throws {
        try put(
            LiftEvent(sessionID: lift, counter: try reader.lastCounter(in: lift) + 1, what), id: .new())
    }

    private func add(_ lift: ImportedLift, _ start: LiftStart, id: RecordID) throws {
        var events: [LiftEvent.What] = [.started(start)]
        for (exercise, plan) in zip(lift.exercises, start.exercises) {
            for (set, planned) in zip(exercise.sets, plan.sets) {
                // As something filled in afterwards, because nobody knows when each set was done.
                events.append(
                    .setEdited(
                        LoggedSet(
                            setID: planned.id, reps: set.reps,
                            otherSideReps: plan.exercise.oneSided ? set.reps : nil, weight: set.weight)))
            }
        }
        if let note = lift.note { events.append(.noteChanged(note, exercise: nil)) }
        events += [
            .finished(at: lift.end),
            .detailsChanged(startedAt: lift.start, endedAt: lift.end, day: nil, effort: nil, healthID: nil),
        ]
        for (index, what) in events.enumerated() {
            let event = LiftEvent(sessionID: id, counter: index + 1, what)
            try put(event, id: LiftEvent.importedID(event))
        }
    }

    private func start(
        of lift: ImportedLift, _ id: RecordID, _ mark: ImportMark, _ routine: [NamedWorkout],
        _ exercises: [RecordID: SavedExercise], tz: String
    ) throws -> LiftStart {
        let workout = routine.first { $0.name.folded == lift.workoutName.folded }
        let workoutID =
            workout.flatMap { RecordID($0.workout.id) }
            ?? ImportedLift.workoutID(named: lift.workoutName, from: mark.source)
        let others = routine.flatMap(\.workout.slots)
        var count: [RecordID: Int] = [:]
        let plans = try lift.exercises.map { exercise in
            guard let saved = exercises[exercise.id], !exercise.sets.isEmpty else {
                throw StoreError.refused("no such exercise")
            }
            let own = workout?.workout.slots.filter { $0.exerciseID == exercise.id.text } ?? []
            let slot = own.dropFirst(count[exercise.id, default: 0]).first ?? own.last
            count[exercise.id, default: 0] += 1
            let track =
                try (slot ?? others.first { $0.exerciseID == exercise.id.text }).flatMap {
                    RecordID($0.trackID)
                }
                ?? reader.lastTrack(of: exercise.id) ?? .made(from: "imported_track", exercise.id.text)
            // Not by its place: another phone may know more or fewer of the exercises in the file.
            let place = count[exercise.id]!
            func made(_ parts: String...) -> RecordID {
                .made(
                    from: "imported_part", id.text, exercise.id.text, String(place),
                    parts.joined(separator: " "))
            }
            let reps = exercise.sets[0].reps
            return ExercisePlan(
                id: made("exercise"), name: saved.name, exercise: saved.exercise(exercise.id), trackID: track,
                slot: slot
                    ?? LiftSlot(
                        id: made("slot").text, exerciseID: exercise.id.text, trackID: track.text,
                        target: RepTarget(reps, isSeconds: exercise.isSeconds),
                        scheme: .straight(sets: exercise.sets.count)),
                // Held, so that no version of the app takes it for a session that was made or missed.
                isHeld: true, isLight: false,
                sets: exercise.sets.enumerated().map { place, set in
                    SetPlan(
                        id: made("set", String(place)), role: .work, weight: set.weight, reps: set.reps,
                        aim: set.reps, restSeconds: 0)
                }, core: mark.core(name: exercise.name))
        }
        let unit = lift.exercises.first?.sets.first?.weight.unit ?? .kg
        return LiftStart(
            day: lift.day, tz: tz, workoutID: workoutID, workoutName: workout?.name ?? lift.workoutName,
            plannedSessionID: nil, gymID: nil, gym: Gym(unit: unit, bar: 0, plates: []), mode: .normal,
            departure: nil, minutes: nil, cuts: nil, skipped: nil, settings: nil, exercises: plans)
    }
}

extension LiftStart {
    /// Whatever batch the two came with, and whenever.
    fileprivate func isSame(as other: LiftStart) -> Bool {
        func plain(_ start: LiftStart) -> String {
            guard case .object(var fields) = start.json, case .array(let exercises) = fields["exercises"]
            else {
                return ""
            }
            fields["exercises"] = .array(
                exercises.map { exercise in
                    guard case .object(var plan) = exercise, case .object(var core) = plan["core"],
                        case .object(var mark) = core["imported"]
                    else { return exercise }
                    (mark["batch"], mark["since"]) = (nil, nil)
                    core["imported"] = .object(mark)
                    plan["core"] = .object(core)
                    return .object(plan)
                })
            return JSON.object(fields).text
        }
        return plain(self) == plain(other)
    }
}

extension String {
    /// Only its letters and numbers, to match names from another app.
    public var folded: String {
        String(
            folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter {
                $0.isLetter || $0.isNumber
            })
    }
}
