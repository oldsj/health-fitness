import Foundation

/// One mile or kilometer, or what was left over at the end.
public struct Split: Hashable, Codable, Sendable {
    public var km: Double
    /// Without pauses.
    public var seconds: Double

    public init(km: Double, seconds: Double) {
        self.km = km
        self.seconds = seconds
    }
}

/// Each whole mile or kilometer. A split ends on the straight line between the two readings around it.
public struct Splits: Hashable, Codable, Sendable {
    /// The length of a whole one.
    public let each: Double
    public private(set) var done: [Split] = []

    public init(each: Double) { self.each = each }

    /// Where the last one ended.
    private var end: RunMark {
        RunMark(seconds: done.reduce(0) { $0 + $1.seconds }, km: Double(done.count) * each)
    }

    mutating func add(_ split: Split) { done.append(split) }

    /// The splits that end between two readings.
    func ending(from: RunMark, to: RunMark) -> [Split] {
        var found: [Split] = []
        var end = end
        // The nudge keeps 5 km from being 4 splits because it was measured as 4.9999999999.
        while end.km + each <= to.km + 1e-9 {
            let next = from.mark(atKm: end.km + each, towards: to)
            found.append(Split(km: each, seconds: next.seconds - end.seconds))
            end = next
        }
        return found
    }

    /// With the last piece, unless it is shorter than 10 m.
    func all(to last: RunMark) -> [Split] {
        let piece = Split(km: last.km - end.km, seconds: last.seconds - end.seconds)
        return piece.km >= 0.01 ? done + [piece] : done
    }
}

extension Splits {
    /// Apply the watch's distance filter and interpolation to readings from a finished workout.
    public static func measured(each: Double, marks: [RunMark]) -> [Split] {
        guard each > 0 else { return [] }
        var distance = MeasuredDistance(from: .start)
        var splits = Splits(each: each)
        for mark in marks {
            let previous = distance.last
            guard distance.take(mark) != .none else { continue }
            splits.done += splits.ending(from: previous, to: mark)
        }
        return splits.all(to: distance.last)
    }
}
