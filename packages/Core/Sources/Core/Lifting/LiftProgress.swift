/// One planned work set and what became of it.
public struct LiftSetResult: Hashable, Codable, Sendable {
    public var role: SetRole
    public var planned: Weight?
    /// `nil` means the planned weight.
    public var weight: Weight?
    /// Reps, or seconds for a hold. `nil` means the set wasn't done. 0 is a try that failed.
    public var reps: Int?
    /// The second side of a one-sided exercise.
    public var otherSideReps: Int?

    public init(
        _ role: SetRole = .work, planned: Weight? = nil, weight: Weight? = nil, reps: Int?,
        otherSideReps: Int? = nil
    ) {
        self.role = role
        self.planned = planned
        self.weight = weight
        self.reps = reps
        self.otherSideReps = otherSideReps
    }

    public var lifted: Weight? { weight ?? planned }

    /// The reps that count: the weaker side, and only once both sides are done.
    public func counted(oneSided: Bool) -> Int? {
        guard oneSided else { return reps }
        guard let reps, let otherSideReps else { return nil }
        return min(reps, otherSideReps)
    }
}

public struct LiftExerciseResult: Hashable, Codable, Sendable {
    /// Every work set of today's plan, in order. Sets trimmed before the start are not
    /// part of it. Sets dropped or never logged are, without reps.
    public var sets: [LiftSetResult]
    /// Rating of the last set, 1 to 10.
    public var effort: Double?
    /// From the plan: a light day, or a sore area held the weight back.
    public var isHeld: Bool
    public var stoppedForPain: Bool

    public init(
        sets: [LiftSetResult], effort: Double? = nil, isHeld: Bool = false, stoppedForPain: Bool = false
    ) {
        self.sets = sets
        self.effort = effort
        self.isHeld = isHeld
        self.stoppedForPain = stoppedForPain
    }
}

/// The raw values are the ones stored with each exercise of a session.
public enum LiftOutcome: String, Hashable, Codable, Sendable {
    case success, missed, fewer, skipped, held
}

/// A question or tip for the user. Nothing changes unless they say so.
public enum LiftSuggestion: Hashable, Codable, Sendable {
    /// Fewer sets three times running: "Make 2 sets the plan?"
    case planFewerSets(Int)
    /// Skipped three times running.
    case swapOrRemove
    /// A smaller step, two successes per step, a rep range, or top and back-off sets.
    case tryAnotherWayForward
    case normalBackoffDrop
}

public struct LiftTrackUpdate: Hashable, Codable, Sendable {
    public var track: LiftTrack
    public var outcome: LiftOutcome
    public var suggestions: [LiftSuggestion] = []
}

extension LiftTrack {
    /// The track after a session. `self` is the track as stored before it.
    public func recording(
        _ result: LiftExerciseResult, on day: LocalDate, slot: LiftSlot, exercise: LiftExercise,
        loads: LoadableWeights, config: LiftConfig = LiftConfig()
    ) -> LiftTrackUpdate {
        let sets = result.sets.filter { $0.role != .warmup }
        let done = sets.filter { $0.counted(oneSided: exercise.oneSided) != nil }
        if done.isEmpty {
            var update = LiftTrackUpdate(track: self, outcome: .skipped)
            if !result.stoppedForPain, !result.isHeld {
                update.track.skipsInARow += 1
                if update.track.skipsInARow == 3 { update.suggestions = [.swapOrRemove] }
            }
            return update
        }

        var update = LiftTrackUpdate(track: afterGap(on: day, loads: loads, config: config).0, outcome: .held)
        update.track.lastTrained = day
        update.track.isFromElsewhere = nil
        update.track.skipsInARow = 0
        if result.isHeld || result.stoppedForPain { return update }

        update.track.last = LastTime(date: day, sets: done)
        let judge = Judge(
            sets: Self.deciding(sets, scheme: slot.scheme), target: slot.target,
            effort: result.effort, day: day, isStraight: slot.scheme.style == 0, exercise: exercise,
            loads: loads,
            config: config)
        judge.apply(to: &update)
        if case .topAndBackoff(_, let target) = slot.scheme {
            judge.applyBackoffs(sets.filter { $0.role == .backoff }, target: target, slot: slot, to: &update)
        }
        return update
    }

    /// The sets that move the weight: all straight sets, the top set, or the last ramp set.
    private static func deciding(_ sets: [LiftSetResult], scheme: SetScheme) -> [LiftSetResult] {
        switch scheme {
        case .straight: sets
        case .topAndBackoff: sets.filter { $0.role == .top }
        case .ramp: Array(sets.suffix(1))
        }
    }
}

/// Judges one exercise of one session against that day's plan.
private struct Judge {
    let sets: [LiftSetResult]
    let target: RepTarget
    let effort: Double?
    let day: LocalDate
    let isStraight: Bool
    let exercise: LiftExercise
    let loads: LoadableWeights
    let config: LiftConfig

    private func reps(_ set: LiftSetResult) -> Int? { set.counted(oneSided: exercise.oneSided) }

