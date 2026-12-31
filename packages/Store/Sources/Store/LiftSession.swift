import Core

/// A lift as it stands, worked out from its events. The same events give the same lift in any order
/// and any number of times, so the phone and the watch always agree once both have them all.
///
/// A logged set stays, whatever else happened: skipping its exercise, finishing or discarding the lift
/// on the other device, or an undo there that didn't know of it.
public struct LiftSession: Hashable, Sendable, Identifiable {
    public enum State: String, Sendable { case live, finished, discarded }

    public struct Exercise: Hashable, Sendable, Identifiable {
        public let plan: ExercisePlan
        public internal(set) var sets: [LiftSession.Set]
        /// No set of it is done, and the user doesn't want to do it today. Its sets stay open.
        public internal(set) var isSkipped = false
        /// Why it was skipped or stopped early. Pain stays until `resumeExercise`, whatever is logged, and
        /// keeps the exercise from changing the next weight.
        public internal(set) var reason: LiftEvent.Reason?
        public internal(set) var note: String?

        public var id: RecordID { plan.id }
        public var openSets: [LiftSession.Set] { sets.filter { $0.state == .open } }
        /// There is work left in it. Not after pain: then the lift goes on with the rest.
        var isUnfinished: Bool {
            !isSkipped && reason != .pain && openSets.contains { $0.role != .warmup }
        }

        /// Once all events are in. `backoff` is for a top set that is still open.
        fileprivate mutating func settle(
            _ weights: [RecordID: Weight], backoff: Weight?, skip: LiftEvent.Reason??, hurts: Bool
        ) {
            // Back-off sets follow the top set, except those the user changed.
            let top = sets.first { $0.role == .top }
            let backoff = top?.state == .done ? top?.result?.backoffWeight : backoff
            // While the user is still finding a weight, the last one they lifted.
            var last: Weight?
            for index in sets.indices {
                let set = sets[index]
                if set.state == .done { last = set.result?.weight ?? last }
                sets[index].weight =
                    set.state == .done
                    ? set.result?.weight
                    : weights[set.id] ?? (set.role == .backoff ? backoff : nil) ?? set.plan.weight ?? last
            }
            isSkipped = skip != nil && !sets.contains { $0.state == .done }
            reason = isSkipped ? skip.flatMap(\.self) : sets.lazy.compactMap(\.reason).first
            if hurts { reason = .pain }
        }
    }

    public struct Set: Hashable, Sendable, Identifiable {
        public enum State: String, Sendable { case open, done, dropped }

        public let plan: SetPlan
        /// Put in by the user or from a merged lift, so not part of the plan.
        public let isAdded: Bool
        public internal(set) var state = State.open
        /// The weight to show: what was lifted, or else what to load now.
        public internal(set) var weight: Weight?
        /// What was done. `nil` unless `state` is `done`.
        public internal(set) var result: LoggedSet?
        /// `nil` for a set that was only filled in afterwards.
        public internal(set) var loggedAt: Moment?
        public internal(set) var reason: LiftEvent.Reason?
        /// Both devices logged it while they were apart, longer apart than one set takes. See `SecondLog`.
        public internal(set) var secondLog: SecondLog?
        /// The logs and edits that nobody took back.
        var logs: [RecordID] = []
        /// The one of them that `result` is from.
        var counted: RecordID?

        public var id: RecordID { plan.id }
        public var role: SetRole { plan.role }
    }

    /// The later log of a set that both devices logged. The set counts once, because each of them named it. But if the
    /// other one still showed this set when the user did the next, that one is missing. Only the user knows, so ask at a
    /// quiet moment, never before a set, and call `Writer.settle`.
    public struct SecondLog: Hashable, Sendable {
        public let at: Moment
        public let result: LoggedSet
        let event: RecordID
    }

    /// Nobody does two sets of an exercise within this time, so two logs of it are one set. The clocks of the two devices
    /// may be a few seconds apart too.
    public static let secondsOfOneSet = 60.0

