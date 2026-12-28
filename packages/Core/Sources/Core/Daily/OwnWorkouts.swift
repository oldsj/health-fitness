/// What may be recorded when there is no pick to start: a run without a plan and one of the user's own lifts.
///
/// Recording works from the first day, so advice never takes a workout away here. It comes with it, to be read
/// before the start, as with a pick that the user goes past. What protects the body is firm. What is left out
/// is what compares the day with a plan: that it is done, and the minutes of the day. Instead, a day has one
/// run and one lift, and the easy day after an emergency sign one of the two.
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

    /// The race that the user trains for, on its day. Then `run` is `nil`.
    public var race: Workout?
    /// `nil` when no run may start today.
    public var run: Run?
    /// `nil` when no lift may start today. It has what sore spots rule out in one.
    public var lift: LiftNeeds?
    /// Why there is no run, or what to mind on one.
    public var runNote: Reason?
    /// What speaks against the run or the race. Say it first, and don't make it the main thing to start.
    public var runAdvice: Reason?
    /// Why there is no lift.
    public var liftNote: Reason?
    /// What speaks against the lift, like `runAdvice`.
    public var liftAdvice: Reason?
    /// The same as in a pick.
    public var safety: [String]?
}

extension Decision {
    /// Not for a day with a `choice`: nobody can choose without a pick.
    func ownWorkouts() -> OwnWorkouts {
        let limits = ownLimits
        var own = OwnWorkouts()

        // One of a kind a day, as with a pick.
        let (hasRun, hasLifted) = (log[day]?.runs ?? 0 > 0, log[day]?.lifts ?? 0 > 0)
        let run = planner.workout(.easy, on: day, limits, minutes: nil, log)
        if !hasRun, let raceRules, let race = workout(for: Choice(.race)), race.run != nil {
            own.race = race
            own.runAdvice = advice(against: race, from: ownRules(raceRules))
            own.runNote = toMind(after: own.runAdvice)
        } else if !hasRun, let run, limits.allows(run), let km = run.run?.km {
            let most = run.run?.mostKm ?? normalRules.runCapKm
            own.run = OwnWorkouts.Run(
                // After an emergency sign the first run is a short one, not only an easy one, and so is every run
                // while a doctor allows nothing more.
                mostKm: normalRules.isBackFromEmergency || normalRules.isEasyOnly ? min(most, km) : most,
                isEasyOnly: !limits.allows(.quality), isRunWalk: limits.isRunWalk, noHills: limits.noHills)
            if own.run?.isEasyOnly == true { own.run?.maxHeartRate = run.maxHeartRate }
            own.runAdvice = advice(against: run, from: softRules)
            own.runNote = toMind(after: own.runAdvice)
        } else {
            own.runNote = reasonAgainst(run ?? Workout(.easy, title: ""), isDone: hasRun)
        }

        let lift = planner.workout(.lift, on: day, limits, minutes: nil, log) ?? Workout(.lift, title: "")
        if !hasLifted, !isRaceDay, limits.allows(lift), var needs = limits.liftNeeds {
            if lift.isLight { needs.mode = .light }
            own.lift = needs
            own.liftAdvice = advice(against: lift, from: softRules)
        } else {
            own.liftNote = reasonAgainst(lift, isDone: hasLifted)
        }
        own.safety = safety(for: [own.race].compactMap(\.self))
        if isEasyDayOver {
            let enough = Reason(
                text: "This is your first day back after a warning sign, so one workout is enough.",
                rule: .daily(.ill), uses: [.illness])
            if own.run != nil { (own.run, own.runAdvice, own.runNote) = (nil, nil, enough) }
            if own.lift != nil { (own.lift, own.liftAdvice, own.liftNote) = (nil, nil, enough) }
        }
        return own
    }

    /// Without the two that compare the day with a plan.
    private func ownRules(_ rules: DailyRules) -> [FiredRule] {
        rules.fired.filter { $0.rule != .alreadyTrained && $0.rule != .time }
    }

    /// What nobody can go past: emergencies, being ill, what is getting worse or isn't described, what sore
    /// spots, visits and a start or a break allow, and no lift right before a race.
    private var firmRules: [FiredRule] { ownRules(normalRules).filter { $0.rule.isFirm } }
    /// The rest is advice.
    private var softRules: [FiredRule] { ownRules(normalRules).filter { !$0.rule.isFirm } }

    /// Everything that today's rules say about how far, how hard and how, and only the firm ones about
    /// whether. On a day of rest that leaves an easy run and a light lift.
    private var ownLimits: Limits {
        var limits = Limits.strictest(ownRules(normalRules).map(\.limits))
        let firm = Limits.strictest(firmRules.map(\.limits))
        if !firm.blockedRuns.contains(.easy) { limits.blockedRuns.remove(.easy) }
        // The second workout of a day is a light one, as when the user chooses it.
        limits.lift = max(firm.lift, min(normalRules.limits.lift, .light))
        return limits
    }

    /// The first rule that would keep a workout from being the pick, if the user may do it all the same.
    private func advice(against workout: Workout, from rules: [FiredRule]) -> Reason? {
        guard let fired = rules.first(where: { $0.limits.rulesOut(workout) }) else { return nil }
        let (cause, uses) = cause(fired)
        // It is only asked about a run, a race and a lift.
        if fired.reasons.contains(.ill) {
            return Reason(text: Self.withFever, rule: .daily(fired.rule), uses: uses)
        }
        let better =
            fired.limits.blockedRuns.contains(.easy)
            ? "rest is the better choice" : "an easy day is the better choice"
        return Reason(
            text: "\(cause), so \(better)\(cause.hasSuffix("today") ? "" : " today").",
            rule: .daily(fired.rule), uses: uses)
    }

    /// The first rule that rules a workout out today, whatever the user wants.
    ///
    /// - Parameter isDone: There was one today. Only what the body says comes before that.
    private func reasonAgainst(_ workout: Workout, isDone: Bool) -> Reason? {
        let ofTheBody: Set<RuleID> = [.emergency, .stop, .gettingWorse, .painLimits]
        let blocker = firmRules.first { fired in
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
    /// spot to mind. Without what the advice says already.
    private func toMind(after advice: Reason?) -> Reason? {
        var reasons: [Reason] = []
        if advice?.rule != .daily(.ill), let back = normalRules.fired.first(where: { $0.rule == .ill }) {
            let cause = cause(back)
            reasons.append(Reason(text: "\(cause.text).", rule: .daily(.ill), uses: cause.uses))
        }
        // Of two in the same state, the one that allows less.
        let spot = normalRules.pain.filter { $0.area.affectsRunning && $0.state != .resolved }
            .max { ($0.state, $1.maxPain) < ($1.state, $0.maxPain) }
        if let spot {
            let name = spot.area.yours
            let isQuiet =
                advice?.rule == .daily(.gettingWorse)
                || spot.state == .managed && !spot.limits.blockedRuns.contains(.quality)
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

extension RuleID {
    fileprivate var isFirm: Bool {
        switch self {
        case .emergency, .ill, .stop, .gettingWorse, .painLimits, .distanceCap, .backFromBreak, .raceWeek:
            true
        case .alreadyTrained, .afterRace, .restDue, .runDown, .takeItEasy, .spacing, .time, .oldData: false
        }
    }
}

extension PainStatus {
    /// Wherever it says why there is no training.
    public static let possibleClot = """
        This can be a blood clot. Call a doctor now. Short of breath or chest pain: call 911 or your local \
        emergency number.
        """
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
