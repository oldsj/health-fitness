import Core
import Foundation
import Store

// What the watch and the phone ask a lift under way. The screens only draw the answers.

extension LiftSession.Exercise {
    /// Work sets that are done.
    public var doneWork: Int { sets.count { $0.role != .warmup && $0.state == .done } }
    public var openWork: [LiftSession.Set] { openSets.filter { $0.role != .warmup } }
    /// There is something left to do in it. Not after pain, until the user takes it up again.
    public var isOpen: Bool { !isSkipped && reason != .pain && !openWork.isEmpty }
    /// It was skipped or stopped, and `resumeExercise` would give it work sets again.
    public var canResume: Bool {
        !isOpen && sets.contains { $0.role != .warmup && $0.state != .done }
    }
    /// The user may do one more set than planned. Not of one that was skipped or stopped. `Known.mayAddSet` also
    /// knows the sore spots.
    public var canAddSet: Bool { !isSkipped && reason == nil }
    /// The set to go on with.
    public var next: LiftSession.Set? {
        guard isOpen else { return nil }
        let last = sets.lastIndex { $0.state == .done }
        return last.flatMap { sets[$0...].first { $0.state == .open } }
            ?? (last == nil ? openSets : openWork).first
    }
}

extension LiftSession.Set {
    /// The reps that the button logs: the plan's, or a few more where the rules ask for them.
    public var goal: Int { max(plan.reps, plan.aim) }
    /// Fewer reps than the plan needs.
    public var isMissed: Bool {
        guard role != .warmup, let result else { return false }
        return min(result.reps, result.otherSideReps ?? result.reps) < plan.reps
    }
}

extension LiftSession {
    /// "12 sets", "9 of 12 sets and 2 added", "3 added sets"
    public var setsDone: String { words(done: doneSets, of: plannedSets, all: allDoneSets) }
}

extension LiftSummary {
    public var setsDone: String { words(done: doneSets, of: plannedSets, all: allDoneSets) }
}

/// Sets that the user added aren't of the plan, so they have a number of their own.
private func words(done: Int, of planned: Int, all: Int) -> String {
    func sets(_ count: Int) -> String { count == 1 ? "set" : "sets" }
    let added = all - done
    if done == 0, added > 0 { return "\(added) added \(sets(added))" }
    let ofPlan = done == planned ? "\(done) \(sets(done))" : "\(done) of \(planned) \(sets(planned))"
    return added > 0 ? "\(ofPlan) and \(added) added" : ofPlan
}

extension LiftSession {
    /// The rest before the next set.
    public struct Break: Hashable, Sendable {
        public let start: Date
        public let seconds: Int
        public var end: Date { start.addingTimeInterval(Double(seconds)) }

        public init(start: Date, seconds: Int) {
            self.start = start
            self.seconds = seconds
        }
    }

    /// The rest that the last set started. It is longer after a miss, also when the reps were only corrected
    /// after the tap. `nil` if there is none. It may be over.
    public var rested: Break? {
        // An exercise's last set starts none. If the user then adds one more, the rest began with that set.
        guard let last = lastLogged, let next = current, let exercise = exercise(of: last.id),
            exercise.sets.contains(next),
            let start = rest?.startedAt ?? (next.isAdded ? last.loggedAt : nil)
        else { return nil }
        let planned = next.plan.restSeconds
        let afterMiss = exercise.plan.exercise.restAfterMiss ?? book.config.restAfterMiss
        return Break(start: start.date, seconds: last.isMissed ? max(planned, afterMiss) : planned)
    }

    /// After this long without a set the watch stops measuring, to save its battery, and a lift that is finished now was
    /// over at its last set.
    public static let longBreak = 60.0 * 60
    /// The same for the finish, once every set is done.
    private static let overAfter = 10.0 * 60

