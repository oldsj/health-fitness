import Core
import Foundation

extension SavedGym: WholeBody {}
extension SavedExercise: WholeBody {}

// Each method saves one event, or none if there is nothing to change, and returns the lift as it is now.
// What was done is on disk once `Store.write` returns.
extension Writer {
    // MARK: A lift

    /// Starts a lift with the plan that the user saw. `book` is what the plan was made from, and `gym`
    /// is the ID of its gym. Refused while another lift is under way: offer to go on with it, or to
    /// finish or discard it.
    @discardableResult
    public func startLift(
        _ plan: LiftPlan, from book: LiftBook, gym: RecordID, mode: LiftMode = .normal,
        departure: Departure? = nil, minutes: Int? = nil, plannedSession: RecordID? = nil, day: Day,
        tz: String
    ) throws -> LiftSession {
        guard try reader.liveLift() == nil else { throw StoreError.refused("another lift is under way") }
        guard let workout = book.workout(plan.workoutID), let workoutID = RecordID(workout.id),
            let name = try reader.workouts().first(where: { $0.workout.id == workout.id })?.name
        else { throw StoreError.refused("no such workout") }
        let exercises = try plan.exercises.map { planned in
            guard let exercise = book.exercises[planned.exerciseID], let id = RecordID(exercise.id),
                let saved = try reader.find(SavedExercise.self, id)?.body,
                let track = RecordID(planned.trackID),
                let slot = workout.slots.first(where: { $0.id == planned.slotID })
            else { throw StoreError.refused("no such exercise") }
            return ExercisePlan(
                id: .new(), name: saved.name, exercise: exercise, trackID: track, slot: slot,
                isHeld: planned.isHeld, isLight: planned.notes.contains(.light),
                sets: (planned.warmUps + planned.sets).map {
                    SetPlan(
                        id: .new(), role: $0.role, weight: $0.weight, reps: $0.reps, aim: $0.aim,
                        restSeconds: $0.restBefore)
                },
                core: try JSON(encoding: planned))
        }
        guard !exercises.isEmpty else { throw StoreError.refused("nothing to lift") }
        let start = LiftStart(
            day: day, tz: tz, workoutID: workoutID, workoutName: name, plannedSessionID: plannedSession,
            gymID: gym, gym: book.gym.only(for: Set(plan.exercises.map(\.exerciseID))), mode: mode,
            departure: departure, minutes: minutes,
            cuts: plan.cuts.isEmpty ? nil : try JSON(encoding: plan.cuts),
            skipped: plan.skipped.isEmpty ? nil : try JSON(encoding: plan.skipped),
            settings: book.config == LiftConfig() ? nil : try JSON(encoding: book.config),
            exercises: exercises)
        return try log(.new(), [.started(start)])
    }

    /// Logs a set, or corrects one that is done. Without a weight it's the one shown.
    ///
    /// The result says what comes next: `current` and `rest`. After a top set, the back-off sets that
    /// are still open have their new weight. In a lift that is over, this fills in or corrects a set
    /// without moving its end.
    @discardableResult
    public func logSet(
        _ set: RecordID, in lift: RecordID, reps: Int, otherSideReps: Int? = nil, weight: Weight? = nil,
        effort: Double? = nil
    ) throws -> LiftSession {
        let (session, exercise, index) = try find(set, in: lift)
        let old = exercise.sets[index]
        let weight = weight ?? old.weight
        try check(weight, for: exercise)
        let otherSideReps = otherSideReps ?? old.result?.otherSideReps
        let lifted = LiftSetResult(
            old.role, planned: old.plan.weight, weight: weight, reps: reps, otherSideReps: otherSideReps)
        let isNow = old.state != .done && session.state == .live
        let new = LoggedSet(
            setID: set, reps: reps, otherSideReps: otherSideReps, weight: weight,
            effort: effort ?? old.result?.effort,
            restSeconds: isNow
                ? session.restSeconds(after: index, lifted, in: exercise) : old.result?.restSeconds,
            backoffWeight: old.role == .top ? session.backoffWeight(after: lifted, in: exercise) : nil)
        // A second tap on the same set changes nothing.
        if old.state == .done, new == old.result?.with(doneAt: nil) { return session }
        return try log(lift, [isNow ? .setLogged(new) : .setEdited(new)])
    }

