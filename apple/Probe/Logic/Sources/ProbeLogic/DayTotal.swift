import Foundation

/// One day of one kind of data, added up in two ways. Sources are bundle IDs.
public struct DayTotal: Sendable {
    /// Our own sums of the samples.
    public var samples: [String: Double]
    /// What the statistics query says for each source.
    public var statistics: [String: Double]
    /// What the statistics query says for all sources together, with overlaps taken out.
    public var merged: Double?

    public init(samples: [String: Double], statistics: [String: Double], merged: Double?) {
        self.samples = samples
        self.statistics = statistics
        self.merged = merged
    }

    public enum Verdict: Sendable {
        /// Nothing to compare.
        case empty
        case match
        case differs
        /// There are samples, and the statistics query has nothing.
        case missing
    }

    public var verdict: Verdict {
        let real = samples.filter { $0.value > 0 }
        guard let most = real.values.max() else { return .empty }
        guard let merged, merged > 0 else { return .missing }
        let sourcesAgree = real.allSatisfy { source, sum in
            abs((statistics[source] ?? 0) - sum) <= max(sum * 0.01, 1)
        }
        // Overlaps can only take away, down to the biggest single source.
        let everything = real.values.reduce(0, +)
        let mergedFits = merged >= most * 0.99 - 1 && merged <= everything * 1.01 + 1
        return sourcesAgree && mergedFits ? .match : .differs
    }
}

/// The part of a sample's amount that falls inside a day. A sample that runs past midnight is
/// shared out by time, as the statistics query does.
public func amount(_ value: Double, of sample: DateInterval, in day: DateInterval) -> Double {
    guard sample.duration > 0 else {
        return sample.start >= day.start && sample.start < day.end ? value : 0
    }
    return value * (sample.intersection(with: day)?.duration ?? 0) / sample.duration
}
