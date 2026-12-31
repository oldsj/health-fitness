public enum MuscleKind: Hashable, Codable, Sendable {
    case legs, push, pull, other
}

public enum Muscle: String, Hashable, Codable, Sendable, CaseIterable {
    case quads, hamstrings, glutes, calves
    case chest, shoulders, triceps
    case back, biceps
    case core

    public var kind: MuscleKind {
        switch self {
        case .quads, .hamstrings, .glutes, .calves: .legs
        case .chest, .shoulders, .triceps: .push
        case .back, .biceps: .pull
        case .core: .other
        }
    }
}

public enum LiftEquipment: String, Hashable, Codable, Sendable {
    case barbell
    /// Weight per hand.
    case dumbbells
    case machine
    /// Bodyweight, with weight added or taken away. See `Weight`.
    case added
}

public enum AreaLoad: String, Hashable, Codable, Sendable {
    case low, high
}

public struct LiftExercise: Hashable, Codable, Sendable {
    public var id: String
    public var equipment: LiftEquipment
    public var mainMuscles: Set<Muscle>
    public var helperMuscles: Set<Muscle>
    /// Body areas this loads.
    public var areas: [BodyArea: AreaLoad]
    /// What to do instead when it hurts, in order.
    public var substitutes: [Substitute]
    /// `nil` takes the default, which for dumbbells and machines is the next one there is.
    public var step: Weight?
    public var successesPerStep: Int?
    /// Seconds. `nil` takes the defaults.
    public var rest: Int?
    public var restAfterMiss: Int?
    public var oneSided: Bool
    public var warmsUp: Bool

    public init(
        id: String, equipment: LiftEquipment, mainMuscles: Set<Muscle>, helperMuscles: Set<Muscle> = [],
        areas: [BodyArea: AreaLoad] = [:], substitutes: [Substitute] = [], step: Weight? = nil,
        successesPerStep: Int? = nil, rest: Int? = nil, restAfterMiss: Int? = nil, oneSided: Bool = false,
        warmsUp: Bool = true
    ) {
        self.id = id
        self.equipment = equipment
        self.mainMuscles = mainMuscles
        self.helperMuscles = helperMuscles
        self.areas = areas
        self.substitutes = substitutes
        self.step = step
        self.successesPerStep = successesPerStep
        self.rest = rest
        self.restAfterMiss = restAfterMiss
        self.oneSided = oneSided
        self.warmsUp = warmsUp
    }

    /// A jump has none: it only counts reps, and never goes up in weight. Saved as body weight with steps of 0.
    public var hasWeight: Bool { equipment != .added || step?.milli != 0 }

    public var isLegs: Bool { kinds.contains(.legs) }

    /// A barbell lift for the hips and thighs, such as a deadlift or a clean. Heavy or fast, it takes the long rest
    /// wherever it stands in the workout.
    public var needsLongRest: Bool {
        equipment == .barbell && !mainMuscles.isDisjoint(with: [.quads, .hamstrings, .glutes])
    }

    var kinds: Set<MuscleKind> { Set(mainMuscles.map(\.kind)) }

    /// A substitute has its own weight and history, so it has its own track.
    public struct Substitute: Hashable, Codable, Sendable {
        public var exerciseID: String
        public var trackID: String

        public init(exerciseID: String, trackID: String) {
            self.exerciseID = exerciseID
            self.trackID = trackID
        }
    }
}

/// Reps for each set. A fixed target has `low == high`. Timed holds count seconds,
/// and 5 seconds stand for one rep.
public struct RepTarget: Hashable, Codable, Sendable {
    public var low: Int
    public var high: Int
    public var isSeconds: Bool

    public init(_ low: Int, to high: Int? = nil, isSeconds: Bool = false) {
        self.low = low
        self.high = max(low, high ?? low)
        self.isSeconds = isSeconds
    }

    var isRange: Bool { high > low }
    var oneRep: Int { isSeconds ? 5 : 1 }
}

public enum SetScheme: Hashable, Codable, Sendable {
    case straight(sets: Int)
    /// One heavy set, then lighter ones with their own rep target.
    case topAndBackoff(backoffs: Int, reps: RepTarget)
    /// Lighter sets first, each a percentage of the last set, then the last set.
    case ramp(percents: [Int])

    /// The kind without its numbers, for deciding whether two workouts share a track.
    var style: Int {
        switch self {
        case .straight: 0
        case .topAndBackoff: 1
        case .ramp: 2
        }
    }
}

public enum TrackScope: String, Hashable, Codable, Sendable {
    case auto, shared
    case perWorkout = "per_workout"
}

/// One exercise's place in a workout.
public struct LiftSlot: Hashable, Codable, Sendable {
    public enum Size: String, Hashable, Codable, Sendable {
        case main, smaller
    }

    /// Unique within the workout.
    public var id: String
    public var exerciseID: String
    public var trackID: String
    public var target: RepTarget
    public var scheme: SetScheme
    /// `nil` makes the first two of the workout main and the rest smaller.
    public var size: Size?
    /// The user marked it as fine to drop when time is short.
    public var isOptional: Bool
    public var backoffDrop: Int?

    public init(
        id: String, exerciseID: String, trackID: String, target: RepTarget, scheme: SetScheme,
        size: Size? = nil,
        isOptional: Bool = false, backoffDrop: Int? = nil
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.trackID = trackID
        self.target = target
        self.scheme = scheme
        self.size = size
        self.isOptional = isOptional
        self.backoffDrop = backoffDrop
    }

    /// Whether the same exercise in two workouts moves one weight or two.
    public func sharesTrack(with other: LiftSlot, scope: TrackScope) -> Bool {
        guard exerciseID == other.exerciseID else { return false }
        return switch scope {
        case .auto: target == other.target && scheme.style == other.scheme.style
        case .shared: true
        case .perWorkout: false
        }
    }
}

public struct LiftWorkout: Hashable, Codable, Sendable {
    public var id: String
    public var slots: [LiftSlot]
    public var minutes: Int?

    public init(id: String, slots: [LiftSlot], minutes: Int? = nil) {
        self.id = id
        self.slots = slots
        self.minutes = minutes
    }
}