    /// Undo: takes back what `shown` says about a set, done or dropped, and opens it again. If the other
    /// device logged it too and the user hasn't seen that, the set stays done.
    @discardableResult
    public func reopenSet(_ shown: LiftSession.Set, in lift: RecordID) throws -> LiftSession {
        let (session, exercise, index) = try find(shown.id, in: lift)
        guard exercise.sets[index].state != .open else { return session }
        return try log(lift, [.setReopened(shown.id, undoes: shown.logs)])
    }

    /// Changes the weight of an open set and of the ones after it with the same role. Back-off sets
    /// follow a changed top set. Sets that are done, or that the user changed, keep theirs.
    @discardableResult
    public func changeWeight(of set: RecordID, to weight: Weight, in lift: RecordID) throws -> LiftSession {
        let (session, exercise, index) = try find(set, in: lift)
        let first = exercise.sets[index]
        guard first.state == .open else { throw StoreError.refused("the set isn't open") }
        try check(weight, for: exercise)
        let same =
            switch first.role {
            case .work, .backoff:
                exercise.sets[index...].filter { $0.role == first.role && $0.state == .open }.map(\.id)
            case .warmup, .top, .ramp: [set]
            }
        let lifted = LiftSetResult(
            .top, planned: weight, weight: weight, reps: first.plan.reps, otherSideReps: first.plan.reps)
        let backoffs = first.role == .top ? session.backoffWeight(after: lifted, in: exercise) : nil
        return try log(lift, [.weightChanged(same, to: weight, backoffs: backoffs)])
    }

    /// Skips an exercise, or stops it early if a set of it is done. Its weight stays for next time.
    /// Pain also keeps it from counting as skipped or missed.
    @discardableResult
    public func skipExercise(
        _ exercise: RecordID, in lift: RecordID, because reason: LiftEvent.Reason? = nil
    ) throws -> LiftSession {
        let session = try find(lift)
        guard let exercise = session.exercises.first(where: { $0.id == exercise }) else {
            throw StoreError.refused("no such exercise")
        }
        guard exercise.sets.contains(where: { $0.state == .done }) else {
            return try log(lift, [.exerciseSkipped(exercise.id, reason)])
        }
        let open = exercise.openSets.map(\.id)
        return open.isEmpty ? session : try log(lift, [.setsDropped(open, reason)])
    }

    /// Takes back `skipExercise`. Sets that were dropped are open again.
    @discardableResult
    public func resumeExercise(_ exercise: RecordID, in lift: RecordID) throws -> LiftSession {
        guard let exercise = try find(lift).exercises.first(where: { $0.id == exercise }) else {
            throw StoreError.refused("no such exercise")
        }
        var events: [LiftEvent.What] = exercise.isSkipped ? [.exerciseResumed(exercise.id)] : []
        for set in exercise.sets where set.state == .dropped {
            events.append(.setReopened(set.id, undoes: []))
        }
        return try log(lift, events)
    }

    /// Leaves out sets that are open. To the rules that is "fewer sets", not a miss.
    @discardableResult
    public func dropSets(
        _ sets: [RecordID], in lift: RecordID, because reason: LiftEvent.Reason? = nil
    ) throws -> LiftSession {
        let session = try find(lift)
        let open = sets.filter { set in session.exercises.contains { $0.openSets.contains { $0.id == set } } }
        return open.isEmpty ? session : try log(lift, [.setsDropped(open, reason)])
    }

    /// Adds a set like the last one of the exercise. It isn't part of the plan, so it can't be missed.
    @discardableResult
    public func addSet(to exercise: RecordID, in lift: RecordID) throws -> LiftSession {
        guard let exercise = try find(lift).exercises.first(where: { $0.id == exercise }),
            let last = exercise.sets.last
        else { throw StoreError.refused("no such exercise") }
        let set = SetPlan(
            id: .new(), role: last.role == .top ? .work : last.role, weight: last.weight,
            reps: last.plan.reps, aim: last.plan.reps, restSeconds: last.plan.restSeconds)
        return try log(lift, [.setAdded(set, exercise: exercise.id)])
    }

