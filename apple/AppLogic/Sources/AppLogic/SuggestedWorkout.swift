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

/// Makes the workout that a person took from a suggestion. What Claude wrote is only values by now.
struct WorkoutMaker {
    let config: Core::Config
    /// Minutes a km of easy running.
    let pace: Double
    /// Sore areas as a lift has to respect them today.
    let limits: Core::Limits
    /// Like `DayLog.isLiftNew`: the first lifts are light, whatever was suggested.
    let isLiftNew: Bool

    init(_ known: Known, _ pick: Recommendation) {
        config = known.config
        limits = pick.limits
        let lifts = known.log.days.filter { (1...28).contains(known.today.days(since: $0.day)) }
        isLiftNew = lifts.reduce(0) { $0 + $1.lifts } < config.plan.liftsBeforeNormal
        // Like `DayLog.paceMinutes`, so that it is the pace that the app's own runs have, on the watch too.
        let recent = known.log.days.filter { (0...42).contains(known.today.days(since: $0.day)) }
        let km = recent.reduce(0) { $0 + $1.steadyKm }
        let pace = km >= 3 ? recent.reduce(0) { $0 + $1.steadyMinutes } / km : 0
        self.pace = (3...20).contains(pace) ? pace : config.plan.paceMinutes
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
    ) -> Core::Workout? {
        let plain = Shape(
            kind: .lift, title: "Lift", minutes: config.lifting.minutes,
            lift: .init(
                mode: isLiftNew || limits.lift != .normal ? .light : .normal,
                avoid: limits.areas.filter { $0.value >= .avoid }.keys.sorted(),
                goEasy: limits.areas.filter { $0.value == .goEasy }.keys.sorted()))
        guard var lift = base ?? plain.workout else { return nil }
        if item.isLight {
            lift.isLight = true
            lift.lift?.mode = .light
        }
        var most = item.length.seconds.map { $0 / 60 }
        if item.isShort {
            let mostSets = min(lift.lift?.mostSets ?? .max, config.plan.neededLiftSets)
            lift.lift?.mostSets = mostSets
            most = min(most ?? .max, Self.shortLiftMinutes)
        }
        lift.minutes = [lift.minutes, most, room.minutes].compactMap(\.self).min()
        return lift
    }
    /// Like `PlanConfig.neededLiftMinutes`.
    private static let shortLiftMinutes = 35

    private func timed(
        _ item: Proposal.Workout, title: String, usual: Int, like base: Core::Workout?, in room: WorkoutRoom
    ) -> Core::Workout? {
        guard var workout = base ?? Shape(kind: item.core, title: title, minutes: usual).workout else {
            return nil
        }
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
        if let base, base.run?.isRunWalk == true { return nil }
        if let steps = item.steps { return run(item, steps: steps, like: base, in: room) }
        if item.core == .quality { return quality(item, like: base, in: room) }
        let asked = item.length.km ?? item.length.seconds.map { Double($0) / 60 / pace }
        guard let asked = asked ?? base?.run?.km ?? usualKm(item.core) else { return nil }
        let most = min(room.km, room.minutes == .max ? .infinity : Double(room.minutes) / pace)
        // Rounding must not take it past a limit.
        let km = asked <= most ? asked : (most * 10 + 1e-6).rounded(.down) / 10
        guard km >= Self.shortestKm else { return nil }
        if let base, let now = base.run?.km, abs(now - km) < 0.05 { return base }
        let isByTime = item.length.km == nil && item.length.seconds != nil && km == asked
        let minutes = isByTime ? item.length.seconds! / 60 : Int((km * pace - 1e-6).rounded(.up))
        let step = RunDetails.Step(
            easy: isByTime ? .seconds(item.length.seconds!) : .km(km), target: calm)
        return finished(
            item, like: base, km: km, minutes: minutes, blocks: [.init(repeats: 1, steps: [step])],
            effort: item.core == .long ? config.training.longEffort : config.training.easyEffort)
    }

