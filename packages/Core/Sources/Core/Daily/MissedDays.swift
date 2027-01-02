/// What the plan had for the days that are over. Together with the log it says which ones were missed.
public struct PastPlan: Hashable, Codable, Sendable {
    /// What each of the last 13 days was for in the end. One that the user then took off with "Not today" is
    /// in here too, one that the rules made a rest day isn't.
    public var workouts: [Workout]
    /// The plan that holds the rest of this week in place, with its lengths, from the day of its pick on. That is
    /// the last one from before today, so that what moved once isn't there twice. If that day ended with "Not
    /// today", it is the one from before the tap, as if the workout had simply been missed. With Keep my days it is
    /// the one that the week's first day ended with.
    public var week: [Workout]
    /// The day of this week's first pick. Until it is over, the week is laid out anew each time.
    public var madeOn: LocalDate?
    /// Last week as first made.
    public var lastWeek: [PlannedWorkout]
    /// Usual rest days that the user keeps, although a missed day opened them.
    public var keptRest: [LocalDate]
    /// The hard run that made room for a lift in `week`, which has only what came of it.
    public var madeRoom: WorkoutChange?

    public init(
        workouts: [Workout] = [], week: [Workout] = [], madeOn: LocalDate? = nil,
        lastWeek: [PlannedWorkout] = [], keptRest: [LocalDate] = [], madeRoom: WorkoutChange? = nil
    ) {
        self.workouts = workouts
        self.week = week
        self.madeOn = madeOn
        self.lastWeek = lastWeek
        self.keptRest = keptRest
        self.madeRoom = madeRoom
    }

    /// One workout of the plan. Nothing that takes its place is longer or harder.
    public struct Workout: Hashable, Codable, Sendable {
        public var day: LocalDate
        public var kind: WorkoutKind
        /// `nil` in all of these if nobody knows.
        public var minutes: Int?
        public var km: Double?
        public var effort: Int?
        public var isLight: Bool?

        public init(_ day: LocalDate, _ kind: WorkoutKind) { (self.day, self.kind) = (day, kind) }

        public init(_ day: LocalDate, _ workout: Core.Workout) {
            self.init(day, workout.kind)
            (minutes, km) = (workout.minutes, workout.run?.km)
            (effort, isLight) = (workout.run?.effort, workout.isLight)
        }
    }

    /// What a pick has for its day and the days after it in the week.
    public static func ahead(_ week: WeekPlan, from day: LocalDate) -> [Workout] {
        week.days.filter { $0.day >= day }.flatMap { ahead in ahead.workouts.map { .init(ahead.day, $0) } }
    }

    /// Takes in the only pick of a day, for a week that is gone through day by day.
    public mutating func add(_ pick: Recommendation, _ config: PlanConfig) {
        let ahead = Self.ahead(pick.week, from: pick.day)
        workouts += ahead.filter { $0.day == pick.day }
        let isNew = madeOn?.weekStart != pick.day.weekStart
        if isNew { madeOn = pick.day }
        if isNew || config.daysCanMove { (week, madeRoom) = (ahead, pick.madeRoom) }
    }

    /// How many days it goes back.
    public static let days = 13

