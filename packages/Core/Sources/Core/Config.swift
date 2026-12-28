import Foundation

/// Every setting the rules use, with the defaults from the config table in
/// `docs/recommendation.md`. One value travels to the watch, so both devices decide alike.
public struct Config: Hashable, Codable, Sendable {
    /// Goes up by one each time a setting changes, so an old answer can be repeated.
    public var version = 1
    public var training = TrainingConfig()
    public var caution = CautionConfig()
    public var pain = PainConfig()
    public var recovery = RecoveryConfig()
    public var lifting = LiftConfig()
    public var plan = PlanConfig()
    public var race = RaceConfig()

    public init() {}

    /// Settings are added over time. One that the saved config doesn't have yet gets its default,
    /// and one that this version doesn't know is ignored. A value that can't be read is an error,
    /// because going on with the default could loosen a limit without a word. So is one that is
    /// looser than the rules allow (`looseSettings`).
    ///
    /// Lists are read as they were saved, so a new field in something in a list needs its own
    /// default there.
    public init(from decoder: any Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        version = try saved.decodeIfPresent(Int.self, forKey: .version) ?? version
        training = try saved.settings(.training, or: training)
        caution = try saved.settings(.caution, or: caution)
        pain = try saved.settings(.pain, or: pain)
        recovery = try saved.settings(.recovery, or: recovery)
        lifting = try saved.settings(.lifting, or: lifting)
        plan = try saved.settings(.plan, or: plan)
        race = try saved.settings(.race, or: race)
        guard looseSettings.isEmpty else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "Too loose: \(looseSettings.joined(separator: ", "))"))
        }
    }
}

extension KeyedDecodingContainer {
    /// What was saved, on top of the defaults.
    fileprivate func settings<Settings: Codable>(_ key: Key, or defaults: Settings) throws -> Settings {
        guard let saved = try decodeIfPresent(SavedValue.self, forKey: key) else { return defaults }
        let all = try JSONDecoder().decode(SavedValue.self, from: JSONEncoder().encode(defaults))
        return try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(all.replaced(by: saved)))
    }
}

/// Running load, the distance cap, spacing, breaks and races.
public struct TrainingConfig: Hashable, Codable, Sendable {
    /// `run_step`
    public var runStep = 0.10
    /// `run_step` when the user accepted the risk of a short build-up.
    public var runStepRiskAccepted = 0.20
    public var runCapFloorKm = 3.0
    /// `longest_run_asks_again_km`: whoever says that they ran further than this is asked once more, because
    /// 85 is soon typed for 8.5 and the cap follows from it.
    public var longestRunAsksAgainKm = 45.0
    /// `race_asks_above`: a run this many times as long as any other of its month may have been a race, so the
    /// app asks. Nobody trains in steps that big, and a race is run once.
    public var raceAsksAbove = 1.25
    /// `race_asks_from_km`: a shorter one isn't asked about. A 5K can come out a little short.
    public var raceAsksFromKm = 4.5
    /// Under this there is no usual week to take a share of.
    public var minUsualWeekKm = 1.0
    /// Two parts closer together than this are one run.
    public var joinRunsWithinMinutes = 15.0
    /// `acwr_high`
    public var acwrHigh = 1.5
    /// Below this usual week the ratio says nothing.
    public var acwrMinUsualKm = 8.0
    /// `load_min_usual`: the same for the load of all training. About an hour a week at effort 5.
    public var loadMinUsual = 300.0

    public var maxDaysInRow = 6
    /// A ride or another sport for longer than this is training, however easy. What the app offers on a day off is
    /// never longer.
    public var restRideMaxMinutes = 60.0
    /// `long_walk_min`: a walk for longer than this is training, however easy.
    public var longWalkMinutes = 90.0
    /// Easy effort goes up to here.
    public var easyEffort = 3.0
    public var longEffort = 4.0
    public var qualityEffort = 7.0
    public var liftEffort = 5.0
    /// Of another sport that nobody rated, only for the load.
    public var otherEffort = 5.0
    /// A session is hard from here, whatever kind it is.
    public var hardEffort = 7.0
    /// This many hard leg sets make a lift heavy on the legs.
    public var heavyLegSets = 4
    /// `minutes_per_set`: what one work set of a lift counts for in the load, with its rest.
    public var minutesPerSet = 3.0
    /// `unknown_lift_sets`: what a lift without known sets counts for, for someone without any lift that has them.
    public var unknownLiftSets = 15
    /// `lift_max_min`: a lift without known sets counts for at most this many minutes.
    public var liftMaxMinutes = 60.0
    /// A strength workout from another app counts from this length.
    public var otherAppLiftMinutes = 20.0
    /// A ride, a walk or a run that wasn't planned counts as one of the week's from this length. A shorter run counts
    /// only for the limits.
    public var countsFromMinutes = 15.0

    /// `start_runs_per_week`: the most runs in 7 days, with a day between them, for someone
    /// without a usual week.
    public var startRunsPerWeek = 3
    /// What is left of the old week after a break, shortest break first.
    public var breaks = [
        Break(daysOff: 7, share: 0.75), Break(daysOff: 14, share: 0.5),
        Break(daysOff: 28, share: 0.3, isRunWalk: true),
    ]
    /// Shortest race first. A distance in between takes the next one up.
    public var races = [
        RaceRecovery(km: 5, restDays: 1, easyUntilDay: 3), RaceRecovery(km: 10, restDays: 1, easyUntilDay: 5),
        RaceRecovery(km: 21.1, restDays: 3, easyUntilDay: 10),
        RaceRecovery(km: 42.2, restDays: 7, easyUntilDay: 21),
    ]