    private func lightest(_ sets: [LiftSetResult]) -> Weight? {
        sets.compactMap(\.lifted).min { $0.isLighter(than: $1) }
    }

    func apply(to update: inout LiftTrackUpdate) {
        let isEarly = update.track.sessions < 2
        update.track.sessions += 1

        let done = sets.filter { reps($0) != nil }
        let missed = done.filter { reps($0)! < target.low }
        // An older session that is corrected or arrives late changes the track under this one. This one is
        // still judged from the weight it was planned with, and the next one goes on from there.
        if let planned = done.first?.planned, planned != update.track.weight.flatMap({ loads.fit($0) }) {
            update.track.moveTo(planned, because: .start)
        }
        let isLighter = choseLighter(done, update.track)
        // The rating is of the last set, so an easy one says nothing about the plan if that set was lighter.
        if isEarly, !isLighter, let effort, effort <= 6 { update.track.doubleNextStep = true }
        if isLighter {
            update.outcome = keepPlan(done, missed: missed, track: &update.track)
        } else if update.track.weight == nil {
            update.outcome = foundStart(done, missed: missed, track: &update.track)
        } else if !missed.isEmpty {
            update.outcome = .missed
            miss(done, update: &update)
        } else if done.count < sets.count || done.isEmpty {
            update.outcome = .fewer
            update.track.reason = .sameAfterFewerSets
            if let weight = lightest(done) { update.track.lastWeight = weight }
        } else {
            update.outcome = .success
            update.track.misses = 0
            succeed(done, update: &update)
        }

        if update.outcome == .fewer {
            update.track.fewerInARow += 1
            if update.track.fewerInARow == 3, isStraight {
                update.suggestions.append(.planFewerSets(done.count))
            }
        } else {
            update.track.fewerInARow = 0
        }
    }

    /// In a plan of equal sets: whatever had the planned weight or more was made, and other sets were lighter. So the
    /// plan is right, and the user wanted less for the rest. In any order.
    private func choseLighter(_ done: [LiftSetResult], _ track: LiftTrack) -> Bool {
        guard isStraight, let stored = track.weight else { return false }
        let planned = done.first?.planned ?? stored
        let heavy = done.filter { !($0.lifted ?? planned).isLighter(than: planned) }
        return !heavy.isEmpty && heavy.count < done.count && heavy.allSatisfy { reps($0)! >= target.low }
    }

    /// The weight stays. One heavy set doesn't show that all of them would go well, so it doesn't go up, and earlier
    /// misses still count. The lighter sets can't be a miss, because the plan never asked for them.
    private func keepPlan(_ done: [LiftSetResult], missed: [LiftSetResult], track: inout LiftTrack)
        -> LiftOutcome
    {
        track.lighterInARow = 0
        track.lastWeight = done.first?.planned ?? track.weight
        guard done.count == sets.count else {
            track.reason = .sameAfterFewerSets
            return .fewer
        }
        track.reason = .backToPlanned
        return missed.isEmpty ? .success : .held
    }

    /// The heaviest set that was made is the starting weight.
    private func foundStart(_ done: [LiftSetResult], missed: [LiftSetResult], track: inout LiftTrack)
        -> LiftOutcome
    {
        let made = done.filter { reps($0)! >= target.low }.compactMap(\.lifted)
        if let heaviest = made.max(by: { $0.isLighter(than: $1) }) {
            track.moveTo(heaviest, because: .start)
            track.lastWeight = heaviest
            return .success
        }
        if let tried = lightest(missed) {
            track.moveTo(loads.cut(tried, percent: config.cutPercent) ?? tried, because: .start)
            track.lastWeight = tried
        }
        return missed.isEmpty ? .fewer : .missed
    }

    private func miss(_ done: [LiftSetResult], update: inout LiftTrackUpdate) {
        guard let stored = update.track.weight else { return }
        let planned = done.compactMap(\.planned).first ?? stored
        // The heaviest try decides, so going lighter for the last sets changes nothing.
        let lifted = done.compactMap(\.lifted).max { $0.isLighter(than: $1) } ?? planned
        update.track.lighterInARow = 0
        update.track.lastWeight = lifted
        update.track.misses += 1

        // A miss above the plan falls back to the plan. A miss below it stays below.
        let weight = lifted.isLighter(than: planned) ? lifted : stored
        if update.track.misses < config.missLimit {
            let reason = WeightReason.sameAfterMiss(misses: update.track.misses)
            if weight == stored {
                update.track.reason = reason
            } else {
                update.track.moveTo(weight, because: reason)
            }
            update.track.aims = []
            aimForMore(than: done, update: &update)
            return
        }
        update.track.misses = 0
        update.track.returnTo = nil
        let cut = loads.cut(weight, percent: config.cutPercent) ?? weight
        update.track.moveTo(cut, because: .cutAfterMisses(from: weight))
        if let last = update.track.lastCut, day.days(since: last.date) <= config.stuckDays,
            isAboutTheSame(weight, last.from)
        {
            update.suggestions.append(.tryAnotherWayForward)
            update.track.lastCut = nil
        } else {
            update.track.lastCut = LiftTrack.Cut(from: weight, date: day)
        }
    }

