/// Kinds of run that are ruled out today.
public struct RunKinds: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let easy = RunKinds(rawValue: 1)
    public static let long = RunKinds(rawValue: 2)
    public static let quality = RunKinds(rawValue: 4)
    public static let race = RunKinds(rawValue: 8)

    /// Easy running stays.
    public static let hard: RunKinds = [.long, .quality]
    /// Everything but a race, which has its own rules.
    public static let training: RunKinds = [.easy, .long, .quality]
    public static let all: RunKinds = [.easy, .long, .quality, .race]
}

public enum LiftLimit: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    case normal, light
    /// No lift today.
    case none

    public static func < (a: LiftLimit, b: LiftLimit) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// Rides are always easy, so there is no limit on how hard.
public enum RideLimit: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    /// As the week has it.
    case planned
    /// None planned. An easy one can still be offered, on a day off or instead of a run.
    case optional
    case none

    public static func < (a: RideLimit, b: RideLimit) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// What a rule still allows today. The default allows everything the plan has.
///
/// Rules never loosen each other: `strictest` takes the lower number, the longer list of what
/// is ruled out, and the more serious state of each area.
public struct Limits: Hashable, Codable, Sendable {
    public var blockedRuns: RunKinds = []
    /// No choice of the user's brings a run back: not Change today, not Something else.
    public var forbidsRuns = false
    /// The furthest any run may go today. `nil` is no limit from these rules.
    public var maxRunKm: Double?
    /// At most this share of what the plan had: the distance of a run, the minutes of a ride.
    public var plannedShare = 1.0
    /// The most that 7 days may add up to, counted from the day the cap began. What it leaves for
    /// today is already in `maxRunKm`.
    public var maxWeekKm: Double?
    /// No run over this share of the week's distance.
    public var maxShareOfWeek: Double?
    public var isRunWalk = false
    public var noHills = false
    /// No runs on two days in a row.
    public var restDayBetweenRuns = false
    public var runsPerWeek: Int?
    public var qualityPerWeek: Int?
    /// The most the longest run and the week may grow. `nil` is the normal step.
    public var runStep: Double?
    public var weekStep: Double?

    public var ride = RideLimit.planned
    /// A walk, planned or offered on a day off.
    public var allowsWalk = true

    public var lift = LiftLimit.normal
    public var forbidsLifts = false
    /// What the lift rules get for each sore area. A `managed` one that takes more weight well
    /// isn't in here.
    public var areas: [BodyArea: AreaLimit] = [:]
    /// Exercise IDs that a doctor or physio said to avoid.
    @Sorted public var avoidExercises: Set<String> = []

    /// The time the user has.
    public var maxMinutes: Int?

    public init() {}

    static let rest: Limits = {
        var limits = Limits()
        limits.blockedRuns = .training
        limits.ride = .optional
        limits.lift = .none
        return limits
    }()

    static let easy: Limits = {
        var limits = Limits()
        limits.blockedRuns = .hard
        limits.lift = .light
        return limits
    }()

    /// This many days before a race, at most 7.
    static func raceWeek(days: Int) -> Limits {
        var limits = Limits()
        limits.lift = days <= 2 ? .none : .light
        return limits
    }

    /// No training run of any kind.
    public var allowsNoRun: Bool { blockedRuns.isSuperset(of: .training) }

    /// The distance left of a planned run, before rounding down for display.
    public func km(planned: Double) -> Double {
        allowsNoRun ? 0 : max(0, min(planned * plannedShare, maxRunKm ?? .infinity))
    }

    public static func strictest(_ all: [Limits]) -> Limits {
        all.reduce(into: Limits()) { $0.tighten(with: $1) }
    }

    public mutating func tighten(with other: Limits) {
        blockedRuns.formUnion(other.blockedRuns)
        forbidsRuns = forbidsRuns || other.forbidsRuns
        maxRunKm = Self.lower(maxRunKm, other.maxRunKm)
        plannedShare = min(plannedShare, other.plannedShare)
        maxWeekKm = Self.lower(maxWeekKm, other.maxWeekKm)
        maxShareOfWeek = Self.lower(maxShareOfWeek, other.maxShareOfWeek)
        isRunWalk = isRunWalk || other.isRunWalk
        noHills = noHills || other.noHills
        restDayBetweenRuns = restDayBetweenRuns || other.restDayBetweenRuns
        runsPerWeek = Self.lower(runsPerWeek, other.runsPerWeek)
        qualityPerWeek = Self.lower(qualityPerWeek, other.qualityPerWeek)
        runStep = Self.lower(runStep, other.runStep)
        weekStep = Self.lower(weekStep, other.weekStep)
        ride = max(ride, other.ride)
        allowsWalk = allowsWalk && other.allowsWalk
        lift = max(lift, other.lift)
        forbidsLifts = forbidsLifts || other.forbidsLifts
        areas.merge(other.areas, uniquingKeysWith: max)
        avoidExercises.formUnion(other.avoidExercises)
        maxMinutes = Self.lower(maxMinutes, other.maxMinutes)
    }