    /// Training that a day was for. A race can't be made up for.
    func training(on day: LocalDate) -> [Workout] {
        workouts.filter { $0.day == day && $0.kind.isTraining && $0.kind != .race }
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
    /// The day whose workout the extra takes the place of, if the missed day was before this week's plan.
    public var insteadOf: LocalDate?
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

extension [PastPlan.Workout] {
    /// Without giving up a hard run for them.
    func hasMoreLifts(than other: Self, from day: LocalDate) -> Bool {
        func count(_ plan: Self, _ isIt: (WorkoutKind) -> Bool) -> Int {
            plan.count { $0.day >= day && isIt($0.kind) }
        }
        return count(self) { $0 == .lift } > count(other) { $0 == .lift }
            && count(self, \.isHardRun) >= count(other, \.isHardRun)
    }

    /// With what the user moved by hand, unless it is there already. The two days of a move trade places.
    func with(_ moves: [WeekMove]) -> Self {
        moves.reduce(self) { plan, move in
            func has(_ day: LocalDate) -> Bool { plan.contains { $0.day == day && $0.kind == move.kind } }
            guard has(move.from), !has(move.to) else { return plan }
            return plan.map { one in
                var one = one
                one.day = one.day == move.from ? move.to : one.day == move.to ? move.from : one.day
                return one
            }
        }
    }
}

/// What holds the rest of a week in place: after a missed day, and always with Keep my days.
///
/// A missed day never makes another one longer or harder, and the week never holds more than was planned. So
/// a day keeps what it was for, or less. Only a day that was left free, or a rest day that is open, takes what
/// moves, and that is one workout, no longer and no harder than it was on its own day. A missed lift may also
/// take the place of an easy run, a ride or a walk.
struct WeekHold {
    /// The first day of what is left of the week.
    let day: LocalDate
    /// Of the days ahead, and what was planned before today and isn't done.
    private(set) var slots: [PastPlan.Workout]
    /// The days from today on, as they were planned.
    private(set) var planned: [LocalDate: [WorkoutKind]]
    /// Nothing goes to a day that was left free, and nothing takes another one's place.
    let keepsDays: Bool
    private var hadMissedLift: Bool
    /// The first day that is far enough from the last lift.
    private var liftsFrom: LocalDate
    private var isTodayMissed: Bool

    /// - Parameter isTodayMissed: After "Not today", which counts like a missed day from then on.
    init(_ plan: [PastPlan.Workout], from day: LocalDate, keepsDays: Bool, isTodayMissed: Bool = false) {
        self.day = day
        liftsFrom = day
        slots = plan.sorted { $0.day < $1.day }
        planned = Dictionary(grouping: plan.filter { $0.day >= day }, by: \.day).mapValues { $0.map(\.kind) }
        self.keepsDays = keepsDays
        self.isTodayMissed = isTodayMissed
        hadMissedLift =
            !keepsDays
            && plan.contains { $0.kind == .lift && ($0.day < day || isTodayMissed && $0.day == day) }
    }

    /// With what moves left out: what was missed, and what today was for and can't have.
    ///
    /// `nil` if nothing moves.
    func withoutMissed(todayHas canHave: (WorkoutKind) -> Bool) -> WeekHold? {
        guard !keepsDays else { return nil }
        var hold = self
        hold.slots.removeAll {
            isMissed($0) || $0.day == day && !canHave($0.kind)
        }
        return hold.slots.count < slots.count ? hold : nil
    }

    /// With every lift that is planned for an earlier day than this one as if it had been missed.
    func holdingLifts(from first: LocalDate) -> WeekHold {
        guard !keepsDays else { return self }
        var hold = self
        hold.liftsFrom = max(day, first)
        for (date, kinds) in planned where date < first && kinds.contains(.lift) {
            let others = kinds.filter { $0 != .lift }
            hold.planned[date] = others.isEmpty ? nil : others
            hold.hadMissedLift = true
        }
        return hold
    }

    private func isMissed(_ slot: PastPlan.Workout) -> Bool {
        slot.day < (slot.kind == .lift ? liftsFrom : day)
    }

    /// Takes out the workout that this one was, or that another run took the place of. If it was too early for
    /// one, the week owes less, and with Keep my days the next one of its kind gives way.
    mutating func remove(_ kind: WorkoutKind, doneOn date: LocalDate) {
        if let index = slots.firstIndex(where: { $0.day <= date && $0.kind == kind })
            ?? (kind.isRun ? slots.firstIndex { $0.day <= date && $0.kind.isRun } : nil)
        {
            slots.remove(at: index)
        } else if keepsDays {
            removeLater(kind, from: date)
        }
    }

    /// Takes today's workouts out of a plan from before they were done. So all that is ahead was ahead then
    /// too, and each workout of that plan is there once at most: finishing one never adds another.
    ///
    /// - Parameter hasTrained: Also if it was nothing that the week has.
    mutating func remove(doneToday kinds: [WorkoutKind], hasTrained: Bool, isRaceSoon: Bool) {
        guard !kinds.isEmpty || hasTrained else { return }
        var isAsPlanned = false
        for kind in kinds {
            let own = slots.firstIndex { $0.day == day && $0.kind == kind }
            let other = kind.isRun ? slots.firstIndex { $0.day == day && $0.kind.isRun } : nil
            if own == nil, other == nil || kind.isHardRun, removeLater(kind, from: day) { continue }
            guard let index = own ?? other else { continue }
            slots.remove(at: index)
            isAsPlanned = true
        }
        // Something else was done instead. An easy run, a ride or a walk is gone then, and a lift moves, like any
        // missed one.
        if !isAsPlanned {
            slots.removeAll { $0.day == day && !$0.kind.isHardRun && $0.kind != .lift }
            isTodayMissed = !isRaceSoon
        }
    }

    /// Takes out the next one of a kind that was done before its day.
    ///
    /// - Parameter first: The day it was done. Counted from any later day, each new day would take out one more.
    @discardableResult
    private mutating func removeLater(_ kind: WorkoutKind, from first: LocalDate) -> Bool {
        guard let index = slots.firstIndex(where: { $0.day >= first && $0.kind == kind }) else {
            return false
        }
        let date = slots.remove(at: index).day
        planned[date]?.removeAll { $0 == kind }
        if !keepsDays, planned[date]?.isEmpty == true { planned[date] = nil }
        return true
    }

    private func count(_ kind: WorkoutKind) -> Int { slots.count { $0.kind == kind } }

    /// An easy run may take the place of a harder one, never the other way round.
    func cut(_ owed: Mix) -> Mix {
        var cut = owed
        for kind in WorkoutKind.allCases { cut[kind] = min(owed[kind], count(kind)) }
        let hard = cut.long + cut.quality
        cut.easy = min(owed.runs - hard, count(.easy) + count(.long) + count(.quality) - hard)
        return cut
    }

    /// A lift was missed, and nothing has made up for it yet.
    var owesLift: Bool {
        !keepsDays
            && slots.contains { $0.kind == .lift && (isMissed($0) || isTodayMissed && $0.day == day) }
    }

    /// A lift was missed, so one may take the place of an easy run, a ride or a walk.
    var hasMissedLift: Bool { hadMissedLift || owesLift }

    /// What a day may have. `nil` is any one workout.
    func kinds(on day: LocalDate) -> Set<WorkoutKind>? {
        guard let planned = planned[day] else { return keepsDays ? [] : nil }
        let givesWay = hasMissedLift && !planned.contains(where: \.isHardRun)
        return Set(planned).union(planned.contains(where: \.isHardRun) ? [.easy] : givesWay ? [.lift] : [])
    }

    func hasTwo(on day: LocalDate) -> Bool { planned[day]?.count ?? 0 > 1 }

    /// The planned workout that each one takes the place of: that of its own day, or else the first one of
    /// its kind that is left, so that one that was missed is no longer than it was. An easy run may stand in
    /// for any other run.
    func slots(for workouts: [PlannedWorkout]) -> [PastPlan.Workout?] {
        var left = slots
        var found = workouts.map { _ in PastPlan.Workout?.none }
        let ways: [(PlannedWorkout, PastPlan.Workout) -> Bool] = [
            { $0.day == $1.day && $0.kind == $1.kind },
            { $0.kind == $1.kind },
            { $0.day == $1.day && $0.kind == .easy && $1.kind.isRun },
            { $0.kind == .easy && $1.kind.isRun },
        ]
        for fits in ways {
            for (index, one) in workouts.enumerated() where found[index] == nil {
                found[index] = left.firstIndex { fits(one, $0) }.map { left.remove(at: $0) }
            }
        }
        return found
    }
}

extension Workout {
    /// Longer or harder than a planned one.
    func isMore(than other: PastPlan.Workout) -> Bool {
        minutes ?? 0 > other.minutes ?? .max
            || (run?.km ?? 0) > (other.km ?? .infinity) + 1e-6
            || (run?.effort ?? 0) > (other.effort ?? .max)
            || kind == .lift && other.isLight == true && !isLight
    }
}