    public init() {}

    /// The minutes that so many work sets count for in the load.
    func liftMinutes(sets: Int) -> Double { minutesPerSet * Double(sets) }

    /// The same for a lift whose sets nobody knows.
    func unknownLiftMinutes(usualSets: Int?) -> Double {
        min(liftMaxMinutes, liftMinutes(sets: usualSets ?? unknownLiftSets))
    }

    func breakRule(daysOff: Int) -> Break? { breaks.last { $0.daysOff <= daysOff } }

    /// 5% over still counts as the distance, because a watch rarely measures exactly 10 km.
    func raceRecovery(km: Double) -> RaceRecovery? {
        races.first { km <= $0.km * 1.05 } ?? races.last
    }

    /// A week that isn't known is none, also if `minUsualWeekKm` is 0.
    func isUsualWeek(_ km: Double?) -> Bool { km.map { $0 >= minUsualWeekKm } ?? false }

    /// A share of an old week, but enough for one short run if the old week had that much. `nil`
    /// without an old week: a share of nothing would be a ban.
    func weekKm(_ share: Double, of old: Double?) -> Double? {
        guard let old, isUsualWeek(old) else { return nil }
        return max(old * share, min(old, runCapFloorKm))
    }

    public struct Break: Hashable, Codable, Sendable {
        public var daysOff: Int
        public var share: Double
        public var isRunWalk: Bool

        public init(daysOff: Int, share: Double, isRunWalk: Bool = false) {
            self.daysOff = daysOff
            self.share = share
            self.isRunWalk = isRunWalk
        }
    }

    public struct RaceRecovery: Hashable, Codable, Sendable {
        public var km: Double
        public var restDays: Int
        /// Easy only until this many days after the race, rest days included.
        public var easyUntilDay: Int

        public init(km: Double, restDays: Int, easyUntilDay: Int) {
            self.km = km
            self.restDays = restDays
            self.easyUntilDay = easyUntilDay
        }
    }
}

/// How many caution points make a day easy, or a rest day.
public struct CautionConfig: Hashable, Codable, Sendable {
    /// `caution_easy`
    public var easy = 2
    /// `caution_rest`
    public var rest = 4

    public init() {}
}

/// The pain rules. Changing one of these can let someone run on an injury.
public struct PainConfig: Hashable, Codable, Sendable {
    // Pain that is fine during a session, by tissue. A healing bone allows none.
    public var tendonMax = 4
    public var jointMax = 2
    public var muscleMax = 2
    public var boneEdgeMax = 3
    /// The most a doctor or physio can allow.
    public var ceiling = 5
    /// `stop`, whatever else is true.
    public var severe = 7
    /// Settled by morning. A healing bone has to be at 0.
    public var settledMax = 2

    // States
    /// `worse_days_to_stop`
    public var worseDaysToStop = 14
    /// `watch_days_to_stop`
    public var watchDaysToStop = 21
    /// How far a 7-day average has to fall to count as better. Less is noise.
    public var betterBy = 0.5
    /// The 7-day average of morning pain is up by this much on the week before: `worse`.
    public var averageUpToWorse = 1.0
    /// Up by more than this: no longer `managed`.
    public var averageUpToWatch = 0.5
    /// `settled_mornings`
    public var settledMornings = 2
    public var muscleStrainDays = 5
    public var managedAfterDays = 7
    /// Days with a check-in in the last 7, below which there is too little to tell.
    public var minCheckIns = 3
    public var resolvedAfterDays = 14
    public var resolvedMax = 1

    // An issue the user already had
    public var knownMinDays = 14
    /// Days with a run in each of the last 2 weeks.
    public var knownMinRuns = 2
    /// The same for lifts, for an arm or shoulder.
    public var knownMinLifts = 1
    public var knownHoldDays = 7

    // Visits
    public var reviewQuietDays = 28
    /// A quiet sign counts again when pain is this much above its level at the visit.
    public var reviewExtraPain = 2
    /// `managed_suggest_days`
    public var suggestVisitDays = 42
    /// Groin and deep hip pain that lasts longer than this should be looked at.
    public var deepHipSuggestDays = 7

    // Running
    /// `run_step` and `week_step` with an open issue.
    public var step = 0.05
    /// Growth back toward the old week after a stop of at least `timeOffDays`.
    public var returnStep = 0.20
    public var timeOffDays = 7
    public var watchShare = 0.8
    /// First run after `worse`: this share of the last one that felt fine. Never under the same
    /// share of `run_cap_floor_km`, or a few bad first runs would end at 0 km.
    public var afterWorseShare = 0.5
    /// Runs within limits before quality runs return.
    public var runsBeforeQuality = 3
    /// No speed or hills on a tendon above this.
    public var tendonQuietMax = 2
    public var jointMaxShareOfWeek = 0.4
    public var boneEdgeWeekShare = 0.5
    /// Bone edge and healing bone.
    public var boneReturnStep = 0.10
    /// `quality_after_days`. Also how long a healing bone is `managed` before it closes when there
    /// is no old week to come back to.
    public var boneEdgeQualityAfterDays = 21
    /// After a run over the limit, the next ones are this share of it.
    public var boneEdgeAfterOverShare = 0.8
    public var boneEdgeRunsAfterOver = 2
    public var boneStressWeekShare = 0.3
    /// No quality and no closing of the issue until the week is back to this share.
    public var boneStressQualityShare = 0.5

    /// How long an emergency sign can be taken back as a mis-tap.
    public var emergencyUndoMinutes = 10.0

    public init() {}
}
