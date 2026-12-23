/// An easy run or a walk, for the pace at the same heart rate. Compare like with like:
/// runs and walks apart, road and treadmill apart.
public struct EasyEffort: Hashable, Sendable {
    public var day: LocalDate
    /// Without pauses.
    public var minutes: Double
    public var meters: Double
    /// Average beats a minute. Without it, the effort can't be compared.
    public var heartRate: Double?

    public init(day: LocalDate, minutes: Double, meters: Double, heartRate: Double?) {
        self.day = day
        self.minutes = minutes
        self.meters = meters
        self.heartRate = heartRate
    }

    /// Seconds a kilometer.
    var pace: Double { minutes * 60_000 / meters }
}

/// A walk or a ride.
public struct ActiveSession: Hashable, Sendable {
    public var day: LocalDate
    /// Without pauses.
    public var minutes: Double
    public var isOverLimit: Bool

    public init(day: LocalDate, minutes: Double, isOverLimit: Bool = false) {
        self.day = day
        self.minutes = minutes
        self.isOverLimit = isOverLimit
    }
}

/// Two amounts, no verdict.
public struct WeeklyMinutes: Hashable, Sendable {
    public let recent: Double
    /// `nil` if the history doesn't go back far enough.
    public let earlier: Double?
}

extension RecordConfig {
    /// "Easy runs are 4% faster at the same heart rate." `nil` if there are too few, or the
    /// heart rates aren't the same.
    public func easyPace(_ efforts: [EasyEffort], today: LocalDate, state: CardState = CardState())
        -> Change?
    {
        let usable = efforts.filter {
            $0.minutes >= paceMinMinutes && $0.meters > 0 && $0.heartRate ?? 0 > 0
        }
        guard
            let (recent, earlier) = periods(
                usable, day: \.day, today: today, state: state, recent: recentDays, earlier: earlierDays,
                atLeast: paceMinRuns),
            abs(middle(recent.compactMap(\.heartRate)) - middle(earlier.compactMap(\.heartRate)))
                <= paceHeartRateMatch
        else { return nil }
        return Change(
            recent: middle(recent.map(\.pace)), earlier: middle(earlier.map(\.pace)),
            earlierDay: earlier[earlier.count / 2].day, lessIsBetter: true, same: samePace)
    }

    /// Walks and rides together. `historyStart` is the first day the app knows about.
    public func weeklyMinutes(_ sessions: [ActiveSession], historyStart: LocalDate, today: LocalDate)
        -> WeeklyMinutes
    {
        func perWeek(_ ages: Range<Int>) -> Double {
            sessions.filter { ages.contains(today.days(since: $0.day)) }.reduce(0) { $0 + $1.minutes } * 7
                / Double(ages.count)
        }
        let isKnown = today.days(since: historyStart) >= earlierDays.upperBound - 1
        return WeeklyMinutes(recent: perWeek(0..<recentDays), earlier: isKnown ? perWeek(earlierDays) : nil)
    }

    /// The next mark in minutes. Pass only walks, or only rides.
    public func nextMinutes(_ sessions: [ActiveSession], today: LocalDate, state: CardState = CardState())
        -> Int?
    {
        let recent = sessions.filter {
            !$0.isOverLimit && (0..<recentDays).contains(today.days(since: $0.day))
        }
        guard let longest = recent.map(\.minutes).max(), longest > 0,
            state.showsNextMark(today: today, config: self)
        else { return nil }
        return (Int(longest) / nextWalkRideMinutes + 1) * nextWalkRideMinutes
    }

    private func middle(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }
}
