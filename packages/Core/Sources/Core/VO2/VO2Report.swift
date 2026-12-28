import Foundation

/// One walk or run with its result. The method is in docs/vo2max.md.
///
/// This is not a medical value. It changes no limit, and nothing that picks a workout reads it.
public struct VO2Workout: Hashable, Sendable {
    public let id: String
    public let conditions: VO2Conditions
    /// The average, over the part that `conditions.measure` names.
    public let heartRate: Double?
    /// The VO2 max that Apple Health still has for this workout. `nil` if there is none, the user
    /// deleted it, or it came from a step test.
    public let appleValue: Double?

    public init(id: String, conditions: VO2Conditions, heartRate: Double?, appleValue: Double?) {
        func usable(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        var conditions = conditions
        // Whoever picks the workouts can't see the heart rate, only that it is missing.
        if usable(heartRate) == nil { conditions.heartRateCoverage = 0 }
        self.id = id
        self.conditions = conditions
        self.heartRate = usable(heartRate)
        self.appleValue = usable(appleValue)
    }
}

public struct VO2Person: Hashable, Sendable {
    /// Measured, or `estimatedMaximum(age:)`. Never the highest one seen: that could only rise.
    public var maximumHeartRate: Double
    /// One for each day that has one.
    public var restingHeartRates: [LocalDate: Double]
    /// Meters.
    public var height: Double?

    public init(maximumHeartRate: Double, restingHeartRates: [LocalDate: Double], height: Double?) {
        self.maximumHeartRate = maximumHeartRate
        self.restingHeartRates = restingHeartRates
        self.height = height
    }

    /// Tanaka 2001. About 10 beats off for single people.
    public static func estimatedMaximum(age: Double) -> Double { 208 - 0.7 * age }
}

/// The lines so far. Save it and pass it in again: the level of a line is set once, so it can't
/// be worked out again after an Apple value was deleted. It is health data.
public struct VO2Lines: Hashable, Codable, Sendable {
    var lines: [VO2Line] = []
    /// The place in `lines` of the one in use.
    var active: Int?
    /// The last day it was worked out for.
    var day: LocalDate?

    public init() {}

    /// Only when the user asks for it. The next report sets the level from the latest workouts.
    public mutating func setLevelAgain(for habit: VO2Habit) {
        for index in lines.indices where lines[index].habit == habit {
            lines[index].basis = nil
            lines[index].level = nil
        }
    }
}

/// One habit with the numbers that stay the same for as long as its line lives.
struct VO2Line: Hashable, Codable, Sendable {
    struct Basis: Hashable, Codable, Sendable {
        /// The usual one, in meters a second.
        let speed: Double
        let restingHeartRate: Double
        let maximumHeartRate: Double
        let height: Double
    }

    struct Level: Hashable, Codable, Sendable {
        /// Divided by the middle share of the heart rate reserve, it gives the VO2 max.
        let constant: Double
        let source: VO2LevelSource
    }

    let habit: VO2Habit
    var basis: Basis?
    var level: Level?
}

public enum VO2LevelSource: String, Hashable, Codable, Sendable {
    /// Apple's values of the same workouts.
    case apple
    /// The energy cost of running, because Apple's values are missing.
    case formula
}

public struct VO2Figure: Hashable, Sendable {
    /// In ml/kg/min.
    public let value: Double
    /// How far the line may be off to either side when it moves.
    public let band: Double
    /// Where the true value could really be. Much wider than the band.
    public let levelRange: ClosedRange<Double>
    public let levelSource: VO2LevelSource
}

/// What the last six weeks up to a day gave.
public struct VO2Reading: Hashable, Sendable {
    public let day: LocalDate
    public let lastWorkout: LocalDate
    public let workouts: Int
    /// Beats a minute.
    public let heartRateAtUsualSpeed: Double
    /// How much single workouts differ, as a share.
    public let scatter: Double
    /// The middle of Apple's values for the same workouts.
    public let appleValue: Double?
    /// `nil` if the workouts are too unsteady, or nothing sets the level.
    public let figure: VO2Figure?
}

public enum VO2Trend: String, Hashable, Codable, Sendable {
    case up, down, steady
}

public enum VO2Answer: Hashable, Sendable {
    public enum Age: Hashable, Sendable { case fresh, gray }
    public enum Missing: Hashable, Sendable {
        case tooFewWorkouts
        /// No resting heart rate, or one that isn't below the maximum.
        case heartRateRange
    }

