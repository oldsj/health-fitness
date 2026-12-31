/// Seconds that each part of a lift takes.
public struct LiftTimes: Hashable, Codable, Sendable {
    public var warmUp: Int
    public var workSet: Int
    public var changeOfExercise: Int

    public init(warmUp: Int = 40, workSet: Int = 45, changeOfExercise: Int = 120) {
        self.warmUp = warmUp
        self.workSet = workSet
        self.changeOfExercise = changeOfExercise
    }
}

/// One cut to fit the time. The user can undo each by itself.
public enum TimeCut: Hashable, Codable, Sendable {
    /// Rests of the smaller exercises and of back-off sets.
    case shorterRests
    case fewerSets(slotID: String, sets: Int)
    case dropped(slotID: String)
    case fewerBackoffs(slotID: String, backoffs: Int)
}

extension LiftBook {
    /// Cuts in the fixed order of docs/recommendation.md, stopping as soon as it fits.
    func trim(
        _ all: [LiftDraft], toMinutes minutes: Int, keeping kept: Set<TimeCut>, workoutID: String,
        skipped: [SkippedExercise]
    ) -> LiftPlan {
        var drafts = all
        var cuts: [TimeCut] = []
        var plan = assemble(drafts, shortRests: false)

        /// Returns `true` once the plan fits.
        func fits() -> Bool { seconds(of: plan) <= minutes * 60 }
        func cut(_ cut: TimeCut, _ change: (inout [LiftDraft]) -> Void) {
            guard !kept.contains(cut) else { return }
            change(&drafts)
            cuts.append(cut)
            plan = assemble(drafts, shortRests: cuts.contains(.shorterRests))
        }
        func cutSets(of slotID: String, to count: Int) {
            cut(.fewerSets(slotID: slotID, sets: count)) { drafts in
                guard let index = drafts.firstIndex(where: { $0.slot.id == slotID }) else { return }
                remove(drafts[index].plan.sets.count - count, from: &drafts[index].plan.sets)
            }
        }
        func drop(_ slotID: String) {
            cut(.dropped(slotID: slotID)) { $0.removeAll { $0.slot.id == slotID } }
        }

        // 1. Rests.
        if !fits(), seconds(of: assemble(drafts, shortRests: true)) < seconds(of: plan) {
            cut(.shorterRests) { _ in }
        }
        // 2. Optional exercises. Something always stays.
        for draft in all.reversed() where draft.slot.isOptional && drafts.count > 1 && !fits() {
            drop(draft.slot.id)
        }
        // 3. Smaller exercises to 2 sets.
        for draft in drafts.reversed() where !draft.isMain && draft.plan.sets.count > 2 && !fits() {
            cutSets(of: draft.slot.id, to: 2)
        }
        // 4. Smaller exercises, but one leg, one push and one pull stay.
        for draft in drafts.reversed() where !draft.isMain && drafts.count > 1 && !fits() {
            let others = drafts.filter { $0.slot.id != draft.slot.id }
            let covered = others.reduce(into: Set<MuscleKind>()) { $0.formUnion($1.exercise.kinds) }
            if draft.exercise.kinds.subtracting([.other]).isSubset(of: covered) { drop(draft.slot.id) }
        }
        // 5. Back-off sets, one at a time.
        for draft in drafts.reversed() {
            let count = draft.plan.sets.count { $0.role == .backoff }
            for left in (0..<count).reversed() where !fits() {
                let step = TimeCut.fewerBackoffs(slotID: draft.slot.id, backoffs: left)
                if kept.contains(step) { break }
                cut(step) { drafts in
                    guard let index = drafts.firstIndex(where: { $0.slot.id == draft.slot.id }) else {
                        return
                    }
                    drafts[index].plan.sets.removeLast()
                }
            }
        }
        // 6. Main straight sets to 2.
        for draft in drafts.reversed()
        where draft.isMain && draft.plan.sets.allSatisfy({ $0.role == .work }) && draft.plan.sets.count > 2
            && !fits()
        {
            cutSets(of: draft.slot.id, to: 2)
        }

        return LiftPlan(
            workoutID: workoutID, exercises: plan, skipped: skipped, cuts: cuts, seconds: seconds(of: plan),
            fits: fits())
    }

    func seconds(of plan: [PlannedExercise]) -> Int {
        let sets = plan.reduce(0) { total, exercise in
            total + exercise.warmUps.count * times.warmUp
                + exercise.sets.reduce(0) { $0 + times.workSet + $1.restBefore }
        }
        return sets + max(0, plan.count - 1) * times.changeOfExercise
    }

    /// Adds warm-ups and rests, which depend on what comes before and what was cut.
    private func assemble(_ drafts: [LiftDraft], shortRests: Bool) -> [PlannedExercise] {
        var worked: Set<Muscle> = []
        return drafts.map { draft in
            var plan = draft.plan
            let isWarm =
                !draft.exercise.mainMuscles.isEmpty && draft.exercise.mainMuscles.isSubset(of: worked)
            plan.warmUps = warmUps(for: draft, isWarm: isWarm)
            worked.formUnion(draft.exercise.mainMuscles.union(draft.exercise.helperMuscles))

            let isLong = draft.isMain || draft.exercise.needsLongRest
            let rest = draft.exercise.rest ?? (isLong ? config.rest : config.restSmaller)
            for index in plan.sets.indices {
                var seconds = index == 0 && plan.warmUps.isEmpty ? 0 : rest
                if shortRests, plan.sets[index].role != .top {
                    if !draft.isMain { seconds = min(seconds, config.trimmedRestSmaller) }
                    if plan.sets[index].role == .backoff { seconds = min(seconds, config.trimmedRestBackoff) }
                }
                plan.sets[index].restBefore = seconds
            }
            return plan
        }
    }

    /// Worked out from the first work set. None for bodyweight exercises.
    private func warmUps(for draft: LiftDraft, isWarm: Bool) -> [PlannedSet] {
        guard draft.exercise.warmsUp, let work = draft.plan.sets.first?.weight, work.milli > 0,
            draft.exercise.equipment != .added
        else { return [] }
        var steps = [(percent: 50, reps: 5), (percent: 75, reps: 3)]
        if draft.exercise.equipment == .barbell {
            // 0% is the empty bar, the lightest there is.
            steps = [
                (percent: 0, reps: 5), (percent: 40, reps: 5), (percent: 60, reps: 3), (percent: 80, reps: 2),
            ]
        }
        var result: [PlannedSet] = []
        for step in steps {
            guard let weight = draft.loads.nearest(work.mass / 100 * Int64(step.percent)),
                weight.isLighter(than: work)
            else { continue }
            if let before = result.last?.weight, weight.mass - before.mass < work.mass / 100 * 10 { continue }
            result.append(
                PlannedSet(role: .warmup, weight: weight, reps: step.reps, aim: step.reps, restBefore: 0))
        }
        return isWarm ? result.suffix(1) : result
    }
}
