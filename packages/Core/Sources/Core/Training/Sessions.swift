import Foundation

/// How hard a session felt, from 1 to 10.
public struct Effort: Hashable, Codable, Sendable {
    public enum Source: String, Hashable, Codable, Sendable {
        /// Apple's estimate.
        case apple
        case user
    }

    public var value: Double
    public var source: Source

    public init(_ value: Double, by source: Source = .user) {
        self.value = value
        self.source = source
    }

    /// The user's rating beats Apple's. Between two of the same source, the harder one.
    static func stronger(_ a: Effort?, _ b: Effort?) -> Effort? {
        guard let a, let b else { return a ?? b }
        if a.source != b.source { return a.source == .user ? a : b }
        return a.value >= b.value ? a : b
    }
}

/// Effort × minutes. A rough strain for the day. A week of it adds at most one caution point.
public struct SessionLoad: Hashable, Codable, Sendable {
    public var value: Double
    /// The user didn't rate the effort.
    public var isEstimate: Bool
}

public enum RunKind: String, Hashable, Codable, Sendable, CaseIterable {
    case easy, long, quality, race
}

/// A finished run, on a treadmill or outside.
public struct Run: Hashable, Codable, Sendable {
    public var id: String
    /// The user's local date when it started.
    public var day: LocalDate
    public var start: Date
    public var minutes: Double
    /// 0 when nobody knows how far.
    public var km: Double
    /// `nil` when the run matched no plan and nobody said. Mark races, because an unmarked
    /// race raises the distance cap.
    public var kind: RunKind?
    /// Whether it can have been a race that nobody named. `nil` goes by the kind: only one without a kind can.
    /// `false` is the user's word that it wasn't one.
    public var mayBeRace: Bool?
    public var effort: Effort?

    /// Minutes a km. The world's best run 5 km at 2:31, so a whole run that is faster was recorded wrong, such as a
    /// car ride with the watch still on.
    static let fastestPace = 2.5

    /// Without a distance that nobody can run in that time: how far it was is unknown. A race keeps it, because the
    /// easy days after it follow from that, and it is never the longest training run.
    var asPossible: Run {
        var run = self
        if kind != .race, minutes > 0, minutes < km * Self.fastestPace { run.km = 0 }
        return run
    }

    /// - Parameter km: Unknown if it is faster than anyone runs.
    public init(
        id: String, day: LocalDate, start: Date, minutes: Double, km: Double, kind: RunKind? = nil,
        mayBeRace: Bool? = nil, effort: Effort? = nil
    ) {
        self.id = id
        self.day = day
        self.start = start
        self.minutes = minutes
        self.km = km
        self.kind = kind
        self.mayBeRace = mayBeRace
        self.effort = effort
        self = asPossible
    }

    /// Nobody has said whether it was a race.
    public var isRaceOpen: Bool { kind != .race && mayBeRace ?? (kind == nil) }

    /// `hard_run`. A run with no kind and no effort could have been hard, so it counts as hard.
    public func isHard(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        if let kind, kind != .easy { return true }
        if let effort { return effort.value >= config.hardEffort }
        return kind == nil
    }

    /// Too short to make a day of it. Only one that nobody planned, because a planned one is as long as it should
    /// be, and only if it is known not to have been hard. How far it was counts all the same. A length of 0 is one
    /// that nobody knows.
    func isShort(_ config: TrainingConfig) -> Bool {
        guard kind == nil, let effort else { return false }
        return minutes > 0 && minutes < config.countsFromMinutes && effort.value < config.hardEffort
    }

    public func load(_ config: TrainingConfig = TrainingConfig()) -> SessionLoad {
        let usual =
            switch kind {
            case .easy, nil: config.easyEffort
            case .long: config.longEffort
            case .quality, .race: config.qualityEffort
            }
        return SessionLoad(
            value: (effort?.value ?? usual) * minutes, isEstimate: effort?.source != .user)
    }

