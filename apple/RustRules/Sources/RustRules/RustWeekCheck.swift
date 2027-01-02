import AppLogic
import BarVideo
import Core
import Store

/// The word for each day of a suggestion, from `WeekCheck` in the Rust core (core/crates/rules). "How far the check is" in
/// docs/planning.md says what it knows.
public struct RustWeekCheck: SuggestionCheck {
    public init() {}

    /// Throws when the core has no answer. Then no day has a word, so none can be used.
    public func words(for days: [AskedDay], _ known: Known) throws -> [LocalDate: DayWord] {
        // The race also if its plan is on hold for a sore spot: it is still set, so the days around it are held to it.
        try known.rulesToday.map { try words(for: days, $0, race: known.race) } ?? [:]
    }

    func words(for days: [AskedDay], _ rules: RulesToday, race: RaceGoal?) throws -> [LocalDate: DayWord] {
        let race = race.flatMap { $0.day >= rules.input.day ? $0 : nil }
        let said = try weekWords(
            input: RulesInput(
                rules.input, daysToRace: rules.input.daysToRace ?? race?.day.days(since: rules.input.day)),
            config: RulesConfig(rules.config, isMixGuessed: rules.isMixGuessed(for: days)),
            week: RulesWeek(rules, raceKm: race?.km), days: days.map(RulesAskedDay.init))
        let reasons = Reasons(rules)
        let hasRun = days.reduce(into: [:]) { $0[$1.day.text] = $1.workouts?.contains { $0.kind.isOwnRun } }
        var words: [LocalDate: DayWord] = [:]
        for one in said {
            guard let day = LocalDate(one.day), let word = one.word else { continue }
            // The core doesn't know of this wish.
            let rides =
                rules.config.plan.ridesForRuns && hasRun[one.day] == true
                ? [DayReason("You asked for rides instead of runs for now.")] : []
            switch word {
            case .fits: words[day] = rides.isEmpty ? .fits : .fitsBut(rides)
            case .fitsBut(let why): words[day] = .fitsBut(reasons.all(why, on: day) + rides)
            case .notPossible(let why): words[day] = .notPossible(reasons.all(why, on: day))
            }
        }
        return words
    }
}

extension RulesToday {
    /// Someone who wants one run a week starts running with one a week. A week with more isn't what they wanted, and on its
    /// morning the app goes by that week (`HeldWeek`), with the runs that are done. So nobody has asked for only one.
    fileprivate func isMixGuessed(for days: [AskedDay]) -> Bool {
        var runs = [input.day.weekStart: runsThisWeek]
        for day in days {
            // A day that nobody knows may have one.
            runs[day.day.weekStart, default: 0] +=
                day.workouts?.count { $0.kind == .race || $0.kind.isOwnRun } ?? 1
        }
        return config.plan.isMixGuessed || runs.values.contains { $0 > 1 }
    }
}

extension SessionKind {
    fileprivate var isOwnRun: Bool {
        switch self {
        case .runEasy, .runQuality, .runLong: true
        case .race, .ride, .lift, .walk, .rest: false
        }
    }
}

// MARK: What is asked

extension LocalDate {
    /// "2026-03-01"
    var text: String { Day(self).text }
}

extension RulesWeek {
    init(_ it: RulesToday, raceKm: Double?) {
        self.init(
            // The first one counts, as in the planner.
            freeDays: Dictionary(
                it.freeDays.map {
                    (
                        Int64($0.weekday),
                        RulesFreeDay(minutes: $0.minutes.map(Int64.init), allowsTwo: $0.allowsTwo)
                    )
                }, uniquingKeysWith: { first, _ in first }),
            daysOff: it.daysOff.sorted().map(\.text), maxTrainDays: Int64(it.maxTrainDays),
            liftRestDays: Int64(it.config.plan.liftRestDays), raceKm: raceKm, paces: RulesPaces(it.input.log))
    }
}

extension RulesAskedDay {
    init(_ it: AskedDay) {
        // One workout that the core can't take makes the whole day one that nobody knows, never an empty one.
        let workouts = it.workouts?.filter { $0.kind != .rest }
        let clear = workouts?.compactMap(RulesAskedWorkout.init)
        self.init(day: it.day.text, workouts: clear?.count == workouts?.count ? clear : nil)
    }
}

extension RulesAskedWorkout {
    /// As the app would make it (`WorkoutMaker`): a run goes by its distance, and by its time only without one. Anything
    /// else goes by its time. `nil` for what the core has no words for.
    fileprivate init?(_ it: Proposal.Workout) {
        let kind: RulesAskedKind
        switch it.kind {
        case .runEasy: kind = .run(.easy)
        case .runQuality: kind = .run(.quality)
        case .runLong: kind = .run(.long)
        case .race: kind = .run(.race)
        case .ride: kind = .ride
        case .lift: kind = .lift
        case .walk: kind = .walk
        case .rest: return nil
        }
        let blocks = (it.steps ?? []).compactMap(RulesBlock.init)
        guard blocks.count == it.steps?.count ?? 0 else { return nil }
        let isRun = if case .run = kind { true } else { false }
        self.init(kind: kind, length: RulesLength(it.length, isRun: isRun), steps: blocks)
    }
}

extension RulesLength {
    fileprivate init?(_ it: Proposal.Length, isRun: Bool) {
        let (km, seconds) = (it.km.map(RulesLength.km), it.seconds.map { RulesLength.seconds(Double($0)) })
        guard let length = isRun ? km ?? seconds : seconds ?? km else { return nil }
        self = length
    }
}

extension RulesBlock {
    /// `nil` if nobody knows how long one of its steps is.
    fileprivate init?(_ it: Proposal.Block) {
        let steps = it.steps.compactMap { step in
            RulesLength(step.length, isRun: true).map { RulesStep(effort: .init(step.effort), length: $0) }
        }
        guard steps.count == it.steps.count else { return nil }
        self.init(repeats: Int64(it.repeats), steps: steps)
    }
}

extension RulesStepEffort {
    fileprivate init(_ it: Proposal.Step.Effort) {
        self =
            switch it {
            case .walk: .walk
            case .warmUp, .easy, .run, .coolDown: .easy
            case .steady, .threshold: .threshold
            // Nobody says how fast these are, so they are as hard as it gets.
            case .quick, .racePace, .hard: .hard
            }
    }
}
