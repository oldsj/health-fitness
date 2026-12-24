/// The hard runs on the way to a race: "Building up" in `docs/recommendation.md`.
extension RacePlanner {
    /// What a quality run of the week is.
    ///
    /// - Parameter left: Weeks before the taper, this one included.
    func quality(_ phase: RaceWeek.Phase, left: Int) -> QualitySession {
        // A 5% longer one still counts as the distance, as for the taper.
        func isUpTo(_ km: Double) -> Bool { goal.km <= km * 1.05 }
        guard phase != .race else { return .light }
        guard isLate(phase, left) else {
            return !goal.isTarget ? .light : isUpTo(10) ? .short : .threshold(minutes: 8)
        }
        if !goal.isTarget { return .steady(minutes: left > 2 ? 15 : 20) }
        if isUpTo(5) { return .long }
        if isUpTo(10) { return endsAtRacePace(phase, left: left) ? .long : .racePace2K(config.plan.unit) }
        return isUpTo(21.0975) ? .threshold(minutes: 12) : .racePace20Minutes
    }

    /// Whether the last quarter of the long run is at race pace: every other one of the last weeks before
    /// the taper.
    func endsAtRacePace(_ phase: RaceWeek.Phase, left: Int) -> Bool {
        goal.isTarget && !goal.riskAccepted && isLate(phase, left) && left % 2 == 1
    }

    /// The last weeks have the longer sessions. After one that was too hard the next is an early one,
    /// whatever week it is.
    private func isLate(_ phase: RaceWeek.Phase, _ left: Int) -> Bool {
        phase == .build && (1...config.race.lateWeeks).contains(left)
            && log.hardRuns?.last?.result != .tooHard
    }

    /// Seconds a km: the goal's, or what the best result says the user can do today if that is slower.
    /// `nil` without a result, because then nobody knows whether they can hold the goal's yet.
    func racePace(from results: [BestResult]) -> Double? {
        guard let target = goal.targetSeconds, let best = best(of: results) else { return nil }
        // Slower after a session that was too hard, also when the goal is the slower one. Never faster
        // than the goal.
        let correction = log.correction(since: best.day, before: day.adding(days: 1))
        return max(Double(target) * max(1, correction), best.seconds(over: goal.km) * correction) / goal.km
    }
}

extension QualitySession {
    /// 3 × 2 km, or 1.25 miles.
    static func racePace2K(_ unit: DistanceUnit) -> QualitySession {
        QualitySession(
            [Repeats(3, .km(unit == .km ? 2 : 1.25 * 1.609344), easySeconds: 120)], effort: 7,
            kind: .racePace)
    }
    static let racePace20Minutes = QualitySession(
        [Repeats(2, .seconds(1200), easySeconds: 120)], effort: 7, kind: .racePace)
}