    /// Rest that started with the last logged set. Never a countdown, so it is still right after a
    /// crash.
    public struct Rest: Hashable, Sendable {
        public let startedAt: Moment
        public let seconds: Int
    }

    public let id: RecordID
    public internal(set) var start: LiftStart
    /// Where it came from, if it is from another app's file.
    public let imported: ImportMark?
    /// The device it was started on.
    public let deviceID: RecordID
    public private(set) var startedAt: Moment
    /// The day it counts for. Not `start.day`, which stays what it was when the user corrects the start.
    public private(set) var day: Day
    public private(set) var endedAt: Moment?
    public private(set) var state = State.live
    /// It was discarded on one device, and there are sets that the user didn't see there. Ask, and call
    /// `discardLift` or `keepLift`.
    public private(set) var asksAboutDiscard = false
    /// 1 to 10, for the whole lift.
    public private(set) var effort: Double?
    public private(set) var note: String?
    /// The workout in Health.
    public private(set) var healthID: RecordID?
    public private(set) var exercises: [Exercise]
    /// The set that was logged last and not taken back. Undo takes back this one.
    public private(set) var lastLogged: Set?
    /// The device that it was logged on.
    public private(set) var lastLoggedOn: RecordID?
    /// Sets of the plan that one from a merged lift stands in for, with that one.
    private var covered: [RecordID: RecordID] = [:]

