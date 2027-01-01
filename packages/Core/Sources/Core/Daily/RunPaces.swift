import Foundation

/// A result that the paces of hard sessions may follow from: a race, a typed time, or the best stretch
/// inside a run. See "Paces from your own runs" in `docs/running.md`.
public struct BestResult: Hashable, Codable, Sendable {
    public var day: LocalDate
    public var km: Double
    public var seconds: Double

    public init(day: LocalDate, km: Double, seconds: Double) {
        self.day = day
        self.km = km
        self.seconds = seconds
    }

    static let countsForDays = 84
    /// From a mile to 16 km. Shorter or longer ones say too little about these paces.
    private static let distances = 1.6...16.1
    /// time × (distance ratio)^1.06, as for a race.
    private static let exponent = 1.06

    /// The best for its distance of the last 84 days. `nil` without one.
    static func best(of results: [BestResult], on day: LocalDate) -> BestResult? {
        results.filter { $0.counts(on: day) }.min { ($0.pace5K, $1.day) < ($1.pace5K, $0.day) }
    }

    /// No faster than anyone can run. If not, it was typed or measured wrong. Holds for any distance.
    var isPossible: Bool { km > 0 && seconds >= RecordConfig().fastestPace * km }

    /// Whether these paces may follow from it on `day`.
    func counts(on day: LocalDate) -> Bool {
        (0..<Self.countsForDays).contains(day.days(since: self.day)) && Self.distances.contains(km)
            && isPossible
    }

    /// The predicted 5K pace, in seconds a km.
    fileprivate var pace5K: Double { seconds * pow(5 / km, Self.exponent) / 5 }
    /// The pace that could be held for one hour, in seconds a km.
    fileprivate var paceHour: Double { 3600 / (km * pow(3600 / seconds, 1 / Self.exponent)) }
}

extension DayLog {
    /// What to hold the hard parts of a session to: a range of pace once there is one to trust, and
    /// until then how it feels.
    func target(
        for kind: HardSession, on day: LocalDate, feelBefore: LocalDate?, config: Config
    ) -> RunDetails.Step.Target {
        guard kind != .quick, kind != .steady, let pace = hardPace(for: kind, on: day),
            !goesByFeel(on: day, before: feelBefore, config.training),
            (hardRuns ?? []).count(where: { $0.kind == kind && $0.day < day }) >= Self.firstByFeel
        else { return .feel }
        return .range(from: pace, config.plan.unit)
    }

    /// How fast the hard parts are likely to be, in seconds a km, whether or not it is shown. `nil`
    /// without a result.
    public func hardPace(for kind: HardSession?, on day: LocalDate) -> Double? {
        guard let best, best.counts(on: day) else { return nil }
        return (kind == .threshold || kind == .steady ? best.paceHour : best.pace5K)
            * correction(since: best.day, before: day)
    }

    /// The first ones of each kind have no pace.
    private static let firstByFeel = 2
    /// Nor has any in the first two weeks after a break or a sore spot.
    static let feelDaysAfterBreak = 14

    func goesByFeel(on day: LocalDate, before feelBefore: LocalDate?, _ config: TrainingConfig) -> Bool {
        feelBefore.map { day < $0 } ?? false
            || runBreak(on: day, config: config) != nil
            || weekAfterBreak(on: day, config: config).map {
                day.days(since: $0.first) < Self.feelDaysAfterBreak
            } ?? false
    }

    /// 1% faster after two sessions in a row on target, at most once a week. 2% slower at once after
    /// one that was too hard. All paces come from one result, so they move together, and a new result
    /// starts again.
    func correction(since result: LocalDate, before day: LocalDate) -> Double {
        var factor = 1.0
        var inRow = 0
        var lastFaster: LocalDate?
        for run in hardRuns ?? [] where result < run.day && run.day < day {
            switch run.result {
            case nil: continue
            case .between: inRow = 0
            case .tooHard:
                factor *= 1.02
                inRow = 0
            case .onTarget:
                inRow += 1
                if inRow >= 2, lastFaster.map({ run.day.days(since: $0) >= 7 }) ?? true {
                    factor *= 0.99
                    inRow = 0
                    lastFaster = run.day
                }
            }
        }
        return factor
    }
}

extension RunDetails.Step.Target {
    /// From `pace`, in seconds a km, to 4% slower. To the nearest 5 seconds in the user's unit, as it is
    /// shown.
    static func range(from pace: Double, _ unit: DistanceUnit) -> Self {
        let unitKm = unit == .km ? 1 : 1.609344
        func shown(_ pace: Double) -> Int { Int(((pace * unitKm / 5).rounded() * 5 / unitKm).rounded()) }
        return .pace(fastest: shown(pace), slowest: shown(pace * 1.04))
    }
}
