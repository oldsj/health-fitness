/// How many workouts of each kind a week holds. Only the user changes it.
public struct Mix: Hashable, Codable, Sendable {
    public var long: Int
    public var quality: Int
    public var easy: Int
    public var ride: Int
    public var lift: Int
    public var walk: Int

    public init(long: Int = 0, quality: Int = 0, easy: Int = 0, ride: Int = 0, lift: Int = 0, walk: Int = 0) {
        self.long = long
        self.quality = quality
        self.easy = easy
        self.ride = ride
        self.lift = lift
        self.walk = walk
    }

    // The five that setup offers.
    public static let getMoving = Mix(lift: 2, walk: 3)
    public static let strength = Mix(lift: 3)
    public static let bothWithRuns = Mix(easy: 2, lift: 2, walk: 1)
    public static let bothWithRides = Mix(ride: 2, lift: 2, walk: 1)
    public static let riding = Mix(ride: 3, lift: 2)
    public static let running = Mix(long: 1, quality: 1, easy: 1, lift: 2)

    /// 0 for a race and for rest, which are never part of it.
    public subscript(kind: WorkoutKind) -> Int {
        get {
            switch kind {
            case .long: long
            case .quality: quality
            case .easy: easy
            case .ride: ride
            case .lift: lift
            case .walk: walk
            case .race, .rest: 0
            }
        }
        set {
            switch kind {
            case .long: long = newValue
            case .quality: quality = newValue
            case .easy: easy = newValue
            case .ride: ride = newValue
            case .lift: lift = newValue
            case .walk: walk = newValue
            case .race, .rest: break
            }
        }
    }

    public var runs: Int { long + quality + easy }
    public var hasOnlyLifts: Bool { lift > 0 && runs + ride + walk == 0 }

    /// Inside the ranges of the table in `docs/recommendation.md`, whatever was saved.
    var inRange: Mix {
        func clamp(_ value: Int, _ most: Int) -> Int { min(max(0, value), most) }
        return Mix(
            long: clamp(long, 1), quality: clamp(quality, 2), easy: clamp(easy, 6), ride: clamp(ride, 6),
            lift: clamp(lift, 3), walk: clamp(walk, 7))
    }
}

/// What the user set up for their week, and the numbers behind laying it out.
public struct PlanConfig: Hashable, Codable, Sendable {
    /// The app has to set it. The default is only the one that the examples use.
    public var mix = Mix.running
    /// How much to train in all.
    public var level = TrainingLevel.normal
    /// "I like this": what is offered on top comes from here first.
    public var liked: [Part] = []
    /// "Only what's needed": never offered on top. Lifts are few and short then, and as heavy as before.
    public var onlyNeeded: [Part] = []
    /// How many lifts a week the user wants, when `mix` is what one week holds instead.
    public var ownLifts: Int?
    /// The mix is what the past shows, and the user hasn't said that it is theirs.
    public var isMixGuessed = false
    /// `free_days`. A weekday that isn't listed isn't free.
    public var freeDays = (1...7).map { FreeDay(weekday: $0) }
    /// `rest_days`: weekdays that the user usually rests on, but can use when another day was missed. They
    /// aren't in `freeDays`. A weekday in neither of the two is never used.
    public var restDays: [Int] = []
    /// `days_can_move`: after a missed day the next usual rest day is open. If not, everything stays on its
    /// weekday, and what was missed is gone.
    public var daysCanMove = true
    /// `long_run_days`, a wish. 1 is Monday.
    public var longRunDays = [6, 7]
    /// `usual_days`: the weekdays on which the user mostly does each kind, from their past. A wish too, and the
    /// smallest one. A kind that isn't in it goes anywhere. The long run has its own.
    public var usualDays: [WorkoutKind: [Int]] = [:]
    public var maxTrainDays = 5
    /// `rest_activity`
    public var restActivity = RestActivity.nothing
    /// Every run is an easy ride for now.
    public var ridesForRuns = false
    /// Distances are rounded down in this unit, and the reason uses it.
    public var unit = DistanceUnit.km
    /// `easy_hr_ceiling`. `nil` until the app knows it. See `easyMaxHeartRate(resting:highest:)`.
    public var easyMaxHeartRate: Int?

