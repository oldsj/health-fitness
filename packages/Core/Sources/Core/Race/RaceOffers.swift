/// A way on when there is too little time, with the verdict it would have.
public struct RaceOffer: Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable, CaseIterable {
        /// The same race without the target time.
        case justFinish = "just_finish"
        case shorterRace = "shorter_race"
        case laterDate = "later_date"
        /// The same race on the same day, with a best-effort plan. Show the risk first (`RacePlan.risk`).
        case goAhead = "go_ahead"
    }

    public var kind: Kind
    /// What to save if the user takes it.
    public var goal: RaceGoal
    public var verdict: RaceVerdict
    /// Before the taper.
    public var longestKm: Double
}

/// Why the app advises not to start at all. Said once, and the user can still go, but not with a
/// `stop`: then there is no race plan.
public enum RaceAdvice: Hashable, Codable, Sendable {
    case stop(BodyArea)
    case boneInjury(BodyArea)
    /// Getting worse, in race week.
    case worse(BodyArea)
    /// Ill, or not back to an easy run yet, in race week.
    case ill
    /// A doctor allowed only easy training, in race week.
    case easyOnly
    /// The race against the longest run before it.
    case tooFar(ratio: Double)
}

extension RacePlanner {
    /// The best verdict first, and "go ahead" last. Empty while there is enough time.
    func offers(for plan: RacePlan) -> [RaceOffer] {
        guard plan.verdict == .tooTight else { return [] }
        func offer(_ kind: RaceOffer.Kind, _ goal: RaceGoal) -> RaceOffer {
            let other = RacePlanner(
                goal, on: day, log: log, pain: pain.map(\.record), config: own, rooms: rooms
            ).plan()
            return RaceOffer(
                kind: kind, goal: goal, verdict: other.verdict, longestKm: other.reached.longKm)
        }
        // Another goal, so nobody has accepted its risk.
        var same = goal
        same.riskAccepted = false
        var offers: [RaceOffer] = []
        if goal.isTarget {
            var finish = same
            finish.targetSeconds = nil
            offers.append(offer(.justFinish, finish))
        }
        // The longest one that is better, and the longest one with enough time.
        let shorter = [21.0975, 10, 5].filter { $0 < goal.km * 0.95 }.map { km in
            var race = same
            (race.km, race.targetSeconds) = (km, nil)
            return offer(.shorterRace, race)
        }
        offers += [shorter.first { $0.verdict > .tooTight }, shorter.first { $0.verdict == .onTrack }]
            .compactMap(\.self)
        offers += [plan.weeksForLeast, plan.weeksForGood].compactMap(\.self).map { weeks in
            var later = same
            later.day = goal.day.adding(days: 7 * (weeks - plan.weeksLeft))
            return offer(.laterDate, later)
        }
        var seen: Set<RaceGoal> = []
        offers = offers.filter { $0.verdict > .tooTight && seen.insert($0.goal).inserted }
        let order = RaceOffer.Kind.allCases
        offers = offers.enumerated().sorted { a, b in
            if a.element.verdict != b.element.verdict { return a.element.verdict > b.element.verdict }
            return (order.firstIndex(of: a.element.kind)!, a.offset)
                < (order.firstIndex(of: b.element.kind)!, b.offset)
        }.map(\.element)
        if !goal.riskAccepted, plan.healingBone == nil {
            var ahead = same
            ahead.riskAccepted = true
            offers.append(offer(.goAhead, ahead))
        }
        return offers
    }

    func advice(for plan: RacePlan, isIll: Bool, isEasyOnly: Bool) -> [RaceAdvice] {
        let isRaceWeek = (0...7).contains(goal.day.days(since: day))
        var advice: [RaceAdvice] = pain.compactMap { _, status in
            guard status.area.affectsRunning, status.state != .resolved else { return nil }
            if status.tissue == .boneStress { return .boneInjury(status.area) }
            if status.state == .stop { return .stop(status.area) }
            return status.state == .worse && isRaceWeek ? .worse(status.area) : nil
        }
        if isIll, isRaceWeek { advice.append(.ill) }
        if isEasyOnly, isRaceWeek { advice.append(.easyOnly) }
        if plan.verdict != .onHold {
            let ratio = plan.ratio ?? .infinity
            if ratio > config.race.ratioAdvise(km: goal.km) { advice.append(.tooFar(ratio: ratio)) }
        }
        return advice
    }
}

// MARK: - The words

extension RacePlan {
    /// The number behind "too tight", in one or two sentences. `nil` for any other verdict.
    public func warning(in unit: DistanceUnit) -> String? {
        guard verdict == .tooTight else { return nil }
        if let refusal = goal.refusal { return refusal }
        if healingBone != nil {
            return "A healing bone rules out a race until it has closed."
        }
        if let lateBreakDays {
            return "\(lateBreakDays) days without a run is too long a break this close to the race."
        }
        guard runsAWeek > 0 else { return "Your weeks before the race have no run in them." }
        guard let ratio else { return "There's no time left for a run before the race." }
        let runs = "\(runsAWeek) of the \(runsAWeek + runsLeftOut) runs a week"
        let room =
            switch limit {
            case nil: ""
            case .freeDays: "Your free days have room for \(runs). "
            case .lifts(let days, let free):
                "Lifts take \(days) of your \(free) free days, so there's room for \(runs). "
            case .trainingDays(let most):
                "With at most \(most) training days, there's room for \(runs). "
            }
        guard reached.longKm < least.longKm else {
            return room
                + "Your biggest week before the race would be about \(unit.short(km: reached.weekKm)). "
                + "This race asks for \(unit.short(km: least.weekKm))."
        }
        let longest =
            room + "Your longest run by race week would be about \(unit.short(km: reached.longKm)). "
        // The study has no number for a race that isn't much further than that.
        if ratio > 2 {
            return longest
                + "The race is more than twice that. Runs that far beyond your recent longest went with "
                + "about twice the injury rate in a study of 5,205 runners."
        }
        if ratio > 1.1 {
            return longest
                + "The race is about \(Words.number(ratio)) times that. Runs well beyond your recent longest "
                + "went with about 1.5 times the injury rate or more in a study of 5,205 runners."
        }
        return longest + "This race asks for \(unit.short(km: least.longKm))."
    }

    /// What the user accepts with "Go ahead anyway", and hears once more in race week. Save this
    /// very text with their answer.
    public func risk(in unit: DistanceUnit) -> String? {
        warning(in: unit).map {
            $0 + " In this plan your long runs also grow by up to 20% a week. Runs 10 to 30% past the "
                + "recent longest went with about 1.6 times the injury rate in the same study."
        }
    }
}

extension DistanceUnit {
    /// "9.4 km"
    fileprivate func short(km: Double) -> String {
        let value = self == .km ? km : km / 1.609344
        return "\(Words.number(value)) \(self == .km ? "km" : "miles")"
    }
}
