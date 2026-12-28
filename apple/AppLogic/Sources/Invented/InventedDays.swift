import AppLogic
import Core
import Foundation
import Store

/// Invented values for some kinds of `HealthKind`, for the test copy and the tests. Nothing here comes from anyone.
public struct InventedDays: DaySource {
    /// The middle of the values, and how many of the days have one. A kind that isn't here has none.
    private static let usual: [String: (value: Double, every: Int)] = [
        "StepCount": (7_400, 1), "DistanceWalkingRunning": (5.6, 1), "ActiveEnergyBurned": (520, 1),
        "BasalEnergyBurned": (1_650, 1), "FlightsClimbed": (9, 1), "AppleExerciseTime": (38, 1),
        "AppleStandHour": (11, 1), "HeartRate": (71, 1), "RestingHeartRate": (55, 1),
        "WalkingHeartRateAverage": (98, 1), "HeartRateVariabilitySDNN": (52, 1),
        "HeartRateRecoveryOneMinute": (28, 5), "VO2Max": (44, 4), "RespiratoryRate": (14.5, 1),
        "OxygenSaturation": (97, 1), "AppleSleepingWristTemperature": (35.6, 1), "BodyMass": (72, 6),
        "BodyFatPercentage": (19, 6), "RunningSpeed": (9.4, 3), "RunningPower": (228, 3),
        "WalkingSpeed": (5.1, 1), "TimeInDaylight": (64, 1), "EnvironmentalAudioExposure": (62, 1),
        "DietaryWater": (1_900, 2), "Headache": (2, 31), "MindfulSession": (8, 9),
    ]

    let days: Int
    let now: Date
    let calendar: Calendar

    public init(days: Int, now: Date, calendar: Calendar) {
        (self.days, self.now, self.calendar) = (days, now, calendar)
    }

    private var today: LocalDate { LocalMoment(now, in: calendar.timeZone)!.day }

    /// The same for the same day, whenever it is read.
    private func value(of kind: HealthKind, on day: LocalDate) -> HealthDay? {
        guard let (middle, every) = Self.usual[kind.name] else { return nil }
        let number = day.days(since: LocalDate(year: 2001, month: 1, day: 1)!)
        guard number % every == 0 else { return nil }
        let value = middle * (1 + Double((number * 7) % 11 - 5) / 50)
        let isRange = kind.sum == .average || kind.sum == .last
        return HealthDay(
            kind: kind.name, day: Day(day), value: value, min: isRange ? value * 0.9 : nil,
            max: isRange ? value * 1.2 : nil, unit: kind.unit)
    }

    public func days(
        of kind: HealthKind, _ days: ClosedRange<LocalDate>, in timeZone: TimeZone
    ) -> [HealthDay] {
        let first = today.adding(days: 1 - self.days)
        return (0...days.upperBound.days(since: days.lowerBound)).map { days.lowerBound.adding(days: $0) }
            .filter { first <= $0 && $0 <= today }.compactMap { value(of: kind, on: $0) }
    }
    public func oldest(of kind: HealthKind, in timeZone: TimeZone) -> LocalDate? {
        (0..<days).reversed().lazy.map { today.adding(days: -$0) }.first { value(of: kind, on: $0) != nil }
    }
    public func sharedFrom(of kind: HealthKind, in timeZone: TimeZone) -> LocalDate? { nil }
    public func bookmark(of kind: HealthKind, now: Date) -> Data? { Data() }
    public func changes(of kind: HealthKind, since bookmark: Data, in timeZone: TimeZone) -> DayChanges {
        DayChanges(days: [today], hasDeleted: false, bookmark: bookmark)
    }
}