    /// `ride_min`, `walk_min`
    public var rideMinutes = 45
    public var walkMinutes = 30
    public var rideStartMinutes = 20
    public var rideStepMinutes = 5
    /// `needed_lift_sets`: the work sets of a lift that is only what's needed.
    public var neededLiftSets = 6
    /// `run_min`
    public var runMinutes = 15.0
    /// `no_long_max_min`: the longest run in a week without a long run.
    public var noLongMaxMinutes = 60.0
    /// Minutes a km, until the user has a pace of their own.
    public var paceMinutes = 8.0
    /// `long_share_max`
    public var longShareMax = 0.6
    /// `easy_over_usual`: an easy run is at most this many times the usual one.
    public var easyOverUsual = 1.15
    /// `week_step`: this share, or this many km if that is more.
    public var weekStep = 0.10
    public var weekStepKm = 1.5
    /// `key_move_days`: how far a quality or long run may move past its day.
    public var keyMoveDays = 2
    /// `fast_finish`: a long run ends with a few quick parts once quality runs are due.
    public var fastFinish = true

    // Starting something new
    /// The four weeks of the run-walk start, in minutes.
    public var runWalkWeeks = [
        RunWalk(run: 1, walk: 2), RunWalk(run: 1, walk: 1), RunWalk(run: 2, walk: 1),
        RunWalk(run: 4, walk: 1),
    ]
    /// How long the first runs are.
    public var startRunMinutes = 20.0
    /// Quality runs are due when this many of the last 6 weeks had 2 or more runs.
    public var qualityDueWeeks = 4
    /// Lifts are light until there are this many in 28 days.
    public var liftsBeforeNormal = 2

    /// `derived_ok_days`, `derived_max_days`
    public var derivedOKDays = 3
    public var derivedMaxDays = 7

    public init() {}

    /// How many runs a week needs to count for a careful start: 2, or the only one that the user wants in it.
    /// In a mix without runs, or in a guess, nobody asked for only one.
    func runsToCount(of mix: Mix) -> Int { mix.runs == 1 && !isMixGuessed ? 1 : 2 }

    public enum RestActivity: String, Hashable, Codable, Sendable { case nothing, walk, ride }

    public struct FreeDay: Hashable, Codable, Sendable {
        /// 1 is Monday, 7 is Sunday.
        public var weekday: Int
        /// `nil` is no limit.
        public var minutes: Int?
        /// Two workouts are fine: a lift with an easy run, a ride or a quality run.
        public var allowsTwo: Bool

        public init(weekday: Int, minutes: Int? = nil, allowsTwo: Bool = false) {
            self.weekday = weekday
            self.minutes = minutes
            self.allowsTwo = allowsTwo
        }
    }

    public struct RunWalk: Hashable, Codable, Sendable {
        /// Minutes.
        public var run: Int
        public var walk: Int

        public init(run: Int, walk: Int) {
            self.run = run
            self.walk = walk
        }
    }

    /// The default limit for easy runs and rides: resting + 70% of (highest − resting).
    public static func easyMaxHeartRate(resting: Double, highest: Double) -> Int {
        Int((resting + 0.7 * (highest - resting)).rounded(.down))
    }

    /// `lift_rest_days`: the days without a lift between two. Three lifts a week only fit with one.
    public var liftRestDays: Int { !hasNeededLifts && (ownLifts ?? mix.lift) >= 3 ? 1 : 2 }

    func freeDay(_ day: LocalDate) -> FreeDay? { freeDays.first { $0.weekday == day.weekday } }

    /// The kinds that the user mostly does on other weekdays.
    func unusual(on day: LocalDate) -> Set<WorkoutKind> {
        Set(usualDays.filter { !$0.value.isEmpty && !$0.value.contains(day.weekday) }.keys)
    }

    /// Of the preferred days for the long run, the free ones with the most time.
    func longRunDays(among dates: [LocalDate]) -> Set<LocalDate> {
        let free = dates.filter { longRunDays.contains($0.weekday) }.compactMap { date in
            freeDay(date).map { (date: date, minutes: $0.minutes ?? .max) }
        }
        let most = free.map(\.minutes).max()
        return Set(free.filter { $0.minutes == most }.map(\.date))
    }
}