    /// `nil` until its first event has arrived. One from another app's file is over from the start, so it is
    /// `nil` until all that was imported has arrived. With half of it, it would look like a lift under way, or
    /// like one with less in it.
    init?(_ id: RecordID, _ log: [Saved<LiftEvent>]) {
        let log = log.sorted {
            ($0.body.counter, $0.deviceID, $0.id) < ($1.body.counter, $1.deviceID, $1.id)
        }
        let first = log.lazy.compactMap { event -> (LiftStart, Saved<LiftEvent>)? in
            if case .started(let start) = event.body.what { (start, event) } else { nil }
        }.first
        guard let (start, startEvent) = first else { return nil }
        let imported = start.exercises.first.flatMap { ImportMark(core: $0.core) }
        guard imported == nil || Self.isWhole(start, log) else { return nil }
        self.id = id
        self.start = start
        self.imported = imported
        deviceID = startEvent.deviceID
        startedAt = startEvent.editedAt
        day = start.day
        exercises = start.exercises.map { plan in
            Exercise(plan: plan, sets: plan.sets.map { Set(plan: $0, isAdded: false) })
        }

        // What was taken back, and which sets are logged, whatever the order.
        var undone: Swift.Set<RecordID> = []
        for event in log {
            if case .setReopened(_, let undoes) = event.body.what { undone.formUnion(undoes) }
        }
        var logged: Swift.Set<RecordID> = []
        for event in log where !undone.contains(event.id) {
            switch event.body.what {
            case .setLogged(let set), .setEdited(let set): logged.insert(set.setID)
            default: break
            }
        }
        for event in log {
            guard case .setAdded(let plan, let exercise, let insteadOf) = event.body.what,
                place(of: plan.id) == nil, let index = exercises.firstIndex(where: { $0.id == exercise })
            else { continue }
            if let insteadOf {
                // Taken back, so the set of the plan is open again.
                guard logged.contains(plan.id) else { continue }
                // Its own ID keeps it apart from a log of that set on the other device: then both show.
                if !logged.contains(insteadOf), let (exercise, set) = place(of: insteadOf) {
                    let old = exercises[exercise].sets[set]
                    exercises[exercise].sets[set] = Set(
                        plan: old.plan.with(id: plan.id), isAdded: old.isAdded)
                    covered[insteadOf] = plan.id
                    continue
                }
            }
            exercises[index].sets.append(Set(plan: plan, isAdded: true))
        }

        let echoes = echoes(in: log.filter { !undone.contains($0.id) })
        var weights: [RecordID: Weight] = [:]
        var backoffs: [RecordID: Weight] = [:]
        var skips: [RecordID: LiftEvent.Reason?] = [:]
        // For each exercise, what was left out for pain: sets, or all of it. A log doesn't end that.
        var pain: [RecordID: Swift.Set<RecordID>] = [:]
        var logs: Swift.Set<RecordID> = []
        // A correction counts, also when the other device logs the set as planned later, because it didn't know of it.
        var corrected: Swift.Set<RecordID> = []
        var plainLogs: [RecordID: [SecondLog]] = [:]
        var seen: Swift.Set<RecordID>?
        var end: Moment?
        var fixedEnd: Moment?
        for event in log {
            switch event.body.what {
            case .started, .setAdded: break
            case .setLogged(let set), .setEdited(let set):
                guard !undone.contains(event.id) else { continue }
                logs.insert(event.id)
                guard let (exercise, index) = place(of: set.setID) else { continue }
                guard !echoes.contains(event.id) else {
                    exercises[exercise].sets[index].logs.append(event.id)
                    continue
                }
                let isLog = if case .setLogged = event.body.what { true } else { false }
                exercises[exercise].sets[index].state = .done
                if !isLog || !corrected.contains(set.setID) {
                    exercises[exercise].sets[index].result = set
                    exercises[exercise].sets[index].counted = event.id
                }
                exercises[exercise].sets[index].reason = nil
                exercises[exercise].sets[index].logs.append(event.id)
                skips[exercises[exercise].id] = nil
                if isLog {
                    let at = set.doneAt ?? event.editedAt
                    exercises[exercise].sets[index].loggedAt = at
                    (lastLogged, lastLoggedOn) = (exercises[exercise].sets[index], event.deviceID)
                    plainLogs[set.setID, default: []].append(SecondLog(at: at, result: set, event: event.id))
                } else {
                    corrected.insert(set.setID)
                }
            case .setReopened(let set, let undoes):
                edit(set) { if $0.state == .dropped { ($0.state, $0.reason) = (.open, nil) } }
                // Takes back that it was left out, not a log.
                if undoes.isEmpty, let exercise = exercise(with: set) { pain[exercise]?.remove(set) }
            case .setsDropped(let sets, let reason):
                for set in sets {
                    edit(set) { if $0.state != .done { ($0.state, $0.reason) = (.dropped, reason) } }
                    if reason == .pain, let exercise = exercise(with: set) {
                        pain[exercise, default: []].insert(set)
                    }
                }
            case .weightChanged(let sets, let weight, let lighter):
                for set in sets { weights[set] = weight }
                if let lighter, let (exercise, _) = sets.first.flatMap(place) {
                    backoffs[exercises[exercise].id] = lighter
                }
            case .exerciseSkipped(let exercise, let reason):
                skips[exercise] = .some(reason)
                if reason == .pain { pain[exercise, default: []].insert(exercise) }
            case .exerciseResumed(let exercise): (skips[exercise], pain[exercise]) = (nil, nil)
            case .noteChanged(let note, let exercise):
                let note = note.isEmpty ? nil : note
                if let exercise {
                    if let index = exercises.firstIndex(where: { $0.id == exercise }) {
                        exercises[index].note = note
                    }
                } else {
                    self.note = note
                }
            case .finished(let at): (end, fixedEnd) = (at, nil)
            case .resumed: (end, fixedEnd) = (nil, nil)
            case .detailsChanged(let startedAt, let endedAt, let day, let effort, let healthID):
                self.startedAt = startedAt ?? self.startedAt
                self.day = day ?? self.day
                fixedEnd = endedAt ?? fixedEnd
                self.effort = effort ?? self.effort
                self.healthID = healthID ?? self.healthID
            case .discarded(let sets): seen = (seen ?? []).union(sets)
            case .kept: seen = nil
            }
        }

        for index in exercises.indices {
            let id = exercises[index].id
            exercises[index].settle(
                weights, backoff: backoffs[id], skip: skips[id], hurts: pain[id]?.isEmpty == false)
        }
        for (set, logs) in plainLogs where logs.count > 1 {
            let logs = logs.sorted { ($0.at, $0.event) < ($1.at, $1.event) }
            guard let last = logs.last, !Self.isOneSet(logs[0].at, last.at) else { continue }
            edit(set) { $0.secondLog = last }
        }
        // The last one that still counts, with what a later edit made of it.
        lastLogged = lastLogged.flatMap { last in place(of: last.id).map { exercises[$0].sets[$1] } }
        if let end {
            state = .finished
            let last = exercises.flatMap(\.sets).compactMap(\.loggedAt).max()
            endedAt = fixedEnd ?? max(end, last ?? end, startedAt)
        }
        if let seen {
            if logs.isSubset(of: seen) { state = .discarded } else { asksAboutDiscard = true }
        }
    }

