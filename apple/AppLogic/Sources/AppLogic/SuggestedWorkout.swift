import Core
import Foundation
import Store

// Workouts that Claude suggested, as the app shows, plans and records them, and the other way round.

extension Proposal.Workout {
    /// A workout of the app's plan in the words of a proposal, so that one check can look at both.
    init?(_ workout: Core::Workout) {
        guard let kind = SessionKind(rawValue: workout.kind.rawValue) else { return nil }
        let meters = workout.run.map { Int(($0.km * 1_000).rounded()) }.flatMap { $0 > 0 ? $0 : nil }
        let steps = workout.run?.blocks.map { block in
            Proposal.Block(repeats: block.repeats, steps: block.steps.map { .init($0, workout.run?.session) })
        }
        self.init(
            kind, session: workout.run?.session.flatMap { .init(rawValue: $0.rawValue) },
            length: .init(seconds: workout.minutes.map { $0 * 60 }, meters: meters),
            steps: steps?.isEmpty == false ? steps : nil, isLight: workout.isLight,
            isShort: workout.lift?.mostSets != nil)
    }

    var core: WorkoutKind { WorkoutKind(rawValue: kind.rawValue) ?? .rest }

    /// An easy or long run with hard parts. Every rule would take it for easy running, also on the day after.
    var isHardInSecret: Bool {
        core != .quality && steps?.contains { $0.steps.contains(where: \.isHard) } == true
    }

    /// Whether the plan has just this already. Lengths are rounded, and the app works them out anew each morning, so
    /// they only have to be about the same.
    func isSame(as workout: Core::Workout) -> Bool {
        guard core == workout.kind, steps == nil, workoutID == nil, exercises == nil, fromDay == nil,
            !isShort || workout.lift?.mostSets != nil
        else { return false }
        return Self.isSame(
            workout, session: session, seconds: length.seconds, km: length.km, isLight: isLight)
    }

    fileprivate static func isSame(
        _ workout: Core::Workout, session: Proposal.Session?, seconds: Int?, km: Double?, isLight: Bool
    ) -> Bool {
        func isNear(_ one: Double?, _ other: Double?) -> Bool {
            guard let one, let other, one > 0 else { return true }
            return abs(one - other) <= 0.1 * max(one, other)
        }
        return
            (session == nil || workout.run?.session == nil
            || session?.rawValue == workout.run?.session?.rawValue)
            && (workout.kind != .lift || isLight == workout.isLight)
            && isNear(seconds.map { Double($0) / 60 }, workout.minutes.map(Double.init))
            && isNear(km, workout.run?.km)
    }
}

extension Proposal.SeenWorkout {
    /// Whether the plan still has what Claude saw.
    func isSame(as workout: Core::Workout) -> Bool {
        kind.rawValue == workout.kind.rawValue
            && Proposal.Workout.isSame(
                workout, session: session, seconds: seconds, km: meters.map { Double($0) / 1_000 },
                isLight: isLight)
    }
}

extension Proposal.Step {
    fileprivate init(_ step: RunDetails.Step, _ session: HardSession?) {
        let effort: Effort =
            switch (step.kind, step.role) {
            case (_, .warmUp): .warmUp
            case (_, .coolDown): .coolDown
            case (_, .quick): .quick
            case (.walk, _): .walk
            case (.easy, _): .easy
            case (.run, _): .run
            case (.hard, _):
                switch session {
                case .steady: .steady
                case .threshold: .threshold
                case .racePace: .racePace
                default: .hard
                }
            }
        let length: Proposal.Length =
            switch step.length {
            case .km(let km): .init(meters: max(1, Int((km * 1_000).rounded())))
            case .seconds(let seconds): .init(seconds: max(1, seconds))
            case .tap: .init()
            }
        self.init(effort, length)
    }

    fileprivate var isHard: Bool {
        switch effort {
        case .quick, .steady, .threshold, .racePace, .hard: true
        case .warmUp, .easy, .walk, .run, .coolDown: false
        }
    }

    /// The pace of an hour for these two, and of a 5K for the others, as for the app's own sessions.
    fileprivate var session: HardSession? { [.steady, .threshold].contains(effort) ? .threshold : nil }
}

extension RunDetails.Step {
    /// `nil` without a length.
    fileprivate init?(_ step: Proposal.Step, calm: Target) {
        guard
            let length = step.length.km.map(RunDetails.Length.km) ?? step.length.seconds.map({ .seconds($0) })
        else { return nil }
        let (kind, role): (Kind, Role?) =
            switch step.effort {
            case .warmUp: (.easy, .warmUp)
            case .coolDown: (.easy, .coolDown)
            case .easy: (.easy, nil)
            case .walk: (.walk, nil)
            case .run: (.run, nil)
            case .quick: (.hard, .quick)
            case .steady, .threshold, .racePace, .hard: (.hard, nil)
            }
        self.init(
            kind: kind, length: length, role: role,
            target: kind == .walk ? nil : kind == .hard ? .feel : calm)
    }
}

/// How much of a workout a day has room for.
struct WorkoutRoom {
    var km = Double.infinity
    var minutes = Int.max
    var allowsHard = true