    /// Like `RunLengths.shortestKm`.
    private static let shortestKm = 1.0
    /// Like `RunLengths.easyBeforeQuality`.
    private static let easyBefore = 10
    /// Like `QualitySession.hardPaceShare`.
    private static let hardShare = 0.8

    private var calm: RunDetails.Step.Target {
        config.plan.easyMaxHeartRate.map { .heartRate(atMost: $0) } ?? .feel
    }

    private func usualKm(_ kind: WorkoutKind) -> Double? {
        (config.plan.startRunMinutes / pace * 10).rounded(.down) / 10 * (kind == .long ? 2 : 1)
    }

    private func finished(
        _ item: Proposal.Workout, like base: Core::Workout?, km: Double, minutes: Int, blocks: [RunBlock],
        effort: Double, session: HardSession? = nil
    ) -> Core::Workout? {
        let title =
            switch item.core {
            case .quality: "Quality run"
            case .long: "Long run"
            default: "Easy run"
            }
        var workout = Shape(
            kind: item.core, title: title, minutes: minutes, isLight: item.isLight,
            maxHeartRate: item.core == .quality ? nil : config.plan.easyMaxHeartRate,
            run: .init(km: km, blocks: blocks, effort: Int(effort), session: session)
        ).workout
        workout?.run?.noHills = base?.run?.noHills ?? limits.noHills
        workout?.run?.mostKm = base?.run?.mostKm ?? limits.maxRunKm
        return workout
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
        guard let asked else { return base == nil ? quality(.quick, item, like: nil, in: room) : nil }
        return quality(asked, item, like: base, in: room)
    }

    private func quality(
        _ kind: HardSession, _ item: Proposal.Workout, like base: Core::Workout?, in room: WorkoutRoom
    ) -> Core::Workout? {
        func fewer(_ session: QualitySession) -> [QualitySession] {
            stride(from: session.sets[0].count, through: 3, by: -1).map { count in
                var shorter = session
                shorter.sets[0].count = count
                return shorter
            }
        }
        let hasLength = item.length != .init()
        let sizes: [QualitySession] =
            switch kind {
            case .quick: fewer(.light)
            case .short: fewer(.short)
            case .long: fewer(.long)
            case .pyramid: [.pyramid]
            // Without a length, the shorter one.
            case .steady: (hasLength ? [20, 19, 18, 17, 16, 15] : [15]).map(QualitySession.steady)
            case .threshold: (hasLength ? [12, 11, 10, 9, 8] : [8]).map(QualitySession.threshold)
            // Its pace comes from the race, and the app makes it when it is due.
            case .racePace: []
            }
        for size in sizes {
            let (hard, easy) = size.sets.reduce((0.0, 0.0)) { sum, set in
                guard case .seconds(let seconds) = set.hard else { return sum }
                let count = Double(set.count)
                return (sum.0 + count * Double(seconds) / 60, sum.1 + count * Double(set.easySeconds) / 60)
            }
            let minutes = Int((hard + easy).rounded(.up)) + 2 * Self.easyBefore
            let km = (hard / Self.hardShare + easy + Double(2 * Self.easyBefore)) / pace
            guard km <= room.km + 1e-6, minutes <= room.minutes else { continue }
            let blocks = size.sets.map { set in
                var steps = [
                    RunDetails.Step(hard: set.hard, role: size.kind == .quick ? .quick : nil)
                ]
                if set.easySeconds > 0 {
                    steps.append(.init(easy: .seconds(set.easySeconds), role: .recovery, target: calm))
                }
                return RunBlock(repeats: set.count, steps: steps)
            }
            func around(_ role: RunDetails.Step.Role) -> RunBlock {
                .init(
                    repeats: 1,
                    steps: [.init(easy: .seconds(Self.easyBefore * 60), role: role, target: calm)])
            }
            return finished(
                item, like: base, km: (km * 10).rounded(.down) / 10, minutes: minutes,
                blocks: [around(.warmUp)] + blocks + [around(.coolDown)], effort: Double(size.effort),
                session: size.kind)
        }
        return nil
    }

