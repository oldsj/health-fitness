/// The rules of the week that can stop a move.
public enum WeekRule: String, Hashable, Codable, Sendable, CaseIterable {
    /// No two hard runs on two days in a row.
    case hardRunsApart = "W1"
    /// No leg lifting the day before a quality or long run.
    case freshLegs = "W2"
    /// No lifting on two days in a row.
    case liftsApart = "W3"
    /// No lift on the day of the long run.
    case noLiftOnLongRun = "W4"
    /// Enough rest days.
    case restDays = "W5"
    /// No leg lifting in the 2 days before a race.
    case beforeRace = "W6"
    /// Only on days the user has.
    case freeDays = "W7"
    /// A sore spot, a break or another daily rule doesn't have it on that day.
    case dailyRules = "daily"
}

/// What happens when the user puts a workout on another day.
public enum MoveResult: Hashable, Codable, Sendable {
    /// - Parameters:
    ///   - week: The week with the move. Save the move in `SavedWeek.moves` to keep it.
    ///   - alsoMoved: What else has another day now.
    ///   - note: It goes against a wish, such as the long run on a Friday.
    case fits(week: WeekPlan, alsoMoved: [WorkoutChange], note: String?)
    /// Nothing changes. `text` names both workouts and the day.
    case stopped(by: WeekRule, text: String)
}

/// Checks one move for Rearrange. Changes nothing by itself, and never drops a workout.
///
/// - Parameter move: From a day that isn't over to another one of this week.
public func check(_ move: WeekMove, _ derived: Derived, _ today: Today, config: Config) -> MoveResult {
    // A first version, to build against.
    .stopped(by: .dailyRules, text: "Moving isn't ready yet.")
}

extension WeekPlan {
    /// Which days are cells in the picture of the week, so that phone and watch agree.
    ///
    /// With 5 or more days that have a workout it is all seven, days of rest included. With fewer
    /// it is only those days. A day that turned into rest or was skipped keeps its cell, unless
    /// its workout has moved to a new day: then that day takes the cell over.
    ///
    /// - Parameters:
    ///   - first: The days with a workout in the week as first made.
    ///   - now: The days with a workout as the week stands, done ones too.
    public static func cells(weekOf day: LocalDate, first: Set<LocalDate>, now: Set<LocalDate>) -> [LocalDate]
    {
        let all = (0..<7).map { day.weekStart.adding(days: $0) }
        var cells = now.intersection(all)
        for day in all where first.contains(day) && cells.count < first.count { cells.insert(day) }
        return cells.count >= 5 ? all : all.filter(cells.contains)
    }
}
