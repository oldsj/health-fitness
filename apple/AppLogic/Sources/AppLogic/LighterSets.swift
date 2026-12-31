import Core
import Store

// "One heavy set, then lighter ones", and the weight of every set in words.

/// How the sets of an exercise go, without the numbers.
public enum SetStyle: Hashable, Sendable {
    /// All the same.
    case straight
    /// A top set, then lighter ones.
    case top
    /// Each heavier than the one before.
    case ramp
}

extension SetScheme {
    public var style: SetStyle {
        switch self {
        case .straight: .straight
        case .topAndBackoff: .top
        case .ramp: .ramp
        }
    }

    /// Even steps up to the last set.
    public static func evenRamp(_ count: Int) -> SetScheme {
        .ramp(percents: (0..<count).map { max(40, 100 - 15 * (count - $0)) })
    }
}

extension LiftSlot {
    /// Goes over to another style, with as many sets as before. The same style changes nothing.
    ///
    /// The lighter sets get reps that fit the exercise, and the usual drop. docs/recommendation.md says why.
    public mutating func change(to style: SetStyle, _ exercise: SavedExercise?) {
        guard style != scheme.style else { return }
        let sets = max(2, scheme.setCount)
        switch style {
        case .straight: scheme = .straight(sets: sets)
        case .top:
            scheme = .topAndBackoff(backoffs: sets - 1, reps: lighterReps(isFast: exercise?.isFast == true))
        case .ramp: scheme = .evenRamp(sets - 1)
        }
    }

    /// A few more than in the top set, up to 8. A fast lift gets no more than the top set, and at most 3.
    private func lighterReps(isFast: Bool) -> RepTarget {
        if target.isSeconds { return target }
        if isFast { return RepTarget(min(3, target.low)) }
        return target.low >= 8 ? target : RepTarget(min(8, target.low + 3))
    }
}

extension SavedExercise {
    /// Lifted fast, so that tired reps are slow and untidy ones: cleans, snatches, jerks and the push press. By name,
    /// because the user can add exercises too.
    var isFast: Bool {
        let name = name.lowercased()
        return ["clean", "snatch", "jerk", "push press"].contains { name.contains($0) }
    }
}

extension LiftTrack.LastTime {
    /// The first set had the planned weight or more, and all after it were lighter.
    public var startedHeavy: Bool {
        guard let first = sets.first, sets.count > 1, let planned = first.planned, let heavy = first.lifted,
            !heavy.isLighter(than: planned)
        else { return false }
        return sets.dropFirst().allSatisfy { $0.lifted?.isLighter(than: planned) == true }
    }
}

extension NextLift {
    /// Today's sets of one exercise, if they went another way. `nil` if a sore spot or the time takes it out.
    public func planned(_ slot: LiftSlot, on day: LocalDate) -> PlannedExercise? {
        var book = book
        guard let workout = book.workouts.firstIndex(where: { $0.id == plan.workoutID }),
            let index = book.workouts[workout].slots.firstIndex(where: { $0.id == slot.id })
        else { return nil }
        book.workouts[workout].slots[index].scheme = slot.scheme
        return book.plan(plan.workoutID, on: day, needs: needs)?.exercises.first { $0.slotID == slot.id }
    }
}

// MARK: Words

extension PlannedExercise {
    /// Every work set: "135 lb × 3, then 3 × 3 at 120 lb".
    ///
    /// - Parameters:
    ///   - slot: For the top of a rep range. Without it only what to try for shows.
    ///   - seconds: What stands behind a hold.
    public func setsInWords(
        _ exercise: LiftExercise, slot: LiftSlot? = nil, seconds: String = " s", weight: (Weight) -> String
    ) -> String {
        var groups: [[PlannedSet]] = []
        for set in sets {
            if let last = groups.last?.last, last.weight == set.weight, last.role == set.role,
                last.reps == set.reps
            {
                groups[groups.count - 1].append(set)
            } else {
                groups.append([set])
            }
        }
        return groups.map { group in
            // What to try for, which can be more than what is needed.
            let aims = group.map { max($0.reps, $0.aim) }
            let isSame = Set(aims).count == 1
            let most = slot?.most(group[0]) ?? 0
            let reps =
                (isSame
                    ? Set(aims) == [group[0].reps] && most > aims[0] ? "\(aims[0])–\(most)" : "\(aims[0])"
                    : aims.map(String.init).joined(separator: ", "))
                + (isSeconds ? seconds : "") + (exercise.oneSided ? " each side" : "")
            let load = group[0].weight.map(weight)
            if group.count == 1, let load { return "\(load) × \(reps)" }
            return (isSame ? "\(group.count) × \(reps)" : "\(group.count) sets of \(reps)")
                + (load.map { " at \($0)" } ?? "")
        }.joined(separator: ", then ")
    }

    /// "Warm-up: 45 lb × 5, 55 lb × 5, 80 lb × 3". `nil` without any.
    public func warmUpInWords(weight: (Weight) -> String) -> String? {
        guard !warmUps.isEmpty else { return nil }
        return "Warm-up: "
            + warmUps.map { set in
                // A line never ends in the middle of a set.
                (set.weight.map { "\(weight($0)) × \(set.reps)" } ?? "\(set.reps) reps")
                    .replacing(" ", with: "\u{A0}")
            }.joined(separator: ", ")
    }
}

extension LiftSlot {
    /// The top of the range that a set is in.
    fileprivate func most(_ set: PlannedSet) -> Int? {
        if case .topAndBackoff(_, let reps) = scheme, set.role == .backoff { return reps.high }
        return target.low == set.reps ? target.high : nil
    }
}
