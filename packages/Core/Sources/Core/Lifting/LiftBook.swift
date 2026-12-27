/// What a sore area allows today. Areas with nothing to limit are left out.
public enum AreaLimit: Int, Hashable, Codable, Sendable, Comparable {
    /// Managed, but last time went over 2 or hadn't settled by morning.
    case noIncrease
    /// `watch`
    case goEasy
    /// `worse`
    case avoid
    /// `stop`
    case stop

    public static func < (a: AreaLimit, b: AreaLimit) -> Bool { a.rawValue < b.rawValue }
}

public enum LiftMode: String, Hashable, Codable, Sendable {
    case normal
    /// Lighter, with fewer sets.
    case light
    /// Same weights, fewer sets, no increases. The user's choice in very big running weeks.
    case maintain
    /// Before a race: same weights, half the sets, no increases.
    case taper
}

/// What the rest of the engine asks of today's lift.
public struct LiftNeeds: Hashable, Codable, Sendable {
    public var mode: LiftMode
    /// Leg exercises go light because a key run is tomorrow.
    public var lightLegs: Bool
    /// By sore area.
    public var areas: [BodyArea: AreaLimit]
    /// Exercises a doctor or physio said to avoid.
    public var avoidExercises: Set<String>
    /// Minutes the user has today. `nil` takes the workout's own, then the default.
    public var minutes: Int?
    /// Cuts for time that the user undid.
    public var keptCuts: Set<TimeCut>
    /// The work sets of a lift with "Only what's needed", at most. The weights stay as they are. `nil` for all.
    public var mostSets: Int?

    public init(
        mode: LiftMode = .normal, lightLegs: Bool = false, areas: [BodyArea: AreaLimit] = [:],
        avoidExercises: Set<String> = [], minutes: Int? = nil, keptCuts: Set<TimeCut> = [],
        mostSets: Int? = nil
    ) {
        self.mode = mode
        self.lightLegs = lightLegs
        self.areas = areas
        self.avoidExercises = avoidExercises
        self.minutes = minutes
        self.keptCuts = keptCuts
        self.mostSets = mostSets
    }
}

/// Everything the lifting rules need to know about the user's lifting. A value with
/// pure functions, so a watch can use it without the phone.
public struct LiftBook: Hashable, Codable, Sendable {
    public var exercises: [String: LiftExercise]
    /// In the user's order.
    public var workouts: [LiftWorkout]
    /// By track ID. An exercise without one hasn't been done yet.
    public var tracks: [String: LiftTrack]
    public var gym: Gym
    public var config: LiftConfig
    /// The defaults, or the user's own averages after 3 sessions.
    public var times: LiftTimes

    public init(
        exercises: [LiftExercise], workouts: [LiftWorkout], tracks: [String: LiftTrack] = [:], gym: Gym,
        config: LiftConfig = LiftConfig(), times: LiftTimes = LiftTimes()
    ) {
        self.exercises = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.workouts = workouts
        self.tracks = tracks
        self.gym = gym
        self.config = config
        self.times = times
    }

    public func workout(_ id: String) -> LiftWorkout? { workouts.first { $0.id == id } }

    public func loads(for exerciseID: String) -> LoadableWeights? {
        exercises[exerciseID].map { LoadableWeights(for: $0, in: gym, config: config) }
    }

    /// Records one exercise of a finished session and moves its track. After a swap,
    /// pass the plan's exercise and track, which are the substitute's.
    /// Returns `nil` for an exercise the book doesn't have.
    public mutating func record(
        _ result: LiftExerciseResult, slot: LiftSlot, exerciseID: String, trackID: String, on day: LocalDate
    ) -> LiftTrackUpdate? {
        guard let exercise = exercises[exerciseID], let loads = loads(for: exerciseID) else { return nil }
        let update = (tracks[trackID] ?? LiftTrack())
            .recording(result, on: day, slot: slot, exercise: exercise, loads: loads, config: config)
        tracks[trackID] = update.track
        return update
    }

    /// The same exercise in other workouts, where it has its own track:
    /// "In A, 4 days ago: 3 × 5 at 60 kg".
    public func lastElsewhere(for slot: LiftSlot, in workoutID: String) -> [(
        workoutID: String, last: LiftTrack.LastTime
    )] {
        workouts.filter { $0.id != workoutID }.compactMap { other in
            let twin = other.slots.first { $0.exerciseID == slot.exerciseID && $0.trackID != slot.trackID }
            return twin.flatMap { tracks[$0.trackID]?.last }.map { (other.id, $0) }
        }
    }
}
