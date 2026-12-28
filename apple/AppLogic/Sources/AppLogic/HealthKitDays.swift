import Core
import Foundation
import HealthKit
import Store

/// Sums up the days of a kind in Apple Health. For numbers Health does it itself, so the samples never come here.
public struct HealthKitDays: DaySource {
    /// How many samples one look at what changed brings. Only their days are kept.
    private static let changesAtOnce = 2_000

    private let store: HKHealthStore

    public init(_ store: HKHealthStore) { self.store = store }

    /// This device or this version of iOS doesn't have it, or Health counts it in another way than `HealthKind` says.
    private struct NotHere: Error {}

    public func days(
        of kind: HealthKind, _ days: ClosedRange<LocalDate>, in timeZone: TimeZone
    ) async throws -> [HealthDay] {
        try await reading {
            let span = DateInterval(days, in: timeZone)
            let found: [HealthDay]
            switch kind.sum {
            case .total, .average, .last: found = try await numbers(of: kind, span, in: timeZone)
            case .sleep:
                // The night of the first day began on the day before.
                let time = DateInterval(start: span.start.addingTimeInterval(-86_400), end: span.end)
                found = kind.nights(
                    in: try await HealthKitNights(store).sleep(from: time.start, to: time.end))
            case .goals: found = try await goals(days)
            case .count, .minutes, .worst, .stoodHours:
                let samples = try await samples(of: kind, span).map { sample in
                    HealthKind.Piece(
                        start: sample.startDate, end: sample.endDate,
                        value: (sample as? HKCategorySample)?.value ?? 0)
                }
                found = kind.days(of: samples, in: timeZone)
            }
            return found.filter { days.contains($0.day.date) }
        }
    }