    /// Whether everything these limits allow is also allowed by `other`. When no run is allowed
    /// at all, the details of a run don't matter.
    public func isAtLeastAsStrict(as other: Limits) -> Bool {
        func tight<Number: Comparable>(_ mine: Number?, _ theirs: Number?) -> Bool {
            guard let theirs else { return true }
            return mine.map { $0 <= theirs } ?? false
        }
        func implies(_ theirs: Bool, _ mine: Bool) -> Bool { !theirs || mine }

        let runs =
            allowsNoRun
            || tight(maxRunKm, other.maxRunKm) && plannedShare <= other.plannedShare
                && tight(maxWeekKm, other.maxWeekKm) && tight(maxShareOfWeek, other.maxShareOfWeek)
                && implies(other.isRunWalk, isRunWalk) && implies(other.noHills, noHills)
                && implies(other.restDayBetweenRuns, restDayBetweenRuns)
                && tight(runsPerWeek, other.runsPerWeek) && tight(qualityPerWeek, other.qualityPerWeek)
                && tight(runStep, other.runStep) && tight(weekStep, other.weekStep)
        let rides = ride >= other.ride && (ride == .none || plannedShare <= other.plannedShare)
        let lifts =
            lift >= other.lift
            && (lift == .none
                || other.areas.allSatisfy { area, limit in areas[area].map { $0 >= limit } ?? false }
                    && other.avoidExercises.isSubset(of: avoidExercises))
        return runs && rides && lifts && blockedRuns.isSuperset(of: other.blockedRuns)
            && implies(other.forbidsRuns, forbidsRuns) && implies(other.forbidsLifts, forbidsLifts)
            && tight(maxMinutes, other.maxMinutes) && implies(!other.allowsWalk, !allowsWalk)
    }

    /// Rules out a run today when the last 7 days are full, or when a day between runs is due. And
    /// a quality run when they have had as many as a bone allows.
    ///
    /// - Parameter unknownWasRun: Whether there may have been a run yesterday if nobody knows.
    mutating func spaceRuns(on day: LocalDate, _ log: DayLog, unknownWasRun: Bool) {
        let yesterday = day.adding(days: -1)
        if isWeekFull(on: day, log) { blockedRuns.formUnion(.training) }
        if let qualityPerWeek, log.qualityInWeek(on: day) >= qualityPerWeek { blockedRuns.insert(.quality) }
        if restDayBetweenRuns,
            log.hasRun(from: day, through: day)
                || log[yesterday].map({ $0.runs > 0 || log.isOpen(yesterday) }) ?? unknownWasRun
        {
            blockedRuns.formUnion(.training)
        }
    }

    /// The part that the lift rules use. `nil` when no lift is allowed today.
    public var liftNeeds: LiftNeeds? {
        switch lift {
        case .none: nil
        case .normal, .light:
            LiftNeeds(
                mode: lift == .normal ? .normal : .light,
                areas: areas, avoidExercises: avoidExercises, minutes: maxMinutes)
        }
    }

    /// The runs of the last 7 days are used up.
    func isWeekFull(on day: LocalDate, _ log: DayLog) -> Bool {
        runsPerWeek.map { log.runsInWeek(on: day) >= $0 } ?? false
    }

    /// Only what is about sore areas in a lift.
    var liftPart: Limits {
        var limits = Limits()
        limits.areas = areas
        limits.avoidExercises = avoidExercises
        return limits
    }

    private static func lower<Number: Comparable>(_ a: Number?, _ b: Number?) -> Number? {
        guard let a, let b else { return a ?? b }
        return min(a, b)
    }

    static func lowest(_ a: Double?, _ b: Double?) -> Double? { lower(a, b) }
}

// MARK: - The last check

extension Limits {
    /// The last check that every workout has to pass before it is shown, the pick and one chosen by
    /// hand alike. Whatever goes wrong before this, nothing outside the limits gets out.
    ///
    /// - Parameter isOptional: A ride that nobody planned, on a day off or by the user's choice.
    func allows(_ workout: Workout, isOptional: Bool = false) -> Bool {
        if let most = maxMinutes, let minutes = workout.minutes, workout.kind != .race, minutes > most {
            return false
        }
        if let kind = workout.kind.runKind {
            guard !forbidsRuns, !blockedRuns.contains(RunKinds(kind)) else { return false }
            guard let run = workout.run else { return maxRunKm == nil }
            return run.km > 0 && run.km <= (maxRunKm ?? .infinity) + 1e-6
                && (kind == .race || run.isRunWalk || !isRunWalk) && (run.noHills || !noHills)
        }
        switch workout.kind {
        case .lift:
            guard !forbidsLifts, self.lift != .none, let day = workout.lift else { return false }
            return (self.lift == .normal || day.mode == .light)
                && areas.allSatisfy { area, limit in
                    limit >= .avoid
                        ? day.avoid.contains(area) : limit != .goEasy || day.goEasy.contains(area)
                }
        case .ride: return ride == .planned || (isOptional && ride == .optional)
        case .walk: return allowsWalk
        default: return true
        }
    }
}

extension RunKinds {
    init(_ kind: RunKind) {
        self =
            switch kind {
            case .easy: .easy
            case .long: .long
            case .quality: .quality
            case .race: .race
            }
    }
}
