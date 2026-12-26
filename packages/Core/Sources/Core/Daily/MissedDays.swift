/// What the plan had for the days that are over. Together with the log it says which ones were missed.
public struct PastPlan: Hashable, Codable, Sendable {
    /// What each of the last 13 days was for in the end. One that the user then took off with "Not today" is
    /// in here too, one that the rules made a rest day isn't.
    public var workouts: [Workout]
    /// This week as first made, with its lengths. After a missed day nothing gets longer than it was there.
    public var week: [Workout]
    /// Last week as first made.
    public var lastWeek: [PlannedWorkout]
    /// Usual rest days that the user keeps, although a missed day opened them.
    public var keptRest: [LocalDate]

    public init(
        workouts: [Workout] = [], week: [Workout] = [], lastWeek: [PlannedWorkout] = [],
        keptRest: [LocalDate] = []
    ) {
        self.workouts = workouts
        self.week = week
        self.lastWeek = lastWeek
        self.keptRest = keptRest
    }

    public struct Workout: Hashable, Codable, Sendable {
        public var day: LocalDate
        public var kind: WorkoutKind
        /// How long it was to be. It never gets longer on another day. `nil` if nobody knows.
        public var minutes: Int?
        public var km: Double?

        public init(_ day: LocalDate, _ kind: WorkoutKind, minutes: Int? = nil, km: Double? = nil) {
            self.day = day
            self.kind = kind
            self.minutes = minutes
            self.km = km
        }
    }

    /// How many days it goes back.
    public static let days = 13

    /// Training that a day was for. A race can't be made up for.
    func training(on day: LocalDate) -> [WorkoutKind] {
        workouts.filter { $0.day == day && $0.kind.isTraining && $0.kind != .race }.map(\.kind)
    }
}

/// What a missed day means for the usual rest day after it.
public struct MissedDay: Hashable, Codable, Sendable {
    /// It counted as rest.
    public var rested: LocalDate
    public var restDay: LocalDate
    /// The rest day can have a workout. `false` when the user keeps it, and with Keep my days.
    public var isOpen: Bool
    /// With Keep my days: what was missed, on a rest day that has room for it. Nobody owes it. It is one of
    /// `alternatives` too.
    public var extra: Choice?
}

/// The first usual rest day after days that were missed. The rest was earlier, so it can have a workout.
struct RestToMove: Hashable {
    var day: LocalDate
    /// Oldest first, never empty.
    var missed: [LocalDate]
}

extension DayLog {
    /// A day that is over and had no training, planned or not. A day that nobody has read to its end isn't
    /// one: its training may still come in.
    public func wasRest(_ day: LocalDate, asOf today: LocalDate) -> Bool {
        day < min(today, through) && !isOpen(day) && self[day]?.isTraining == false
    }

    /// The days from `first` until today that had a workout in the plan and no training. Not a usual rest
    /// day: one that was open and stayed a day of rest costs nothing.
    func missed(_ past: PastPlan, from first: LocalDate, asOf today: LocalDate, _ plan: PlanConfig)
        -> [LocalDate]
    {
        (0..<max(0, today.days(since: first))).map { first.adding(days: $0) }.filter {
            !plan.isRestDay($0) && wasRest($0, asOf: today) && !past.training(on: $0).isEmpty
        }
    }

    /// The usual rest days of the next 7 that come after a missed day, today included.
    ///
    /// Each usual rest day settles what was missed before it, whether it was used or not, so a missed day
    /// never opens more than one. A workout on a day that the week had left free settles one too.
    func restToMove(
        _ past: PastPlan?, _ week: SavedWeek?, on today: LocalDate, _ plan: PlanConfig
    ) -> [RestToMove] {
        guard let past, !plan.restDays.isEmpty else { return [] }
        let first = today.adding(days: -PastPlan.days)
        let all = Set(missed(past, from: first, asOf: today, plan))
        /// Not one from before the week's first plan. Nobody knows what that was for.
        func wasLeftFree(_ day: LocalDate) -> Bool {
            [past.lastWeek, week?.first ?? []].contains { made in
                made.first?.day.weekStart == day.weekStart && made.contains { $0.day < day }
                    && !made.contains { $0.day == day }
            }
        }
        var result: [RestToMove] = []
        var missed: [LocalDate] = []
        for day in (0...PastPlan.days + 6).map({ first.adding(days: $0) }) {
            if plan.isRestDay(day) {
                if day >= today, !missed.isEmpty { result.append(RestToMove(day: day, missed: missed)) }
                missed = []
            } else if all.contains(day) {
                missed.append(day)
            } else if day <= today, self[day]?.isTraining == true, wasLeftFree(day) {
                missed = missed.dropLast()
            }
        }
        return result
    }
}

