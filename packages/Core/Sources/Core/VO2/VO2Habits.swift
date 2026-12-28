/// Finds what a person does regularly, and says which workouts count for docs/vo2max.md.
///
/// Nothing in this file is ever given a heart rate or a VO2 max, so a workout can't be left
/// out because of its result. Keep it that way.

public enum VO2WorkoutKind: String, Hashable, Codable, Sendable, CaseIterable {
    case walk, run
}

/// What a workout's speed and heart rate were taken from. The two are never mixed in one line.
public enum VO2Measure: String, Hashable, Codable, Sendable {
    /// Minutes 5 to 60 of a walk, 10 to 30 of a run.
    case steadyMinutes
    /// The whole workout, because nothing finer is known.
    case wholeWorkout
}

/// Under what conditions a workout was done. It holds no result on purpose.
public struct VO2Conditions: Hashable, Sendable {
    public var kind: VO2WorkoutKind
    public var measure: VO2Measure
    public var day: LocalDate
    /// The local start time in hours, such as 7.25 for 7:15 AM.
    public var startHour: Double
    public var isOutdoor: Bool
    /// The length of the whole workout.
    public var minutes: Double
    /// Meters a second.
    public var speed: Double
    /// Since the end of the workout before it. `nil` if there was none lately.
    public var hoursSinceWorkout: Double?
    /// Celsius. `nil` if unknown, and then the workout doesn't count.
    public var temperature: Double?
    /// Meters up for each kilometer. `nil` if unknown, and then the workout doesn't count.
    public var climb: Double?
    /// Meters between the start and the end for each kilometer, below 0 for downhill.
    public var netClimb: Double?
    /// From 0 to 1, the share of the time spent standing still.
    public var stoppedShare: Double
    /// From 0 to 1, the share of the minutes that have a heart rate. Not how high it was.
    public var heartRateCoverage: Double

    public init(
        kind: VO2WorkoutKind, measure: VO2Measure = .steadyMinutes, day: LocalDate, startHour: Double,
        isOutdoor: Bool, minutes: Double, speed: Double, hoursSinceWorkout: Double?, temperature: Double?,
        climb: Double?, netClimb: Double?, stoppedShare: Double, heartRateCoverage: Double
    ) {
        self.kind = kind
        self.measure = measure
        self.day = day
        self.startHour = startHour
        self.isOutdoor = isOutdoor
        self.minutes = minutes
        self.speed = speed
        self.hoursSinceWorkout = hoursSinceWorkout
        self.temperature = temperature
        self.climb = climb
        self.netClimb = netClimb
        self.stoppedShare = stoppedShare
        self.heartRateCoverage = heartRateCoverage
    }
}

/// What someone does regularly, which is the source of their line.
public struct VO2Habit: Hashable, Codable, Sendable {
    public var kind: VO2WorkoutKind
    public var measure: VO2Measure
    /// The usual start in local hours. `nil` is any time of day, for someone without a usual one.
    public var startHour: Double?

    public init(kind: VO2WorkoutKind, measure: VO2Measure = .steadyMinutes, startHour: Double?) {
        self.kind = kind
        self.measure = measure
        self.startHour = startHour
    }

    public var hasUsualTime: Bool { startHour != nil }
}

/// A habit to choose from, with how many workouts it has. Never with what they would give.
public struct VO2Choice: Hashable, Sendable {
    public let habit: VO2Habit
    public let workouts: Int
}

/// Whether a workout counts today, or the first reason why not.
public enum VO2Verdict: String, Hashable, Codable, Sendable {
    case counts
    // Never counts
    case indoors, soonAfterWorkout, tooShort
    case unknownTemperature, tooWarm
    case unknownClimb, hilly
    case tooManyStops, heartRateMissing
    // Not for this habit
    case noHabit, otherKind, otherMeasure, otherTime
    /// Too long ago, or before a break of more than three weeks.
    case tooOld
    case unusualPace
}

/// The settings of docs/vo2max.md.
public struct VO2Config: Hashable, Codable, Sendable {
    // Limits for every workout
    public var minMinutes = 20.0
    public var minHoursSinceWorkout = 3.0
    /// Celsius.
    public var maxTemperature = 22.0
    /// Meters for each kilometer.
    public var maxClimb = 15.0
    public var maxNetClimb = 5.0
    public var maxStoppedShare = 0.1
    public var minHeartRateCoverage = 0.9

    // The habit
    public var windowDays = 42
    public var minWalks = 10
    public var minRuns = 5
    public var minWeeks = 3
    /// How far from the usual time a workout may start.
    public var nearHours = 1.5
    /// How far from the middle pace it may be, as a share.
    public var paceBand = 0.15

    // Breaks
    /// After this many days without a counted workout, the figure is gray.
    public var grayAfterDays = 14
    /// After this many there is none, and counting starts afresh.
    public var maxGapDays = 21

