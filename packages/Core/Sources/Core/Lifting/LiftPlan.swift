public struct PlannedSet: Hashable, Codable, Sendable {
    public var role: SetRole
    /// `nil` when the user still has to find one.
    public var weight: Weight?
    /// Reps that make the set a success.
    public var reps: Int
    /// Reps to try for. The same as `reps`, or more.
    public var aim: Int
    /// Seconds of rest before this set. 0 for warm-ups.
    public var restBefore: Int
}

public enum LiftNote: Hashable, Codable, Sendable {
    /// Lighter after this many days without it.
    case afterGap(days: Int, percent: Int)
    /// Lighter because of a sore area.
    case sore(area: BodyArea, percent: Int)
    /// "Stop if it goes over the limit."
    case stopIfOverLimit(area: BodyArea)
    case noIncrease(area: BodyArea)
    /// Done instead of another exercise.
    case insteadOf(exerciseID: String)
    case light
    /// The top set went up, but the back-off weight rounds to the same as last time.
    case backoffUnchanged
    /// The gym has nothing at or near this weight.
    case nothingToLoad
}

public struct PlannedExercise: Hashable, Codable, Sendable {
    public var slotID: String
    /// The substitute's, after a swap.
    public var exerciseID: String
    public var trackID: String
    public var warmUps: [PlannedSet]
    public var sets: [PlannedSet]
    /// Reps are seconds.
    public var isSeconds: Bool
    /// Pass this on when recording: nothing moves the weight.
    public var isHeld: Bool
    public var effortMax: Int?
    public var reason: WeightReason
    public var notes: [LiftNote]
    /// A sore area has a better choice. If the user takes it, plan again with this
    /// exercise in `LiftNeeds.avoidExercises`.
    public var swapOffer: LiftExercise.Substitute?
    public var last: LiftTrack.LastTime?
    /// How much lighter back-off sets are than the top set, in percent.
    public var backoffDrop: Int?
}

public struct SkippedExercise: Hashable, Codable, Sendable {
    public var slotID: String
    public var exerciseID: String
    /// The sore area, or `nil` if a doctor or physio said to avoid the exercise.
    public var area: BodyArea?
}

public struct LiftPlan: Hashable, Codable, Sendable {
    public var workoutID: String
    public var exercises: [PlannedExercise]
    /// Left out because of pain. Not part of today's plan, so never a miss.
    public var skipped: [SkippedExercise]
    public var cuts: [TimeCut]
    public var seconds: Int
    /// `false`: "This needs about 30 minutes."
    public var fits: Bool

    /// Whole minutes, for display.
    public var minutes: Int { (seconds + 30) / 60 }
    public var workSets: Int { exercises.reduce(0) { $0 + $1.sets.count } }
}

/// An exercise while the plan is being built, before warm-ups and rests.
struct LiftDraft {
    let slot: LiftSlot
    let exercise: LiftExercise
    let loads: LoadableWeights
    let isMain: Bool
    var plan: PlannedExercise
}

extension LiftBook {
    /// Today's version of a workout: sore areas, light days and gaps first, then cut to
    /// the time there is. `nil` if there is no such workout.
    public func plan(_ workoutID: String, on day: LocalDate, needs: LiftNeeds = LiftNeeds()) -> LiftPlan? {
        guard let workout = workout(workoutID) else { return nil }
        var (drafts, skipped) = drafts(for: workout, on: day, needs: needs)
        if let most = needs.mostSets { drafts = onlyNeeded(drafts, most) }
        let minutes = needs.minutes ?? workout.minutes ?? config.minutes
        return trim(
            drafts, toMinutes: minutes, keeping: needs.keptCuts, workoutID: workoutID, skipped: skipped)
    }