extension PlanConfig {
    /// A weekday that the user usually rests on, but can use. Not one with time for training.
    func isRestDay(_ day: LocalDate) -> Bool { restDays.contains(day.weekday) && freeDay(day) == nil }

    /// With some usual rest days of a week open. Each has the time of the day that it stands in for.
    func opening(_ days: [(day: LocalDate, insteadOf: LocalDate?)]) -> PlanConfig {
        var plan = self
        for (day, other) in days where plan.freeDay(day) == nil {
            plan.freeDays.append(FreeDay(weekday: day.weekday, minutes: other.flatMap(freeDay)?.minutes))
        }
        return plan
    }
}

extension SavedWeek {
    /// Where the user put what a day first had. The two days of a move trade places.
    func moved(_ day: LocalDate) -> LocalDate {
        moves.reduce(day) { day, move in day == move.from ? move.to : day == move.to ? move.from : day }
    }

    /// The week as first made, with what the user moved by hand.
    var arranged: [PlannedWorkout] { first.map { PlannedWorkout(moved($0.day), $0.kind) } }
}

/// What holds the rest of a week in place: after a missed day, and always with Keep my days.
///
/// A missed day never makes another one longer or harder, and the week never holds more than was planned. So
/// a day keeps what it was for, or less. Only a day that was left free, or a rest day that is open, takes what
/// moves, and that is one workout, no longer and no harder than it was on its own day.
struct WeekHold {
    struct Slot {
        var day: LocalDate
        var workout: Workout
    }

    /// Of the days ahead, and what was planned before today and isn't done.
    var slots: [Slot]
    /// The days from today on, as they were planned.
    var planned: [LocalDate: [WorkoutKind]]
    /// Nothing goes to a day that was left free.
    var keepsDays: Bool

    private func count(_ kind: WorkoutKind) -> Int { slots.count { $0.workout.kind == kind } }

    /// An easy run may take the place of a harder one, never the other way round.
    func cut(_ owed: Mix) -> Mix {
        var cut = owed
        for kind in WorkoutKind.allCases { cut[kind] = min(owed[kind], count(kind)) }
        let left = count(.long) - cut.long + count(.quality) - cut.quality
        cut.easy = min(owed.easy, count(.easy) + left)
        return cut
    }

    /// What a day may have. `nil` is any one workout.
    func kinds(on day: LocalDate) -> Set<WorkoutKind>? {
        guard let planned = planned[day] else { return keepsDays ? [] : nil }
        return Set(planned).union(planned.contains(where: \.isHardRun) ? [.easy] : [])
    }

    func hasTwo(on day: LocalDate) -> Bool { planned[day]?.count ?? 0 > 1 }

    /// The planned workout that each one takes the place of: that of its own day, or else the first one of
    /// its kind that is left, so that one that was missed is no longer than it was. An easy run may stand in
    /// for any other run.
    func slots(for workouts: [PlannedWorkout]) -> [Workout?] {
        var left = slots
        var found = workouts.map { _ in Workout?.none }
        let ways: [(PlannedWorkout, Slot) -> Bool] = [
            { $0.day == $1.day && $0.kind == $1.workout.kind },
            { $0.kind == $1.workout.kind },
            { $0.day == $1.day && $0.kind == .easy && $1.workout.kind.isRun },
            { $0.kind == .easy && $1.workout.kind.isRun },
        ]
        for fits in ways {
            for (index, one) in workouts.enumerated() where found[index] == nil {
                found[index] = left.firstIndex { fits(one, $0) }.map { left.remove(at: $0).workout }
            }
        }
        return found
    }
}

extension Workout {
    /// Longer or harder than another one.
    func isMore(than other: Workout) -> Bool {
        minutes ?? 0 > other.minutes ?? .max
            || (run?.km ?? 0) > (other.run?.km ?? .infinity) + 1e-6
            || (run?.effort ?? 0) > (other.run?.effort ?? .max)
            || kind == .lift && other.isLight && !isLight
    }
}