    // The figure
    public var levelDays = 90
    public var restingDays = 28
    /// Up to this scatter, the workouts are steady enough for a figure of our own.
    public var maxScatter = 0.12
    /// Once there is a figure, it stays up to this scatter, so that it doesn't come and go.
    public var maxScatterToStay = 0.16
    /// The smallest scatter used for the band.
    public var minScatter = 0.05
    /// A guess for slow swings, such as sleep and season.
    public var slowSwing = 0.02
    public var slowSwingAnyTime = 0.04
    /// How far off the level can be, in ml/kg/min.
    public var levelError = 6.0
    /// The same as a share, if the level comes from a formula. The larger of the two is used.
    public var formulaError = 0.1
    /// Meters. Only for a walker whose height is unknown, where it hardly matters.
    public var fallbackHeight = 1.7

    public init() {}

    func minWorkouts(_ kind: VO2WorkoutKind) -> Int { kind == .walk ? minWalks : minRuns }
}

/// Picks workouts by their conditions alone.
struct VO2Picker {
    /// A workout within the limits. Days are counted from `today`, so past ones are below 0.
    struct Fit {
        /// Its place in the list that was passed in.
        let index: Int
        let conditions: VO2Conditions
        let day: Int
        let week: Int
    }

    let config: VO2Config
    let today: LocalDate
    /// By day, the earliest first.
    private let fits: [Fit]

    init(_ workouts: [VO2Conditions], today: LocalDate, config: VO2Config) {
        self.config = config
        self.today = today
        fits = workouts.enumerated().compactMap { index, workout in
            guard workout.day <= today, Self.limit(workout, config) == nil else { return nil }
            return Fit(
                index: index, conditions: workout, day: workout.day.days(since: today),
                week: workout.day.weekStart.days(since: today))
        }.sorted { ($0.day, $0.index) < ($1.day, $1.index) }
    }

    var firstDay: Int? { fits.first?.day }

    /// The first limit that the workout is over, whatever the habit is.
    private static func limit(_ workout: VO2Conditions, _ config: VO2Config) -> VO2Verdict? {
        if !workout.isOutdoor { return .indoors }
        if let hours = workout.hoursSinceWorkout, hours < config.minHoursSinceWorkout {
            return .soonAfterWorkout
        }
        guard workout.minutes >= config.minMinutes else { return .tooShort }
        guard let temperature = workout.temperature else { return .unknownTemperature }
        guard temperature <= config.maxTemperature else { return .tooWarm }
        guard let climb = workout.climb, let netClimb = workout.netClimb else { return .unknownClimb }
        guard climb <= config.maxClimb, abs(netClimb) <= config.maxNetClimb else { return .hilly }
        guard workout.stoppedShare <= config.maxStoppedShare, workout.speed > 0 else { return .tooManyStops }
        guard workout.heartRateCoverage >= config.minHeartRateCoverage else { return .heartRateMissing }
        return nil
    }

    /// The workouts that count for a habit on a day, or `nil` if there are too few for a figure.
    func counted(_ habit: VO2Habit, on day: Int, days: Int? = nil) -> [Fit]? {
        var found = recent(on: day, days: days ?? config.windowDays).filter { matches($0.conditions, habit) }
        guard let last = found.last, day - last.day <= config.maxGapDays else { return nil }
        if let restart = found.indices.dropFirst().last(where: {
            found[$0].day - found[$0 - 1].day > config.maxGapDays
        }) {
            found.removeFirst(restart)
        }
        found = nearMiddlePace(found)
        guard found.count >= config.minWorkouts(habit.kind),
            Set(found.map(\.week)).count >= config.minWeeks
        else { return nil }
        return found
    }

    /// The habits that would give a figure on a day, the best first. Any time of day is offered
    /// only if there is no usual one.
    func choices(on day: Int) -> [VO2Choice] {
        let recent = recent(on: day, days: config.windowDays)
        let usual = Set(
            recent.map { fit in
                let center = fit.conditions.startHour
                var habit = VO2Habit(
                    kind: fit.conditions.kind, measure: fit.conditions.measure, startHour: center)
                let near = nearMiddlePace(recent.filter { matches($0.conditions, habit) })
                // Around this workout's time, so that starts before and after midnight stay together.
                let offset = median(near.map { Self.hours(from: center, to: $0.conditions.startHour) }) ?? 0
                habit.startHour = Self.aroundTheDay(((center + offset) * 2).rounded() / 2)
                return habit
            })
        var kept: [VO2Choice] = []
        for choice in ranked(usual, on: day)
        where !kept.contains(where: { isSame($0.habit, choice.habit) }) {
            kept.append(choice)
        }
        guard kept.isEmpty else { return kept }
        return ranked(
            Set(
                recent.map {
                    VO2Habit(kind: $0.conditions.kind, measure: $0.conditions.measure, startHour: nil)
                }),
            on: day)
    }

