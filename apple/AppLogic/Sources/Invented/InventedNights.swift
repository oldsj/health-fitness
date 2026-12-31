import AppLogic
import Core
import Foundation

/// Invented nights, for the test copy and the tests. Nothing here comes from anyone's sleep.
public struct InventedNights: NightSource {
    /// What last night was like. The nights before it are always the same.
    public enum LastNight: String, CaseIterable, Sendable {
        case usual, short, poor
        /// Not in Health yet.
        case missing
        /// The battery of the watch ran out, and the phone has the whole night.
        case batteryRanOut
        /// Sleep is there, and the readings of the heart aren't yet.
        case withoutHeart
    }

    let person: InventedHealth.Person
    let lastNight: LastNight
    let days: Int
    let now: Date
    let calendar: Calendar

    static let watch = SampleSource(id: "com.example.watch", isWatch: true)
    static let phone = SampleSource(id: "com.example.phone", isWatch: false)

    public init(
        _ person: InventedHealth.Person, lastNight: LastNight = .usual, days: Int = 90, now: Date,
        calendar: Calendar
    ) {
        self.person = person
        self.days = days
        self.lastNight = lastNight
        self.now = now
        self.calendar = calendar
    }

    /// One whole night. The lifter wears no watch.
    public struct Night: Sendable {
        public var sleep: [SleepSegment] = []
        public var beats: [BeatSeries] = []
        public var sdnn: [Reading] = []
        public var heartRate: [Reading] = []
    }

    /// The night that ended this many days ago. What it holds depends on its date.
    public func night(_ ago: Int) -> Night {
        let nights =
            switch person {
            case .nothing: 0
            case .newRunner: 9
            case .little: 5
            default: days
            }
        let kind = ago == 0 ? lastNight : .usual
        guard ago < nights, kind != .missing else { return Night() }
        let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -ago, to: now)!)
        let day = Int(midnight.addingTimeInterval(12 * 3_600).timeIntervalSinceReferenceDate / 86_400)
        /// From -1 to 1, the same for the same day.
        func vary(_ step: Int) -> Double { Double((day * step) % 11 - 5) / 5 }

        var hours = 7.4 + 0.5 * vary(3)
        var (heartRate, beatChange) = (52 + 1.5 * vary(5), 46 + 7 * vary(7))
        switch kind {
        case .short: hours = 5.1
        case .poor: (hours, heartRate, beatChange) = (5.6, 59, 29)
        default: break
        }
        let end = midnight.addingTimeInterval((6.6 + 0.4 * vary(2)) * 3_600)
        guard end <= now else { return Night() }
        let start = end.addingTimeInterval(-(hours + 0.3) * 3_600)

        var night = Night()
        func sleep(_ source: SampleSource, _ stage: SleepStage, _ from: Date, _ to: Date) {
            night.sleep.append(
                SleepSegment(source: source, stage: stage, start: from, end: to, timeZone: calendar.timeZone))
        }
        guard person != .lifter else {
            sleep(Self.phone, .inBed, start.addingTimeInterval(-1_200), end)
            sleep(Self.phone, .unspecified, start, end)
            return night
        }
        // A wake-up of 18 minutes in the middle.
        let wake = start.addingTimeInterval(hours * 1_800)
        let watchEnd = kind == .batteryRanOut ? wake : end
        let stages: [SleepStage] = [.core, .deep, .core, .rem]
        for (from, to) in [(start, wake), (wake.addingTimeInterval(1_080), end)] where from < watchEnd {
            let step = to.timeIntervalSince(from) / 4
            for (index, stage) in stages.enumerated() {
                let begin = from.addingTimeInterval(Double(index) * step)
                sleep(Self.watch, stage, begin, begin.addingTimeInterval(step))
            }
        }
        if kind == .batteryRanOut { sleep(Self.phone, .unspecified, start, end) }
        guard kind != .withoutHeart else { return night }
        for time in stride(from: 300.0, to: watchEnd.timeIntervalSince(start), by: 300) {
            let at = start.addingTimeInterval(time)
            let wave = 2 * sin(time / 2_400)
            night.heartRate.append(Reading(source: Self.watch, time: at, value: heartRate + wave))
            guard Int(time) % 5_400 == 0 else { continue }
            // Two intervals by turns, so RMSSD is just how much they differ.
            var (beat, beats) = (0.0, [Beat(time: 0)])
            for index in 0..<50 {
                beat += 60 / heartRate + (index % 2 == 0 ? beatChange : 0) / 1_000
                beats.append(Beat(time: beat))
            }
            night.beats.append(BeatSeries(source: Self.watch, start: at, beats: beats))
            night.sdnn.append(Reading(source: Self.watch, time: at, value: beatChange * 1.2))
        }
        return night
    }

    /// Of the nights that touch this time.
    private func nights(from: Date, to: Date) -> [Night] {
        let first = max(0, Int(now.timeIntervalSince(to) / 86_400) - 1)
        let last = max(first, Int(now.timeIntervalSince(from) / 86_400) + 1)
        return (first...last).map(night)
    }

    public func sleep(from: Date, to: Date) -> [SleepSegment] {
        nights(from: from, to: to).flatMap(\.sleep).filter { $0.start < to && $0.end > from }
    }
    public func beats(during night: DateInterval) -> [BeatSeries] {
        nights(from: night.start, to: night.end).flatMap(\.beats)
    }
    public func sdnn(during night: DateInterval) -> [Reading] {
        nights(from: night.start, to: night.end).flatMap(\.sdnn)
    }
    public func heartRate(during night: DateInterval) -> [Reading] {
        nights(from: night.start, to: night.end).flatMap(\.heartRate)
    }
    public func readings(from: Date, to: Date) -> [NightReading] { Self.readings(nights(from: from, to: to)) }
    public static func readings(_ nights: [Night]) -> [NightReading] {
        nights.flatMap { night in
            night.beats.map { NightReading(id: "beats \($0.start)", start: $0.start, end: $0.start + 60) }
                + night.sdnn.map { NightReading(id: "sdnn \($0.time)", start: $0.time, end: $0.time + 60) }
        }
    }
    /// Only last night can become another one.
    public func bookmark(from: Date) -> Data {
        let last = night(0)
        return Data("\(last.sleep.count) \(last.beats.count) \(last.beats.first?.beats.last?.time ?? 0)".utf8)
    }
    public func changes(since bookmark: Data, from: Date) -> NightChanges {
        let new = self.bookmark(from: from)
        return NightChanges(
            added: new == bookmark ? nil : night(0).sleep.first?.start, hasDeleted: false, bookmark: new)
    }
    public func sharedFrom() -> Date? { nil }
    public func oldest() -> Date? {
        (0..<days).reversed().lazy.compactMap { night($0).sleep.first?.start }.first
    }
}