    func drafts(
        for workout: LiftWorkout, on day: LocalDate, needs: LiftNeeds
    ) -> (drafts: [LiftDraft], skipped: [SkippedExercise]) {
        var drafts: [LiftDraft] = []
        var skipped: [SkippedExercise] = []
        var taken = Set(workout.slots.map(\.exerciseID))
        for (index, slot) in workout.slots.enumerated() {
            guard let exercise = exercises[slot.exerciseID] else { continue }
            let isMain = slot.size.map { $0 == .main } ?? (index < 2)
            func draft(_ exercise: LiftExercise, _ trackID: String) -> LiftDraft? {
                self.draft(exercise, trackID: trackID, slot: slot, isMain: isMain, on: day, needs: needs)
            }
            func substitute() -> (LiftExercise.Substitute, LiftDraft)? {
                for candidate in exercise.substitutes where !taken.contains(candidate.exerciseID) {
                    if let other = exercises[candidate.exerciseID],
                        let draft = draft(other, candidate.trackID)
                    {
                        return (candidate, draft)
                    }
                }
                return nil
            }

            let limit = limit(on: exercise, needs: needs)
            if var plain = draft(exercise, slot.trackID) {
                if limit.offersSwap { plain.plan.swapOffer = substitute()?.0 }
                drafts.append(plain)
            } else if limit.kind != .skip, let (candidate, other) = substitute() {
                taken.insert(candidate.exerciseID)
                drafts.append(other)
                drafts[drafts.count - 1].plan.notes.insert(.insteadOf(exerciseID: exercise.id), at: 0)
            } else {
                skipped.append(SkippedExercise(slotID: slot.id, exerciseID: exercise.id, area: limit.area))
            }
        }
        return (drafts, skipped)
    }

    // MARK: Pain

    struct PainLimit {
        enum Kind: Equatable {
            case none, noIncrease
            case lighter(percent: Int)
            case swap, skip
        }
        var kind = Kind.none
        var area: BodyArea?
        var offersSwap = false
        /// Without anything lighter to load, the exercise is swapped or skipped.
        var mustBeLighter = false
    }

    /// The strictest limit of all the sore areas this exercise loads.
    func limit(on exercise: LiftExercise, needs: LiftNeeds) -> PainLimit {
        func rank(_ kind: PainLimit.Kind) -> Int {
            switch kind {
            case .none: 0
            case .noIncrease: 1
            case .lighter(let percent): 1 + percent
            case .swap: 1000
            case .skip: 1001
            }
        }
        var result = PainLimit()
        if needs.avoidExercises.contains(exercise.id) { result.kind = .swap }
        for (area, load) in exercise.areas.sorted(by: { $0.key < $1.key }) {
            guard let limit = needs.areas[area] else { continue }
            var found = PainLimit(area: area)
            switch (limit, load) {
            case (.stop, _): found.kind = .skip
            case (.avoid, .high): found.kind = .swap
            case (.avoid, .low):
                found.kind = .lighter(percent: config.worseCutPercent)
                found.mustBeLighter = true
            case (.goEasy, .high):
                found.kind = .lighter(percent: config.watchCutPercent)
                found.offersSwap = true
            case (.goEasy, .low), (.noIncrease, _): found.kind = .noIncrease
            }
            if rank(found.kind) > rank(result.kind) { result = found }
        }
        return result
    }

    // MARK: One exercise