    /// A note on the lift, or on one exercise of it. An empty one removes it.
    @discardableResult
    public func saveNote(_ note: String, on exercise: RecordID? = nil, in lift: RecordID) throws
        -> LiftSession
    {
        let session = try find(lift)
        let old = exercise.map { id in session.exercises.first { $0.id == id }?.note } ?? session.note
        return note == old ?? "" ? session : try log(lift, [.noteChanged(note, exercise: exercise)])
    }

    /// Ends a lift, now or at an earlier time, such as `lastActivity` for one the user forgot. Then
    /// `Reader.results` says what it changed.
    @discardableResult
    public func finishLift(_ lift: RecordID, at time: Date? = nil) throws -> LiftSession {
        let session = try find(lift)
        guard session.state == .live else { return session }
        return try log(lift, [.finished(at: time.map { Moment($0) } ?? now)])
    }

    /// Goes on with a finished lift.
    @discardableResult
    public func resumeLift(_ lift: RecordID) throws -> LiftSession {
        let session = try find(lift)
        guard session.state == .finished else { return session }
        guard try reader.liveLift() == nil else { throw StoreError.refused("another lift is under way") }
        return try log(lift, [.resumed])
    }

    /// Changes what is known of a lift, during it or years later. `healthID` is its workout in Health.
    @discardableResult
    public func editLift(
        _ lift: RecordID, startedAt: Date? = nil, endedAt: Date? = nil, effort: Double? = nil,
        healthID: RecordID? = nil
    ) throws -> LiftSession {
        let session = try find(lift)
        let start = startedAt.map { Moment($0) }
        let end = endedAt.map { Moment($0) }
        if let last = end ?? session.endedAt, last < start ?? session.startedAt {
            throw StoreError.refused("it ends before it starts")
        }
        guard end == nil || session.state == .finished else { throw StoreError.refused("it isn't over") }
        return try log(
            lift, [.detailsChanged(startedAt: start, endedAt: end, effort: effort, healthID: healthID)])
    }

    /// Discards a lift as it was shown. Sets that the user didn't see there aren't lost: then the lift
    /// stays, and `asksAboutDiscard` says to ask.
    @discardableResult
    public func discardLift(_ shown: LiftSession) throws -> LiftSession {
        // One without a set that this one hid would come up in its place.
        for twin in try reader.twins(of: shown.id) {
            if let twin = try reader.lift(twin), !twin.hasSets { try log(twin.id, [.discarded(seen: [])]) }
        }
        return try log(shown.id, [.discarded(seen: shown.logs)])
    }

    /// Takes back `discardLift`, or answers `asksAboutDiscard` with "Keep it".
    @discardableResult
    public func keepLift(_ lift: RecordID) throws -> LiftSession {
        _ = try find(lift, orDiscarded: true)
        return try log(lift, [.kept])
    }

