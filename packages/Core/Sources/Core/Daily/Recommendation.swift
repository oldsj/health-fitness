/// The answer for one day: the pick, why, and the rest of the week. The output of `decide`, kept
/// as `pick.output_json`.
public struct Recommendation: Hashable, Codable, Sendable {
    public var day: LocalDate
    public var engineVersion: Int
    public var configVersion: Int

    /// Today's main workout, or rest.
    public var pick: Workout
    /// A second workout for today, after `pick`. Only if the user allows two on this day.
    public var second: SecondWorkout?
    /// Today's workout is done, and `pick` is rest. Show `tomorrow`.
    public var isDone: Bool
    /// The user chose the pick. The reason then says what the rules think of it.
    public var isByHand: Bool
    /// The user chose the pick after today's workout was done. It says nothing about what the day was for.
    public var isExtra: Bool?
    /// On a day of rest: a walk or an easy ride, if the user likes one. Never owed.
    public var optional: Workout?

    public var reason: Reason
    /// What the plan had for today and what became of it: "Quality moves to tomorrow."
    public var changes: [WorkoutChange]
    /// A hard run that made room for a lift: moved for one that was missed, or without `to` left out for the first
    /// one in two weeks. `nil` if there is none, and once it isn't true any more.
    public var madeRoom: WorkoutChange?
    /// A day that was missed, and the usual rest day after it.
    public var missedDay: MissedDay?
    /// Up to 2 lines on what would change the pick.
    public var wouldChange: [String]

    /// Change today: up to 2, inside today's limits, the easier one first. "Not today" is always
    /// possible and isn't in here.
    public var alternatives: [Option]
    /// Everything else the user may still choose by hand, with what the rules say about it. No run
    /// while one is ruled out for good.
    public var somethingElse: [Option]
    /// The user's own: a run without a plan, a run of the last days again, and a lift or a quality run in full
    /// when the others have only a light one. Today's limits are the note, and never take one away. Only an
    /// emergency sign with the easy day after it, a sore spot in `stop` and one that isn't described yet do, and
    /// for the quality run what holds for every run that the app writes. `nil` if there is none.
    public var yourOwn: [Option]?
    /// What is in none of the lists today, with why. A race that is still to come is in it once the runs before it have
    /// ruled it out. `nil` if nothing is missing.
    public var leftOut: [LeftOut]?
    /// What to watch for in the body today, such as when to stop: up to 2 lines, the most serious first. `nil` if
    /// there is nothing.
    public var safety: [String]?

    public var facts: Facts
    /// The race the user trains for, until its day is over.
    public var goal: GoalFacts?
    /// Without the ones that are only about running when nothing in the week is a run.
    public var rulesFired: [FiredRule]
    /// The strictest of every rule. The pick is inside them.
    public var limits: Limits
    public var pain: [PainStatus]
    public var confidence: Confidence
    /// Ask for these.
    public var missing: [MissingInput]

    public var week: WeekPlan
    /// Also when tomorrow is in the next week.
    public var tomorrow: WeekDay

    public enum Confidence: String, Hashable, Codable, Sendable { case high, medium, low }
}

public struct SecondWorkout: Hashable, Codable, Sendable {
    public var workout: Workout
    /// Leave this long after the first one ends. `nil` when right after it is fine.
    public var hoursAfter: Int?

    /// Easy running and rides can follow a lift right away. Lifting after a hard run waits.
    public init(_ workout: Workout, after first: Workout) {
        (self.workout, hoursAfter) = (workout, first.kind.isHardRun ? 6 : nil)
    }
}

/// Why, in one sentence.
public struct Reason: Hashable, Codable, Sendable {
    public var text: String
    /// What decided the pick.
    public var rule: ReasonRule
    /// The kinds of data behind the sentence, so that a sore spot never shows on a watch face.
    public var uses: [DataKind]
}

/// A daily rule, or what stood behind the pick when none of them changed it.
public enum ReasonRule: Hashable, Codable, Sendable {
    /// The week as laid out.
    case plan
    /// Something new starts small.
    case start
    case daily(RuleID)