    /// Joins the parts of a run that were less than 15 minutes apart.
    ///
    /// Two records that mostly overlap are the same run recorded twice. Only the longer one
    /// counts, so a doubled run can't raise the distance cap.
    public static func joined(_ runs: [Run], _ config: TrainingConfig) -> [Run] {
        var result: [Run] = []
        // The end of the last run on the clock, with its stops.
        var end = Date.distantPast
        for run in runs.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            defer { end = max(end, run.start.addingTimeInterval(run.minutes * 60)) }
            guard var last = result.last else {
                result.append(run)
                continue
            }
            let gap = run.start.timeIntervalSince(end) / 60
            guard gap < config.joinRunsWithinMinutes else {
                result.append(run)
                continue
            }
            let isSameRun = -gap >= min(run.minutes, last.minutes) / 2
            if !isSameRun {
                last.km += run.km
                last.minutes += run.minutes
            } else if (run.minutes, -run.km) > (last.minutes, -last.km) {
                last.km = run.km
                last.minutes = run.minutes
            }
            let mayBeRace = [last.mayBeRace, run.mayBeRace]
            last.mayBeRace = mayBeRace.contains(false) ? false : mayBeRace.contains(true) ? true : nil
            last.kind = joinedKind(last.kind, run.kind)
            last.effort = Effort.stronger(last.effort, run.effort)
            result[result.count - 1] = last
        }
        return result
    }

    /// A race stays a race with its warm-up. Otherwise the harder kind, and unknown stays unknown
    /// unless the other part was hard anyway.
    private static func joinedKind(_ a: RunKind?, _ b: RunKind?) -> RunKind? {
        for kind in [RunKind.race, .quality, .long] where a == kind || b == kind { return kind }
        return a == b ? a : nil
    }
}

/// What is known about the legs in a lift.
public enum LegWork: Hashable, Codable, Sendable {
    /// From another app, and the user hasn't answered "Did you train legs?".
    case unknown
    /// The user said no.
    case none
    /// The user said yes.
    case trained
    /// Work sets for the legs at effort 7 or more, or not rated.
    case hardSets(Int)
}

/// A finished lift, as far as the running rules need to know it.
public struct Lift: Hashable, Codable, Sendable {
    public var id: String
    public var day: LocalDate
    /// How long it took, with everything that was done in between. Nothing but `counts` looks at it. `nil` if unknown.
    public var minutes: Double?
    /// The work sets that were done, without the warm-ups. `nil` if unknown.
    public var sets: Int?
    public var effort: Effort?
    public var legs: LegWork
    public var isFromOtherApp: Bool

    public init(
        id: String, day: LocalDate, minutes: Double?, sets: Int? = nil, effort: Effort? = nil, legs: LegWork,
        isFromOtherApp: Bool = false
    ) {
        self.id = id
        self.day = day
        self.minutes = minutes
        self.sets = sets
        self.effort = effort
        self.legs = legs
        self.isFromOtherApp = isFromOtherApp
    }

    /// A strength workout from another app has to last at least 20 minutes to count as a lift.
    public func counts(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        guard isFromOtherApp, let minutes else { return true }
        return minutes >= config.otherAppLiftMinutes
    }

    public func isHeavyOnLegs(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        switch legs {
        case .unknown, .trained: true
        case .none: false
        case .hardSets(let sets): sets >= config.heavyLegSets
        }
    }

    /// The load comes from the sets and never from the clock, because at home a lift can take hours with little in it.
    ///
    /// - Parameter usualSets: What stands in for sets that nobody counted: `DayLog.usualLiftSets`.
    public func load(_ config: TrainingConfig = TrainingConfig(), usualSets: Int? = nil) -> SessionLoad {
        SessionLoad(
            value: (effort?.value ?? config.liftEffort)
                * (sets.map(config.liftMinutes) ?? config.unknownLiftMinutes(usualSets: usualSets)),
            isEstimate: effort?.source != .user)
    }

    /// The middle one of the lifts whose sets are known, and of two the lower. `nil` without any.
    static func usualSets(_ lifts: [Lift]) -> Int? {
        let sets = lifts.compactMap(\.sets).filter { $0 > 0 }.sorted()
        return sets.isEmpty ? nil : sets[(sets.count - 1) / 2]
    }
}

/// A bike ride. It never counts as running.
public struct Ride: Hashable, Codable, Sendable {
    public var id: String
    public var day: LocalDate
    public var minutes: Double
    /// `nil` counts as easy.
    public var effort: Effort?
    /// It was one of the week's planned rides, not the option on a day off.
    public var isPlanned: Bool

