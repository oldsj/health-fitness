/// "Goals and the race plan" in `docs/recommendation.md`: what a race needs, how the weeks before
/// it grow, and what an injury does to them.
public struct RaceConfig: Hashable, Codable, Sendable {
    /// Shortest race first. In between, by distance.
    public var needs = [
        Need(km: 5, finish: .init(4, 8, good: 5, 12), target: .init(6, 15, good: 10, 30)),
        Need(km: 10, finish: .init(7.5, 15, good: 9, 20), target: .init(10, 20, good: 14, 35)),
        Need(km: 21.0975, finish: .init(15, 25, good: 18, 32), target: .init(18, 32, good: 21, 45)),
        Need(km: 42.195, finish: .init(25, 40, good: 29, 50), target: .init(29, 50, good: 32, 65)),
    ]
    /// Shares of the biggest week, race week last. A distance in between takes the next one up.
    public var tapers = [
        Taper(km: 5, shares: [0.7]), Taper(km: 10, shares: [0.6]), Taper(km: 21.0975, shares: [0.7, 0.45]),
        Taper(km: 42.195, shares: [0.8, 0.6, 0.4]),
    ]

    /// `cutback_every`, and with an injury in the last `injuredWeeks` weeks.
    public var cutbackEvery = 4
    public var cutbackEveryInjured = 3
    public var injuredWeeks = 8
    public var cutbackWeekShare = 0.75
    public var cutbackLongShare = 0.7

    /// What is left of the usual week in the easy weeks after another race.
    public var recoverWeekShare = 0.75

    /// Build weeks without a quality run for someone who only wants to finish.
    public var finishQualityAfterWeeks = 4
    /// A break of this many days in the taper, or right before it, is too long to make up for.
    public var lateBreakDays = 14
    /// The last build weeks have the late sessions, and race pace.
    public var lateWeeks = 4
    // A second quality run a week takes this much.
    public var secondQualityRuns = 4
    public var secondQualityWeekKm = 30.0

    // An open injury in the forecast.
    /// Weeks without a run in `worse`, and what is left of the old week after them.
    public var worseHoldWeeks = 2
    public var worseShare = 0.6
    public var strainShare = 0.5
    /// Weeks without a quality run for a bone edge.
    public var boneEdgeEasyWeeks = 4

    /// `race_ratio_advise`: the race against the longest run before it, from which the app advises
    /// not to start.
    public var ratioAdviseHalf = 2.0
    public var ratioAdviseShorter = 3.0

    /// `target_gain`: how much faster each build week makes, and all of them at most.
    public var targetGainPerWeek = 0.003
    public var targetGainMost = 0.05
    /// How old a best effort may be to predict from.
    public var predictDays = 84

    public init() {}

    /// The longest run and the biggest week to reach before the taper.
    public struct Need: Hashable, Codable, Sendable {
        public var km: Double
        public var finish: Range
        public var target: Range

        public init(km: Double, finish: Range, target: Range) {
            self.km = km
            self.finish = finish
            self.target = target
        }

        public struct Range: Hashable, Codable, Sendable {
            public var least: RaceLevel
            public var good: RaceLevel

            public init(_ long: Double, _ week: Double, good goodLong: Double, _ goodWeek: Double) {
                least = RaceLevel(longKm: long, weekKm: week)
                good = RaceLevel(longKm: goodLong, weekKm: goodWeek)
            }

            func mixed(with other: Range, _ share: Double) -> Range {
                func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
                return Range(
                    mix(least.longKm, other.least.longKm), mix(least.weekKm, other.least.weekKm),
                    good: mix(good.longKm, other.good.longKm), mix(good.weekKm, other.good.weekKm))
            }
        }
    }

    public struct Taper: Hashable, Codable, Sendable {
        public var km: Double
        public var shares: [Double]

        public init(km: Double, shares: [Double]) {
            self.km = km
            self.shares = shares
        }
    }

    func need(km: Double, isTarget: Bool) -> Need.Range {
        func range(_ need: Need) -> Need.Range { isTarget ? need.target : need.finish }
        guard let after = needs.firstIndex(where: { km <= $0.km }) else {
            return range(needs[needs.count - 1])
        }
        guard after > 0 else { return range(needs[0]) }
        let (a, b) = (needs[after - 1], needs[after])
        return range(a).mixed(with: range(b), (km - a.km) / (b.km - a.km))
    }

