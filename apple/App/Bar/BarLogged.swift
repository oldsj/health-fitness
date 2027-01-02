import AppLogic
import Core
import Store

/// A set of a finished lift that a video can belong to.
struct LoggedBarSet: Hashable, Identifiable, Sendable {
    let lift: RecordID
    /// Of the set.
    let id: RecordID
    let exercise: String
    /// "Set 2"
    let name: String
    let isWarmup: Bool
    let weight: String?
    let reps: Int
    let day: String
    let shape: BarSet.Shape

    /// "Set 2 · 3 × 60 kg"
    var words: String {
        name + " · " + (weight.map { "\(reps) × \($0)" } ?? repWords(reps))
    }
}

extension LiftSession {
    /// The sets that were done, of the exercises whose bar can be followed.
    var barSets: [LoggedBarSet] {
        exercises.flatMap { exercise -> [LoggedBarSet] in
            guard let shape = BarSet.Shape(exercise.plan) else { return [] }
            return exercise.doneSets.map { set, name, reps in
                LoggedBarSet(
                    lift: id, id: set.id, exercise: exercise.plan.name, name: name,
                    isWarmup: set.role == .warmup, weight: set.weight?.text, reps: reps,
                    day: day.date.text(), shape: shape)
            }
        }
    }

    /// The sets that were done, of the exercises whose speed the watch can give.
    var wristSets: [LoggedWristSet] {
        exercises.flatMap { exercise -> [LoggedWristSet] in
            guard let kind = WristLift(exercise.plan) else { return [] }
            return exercise.doneSets.map { set, name, reps in
                LoggedWristSet(
                    id: set.id, exercise: kind, reps: reps,
                    words: "\(exercise.plan.name), \(name.lowercased()) · "
                        + (set.weight.map { "\(reps) × \($0.text)" } ?? repWords(reps)))
            }
        }
    }
}

extension LiftSession.Exercise {
    /// With "Set 2", or only "Set" if there is no other one.
    fileprivate var doneSets: [(set: LiftSession.Set, name: String, reps: Int)] {
        var counts: [SetRole: Int] = [:]
        return sets.compactMap { set in
            counts[set.role, default: 0] += 1
            guard set.state == .done, let result = set.result, result.reps > 0 else { return nil }
            let hasMore = sets.count { $0.role == set.role } > 1
            return (set, set.role.name + (hasMore ? " \(counts[set.role] ?? 1)" : ""), result.reps)
        }
    }
}

extension [LoggedBarSet] {
    /// Filled in only if there is no doubt: the lift has one set that isn't a warm-up.
    var onlyOne: LoggedBarSet? {
        let work = filter { !$0.isWarmup }
        return work.count == 1 ? work[0] : nil
    }
}

extension BarSet.Shape {
    /// `nil` for an exercise that the reader doesn't know. A hang clean doesn't start on the floor, a clean and jerk
    /// goes on after the catch, and an overhead press goes up first.
    fileprivate init?(_ plan: ExercisePlan) {
        guard plan.exercise.equipment == .barbell else { return nil }
        // The app's own name if it knows the exercise, because the user may have renamed it.
        let known = KnownExercise.all.first { $0.id.text == plan.exercise.id }
        switch (known?.name ?? plan.name).lowercased() {
        case "power clean", "clean": self = .clean
        case "squat", "front squat", "pause squat", "box squat", "safety bar squat", "overhead squat",
            "zercher squat", "bench press", "incline bench press", "decline bench press",
            "pause bench press",
            "wide grip bench press", "close grip bench press", "floor press":
            self = .loweredFirst
        default: return nil
        }
    }
}

func repWords(_ count: Int) -> String { count == 1 ? "1 rep" : "\(count) reps" }
