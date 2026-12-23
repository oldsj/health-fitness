/// Numbers for the week and for one exercise of one day. Converted only here, for display.
extension LiftExercise {
    /// Weight that was moved, in `unit`. `nil` for a bodyweight exercise without a body
    /// weight from the last 60 days.
    func load(of set: LiftSetResult, bodyWeight: Weight?, in unit: WeightUnit) -> Double? {
        guard let lifted = set.lifted else { return nil }
        guard equipment == .added else { return lifted.value(in: unit) }
        return bodyWeight.map { $0.value(in: unit) + lifted.value(in: unit) }
    }

    /// Best estimated one-rep max of the sets, from sets of 1 to 12 reps.
    public func estimatedMax(_ sets: [LiftSetResult], bodyWeight: Weight? = nil, in unit: WeightUnit)
        -> Double?
    {
        sets.compactMap { set in
            guard set.role != .warmup, let reps = set.counted(oneSided: oneSided), (1...12).contains(reps),
                let load = load(of: set, bodyWeight: bodyWeight, in: unit)
            else { return nil }
            return reps == 1 ? load : load * (1 + Double(reps) / 30)
        }.max()
    }

    /// Weight times reps over the work sets. Two dumbbells count twice. `nil` when a
    /// weight is unknown.
    public func volume(_ sets: [LiftSetResult], bodyWeight: Weight? = nil, in unit: WeightUnit) -> Double? {
        var total = 0.0
        for set in sets where set.role != .warmup {
            guard let reps = set.counted(oneSided: oneSided) else { continue }
            guard let load = load(of: set, bodyWeight: bodyWeight, in: unit) else { return nil }
            total += load * Double(reps) * (equipment == .dumbbells ? 2 : 1)
        }
        return total
    }
}

extension LiftBook {
    public struct DoneExercise: Hashable, Sendable {
        public var exerciseID: String
        /// Work sets done, back-off sets included.
        public var sets: Int
        public var effort: Double?

        public init(exerciseID: String, sets: Int, effort: Double? = nil) {
            self.exerciseID = exerciseID
            self.sets = sets
            self.effort = effort
        }
    }

    /// Hard sets per muscle: 1 for the main muscles, 0.5 for helpers.
    public func hardSets(_ done: [DoneExercise]) -> [Muscle: Double] {
        var result: [Muscle: Double] = [:]
        for item in done {
            guard let exercise = exercises[item.exerciseID] else { continue }
            for muscle in exercise.mainMuscles { result[muscle, default: 0] += Double(item.sets) }
            for muscle in exercise.helperMuscles.subtracting(exercise.mainMuscles) {
                result[muscle, default: 0] += Double(item.sets) / 2
            }
        }
        return result
    }

    /// `heavy_legs` for a lift logged here: 4 leg sets or more at effort 7 or higher, or not rated.
    public func isHeavyOnLegs(_ done: [DoneExercise]) -> Bool {
        done.reduce(0) { total, item in
            guard exercises[item.exerciseID]?.isLegs == true, item.effort ?? 10 >= 7 else { return total }
            return total + item.sets
        } >= 4
    }
}