    mutating func tighten(km: Double?, minutes: Int?) {
        self.km = min(self.km, km ?? .infinity)
        self.minutes = min(self.minutes, minutes ?? .max)
    }
}

/// Makes the workout that a person took from a suggestion, with the lengths and steps of the app's own. What Claude wrote
/// is only values by now.
struct WorkoutMaker {
    private let config: Core::Config
    private let log: DayLog
    private let today: LocalDate
    /// Minutes a km of easy running.
    private let pace: Double
    /// Sore areas as a lift has to respect them today.
    private let limits: Core::Limits

    init(_ known: Known, _ pick: Recommendation) {
        (config, log, today, limits) = (known.config, known.log, known.today, pick.limits)
        pace = log.paceMinutes(on: today, config: config.plan)
    }

    /// The workout in full, whatever the day has room for. To show what was suggested.
    func whole(_ item: Proposal.Workout) -> Core::Workout? { make(item, like: nil, in: WorkoutRoom()) }

    /// The same with what the app would make of it where Claude said nothing: a length, and the steps of a hard run.
    /// So a check looks at the workout that the day would really have.
    func spelledOut(_ item: Proposal.Workout) -> Proposal.Workout {
        guard item.core != .lift, item.steps == nil, item.core == .quality || item.length == .init(),
            let made = whole(item).flatMap(Proposal.Workout.init)
        else { return item }
        return Proposal.Workout(
            item.kind, session: made.session, length: made.length, steps: made.steps, isLight: item.isLight)
    }

    /// No more than the day has room for.
    ///
    /// - Parameter base: What the rules have for the day, of the same kind. It says what to hold on to, and what a
    ///   sore spot leaves out. `nil` from this when nothing suitable can be made: then `base` stands.
    func make(_ item: Proposal.Workout, like base: Core::Workout?, in room: WorkoutRoom) -> Core::Workout? {
        switch item.core {
        case .rest, .race: nil
        case .lift: lift(item, like: base, in: room)
        case .ride: timed(item, title: "Easy ride", usual: config.plan.rideMinutes, like: base, in: room)
        case .walk: timed(item, title: "Walk", usual: config.plan.walkMinutes, like: base, in: room)
        case .easy, .long, .quality: run(item, like: base, in: room)
        }
    }

    private func lift(
        _ item: Proposal.Workout, like base: Core::Workout?, in room: WorkoutRoom
    ) -> Core::Workout {
        var lift = base ?? Core::Workout(.lift, title: "Lift", minutes: config.lifting.minutes)
        if base == nil {
            // The first ones are light, whatever was suggested.
            lift.lift = LiftDay(limits, isLight: log.isLiftNew(on: today, config: config.plan))
            lift.isLight = lift.lift?.mode == .light
        }
        if item.isLight {
            lift.isLight = true
            lift.lift?.mode = .light
        }
        var most = item.length.seconds.map { $0 / 60 }
        if item.isShort {
            let mostSets = min(lift.lift?.mostSets ?? .max, config.plan.neededLiftSets)
            lift.lift?.mostSets = mostSets
            most = min(most ?? .max, PlanConfig.neededLiftMinutes)
        }
        lift.minutes = [lift.minutes, most, room.minutes].compactMap(\.self).min()
        return lift
    }

    private func timed(
        _ item: Proposal.Workout, title: String, usual: Int, like base: Core::Workout?, in room: WorkoutRoom
    ) -> Core::Workout? {
        var workout = base ?? Core::Workout(item.core, title: title, minutes: usual)
        if base == nil, item.core == .ride { workout.maxHeartRate = config.plan.easyMaxHeartRate }
        let minutes = min(item.length.seconds.map { $0 / 60 } ?? workout.minutes ?? usual, room.minutes)
        guard minutes > 0 else { return nil }
        workout.minutes = minutes
        workout.isLight = workout.isLight || item.isLight
        return workout
    }

    // MARK: Runs

    private func run(
        _ item: Proposal.Workout, like base: Core::Workout?, in room: WorkoutRoom
    ) -> Core::Workout? {
        // Walking breaks are a limit of the day, and the app lays them out.
        if base?.run?.isRunWalk == true || item.isHardInSecret { return nil }
        if let steps = item.steps { return run(item, steps: steps, like: base, in: room) }
        if item.core == .quality { return quality(item, like: base, in: room) }
        let asked = item.length.km ?? item.length.seconds.map { Double($0) / 60 / pace }
        let asKm = asked ?? base?.run?.km ?? usualKm(item.core)
        let most = min(room.km, room.minutes == .max ? .infinity : Double(room.minutes) / pace)
        // Rounding must not take it past a limit.
        let km = asKm <= most ? asKm : (most * 10 + 1e-6).rounded(.down) / 10
        guard km >= RunLengths.shortestKm else { return nil }
        if let base, let now = base.run?.km, abs(now - km) < 0.05 { return base }
        let isByTime = item.length.km == nil && item.length.seconds != nil && km == asKm
        let step = RunDetails.Step(
            kind: .easy, length: isByTime ? .seconds(item.length.seconds!) : .km(km),
            target: config.plan.calmTarget)
        var workout = Core::Workout(
            item.core, title: item.core == .long ? "Long run" : "Easy run",
            minutes: isByTime ? item.length.seconds! / 60 : Int((km * pace - 1e-6).rounded(.up)))
        workout.run = RunDetails(
            km: km, blocks: [.init(repeats: 1, steps: [step])], effort: effort(of: item.core))
        return finished(workout, item, like: base)
    }

