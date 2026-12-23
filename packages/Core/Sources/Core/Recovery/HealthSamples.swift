import Foundation

/// What recorded a sample.
public struct SampleSource: Hashable, Sendable {
    /// The source's bundle ID. Never its name, which often has the owner's first name in it.
    public let id: String
    public let isWatch: Bool

    /// Tell a watch by the sample's device or product type, not by the source's name.
    public init(id: String, isWatch: Bool) {
        self.id = id
        self.isWatch = isWatch
    }
}

public enum SleepStage: Hashable, Sendable {
    case inBed, awake, core, deep, rem, unspecified

    /// In Bed overlaps the stages, so counting it would count time twice.
    public var isAsleep: Bool { self != .inBed && self != .awake }
}

public struct SleepSegment: Hashable, Sendable {
    public let source: SampleSource
    public let stage: SleepStage
    public let start: Date
    public let end: Date
    /// Where the sleeper was. Take it from the sample, or use the device's zone at the time.
    /// Using today's zone for old nights would move them to another date after a trip.
    public let timeZone: TimeZone

    public init(source: SampleSource, stage: SleepStage, start: Date, end: Date, timeZone: TimeZone) {
        self.source = source
        self.stage = stage
        self.start = start
        self.end = end
        self.timeZone = timeZone
    }
}

/// One heart rate (beats a minute) or SDNN (milliseconds) sample.
public struct Reading: Hashable, Sendable {
    public let source: SampleSource
    public let time: Date
    public let value: Double

    public init(source: SampleSource, time: Date, value: Double) {
        self.source = source
        self.time = time
        self.value = value
    }
}

public struct Beat: Hashable, Sendable {
    /// Seconds since the start of the series.
    public let time: Double
    /// Beats were missed just before this one.
    public let afterGap: Bool

    public init(time: Double, afterGap: Bool = false) {
        self.time = time
        self.afterGap = afterGap
    }
}

public struct BeatSeries: Hashable, Sendable {
    public let source: SampleSource
    public let start: Date
    public let beats: [Beat]

    public init(source: SampleSource, start: Date, beats: [Beat]) {
        self.source = source
        self.start = start
        self.beats = beats
    }

    /// RMSSD in milliseconds, or `nil` if the series has too few clean beats.
    public func rmssd(_ config: RecoveryConfig = RecoveryConfig()) -> Double? {
        var squares: [Double] = []
        /// The last good interval, which the next one is checked against.
        var lastGood: Double?
        /// The interval just before this one, if it was good.
        var previous: Double?
        for (a, b) in zip(beats, beats.dropFirst()) {
            let interval = b.time - a.time
            guard !b.afterGap, config.beatInterval.contains(interval),
                lastGood.map({ abs(interval - $0) <= config.beatIntervalMaxChange * $0 }) ?? true
            else {
                previous = nil
                continue
            }
            if let previous { squares.append((interval - previous) * (interval - previous)) }
            previous = interval
            lastGood = interval
        }
        guard squares.count >= max(1, config.minBeatDifferences) else { return nil }
        let result = 1_000 * (squares.reduce(0, +) / Double(squares.count)).squareRoot()
        // Perfectly even beats are not a real reading, and the score needs a logarithm.
        return result > 0 ? result : nil
    }
}

extension RecoveryConfig {
    /// A watch first, then `sourceOrder`, then the rest by ID. Lowest wins.
    func rank(_ source: SampleSource) -> (Int, Int, String) {
        (source.isWatch ? 0 : 1, sourceOrder.firstIndex(of: source.id) ?? sourceOrder.count, source.id)
    }
}
