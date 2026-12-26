/// What holds for a run without a plan and for one of the user's own lifts, when there is no pick to start.
///
/// It is what holds for the same workout chosen under Change today, with one more: being ill rules out both.
/// There the user goes past advice that they have read. Here there is none to read. And as there, a day has
/// one run and one lift.
public struct OwnWorkouts: Hashable, Codable, Sendable {
    public struct Run: Hashable, Codable, Sendable {
        /// The furthest it may go. With nothing known it is the shortest limit there is.
        public var mostKm: Double
        /// With walking breaks.
        public var isRunWalk: Bool
        public var noHills: Bool
    }

    /// `nil` when no run may start today.
    public var run: Run?
    /// `nil` when no lift may start today. It has what sore spots rule out in one.
    public var lift: LiftNeeds?
    /// Why there is no run, or which sore spot to mind on one.
    public var runNote: Reason?
    /// Why there is no lift.
    public var liftNote: Reason?
}

extension Decision {
    func ownWorkouts() -> OwnWorkouts {
        let isIll = normalRules.fired.contains { $0.reasons.contains(.ill) }
        var own = OwnWorkouts()

        // The minutes of the day are for a plan. They say nothing about someone who is going out anyway.
        var limits = byHand(.easy)
        limits.maxMinutes = nil
        let run = planner.workout(.easy, on: day, limits, minutes: nil, log)
        // One of a kind a day, as with a pick.
        let hasRun = log[day]?.runs ?? 0 > 0
        if isIll || hasRun || !limits.allows(run ?? Workout(.easy, title: ""), isOptional: true) {
            own.runNote = reasonAgainst(run ?? Workout(.easy, title: ""), isDone: hasRun)
        } else if let run {
            own.run = OwnWorkouts.Run(
                mostKm: run.run?.mostKm ?? normalRules.runCapKm, isRunWalk: limits.isRunWalk,
                noHills: limits.noHills)
            own.runNote = soreSpotToMind
        }

        limits = byHand(.lift)
        limits.maxMinutes = nil
        let lift = planner.workout(.lift, on: day, limits, minutes: nil, log)
        let hasLifted = log[day]?.lifts ?? 0 > 0
        if isIll || hasLifted || !limits.allows(lift ?? Workout(.lift, title: ""), isOptional: true) {
            own.liftNote = reasonAgainst(lift ?? Workout(.lift, title: ""), isDone: hasLifted)
        } else if var needs = limits.liftNeeds {
            if lift?.isLight == true { needs.mode = .light }
            own.lift = needs
        }
        return own
    }

    /// The first rule that rules a workout out for good today. What is only advice isn't one.
    ///
    /// - Parameter isDone: There was one today. Only what the body says comes before that.
    private func reasonAgainst(_ workout: Workout, isDone: Bool) -> Reason? {
        let blocker = normalRules.fired.first { fired in
            switch fired.rule {
            case .emergency, .stop, .gettingWorse, .painLimits: break
            case .distanceCap, .backFromBreak: if isDone { return false }
            case .ill where fired.reasons.contains(.ill): return true
            default: return false
            }
            return fired.limits.rulesOut(workout)
        }
        let word = workout.kind == .lift ? "lift" : "run"
        guard let blocker else {
            guard isDone else { return nil }
            return Reason(
                text: "You've already \(workout.kind == .lift ? "lifted" : "run") today.",
                rule: .daily(.alreadyTrained), uses: [.week])
        }
        let isPain = [.stop, .gettingWorse, .painLimits].contains(blocker.rule)
        // With two sore spots, the one that rules it out.
        let spot = normalRules.pain.first { isPain && $0.limits.rulesOut(workout) }
        let (cause, uses) = spot.map { (soreSpot($0), [DataKind.pain]) } ?? cause(blocker)
        return Reason(
            text: cause.hasSuffix(".") ? cause : "\(cause), so no \(word) today.", rule: .daily(blocker.rule),
            uses: uses)
    }

    /// What the user should know before a run that they may still do.
    private var soreSpotToMind: Reason? {
        let spots = normalRules.pain.filter {
            $0.area.affectsRunning && ($0.state == .worse || $0.state == .watch)
        }
        return spots.max { $0.state < $1.state }.map { spot in
            Reason(
                text: spot.state == .worse
                    ? "\(soreSpot(spot)). Keep it short, and stop if it hurts."
                    : "\(soreSpot(spot)). Stop if it goes over \(spot.maxPain) out of 10.",
                rule: .daily(spot.state == .worse ? .gettingWorse : .painLimits), uses: [.pain])
        }
    }
}

extension DaySnapshot {
    /// What the user may record today without a pick, and how far.
    public func ownWorkouts(_ today: Today) -> OwnWorkouts {
        Decision(derived, today, config).ownWorkouts()
    }
}