    /// Second logs of a set that say nothing about it. The device didn't know yet that the set was done and still showed
    /// it, while the other one showed the next. The user did that one and tapped on both, so it is counted there.
    private func echoes(in log: [Saved<LiftEvent>]) -> Swift.Set<RecordID> {
        var taps: [RecordID: [(at: Moment, event: RecordID, device: RecordID)]] = [:]
        for event in log {
            guard case .setLogged(let set) = event.body.what else { continue }
            taps[set.setID, default: []].append((set.doneAt ?? event.editedAt, event.id, event.deviceID))
        }
        let all = taps.mapValues { $0.sorted { ($0.at, $0.event) < ($1.at, $1.event) } }
        var echoes: Swift.Set<RecordID> = []
        for (set, taps) in all where taps.count > 1 {
            guard let exercise = place(of: set)?.0 else { continue }
            let others = exercises[exercise].sets.lazy.map(\.id).filter { $0 != set }.compactMap {
                all[$0]?.first
            }
            for tap in taps.dropFirst() where !Self.isOneSet(taps[0].at, tap.at) {
                if others.contains(where: { $0.device != tap.device && Self.isOneSet($0.at, tap.at) }) {
                    echoes.insert(tap.event)
                }
            }
        }
        return echoes
    }

    static func isOneSet(_ a: Moment, _ b: Moment) -> Bool {
        abs(a.date.timeIntervalSince(b.date)) < secondsOfOneSet
    }

    /// Whether every set, the end and the times of an imported lift are here.
    private static func isWhole(_ start: LiftStart, _ log: [Saved<LiftEvent>]) -> Bool {
        var missing = Swift.Set(start.exercises.flatMap { $0.sets.map(\.id) })
        var (hasEnd, hasTimes) = (false, false)
        for event in log {
            switch event.body.what {
            case .setEdited(let set): missing.remove(set.setID)
            case .finished: hasEnd = true
            case .detailsChanged(.some, _, _, _, _): hasTimes = true
            default: break
            }
        }
        return missing.isEmpty && hasEnd && hasTimes
    }

    /// Where a set is.
    func place(of set: RecordID) -> (exercise: Int, set: Int)? {
        for (index, exercise) in exercises.enumerated() {
            if let found = exercise.sets.firstIndex(where: { $0.id == set }) { return (index, found) }
        }
        return nil
    }

    /// Where to log a set. If one from a merged lift has taken its place since the user saw it, that place.
    func placeToLog(_ set: RecordID) -> (exercise: Int, set: Int)? {
        place(of: set) ?? covered[set].flatMap(place)
    }

    private func exercise(with set: RecordID) -> RecordID? {
        placeToLog(set).map { exercises[$0.exercise].id }
    }

    private mutating func edit(_ set: RecordID, _ change: (inout Set) -> Void) {
        if let (exercise, index) = place(of: set) { change(&exercises[exercise].sets[index]) }
    }

    // MARK: On the screen

