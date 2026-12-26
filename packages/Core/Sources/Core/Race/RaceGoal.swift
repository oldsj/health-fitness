/// A race on a date, from 5K to a marathon. When the user changes their goal, change this one.
public struct RaceGoal: Hashable, Codable, Sendable {
    public var km: Double { didSet { if km != oldValue { riskAccepted = false } } }
    public var day: LocalDate { didSet { if day != oldValue { riskAccepted = false } } }
    /// The time to beat. `nil` is "just finish".
    public var targetSeconds: Int? { didSet { if targetSeconds != oldValue { riskAccepted = false } } }
    /// The day the build-up began: in this week, or on the next Monday from a Friday on. Lighter weeks
    /// are counted from there, so keep it when anything else about the goal changes.
    public var setOn: LocalDate
    /// The user saw the risk of too short a build-up and goes ahead. A change of the date, the distance
    /// or the aim takes it back, because it is another risk then.
    public var riskAccepted = false
    /// The week as the user changed it while this race is on. `nil` is their own week with what the
    /// race adds (`raceMix`).
    public var mix: Mix?

    public init(km: Double, day: LocalDate, targetSeconds: Int? = nil, setOn: LocalDate) {
        self.km = km
        self.day = day
        self.targetSeconds = targetSeconds
        self.setOn = setOn
    }

    var isTarget: Bool { targetSeconds != nil }

    /// Why there is no plan for this race. `nil` if there is one.
    public var refusal: String? {
        // A few meters over is still a marathon.
        km > 42.195 * 1.01 ? "The app plans for races up to a marathon." : nil
    }

    /// A run on race day that went about as far is the race, unless something says what else it was. With
    /// a warm-up of its own nobody else can tell, and it must not count as a long training run.
    public func marked(_ runs: [Run]) -> [Run] {
        let couldBe = runs.indices.filter { runs[$0].day == day && runs[$0].km >= 0.8 * km }
        guard !couldBe.contains(where: { runs[$0].kind == .race }),
            let race = couldBe.filter({ runs[$0].kind == nil })
                .min(by: { abs(runs[$0].km - km) < abs(runs[$1].km - km) })
        else { return runs }
        var runs = runs
        runs[race].kind = .race
        return runs
    }

    /// The Monday that the build-up starts on.
    var firstMonday: LocalDate { setOn.weekStart.adding(days: setOn.weekday <= 4 ? 0 : 7) }

    /// "10K", "half marathon", or "race" for any other distance.
    public var name: String {
        let known = [(5.0, "5K"), (10, "10K"), (21.0975, "half marathon"), (42.195, "marathon")]
        return known.first { abs($0.0 - km) < 0.01 * $0.0 }?.1 ?? "race"
    }

    /// The runs a race asks for. They count from the user's own mix, and an easy one becomes the long
    /// or the quality run. Added ones take the place of walks first, then of rides, and only then
    /// make the week fuller. Lifts stay.
    public func raceMix(_ own: Mix) -> Mix {
        if let mix { return mix.inRange }
        var mix = own.inRange
        let before = mix.runs
        let isShort = km <= 5
        if !isShort, mix.long == 0 {
            mix.long = 1
            if mix.easy > 0 { mix.easy -= 1 } else if mix.quality > 1 { mix.quality -= 1 }
        }
        if isTarget, mix.quality == 0 {
            mix.quality = 1
            if mix.easy > 0 { mix.easy -= 1 }
        }
        mix.easy += max(0, (isShort ? 2 : 3) - mix.runs)
        var added = mix.runs - before
        for kind in [WorkoutKind.walk, .ride] where added > 0 {
            let gone = min(added, mix[kind])
            mix[kind] -= gone
            added -= gone
        }
        return mix
    }
}

/// Whether there is enough time. The raw values are the ones that `Store` saves.
public enum RaceVerdict: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    /// A bone that may be injured, or another `stop`, is open. No advice about dates until it's cleared.
    case onHold = "on_hold"
    case tooTight = "too_tight"
    case thin
    case onTrack = "on_track"

    /// The better one is higher.
    public static func < (a: RaceVerdict, b: RaceVerdict) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// Why not all of a race's runs fit in a week.