    /// A day begins at midnight where the phone is now. Health splits what goes past it.
    private func numbers(
        of kind: HealthKind, _ span: DateInterval, in timeZone: TimeZone
    ) async throws -> [HealthDay] {
        guard let type = kind.type as? HKQuantityType else { throw NotHere() }
        let unit = HKUnit(from: kind.unit)
        // Asking for anything else than Health has would close the app.
        guard type.is(compatibleWith: unit), (type.aggregationStyle == .cumulative) == (kind.sum == .total)
        else { throw NotHere() }
        let options: HKStatisticsOptions =
            switch kind.sum {
            case .total: .cumulativeSum
            case .last: [.mostRecent, .discreteMin, .discreteMax]
            default: [.discreteAverage, .discreteMin, .discreteMax]
            }
        let days = try await HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(
                type: type, predicate: HKQuery.predicateForSamples(withStart: span.start, end: span.end)),
            options: options, anchorDate: span.start, intervalComponents: DateComponents(day: 1)
        ).result(for: store).statistics()
        let scale = kind.unit == "%" ? 100.0 : 1
        func number(_ quantity: HKQuantity?) -> Double? { quantity.map { $0.doubleValue(for: unit) * scale } }
        return days.compactMap { day in
            let value =
                switch kind.sum {
                case .total: day.sumQuantity()
                case .last: day.mostRecentQuantity()
                default: day.averageQuantity()
                }
            guard let value = number(value), value.isFinite,
                let date = LocalMoment(day.startDate, in: timeZone)?.day
            else { return nil }
            return HealthDay(
                kind: kind.name, day: Day(date), value: value, min: number(day.minimumQuantity()),
                max: number(day.maximumQuantity()), unit: kind.unit)
        }
    }

    private func samples(of kind: HealthKind, _ span: DateInterval) async throws -> [HKSample] {
        guard let type = kind.type as? HKSampleType else { throw NotHere() }
        return try await HKSampleQueryDescriptor(
            predicates: [
                .sample(
                    type: type,
                    predicate: HKQuery.predicateForSamples(
                        withStart: span.start, end: span.end, options: .strictStartDate))
            ], sortDescriptors: []
        ).result(for: store)
    }

    private func goals(_ days: ClosedRange<LocalDate>?) async throws -> [HealthDay] {
        let calendar = Calendar(identifier: .gregorian)
        func parts(_ day: LocalDate) -> DateComponents {
            DateComponents(calendar: calendar, era: 1, year: day.year, month: day.month, day: day.day)
        }
        let time = days.map {
            HKQuery.predicate(
                forActivitySummariesBetweenStart: parts($0.lowerBound), end: parts($0.upperBound))
        }
        return try await HKActivitySummaryQueryDescriptor(predicate: time).result(for: store).flatMap {
            summary -> [HealthDay] in
            let parts = summary.dateComponents(for: calendar)
            guard
                let day = LocalDate(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
            else { return [] }
            let goals: [(HealthKind.Goal, HKQuantity?, String)] = [
                summary.activityMoveMode == .appleMoveTime
                    ? (.move, summary.appleMoveTimeGoal, "min")
                    : (.move, summary.activeEnergyBurnedGoal, "kcal"),
                (.exercise, summary.exerciseTimeGoal, "min"),
                (.stand, summary.standHoursGoal, "count"),
            ]
            return goals.compactMap { goal, quantity, unit in
                guard let value = quantity?.doubleValue(for: HKUnit(from: unit)), value > 0 else {
                    return nil
                }
                return HealthDay(kind: goal.rawValue, day: Day(day), value: value, unit: unit)
            }
        }
    }

    public func oldest(of kind: HealthKind, in timeZone: TimeZone) async throws -> LocalDate? {
        try await reading {
            if kind.sum == .goals { return try await goals(nil).map(\.day.date).min() }
            guard let type = kind.type as? HKSampleType else { throw NotHere() }
            return try await HKSampleQueryDescriptor(
                predicates: [.sample(type: type)], sortDescriptors: [SortDescriptor(\.startDate)], limit: 1
            ).result(for: store).first.flatMap { LocalMoment($0.startDate, in: timeZone)?.day }
        }
    }

    public func sharedFrom(of kind: HealthKind, in timeZone: TimeZone) async throws -> LocalDate? {
        // Health doesn't say it for the goals.
        guard let type = kind.type as? HKSampleType else { return nil }
        return try await reading {
            try await store.earliestAuthorizedSampleDate(for: [type]).values.max().flatMap {
                LocalMoment($0, in: timeZone)?.day
            }
        }
    }

    // MARK: Changes

    public func bookmark(of kind: HealthKind, now: Date) async throws -> Data? {
        // Health says nothing about what changed in the goals.
        if kind.sum == .goals { return nil }
        // With only the last day, or Health would first bring all there is.
        let day = HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-86_400), end: nil)
        return try await reading { try await look(at: kind, day, after: nil, limit: nil).bookmark }
    }

    public func changes(
        of kind: HealthKind, since bookmark: Data, in timeZone: TimeZone
    ) async throws -> DayChanges {
        try await reading {
            guard
                let anchor = try? NSKeyedUnarchiver.unarchivedObject(
                    ofClass: HKQueryAnchor.self, from: bookmark)
            else { throw UnreadableBookmark() }
            let found = try await look(at: kind, nil, after: anchor, limit: Self.changesAtOnce)
            var days: Set<LocalDate> = []
            for sample in found.result.addedSamples {
                // A night belongs to the day it ended on, and a long sample can touch two days.
                for time in [sample.startDate, sample.endDate] {
                    LocalMoment(time, in: timeZone).map { _ = days.insert($0.day) }
                }
                if kind.sum == .sleep, let day = LocalMoment(sample.endDate, in: timeZone)?.day {
                    days.insert(day.adding(days: 1))
                }
            }
            let (added, gone) = (found.result.addedSamples.count, found.result.deletedObjects.count)
            return DayChanges(
                days: days, hasDeleted: gone > 0, hasMore: added + gone >= Self.changesAtOnce,
                bookmark: found.bookmark)
        }
    }

    private func look(
        at kind: HealthKind, _ time: NSPredicate?, after anchor: HKQueryAnchor?, limit: Int?
    ) async throws -> (result: HKAnchoredObjectQueryDescriptor<HKSample>.Result, bookmark: Data) {
        guard let type = kind.type as? HKSampleType else { throw NotHere() }
        let result = try await HKAnchoredObjectQueryDescriptor(
            predicates: [.sample(type: type, predicate: time)], anchor: anchor, limit: limit
        ).result(for: store)
        return (
            result,
            try NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true)
        )
    }

    /// Health can't be read while the phone is locked. That is a pause for all kinds, and any other error is about
    /// this one.
    private func reading<Value>(_ body: () async throws -> Value) async throws -> Value {
        do { return try await body() } catch let error as HKError
            where error.code == .errorDatabaseInaccessible
        {
            throw HealthIsLocked()
        }
    }
}

