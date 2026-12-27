/// What is new since `derive` ran, and what the user says today. The other input of `decide`.
public struct Today: Hashable, Codable, Sendable {
    /// The user's local date and hour.
    public var moment: LocalMoment
    /// The last day whose training is all in here or in `derived`. On the watch and the phone that
    /// is today, once Health has answered. `nil` when nothing newer than `derived` is known: the
    /// days since then may have had a run, and count that way.
    public var trainingThrough: LocalDate?

    // Anything that `derived` already has is skipped, so pass the last week again if that is easier.
    public var runs: [Run] = []
    public var lifts: [Lift] = []
    public var rides: [Ride] = []
    public var walks: [Walk] = []
    public var others: [OtherWorkout]?
    public var checkIns: [PainCheckIn] = []
    public var visits: [Visit] = []
    /// Today's answer to "How do you feel?", being ill and emergency signs.
    public var wellbeing: [WellbeingDay] = []
    /// A sore spot was reported on the watch and isn't described yet (the answer `new_sore_spot`).
    public var hasNewSoreSpot = false
    /// The night that ended today.
    public var lastNight: NightValues?

    /// Minutes the user has today. `nil` takes those of the weekday.
    public var minutes: Int?
    /// Days the user can't train, on top of the weekdays that are never free.
    public var daysOff: Set<LocalDate> {
        get { daysOffInOrder }
        set { daysOffInOrder = newValue }
    }
    @Sorted private var daysOffInOrder: Set<LocalDate> = []
    /// The user marked today's run as a race. Nothing may shorten it.
    public var isRaceDay = false
    /// What the user chose under Change today. It takes the place of the pick if it may.
    public var choice: Choice?
    /// A newer plan than the one in `derived`.
    public var week: SavedWeek?
    /// The same for the plan of the days that are over.
    public var past: PastPlan?

    public init(at moment: LocalMoment, trainingThrough: LocalDate?) {
        self.moment = moment
        self.trainingThrough = trainingThrough
    }

    public var day: LocalDate { moment.day }
}

/// What the user chose instead of the pick.
public struct Choice: Hashable, Codable, Sendable {
    public var kind: WorkoutKind
    /// The lighter or shorter version of it.
    public var isLight: Bool
    /// A workout of the user's own. The app has none like it today, so its limits are advice, said once.
    public var own: Own?
    /// Today had one like it already, and this is one more.
    public var after: Earlier?

    public struct Own: Hashable, Codable, Sendable {
        /// How far a run goes. `nil` is as far as the user likes, or as far as the steps of a quality run go.
        public var km: Double?
        /// The day of the run that this one is again.
        public var like: LocalDate?

        public init(km: Double? = nil, like: LocalDate? = nil) {
            (self.km, self.like) = (km, like)
        }
    }

    /// What was behind the user when they chose one more.
    public struct Earlier: Hashable, Codable, Sendable {
        /// How many of its kind were done today.
        var count: Int
        /// What they had chosen before, if they had.
        var choice: WorkoutKind?
    }

    public init(_ kind: WorkoutKind, isLight: Bool = false, own: Own? = nil) {
        self.kind = kind
        self.isLight = isLight
        self.own = own
    }

    /// "Not today"
    public static let notToday = Choice(.rest)
}
