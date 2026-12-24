/// Everything the phone knows, up to and including `through`. The input of `derive`.
public struct History: Hashable, Codable, Sendable {
    /// The first day that is known. Days before it are unknown, not days off. `nil` when no
    /// training history could be read.
    public var from: LocalDate?
    /// The last day covered (`as_of`). On the phone this is today.
    public var through: LocalDate
    /// Time zone identifier the days are in, for the stamp. Nothing is worked out from it.
    public var timeZone: String

    /// The last 90 days. More does no harm.
    public var runs: [Run] = []
    public var lifts: [Lift] = []
    public var rides: [Ride] = []
    public var walks: [Walk] = []
    /// What the user said their longest run of the past month was. 0 is "I haven't run".
    public var statedLongestKm: Double?

    /// The last 62 nights. `nil` while the app doesn't read sleep: then a missing score isn't held
    /// against the pick's confidence.
    public var nights: [NightValues]?
    public var wellbeing = WellbeingLog()
    /// Every open issue. With a race also the ones that closed in the last 8 weeks, because the way to
    /// it has more lighter weeks then.
    public var pain: [PainRecord] = []

    /// The plan the app saved for this week. Without it the pick still works, but a missed workout
    /// isn't known as one.
    public var week: SavedWeek?
    /// The race the user trains for. The weeks until then follow from it.
    public var race: RaceGoal?
    /// Results to predict a race time from. The rules for records say which stretches count (step 27).
    public var results: [BestResult] = []
    /// What a wish for a longer run asks of the week. Not used while there is a race.
    public var targets: WeekTargets?

    public init(from: LocalDate?, through: LocalDate, timeZone: String) {
        self.from = from
        self.through = through
        self.timeZone = timeZone
    }

    /// What was known on the morning of a day that has gone by, for "The last 30 mornings".
    ///
    /// Feel, sore spots, sleep, the saved plan and a race are left out: nobody can say what was
    /// known of them that morning. Then ask as on any other day. Say `fine`, or a quality run
    /// never comes up, because without a score and an answer the rules don't offer one:
    ///
    /// ```
    /// let derived = derive(history.morning(of: day), config: config)
    /// var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
    /// today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(.fine, at: anyMoment))]
    /// let pick = decide(derived, today, config: config)
    /// ```
    ///
    /// Go from the oldest morning to the newest and hand each week's plan on in `today.week`. Without
    /// it nobody knows that a quality run was missed, and it comes back day after day.
    public func morning(of day: LocalDate) -> History {
        var past = History(from: from, through: day.adding(days: -1), timeZone: timeZone)
        past.runs = runs.filter { $0.day < day }
        past.lifts = lifts.filter { $0.day < day }
        past.rides = rides.filter { $0.day < day }
        past.walks = walks.filter { $0.day < day }
        past.statedLongestKm = statedLongestKm
        return past
    }
}

/// One workout on one day of a plan. A day with two has two of these, the first one first.
public struct PlannedWorkout: Hashable, Codable, Sendable {
    public var day: LocalDate
    public var kind: WorkoutKind

    public init(_ day: LocalDate, _ kind: WorkoutKind) {
        self.day = day
        self.kind = kind
    }
}

/// This week's plan as the app saved it, so that a missed workout, a move by hand and a plan that
/// changed are known as such. Leave rest days out.
public struct SavedWeek: Hashable, Codable, Sendable {
    /// The Monday. A plan for another week isn't used.
    public var start: LocalDate
    /// The week as first made. A quality or long run can move up to 2 days past its day here.
    public var first: [PlannedWorkout]
    /// The plan as it last stood: for a day that is over, what that day was for in the end.
    public var latest: [PlannedWorkout]
    /// Workouts the user put on another day. The layout keeps them there if the rules allow.
    public var moves: [WeekMove]

    public init(
        start: LocalDate, first: [PlannedWorkout], latest: [PlannedWorkout], moves: [WeekMove] = []
    ) {
        self.start = start
        self.first = first
        self.latest = latest
        self.moves = moves
    }
}

/// A workout that the user moved by hand.
public struct WeekMove: Hashable, Codable, Sendable {
    public var kind: WorkoutKind
    public var from: LocalDate
    public var to: LocalDate

    public init(_ kind: WorkoutKind, from: LocalDate, to: LocalDate) {
        self.kind = kind
        self.from = from
        self.to = to
    }
}

/// What this week should come to. Without it running stays at the usual week.
public struct WeekTargets: Hashable, Codable, Sendable {
    public enum Intent: String, Hashable, Codable, Sendable { case finish, target }

    /// Decides what gives way first when the week is too full. `nil` without a race.
    public var intent: Intent?
    public var raceDay: LocalDate?
    public var raceKm: Double?
    /// All running this week. `nil` keeps the usual week.
    public var weekKm: Double?
    public var longKm: Double?
    /// `nil` takes the light one for `finish` and 6 × 2 minutes for `target`.
    public var quality: QualitySession?
    /// The week with what the race adds to it. `nil` keeps the user's own.
    public var mix: Mix?
    /// The user accepted the risk of a short build-up, so the long run may take bigger steps.
    public var isBestEffort = false
    /// Walking breaks for the long runs and the race, from the first minutes on.
    public var walkBreaks: PlanConfig.RunWalk?

    public init(_ intent: Intent?, raceDay: LocalDate? = nil, raceKm: Double? = nil) {
        self.intent = intent
        self.raceDay = raceDay
        self.raceKm = raceKm
    }
}

/// The hard part of a quality run. Easy minutes go before and after it.
public struct QualitySession: Hashable, Codable, Sendable {
    public var repeats: Int
    public var hardSeconds: Int
    public var easySeconds: Int
    /// From 1 to 10.
    public var effort: Int

    public init(repeats: Int, hardSeconds: Int, easySeconds: Int, effort: Int) {
        self.repeats = repeats
        self.hardSeconds = hardSeconds
        self.easySeconds = easySeconds
        self.effort = effort
    }

    /// 6 × 30 seconds, quick and relaxed.
    public static let light = QualitySession(repeats: 6, hardSeconds: 30, easySeconds: 90, effort: 6)
    public static let short = QualitySession(repeats: 6, hardSeconds: 120, easySeconds: 120, effort: 8)
}
