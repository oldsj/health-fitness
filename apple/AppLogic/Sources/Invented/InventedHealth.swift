import AppLogic
import Foundation

/// Invented workouts, for the test copy and the tests. Nothing here comes from anyone's training.
public struct InventedHealth: HealthSource {
    public enum Person: String, CaseIterable, Sendable {
        /// Runs three times a week and lifts twice. Some runs are there twice, and some were races.
        case runner
        /// Lifts, rides and walks. Never runs.
        case lifter
        /// Trains on six days a week, on one of them twice. Never on Sunday.
        case busy
        /// Shares only the last 30 days, with a few runs in them.
        case newRunner
        /// The first workout was a week ago, and there are only a few nights.
        case little
        case nothing
    }

    /// So many days ago they ran a half marathon, and nothing says that it was a race.
    public var raceAgo: Int?
    let person: Person
    let days: Int
    let now: Date
    let calendar: Calendar

    /// - Parameter days: How many days there are, with today.
    public init(_ person: Person, days: Int = 90, now: Date, calendar: Calendar) {
        self.person = person
        self.days = days
        self.now = now
        self.calendar = calendar
    }

    /// Up to yesterday. What a day holds depends on its date, so it's the same whenever it is read.
    public var all: [HealthWorkout] {
        (1..<days).flatMap { ago in workouts(on: calendar.date(byAdding: .day, value: -ago, to: now)!, ago) }
    }

    private func workouts(on date: Date, _ ago: Int) -> [HealthWorkout] {
        let midnight = calendar.startOfDay(for: date)
        let day = Int(midnight.addingTimeInterval(12 * 3_600).timeIntervalSinceReferenceDate / 86_400)
        func workout(
            _ kind: HealthWorkout.Kind, hour: Int, minutes: Double, km: Double? = nil,
            effort: Double? = nil, source: String = "com.apple.health", copy: Int = 0
        ) -> HealthWorkout {
            let start = calendar.date(bySettingHour: hour, minute: 10 + copy, second: 0, of: midnight)!
            let id = String(format: "0c0c0c0c-0000-4000-8000-%08d%02d%02d", day, hour, copy)
            return HealthWorkout(
                id: UUID(uuidString: id)!, kind: kind, start: start,
                end: start.addingTimeInterval(minutes * 60), timeZone: calendar.timeZone, source: source,
                isIndoor: kind == .lift, km: km, activeMinutes: minutes - 1,
                averageHeartRate: kind == .lift ? 112 : 141, effort: effort)
        }
        if ago == raceAgo { return [workout(.run, hour: 9, minutes: 118, km: 21.1)] }
        switch (person, day % 7) {
        case (.newRunner, 3) where ago < 30, (.newRunner, 6) where ago < 30:
            return [workout(.run, hour: 7, minutes: 24, km: 3.2, effort: 4)]
        // By how long ago it was, so there is always something.
        case (.little, _) where ago == 7 || ago == 2:
            return [workout(.run, hour: 7, minutes: 22, km: 2.8, effort: 4)]
        case (.little, _) where ago == 4:
            return [workout(.lift, hour: 18, minutes: 35, source: "com.example.lifts")]
        case (.runner, 1):
            let km = 8 + Double(day / 7 % 6) / 2
            return [workout(.run, hour: 8, minutes: km * 6.4, km: km, effort: 4)]
        case (.runner, 3):
            let run = workout(.run, hour: 7, minutes: 41, km: 6.6, effort: 3)
            // Now and then a second app saves the same run, a minute later.
            let copy = workout(.run, hour: 7, minutes: 40, km: 6.7, source: "com.example.runs", copy: 1)
            return day % 28 == 3 ? [run, copy] : [run]
        case (.runner, 5) where day % 35 == 12:
            return [workout(.run, hour: 9, minutes: 49, km: 10.1, effort: 9)]
        case (.runner, 5): return [workout(.run, hour: 9, minutes: 38, km: 6.8, effort: 7)]
        case (.runner, 2), (.runner, 6), (.lifter, 1), (.lifter, 3), (.lifter, 5):
            return [workout(.lift, hour: 18, minutes: 44, source: "com.example.lifts")]
        case (.busy, 0), (.busy, 3): return [workout(.run, hour: 7, minutes: 34, km: 5.6, effort: 3)]
        case (.busy, 2):
            return [
                workout(.run, hour: 7, minutes: 34, km: 5.6, effort: 3),
                workout(.lift, hour: 18, minutes: 40, source: "com.example.lifts"),
            ]
        case (.busy, 1): return [workout(.ride, hour: 17, minutes: 50, effort: 3)]
        case (.busy, 4): return [workout(.lift, hour: 18, minutes: 40, source: "com.example.lifts")]
        case (.busy, 5): return [workout(.run, hour: 8, minutes: 62, km: 9.8, effort: 4)]
        case (.lifter, 2): return [workout(.ride, hour: 17, minutes: 50, effort: 3)]
        case (.lifter, 6): return [workout(.walk, hour: 12, minutes: 35, km: 2.9)]
        default: return []
        }
    }

    public func workouts(from: Date, to: Date) -> [HealthWorkout] {
        all.filter { from <= $0.start && $0.start < to }
    }
    public func bookmark() -> Data { Data() }
    public func changes(since bookmark: Data) -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data) {
        ([], [], bookmark)
    }
    public func effortChanges(since bookmark: Data?) -> (hasChanged: Bool, bookmark: Data) {
        (bookmark == nil, Data())
    }
    public func averageHeartRate(from: Date, to: Date) -> Double? {
        all.first { abs($0.start.timeIntervalSince(from)) < 1 && abs($0.end.timeIntervalSince(to)) < 1 }?
            .averageHeartRate
    }
    public func sharedFrom() -> Date? {
        person == .newRunner ? now.addingTimeInterval(-30 * 86_400) : nil
    }
    public func oldest() -> Date? { all.map(\.start).min() }
    public func stillThere(of ids: Set<UUID>) -> Set<UUID> { ids.intersection(all.map(\.id)) }
}
