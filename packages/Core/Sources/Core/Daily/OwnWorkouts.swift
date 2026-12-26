/// What may be recorded when there is no pick to start: a run without a plan and one of the user's own lifts.
///
/// It is never more than today's rules would let a pick have. With a pick the user can go past advice that
/// they have read. Here there is none to read, so advice holds too. What is left out is what compares the
/// day with a plan: that it is done, and the minutes of the day. Instead, a day has one run and one lift.
public struct OwnWorkouts: Hashable, Codable, Sendable {
    public struct Run: Hashable, Codable, Sendable {
        /// The furthest it may go. With nothing known it is the shortest limit there is.
        public var mostKm: Double
        /// Nothing hard, because the rules would let no quality run be today's.
        public var isEasyOnly: Bool
        /// With walking breaks.
        public var isRunWalk: Bool
        public var noHills: Bool
        /// To stay under on an easy one. `nil` until the app knows it.
        public var maxHeartRate: Int?
    }

    /// The race that the user trains for, on its day. Then `run` and `lift` are `nil`.
    public var race: Workout?
    /// `nil` when no run may start today.
    public var run: Run?
    /// `nil` when no lift may start today. It has what sore spots rule out in one.
    public var lift: LiftNeeds?
    /// Why there is no run, or what to mind on one.
    public var runNote: Reason?
    /// Why there is no lift.
    public var liftNote: Reason?
}

extension Decision {
    /// Not for a day with a `choice`: nobody can choose without a pick.
    func ownWorkouts() -> OwnWorkouts {
        let limits = Limits.strictest(ownRules.map(\.limits))
        var own = OwnWorkouts()

        // One of a kind a day, as with a pick.
        let (hasRun, hasLifted) = (log[day]?.runs ?? 0 > 0, log[day]?.lifts ?? 0 > 0)
        let run = planner.workout(.easy, on: day, limits, minutes: nil, log)
        if !hasRun, isRacing, let race = planner.workout(.race, on: day, rules.limits, minutes: nil, log),
            race.run != nil
        {
            own.race = race
            own.runNote = toMind
        } else if !hasRun, let run, limits.allows(run), let km = run.run?.km {
            let most = run.run?.mostKm ?? normalRules.runCapKm
            own.run = OwnWorkouts.Run(
                // After an emergency sign the first run is a short one, not only an easy one.
                mostKm: normalRules.isBackFromEmergency ? min(most, km) : most,
                isEasyOnly: !limits.allows(.quality), isRunWalk: limits.isRunWalk, noHills: limits.noHills)
            if own.run?.isEasyOnly == true { own.run?.maxHeartRate = run.maxHeartRate }
            own.runNote = toMind
        } else {
            own.runNote = reasonAgainst(run ?? Workout(.easy, title: ""), isDone: hasRun)
        }

        let lift = planner.workout(.lift, on: day, limits, minutes: nil, log) ?? Workout(.lift, title: "")
        if !hasLifted, !isRaceDay, limits.allows(lift), var needs = limits.liftNeeds {
            if lift.isLight { needs.mode = .light }
            own.lift = needs
        } else {
            own.liftNote = reasonAgainst(lift, isDone: hasLifted)
        }
        return own
    }

    /// Without the two that compare the day with a plan.
    private var ownRules: [FiredRule] {
        normalRules.fired.filter { $0.rule != .alreadyTrained && $0.rule != .time }
    }

    /// The first rule that rules a workout out today.
    ///
    /// - Parameter isDone: There was one today. Only what the body says comes before that.
    private func reasonAgainst(_ workout: Workout, isDone: Bool) -> Reason? {
        let ofTheBody: Set<RuleID> = [.emergency, .stop, .gettingWorse, .painLimits]
        let blocker = ownRules.first { fired in
            (!isDone || ofTheBody.contains(fired.rule) || fired.reasons.contains(.ill))
                && fired.limits.rulesOut(workout)
        }
        let isLift = workout.kind == .lift
        guard let blocker else {
            if isDone {
                return Reason(
                    text: "You've already \(isLift ? "lifted" : "run") today.", rule: .daily(.alreadyTrained),
                    uses: [.week])
            }
            return isLift && isRaceDay
                ? Reason(text: "Your race is today, so no lift.", rule: .daily(.raceWeek), uses: [.race])
                : nil
        }
        // With two sore spots, the one that rules it out.
        let isPain = [.stop, .gettingWorse, .painLimits].contains(blocker.rule)
        let spot = normalRules.pain.first { isPain && $0.limits.rulesOut(workout) }
        let (cause, uses) = spot.map { (soreSpot($0), [DataKind.pain]) } ?? cause(blocker)
        var text = cause.hasSuffix(".") ? cause : "\(cause), so no \(isLift ? "lift" : "run") today."
        if spot?.state == .worse, !isLift { text += " \(PainStatus.wayBackFromWorse)" }
        return Reason(text: text, rule: .daily(blocker.rule), uses: uses)
    }

    /// What the user should know before a run that they may do: that it is the first day back, and the sore
    /// spot to mind.
    private var toMind: Reason? {
        var reasons: [Reason] = []
        if let back = normalRules.fired.first(where: { $0.rule == .ill }) {
            let cause = cause(back)
            reasons.append(Reason(text: "\(cause.text).", rule: .daily(.ill), uses: cause.uses))
        }
        // Of two in the same state, the one that allows less.
        let spot = normalRules.pain.filter { $0.area.affectsRunning && $0.state != .resolved }
            .max { ($0.state, $1.maxPain) < ($1.state, $0.maxPain) }
        if let spot {
            let name = spot.area.yours
            let isQuiet = spot.state == .managed && !spot.limits.blockedRuns.contains(.quality)
            let most =
                spot.maxPain == 0
                ? "Stop if \(isQuiet ? name : "it") hurts at all."
                : "Stop if \(isQuiet ? name : "it") goes over \(spot.maxPain) out of 10."
            reasons.append(
                Reason(
                    text: isQuiet ? most : "\(soreSpot(spot)). \(most)", rule: .daily(.painLimits),
                    uses: [.pain]))
        }
        guard let first = reasons.first else { return nil }
        return Reason(
            text: reasons.map(\.text).joined(separator: " "), rule: first.rule, uses: reasons.flatMap(\.uses))
    }
}

extension PainStatus {
    /// For a running area in `worse`, wherever it says that there is no run.
    public static let wayBackFromWorse =
        "Two settled mornings in a row bring back one short, easy run."
}

extension DaySnapshot {
    /// What the user may record today without a pick, and how far.
    public func ownWorkouts(_ today: Today) -> OwnWorkouts {
        Decision(derived, today, config).ownWorkouts()
    }
}