    private func usualKm(_ kind: WorkoutKind) -> Double {
        (config.plan.startRunMinutes / pace * 10).rounded(.down) / 10 * (kind == .long ? 2 : 1)
    }

    private func effort(of kind: WorkoutKind) -> Int {
        Int(kind == .long ? config.training.longEffort : config.training.easyEffort)
    }

    /// With what holds for every run of the day.
    private func finished(
        _ run: Core::Workout, _ item: Proposal.Workout, like base: Core::Workout?
    ) -> Core::Workout {
        var run = run
        run.isLight = item.isLight
        if run.kind != .quality { run.maxHeartRate = config.plan.easyMaxHeartRate }
        run.run?.noHills = base?.run?.noHills ?? limits.noHills
        run.run?.mostKm = base?.run?.mostKm ?? limits.maxRunKm
        return run
    }

    /// One of the app's own hard sessions, the longest one of its kind that fits.
    private func quality(
        _ item: Proposal.Workout, like base: Core::Workout?, in room: WorkoutRoom
    ) -> Core::Workout? {
        guard room.allowsHard else { return nil }
        var room = room
        room.tighten(km: item.length.km, minutes: item.length.seconds.map { ($0 + 59) / 60 })
        let now = base?.run?.session
        let asked = item.session.flatMap { HardSession(rawValue: $0.rawValue) } ?? now
        // The app's own one has the paces that it knows, and the size that is due.
        if let base, asked == now, base.run?.km ?? .infinity <= room.km + 0.1,
            base.minutes ?? .max <= room.minutes
        {
            return base
        }
        guard let kind = asked ?? (base == nil ? .quick : nil) else { return nil }
        // Its pace comes from the race, and the app makes it when it is due.
        guard kind != .racePace else { return nil }
        // Without a length, the one that is due.
        let hasLength = item.length != .init()
        let longest: QualitySession =
            switch kind {
            case .steady where hasLength: .steady(minutes: 20)
            case .threshold where hasLength: .threshold(minutes: 12)
            default: log.session(kind, on: today)
            }
        let hardPace = log.hardPace(for: kind, on: today)
        let size = longest.sizes.first {
            $0.runKm(pace: pace, hardPace: hardPace) <= room.km + 1e-6
                && $0.runMinutes(pace: pace) <= room.minutes
        }
        return size.map {
            finished(
                $0.workout(pace: pace, hardPace: hardPace, target: .feel, calm: config.plan.calmTarget),
                item, like: base)
        }
    }

    /// Steps as they were given. They can't be made shorter, so they fit or they don't.
    private func run(
        _ item: Proposal.Workout, steps blocks: [Proposal.Block], like base: Core::Workout?,
        in room: WorkoutRoom
    ) -> Core::Workout? {
        guard room.allowsHard || item.core != .quality else { return nil }
        var (km, minutes) = (0.0, 0.0)
        for (step, times) in blocks.flatMap({ block in block.steps.map { ($0, Double(block.repeats)) } }) {
            let pace =
                step.effort == .walk
                ? RunLengths.walkPace : step.isHard ? self.pace * QualitySession.hardPaceShare : self.pace
            if let length = step.length.km {
                (km, minutes) = (km + times * length, minutes + times * length * pace)
            } else if let seconds = step.length.seconds.map(Double.init) {
                // The further of the two, so that the run stays inside the day's limit.
                let likely = step.isHard ? log.hardPace(for: step.session, on: today) : nil
                let length = max(seconds / 60 / pace, likely.map { seconds / $0 } ?? 0)
                (km, minutes) = (km + times * length, minutes + times * seconds / 60)
            } else {
                return nil
            }
        }
        var workout = Core::Workout(
            item.core,
            title: item.core == .quality ? "Quality run" : item.core == .long ? "Long run" : "Easy run",
            minutes: Int((minutes - 1e-6).rounded(.up)))
        guard km >= RunLengths.shortestKm, km <= room.km + 1e-6, workout.minutes! <= room.minutes else {
            return nil
        }
        let efforts = blocks.flatMap(\.steps).map { step in
            switch step.effort {
            case .hard, .racePace: 8
            case .threshold: 7
            case .quick, .steady: 6
            default: effort(of: item.core)
            }
        }
        workout.run = RunDetails(
            km: (km * 10).rounded(.down) / 10,
            blocks: blocks.map { block in
                .init(
                    repeats: block.repeats,
                    steps: block.steps.compactMap { .init($0, calm: config.plan.calmTarget) })
            },
            effort: efforts.max() ?? effort(of: item.core),
            session: item.session.flatMap { HardSession(rawValue: $0.rawValue) })
        return finished(workout, item, like: base)
    }
}
