/// What the user's weeks usually hold, worked out from what they did. The app starts with it as a guess, which
/// follows them until they say something else.
///
/// What the past can't tell isn't in it: whether a day off could be used, how much time there is on the others, and
/// whether a fast run was meant to be one.
public struct UsualWeek: Hashable, Sendable {
    public struct Part: Hashable, Sendable {
        /// How many a week.
        public var count: Int
        /// The weekdays that it is on in at least half of the weeks. 1 is Monday. Empty if it moves around.
        public var weekdays: [Int]
        /// How long one usually is. `nil` if none of them says. A lift by its sets, never by the clock.
        public var minutes: Double?
    }

    /// All of them, the long one too. `nil` for a kind that isn't there in most weeks.
    public var runs: Part?
    /// One that is clearly longer than the others. At most one a week.
    public var longRun: Part?
    public var lifts: Part?
    public var rides: Part?
    public var walks: Part?
    /// On how many days a week they run, lift, ride or go for a walk that they rate hard.
    public var trainingDays = 0
    /// On how many of those they do two of these.
    public var doubleDays = 0
    /// How many workouts there are in a week, walks too.
    public var workouts = 0
    /// The weekdays on which they do so in at most one of the weeks. 1 is Monday.
    public var unusedDays: [Int] = []
    /// The same if there are one or two. With more it is empty: someone who trains little has no days off to speak of.
    public var daysOff: [Int] { unusedDays.count > 2 ? [] : unusedDays }
    /// The kinds add up to less than the weeks held, so one took the place of another in some of them. Then they
    /// don't say how many of each kind are usual.
    public var isMixUnclear: Bool {
        [runs, lifts, rides, walks].reduce(0) { $0 + ($1?.count ?? 0) } < workouts
    }
    /// How many weeks it is from.
    public var weeks: Int

    public enum Guess: Hashable, Sendable {
        case week(UsualWeek)
        /// Not enough to say. In so many weeks something was done.
        case unknown(weeks: Int)
    }

    /// The last 8 weeks are looked at, and 4 with something in them are needed.
    public static let lookedAt = 8
    public static let needed = 4
}

extension History {
    /// A week here is 7 days in a row that end yesterday, so that every one is whole on any day. One in which
    /// nothing was done, such as a holiday, isn't a usual one. After two of those in a row at the end, or with
    /// days that aren't known, nobody can say what is usual now.
    ///
    /// - Parameter day: Look back from here instead of from today. From a Monday it is the same for all of that week.
    public func usualWeek(_ config: TrainingConfig = TrainingConfig(), asOf day: LocalDate? = nil)
        -> UsualWeek.Guess
    {
        let through = min(day ?? through, through)
        guard let from else { return .unknown(weeks: 0) }
        struct Session {
            var day: LocalDate
            var minutes: Double?
            /// Only a walk can use none, as in the log.
            var usesTrainingDay = true
        }
        // One that is too short for a day is none of the week's runs there either.
        let runs = Run.joined(runs, config).filter { !$0.isShort(config) }
        // Clearly longer than the usual run, as in `look(of:)` in the log. How far the longest is doesn't matter,
        // because it can have grown over these weeks.
        let distances = runs.filter { $0.kind != .race && $0.km > 0 }.map(\.km).sorted()
        func isLong(_ run: Run) -> Bool {
            guard run.kind == nil, !distances.isEmpty else { return run.kind == .long }
            return run.km >= 1.2 * distances[(distances.count - 1) / 2]
        }
        let all: [WorkoutKind: [Session]] = [
            .easy: runs.map { Session(day: $0.day, minutes: $0.minutes) },
            .long: runs.filter(isLong).map { Session(day: $0.day, minutes: $0.minutes) },
            .lift: lifts.filter { $0.counts(config) }.map {
                Session(day: $0.day, minutes: $0.sets.map(config.liftMinutes))
            },
            .ride: rides.filter { $0.countsForWeek(config) }.map {
                Session(day: $0.day, minutes: $0.minutes)
            },
            .walk: walks.filter { $0.countsForWeek(config) }.map {
                Session(day: $0.day, minutes: $0.minutes, usesTrainingDay: $0.isHard(config))
            },
        ]

        /// By week, the latest one first.
        let weeks = (0..<UsualWeek.lookedAt).map { week in
            let last = through.adding(days: -1 - 7 * week)
            return last.adding(days: -6)...last
        }.filter { $0.lowerBound >= from }.map { days in
            all.mapValues { $0.filter { days.contains($0.day) } }
        }
        let used = weeks.filter { !$0.values.allSatisfy(\.isEmpty) }
        guard used.count >= UsualWeek.needed,
            weeks.prefix(2).contains(where: { !$0.values.allSatisfy(\.isEmpty) })
        else { return .unknown(weeks: used.count) }

        func part(_ kind: WorkoutKind, atMost most: Int = .max) -> UsualWeek.Part? {
            let found = used.map { $0[kind] ?? [] }
            // Of an even number the lower one of the two in the middle, because less is the safer guess.
            let count = min(most, found.map(\.count).sorted()[(used.count - 1) / 2])
            guard count > 0 else { return nil }
            let days = found.map { Set($0.map(\.day.weekday)) }
            let often = (1...7).map { weekday in (weekday, times: days.count { $0.contains(weekday) }) }
                .filter { 2 * $0.times >= used.count }.sorted { ($1.times, $0.0) < ($0.times, $1.0) }
            let minutes = found.flatMap { $0.compactMap(\.minutes) }.sorted()
            return UsualWeek.Part(
                count: count, weekdays: often.prefix(count).map(\.0).sorted(),
                minutes: minutes.isEmpty ? nil : minutes[(minutes.count - 1) / 2])
        }
        // By weekday, because a week here has each of them once.
        let training = used.map { week in
            [WorkoutKind.easy, .lift, .ride, .walk].map {
                Set((week[$0] ?? []).filter(\.usesTrainingDay).map(\.day))
            }
        }
        func usual(_ counts: [Int]) -> Int { counts.sorted()[(counts.count - 1) / 2] }
        let unusedDays = (1...7).filter { weekday in
            training.count { $0.contains { $0.contains { $0.weekday == weekday } } } <= 1
        }
        let week = UsualWeek(
            runs: part(.easy), longRun: part(.long, atMost: 1), lifts: part(.lift), rides: part(.ride),
            walks: part(.walk),
            trainingDays: usual(training.map { $0.reduce(Set()) { $0.union($1) }.count }),
            doubleDays: usual(
                training.map { kinds in
                    kinds.reduce(Set()) { $0.union($1) }.count { day in kinds.count { $0.contains(day) } > 1 }
                }),
            workouts: usual(
                used.map { week in
                    [WorkoutKind.easy, .lift, .ride, .walk].reduce(0) { $0 + (week[$1] ?? []).count }
                }), unusedDays: unusedDays, weeks: used.count)
        guard week.runs ?? week.lifts ?? week.rides ?? week.walks != nil else {
            return .unknown(weeks: used.count)
        }
        return .week(week)
    }
}