    /// Puts two lifts together, from `Reader.liftsToMerge`. The sets of `second` go into open sets of
    /// `first`, or become added sets. Then `second` is discarded. All of its sets stay in the log.
    @discardableResult
    public func mergeLift(_ second: LiftSession, into first: LiftSession) throws -> LiftSession {
        guard second.id != first.id, second.state != .discarded, first.state != .discarded,
            second.fits(into: first)
        else { throw StoreError.refused("these lifts don't fit together") }
        var events: [(RecordID, LiftEvent.What)] = []
        // Two devices that both do this make the same events.
        func id(_ name: String, _ part: RecordID) -> RecordID {
            .made(from: "merged_lift", name, first.id.text, part.text)
        }
        for exercise in second.exercises {
            guard let target = first.exercises.first(where: { exercise.isSame(as: $0) }) else { continue }
            var open = target.sets.filter { $0.state == .open }
            for set in exercise.sets {
                guard var done = set.result else { continue }
                let place: RecordID
                if let index = open.firstIndex(where: { $0.role == set.role }) {
                    place = open.remove(at: index).id
                } else {
                    place = id("set", set.id)
                    let plan = SetPlan(
                        id: place, role: set.role, weight: set.plan.weight, reps: set.plan.reps,
                        aim: set.plan.aim, restSeconds: set.plan.restSeconds)
                    events.append((id("added", set.id), .setAdded(plan, exercise: target.id)))
                }
                done = done.with(setID: place, doneAt: set.loggedAt)
                events.append(
                    (id("logged", set.id), set.loggedAt == nil ? .setEdited(done) : .setLogged(done)))
            }
            if let note = exercise.note, note != target.note {
                let both = [target.note, note].compactMap(\.self).joined(separator: "\n")
                events.append((id("note", exercise.id), .noteChanged(both, exercise: target.id)))
            }
        }
        if let note = second.note, note != first.note {
            let both = [first.note, note].compactMap(\.self).joined(separator: "\n")
            events.append((id("note", second.id), .noteChanged(both, exercise: nil)))
        }
        if first.effort == nil, let effort = second.effort {
            events.append(
                (
                    id("effort", second.id),
                    .detailsChanged(startedAt: nil, endedAt: nil, effort: effort, healthID: nil)
                ))
        }
        if first.state == .finished, second.state == .live {
            events.append((id("resumed", second.id), .resumed))
        }
        try add(events, to: first.id)
        try log(second.id, [.discarded(seen: second.logs)])
        return try find(first.id)
    }

    /// Only a bodyweight exercise can have less than nothing: the help that it gets.
    private func check(_ weight: Weight?, for exercise: LiftSession.Exercise) throws {
        guard let weight, weight.milli < 0, exercise.plan.exercise.equipment != .added else { return }
        throw StoreError.refused("weight")
    }

    private func find(_ lift: RecordID, orDiscarded: Bool = false) throws -> LiftSession {
        guard let session = try settled[lift] ?? reader.lift(lift), orDiscarded || session.state != .discarded
        else {
            throw StoreError.refused("no such lift")
        }
        return session
    }

    private func find(_ set: RecordID, in lift: RecordID) throws -> (LiftSession, LiftSession.Exercise, Int) {
        let session = try find(lift)
        guard let (exercise, index) = session.place(of: set) else { throw StoreError.refused("no such set") }
        return (session, session.exercises[exercise], index)
    }

    @discardableResult
    private func log(_ lift: RecordID, _ events: [LiftEvent.What]) throws -> LiftSession {
        try add(events.map { (.new(), $0) }, to: lift)
        return try find(lift, orDiscarded: true)
    }

    private func add(_ events: [(RecordID, LiftEvent.What)], to lift: RecordID) throws {
        var counter = try reader.lastCounter(in: lift)
        for (id, event) in events {
            counter += 1
            try put(LiftEvent(sessionID: lift, counter: counter, event), id: id)
        }
        try settleLifts()
    }

    // MARK: Workouts and weights

    /// Saves the user's workouts as a new version, unless nothing changed, and returns them as saved.
    /// Lifts that were already done stay as they are.
    ///
    /// Keep the IDs of a workout and its slots when changing them. The track of each slot is decided
    /// here, whatever is in it: slots that share a weight get one track, and slots that no longer do go
    /// on from the same weight.
    /// If two weights become one, `keeping` has the track that stays (`Reader.trackChoices`).
    @discardableResult
    public func saveRoutine(
        _ workouts: [NamedWorkout], keeping: Set<RecordID> = []
    ) throws -> [NamedWorkout] {
        let ids = workouts.map(\.workout.id) + workouts.flatMap { $0.workout.slots.map(\.id) }
        guard Set(ids).count == ids.count else { throw StoreError.refused("the same ID twice") }
        var tracks: [String: RecordID] = [:]
        var taken: Set<RecordID> = []
        for group in try reader.trackGroups(for: workouts) {
            var old = group.old
            if old.count > 1 { old.removeAll { !keeping.contains($0) } }
            guard old.count == min(1, group.old.count) else {
                throw StoreError.refused("which weight to keep")
            }
            var track = old.first ?? group.unused ?? .new()
            if !taken.insert(track).inserted {
                let source = track
                track = .new()
                taken.insert(track)
                if try reader.track(source) != nil { try addTrackEvent(track, .copied(from: source)) }
            }
            for slot in group.slots { tracks[slot] = track }
        }
        let saved = workouts.map { workout in
            var workout = workout
            for index in workout.workout.slots.indices {
                workout.workout.slots[index].trackID = tracks[workout.workout.slots[index].id]!.text
            }
            return workout
        }
        let all = try reader.all(RoutineVersion.self)
        if let current = try reader.routine(), current.body.workouts == saved { return saved }
        let version = RoutineVersion(number: (all.map(\.body.number).max() ?? 0) + 1, workouts: saved)
        try put(version, id: .new(), laterThan: all.map(\.editedAt))
        try settleLifts()
        return saved
    }

