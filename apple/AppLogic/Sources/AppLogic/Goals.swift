import Core
import Foundation
import Store

// The race the user trains for, and moving a workout in the week.

extension Goal {
    fileprivate init(_ race: RaceGoal, risk: AcceptedRisk?) {
        self.init(
            setOn: Day(race.setOn), raceDay: Day(race.day), km: race.km, targetSeconds: race.targetSeconds,
            mix: race.mix.map {
                .init(
                    long: $0.long, quality: $0.quality, easy: $0.easy, ride: $0.ride, lift: $0.lift,
                    walk: $0.walk)
            }, risk: risk)
    }
}

extension RaceGoal {
    init(_ goal: Goal) {
        self.init(
            km: goal.km, day: goal.raceDay.date, targetSeconds: goal.targetSeconds, setOn: goal.setOn.date)
        riskAccepted = goal.risk != nil
        mix = goal.mix.map {
            Mix(
                long: $0.long, quality: $0.quality, easy: $0.easy, ride: $0.ride, lift: $0.lift,
                walk: $0.walk)
        }
    }

    /// The same race, day and aim, so an accepted risk still holds.
    fileprivate func isSame(as other: RaceGoal) -> Bool {
        (km, day, targetSeconds) == (other.km, other.day, other.targetSeconds)
    }
}

extension Reader {
    /// Every race that was still set on its day, also when another one has taken its place since.
    ///
    /// Nobody knows where the user was then, so it is enough if the day had begun somewhere.
    func races() throws -> [RaceGoal] {
        let earliest = TimeZone(secondsFromGMT: 14 * 3_600)!
        return try all(Goal.self).filter { goal in
            goal.body.state == .active
                || LocalMoment(goal.editedAt.date, in: earliest)!.day >= goal.body.raceDay.date
        }.map { RaceGoal($0.body) }
    }
}

extension Known {
    /// The race that is set, also in the days after it.
    public var race: RaceGoal? { history.race }

    /// What a race would come to, from what is known today.
    public func plan(for race: RaceGoal) -> RacePlan { racePlan(for: race, history, config: config) }

    /// The user's own week, without what a race adds.
    public var ownMix: Mix { config.plan.mix }

    /// The text the user accepted, to be said once more in race week.
    public var acceptedRisk: String? { goal?.body.risk?.shownText }

    /// What to say once before the race, until the user has read it: the risk they accepted, and why the
    /// app advises not to start. A new reason is said again.
    public var beforeRace: (risk: String?, advice: [RaceAdvice], key: String)? {
        guard sent == nil, let goal, let race, (0...7).contains(race.day.days(since: today)) else {
            return nil
        }
        let plan = plan(for: race)
        let risk = plan.isBestEffort ? acceptedRisk : nil
        guard risk != nil || !plan.advice.isEmpty else { return nil }
        let names = Set(plan.advice.map(\.name)).sorted()
        let key = (["race_week"] + names).joined(separator: "_")
        return toldBeforeRace.contains(Notice(key: key, subjectID: goal.id, day: Day(today)).fixedID!)
            ? nil : (risk, plan.advice, key)
    }
}

extension RaceAdvice {
    /// For the key of the notice.
    fileprivate var name: String {
        switch self {
        case .stop: "stop"
        case .boneInjury: "bone"
        case .worse: "worse"
        case .ill: "ill"
        case .easyOnly: "easy"
        case .tooFar: "far"
        }
    }
}

extension Writer {
    /// Saves the race the user trains for, in place of the one before.
    ///
    /// - Parameter shownRisk: For a best-effort plan, the text that was on screen when the user chose to go
    ///   ahead. An accepted risk holds only for the race, day and aim it was shown for.
    public func setRace(_ race: RaceGoal, shownRisk: String? = nil) throws {
        var risk: Goal.AcceptedRisk?
        if race.riskAccepted {
            let current = try reader.goal()?.body
            if let shownRisk {
                risk = .init(shownText: shownRisk, at: now)
            } else if let current, RaceGoal(current).isSame(as: race), let accepted = current.risk {
                risk = accepted
            } else {
                throw StoreError.refused("the risk wasn't shown")
            }
        }
        try setGoal(Goal(race, risk: risk))
    }

    /// The user has read what there is to say before the race.
    public func readBeforeRace(_ key: String, _ known: Known) throws {
        guard let goal = known.goal else { return }
        try save(Notice(key: key, subjectID: goal.id, day: Day(known.today)))
    }
}

// MARK: Moving a workout

extension Known {
    /// Whether the workout of `move.from` may trade places with what is on `move.to`. Changes nothing.
    public func check(_ move: WeekMove) -> MoveResult {
        let inputs = inputs(choosing: choice)
        return Core.check(move, inputs.snapshot.derived, inputs.today, config: inputs.snapshot.config)
    }

    /// The user moved something this week.
    public var hasMoves: Bool { history.week?.moves.isEmpty == false }
}

extension Writer {
    /// Keeps a move that fits, with the week as it is now.
    ///
    /// - Parameter week: From `Known.check`.
    public func move(_ move: WeekMove, to week: WeekPlan, _ known: Known) throws {
        let start = known.today.weekStart
        guard let kind = SessionKind(rawValue: move.kind.rawValue) else { return }
        try keepHandMove(kind, from: Day(move.from), to: Day(move.to), weekStart: Day(start))
        // The week with the move is read back from the first pick after it.
        var known = known
        let before = known.history.week
        known.history.week = SavedWeek(
            start: start, first: before?.first ?? [],
            latest: (before?.latest ?? []).filter { $0.day < known.today }
                + week.days.filter { $0.day >= known.today }.flatMap { day in
                    [day.main, day.second?.workout].compactMap(\.self).filter { $0.kind != .rest }
                        .map { PlannedWorkout(day.day, $0.kind) }
                },
            moves: (before?.moves ?? []) + [move])
        known.inputCounter = try reader.inputCounter()
        try keep(known.decide(), known)
    }

    /// Back to the week as the app lays it out.
    public func putBackMoves(_ known: Known) throws { try putBackAll(weekStart: Day(known.today.weekStart)) }
}