    /// "plan", "start" or the rule's number, such as "R8".
    public var name: String {
        switch self {
        case .plan: "plan"
        case .start: "start"
        case .daily(let rule): rule.rawValue
        }
    }
}

public enum DataKind: String, Hashable, Codable, Sendable, CaseIterable {
    /// The mix, free days and what is done of the week.
    case week
    /// What was done on the days before.
    case training
    /// Distances run.
    case running
    case recovery, sleep, feel
    /// Being ill, or an emergency sign.
    case illness
    case pain
    case time
    case race
}

/// What became of a workout that the plan had for today.
public struct WorkoutChange: Hashable, Codable, Sendable {
    public var kind: WorkoutKind
    public var from: LocalDate
    /// `nil` when it is dropped.
    public var to: LocalDate?
}

/// One line of Change today. Pass `choice` back to `decide` to see what it does to the week.
public struct Option: Hashable, Codable, Sendable {
    public var choice: Choice
    public var workout: Workout
    /// What the rules have against it. Say it once.
    public var note: Reason?
}

/// "No long or quality runs today. Your shin is still settling."
public struct LeftOut: Hashable, Codable, Sendable {
    public var kinds: [WorkoutKind]
    public var reason: Reason
}

/// The numbers behind the pick, for "What went into this".
public struct Facts: Hashable, Codable, Sendable {
    /// `nil` while the app doesn't read sleep.
    public var recovery: RecoveryReport?
    /// This week, by kind.
    public var done: [WorkoutKind: Int]
    /// The mix as it holds this week: a kind that is still too new counts as the easier one.
    public var mix: Mix
    /// `nil` for someone with no run in 28 days and none in the week.
    public var running: Running?

    public struct Running: Hashable, Codable, Sendable {
        /// The last 7 days. `nil` if one of them isn't known.
        public var weekKm: Double?
        public var usualWeekKm: Double?
        public var longestKm: Double?
        /// The furthest a run may go today, before any other limit.
        public var capKm: Double
        public var ratio: Double?
    }
}

/// "On track. 9 weeks to your 10K."
public struct GoalFacts: Hashable, Codable, Sendable {
    public var km: Double
    /// "10K", "half marathon"
    public var name: String
    public var day: LocalDate
    public var verdict: RaceVerdict
    /// Show "best effort" in place of the verdict.
    public var isBestEffort: Bool
    public var daysLeft: Int
    /// What this week is for. `nil` while the plan is on hold.
    public var phase: RaceWeek.Phase?

    /// "9 weeks to your 10K", to the nearest week, and days in the last two.
    public var countdown: String {
        if daysLeft <= 0 { return "Your \(name) is today" }
        return daysLeft < 14
            ? "\(Words.days(daysLeft)) to your \(name)" : "\((daysLeft + 3) / 7) weeks to your \(name)"
    }
}

/// Monday to Sunday, for every mix.
public struct WeekPlan: Hashable, Codable, Sendable {
    public var start: LocalDate
    /// All seven days, in order. One without a workout is a day of rest. Nothing is missing then.
    public var days: [WeekDay]

    public subscript(day: LocalDate) -> WeekDay? { days.first { $0.day == day } }
}

/// One day of the week, and one cell of its picture.
public struct WeekDay: Hashable, Codable, Sendable {
    public var day: LocalDate
    /// What was done, the main one first. Also for a day that wasn't planned that way.
    public var done: [WorkoutKind]
    /// The day's main workout, done first. Rest on a day that is over or done: see `done`.
    public var main: Workout
    /// A second one on the same day. The cell stays one cell, with `main` as its icon.
    public var second: SecondWorkout?
    /// On a day of rest: the walk or easy ride that the user likes on days off. Never owed.
    public var optional: Workout?

    /// The main one first. Empty for rest.
    public var workouts: [Workout] { [main, second?.workout].compactMap(\.self).filter { $0.kind != .rest } }
}
