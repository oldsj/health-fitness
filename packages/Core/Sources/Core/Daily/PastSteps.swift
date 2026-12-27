// "What opens when" in docs/recommendation.md: what the app may say, by how much of the past is here.

/// Where the past comes from. Of each, the user can say that there is nothing older.
public enum PastSource: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    /// Runs, rides, lifts and walks.
    case workouts
    case nights

    public static func < (a: PastSource, b: PastSource) -> Bool { a.rawValue < b.rawValue }
}

/// How much of the past is here. Imported days count like any other.
public struct PastFacts: Hashable, Codable, Sendable {
    /// The first day whose training is known, but never before the first workout that anyone recorded: with
    /// nothing in Health, nobody knows whether there was nothing to record. `nil` when nothing is known.
    public var from: LocalDate?
    /// The first lift that came from a file or was logged here, which Health doesn't have to say. It is the past only
    /// of a week that has nothing but lifts.
    public var liftsFrom: LocalDate?
    /// The nights that the recovery score has to go by. `nil` while there is no night at all.
    public var nights: Int?
    public var firstNight: LocalDate?
    /// Where the user said that there is nothing older.
    public var nothingOlder: Set<PastSource> {
        get { nothingOlderInOrder }
        set { nothingOlderInOrder = newValue }
    }
    @Sorted private var nothingOlderInOrder: Set<PastSource> = []

    public init(
        from: LocalDate? = nil, nights: Int? = nil, firstNight: LocalDate? = nil,
        nothingOlder: Set<PastSource> = []
    ) {
        self.from = from
        self.nights = nights
        self.firstNight = firstNight
        self.nothingOlder = nothingOlder
    }
}

extension History {
    /// Takes in which days are known, out of the ones that Health was read for.
    ///
    /// Health gives nothing for a day without a workout, and also nothing for one that the app may not read. So
    /// the days before the first workout are unknown, for the rules as for the steps, however long ago it was.
    /// Only the user's word that there is nothing older makes them days without training.
    public mutating func know(from read: LocalDate?, _ past: PastFacts) {
        (from, emptyFrom) = (read, nil)
        guard let read else { return }
        from = past.from.map { max($0, read) }
        if from != read, past.nothingOlder.contains(.workouts) { emptyFrom = read }
    }
}

/// What needs some of the past before the app says it. Everything else is there from the first day:
/// recording, timers, sore spots, and charts and records of whatever is here.
///
/// The weight of an exercise isn't here. It needs one past session of that exercise, and `LiftBook` has no
/// weight before that.
public enum PastStep: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    /// The recovery score, marked as early.
    case score
    /// Without that mark.
    case settledScore = "settled_score"
    /// Today's pick, the week and the way to a race.
    case plan
    /// This week against the usual one.
    case load
    /// The usual range comes from as many nights as it looks at.
    case range
    case trends

    public static func < (a: PastStep, b: PastStep) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// Which steps the past is enough for, and how far away the others are.
///
/// A step that isn't open hides advice. It never hides a limit, and never changes one.
public struct PastSteps: Hashable, Sendable {
    /// "9 more nights until the recovery score."
    public struct Wait: Hashable, Sendable {
        public var step: PastStep
        /// Nights or days, always more than 0.
        public var left: Int
        /// How many it takes.
        public var needed: Int
        /// It counts nights. Otherwise it counts days.
        public var countsNights: Bool
    }

    public let open: Set<PastStep>
    /// The nearest first. Not in here is what time alone doesn't bring: the score without any night, and the
    /// load in a week without runs or with few kilometers.
    public let waits: [Wait]

    public var next: Wait? { waits.first }
    /// The score is there, from few nights.
    public var isScoreEarly: Bool { open.contains(.score) && !open.contains(.settledScore) }

    /// - Parameter usualWeekKm: `DayLog.usualWeekKm`
    public init(_ past: PastFacts, usualWeekKm: Double?, on day: LocalDate, config: Config) {
        var open: Set<PastStep> = []
        var waits: [Wait] = []
        /// Returns whether it is open.
        @discardableResult
        func step(_ step: PastStep, has: Int, of needed: Int, countsNights: Bool = false) -> Bool {
            if has >= needed {
                open.insert(step)
            } else {
                waits.append(
                    Wait(
                        step: step, left: needed - max(0, has), needed: needed, countsNights: countsNights))
            }
            return has >= needed
        }

        let recovery = config.recovery
        if let nights = past.nights {
            let hasScore = step(.score, has: nights, of: recovery.minBaselineNights, countsNights: true)
            step(.settledScore, has: nights, of: recovery.settledBaselineNights, countsNights: true)
            // The night of the day itself is never part of the usual.
            let days = past.firstNight.map { day.days(since: $0) } ?? 0
            if hasScore { step(.range, has: days, of: recovery.baselineDays) }
        }

        let days = past.from.map { day.days(since: $0) + 1 } ?? 0
        if past.nothingOlder.contains(.workouts) {
            open.insert(.plan)
        } else {
            step(.plan, has: days, of: DayLog.usualWeekDays)
        }
        if config.plan.mix.runs > 0 {
            if days < DayLog.usualWeekDays {
                step(.load, has: days, of: DayLog.usualWeekDays)
            } else if usualWeekKm ?? 0 >= config.training.acwrMinUsualKm {
                open.insert(.load)
            }
        }
        step(.trends, has: days, of: DayLog.daysKept)

        self.open = open
        self.waits = waits.sorted { ($0.left, $0.step) < ($1.left, $1.step) }
    }
}
