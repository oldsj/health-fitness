/// How much to train in all: runs, rides, walks and lifts together. A level alone never changes how many lifts a week
/// has, how long they are or how heavy.
///
/// It can add a rule to `DailyRules` and never takes one away, so every limit of a day holds at each of them.
public enum TrainingLevel: String, Hashable, Codable, Sendable, CaseIterable {
    /// Fewer days, and an easy day when recovery is low.
    case relaxed
    case normal
    /// Fewer fixed days off. The recovery score picks them, and easy extras are offered.
    case aggressive

    /// As the settings call it.
    public var name: String { rawValue.sentence }

    /// `level_train_days`: at most so many training days a week. Who set fewer than usual keeps that on Aggressive.
    public func trainDays(_ own: Int) -> Int {
        switch self {
        case .relaxed: min(own, 4)
        case .normal: own
        case .aggressive: own < PlanConfig().maxTrainDays ? own : 6
        }
    }

    /// `level_days_in_row`, on top of `max_days_in_row`.
    var daysInRow: Int? { self == .relaxed ? 3 : nil }

    /// `level_load`: how much the week may come to, against the usual one. On Aggressive it bounds only what is
    /// offered on top.
    var loadOfUsual: Double? {
        switch self {
        case .relaxed: 1
        case .normal: nil
        case .aggressive: 1.2
        }
    }

    /// `offer_max_min`: the longest that Aggressive offers.
    static let offerMinutes = 45
}

extension TrainingLevel {
    /// A score under 35 is a day of rest. On Aggressive that takes a full one, because without it the day is as on
    /// Normal.
    func isRest(after recovery: RecoveryReport?) -> Bool {
        guard let score = recovery?.score, score.band == .veryLow else { return false }
        return self == .relaxed || self == .aggressive && score.isFull
    }

    /// A score from 35 to 54 is an easy day.
    func isEasy(after recovery: RecoveryReport?) -> Bool {
        self == .relaxed && recovery?.score?.band == .low
    }
}

extension PlanConfig {
    /// What the user can say of a part of the week: "I like this" or "Only what's needed".
    public enum Part: String, Hashable, Codable, Sendable, CaseIterable {
        case runs, rides, lifts, walks

        init?(_ kind: WorkoutKind) {
            switch kind {
            case .quality, .long, .easy, .race: self = .runs
            case .ride: self = .rides
            case .lift: self = .lifts
            case .walk: self = .walks
            case .rest: return nil
            }
        }
    }

    /// The least that should hold strength: 2 lifts a week, and one in a full week.
    var hasNeededLifts: Bool { onlyNeeded.contains(.lifts) }
    /// About how long one takes at a normal pace.
    public static let neededLiftMinutes = 35
}

/// What the level does today. The default is Normal.
struct LevelToday: Hashable, Sendable {
    /// What the rest of the week is laid out by. Aggressive is Normal without a full score, and while the user is ill,
    /// has a sore spot that is worse, or comes back from a break.
    var week = TrainingLevel.normal
    /// Today is a usual rest day, and the score opens it.
    var opensToday = false
    /// Something easy may be offered on top.
    var offers = false
    /// Why a usual rest day stays one on Aggressive, when it is about the score.
    var restStays: RestStays?

    enum RestStays: Hashable, Sendable { case noScore, waiting, low }

    init() {}

    /// A day that asks for care has nothing extra.
    mutating func staysClosed() { (opensToday, offers) = (false, false) }

    /// Nobody knows tomorrow's score, so no rest day is open yet.
    var tomorrow: LevelToday {
        var level = LevelToday()
        level.week = week
        return level
    }

    /// - Parameter rules: Today's, before anything is planned.
    init(
        _ plan: PlanConfig, _ training: TrainingConfig, _ rules: DailyRules, _ recovery: RecoveryReport?,
        _ log: DayLog, keptRest: Set<LocalDate>, hasRuns: Bool, isRaceWeek: Bool
    ) {
        guard plan.level == .aggressive else {
            week = plan.level
            return
        }
        let day = rules.day
        let report = recovery.flatMap { $0.day == day ? $0 : nil }
        guard let score = report?.score, score.isFull else {
            restStays = report?.status == .waiting ? .waiting : .noScore
            return
        }
        // These days are those of Normal, whatever the score.
        let careful: Set<RuleID> = [.emergency, .ill, .stop, .gettingWorse, .afterRace, .raceWeek, .oldData]
        let hasTrained = (1...7).contains { log[day.adding(days: -$0)]?.isTraining == true }
        guard hasTrained, !isRaceWeek,
            !rules.fired.contains(where: {
                careful.contains($0.rule) || hasRuns && $0.rule == .backFromBreak
            })
        else { return }
        week = .aggressive
        if score.band != .ready { restStays = .low }
        // One sign is enough: nothing extra on a day that asks for care.
        guard score.band == .ready, rules.caution.points == 0, !keptRest.contains(day),
            !rules.fired.contains(where: { $0.rule == .restDue })
        else { return }
        offers = true
        // One day of rest in seven stays, and it has to be one that is known. So does the load of all six before today,
        // and the usual load, or nobody can say that one more workout isn't too much.
        opensToday =
            plan.isRestDay(day) && plan.daysCanMove && log.usualLoad(on: day, config: training) != nil
            && log.knowsLoad(from: day.adding(days: -6), through: day.adding(days: -1))
            && (1...6).contains { log.wasRest(day.adding(days: -$0), asOf: day) }
    }
}

extension RecoveryScore {
    /// Heart rate, HRV and enough nights to compare with. Anything less never counts as good.
    var isFull: Bool { !isPartial && !isProvisional }
}

extension DayLog {
    /// The load of the days that are known, at least.
    func load(from first: LocalDate, through last: LocalDate) -> Double {
        days.reduce(0) { first <= $1.day && $1.day <= last ? $0 + $1.knownLoad : $0 }
    }

    /// What may be missing from `load` up to today: a day that isn't all known counts as an even share of the usual
    /// week at least, as in `kmLeft`. Today only with something in it, or each morning would begin with a shorter
    /// workout until Health has answered.
    func unseenLoad(from first: LocalDate, before today: LocalDate, ofWeek usual: Double) -> Double {
        (0...max(0, today.days(since: first))).reduce(0) { sum, number in
            let day = first.adding(days: number)
            let isOpen = day == today && !days.contains { $0.day == day }
            guard !isOpen, !knowsLoad(from: day, through: day) else { return sum }
            return sum + max(0, usual / 7 - load(from: day, through: day))
        }
    }

    /// What the 3 weeks before the one of `day` came to on average, Monday to Sunday. `nil` if some of it isn't known,
    /// or if it is too little to compare with.
    func usualLoad(inWeekOf day: LocalDate, config: TrainingConfig) -> Double? {
        let first = day.weekStart.adding(days: -21)
        let last = day.weekStart.adding(days: -1)
        let before = days.filter { first <= $0.day && $0.day <= last }
        guard isKnown(first), isKnown(last), !before.contains(where: { $0.load == nil }) else { return nil }
        let usual = load(from: first, through: last) / 3
        return usual >= config.loadMinUsual ? usual : nil
    }
}