    /// The same kind at about the same time.
    func isSame(_ a: VO2Habit, _ b: VO2Habit) -> Bool {
        guard a.kind == b.kind, a.measure == b.measure else { return false }
        guard let first = a.startHour, let second = b.startHour else {
            return a.startHour == b.startHour
        }
        return abs(Self.hours(from: first, to: second)) <= config.nearHours
    }

    func verdicts(_ workouts: [VO2Conditions], for habit: VO2Habit?) -> [VO2Verdict] {
        let counted = Set(habit.flatMap { self.counted($0, on: 0) }?.map(\.index) ?? [])
        // Without enough of them there is no middle pace to be far from, so all that match count.
        let isEnough = !counted.isEmpty
        let since = isEnough ? fits.filter { counted.contains($0.index) }.first?.day : nil
        return workouts.enumerated().map { index, workout in
            if let limit = Self.limit(workout, config) { return limit }
            guard let habit else { return .noHabit }
            if workout.kind != habit.kind { return .otherKind }
            if workout.measure != habit.measure { return .otherMeasure }
            if !matches(workout, habit) { return .otherTime }
            let day = workout.day.days(since: today)
            guard day <= 0, day > -config.windowDays else { return .tooOld }
            guard isEnough, !counted.contains(index) else { return .counts }
            // Before a break that made counting start afresh.
            if let since, since - day > config.maxGapDays { return .tooOld }
            return .unusualPace
        }
    }

    private func ranked(_ habits: Set<VO2Habit>, on day: Int) -> [VO2Choice] {
        habits.compactMap { habit in
            counted(habit, on: day).map { VO2Choice(habit: habit, workouts: $0.count) }
        }.sorted { a, b in
            if a.workouts != b.workouts { return a.workouts > b.workouts }
            if a.habit.kind != b.habit.kind { return a.habit.kind == .run }
            if a.habit.measure != b.habit.measure { return a.habit.measure == .steadyMinutes }
            return (a.habit.startHour ?? 0) < (b.habit.startHour ?? 0)
        }
    }

    private func recent(on day: Int, days: Int) -> ArraySlice<Fit> {
        fits[place(of: day - days + 1)..<place(of: day + 1)]
    }

    /// The first place in `fits` on or after a day.
    private func place(of day: Int) -> Int {
        var low = 0
        var high = fits.count
        while low < high {
            let middle = (low + high) / 2
            if fits[middle].day < day { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func matches(_ workout: VO2Conditions, _ habit: VO2Habit) -> Bool {
        guard workout.kind == habit.kind, workout.measure == habit.measure else { return false }
        guard let hour = habit.startHour else { return true }
        return abs(Self.hours(from: hour, to: workout.startHour)) <= config.nearHours
    }

    private func nearMiddlePace(_ workouts: [Fit]) -> [Fit] {
        guard let middle = median(workouts.map(\.conditions.speed)) else { return [] }
        return workouts.filter { abs($0.conditions.speed / middle - 1) <= config.paceBand }
    }

    /// The short way around the clock, from -12 to 12.
    private static func hours(from: Double, to: Double) -> Double {
        let apart = aroundTheDay(to - from)
        return apart > 12 ? apart - 24 : apart
    }

    private static func aroundTheDay(_ hour: Double) -> Double {
        let rest = hour.truncatingRemainder(dividingBy: 24)
        return rest < 0 ? rest + 24 : rest
    }
}

extension VO2Lines {
    /// Goes on from the last day it saw. A line stays as long as it gives a figure. When it no
    /// longer does and there is another habit, that one takes over with a line of its own.
    mutating func follow(_ picker: VO2Picker, chosen: VO2Habit?) {
        defer { day = picker.today }
        if let chosen {
            use(lines.firstIndex { $0.habit == chosen }, or: chosen)
            return
        }
        guard let first = day.map({ min(0, $0.days(since: picker.today)) }) ?? picker.firstDay else { return }
        for day in first...0 {
            let now = active.map { lines[$0].habit }
            let isGoing = now.map { picker.counted($0, on: day) != nil } ?? false
            if isGoing, now?.hasUsualTime == true { continue }
            guard let best = picker.choices(on: day).first?.habit, !isGoing || best.hasUsualTime else {
                continue
            }
            // An old habit that is back goes on with its own line.
            use(
                lines.firstIndex {
                    picker.isSame($0.habit, best) && picker.counted($0.habit, on: day) != nil
                }, or: best)
        }
    }

    private mutating func use(_ index: Int?, or habit: VO2Habit) {
        if index == nil { lines.append(VO2Line(habit: habit)) }
        active = index ?? lines.count - 1
    }
}
