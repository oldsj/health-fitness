/// A lift that was done, as far as choosing the next one goes.
public struct PastLift: Hashable, Codable, Sendable {
    public var workoutID: String
    public var date: LocalDate
    /// Of the plan after trimming.
    public var plannedSets: Int
    public var doneSets: Int
    /// Set when the engine left the order for this lift.
    public var departure: Departure?

    public init(
        workoutID: String, date: LocalDate, plannedSets: Int, doneSets: Int, departure: Departure? = nil
    ) {
        self.workoutID = workoutID
        self.date = date
        self.plannedSets = plannedSets
        self.doneSets = doneSets
        self.departure = departure
    }

    /// Half the work sets or more. Less, and the same workout stays next.
    public func countsAsDone(_ config: LiftConfig = LiftConfig()) -> Bool {
        doneSets > 0 && doneSets * 100 >= plannedSets * config.doneSharePercent
    }
}

/// The engine passed over the workout that was next.
public struct Departure: Hashable, Codable, Sendable {
    public enum Reason: String, Hashable, Codable, Sendable {
        case pain
        case keyRunTomorrow = "key_run_tomorrow"
        case sameMuscles = "same_muscles"
    }

    public var passedOver: String
    public var reason: Reason

    public init(passedOver: String, reason: Reason) {
        self.passedOver = passedOver
        self.reason = reason
    }
}

public struct WorkoutChoice: Hashable, Codable, Sendable {
    public var workoutID: String
    public var departure: Departure?
    /// Pass this on as `LiftNeeds.lightLegs`.
    public var lightLegs: Bool
}

extension LiftBook {
    /// The workout done longest ago, unless pain, a key run or tired muscles say otherwise.
    /// `past` is oldest first. The last lift and the last done one of each workout are enough.
    /// `recentMuscles` are the main muscles lifted in the last 48 hours.
    /// `nil` if the user has no workouts.
    public func nextWorkout(
        after past: [PastLift], on day: LocalDate, needs: LiftNeeds = LiftNeeds(),
        keyRunTomorrow: Bool = false,
        recentMuscles: Set<Muscle> = []
    ) -> WorkoutChoice? {
        struct Option {
            var id: String
            var lost = 0
            var left = 0
            var legs = 0
            var tired = 0
            var total: Int { max(1, lost + left) }
        }
        func lastDone(_ id: String) -> Int {
            past.lastIndex { $0.workoutID == id && $0.countsAsDone(config) } ?? -1
        }
        let order = workouts.enumerated().sorted {
            (lastDone($0.element.id), $0.offset) < (lastDone($1.element.id), $1.offset)
        }
        let options = order.map { entry -> Option in
            let (drafts, skipped) = drafts(for: entry.element, on: day, needs: needs)
            var option = Option(id: entry.element.id)
            for item in skipped {
                option.lost += entry.element.slots.first { $0.id == item.slotID }?.scheme.setCount ?? 0
            }
            for draft in drafts {
                let sets = draft.slot.scheme.setCount
                option.left += sets
                if draft.exercise.isLegs { option.legs += sets }
                if !draft.exercise.mainMuscles.isDisjoint(with: recentMuscles) { option.tired += sets }
            }
            return option
        }
        guard let next = options.first else { return nil }

        func choice(_ option: Option, _ reason: Departure.Reason? = nil) -> WorkoutChoice {
            WorkoutChoice(
                workoutID: option.id, departure: reason.map { Departure(passedOver: next.id, reason: $0) },
                lightLegs: keyRunTomorrow && option.legs > 0)
        }
        // Shares, not counts: losing 3 of 3 sets is worse than losing 4 of 7.
        func losesLess(_ a: Option, _ b: Option) -> Bool { a.lost * b.total < b.lost * a.total }
        if next.lost * 2 > next.total, let best = options.min(by: losesLess), losesLess(best, next) {
            return choice(best, .pain)
        }

        // These two never pass over the same workout twice running.
        let last = past.last?.departure
        if let last, last.passedOver == next.id, last.reason != .pain { return choice(next) }
        let others = options.dropFirst().filter { $0.left > 0 && $0.lost * 2 <= $0.total }
        if keyRunTomorrow, next.legs > 0, let best = others.min(by: { $0.legs < $1.legs }),
            best.legs * 2 <= next.legs
        {
            return choice(best, .keyRunTomorrow)
        }
        if next.tired > 0, let best = others.min(by: { $0.tired < $1.tired }), best.tired * 2 <= next.tired {
            return choice(best, .sameMuscles)
        }
        return choice(next)
    }
}

extension SetScheme {
    /// Work sets before any trimming.
    public var setCount: Int {
        switch self {
        case .straight(let sets): max(1, sets)
        case .topAndBackoff(let backoffs, _): 1 + max(0, backoffs)
        case .ramp(let percents): percents.count + 1
        }
    }
}
