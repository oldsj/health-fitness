/// What a day, or one of its two parts, is for. The raw values are the ones that `Store` saves.
public enum WorkoutKind: String, Hashable, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
    // In the order that breaks a tie between two ways to lay out the week.
    case quality = "run_quality"
    case long = "run_long"
    case race
    case lift
    case easy = "run_easy"
    case ride, walk, rest

    public var isRun: Bool { runKind != nil }
    /// A quality run, a long run or a race. Two of them never come on two days in a row.
    public var isHardRun: Bool { self == .quality || self == .long || self == .race }
    /// Uses up a training day. Walks and rest don't.
    public var isTraining: Bool { self != .walk && self != .rest }

    public var runKind: RunKind? {
        switch self {
        case .quality: .quality
        case .long: .long
        case .race: .race
        case .easy: .easy
        case .lift, .ride, .walk, .rest: nil
        }
    }

    init(_ run: RunKind) {
        self =
            switch run {
            case .easy: .easy
            case .long: .long
            case .quality: .quality
            case .race: .race
            }
    }
}

/// One workout as the app shows it. Rest is one too.
public struct Workout: Hashable, Codable, Sendable {
    public var kind: WorkoutKind
    /// "Easy run", "Lift", "Rest".
    public var title: String
    /// The planned time. For a run it comes from the user's own recent pace, for a lift it is the
    /// time the user has. `nil` for rest and a race.
    public var minutes: Int?
    /// Lighter or shorter than usual.
    public var isLight = false
    /// Stay under this. For easy and long runs and for rides, once the app knows the limit.
    public var maxHeartRate: Int?
    /// Only for a run.
    public var run: RunDetails?
    /// Only for a lift.
    public var lift: LiftDay?
    /// The user's own, from `Choice.own`. A run without a plan has no steps, and `run.km` is what the week is laid
    /// out with.
    public var own: Choice.Own?

    /// A run as far and as hard as the user likes. Nothing says how it should go.
    public var isFree: Bool { own != nil && run?.blocks.isEmpty == true }

    public init(_ kind: WorkoutKind, title: String, minutes: Int? = nil) {
        self.kind = kind
        self.title = title
        self.minutes = minutes
    }

    public static let rest = Workout(.rest, title: "Rest")

    /// Whether the day has training if it is done as planned. A long walk is that too, but uses up no training day.
    func isTraining(_ config: TrainingConfig) -> Bool {
        kind.isTraining || kind == .walk && Double(minutes ?? 0) > config.longWalkMinutes
    }

    /// What it adds to the load of the week if it is done as planned.
    ///
    /// - Parameter usualSets: `DayLog.usualLiftSets`. A lift that the plan has no sets for counts like a done one
    ///   without them, or for the time that the day has if that is less.
    func load(_ config: TrainingConfig, usualSets: Int?) -> Double {
        if kind == .lift {
            return config.liftEffort
                * (lift?.mostSets.map(config.liftMinutes)
                    ?? min(
                        config.unknownLiftMinutes(usualSets: usualSets), minutes.map(Double.init) ?? .infinity
                    ))
        }
        let effort =
            switch kind {
            case .rest, .lift: 0.0
            case .walk: isTraining(config) ? config.easyEffort : 0
            case .ride: config.easyEffort
            case .long: config.longEffort
            case .easy: config.easyEffort
            case .quality, .race: config.qualityEffort
            }
        return effort * Double(minutes ?? 0)
    }
}

/// How far a run goes, and its steps. The `RunPlan` package turns it into Apple's plan.
public struct RunDetails: Hashable, Codable, Sendable {
    /// Rounded down in the user's unit, so it never goes past a cap. A run in steps of time has
    /// the distance it comes to at the user's pace.
    public var km: Double
    /// Done in order.
    public var blocks: [Block]
    /// From 1 to 10.
    public var effort: Int
    public var noHills = false
    /// The furthest the limits let this run go, not rounded. `nil` when nothing limits it, and in a
    /// pick from before there was one. The recorder says so once, and one more repeat has to fit.
    public var mostKm: Double?
    /// A run without a plan on a day when no run is better: nothing may sound like leave to go far. `nil` is no.
    public var isAgainstAdvice: Bool?
    /// Which hard session a quality run is. `nil` for any other run, and in a pick from before there
    /// were kinds. It says which one `HardRun` was.
    public var session: HardSession?

    /// Walking breaks from the first minutes on.
    public var isRunWalk: Bool { blocks.contains { $0.steps.contains { $0.kind == .walk } } }

    public init(
        km: Double, blocks: [Block], effort: Int, noHills: Bool = false, mostKm: Double? = nil,
        session: HardSession? = nil
    ) {
        (self.km, self.blocks, self.effort) = (km, blocks, effort)
        (self.noHills, self.mostKm, self.session) = (noHills, mostKm, session)
    }

    public struct Block: Hashable, Codable, Sendable {
        public var repeats: Int
        public var steps: [Step]

        public init(repeats: Int, steps: [Step]) { (self.repeats, self.steps) = (repeats, steps) }
    }

    public struct Step: Hashable, Codable, Sendable {
        public enum Kind: String, Hashable, Codable, Sendable { case run, hard, easy, walk }

        /// What a part is there for, where `kind` alone doesn't say. The three calm ones are `easy`.
        public enum Role: String, Hashable, Codable, Sendable, CaseIterable {
            case warmUp = "warm_up"
            case recovery
            case coolDown = "cool_down"
            /// Fast and relaxed, not hard work: its `kind` is `hard`.
            case quick
        }

        /// What to hold on to during the part.
        public enum Target: Hashable, Codable, Sendable {
            /// How it feels: the run's `effort` in a hard part, easy enough to talk in any other.
            case feel
            case heartRate(atMost: Int)
            /// Seconds a km. `fastest` is the lower number.
            case pace(fastest: Int, slowest: Int)
        }

        public var kind: Kind
        public var length: Length
        /// `nil` for the main part of a run, and in a pick from before there were roles.
        public var role: Role?
        /// `nil` for walking breaks and a race, and in a pick from before there were targets.
        public var target: Target?

        public init(kind: Kind, length: Length, role: Role? = nil, target: Target? = nil) {
            (self.kind, self.length, self.role, self.target) = (kind, length, role, target)
        }
    }

    public enum Length: Hashable, Codable, Sendable {
        case km(Double)
        case seconds(Int)
        /// Until the user taps.
        case tap
    }
}

/// A lift, for as long as the app doesn't know the exercises (until step 14).
public struct LiftDay: Hashable, Codable, Sendable {
    /// `light`: "About 10% lighter, a third fewer sets, nothing harder than 6 out of 10".
    public var mode: LiftMode
    /// Leg exercises go light, because a quality or long run is tomorrow and this is the week's
    /// only lift. Log such a lift with `LegWork.none`, or tomorrow's run is taken for too soon.
    public var hasLightLegs = false
    /// "Skip anything that works your knee."
    public var avoid: [BodyArea] = []
    /// "Go lighter on your calf, and don't add weight."
    public var goEasy: [BodyArea] = []
    /// A lift that is only what's needed has no more work sets than this, and the weights stay. With so few it is never
    /// heavy on the legs. `nil` is the whole workout.
    public var mostSets: Int?

    public init(_ limits: Limits, isLight: Bool) {
        mode = isLight || limits.lift != .normal ? .light : .normal
        avoid = limits.areas.filter { $0.value >= .avoid }.keys.sorted()
        goEasy = limits.areas.filter { $0.value == .goEasy }.keys.sorted()
    }
}
