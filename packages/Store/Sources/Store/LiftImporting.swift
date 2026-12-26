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

    public init(
        key: String, content: String, workoutName: String, day: Day, start: Moment, end: Moment,
        isTimed: Bool, note: String?, exercises: [Exercise], replaces: RecordID?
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

    fileprivate init(_ lift: ImportedLift, source: String, batch: RecordID) {
        self.source = source
        self.batch = batch
        key = lift.key
        content = Self.hash(lift.content)
        isTimed = lift.isTimed
        replaces = lift.replaces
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
    }

    fileprivate func core(name: String) -> JSON {
        .object([
            "imported": .fields([
                "source": source.json, "batch": batch.json, "key": key.json, "content": content.json,
                "timed": isTimed.json, "replaces": replaces?.json, "name": name.json,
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

/// Everything that was added from a file at once.
public struct LiftImport: Hashable, Sendable, Identifiable {
    public let id: RecordID
    public let source: String
    public let at: Moment
    public let lifts: Int
    public let days: ClosedRange<Day>
}

extension LiftSession {
    /// `nil` for a lift of our own.
    public var imported: ImportMark? { start.exercises.first.flatMap { ImportMark(core: $0.core) } }
    /// Only its day is known, so nothing may count hours from its start.
    public var isTimeUnknown: Bool { imported?.isTimed == false }
}

extension Reader {
    /// The lifts from this app's files that are here now, by their key.
    public func importedLifts(from source: String) throws -> [String: LiftSession] {
        try importedIDs("s.state <> 'discarded' AND \(ImportMark.field("source", "e")) = ?", [source])
            .reduce(into: [:]) { result, id in
                guard let lift = try lift(id), let mark = lift.imported else { return }
                result[mark.key] = lift
            }
    }

    /// Every imported lift of some days that is here now, the first one first.
    public func importedLifts(days: ClosedRange<Day>) throws -> [LiftSession] {
        try importedIDs(
            "s.state = 'finished' AND s.day BETWEEN ? AND ?", [days.lowerBound.text, days.upperBound.text]
        ).compactMap(lift)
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

    /// The imported lifts that the next weight or the next workout depends on: the last one on each track before
    /// something of our own, before a copy of the track or before now, and the last one of each workout. Each imported lift starts its
    /// tracks anew, so the ones before these change nothing.
    fileprivate func importsThatCount() throws -> Set<String> {
        let imported = Set(try importedIDs("1", []).map(\.text))
        var result: Set<String> = []
        var last: (track: String, source: String)?
        for row in try Row.fetchAll(
            db, sql: "SELECT track_id, source_id FROM track_state ORDER BY track_id, at, source_id, position")
        {
            let now: (track: String, source: String) = (row["track_id"], row["source_id"])
            if let last, last.track != now.track || !imported.contains(now.source) {
                result.insert(last.source)
            }
            last = now
        }
        if let last { result.insert(last.source) }
        for event in try all(TrackEvent.self) {
            guard case .copied(let source) = event.body.what else { continue }
            let before = try String.fetchOne(
                db,
                sql: """
                    SELECT source_id FROM track_state WHERE track_id = ? AND (at, source_id) < (?, ?)
                    ORDER BY at DESC, source_id DESC LIMIT 1
                    """, arguments: [source.text, event.editedAt.text, event.id.text])
            if let before { result.insert(before) }
        }
        result.formUnion(
            try String.fetchAll(
                db,
                sql: """
                    SELECT id FROM lift_session s WHERE state = 'finished' AND NOT EXISTS
                    (SELECT 1 FROM lift_session n WHERE n.state = 'finished' AND n.workout_id = s.workout_id
                    AND (n.started_at, n.id) > (s.started_at, s.id))
                    """))
        return result.intersection(imported)
    }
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
    /// - Parameter batch: For `undoImport`.
    public func importLifts(_ lifts: [ImportedLift], from source: String, batch: RecordID, tz: String) throws
    {
        let routine = try reader.workouts()
        let exercises = Dictionary(
            uniqueKeysWithValues: try reader.all(SavedExercise.self).map { ($0.id, $0.body) })
        let here = try reader.importedLifts(from: source)
        for lift in lifts {
            let mark = ImportMark(lift, source: source, batch: batch)
            if let old = here[lift.key] {
                guard old.id == lift.replaces else { continue }
                try add(.discarded(seen: old.logs), to: old.id)
            }
            // Its ID says which one it is in the file, so that the same file on another phone makes the same lift.
            // One that was taken back and is the same comes back. A new version of it gets the next number.
            var number = 1
            while true {
                let id = RecordID.made(from: "imported_lift", source, lift.key, String(number))
                let start = try start(of: lift, id, mark, routine, exercises, tz: tz)
                guard let old = try reader.lift(id) else {
                    try add(lift, start, id: id)
                    break
                }
                if old.state == .discarded, old.start.isSame(as: start), try !reader.isEdited(old) {
                    try add(.kept, to: id)
                    break
                }
                number += 1
            }
        }
        try settleLifts()
        try sendImports()
    }

    /// Takes back everything that was added at once, also what the user changed in it since, and brings back what
    /// it had replaced. Everything else stays. Returns the lifts that are gone.
    @discardableResult
    public func undoImport(_ batch: RecordID) throws -> [RecordID] {
        let ids = try reader.importedIDs(
            "s.state <> 'discarded' AND \(ImportMark.field("batch", "e")) = ?", [batch.text])
        for id in ids {
            guard let lift = try reader.lift(id) else { continue }
            try add(.discarded(seen: lift.logs), to: id)
            if let old = lift.imported?.replaces, try reader.lift(old) != nil { try add(.kept, to: old) }
        }
        try settleLifts()
        try sendImports()
        return ids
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
        // One that was needed before still has to be taken back there.
        try db.execute(
            sql: """
                DELETE FROM unsent WHERE peer_id = ? AND kind = 'lift_event' AND id IN
                (SELECT id FROM lift_event WHERE kind NOT IN ('discarded', 'kept')
                AND session_id IN (SELECT value FROM json_each(?)))
                """, arguments: [peer.text, others.json.text])
    }

    /// Others may need a lift now that was held back from them until now.
    private func sendImports() throws {
        for lift in try reader.importsThatCount().sorted() {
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
        let plans = try lift.exercises.enumerated().map { index, exercise in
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
            func made(_ parts: String...) -> RecordID {
                .made(from: "imported_part", id.text, String(index), parts.joined(separator: " "))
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
    /// Whatever batch the two came with.
    fileprivate func isSame(as other: LiftStart) -> Bool {
        func text(_ start: LiftStart) -> String {
            guard let batch = start.exercises.first.flatMap({ ImportMark(core: $0.core)?.batch }) else {
                return ""
            }
            return start.json.text.replacing(batch.text, with: "")
        }
        return text(self) == text(other)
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