    private func isAboutTheSame(_ a: Weight, _ b: Weight) -> Bool {
        abs(a.mass - b.mass) <= abs(b.mass) / 100 * Int64(config.stuckPercent)
    }

    private func succeed(_ done: [LiftSetResult], update: inout LiftTrackUpdate) {
        guard let stored = update.track.weight else { return }
        let planned = done.first?.planned ?? stored
        let lifted = lightest(done) ?? planned
        update.track.lastWeight = lifted

        if lifted.isLighter(than: planned) {
            update.track.lighterInARow += 1
            guard update.track.lighterInARow >= 2 else {
                update.track.reason = .backToPlanned
                return
            }
        }
        update.track.lighterInARow = 0
        // Lifted as suggested: keep the weight as it was stored, so changing units adds no rounding.
        if lifted != planned { update.track.moveTo(lifted, because: .start) }

        guard done.allSatisfy({ reps($0)! >= target.high }) else {
            update.track.reason = .moreReps
            aimForMore(than: done, update: &update)
            return
        }
        update.track.successes += 1
        update.track.aims = done.map { _ in target.high }
        if let effort, effort >= 9.5, !update.track.repeatedAfterHardSet {
            update.track.repeatedAfterHardSet = true
            update.track.reason = .sameAfterHardSet
            return
        }
        guard update.track.successes >= exercise.successesPerStep ?? config.successesPerStep else {
            update.track.reason = .sameUntilMoreSuccesses
            return
        }
        stepUp(from: lifted, done: done, update: &update)
    }

    private func stepUp(from lifted: Weight, done: [LiftSetResult], update: inout LiftTrackUpdate) {
        guard var next = loads.up(from: lifted) else {
            update.track.reason = .heaviestThereIs
            return
        }
        // Not for a weight the user has lifted before, and not for added weight, where a
        // small step is a big share of a small number.
        let isBig =
            !loads.isAdded && update.track.returnTo == nil
            && next.mass > lifted.mass / 100 * Int64(100 + config.bigStepPercent)
        if isBig {
            let goal = target.high + config.bigStepExtraReps * target.oneRep
            guard done.allSatisfy({ reps($0)! >= goal }) else {
                update.track.aims = done.map { _ in goal }
                update.track.reason = .extraReps(before: next)
                return
            }
        } else if let two = loads.up(from: lifted, steps: 2) {
            if let returnTo = update.track.returnTo {
                // Double steps, but not past the old weight.
                if !returnTo.isLighter(than: two) {
                    next = two
                } else if next.isLighter(than: returnTo), let old = loads.fit(returnTo),
                    next.isLighter(than: old)
                {
                    next = old
                }
            } else if update.track.doubleNextStep {
                next = two
            }
        }
        update.track.doubleNextStep = false
        if let returnTo = update.track.returnTo, !next.isLighter(than: loads.fit(returnTo) ?? returnTo) {
            update.track.returnTo = nil
        }
        update.track.moveTo(next, because: .stepUp(from: lifted))
    }

    /// Within a rep range: one more rep per set, up to the top. Also notices when that stalls.
    private func aimForMore(than done: [LiftSetResult], update: inout LiftTrackUpdate) {
        guard target.isRange else { return }
        update.track.aims = done.map { min(target.high, max(target.low, reps($0)! + target.oneRep)) }
        guard done.count == sets.count else { return }
        let total = done.reduce(0) { $0 + reps($1)! }
        guard let best = update.track.bestReps, total <= best else {
            update.track.bestReps = total
            update.track.sessionsWithoutMoreReps = 0
            return
        }
        update.track.sessionsWithoutMoreReps += 1
        if update.track.sessionsWithoutMoreReps == config.stuckSessions {
            update.suggestions.append(.tryAnotherWayForward)
        }
    }

    func applyBackoffs(
        _ backoffs: [LiftSetResult], target: RepTarget, slot: LiftSlot, to update: inout LiftTrackUpdate
    ) {
        let done = backoffs.compactMap(reps)
        if done.contains(where: { $0 < target.low }) {
            update.track.cleanBackoffsInARow = 0
            update.track.backoffMissesInARow += 1
            if update.track.backoffMissesInARow == 2 {
                update.track.backoffMissesInARow = 0
                let room = max(0, config.backoffDropMax - (slot.backoffDrop ?? config.backoffDrop))
                update.track.extraBackoffDrop = min(
                    room, update.track.extraBackoffDrop + config.backoffDropGrowth)
            }
        } else if !backoffs.isEmpty, done.count == backoffs.count {
            update.track.backoffMissesInARow = 0
            guard update.track.extraBackoffDrop > 0 else { return }
            update.track.cleanBackoffsInARow += 1
            if update.track.cleanBackoffsInARow == 3 {
                update.track.cleanBackoffsInARow = 0
                update.suggestions.append(.normalBackoffDrop)
            }
        }
    }
}