    public init(
        id: String, day: LocalDate, minutes: Double, effort: Effort? = nil, isPlanned: Bool = false
    ) {
        self.id = id
        self.day = day
        self.minutes = minutes
        self.effort = effort
        self.isPlanned = isPlanned
    }

    /// A planned, long or harder ride uses up a training day. A short easy one on a day off is rest.
    public func isTraining(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        isPlanned || minutes > config.restRideMaxMinutes || (effort?.value ?? 0) > config.easyEffort
    }

    /// Counts as a `hard_run` for the days around it.
    public func isHard(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        (effort?.value ?? 0) >= config.hardEffort
    }

    public func load(_ config: TrainingConfig = TrainingConfig()) -> SessionLoad {
        SessionLoad(
            value: (effort?.value ?? config.easyEffort) * minutes, isEstimate: effort?.source != .user)
    }

    /// One of the week's rides, planned that way or not.
    func countsForWeek(_ config: TrainingConfig) -> Bool { isPlanned || minutes >= config.countsFromMinutes }
}

/// Any other workout, such as a swim, a class or a match. It is training, but it is never one of the week's runs,
/// rides or lifts, and adds no distance.
public struct OtherWorkout: Hashable, Codable, Sendable {
    public var id: String
    public var day: LocalDate
    public var minutes: Double
    public var effort: Effort?

    public init(id: String, day: LocalDate, minutes: Double, effort: Effort? = nil) {
        self.id = id
        self.day = day
        self.minutes = minutes
        self.effort = effort
    }

    /// Long enough to count at all, or hard.
    func counts(_ config: TrainingConfig) -> Bool {
        minutes >= config.countsFromMinutes || isRatedHard(config)
    }

    private func isRatedHard(_ config: TrainingConfig) -> Bool {
        effort.map { $0.value >= config.hardEffort } ?? false
    }

    /// Uses up a training day, unless it is known to be a short easy one, as with a ride.
    public func isTraining(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        counts(config)
            && (minutes > config.restRideMaxMinutes || effort.map { $0.value > config.easyEffort } ?? true)
    }

    /// Counts as a `hard_run` for the days around it. Without an effort it may have been one.
    public func isHard(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        counts(config) && (effort == nil || isRatedHard(config))
    }

    public func load(_ config: TrainingConfig = TrainingConfig()) -> SessionLoad {
        SessionLoad(
            value: (effort?.value ?? config.otherEffort) * minutes, isEstimate: effort?.source != .user)
    }
}

/// A walk or a hike that was recorded as a workout. It counts by its size, like a ride, but adds no distance and is
/// never one of the week's runs or rides.
public struct Walk: Hashable, Codable, Sendable {
    public var id: String
    public var day: LocalDate
    public var minutes: Double
    /// `nil` counts as easy.
    public var effort: Effort?
    public var isPlanned: Bool

    public init(
        id: String, day: LocalDate, minutes: Double, effort: Effort? = nil, isPlanned: Bool = false
    ) {
        self.id = id
        self.day = day
        self.minutes = minutes
        self.effort = effort
        self.isPlanned = isPlanned
    }

    /// The user's own rating. Apple's estimate decides nothing here: a brisk walk to the store is no workout.
    private var ownEffort: Double { effort?.source == .user ? effort?.value ?? 0 : 0 }

    /// A long walk uses up a training day, and so does a shorter one that the user rated harder than easy, if it
    /// isn't very short. Any other one is rest, planned or not.
    public func isTraining(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        minutes > config.restRideMaxMinutes
            || minutes >= config.countsFromMinutes && ownEffort > config.easyEffort
    }

    /// Counts as a `hard_run` for the days around it.
    public func isHard(_ config: TrainingConfig = TrainingConfig()) -> Bool {
        isTraining(config) && ownEffort >= config.hardEffort
    }

    /// None if it is rest. A long one takes Apple's estimate too, as a ride does.
    public func load(_ config: TrainingConfig = TrainingConfig()) -> SessionLoad {
        SessionLoad(
            value: isTraining(config) ? (effort?.value ?? config.easyEffort) * minutes : 0,
            isEstimate: effort?.source != .user)
    }

    func countsForWeek(_ config: TrainingConfig) -> Bool { isPlanned || minutes >= config.countsFromMinutes }
}
