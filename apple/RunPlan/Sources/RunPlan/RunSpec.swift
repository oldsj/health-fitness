/// A run in our own words. Nothing here knows about WorkoutKit, so it can be stored, hashed
/// and sent to the watch.
public struct RunSpec: Hashable, Codable, Sendable {
    /// Shown in the Workout app.
    public var title: String
    public var place: Place
    public var warmUp: Step?
    public var blocks: [Block]
    public var coolDown: Step?

    public init(title: String, place: Place, warmUp: Step? = nil, blocks: [Block], coolDown: Step? = nil) {
        self.title = title
        self.place = place
        self.warmUp = warmUp
        self.blocks = blocks
        self.coolDown = coolDown
    }

    /// A run with a single goal, such as an easy or long run.
    public init(title: String, place: Place, goal: Goal, heartRate: HeartRateLimit? = nil) {
        let step = Step(goal: goal, heartRate: heartRate)
        self.init(title: title, place: place, blocks: [Block(steps: [.init(.work, step)])])
    }

    public enum Place: String, Codable, Sendable {
        case outdoor, indoor
    }

    /// Steps done in order, `repeats` times over.
    public struct Block: Hashable, Codable, Sendable {
        public var repeats: Int
        public var steps: [Part]

        public init(repeats: Int = 1, steps: [Part]) {
            self.repeats = repeats
            self.steps = steps
        }
    }

    /// A step inside a block, and whether it is the work or the rest from it.
    public struct Part: Hashable, Codable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case work, recovery
        }

        public var kind: Kind
        public var step: Step

        public init(_ kind: Kind, _ step: Step) {
            self.kind = kind
            self.step = step
        }
    }

    public struct Step: Hashable, Codable, Sendable {
        /// Shown in the Workout app during the step.
        public var name: String?
        public var goal: Goal
        public var heartRate: HeartRateLimit?

        public init(name: String? = nil, goal: Goal, heartRate: HeartRateLimit? = nil) {
            self.name = name
            self.goal = goal
            self.heartRate = heartRate
        }
    }

    public enum Goal: Hashable, Codable, Sendable {
        /// The unit is kept, so the Workout app is given "4 miles" and not "6437 meters".
        case distance(Double, DistanceUnit)
        case time(seconds: Double)
        /// Ends when the runner says so.
        case open
    }

    public enum DistanceUnit: String, Codable, Sendable {
        case meters, kilometers, miles
    }

    /// Beats per minute. Leave out `floor` for a plain "stay under".
    public struct HeartRateLimit: Hashable, Codable, Sendable {
        public var floor: Int?
        public var ceiling: Int

        public init(floor: Int? = nil, ceiling: Int) {
            self.floor = floor
            self.ceiling = ceiling
        }
    }

    /// Every step in the order it is run, with repeats written out.
    public var allSteps: [Step] {
        let middle = blocks.flatMap { block in
            (0..<max(0, block.repeats)).flatMap { _ in block.steps.map(\.step) }
        }
        return [warmUp].compactMap(\.self) + middle + [coolDown].compactMap(\.self)
    }
}