    case figure(VO2Figure, Age)
    /// The workouts differ too much. Apple's values of the same workouts stand in, if there are any.
    case tooUnsteady(apple: Double?)
    /// Walks without Apple's values: only the heart rate at the usual speed can be shown.
    case heartRateOnly
    case nothing(Missing)
}

/// The line of one habit. Never join two of them: the seam would look like a change in fitness.
public struct VO2LineHistory: Hashable, Sendable {
    public let habit: VO2Habit
    public let isCurrent: Bool
    /// A reading for each day, in a new part after each break.
    public let parts: [[VO2Reading]]
}

public struct VO2Report: Hashable, Sendable {
    /// What the line is made from.
    public let habit: VO2Habit?
    /// Every habit that would do, the suggested one first.
    public let choices: [VO2Choice]
    public let answer: VO2Answer
    public let reading: VO2Reading?
    /// Against six weeks earlier on the same line. `nil` if there was no figure then.
    public let trend: VO2Trend?
    public let lines: [VO2LineHistory]
    /// One for each workout, by its ID.
    public let verdicts: [String: VO2Verdict]
    /// To pass in next time.
    public let saved: VO2Lines

    /// - Parameters:
    ///   - workouts: All walks and runs that the chart should show, at least the last 90 days.
    ///   - chosen: The user's own choice. Without it, the app looks for the habit.
    ///   - saved: From the report before. Leave it out only the first time.
    public init(
        for today: LocalDate, workouts: [VO2Workout], person: VO2Person, chosen: VO2Habit? = nil,
        saved: VO2Lines = VO2Lines(), config: VO2Config = VO2Config()
    ) {
        let conditions = workouts.map(\.conditions)
        let picker = VO2Picker(conditions, today: today, config: config)
        var state = saved
        state.follow(picker, chosen: chosen)

        let reader = VO2Reader(workouts: workouts, person: person, picker: picker, config: config)
        for index in state.lines.indices { reader.setLevel(of: &state.lines[index]) }

        let line = state.active.map { state.lines[$0] }
        let parts = state.lines.map(reader.parts)
        func current(on day: LocalDate) -> VO2Reading? {
            state.active.flatMap { parts[$0].joined().first { $0.day == day } }
        }
        let reading = current(on: today)
        habit = line?.habit
        choices = picker.choices(on: 0)
        self.reading = reading
        answer = reader.answer(line, reading)
        trend = current(on: today.adding(days: -config.windowDays))?.figure.flatMap { before in
            reading?.figure.map { Self.trend(from: before, to: $0) }
        }
        lines = state.lines.indices.map {
            VO2LineHistory(
                habit: state.lines[$0].habit, isCurrent: $0 == state.active,
                parts: parts[$0])
        }
        verdicts = Dictionary(
            zip(workouts.map(\.id), picker.verdicts(conditions, for: line?.habit)), uniquingKeysWith: { $1 })
        self.saved = state
    }

    private static func trend(from before: VO2Figure, to now: VO2Figure) -> VO2Trend {
        let change = now.value - before.value
        let noise = 2 * (before.band * before.band + now.band * now.band).squareRoot()
        return abs(change) <= noise ? .steady : change > 0 ? .up : .down
    }
}

/// Turns the workouts that were picked into numbers. It can't change which ones count.
private struct VO2Reader {
    let workouts: [VO2Workout]
    let person: VO2Person
    let picker: VO2Picker
    let config: VO2Config

    /// Once for each line, on the last day it gave a figure. For a line in use that is today.
    func setLevel(of line: inout VO2Line) {
        guard line.basis == nil || line.level == nil, let first = picker.firstDay,
            let day = stride(from: 0, through: first, by: -1)
                .first(where: { picker.counted(line.habit, on: $0) != nil }),
            let latest = picker.counted(line.habit, on: day)
        else { return }
        if line.basis == nil { line.basis = basis(latest, on: day) }
        guard let basis = line.basis, line.level == nil else { return }

        let levels = (picker.counted(line.habit, on: day, days: config.levelDays) ?? latest).compactMap {
            fit in
            workouts[fit.index].appleValue.map { $0 * share(fit, basis) }
        }
        if levels.count >= config.minWorkouts(line.habit.kind) {
            line.level = VO2Line.Level(constant: middle(levels), source: .apple)
        } else if line.habit.kind == .run {
            line.level = VO2Line.Level(
                constant: cost(.run, speed: basis.speed, height: basis.height), source: .formula)
        }
    }

