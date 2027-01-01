import Core

/// A lift as it stands, worked out from its events. The same events give the same lift in any order
/// and any number of times, so the phone and the watch always agree once both have them all.
///
/// If both devices started it while they were apart, it has two starts, each with events of its own. They are read
/// together, as one lift with the exercises of both.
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

        fileprivate init(_ plan: ExercisePlan) {
            self.plan = plan
            sets = plan.sets.map { LiftSession.Set(plan: $0, isAdded: false) }
        }

        /// A warm-up comes after the others, and before the work. Returns its ID.
        @discardableResult
        fileprivate mutating func add(_ set: LiftSession.Set) -> RecordID {
            let end = set.isWork ? sets.count : (sets.lastIndex { !$0.isWork } ?? -1) + 1
            sets.insert(set, at: end)
            return set.id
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
        /// Put in by the user, or only in the other plan of a lift with two starts, so not part of the plan.
        public let isAdded: Bool
        public internal(set) var state = State.open
        /// The weight to show: what was lifted, or else what to load now.
        public internal(set) var weight: Weight?
        /// What was done. `nil` unless `state` is `done`.
        public internal(set) var result: LoggedSet?
        /// `nil` for a set that was only filled in afterwards.
        public internal(set) var loggedAt: Moment?
        public internal(set) var reason: LiftEvent.Reason?
        /// The logs and edits that nobody took back.
        var logs: [RecordID] = []

        public var id: RecordID { plan.id }
        public var role: SetRole { plan.role }
    }

    /// A tap that logged a set, and that nobody took back.
    public struct Log: Hashable, Sendable, Identifiable {
        public let id: RecordID
        public let device: RecordID
        /// By the clock of that device.
        public let at: Moment
        public let result: LoggedSet
        /// The set that it counts as.
        public fileprivate(set) var set: RecordID

        static func isEarlier(_ a: Log, _ b: Log) -> Bool { (a.at, a.id) < (b.at, b.id) }
    }

    /// Both devices logged the same set, not knowing of each other. It counts once. But if one of them still showed this
    /// set when the user did the next, that one is missing. `Writer.settle` says which it is.
    public struct Unsure: Hashable, Sendable {
        public let first: Log
        public let second: Log
    }

    /// One device began the lift.
    public struct Start: Hashable, Sendable {
        public let id: RecordID
        public let deviceID: RecordID
    }

    /// Rest that started with the last logged set. Never a countdown, so it is still right after a
    /// crash.
    public struct Rest: Hashable, Sendable {
        public let startedAt: Moment
        public let seconds: Int
    }

    /// Of the first start.
    public let id: RecordID
    /// The first one leads. There are more only if the devices were apart.
    public let starts: [Start]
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
    /// Every log that counts, in the order of the events.
    public private(set) var logged: [Log] = []
    public private(set) var unsure: [Unsure] = []
    /// Which logs somebody spoke about.
    private var settled: Swift.Set<Swift.Set<RecordID>> = []
    /// The exercises and sets of a later start, with those of the first one that they are.
    private var same: [RecordID: RecordID] = [:]
    /// Sets of the plan that one from a merged lift stands in for, with that one.
    private var covered: [RecordID: RecordID] = [:]

    /// `nil` until its first event has arrived. One from another app's file is over from the start, so it is
    /// `nil` until all that was imported has arrived. With half of it, it would look like a lift under way, or
    /// like one with less in it.
    ///
    /// - Parameter log: The events of all its starts.
    init?(_ log: [Saved<LiftEvent>], _ answers: [LiftFacts.SetAnswer] = []) {
        let log = log.sorted {
            ($0.body.counter, $0.deviceID, $0.id) < ($1.body.counter, $1.deviceID, $1.id)
        }
        var plans: [(start: LiftStart, event: Saved<LiftEvent>)] = []
        for event in log {
            guard case .started(let start) = event.body.what,
                !plans.contains(where: { $0.event.body.sessionID == event.body.sessionID })
            else { continue }
            plans.append((start, event))
        }
        plans.sort {
            ($0.event.editedAt, $0.event.body.sessionID) < ($1.event.editedAt, $1.event.body.sessionID)
        }
        guard let (start, startEvent) = plans.first else { return nil }
        let imported = start.exercises.first.flatMap { ImportMark(core: $0.core) }
        guard imported == nil || Self.isWhole(start, log) else { return nil }
        id = startEvent.body.sessionID
        starts = plans.map { Start(id: $0.event.body.sessionID, deviceID: $0.event.deviceID) }
        self.start = start
        self.imported = imported
        deviceID = startEvent.deviceID
        startedAt = startEvent.editedAt
        day = start.day
        exercises = start.exercises.map(Exercise.init)
        for plan in plans.dropFirst() { add(plan.start) }

        // What was taken back, and which sets are logged, whatever the order.
        var undone: Swift.Set<RecordID> = []
        for event in log {
            if case .setReopened(_, let undoes) = event.body.what { undone.formUnion(undoes) }
        }
        var logged: Swift.Set<RecordID> = []
        for event in log where !undone.contains(event.id) {
            switch event.body.what {
            case .setLogged(let set), .setEdited(let set): logged.insert(known(set.setID))
            default: break
            }
        }
        for event in log {
            guard case .setAdded(let plan, let exercise, let insteadOf) = event.body.what,
                place(of: plan.id) == nil,
                let index = exercises.firstIndex(where: { $0.id == known(exercise) })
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

        let taps = log.compactMap { event -> Log? in
            guard case .setLogged(let set) = event.body.what, place(of: set.setID) != nil else { return nil }
            return Log(
                id: event.id, device: event.deviceID, at: set.doneAt ?? event.editedAt, result: set,
                set: known(set.setID))
        }
        let rows = exercises.flatMap { exercise in
            [false, true].map { isWork in exercise.sets.filter { $0.isWork == isWork }.map(\.id) }
        }
        let counted = CountedLogs(taps.filter { !undone.contains($0.id) }, answers, rows: rows)
        var homes: [RecordID: RecordID] = [:]
        // One set that was logged as two: what was done is in the log of the one that it is.
        var strays: Swift.Set<RecordID> = []
        for (set, logs) in counted.logs {
            let hasOwn = logs.contains { $0.set == set }
            for log in logs {
                homes[log.id] = set
                if hasOwn, log.set != set { strays.insert(log.id) }
            }
        }

        var weights: [RecordID: Weight] = [:]
        var backoffs: [RecordID: Weight] = [:]
        var skips: [RecordID: LiftEvent.Reason?] = [:]
        // For each exercise, what was left out for pain: sets, or all of it. A log doesn't end that. Each start keeps its
        // own, and its own end, so that nobody takes back what they didn't know of.
        struct Stop: Hashable {
            let start: RecordID
            let what: RecordID
        }
        var pain: [RecordID: Swift.Set<Stop>] = [:]
        var ends: [RecordID: Moment] = [:]
        var logs: Swift.Set<RecordID> = []
        var last: Log?
        // What the user corrected counts, also when the other device logs the set as planned later, not knowing of it.
        var corrected: Swift.Set<RecordID> = []
        var corrections: [RecordID: [(id: RecordID, result: LoggedSet)]] = [:]
        var seen: Swift.Set<RecordID>?
        var fixedEnd: Moment?
        for event in log {
            let start = event.body.sessionID
            switch event.body.what {
            case .started, .setAdded: break
            case .setLogged(let set):
                guard !undone.contains(event.id) else { continue }
                logs.insert(event.id)
                guard let log = taps.first(where: { $0.id == event.id }) else { continue }
                last = log
                if let exercise = exercise(with: log.set) { skips[exercise] = nil }
                guard let home = homes[log.id] else { continue }
                edit(home) {
                    ($0.state, $0.reason, $0.loggedAt) = (.done, nil, log.at)
                    if !corrected.contains(home), !strays.contains(log.id) {
                        $0.result = set.with(setID: home, doneAt: set.doneAt)
                    }
                    $0.logs.append(log.id)
                }
            case .setEdited(let set):
                guard !undone.contains(event.id) else { continue }
                logs.insert(event.id)
                let shown = exercise(of: set.setID)
                let then = taps.filter { log in
                    log.at == set.doneAt && shown?.sets.contains { $0.id == log.set } != false
                }
                let log = then.last { $0.set == known(set.setID) } ?? then.last
                // One more than planned is only there as long as its log is another set.
                guard let id = shown == nil ? log?.set : known(set.setID) else { continue }
                if let exercise = exercise(with: id) { skips[exercise] = nil }
                if let log, !undone.contains(log.id), homes[log.id] == nil {
                    corrections[log.id, default: []].append((event.id, set))
                    continue
                }
                let home = log.flatMap { homes[$0.id] } ?? id
                // What it corrected was taken back, and the set was done again.
                let isOver = log.map { undone.contains($0.id) } == true && homes.values.contains(home)
                edit(home) {
                    if !isOver {
                        ($0.state, $0.reason) = (.done, nil)
                        $0.result = set.with(setID: home, doneAt: set.doneAt)
                    }
                    $0.logs.append(event.id)
                }
                if log != nil, !isOver { corrected.insert(home) }
            case .setReopened(let set, let undoes):
                edit(set) { if $0.state == .dropped { ($0.state, $0.reason) = (.open, nil) } }
                // Takes back that it was left out, not a log.
                if undoes.isEmpty, let exercise = exercise(with: set) {
                    pain[exercise]?.remove(Stop(start: start, what: known(set)))
                }
            case .setsDropped(let sets, let reason):
                for set in sets {
                    edit(set) { if $0.state != .done { ($0.state, $0.reason) = (.dropped, reason) } }
                    if reason == .pain, let exercise = exercise(with: set) {
                        pain[exercise, default: []].insert(Stop(start: start, what: known(set)))
                    }
                }
            case .weightChanged(let sets, let weight, let lighter):
                for set in sets { weights[known(set)] = weight }
                if let lighter, let (exercise, _) = sets.first.flatMap(place) {
                    backoffs[exercises[exercise].id] = lighter
                }
            case .exerciseSkipped(let exercise, let reason):
                let exercise = known(exercise)
                skips[exercise] = .some(reason)
                if reason == .pain { pain[exercise, default: []].insert(Stop(start: start, what: exercise)) }
            case .exerciseResumed(let exercise):
                let exercise = known(exercise)
                skips[exercise] = nil
                pain[exercise] = pain[exercise]?.filter { $0.start != start }
            case .noteChanged(let note, let exercise):
                let note = note.isEmpty ? nil : note
                if let exercise {
                    if let index = exercises.firstIndex(where: { $0.id == known(exercise) }) {
                        exercises[index].note = note
                    }
                } else {
                    self.note = note
                }
            case .finished(let at): (ends[start], fixedEnd) = (at, nil)
            case .resumed: (ends[start], fixedEnd) = (nil, nil)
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

        // The next open set, or one more than planned.
        for one in counted.others {
            guard let (exercise, index) = place(of: one[0].set) else { continue }
            let old = exercises[exercise].sets[index]
            let corrections = one.flatMap { corrections[$0.id] ?? [] }
            guard let result = corrections.last?.result ?? one.last?.result else { continue }
            let open = exercises[exercise].sets.first { $0.state == .open && $0.isWork == old.isWork }
            let place =
                open?.id ?? exercises[exercise].add(old.another(.made(from: "another_set", one[0].id.text)))
            edit(place) {
                ($0.state, $0.loggedAt) = (.done, one.last?.at)
                $0.result = result.with(setID: place, doneAt: result.doneAt)
                $0.logs = one.map(\.id) + corrections.map(\.id)
            }
            for log in one { homes[log.id] = place }
        }

        for index in exercises.indices {
            let id = exercises[index].id
            exercises[index].settle(
                weights, backoff: backoffs[id], skip: skips[id], hurts: pain[id]?.isEmpty == false)
        }
        self.logged = taps.compactMap { log in
            var log = log
            guard let home = homes[log.id] else { return nil }
            log.set = home
            return log
        }
        (unsure, settled) = (counted.unsure, Swift.Set(answers.map(\.logs)))
        // The last one that still counts, with what a later edit made of it.
        lastLogged = last.flatMap { homes[$0.id] }.flatMap(place).map { exercises[$0].sets[$1] }
        lastLoggedOn = last?.device
        if let end = ends.values.max() {
            state = .finished
            let last = exercises.flatMap(\.sets).compactMap(\.loggedAt).max()
            endedAt = fixedEnd ?? max(end, last ?? end, startedAt)
        }
        if let seen {
            if logs.isSubset(of: seen) { state = .discarded } else { asksAboutDiscard = true }
        }
    }

    /// Takes in the plan of a later start. Its first set of an exercise is the first set of that exercise here, its second
    /// the second, and the same for the warm-ups, whichever device a set is logged on. What only this plan has comes after
    /// the rest.
    private mutating func add(_ other: LiftStart) {
        var places: [RecordID: Int] = [:]
        // The same exercise can have another place in the other plan.
        for isSameSlot in [true, false] {
            for plan in other.exercises where places[plan.id] == nil {
                places[plan.id] = exercises.indices.first { index in
                    let mine = exercises[index].plan
                    return !places.values.contains(index) && mine.exercise.id == plan.exercise.id
                        && (!isSameSlot || mine.slot.id == plan.slot.id)
                }
            }
        }
        for plan in other.exercises {
            guard let index = places[plan.id] else {
                exercises.append(Exercise(plan))
                continue
            }
            same[plan.id] = exercises[index].id
            for isWork in [false, true] {
                let mine = exercises[index].sets.filter { $0.isWork == isWork }
                let sets = plan.sets.filter { ($0.role != .warmup) == isWork }
                for (mine, set) in zip(mine, sets) { same[set.id] = mine.id }
                for set in sets.dropFirst(mine.count) { exercises[index].add(Set(plan: set, isAdded: true)) }
            }
        }
        start.gym.otherBars.merge(other.gym.otherBars) { mine, _ in mine }
        start.gym.pins.merge(other.gym.pins) { mine, _ in mine }
        start.gym.assistance.merge(other.gym.assistance) { mine, _ in mine }
    }

    /// The ID that a set or an exercise has here. In another start it had its own.
    public func known(_ id: RecordID) -> RecordID { same[id] ?? id }

    /// Whether this ID is that of one of its starts. Its workout in Health can have any of them.
    public func isStarted(as id: RecordID) -> Bool { starts.contains { $0.id == id } }

    /// Whether somebody said that these are one set, or two.
    public func isSettled(_ a: Log, _ b: Log) -> Bool { settled.contains([a.id, b.id]) }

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
        let set = known(set)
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
            exercises: exercises.map(\.plan.exercise), workouts: [], gym: start.gym, config: start.config)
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

    /// One more like it. It isn't part of the plan, so it can't be missed.
    func another(_ id: RecordID = .new()) -> LiftSession.Set {
        LiftSession.Set(
            plan: SetPlan(
                id: id, role: role == .top ? .work : role, weight: weight ?? plan.weight, reps: plan.reps,
                aim: plan.reps, restSeconds: plan.restSeconds), isAdded: true)
    }

    /// Without reps if it wasn't done.
    var forRules: LiftSetResult {
        LiftSetResult(
            role, planned: plan.weight, weight: result?.weight, reps: result?.reps,
            otherSideReps: result?.otherSideReps)
    }
}
