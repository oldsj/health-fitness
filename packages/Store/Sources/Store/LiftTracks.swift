import Core
import Foundation
import GRDB

/// Slots that move one weight, before their tracks are decided.
struct TrackGroup {
    let exercise: RecordID
    var slots: [String]
    /// The tracks they had until now that hold a weight, each once.
    var old: [RecordID] = []
    /// One to go on with if there is no old one.
    var unused: RecordID?
}

extension Reader {
    /// Which slots of these workouts share a track, by the scope of each exercise.
    func trackGroups(for workouts: [NamedWorkout]) throws -> [TrackGroup] {
        let before = Dictionary(
            try self.workouts().flatMap { $0.workout.slots.map { ($0.id, $0) } }, uniquingKeysWith: { $1 })
        var groups: [(first: LiftSlot, group: TrackGroup)] = []
        for slot in workouts.flatMap(\.workout.slots) {
            guard let exercise = RecordID(slot.exerciseID), let saved = try find(SavedExercise.self, exercise)
            else { throw StoreError.refused("no such exercise") }
            let same = groups.firstIndex { $0.first.sharesTrack(with: slot, scope: saved.body.trackScope) }
            let index = same ?? groups.count
            if same == nil { groups.append((slot, TrackGroup(exercise: exercise, slots: []))) }
            groups[index].group.slots.append(slot.id)
            guard let old = before[slot.id], old.exerciseID == slot.exerciseID,
                let track = RecordID(old.trackID)
            else { continue }
            if try self.track(track) == nil {
                groups[index].group.unused = groups[index].group.unused ?? track
            } else if !groups[index].group.old.contains(track) {
                groups[index].group.old.append(track)
            }
        }
        // An exercise that comes back goes on with its last track, unless that one is in use.
        var used = Set(groups.flatMap { $0.group.old + [$0.group.unused].compactMap(\.self) })
        for index in groups.indices where groups[index].group.old.isEmpty && groups[index].group.unused == nil
        {
            if let last = try lastTrack(of: groups[index].group.exercise), used.insert(last).inserted {
                groups[index].group.unused = last
            }
        }
        return groups.map(\.group)
    }

    /// The track that an exercise was last lifted on.
    func lastTrack(of exercise: RecordID) throws -> RecordID? {
        try String.fetchOne(
            db,
            sql: """
                SELECT e.track_id FROM session_exercise e JOIN lift_session s ON s.id = e.session_id
                WHERE e.exercise_id = ? AND EXISTS (SELECT 1 FROM track_state WHERE track_id = e.track_id)
                ORDER BY s.started_at DESC, s.id DESC
                """, arguments: [exercise.text]
        ).flatMap(RecordID.init)
    }

    /// When a track last changed.
    func lastChange(of track: RecordID) throws -> String? {
        try String.fetchOne(
            db, sql: "SELECT MAX(at) FROM track_state WHERE track_id = ?", arguments: [track.text])
    }

    /// Of all starts of a lift.
    func lastCounter(in lift: RecordID) throws -> Int {
        let starts = try liftFacts().starts(of: lift)
        return try Int.fetchOne(
            db,
            sql: """
                SELECT MAX(counter) FROM lift_event
                WHERE session_id IN (\(databaseQuestionMarks(count: starts.count)))
                """, arguments: StatementArguments(starts.map(\.text))) ?? 0
    }
}

// The tables that are worked out from events. Records with the same events give the same rows, whatever
// order they came in.
extension Writer {
    /// Brings the rows of the lifts and tracks that changed up to date.
    func settleLifts() throws {
        if !unsettled.isEmpty { try sendingImports(settle) }
    }