    /// It stayed open until its day was over. Someone who lifts past midnight is still at it.
    public func isLeftOpen(at now: Date, in timeZone: TimeZone) -> Bool {
        let last = lastActivity.date
        guard state == .live, now.timeIntervalSince(last) >= Self.longBreak,
            let day = LocalMoment(now, in: timeZone)?.day, let lastDay = LocalMoment(last, in: timeZone)?.day
        else { return false }
        return day > lastDay
    }

    /// When a lift that is finished now was over: at its last set, if that was long ago. `nil` means now.
    public func end(finishedAt now: Date) -> Date? {
        let last = lastActivity.date
        let limit = current == nil ? Self.overAfter : Self.longBreak
        return now.timeIntervalSince(last) >= limit ? last : nil
    }

    /// From here on a rest is only "a long break". Nobody needs its minutes.
    public static let longRest = 15.0 * 60
    /// Nobody does a set this soon after another, so both were logged afterwards.
    private static let shortestRest = 15.0

    /// The seconds from the set before to each set, both from the moment they were logged. Only for the eye: they never
    /// count as load or change a weight.
    ///
    /// Without an entry nobody knows: the first set, one that was filled in later or came from another app, and one that
    /// may have had such a set before it.
    public var rests: [RecordID: Double] {
        guard imported == nil else { return [:] }
        let done = exercises.enumerated().flatMap { index, exercise in
            exercise.sets.filter { $0.state == .done }.map { (exercise: index, set: $0) }
        }
        let timed = done.indices.compactMap { index in done[index].set.loggedAt.map { (index, $0.date) } }
            .sorted { $0.1 < $1.1 }
        let pauses = zip(timed, timed.dropFirst()).map { $1.1.timeIntervalSince($0.1) }
        var rests: [RecordID: Double] = [:]
        for (number, seconds) in pauses.enumerated() {
            let (before, index) = (timed[number].0, timed[number + 1].0)
            // The next one was logged together with this one, so this one was done earlier.
            let isLate = pauses.indices.contains(number + 1) && pauses[number + 1] < Self.shortestRest
            let first = done.firstIndex { $0.exercise == done[index].exercise }!
            let between = (before < index ? before + 1 : first)..<index
            guard seconds >= Self.shortestRest, !isLate,
                !done[between].contains(where: { $0.set.loggedAt == nil })
            else { continue }
            rests[done[index].set.id] = seconds
        }
        return rests
    }

    /// When the rest that is going on began, with the last logged set. `nil` before the first one.
    public func restStart(at now: Date) -> Date? {
        guard state == .live, let last = lastLogged?.loggedAt?.date else { return nil }
        // The clock may have been set back since.
        return min(last, now)
    }

    /// Leg work that a run tomorrow has to know about. Light sets and easy ones aren't.
    var hardLegSets: Int {
        exercises.filter { $0.plan.exercise.isLegs && !$0.plan.isLight }.flatMap(\.sets).count {
            $0.role != .warmup && $0.state == .done && $0.result?.effort ?? 10 >= 7
        }
    }
}

extension Known {
    /// The exercises with sets left that a sore spot rules out by now. If it was known before the start, the
    /// plan left them out or made them lighter, so this is about what came up during the lift.
    public func ruledOut(in lift: LiftSession) -> [LiftSession.Exercise] {
        lift.exercises.filter { $0.isOpen && rulesOut($0) }
    }

    /// What the user skipped or stopped and may take up again. Not what a sore spot rules out.
    public func resumable(in lift: LiftSession) -> [LiftSession.Exercise] {
        lift.exercises.filter { $0.canResume && !rulesOut($0) }
    }

    /// One more set than planned, also once all of them are done. Not of what a sore spot rules out.
    public func mayAddSet(to exercise: LiftSession.Exercise) -> Bool {
        exercise.canAddSet && !rulesOut(exercise)
    }