    /// 5% over still counts as the distance, as for the days after a race.
    func taper(km: Double) -> [Double] {
        (tapers.first { km <= $0.km * 1.05 } ?? tapers[tapers.count - 1]).shares
    }

    /// The settings that would let a build-up go faster, or call a race safer, than the rules do.
    var looseSettings: [String] {
        let normal = RaceConfig()
        var loose: [String] = []
        // Written so that NaN is refused too.
        func check(_ name: String, _ isFine: Bool) { if !isFine { loose.append(name) } }
        guard !needs.isEmpty, tapers.allSatisfy({ !$0.shares.isEmpty }), !tapers.isEmpty else {
            return ["needs, tapers"]
        }
        let races = (12...180).map { Double($0) / 4 }
        check(
            "needs",
            races.allSatisfy { km in
                [false, true].allSatisfy { isTarget in
                    let (mine, theirs) = (
                        need(km: km, isTarget: isTarget), normal.need(km: km, isTarget: isTarget)
                    )
                    return mine.least.reaches(theirs.least) && mine.good.reaches(theirs.good)
                }
            })
        check(
            "tapers",
            races.allSatisfy { km in
                let (mine, theirs) = (taper(km: km), normal.taper(km: km))
                // Counted back from race week.
                return mine.count >= theirs.count
                    && zip(mine.reversed(), theirs.reversed()).allSatisfy { $0 <= $1 }
            })
        check("cutbackEvery", (2...normal.cutbackEvery).contains(cutbackEvery))
        check("cutbackEveryInjured", (2...normal.cutbackEveryInjured).contains(cutbackEveryInjured))
        check("injuredWeeks", injuredWeeks >= normal.injuredWeeks)
        check("cutbackWeekShare", cutbackWeekShare <= normal.cutbackWeekShare)
        check("cutbackLongShare", cutbackLongShare <= normal.cutbackLongShare)
        check("recoverWeekShare", recoverWeekShare <= normal.recoverWeekShare)
        check("finishQualityAfterWeeks", finishQualityAfterWeeks >= normal.finishQualityAfterWeeks)
        check("lateBreakDays", (1...normal.lateBreakDays).contains(lateBreakDays))
        check("lateWeeks", (0...normal.lateWeeks).contains(lateWeeks))
        check("secondQualityRuns", secondQualityRuns >= normal.secondQualityRuns)
        check("secondQualityWeekKm", secondQualityWeekKm >= normal.secondQualityWeekKm)
        check("worseHoldWeeks", worseHoldWeeks >= normal.worseHoldWeeks)
        check("worseShare", worseShare <= normal.worseShare)
        check("strainShare", strainShare <= normal.strainShare)
        check("boneEdgeEasyWeeks", boneEdgeEasyWeeks >= normal.boneEdgeEasyWeeks)
        check("ratioAdviseHalf", ratioAdviseHalf <= normal.ratioAdviseHalf)
        check("ratioAdviseShorter", ratioAdviseShorter <= normal.ratioAdviseShorter)
        check("targetGainPerWeek", targetGainPerWeek <= normal.targetGainPerWeek)
        check("targetGainMost", targetGainMost <= normal.targetGainMost)
        check("predictDays", predictDays <= normal.predictDays)
        return loose
    }

    /// The race is far longer than the training before it: the app advises not to start.
    public func isFar(km: Double, longestKm: Double) -> Bool {
        longestKm <= 0 || km / longestKm > ratioAdvise(km: km)
    }

    func ratioAdvise(km: Double) -> Double { km >= 21 ? ratioAdviseHalf : ratioAdviseShorter }
}

/// A longest run with the week around it.
public struct RaceLevel: Hashable, Codable, Sendable {
    public var longKm: Double
    public var weekKm: Double

    public init(longKm: Double, weekKm: Double) {
        self.longKm = longKm
        self.weekKm = weekKm
    }

    func reaches(_ need: RaceLevel) -> Bool {
        longKm >= need.longKm - 1e-6 && weekKm >= need.weekKm - 1e-6
    }

    func scaled(_ share: Double) -> RaceLevel {
        RaceLevel(longKm: longKm * share, weekKm: weekKm * share)
    }

    /// The lower of each.
    func capped(by other: RaceLevel) -> RaceLevel {
        RaceLevel(longKm: min(longKm, other.longKm), weekKm: min(weekKm, other.weekKm))
    }

    func raised(to other: RaceLevel) -> RaceLevel {
        RaceLevel(longKm: max(longKm, other.longKm), weekKm: max(weekKm, other.weekKm))
    }
}
