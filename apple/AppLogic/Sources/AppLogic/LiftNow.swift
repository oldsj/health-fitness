import Core
import Foundation
import Store

// What the watch asks a lift under way. The screens only draw the answers.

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

    /// Nobody has logged a set for this long, so the user probably forgot to finish.
    public static let forgottenAfter = 60.0 * 60
    /// The same once every set is done.
    private static let overAfter = 10.0 * 60

    public func isForgotten(at now: Date) -> Bool {
        state == .live && now.timeIntervalSince(lastActivity.date) >= Self.forgottenAfter
    }

    /// When a lift that is finished now was over: at its last set, if that was long ago. `nil` means now.
    public func end(finishedAt now: Date) -> Date? {
        let last = lastActivity.date
        let limit = current == nil ? Self.overAfter : Self.forgottenAfter
        return now.timeIntervalSince(last) >= limit ? last : nil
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
    public func log(
        _ set: LiftSession.Set, reps: Int, in lift: LiftSession, effort: Double? = nil
    ) throws -> LiftSession {
        let isOneSided = lift.exercise(of: set.id)?.plan.exercise.oneSided == true
        return try logSet(
            set.id, in: lift.id, reps: reps, otherSideReps: isOneSided ? reps : nil, effort: effort)
    }

    /// Ends a lift now, or as of its last set if that was long ago. Warm-ups alone are no lift: they would count as a
    /// day with heavy legs, so then it is discarded.
    public func endLift(_ lift: LiftSession, now: Date) throws -> LiftSession {
        guard lift.hasWork else { return try discardLift(lift) }
        return try finishLift(lift.id, at: lift.end(finishedAt: now))
    }

    /// The reason for a skip that was already saved without one.
    public func explainSkip(
        of exercise: RecordID, in lift: RecordID, because reason: LiftEvent.Reason
    ) throws -> LiftSession {
        try resumeExercise(exercise, in: lift)
        return try skipExercise(exercise, in: lift, because: reason)
    }
}

extension Store {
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
