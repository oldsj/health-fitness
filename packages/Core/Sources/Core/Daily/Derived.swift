import Foundation

/// The version of the rules. Goes up when the same input can give another answer.
public let engineVersion = 14

/// What `derive` hands on. Together with what is new today it is all that `decide` needs, so a
/// watch can pick without the phone.
public struct Derived: Hashable, Codable, Sendable {
    /// `as_of`: the last day covered.
    public let asOf: LocalDate
    public let timeZone: String
    public let engineVersion: Int
    public let configVersion: Int
    /// The training of the last 90 days, one row for each day that had any.
    public internal(set) var log: DayLog
    /// Baselines for the nights to come. `nil` while the app doesn't read sleep.
    public var recovery: RecoveryHistory?
    /// Whole, with every check-in: a shortened copy could lose a `stop`.
    public let pain: [PainRecord]
    public let wellbeing: WellbeingLog
    public let week: SavedWeek?
    public let past: PastPlan?
    public let targets: WeekTargets?
    /// The race, with its verdict and what it asks of the next weeks.
    public let race: RaceOutlook?
}

/// Turns the history into what the pick needs. Run it on the phone after new data or an edit, and
/// every evening.
///
/// - Parameter history: Everything through `history.through`. What is dated later is left out.
public func derive(_ history: History, config: Config) -> Derived {
    let last = history.through
    let log = DayLog(history, config.training)
    return Derived(
        asOf: last, timeZone: history.timeZone, engineVersion: engineVersion, configVersion: config.version,
        log: log,
        recovery: history.nights.map { nights in
            // The last night counts for the trend and as yesterday's score. It stays out of the
            // baseline, because on the phone it can be the very night that is being judged.
            let recent = RecoveryHistory(for: last.adding(days: 1), nights: nights, config: config.recovery)
            return RecoveryHistory(
                baselines: RecoveryBaselines(for: last, nights: nights, config: config.recovery),
                recentNights: recent.recentNights, recentScores: recent.recentScores)
        },
        pain: history.pain, wellbeing: history.wellbeing, week: history.week, past: history.past,
        targets: history.targets,
        // Nobody can ask for a race that has no plan.
        race: history.race.flatMap { goal in
            guard goal.refusal == nil else { return nil }
            let planner = RacePlanner(goal, on: last, log: log, pain: history.pain, config: config)
            return RaceOutlook(planner.plan(), racePace: planner.racePace(from: history.results))
        })
}

extension DayLog {
    /// The last 90 days.
    init(_ history: History, _ config: TrainingConfig) {
        let last = history.through
        let first = last.adding(days: 1 - Self.daysKept)
        func isRecent(_ day: LocalDate) -> Bool { first <= day && day <= last }
        // Someone who did run in the last month has runs that nobody recorded, so the days without one aren't
        // empty.
        let ranUnseen = history.statedLongestKm ?? 0 > 0
        let from = ranUnseen ? history.from : history.emptyFrom ?? history.from
        self.init(
            runs: history.markedRuns.filter { isRecent($0.day) },
            lifts: history.lifts.filter { isRecent($0.day) },
            rides: history.rides.filter { isRecent($0.day) },
            walks: history.walks.filter { isRecent($0.day) },
            others: history.others?.filter { isRecent($0.day) } ?? [],
            from: from.map { max($0, first) }, through: last,
            statedLongestKm: history.statedLongestKm, config: config)
        if history.emptyFrom != nil,
            history.from.map({ last.days(since: $0) < Self.statedCountsUntil }) ?? true
        {
            hasEmptyStart = true
        }
        add(hardRuns: history.hardRuns.filter { isRecent($0.day) })
        best = BestResult.best(of: history.results, on: last)
    }
}

/// The day snapshot: what the phone sends to the watch.
public struct DaySnapshot: Hashable, Codable, Sendable {
    public var derived: Derived
    public var config: Config

    public init(_ derived: Derived, config: Config) {
        self.derived = derived
        self.config = config
    }

    public func decide(_ today: Today) -> Recommendation { Core.decide(derived, today, config: config) }
}

/// Everything one pick was given. Kept for 30 days on the device that made it (`pick_inputs`).
public struct PickInputs: Hashable, Codable, Sendable {
    public var snapshot: DaySnapshot
    public var today: Today

    public init(_ snapshot: DaySnapshot, _ today: Today) {
        self.snapshot = snapshot
        self.today = today
    }

    public func decide() -> Recommendation { snapshot.decide(today) }

    /// The same inputs always give the same bytes.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// `inputs_hash`, from `encoded()`. It finds a pick again. It is no protection of anything.
    public static func hash(_ encoded: Data) -> String {
        let hash = encoded.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let digits = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }
}