    private func basis(_ latest: [VO2Picker.Fit], on day: Int) -> VO2Line.Basis? {
        let resting = (1...max(1, config.restingDays)).compactMap {
            person.restingHeartRates[picker.today.adding(days: day - $0)]
        }
        guard let speed = median(latest.map(\.conditions.speed)), let rest = median(resting), rest > 0,
            person.maximumHeartRate > rest
        else { return nil }
        return VO2Line.Basis(
            speed: speed, restingHeartRate: rest, maximumHeartRate: person.maximumHeartRate,
            height: person.height.flatMap { $0 > 0 ? $0 : nil } ?? config.fallbackHeight)
    }

    /// - Parameter maxScatter: Above it there is no figure.
    private func reading(_ line: VO2Line, on day: Int, maxScatter: Double) -> VO2Reading? {
        guard let basis = line.basis, let fits = picker.counted(line.habit, on: day), let last = fits.last
        else { return nil }
        let shares = fits.map { share($0, basis) }
        let share = middle(shares)
        let scatter = 1.4826 * (median(shares.map { abs(log($0 / share)) }) ?? 0)
        let apple = fits.compactMap { workouts[$0.index].appleValue }
        return VO2Reading(
            day: picker.today.adding(days: day), lastWorkout: last.conditions.day, workouts: fits.count,
            heartRateAtUsualSpeed: basis.restingHeartRate + share
                * (basis.maximumHeartRate - basis.restingHeartRate),
            scatter: scatter, appleValue: apple.isEmpty ? nil : middle(apple),
            figure: scatter > maxScatter
                ? nil : line.level.map { figure($0, line.habit, share, scatter, count: fits.count) })
    }

    private func figure(
        _ level: VO2Line.Level, _ habit: VO2Habit, _ share: Double, _ scatter: Double, count: Int
    ) -> VO2Figure {
        let value = level.constant / share
        let single = max(scatter, config.minScatter)
        let slow = habit.hasUsualTime ? config.slowSwing : config.slowSwingAnyTime
        // 1.2, because the middle half wastes a little of what the workouts say.
        let band = value * (1.2 * single * single / Double(count) + slow * slow).squareRoot()
        let error =
            level.source == .apple ? config.levelError : max(config.levelError, config.formulaError * value)
        return VO2Figure(
            value: value, band: band, levelRange: value - error...value + error, levelSource: level.source)
    }

    func answer(_ line: VO2Line?, _ reading: VO2Reading?) -> VO2Answer {
        guard let line, picker.counted(line.habit, on: 0) != nil else { return .nothing(.tooFewWorkouts) }
        guard let reading else { return .nothing(.heartRateRange) }
        guard let figure = reading.figure else {
            return line.level == nil && reading.scatter <= config.maxScatter
                ? .heartRateOnly : .tooUnsteady(apple: reading.appleValue)
        }
        let age = reading.day.days(since: reading.lastWorkout)
        return .figure(figure, age > config.grayAfterDays ? .gray : .fresh)
    }

    func parts(_ line: VO2Line) -> [[VO2Reading]] {
        guard let first = picker.firstDay else { return [] }
        var parts: [[VO2Reading]] = []
        var isOpen = false
        for day in first...0 {
            let hadFigure = isOpen && parts.last?.last?.figure != nil
            guard
                let reading = reading(
                    line, on: day, maxScatter: hadFigure ? config.maxScatterToStay : config.maxScatter)
            else {
                isOpen = false
                continue
            }
            if !isOpen { parts.append([]) }
            parts[parts.count - 1].append(reading)
            isOpen = true
        }
        return parts
    }

    /// The share of the heart rate reserve that the workout would have taken at the usual speed.
    private func share(_ fit: VO2Picker.Fit, _ basis: VO2Line.Basis) -> Double {
        let kind = fit.conditions.kind
        let used =
            ((workouts[fit.index].heartRate ?? 0) - basis.restingHeartRate)
            / (basis.maximumHeartRate - basis.restingHeartRate)
        // At or below the resting heart rate is an error of the watch. It stays the lowest one,
        // which the middle leaves out, instead of being dropped for its result.
        return max(used, 0.01) * cost(kind, speed: basis.speed, height: basis.height)
            / cost(kind, speed: fit.conditions.speed, height: basis.height)
    }

    /// Oxygen in ml/kg/min on the flat: Ludlow and Weyand for walks, ACSM for runs.
    private func cost(_ kind: VO2WorkoutKind, speed: Double, height: Double) -> Double {
        switch kind {
        case .walk: 3.5 + 3.85 + 5.97 * speed * speed / height
        case .run: 3.5 + 0.2 * speed * 60
        }
    }

    /// Without the highest and the lowest quarter, the average of the rest.
    private func middle(_ values: [Double]) -> Double {
        let quarter = values.count / 4
        return mean(Array(values.sorted().dropFirst(quarter).dropLast(quarter))) ?? 0
    }
}