public enum RoomLimit: Hashable, Codable, Sendable {
    /// Too few free days, or too little time on them.
    case freeDays
    /// Lifts have some of the free days for themselves.
    case lifts(days: Int, of: Int)
    /// `max_train_days`, with more free days than that.
    case trainingDays(Int)
}

/// One week on the way to a race.
public struct RaceWeek: Hashable, Codable, Sendable {
    /// `steady`: before the build-up starts, or without growth because of a sore spot. `recover`: easy
    /// runs only, after another race.
    public enum Phase: String, Hashable, Codable, Sendable {
        case steady, build, cutback, taper, race, recover
    }

    /// The Monday.
    public var start: LocalDate
    public var phase: Phase
    /// All running of the week but the race. 0 in a week that a sore spot takes away.
    public var weekKm: Double
    /// The longest run, whatever it is called. 0 in race week.
    public var longKm: Double
    /// The week's workouts, with a quality run only if it has one.
    public var mix: Mix
    /// What that quality run is. A second one is quick and relaxed.
    public var quality: QualitySession?
    /// The last quarter of the long run is at race pace, once there is a result to take it from.
    public var endsAtRacePace = false
}

/// The way to a race, from what is known today. Make it again when a week rolls over, two key
/// workouts were missed, 7 days went by without a run, a sore spot changed or the goal changed, and
/// speak up only when `verdict` is another one than before.
public struct RacePlan: Hashable, Codable, Sendable {
    public var goal: RaceGoal
    /// By normal steps, also when the user goes ahead with a short build-up.
    public var verdict: RaceVerdict
    /// Too tight, and the user accepted the risk: the label is "best effort".
    public var isBestEffort: Bool { goal.riskAccepted && verdict == .tooTight }
    /// This week through race week. Empty when the plan is on hold.
    public var weeks: [RaceWeek]
    /// The longest run and the biggest week before the taper.
    public var reached: RaceLevel
    public var least: RaceLevel
    public var good: RaceLevel
    /// Weeks there are, with this one and race week.
    public var weeksLeft: Int
    /// Sore spots that slow the build-up down or stop it.
    public var heldBackBy: [BodyArea]
    /// It can't have closed by race day, and until then it rules out a race.
    public var healingBone: BodyArea? = nil
    /// Days without a run that there is no time left to make up for.
    public var lateBreakDays: Int? = nil
    /// The runs a week that fit, how many of the race's don't, and why.
    public var runsAWeek: Int
    public var runsLeftOut: Int
    public var limit: RoomLimit?

    // Only from `racePlan(for:_:config:)`.
    /// Weeks it takes to reach `least` and `good`. `nil` if no number of weeks does: with few runs
    /// the week can't get that long.
    public var weeksForLeast: Int?
    public var weeksForGood: Int?
    /// The verdict with one more run a week, if that is a better one.
    public var withAnotherRun: RaceVerdict?
    /// The ways on when it is too tight, the best one first.
    public var offers: [RaceOffer] = []
    public var advice: [RaceAdvice] = []
    /// `nil` without a result from the last 84 days.
    public var prediction: RacePrediction?

    /// The race against the longest run before it. `nil` without one.
    public var ratio: Double? { reached.longKm > 0 ? goal.km / reached.longKm : nil }

    /// With the risk accepted: walking breaks for every long run and the race, from the first minutes
    /// on. The further the race is past the longest run, the more of them, and the most without one.
    public var walkBreaks: PlanConfig.RunWalk? {
        guard goal.riskAccepted else { return nil }
        let ratio = ratio ?? .infinity
        return ratio <= 1.5
            ? .init(run: 4, walk: 1) : ratio <= 2 ? .init(run: 2, walk: 1) : .init(run: 1, walk: 1)
    }
}
