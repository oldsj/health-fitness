import Core
import Foundation

/// A place in a run: how long it has gone on without the pauses, and how far.
public struct RunMark: Hashable, Codable, Sendable {
    public var seconds: Double
    public var km: Double

    public init(seconds: Double, km: Double) {
        self.seconds = seconds
        self.km = km
    }

    public static let start = RunMark(seconds: 0, km: 0)

    /// Faster than this is a mistake of the GPS.
    static let fastestKmPerSecond = 0.008

    /// Kilometers a second since an earlier mark. `nil` when no runner could have done it.
    func speed(since earlier: RunMark) -> Double? {
        guard seconds > earlier.seconds, km >= earlier.km else { return nil }
        let speed = (km - earlier.km) / (seconds - earlier.seconds)
        return speed <= Self.fastestKmPerSecond ? speed : nil
    }

    /// On a straight line to a later mark, where that many seconds had passed.
    func mark(atSeconds wanted: Double, towards end: RunMark) -> RunMark {
        let share = end.seconds > seconds ? (wanted - seconds) / (end.seconds - seconds) : 1
        return RunMark(seconds: wanted, km: km + (end.km - km) * min(max(share, 0), 1))
    }

    /// On a straight line to a later mark, where that many kilometers were done.
    func mark(atKm wanted: Double, towards end: RunMark) -> RunMark {
        let share = end.km > km ? (wanted - km) / (end.km - km) : 1
        return RunMark(seconds: seconds + (end.seconds - seconds) * min(max(share, 0), 1), km: wanted)
    }
}

/// The measured distance, without the readings that can't be true.
struct MeasuredDistance: Sendable {
    /// The last reading that counts.
    private(set) var last: RunMark
    private var speed = 0.0
    /// An impossible reading. The next one shows whether the distance really is there now, as when the GPS
    /// comes back after a tunnel.
    private var doubtful: RunMark?

    init(from mark: RunMark) { last = mark }

    enum Change: Equatable {
        case none
        case moved
        /// The distance is right, but how fast it got there isn't.
        case jumped
    }

    mutating func take(_ mark: RunMark) -> Change {
        guard mark.seconds > last.seconds, mark != doubtful else { return .none }
        if let speed = mark.speed(since: last) {
            (last, self.speed, doubtful) = (mark, speed, nil)
            return .moved
        }
        if let doubtful, mark.km > last.km, let speed = mark.speed(since: doubtful) {
            (last, self.speed, self.doubtful) = (mark, speed, nil)
            return .jumped
        }
        doubtful = mark
        return .none
    }

    /// Between two readings the distance goes on as fast as just measured, for a few seconds.
    func estimate(atSeconds seconds: Double) -> Double {
        last.km + speed * min(max(seconds - last.seconds, 0), Self.longestGuess)
    }

    static let longestGuess = 5.0
}

/// A pace that doesn't jump about: the distance over the last 20 seconds.
struct PaceWindow: Sendable {
    static let seconds = 20.0
    static let fewestSeconds = 12.0
    static let fewestKm = 0.025
    /// It is shown to the nearest 5 seconds, and changes at most this often.
    static let shownFor = 3.0

    let unit: DistanceUnit
    private var marks: [RunMark] = []
    private var shown: (pace: Int?, since: Double) = (nil, -.infinity)

    init(unit: DistanceUnit) { self.unit = unit }

    mutating func add(_ mark: RunMark) { marks.append(mark) }

    mutating func startAgain(at mark: RunMark) { marks = [mark] }

    /// Seconds a kilometer. `nil` as long as there is too little to tell.
    mutating func pace(atSeconds now: Double) -> Double? {
        marks.removeAll { $0.seconds < now - Self.seconds }
        guard let first = marks.first, let last = marks.last,
            last.seconds - first.seconds >= Self.fewestSeconds, last.km - first.km >= Self.fewestKm
        else { return nil }
        return (last.seconds - first.seconds) / (last.km - first.km)
    }

    /// What the screen says, in seconds a kilometer or mile.
    mutating func shownPace(atSeconds now: Double) -> Int? {
        let pace = pace(atSeconds: now).map { unit.shownPace(secondsPerKm: $0) }
        if pace != shown.pace, now - shown.since >= Self.shownFor { shown = (pace, now) }
        return shown.pace
    }
}

extension DistanceUnit {
    public var km: Double { self == .km ? 1 : 1.609344 }

    /// Seconds a kilometer or mile, to the nearest 5.
    public func shownPace(secondsPerKm: Double) -> Int { Int((secondsPerKm * km / 5).rounded()) * 5 }
}