    private func settle() throws {
        var from: TrackPlace?
        var tracks: Set<RecordID> = []
        func start(at place: TrackPlace, _ changed: some Sequence<RecordID>) {
            from = min(from ?? place, place)
            tracks.formUnion(changed)
        }
        let facts = try reader.liftFacts()
        // The rows are those of the first start. There are none of the others.
        for starts in Set(unsettled.lifts.map(facts.starts)) {
            for id in starts {
                let judged = try Row.fetchAll(
                    db, sql: "SELECT track_id, at FROM track_state WHERE source_id = ?", arguments: [id.text])
                for row in judged {
                    start(at: TrackPlace(at: row["at"], source: id.text), [RecordID(row["track_id"])!])
                }
            }
            // Its first event is still on its way.
            guard let lift = try starts.first.flatMap({ try reader.lift($0, facts) }) else { continue }
            for id in starts { settled[id] = lift }
            try saveRows(of: lift, starts)
            if lift.results != nil { start(at: lift.trackPlace, lift.exercises.map(\.plan.trackID)) }
        }
        for (track, place) in unsettled.tracks { start(at: place, [track]) }
        unsettled = Unsettled()
        if let from { try rebuild(tracks, from: from) }
    }

    /// Works out tracks again from one place in their history.
    private func rebuild(_ changed: Set<RecordID>, from start: TrackPlace) throws {
        let events = try reader.all(TrackEvent.self)
        var tracks = changed
        // What was copied from a track that changes, changes too.
        var count = 0
        while count < tracks.count {
            count = tracks.count
            for event in events {
                if case .copied(let source) = event.body.what, tracks.contains(source) {
                    tracks.insert(event.body.trackID)
                }
            }
        }
        // A change can make an imported lift from before it count, or no longer.
        let imports = try reader.importsThatMove(tracks, events)
        let judged = try reader.importsThatMoved(tracks)
        let start = tracks.reduce(start) { start, track in
            let changed = imports[track, default: []].symmetricDifference(judged[track, default: []])
            return min(start, changed.min() ?? start)
        }
        for track in tracks {
            try db.execute(
                sql: "DELETE FROM track_state WHERE track_id = ? AND (at, source_id) >= (?, ?)",
                arguments: [track.text, start.at, start.source])
        }

        enum Source {
            case lift(RecordID)
            case event(TrackEvent)
        }
        var sources: [(place: TrackPlace, source: Source)] = events.compactMap { event in
            guard tracks.contains(event.body.trackID) else { return nil }
            return (TrackPlace(at: event.editedAt.text, source: event.id.text), .event(event.body))
        }
        let lifts = try Row.fetchAll(
            db,
            sql: """
                SELECT s.id, s.started_at, e.track_id FROM lift_session s
                JOIN session_exercise e ON e.session_id = s.id
                WHERE s.state = 'finished' AND (s.started_at, s.id) >= (?, ?)
                """, arguments: [start.at, start.source])
        var seen: Set<RecordID> = []
        for row in lifts {
            guard let id = RecordID(row["id"]), let track = RecordID(row["track_id"]), tracks.contains(track),
                seen.insert(id).inserted
            else { continue }
            sources.append((TrackPlace(at: row["started_at"], source: id.text), .lift(id)))
        }

        for (place, source) in sources.sorted(by: { $0.place < $1.place }) where place >= start {
            switch source {
            case .event(let event):
                var track = try reader.track(event.trackID, before: place) ?? LiftTrack()
                switch event.what {
                case .weightSet(let weight):
                    track.set(weight, on: Moment(place.at).flatMap { Day($0, in: "UTC") }?.date)
                case .usualBackoffDrop: track.resetBackoffDrop()
                case .copied(let source): track = try reader.track(source, before: place) ?? track
                }
                try save(track, of: event.trackID, at: place, position: 0)
            case .lift(let id):
                guard let lift = try reader.lift(id), let results = lift.results else { continue }
                if lift.imported != nil {
                    // The same exercise can be in it twice.
                    let sets = Dictionary(grouping: lift.exercises.indices) {
                        lift.exercises[$0].plan.trackID
                    }
                    .mapValues { $0.flatMap { results[$0].sets } }
                    for (index, exercise) in lift.exercises.enumerated() {
                        let id = exercise.plan.trackID
                        guard imports[id]?.contains(place) == true else { continue }
                        try save(
                            LiftTrack(imported: sets[id]!, on: lift.day.date), of: id, at: place,
                            position: index,
                            outcome: .held)
                    }
                    continue
                }
                var book = lift.book
                for (index, exercise) in lift.exercises.enumerated()
                where tracks.contains(exercise.plan.trackID) {
                    let id = exercise.plan.trackID
                    if book.tracks[id.text] == nil {
                        book.tracks[id.text] = try reader.track(id, before: place)
                    }
                    guard
                        let update = book.record(
                            results[index], slot: exercise.plan.slot, exerciseID: exercise.plan.exercise.id,
                            trackID: id.text, on: lift.day.date)
                    else { continue }
                    try save(
                        update.track, of: id, at: place, position: index, outcome: update.outcome,
                        suggestions: update.suggestions)
                }
            }
        }
    }

