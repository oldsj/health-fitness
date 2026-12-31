public enum SetRole: String, Hashable, Codable, Sendable {
    case warmup, work, top, backoff, ramp
}

/// Why the next weight is what it is.
public enum WeightReason: Hashable, Codable, Sendable {
    /// No weight yet: "Start light and add weight each set until it feels like 7 out of 10."
    case findStart
    /// Set by the user, by the import, or found in the last session.
    case start
    case stepUp(from: Weight)
    /// Same weight, one more rep per set.
    case moreReps
    /// The next weight is a big step, so a few extra reps come first.
    case extraReps(before: Weight)
    case sameAfterMiss(misses: Int)
    case cutAfterMisses(from: Weight)
    case sameAfterFewerSets
    /// The last set was rated 9.5 or 10.
    case sameAfterHardSet
    /// More successes are needed before a step.
    case sameUntilMoreSuccesses
    /// The user went lighter than planned, so the planned weight comes back. In all sets, or only in some: see
    /// `LiftTrack.LastTime.hadPlannedWeight`.
    case backToPlanned
    /// All done, but the gym has nothing heavier.
    case heaviestThereIs
}

/// One line of progression: the next weight of an exercise and what led to it.
/// Changed only by a recorded session or by the user setting a weight.
public struct LiftTrack: Hashable, Codable, Sendable {
    public struct LastTime: Hashable, Codable, Sendable {
        public var date: LocalDate
        /// Work sets that were done.
        public var sets: [LiftSetResult]

        /// At least one set had the weight that was planned for it, or more.
        public var hadPlannedWeight: Bool {
            sets.contains { set in
                guard let planned = set.planned, let lifted = set.lifted else { return false }
                return !lifted.isLighter(than: planned)
            }
        }
    }

    struct Cut: Hashable, Codable, Sendable {
        var from: Weight
        var date: LocalDate
    }

    /// The next weight, before anything today changes it. `nil` until one is found.
    public internal(set) var weight: Weight?
    /// Reps to aim for, set by set. Sets beyond the end aim for the bottom of the range.
    public internal(set) var aims: [Int] = []
    public internal(set) var misses = 0
    public internal(set) var reason: WeightReason
    /// The last session that was done and judged. Skips, light days and pain don't touch it.
    public internal(set) var last: LastTime?
    /// Any session with a set done, light days included. Gaps count from here.
    public internal(set) var lastTrained: LocalDate?
    /// Points the back-off drop has grown after repeated back-off misses.
    public internal(set) var extraBackoffDrop = 0
    /// The weight to return to after a gap, in double steps.
    public internal(set) var returnTo: Weight?

    /// Weight of the last judged session, until the user sets another.
    var lastWeight: Weight?
    var sessions = 0
    var doubleNextStep = false
    var successes = 0
    var repeatedAfterHardSet = false
    var lighterInARow = 0
    var fewerInARow = 0
    var skipsInARow = 0
    var bestReps: Int?
    var sessionsWithoutMoreReps = 0
    var lastCut: Cut?
    var backoffMissesInARow = 0
    var cleanBackoffsInARow = 0
    /// Its last session is from another app's log, and the user has said nothing about it here. `nil` for no.
    var isFromElsewhere: Bool?

    public init(weight: Weight? = nil) {
        self.weight = weight
        reason = weight == nil ? .findStart : .start
    }

    /// From a session in another app's log, whatever was known before it. That log doesn't say what was planned,
    /// so nothing in it was made or missed. The heaviest weight of that day is the next one, until the user says
    /// something else.
    public init(imported sets: [LiftSetResult], on day: LocalDate) {
        let done = sets.filter { $0.role != .warmup && $0.reps ?? 0 > 0 }
        self.init(weight: done.compactMap(\.lifted).max { $0.isLighter(than: $1) })
        (last, lastTrained, lastWeight) = (LastTime(date: day, sets: done), day, weight)
        // Not a new exercise for this user, so an easy first session here doesn't make a step of two.
        sessions = 2
        isFromElsewhere = true
    }

    /// The user picks the next weight between workouts. History stays.
    ///
    /// - Parameter day: When they did. After an import the gap counts from here: they know how long ago the last
    ///   session was, and this is the weight that they want to go on with.
    public mutating func set(_ weight: Weight, on day: LocalDate? = nil) {
        if isFromElsewhere == true, let day { lastTrained = day }
        isFromElsewhere = nil
        moveTo(weight, because: .start)
        misses = 0
        returnTo = nil
        lastWeight = nil
        lighterInARow = 0
    }

    /// The user accepts the offer to go back to the normal drop.
    public mutating func resetBackoffDrop() {
        extraBackoffDrop = 0
        cleanBackoffsInARow = 0
    }

    mutating func moveTo(_ weight: Weight, because reason: WeightReason) {
        self.weight = weight
        self.reason = reason
        aims = []
        successes = 0
        repeatedAfterHardSet = false
        bestReps = nil
        sessionsWithoutMoreReps = 0
    }

    /// The most that every set of the last session had. A sore spot allows no more, even if one set was heavier.
    var lastInEverySet: Weight? {
        switch reason {
        case .backToPlanned, .sameAfterFewerSets:
            guard let lastWeight, let last else { return lastWeight }
            return last.sets.filter { $0.role == .work }.compactMap(\.lifted)
                .reduce(lastWeight) { $0.lighter(of: $1) }
        default: return lastWeight
        }
    }

    /// The track as it stands on `day`, with the cut for a long gap. Starts from what
    /// was last lifted, not from an increase that was never tried.
    func afterGap(on day: LocalDate, loads: LoadableWeights, config: LiftConfig) -> (
        LiftTrack, LiftConfig.GapCut?
    ) {
        guard let weight, let lastTrained,
            let gap = config.gaps.last(where: { day.days(since: lastTrained) >= $0.days })
        else { return (self, nil) }
        var track = self
        let old = weight.lighter(of: lastWeight)
        if let lighter = loads.cut(old, percent: gap.percent), lighter.isLighter(than: old) {
            track.moveTo(lighter, because: reason)
            if returnTo.map({ $0.isLighter(than: old) }) ?? true { track.returnTo = old }
        }
        track.misses = 0
        track.lighterInARow = 0
        if gap.startsOver {
            track.sessions = 0
            track.doubleNextStep = false
        }
        return (track, gap)
    }
}
