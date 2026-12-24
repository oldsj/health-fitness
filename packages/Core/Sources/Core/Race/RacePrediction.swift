import Foundation

/// A result to predict from: a race, a typed time, or the best stretch inside a run.
public struct BestResult: Hashable, Codable, Sendable {
    public var day: LocalDate
    public var km: Double
    public var seconds: Double

    public init(day: LocalDate, km: Double, seconds: Double) {
        self.day = day
        self.km = km
        self.seconds = seconds
    }

    /// The same effort over another distance: time × (distance ratio)^1.06 up to a half marathon, and
    /// ^1.12 from there, where the usual formula is too hopeful for about half of runners.
    public func seconds(over other: Double) -> Double {
        let half = 21.0975
        // How long a distance takes, against a half.
        func share(_ km: Double) -> Double { pow(km / half, km <= half ? 1.06 : 1.12) }
        return seconds * share(other) / share(km)
    }
}

/// What the user can expect on race day. Blocks nothing.
public struct RacePrediction: Hashable, Codable, Sendable {
    public var seconds: Int
    /// The target is faster than that.
    public var isStretch: Bool
    /// What it was worked out from.
    public var result: BestResult
}

extension RacePlanner {
    /// From the best result of the last 84 days, with a little for each build week still to come.
    func prediction(from results: [BestResult]) -> RacePrediction? {
        let recent = results.filter {
            $0.km > 0 && $0.seconds > 0 && (0..<config.race.predictDays).contains(day.days(since: $0.day))
        }
        guard let best = recent.min(by: { $0.seconds(over: goal.km) < $1.seconds(over: goal.km) }) else {
            return nil
        }
        let gain = min(
            config.race.targetGainMost, config.race.targetGainPerWeek * Double(calendar.builds))
        // Up, so that nobody is promised a second too much.
        let seconds = Int((best.seconds(over: goal.km) * (1 - gain)).rounded(.up))
        return RacePrediction(
            seconds: seconds, isStretch: goal.targetSeconds.map { $0 < seconds } ?? false, result: best)
    }
}