    private func rulesOut(_ exercise: LiftSession.Exercise) -> Bool {
        limitsNow.contains { limits in
            if limits.avoidExercises.contains(exercise.plan.exercise.id) { return true }
            return limits.areas.contains { area, limit in
                switch exercise.plan.exercise.areas[area] {
                case .high: limit >= .avoid
                // Before a lift the plan makes it lighter. Without that it would go on at full weight.
                case .low: limit == .stop || limit == .avoid && !exercise.plan.isLighterForSoreSpot
                case nil: false
                }
            }
        }
    }
}

extension ExercisePlan {
    /// The user may go on until it hurts more than its limit.
    fileprivate var isLighterForSoreSpot: Bool {
        planned?.notes.contains { if case .stopIfOverLimit = $0 { true } else { false } } == true
    }
}

extension Writer {
    /// Logs a set as the user did it. Both sides of a one-sided exercise get the same reps.
    ///
    /// - Parameters:
    ///   - weight: The one that was on the screen, if the other device can have changed it since.
    ///   - isTap: It was just done, and the screen showed it as the next one. See `logSet`.
    public func log(
        _ set: LiftSession.Set, reps: Int, in lift: LiftSession, weight: Weight? = nil, effort: Double? = nil,
        isTap: Bool = false
    ) throws -> LiftSession {
        let isOneSided = lift.exercise(of: set.id)?.plan.exercise.oneSided == true
        return try logSet(
            set.id, in: lift.id, reps: reps, otherSideReps: isOneSided ? reps : nil, weight: weight,
            effort: effort, isTap: isTap)
    }

    /// Ends a lift now, or as of its last set if that was long ago. Warm-ups alone are no lift: they would count as a
    /// day with heavy legs, so then it is discarded.
    public func endLift(_ lift: LiftSession, now: Date) throws -> LiftSession {
        guard lift.hasWork else { return try discardLift(lift) }
        return try finishLift(lift.id, at: lift.end(finishedAt: now))
    }

    /// The reason for a skip that was already saved without one. `shown` is the exercise as it was skipped.
    public func explainSkip(
        of shown: LiftSession.Exercise, in lift: RecordID, because reason: LiftEvent.Reason
    ) throws -> LiftSession {
        try resumeExercise(shown, in: lift)
        return try skipExercise(shown.id, in: lift, because: reason)
    }
}

extension Store {
    /// Saves the lifts that stayed open until their day was over, as of their last set. The watch does that itself with
    /// `endLift`, but only once it is opened, and until then the phone wouldn't know of a hard day.
    ///
    /// The last sets may still be on their way from a watch that is out of reach, so this waits longer. If one comes in
    /// later, it is added.
    ///
    /// A lift that is still coming from the server only looks open: its end can be in the part that isn't here yet.
    public func endLiftsLeftOpen(now: Date, in timeZone: TimeZone) throws {
        let open = try read { reader in
            let live = try reader.lifts().filter { $0.state == .live && $0.hasWork }
            guard !live.isEmpty else { return [LiftSession]() }
            let coming = try reader.liftsStillComing(now: now)
            return try live.filter { !coming.contains($0.id) }.compactMap { try reader.lift($0.id) }
        }.filter {
            $0.isLeftOpen(at: now, in: timeZone) && !$0.asksAboutDiscard
                && now.timeIntervalSince($0.lastActivity.date) >= 4 * LiftSession.longBreak
        }
        guard !open.isEmpty else { return }
        try write(now: now) { writer in
            for lift in open { try writer.finishLift(lift.id, at: lift.lastActivity.date) }
        }
    }

    /// What the lift would do to the next weights if it ended now. Nothing is saved.
    public func resultsSoFar(of lift: LiftSession, now: Date) throws -> [LiftResult] {
        struct Undo: Error {}
        var results: [LiftResult] = []
        do {
            try write(now: now) { writer in
                try writer.finishLift(lift.id)
                results = try writer.reader.results(of: lift.id)
                throw Undo()
            }
        } catch is Undo {}
        return results
    }
}
