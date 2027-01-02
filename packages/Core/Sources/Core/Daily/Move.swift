/// The rules of the week that can stop a move.
public enum WeekRule: String, Hashable, Codable, Sendable, CaseIterable {
    /// No two hard runs on two days in a row.
    case hardRunsApart = "W1"
    /// No leg lifting the day before a quality or long run.
    case freshLegs = "W2"
    /// Enough days without a lift between two.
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
    ///   - week: The week with the move. To keep it, save the move in `SavedWeek.moves` and this week
    ///     as `SavedWeek.latest`.
    ///   - alsoMoved: What else has another day now. `rest` is in here too.
    ///   - note: It goes against a wish, such as the long run on a Friday.
    case fits(week: WeekPlan, alsoMoved: [WorkoutChange], note: String?)
    /// Nothing changes. `text` names both workouts and the day.
    case stopped(by: WeekRule, text: String)
}

/// Checks one move for Rearrange: the two days trade places. Changes nothing by itself, and there
/// is as much in the week as before.
///
/// - Parameter move: From a day that isn't over to another one of this week. If its day has two
///   workouts, both move.
public func check(_ move: WeekMove, _ derived: Derived, _ today: Today, config: Config) -> MoveResult {
    Decision(derived, today, config).check(move)
}

extension Decision {
    func check(_ move: WeekMove) -> MoveResult {
        var ask = ask
        ask.ignoresDeadlines = true
        let now = planner.lay(ask)
        ask.isByHand = true
        let layout = planner.layout(ask)
        var cells = now.days.map(\.cell)
        guard let from = now.days.firstIndex(where: { $0.date == move.from }),
            now.kinds(on: move.from).contains(move.kind)
        else {
            return .stopped(
                by: .dailyRules, text: "There's no \(move.kind.name) on \(move.from.weekdayName) to move.")
        }
        guard let to = now.days.firstIndex(where: { $0.date == move.to }), from != to,
            layout.days[to].fixed == nil,
            layout.days[from].fixed == nil
        else {
            return .stopped(by: .freeDays, text: "\(move.to.weekdayName) can't change any more.")
        }

        let before = layout.brokenRules(cells)
        cells.swapAt(from, to)
        // The week as it was can hold the one exception to W2.
        let light = now.lightLegsOn.flatMap { [move.from, move.to].contains($0) ? nil : $0 }
        if let broken = layout.brokenRules(cells).first(where: { light == nil || !before.contains($0) }) {
            return .stopped(by: broken.rule, text: stopText(broken, cells, layout))
        }
        let laid = planner.fill(cells, lightLegsOn: light, ask)
        guard laid.days.allSatisfy({ $0.workouts.count == $0.cell.kinds.count { $0 != .rest } }) else {
            return .stopped(
                by: .dailyRules,
                text: "There's too little distance left for the \(move.kind.name) on \(move.to.weekdayName).")
        }

        let others =
            cells[to].kinds.filter { $0 != move.kind }.map {
                WorkoutChange(kind: $0, from: move.from, to: move.to)
            }
            + cells[from].kinds.map { WorkoutChange(kind: $0, from: move.to, to: move.from) }
        let wished = [move.from, move.to].map { config.plan.longRunDays.contains($0.weekday) }
        let isAgainstWish =
            wished[0] != wished[1] && cells[wished[0] ? to : from].first == .long
        let longRunDay = cells[to].first == .long ? move.to : move.from
        return .fits(
            week: weekPlan(laid), alsoMoved: others,
            note: isAgainstWish ? "\(longRunDay.weekdayName) isn't one of your long run days." : nil)
    }

    /// Both workouts, the day, and the rule in plain words.
    private func stopText(_ broken: WeekLayout.Broken, _ cells: [Cell], _ layout: WeekLayout) -> String {
        let day = layout.days[broken.index].date
        let cell = cells[broken.index]
        let hard = cell.kinds.first(where: \.isHardRun) ?? cell.first
        let yesterday =
            broken.index > 0 ? cells[broken.index - 1].kinds : planner.done.kinds(on: day.adding(days: -1))
        let would = { (kind: WorkoutKind) in "\(kind.subject) would be on \(day.weekdayName)" }
        switch broken.rule {
        case .hardRunsApart:
            let other = yesterday.first(where: \.isHardRun).map {
                $0 == .quality ? "quality" : "the \($0.name)"
            }
            return
                "\(would(hard)), \(other.map { "the day after \($0)" } ?? "right beside another hard day"). Hard runs need a day between them."
        case .freshLegs:
            return
                "\(would(hard)), the day after a lift. Lifts work your legs, and the \(hard.name) needs them fresh."
        case .liftsApart:
            let days = layout.liftRestDays == 1 ? "a day" : "\(Words.numbers[layout.liftRestDays]) days"
            return "\(would(.lift)), too close to another one. Lifts need \(days) between them."
        case .noLiftOnLongRun: return "\(would(.lift)), with the long run. No lift on the long run day."
        case .restDays: return "\(would(cell.first)), and that leaves too few days of rest."
        case .beforeRace:
            return "\(would(.lift)), too close to the race. Leg lifting stops two days before it."
        case .freeDays:
            return layout.days[broken.index].isFree
                ? "\(day.weekdayName) has room for one workout." : "You keep \(day.weekdayName)s free."
        case .dailyRules: return "\(would(cell.first)), and that is ruled out for now."
        }
    }
}