    /// `nil` if a sore area rules the exercise out.
    private func draft(
        _ exercise: LiftExercise, trackID: String, slot: LiftSlot, isMain: Bool, on day: LocalDate,
        needs: LiftNeeds
    ) -> LiftDraft? {
        let limit = limit(on: exercise, needs: needs)
        if limit.kind == .swap || limit.kind == .skip { return nil }
        let loads = LoadableWeights(for: exercise, in: gym, config: config)
        let stored = tracks[trackID] ?? LiftTrack()
        let (track, gap) = stored.afterGap(on: day, loads: loads, config: config)
        let isLight = needs.mode == .light || (needs.lightLegs && exercise.isLegs)
        // Finding a first weight is no increase, so only a stricter limit stops it.
        let isFindingStart = track.weight == nil && limit.kind == .noIncrease
        let isHeld =
            isLight || needs.mode != .normal || needs.mostSets != nil
            || (limit.kind != .none && !isFindingStart)

        var notes: [LiftNote] = []
        if let gap, let last = stored.lastTrained {
            notes.append(.afterGap(days: day.days(since: last), percent: gap.percent))
        }

        var weight = track.weight
        if limit.kind != .none || needs.mode == .maintain || needs.mode == .taper || needs.mostSets != nil {
            weight = weight?.lighter(of: track.lastInEverySet)
        }
        weight = weight.flatMap { loads.fit($0) }
        if weight == nil, track.weight != nil { notes.append(.nothingToLoad) }

        let drop = min(
            max(slot.backoffDrop ?? config.backoffDrop, config.backoffDropMax),
            (slot.backoffDrop ?? config.backoffDrop) + track.extraBackoffDrop)
        var cut = 0
        if case .lighter(let percent) = limit.kind { cut = percent }
        if isLight {
            cut = max(cut, config.lightCutPercent)
            if case .topAndBackoff = slot.scheme { cut = max(cut, drop) }
            notes.append(.light)
        }
        if cut > 0, let full = weight {
            weight = loads.cut(full, percent: cut)
        }
        if limit.mustBeLighter {
            guard let weight, let full = track.weight,
                weight.isLighter(than: full.lighter(of: track.lastInEverySet))
            else { return nil }
        }
        if let area = limit.area {
            switch limit.kind {
            case .noIncrease: notes.append(.noIncrease(area: area))
            case .lighter(let percent): notes.append(.sore(area: area, percent: percent))
            default: break
            }
            if limit.mustBeLighter { notes.append(.stopIfOverLimit(area: area)) }
        }

        let lifts = Lifts(weight: weight, aims: isHeld ? [] : track.aims, drop: drop, loads: loads)
        var sets = isLight ? lifts.light(slot) : lifts.normal(slot)
        let third = isLight || needs.mode == .maintain ? (sets.count + 2) / 3 : 0
        remove(max(third, needs.mode == .taper ? sets.count / 2 : 0), from: &sets)

        if !isHeld, let last = track.lastWeight, let weight, last.isLighter(than: weight),
            let backoff = sets.first(where: { $0.role == .backoff })?.weight,
            loads.cut(last, percent: drop) == backoff
        {
            notes.append(.backoffUnchanged)
        }
        var hasBackoffs = false
        if case .topAndBackoff = slot.scheme { hasBackoffs = !isLight }

        return LiftDraft(
            slot: slot, exercise: exercise, loads: loads, isMain: isMain,
            plan: PlannedExercise(
                slotID: slot.id, exerciseID: exercise.id, trackID: trackID, warmUps: [], sets: sets,
                isSeconds: slot.target.isSeconds, isHeld: isHeld,
                effortMax: isLight ? config.lightEffortMax : nil, reason: track.reason, notes: notes,
                last: track.last,
                backoffDrop: hasBackoffs ? drop : nil))
    }

    /// The least that holds strength: 2 sets for legs, for push and for pull, in as few exercises as that takes, and
    /// then one more each while there are sets left. The other exercises are left out.
    ///
    /// The legs never get enough for `heavy_legs`, because the week counts on that.
    private func onlyNeeded(_ all: [LiftDraft], _ most: Int) -> [LiftDraft] {
        let ordered = all.filter(\.isMain) + all.filter { !$0.isMain }
        var sets: [String: Int] = [:]
        var covered: Set<MuscleKind> = [.other]
        func add(_ count: Int, to draft: LiftDraft) {
            let has = sets[draft.slot.id, default: 0]
            let legs = ordered.reduce(0) { $0 + ($1.exercise.isLegs ? sets[$1.slot.id, default: 0] : 0) }
            let room = min(
                draft.plan.sets.count - has, most - sets.values.reduce(0, +),
                draft.exercise.isLegs ? TrainingConfig().heavyLegSets - 1 - legs : .max)
            if min(count, room) > 0 { sets[draft.slot.id] = has + min(count, room) }
        }
        while true {
            // The first one of those that train most of what is still missing, such as a deadlift.
            let missing = ordered.map { $0.exercise.kinds.subtracting(covered).count }
            guard let most = missing.max(), most > 0, let index = missing.firstIndex(of: most) else { break }
            add(2, to: ordered[index])
            covered.formUnion(ordered[index].exercise.kinds)
        }
        for _ in 0..<most {
            for draft in ordered where sets[draft.slot.id] != nil { add(1, to: draft) }
        }
        // Too few exercises for all of them, or none for legs, push or pull.
        for draft in ordered { add(2, to: draft) }
        return all.compactMap { draft in
            guard let count = sets[draft.slot.id] else { return nil }
            var draft = draft
            remove(draft.plan.sets.count - count, from: &draft.plan.sets)
            return draft
        }
    }