    /// The set to show. After a crash it is the same one. `nil` when nothing is left to do.
    ///
    /// It stays in the exercise of the last logged set while that has work left. Warm-ups that the user
    /// passed over don't come back.
    public var current: Set? {
        guard state == .live else { return nil }
        if let last = lastLogged, let (index, position) = place(of: last.id), exercises[index].isUnfinished {
            let sets = exercises[index].sets
            return sets[position...].first { $0.state == .open }
                ?? sets.first { $0.state == .open && $0.role != .warmup }
        }
        guard let next = exercises.first(where: \.isUnfinished) else { return nil }
        let last = next.sets.lastIndex { $0.state == .done }
        return last.flatMap { next.sets[$0...].first { $0.state == .open } }
            ?? next.openSets.first { last == nil || $0.role != .warmup }
    }

    /// The rest before `current`. `nil` if there is none. It may be over.
    public var rest: Rest? {
        guard current != nil, let last = lastLogged, let start = last.loggedAt,
            let seconds = last.result?.restSeconds, seconds > 0
        else { return nil }
        return Rest(startedAt: start, seconds: seconds)
    }

    public func exercise(of set: RecordID) -> Exercise? { place(of: set).map { exercises[$0.exercise] } }

    /// Give this to `finishLift` for a lift that the user forgot to finish.
    public var lastActivity: Moment { max(startedAt, lastLogged?.loggedAt ?? startedAt) }

    /// Work sets of the plan. Sets the user added aren't in either number.
    public var plannedSets: Int { work.count }
    public var doneSets: Int { work.count { $0.state == .done } }
    private var work: [Set] { exercises.flatMap(\.sets).filter { $0.role != .warmup && !$0.isAdded } }

    /// All that count for the load, also those that the user added.
    public var allDoneSets: Int { exercises.flatMap(\.sets).count { $0.isWork && $0.state == .done } }

    /// Whether it counts as a lift. Warm-ups alone don't, and one set that the user added does. Never ask `doneSets`
    /// that: it is only about the plan.
    public var hasWork: Bool { allDoneSets > 0 }

    /// Whether any set was done, warm-ups included.
    var hasSets: Bool { exercises.contains { $0.sets.contains { $0.state == .done } } }

    /// For `countsAsDone` in `Core`: "8 of 12 sets done. That counts as a full lift."
    public var asPastLift: PastLift {
        PastLift(
            workoutID: start.workoutID.text, date: day.date, plannedSets: plannedSets,
            doneSets: doneSets, departure: start.departure)
    }

    /// The rules with this lift's exercises, gym and settings: plates on each side, the offer to go
    /// lighter, and whether a set can be loaded.
    public var book: LiftBook {
        LiftBook(
            exercises: start.exercises.map(\.exercise), workouts: [], gym: start.gym, config: start.config)
    }

    // MARK: For the rules

    /// What `Core` judges, or `nil` if this lift doesn't move any weights: it isn't over, was
    /// discarded, or nothing was done in it.
    var results: [LiftExerciseResult]? {
        guard state == .finished,
            hasWork
        else { return nil }
        return exercises.map { exercise in
            // A set that the user added is no part of the plan, so missing it isn't a miss. While there
            // is no weight yet, each set is another try to find one.
            let isFindingStart = exercise.plan.sets.allSatisfy { $0.role == .warmup || $0.weight == nil }
            let sets = exercise.sets.filter { $0.isWork && (!$0.isAdded || isFindingStart) }
            return LiftExerciseResult(
                sets: sets.map(\.forRules), effort: sets.last { $0.state == .done }?.result?.effort,
                isHeld: exercise.plan.isHeld, stoppedForPain: exercise.reason == .pain)
        }
    }
}

extension LiftSession.Set {
    var isWork: Bool { role != .warmup }

    /// Without reps if it wasn't done.
    var forRules: LiftSetResult {
        LiftSetResult(
            role, planned: plan.weight, weight: result?.weight, reps: result?.reps,
            otherSideReps: result?.otherSideReps)
    }
}
