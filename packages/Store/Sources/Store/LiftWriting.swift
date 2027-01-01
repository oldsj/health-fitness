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
        let id = RecordID.new()
        try add([.started(start)], to: [id])
        return try find(id)
    }

    /// Logs a set, or corrects one that is done. Without a weight it's the one shown.
    ///
    /// - Parameter isTap: The user has just done it, and the screen showed it as the next one. Then it is always a log,
    ///   also if the lift is over or the set is done by now: the other device's log may be of another set.
    ///
    /// The result says what comes next: `current` and `rest`. After a top set, the back-off sets that
    /// are still open have their new weight. In a lift that is over, this fills in or corrects a set
    /// without moving its end. In one that the other device discarded, it's still saved, and then
    /// `asksAboutDiscard` says to ask.
    @discardableResult
    public func logSet(
        _ set: RecordID, in lift: RecordID, reps: Int, otherSideReps: Int? = nil, weight: Weight? = nil,
        effort: Double? = nil, isTap: Bool = false
    ) throws -> LiftSession {
        let (session, exercise, index) = try find(set, in: lift, orDiscarded: true)
        let set = session.known(set)
        var old = exercise.sets[index]
        if isTap, old.state == .done {
            old = LiftSession.Set(plan: old.plan, isAdded: old.isAdded)
            old.weight = exercise.sets[index].weight
        }
        let weight = weight ?? old.weight
        try check(weight, for: exercise)
        let otherSideReps = otherSideReps ?? old.result?.otherSideReps
        let lifted = LiftSetResult(
            old.role, planned: old.plan.weight, weight: weight, reps: reps, otherSideReps: otherSideReps)
        let isNow = isTap || old.state != .done && session.endedAt == nil
        let new = LoggedSet(
            setID: set, reps: reps, otherSideReps: otherSideReps, weight: weight,
            effort: effort ?? old.result?.effort,
            restSeconds: isNow
                ? session.restSeconds(after: index, lifted, in: exercise) : old.result?.restSeconds,
            backoffWeight: old.role == .top ? session.backoffWeight(after: lifted, in: exercise) : nil)
        // A second tap on the same set changes nothing.
        if old.state == .done, new == old.result?.with(doneAt: nil) { return session }
        // A correction says which log it is about.
        return try log(session, [isNow ? .setLogged(new) : .setEdited(new.with(doneAt: old.loggedAt))])
    }

    /// Undo: takes back what `shown` says about a set, done or dropped, and opens it again. If the other
    /// device logged it too and the user hasn't seen that, the set stays done.
    ///
    /// - Parameter isLastTap: Only the last tap. If both devices logged the set and nobody has said whether that is one set,
    ///   it stays done by the other tap.
    @discardableResult
    public func reopenSet(
        _ shown: LiftSession.Set, in lift: RecordID, isLastTap: Bool = false
    ) throws -> LiftSession {
        let (session, exercise, index) = try find(shown.id, in: lift)
        guard exercise.sets[index].state != .open else { return session }
        var undoes = shown.state == .done ? shown.logs : shown.drops
        let last = session.unsure.compactMap { pair in
            let taps = [pair.first.id, pair.second.id].compactMap(undoes.firstIndex)
            return taps.count == 2 ? taps.max() : nil
        }.max()
        // With what corrected it.
        if isLastTap, let last { undoes.removeFirst(last) }
        // An empty list would be from an older version, and end every stop.
        guard !undoes.isEmpty else { return session }
        return try log(session, [.setReopened(session.known(shown.id), undoes: undoes)])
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
            case .warmup, .top, .ramp: [first.id]
            }
        let lifted = LiftSetResult(
            .top, planned: weight, weight: weight, reps: first.plan.reps, otherSideReps: first.plan.reps)
        let backoffs = first.role == .top ? session.backoffWeight(after: lifted, in: exercise) : nil
        return try log(session, [.weightChanged(same, to: weight, backoffs: backoffs)])
    }

    /// Skips an exercise, or stops it early if a set of it is done. Its weight stays for next time.
    /// Pain also keeps it from counting as skipped or missed.
    @discardableResult
    public func skipExercise(
        _ exercise: RecordID, in lift: RecordID, because reason: LiftEvent.Reason? = nil
    ) throws -> LiftSession {
        let (session, exercise) = try find(exercise, in: lift)
        guard exercise.sets.contains(where: { $0.state == .done }) else {
            return try log(session, [.exerciseSkipped(exercise.id, reason)])
        }
        let open = exercise.openSets.map(\.id)
        if open.isEmpty {
            // Nothing is left to drop, but pain still has to keep the weight from going up.
            guard reason == .pain, exercise.reason != .pain else { return session }
            return try log(session, [.exerciseSkipped(exercise.id, reason)])
        }
        return try log(session, [.setsDropped(open, reason)])
    }

    /// Takes back `skipExercise`. Sets that were dropped are open again. Only the skips and stops that `shown` has end: one
    /// for pain that came in since, or comes later, stays.
    @discardableResult
    public func resumeExercise(_ shown: LiftSession.Exercise, in lift: RecordID) throws -> LiftSession {
        let (session, _) = try find(shown.id, in: lift)
        guard
            shown.isSkipped || shown.reason == .pain || shown.sets.contains(where: { $0.state == .dropped })
        else { return session }
        let events = shown.sets.enumerated().compactMap { index, set -> LiftEvent.What? in
            let undoes = (index == 0 ? shown.skips : []) + set.drops
            return undoes.isEmpty ? nil : .setReopened(session.known(set.id), undoes: undoes)
        }
        return try log(session, events)
    }

    /// Leaves out sets that are open. To the rules that is "fewer sets", not a miss.
    @discardableResult
    public func dropSets(
        _ sets: [RecordID], in lift: RecordID, because reason: LiftEvent.Reason? = nil
    ) throws -> LiftSession {
        let session = try find(lift)
        let open = sets.map(session.known).filter { set in
            session.exercises.contains { $0.openSets.contains { $0.id == set } }
        }
        return open.isEmpty ? session : try log(session, [.setsDropped(open, reason)])
    }

    /// Adds a set like the last one of the exercise. It isn't part of the plan, so it can't be missed.
    @discardableResult
    public func addSet(to exercise: RecordID, in lift: RecordID) throws -> LiftSession {
        let (session, exercise) = try find(exercise, in: lift)
        guard let last = exercise.sets.last else { throw StoreError.refused("no such exercise") }
        return try log(session, [.setAdded(last.another().plan, exercise: exercise.id, insteadOf: nil)])
    }

    /// A note on the lift, or on one exercise of it. An empty one removes it.
    @discardableResult
    public func saveNote(_ note: String, on exercise: RecordID? = nil, in lift: RecordID) throws
        -> LiftSession
    {
        let session = try find(lift)
        let exercise = exercise.map(session.known)
        let old = exercise.map { id in session.exercises.first { $0.id == id }?.note } ?? session.note
        return note == old ?? "" ? session : try log(session, [.noteChanged(note, exercise: exercise)])
    }

    /// Ends a lift, now or at an earlier time, such as `lastActivity` for one the user forgot. Then
    /// `Reader.results` says what it changed.
    @discardableResult
    public func finishLift(_ lift: RecordID, at time: Date? = nil) throws -> LiftSession {
        let session = try find(lift)
        guard session.state == .live else { return session }
        return try log(session, [.finished(at: time.map { Moment($0) } ?? now)])
    }

    /// Goes on with a finished lift.
    @discardableResult
    public func resumeLift(_ lift: RecordID) throws -> LiftSession {
        let session = try find(lift)
        guard session.state == .finished else { return session }
        guard try reader.liveLift() == nil else { throw StoreError.refused("another lift is under way") }
        return try log(session, [.resumed], inEveryStart: true)
    }

    /// Changes what is known of a lift, during it or years later. `healthID` is its workout in Health.
    /// Without `day`, a new start is on its day in the time zone of the lift.
    @discardableResult
    public func editLift(
        _ lift: RecordID, startedAt: Date? = nil, endedAt: Date? = nil, day: Day? = nil,
        effort: Double? = nil, healthID: RecordID? = nil
    ) throws -> LiftSession {
        let session = try find(lift)
        let start = startedAt.map { Moment($0) }
        let end = endedAt.map { Moment($0) }
        if let last = end ?? session.endedAt, last < start ?? session.startedAt {
            throw StoreError.refused("it ends before it starts")
        }
        guard end == nil || session.state == .finished else { throw StoreError.refused("it isn't over") }
        return try log(
            session,
            [
                .detailsChanged(
                    startedAt: start, endedAt: end,
                    day: day ?? start.flatMap { Day($0, in: session.start.tz) }, effort: effort,
                    healthID: healthID)
            ])
    }

    /// Discards a lift as it was shown. Sets that the user didn't see there aren't lost: then the lift
    /// stays, and `asksAboutDiscard` says to ask.
    @discardableResult
    public func discardLift(_ shown: LiftSession) throws -> LiftSession {
        // One without a set that this one hid would come up in its place.
        for twin in try reader.twins(of: shown.id) {
            if let twin = try reader.lift(twin), !twin.hasSets { try log(twin, [.discarded(seen: [])]) }
        }
        return try log(shown, [.discarded(seen: shown.logs)])
    }

    /// Takes back `discardLift`, or answers `asksAboutDiscard` with "Keep it".
    @discardableResult
    public func keepLift(_ lift: RecordID) throws -> LiftSession {
        try log(find(lift, orDiscarded: true), [.kept])
    }

    /// Only a bodyweight exercise can have less than nothing: the help that it gets.
    private func check(_ weight: Weight?, for exercise: LiftSession.Exercise) throws {
        guard let weight, weight.milli < 0, exercise.plan.exercise.equipment != .added else { return }
        throw StoreError.refused("weight")
    }

    func find(_ lift: RecordID, orDiscarded: Bool = false) throws -> LiftSession {
        guard let session = try settled[lift] ?? reader.lift(lift), orDiscarded || session.state != .discarded
        else {
            throw StoreError.refused("no such lift")
        }
        return session
    }

    private func find(_ exercise: RecordID, in lift: RecordID) throws -> (LiftSession, LiftSession.Exercise) {
        let session = try find(lift)
        guard let exercise = session.exercises.first(where: { $0.id == session.known(exercise) }) else {
            throw StoreError.refused("no such exercise")
        }
        return (session, exercise)
    }

    private func find(_ set: RecordID, in lift: RecordID, orDiscarded: Bool = false) throws -> (
        LiftSession, LiftSession.Exercise, Int
    ) {
        let session = try find(lift, orDiscarded: orDiscarded)
        guard let (exercise, index) = session.place(of: set) else { throw StoreError.refused("no such set") }
        return (session, session.exercises[exercise], index)
    }

    /// - Parameter inEveryStart: For what takes back an end. A device that hasn't heard of the other start takes back only
    ///   its own, so whoever means both says it in both.
    @discardableResult
    private func log(_ lift: LiftSession, _ events: [LiftEvent.What], inEveryStart: Bool = false) throws
        -> LiftSession
    {
        try add(events, to: inEveryStart ? lift.starts.map(\.id) : [lift.id])
        return try find(lift.id, orDiscarded: true)
    }

    /// Of one lift.
    private func add(_ events: [LiftEvent.What], to starts: [RecordID]) throws {
        guard let lift = starts.first else { return }
        var counter = try reader.lastCounter(in: lift)
        for event in events {
            for start in starts {
                counter += 1
                try put(LiftEvent(sessionID: start, counter: counter, event), id: .new())
            }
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

    /// Later than all that is known of the track, so it comes after it. The same goes for the track that
    /// it copies, and for copies of it: at the same time, their IDs would decide what is copied.
    private func addTrackEvent(_ track: RecordID, _ what: TrackEvent.What) throws {
        var related = [track]
        if case .copied(let source) = what { related.append(source) }
        for event in try reader.all(TrackEvent.self) {
            if case .copied(track) = event.body.what { related.append(event.body.trackID) }
        }
        let earlier = try related.compactMap { try reader.lastChange(of: $0).flatMap { Moment($0) } }
        try put(TrackEvent(trackID: track, what), id: .new(), laterThan: earlier)
    }
}

extension JSON {
    init(encoding value: some Encodable) throws { self = try JSON(parsing: JSONEncoder().encode(value)) }
}

extension Day {
    /// `nil` if this system doesn't know the time zone.
    init?(_ moment: Moment, in timeZone: String) {
        guard let zone = TimeZone(identifier: timeZone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: moment.date)
        guard let year = parts.year, let month = parts.month, let day = parts.day,
            let date = LocalDate(year: year, month: month, day: day)
        else { return nil }
        self.init(date)
    }
}

extension LoggedSet {
    func with(setID: RecordID? = nil, doneAt: Moment?) -> LoggedSet {
        LoggedSet(
            setID: setID ?? self.setID, reps: reps, otherSideReps: otherSideReps, weight: weight,
            effort: effort, restSeconds: restSeconds, backoffWeight: backoffWeight, doneAt: doneAt)
    }
}

extension LiftSession {
    /// Every log and edit in it that nobody took back.
    var logs: [RecordID] { exercises.flatMap(\.sets).flatMap(\.logs) }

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
        let place = exercise.plan.sets.firstIndex { $0.id == next.id } ?? planned.count - 1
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