    /// The user picks the next weight of a track, between lifts.
    public func setWeight(_ weight: Weight, track: RecordID) throws {
        try addTrackEvent(track, .weightSet(weight))
        try settleLifts()
    }

    /// The user takes the offer to make back-off sets as heavy as they used to be.
    public func useUsualBackoffDrop(track: RecordID) throws {
        try addTrackEvent(track, .usualBackoffDrop)
        try settleLifts()
    }

    /// Later than all that is known of the track, so it comes after it.
    private func addTrackEvent(_ track: RecordID, _ what: TrackEvent.What) throws {
        let last = try reader.lastChange(of: track).flatMap { Moment($0) }
        try put(TrackEvent(trackID: track, what), id: .new(), laterThan: last.map { [$0] } ?? [])
    }
}

extension JSON {
    init(encoding value: some Encodable) throws { self = try JSON(parsing: JSONEncoder().encode(value)) }
}

extension LoggedSet {
    func with(setID: RecordID? = nil, doneAt: Moment?) -> LoggedSet {
        LoggedSet(
            setID: setID ?? self.setID, reps: reps, otherSideReps: otherSideReps, weight: weight,
            effort: effort, restSeconds: restSeconds, backoffWeight: backoffWeight, doneAt: doneAt)
    }
}

extension LiftSession.Exercise {
    func isSame(as other: Self) -> Bool {
        plan.slot.id == other.plan.slot.id && plan.exercise.id == other.plan.exercise.id
    }
}

extension LiftSession {
    /// Every log and edit in it that nobody took back.
    var logs: [RecordID] { exercises.flatMap(\.sets).flatMap(\.logs) }

    /// Whether each exercise that was done here is also in `other`.
    func fits(into other: LiftSession) -> Bool {
        exercises.allSatisfy { exercise in
            !exercise.sets.contains { $0.state == .done }
                || other.exercises.contains { exercise.isSame(as: $0) }
        }
    }

    /// Seconds to rest after the set at `index`.
    fileprivate func restSeconds(after index: Int, _ lifted: LiftSetResult, in exercise: Exercise) -> Int {
        let sets = exercise.sets
        guard
            let next = sets[(index + 1)...].first(where: { $0.state == .open })
                ?? sets.first(where: { $0.state == .open && $0.id != sets[index].id && $0.role != .warmup })
        else { return 0 }
        guard let plan = exercise.plan.planned else { return next.plan.restSeconds }
        let planned = plan.warmUps + plan.sets
        // An added set rests like the last one.
        let place = min(sets.firstIndex { $0.id == next.id }!, planned.count - 1)
        let reps = lifted.counted(oneSided: exercise.plan.exercise.oneSided) ?? sets[index].plan.reps
        return book.rest(
            before: planned[place], missed: lifted.role != .warmup && reps < sets[index].plan.reps,
            exerciseID: exercise.plan.exercise.id)
    }

    /// What the open back-off sets go to after this top set.
    fileprivate func backoffWeight(after top: LiftSetResult, in exercise: Exercise) -> Weight? {
        exercise.plan.planned.flatMap { book.backoffWeight(after: top, in: $0) }
    }
}
