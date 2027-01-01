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
    public var pace: Double { minutes * 60_000 / meters }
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
    /// `nil` if the last weeks are known only in part.
    public let recent: Double?
    /// `nil` if the history doesn't go back far enough, or if nothing should be compared today.
    public let earlier: Double?
}

extension RecordConfig {
    /// "Easy runs are 4% faster at the same heart rate." `nil` if there are too few, or the
    /// heart rates aren't the same.
    public func easyPace(_ efforts: [EasyEffort], today: LocalDate, state: CardState = CardState())
        -> Change?
    {
        guard
            let (recent, earlier) = periods(
                efforts.filter(isComparable), day: \.day, today: today, state: state, recent: recentDays,
                earlier: earlierDays,
                atLeast: paceMinRuns),
            abs(middle(recent.compactMap(\.heartRate)) - middle(earlier.compactMap(\.heartRate)))
                <= paceHeartRateMatch
        else { return nil }
        return Change(
            recent: middle(recent.map(\.pace)), earlier: middle(earlier.map(\.pace)),
            earlierDay: earlier[earlier.count / 2].day, lessIsBetter: true, same: samePace)
    }

    /// Long enough, and with everything known that a comparison needs.
    public func isComparable(_ effort: EasyEffort) -> Bool {
        effort.minutes >= paceMinMinutes && effort.meters > 0 && effort.heartRate ?? 0 > 0
    }

    /// The middle pace of the last weeks, in seconds a kilometer. `nil` if there are too few. After a break, only what
    /// came after it counts.
    public func easyPaceNow(_ efforts: [EasyEffort], today: LocalDate, state: CardState = CardState())
        -> Double?
    {
        var first = today.adding(days: 1 - recentDays)
        switch state.timeOff {
        case .still: return nil
        case .backSince(let back): first = max(first, back)
        case nil: break
        }
        let recent = efforts.filter { isComparable($0) && (first...today).contains($0.day) }
        return recent.count >= paceMinRuns ? middle(recent.map(\.pace)) : nil
    }

    /// Walks and rides together. `historyStart` is the first day the app knows about.
    public func weeklyMinutes(
        _ sessions: [ActiveSession], historyStart: LocalDate, today: LocalDate, state: CardState = CardState()
    ) -> WeeklyMinutes {
        func perWeek(_ ages: Range<Int>) -> Double {
            sessions.filter { ages.contains(today.days(since: $0.day)) }.reduce(0) { $0 + $1.minutes } * 7
                / Double(ages.count)
        }
        func isKnown(_ days: Int, from start: LocalDate) -> Bool { today.days(since: start) >= days - 1 }
        // The weeks before a break are no measure for the ones after it.
        let comparesFrom: LocalDate? =
            switch state.timeOff {
            case nil: historyStart
            case .still: nil
            case .backSince(let back): max(historyStart, back)
            }
        let compares = comparesFrom.map { isKnown(earlierDays.upperBound, from: $0) } ?? false
        return WeeklyMinutes(
            recent: isKnown(recentDays, from: historyStart) ? perWeek(0..<recentDays) : nil,
            earlier: compares && !state.isSore ? perWeek(earlierDays) : nil)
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