extension DateInterval {
    /// From midnight to midnight.
    fileprivate init(_ days: ClosedRange<LocalDate>, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        func midnight(_ day: LocalDate) -> Date {
            calendar.startOfDay(
                for: calendar.date(
                    from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12))!)
        }
        self.init(start: midnight(days.lowerBound), end: midnight(days.upperBound.adding(days: 1)))
    }
}

// MARK: Summing up what isn't a number

extension HealthKind {
    /// What a day needs of a sample.
    struct Piece {
        var start: Date
        var end: Date
        /// Apple's number for what it says.
        var value: Int
    }

    /// Each on the day that it began.
    func days(of pieces: [Piece], in timeZone: TimeZone) -> [HealthDay] {
        Dictionary(grouping: pieces) { LocalMoment($0.start, in: timeZone)?.day }.compactMap { day, pieces in
            guard let day else { return nil }
            let value: Double? =
                switch sum {
                case .minutes: Self.minutes(pieces.map { ($0.start, $0.end) })
                case .worst: pieces.map { grade($0.value) }.max()
                case .stoodHours:
                    Double(pieces.count { $0.value == HKCategoryValueAppleStandHour.stood.rawValue })
                default: Double(pieces.count)
                }
            return value.map { HealthDay(kind: name, day: Day(day), value: $0, unit: unit) }
        }
    }

    private func grade(_ value: Int) -> Double {
        switch source {
        case .category(.sleepChanges): value == HKCategoryValuePresence.notPresent.rawValue ? 0 : 1
        case .category(.appetiteChanges): value == HKCategoryValueAppetiteChanges.noChange.rawValue ? 0 : 1
        default:
            switch HKCategoryValueSeverity(rawValue: value) {
            case .notPresent: 0
            case .mild: 2
            case .moderate: 3
            case .severe: 4
            default: 1
            }
        }
    }

    /// What two devices recorded at the same time counts once.
    private static func minutes(_ times: [(start: Date, end: Date)]) -> Double {
        var (sum, until) = (0.0, Date.distantPast)
        for time in times.sorted(by: { $0.start < $1.start }) where time.end > until {
            sum += time.end.timeIntervalSince(max(time.start, until))
            until = time.end
        }
        return sum / 60
    }

    /// From one device a night, by the same rule as the recovery. A night that it missed a part of is unknown.
    func nights(in segments: [SleepSegment]) -> [HealthDay] {
        SleepNight.nights(from: segments).flatMap { night -> [HealthDay] in
            guard let hours = night.hoursAsleep else { return [] }
            let own = segments.filter {
                $0.source == night.source && $0.start < night.end && $0.end > night.start
            }
            func minutes(_ stage: SleepStage) -> Double {
                Self.minutes(own.filter { $0.stage == stage }.map { ($0.start, $0.end) })
            }
            let parts: [(SleepPart, Double)] = [
                (.core, minutes(.core)), (.deep, minutes(.deep)), (.rem, minutes(.rem)),
                (.awake, minutes(.awake)), (.inBed, minutes(.inBed)),
                (.nap, night.napHours * 60),
            ]
            // A device that doesn't tell the stages apart has none. That isn't zero minutes of them.
            return [HealthDay(kind: name, day: Day(night.day), value: hours * 60, unit: unit)]
                + parts.filter { $0.1 > 0 }.map {
                    HealthDay(kind: $0.0.rawValue, day: Day(night.day), value: $0.1, unit: unit)
                }
        }
    }
}