    private func save(
        _ track: LiftTrack, of id: RecordID, at place: TrackPlace, position: Int, outcome: LiftOutcome? = nil,
        suggestions: [LiftSuggestion] = []
    ) throws {
        try db.execute(
            sql: "INSERT INTO track_state VALUES (?, ?, ?, ?, ?, ?, ?)",
            arguments: [
                id.text, place.at, place.source, position, try JSON(encoding: track).text, outcome?.rawValue,
                outcome == nil ? nil : try JSON(encoding: suggestions).text,
            ])
    }

    private func saveRows(of lift: LiftSession, _ starts: Set<RecordID>) throws {
        for (table, key) in [
            ("lift_session", "id"), ("session_exercise", "session_id"), ("lift_set", "session_id"),
        ] {
            for id in starts {
                try db.cachedStatement(sql: "DELETE FROM \(table) WHERE \(key) = ?").execute(arguments: [
                    id.text
                ])
            }
        }
        let start = lift.start
        try db.cachedStatement(
            sql: "INSERT INTO lift_session VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
        ).execute(arguments: [
            lift.id.text, lift.startedAt.text, lift.endedAt?.text, lift.day.text, lift.deviceID.text,
            lift.state.rawValue, lift.asksAboutDiscard, start.plannedSessionID?.text, start.workoutID.text,
            start.workoutName, start.gymID?.text, start.mode.rawValue, start.departure?.json.text,
            lift.plannedSets, lift.doneSets, lift.exercises.flatMap(\.sets).count { $0.state == .done },
        ])
        for (place, exercise) in lift.exercises.enumerated() {
            try db.cachedStatement(sql: "INSERT INTO session_exercise VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)")
                .execute(arguments: [
                    lift.id.text, place, exercise.id.text, exercise.plan.exercise.id,
                    exercise.plan.trackID.text, exercise.isSkipped ? "skipped" : "active",
                    exercise.reason?.rawValue, exercise.plan.slot.target.isSeconds, exercise.plan.isLight,
                ])
            for (index, set) in exercise.sets.enumerated() {
                let lifted = set.result?.weight
                try db.cachedStatement(
                    sql: "INSERT INTO lift_set VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
                ).execute(arguments: [
                    lift.id.text, place, index, set.id.text, set.role.rawValue, set.state.rawValue,
                    set.reason?.rawValue, set.plan.weight?.milli, set.plan.weight?.unit.rawValue,
                    lifted?.milli,
                    lifted?.unit.rawValue, set.result?.reps, set.result?.otherSideReps, set.result?.effort,
                    set.loggedAt?.text,
                ])
            }
        }
    }
}

extension LiftSession {
    fileprivate var trackPlace: TrackPlace { TrackPlace(at: startedAt.text, source: id.text) }
}

/// Lifts and tracks whose events changed since their rows were worked out.
struct Unsettled {
    var lifts: Set<RecordID> = []
    /// With the earliest change.
    var tracks: [RecordID: TrackPlace] = [:]
    var isEmpty: Bool { lifts.isEmpty && tracks.isEmpty }

    mutating func add(_ record: Record) throws {
        guard let json = record.body else { return }
        switch record.kind {
        case .liftEvent: lifts.insert(try LiftEvent.read(json).sessionID)
        case .answer: lifts.formUnion(LiftFacts.lifts(changedBy: try Answer.read(json)))
        case .trackEvent:
            let place = TrackPlace(at: record.editedAt.text, source: record.id.text)
            let track = try TrackEvent.read(json).trackID
            tracks[track] = min(tracks[track] ?? place, place)
            if case .copied(let source) = try TrackEvent.read(json).what {
                tracks[source] = min(tracks[source] ?? place, place)
            }
        default: break
        }
    }
}