    /// Takes sets off where they matter least. At least one stays.
    func remove(_ count: Int, from sets: inout [PlannedSet]) {
        for _ in 0..<min(count, sets.count - 1) {
            if sets[0].role == .ramp { sets.removeFirst() } else { sets.removeLast() }
        }
    }

    // MARK: During the workout

    /// The back-off weight once the top set is done. `nil` if the plan has none to change.
    /// Use it for sets that are still open and that the user hasn't changed.
    public func backoffWeight(after top: LiftSetResult, in plan: PlannedExercise) -> Weight? {
        guard let drop = plan.backoffDrop, let loads = loads(for: plan.exerciseID),
            let planned = plan.sets.first(where: { $0.role == .top })
        else { return nil }
        let reps = top.counted(oneSided: exercises[plan.exerciseID]?.oneSided ?? false)
        guard config.backoffFollowsActual, let reps, let lifted = top.weight ?? top.planned ?? planned.weight
        else {
            return planned.weight.flatMap { loads.cut($0, percent: drop) }
        }
        let isBadMiss = planned.reps - reps >= (plan.isSeconds ? 10 : 2)
        return loads.cut(lifted, percent: isBadMiss ? max(drop, config.backoffDropAfterTopMiss) : drop)
    }

    /// Seconds to rest after a work set. 0 after the last set of an exercise.
    public func rest(before next: PlannedSet?, missed: Bool, exerciseID: String) -> Int {
        guard let next, next.role != .warmup else { return 0 }
        guard missed else { return next.restBefore }
        return max(next.restBefore, exercises[exerciseID]?.restAfterMiss ?? config.restAfterMiss)
    }

    /// After two missed sets of the same exercise: 10% less for the rest, if the user wants it.
    public func lighterOffer(after sets: [LiftSetResult], target: RepTarget, exerciseID: String) -> Weight? {
        guard let exercise = exercises[exerciseID], let loads = loads(for: exerciseID) else { return nil }
        let missed = sets.filter { ($0.counted(oneSided: exercise.oneSided) ?? target.low) < target.low }
        guard missed.count == 2, let weight = missed.last?.lifted else { return nil }
        return loads.cut(weight, percent: config.cutPercent).flatMap { $0.isLighter(than: weight) ? $0 : nil }
    }
}

/// Builds the sets of one exercise at a given weight.
private struct Lifts {
    let weight: Weight?
    let aims: [Int]
    let drop: Int
    let loads: LoadableWeights

    private func set(_ role: SetRole, _ weight: Weight?, _ target: RepTarget, aim: Int? = nil) -> PlannedSet {
        PlannedSet(
            role: role, weight: weight, reps: target.low, aim: max(target.low, aim ?? 0), restBefore: 0)
    }

    private func aim(_ index: Int) -> Int? { index < aims.count ? aims[index] : nil }

    func normal(_ slot: LiftSlot) -> [PlannedSet] {
        switch slot.scheme {
        case .straight(let count):
            return (0..<max(1, count)).map { set(.work, weight, slot.target, aim: aim($0)) }
        case .topAndBackoff(let count, let reps):
            let backoff = weight.flatMap { loads.cut($0, percent: drop) }
            return [set(.top, weight, slot.target, aim: aim(0))]
                + (0..<max(0, count)).map { _ in set(.backoff, backoff, reps) }
        case .ramp(let percents):
            return percents.map { percent in
                set(
                    .ramp, weight.flatMap { loads.cut($0, percent: 100 - min(99, max(1, percent))) },
                    slot.target)
            } + [set(.ramp, weight, slot.target, aim: aim(0))]
        }
    }

    /// `weight` is already the light one. With a top set, every set uses it, for the
    /// lower of the two rep targets.
    func light(_ slot: LiftSlot) -> [PlannedSet] {
        guard case .topAndBackoff(let count, let reps) = slot.scheme else { return normal(slot) }
        let target = reps.low < slot.target.low ? reps : slot.target
        return (0...max(0, count)).map { _ in set(.work, weight, target) }
    }
}