    /// Steps as they were given. They can't be made shorter, so they fit or they don't.
    private func run(
        _ item: Proposal.Workout, steps: [Proposal.Block], like base: Core::Workout?, in room: WorkoutRoom
    ) -> Core::Workout? {
        let all = steps.flatMap(\.steps)
        let isHard = item.core == .quality || all.contains(where: \.isHard)
        guard room.allowsHard || !isHard else { return nil }
        var (km, minutes) = (0.0, 0.0)
        for block in steps {
            for step in block.steps {
                let times = Double(block.repeats)
                let pace =
                    switch step.effort {
                    case .walk: Self.walkPace
                    case _ where step.isHard: self.pace * Self.hardShare
                    default: self.pace
                    }
                if let length = step.length.km {
                    (km, minutes) = (km + times * length, minutes + times * length * pace)
                } else if let seconds = step.length.seconds {
                    (km, minutes) = (
                        km + times * Double(seconds) / 60 / pace, minutes + times * Double(seconds) / 60
                    )
                } else {
                    return nil
                }
            }
        }
        let whole = Int((minutes - 1e-6).rounded(.up))
        guard km >= Self.shortestKm, km <= room.km + 1e-6, whole <= room.minutes else { return nil }
        let effort = all.map { step in
            switch step.effort {
            case .hard, .racePace: 8.0
            case .threshold: 7.0
            case .quick, .steady: 6.0
            default: item.core == .long ? config.training.longEffort : config.training.easyEffort
            }
        }.max()
        let blocks = steps.map { block in
            RunBlock(repeats: block.repeats, steps: block.steps.compactMap { .init($0, calm: calm) })
        }
        return finished(
            item, like: base, km: (km * 10).rounded(.down) / 10, minutes: whole, blocks: blocks,
            effort: effort ?? config.training.easyEffort,
            session: item.session.flatMap { HardSession(rawValue: $0.rawValue) })
    }
    /// Like `RunLengths.walkPace`.
    private static let walkPace = 12.0
}

private typealias RunBlock = Shape.Block

/// A workout as `Core` saves one. Core makes its own, and nothing else can, so this is read back like one that was
/// saved.
private struct Shape: Encodable {
    struct Block: Encodable {
        var repeats: Int
        var steps: [RunDetails.Step]
    }
    struct Run: Encodable {
        var km: Double
        var blocks: [Block]
        var effort: Int
        var noHills = false
        var session: HardSession?
    }
    struct Lift: Encodable {
        var mode: LiftMode
        var hasLightLegs = false
        var avoid: [BodyArea]
        var goEasy: [BodyArea]
    }

    var kind: WorkoutKind
    var title: String
    var minutes: Int?
    var isLight = false
    var maxHeartRate: Int?
    var run: Run?
    var lift: Lift?

    var workout: Core::Workout? { read(self) }
}

extension Core::Workout {
    static let dayOff = Shape(kind: .rest, title: "Rest").workout!
}

/// From one type to the other that is saved the same way.
private func read<Value: Decodable>(_ shape: some Encodable) -> Value? {
    try? JSONDecoder().decode(Value.self, from: JSONEncoder().encode(shape))
}

extension SecondWorkout {
    /// As the planner has it: lifting after a hard run waits.
    static func after(_ first: Core::Workout, _ workout: Core::Workout) -> SecondWorkout? {
        struct Shape: Encodable {
            var workout: Core::Workout
            var hoursAfter: Int?
        }
        return read(Shape(workout: workout, hoursAfter: first.kind.isHardRun ? 6 : nil))
    }
}

extension RunDetails.Step {
    private struct Shape: Encodable {
        var kind: Kind
        var length: RunDetails.Length
        var role: Role?
        var target: Target?
    }

    fileprivate init(easy length: RunDetails.Length, role: Role? = nil, target: Target) {
        self = read(Shape(kind: .easy, length: length, role: role, target: target))!
    }

    fileprivate init(hard length: RunDetails.Length, role: Role?) {
        self = read(Shape(kind: .hard, length: length, role: role, target: .feel))!
    }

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
        self = read(
            Shape(
                kind: kind, length: length, role: role,
                target: kind == .walk ? nil : kind == .hard ? .feel : calm))!
    }
}
