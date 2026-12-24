import Foundation
import HealthKit
import ProbeLogic
import WorkoutKit

/// Everything the test app does with Health. It reads samples to count them and forgets them.
struct HealthReader: Sendable {
    let store = HKHealthStore()

    static let sleep = HKCategoryType(.sleepAnalysis)
    static let heartRate = HKQuantityType(.heartRate)
    static let beats = HKSeriesType.heartbeat()
    static let hrv = HKQuantityType(.heartRateVariabilitySDNN)
    static let steps = HKQuantityType(.stepCount)
    static let distance = HKQuantityType(.distanceWalkingRunning)

    func askForAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HKError(.errorHealthDataUnavailable) }
        try await store.requestAuthorization(
            toShare: [.workoutType()],
            read: [
                .workoutType(), Self.sleep, Self.heartRate, Self.beats, Self.hrv, Self.steps, Self.distance,
            ])
    }

    // MARK: S4, last night

    struct LastNight: Sendable {
        var sleepSegments = 0
        var heartRates = 0
        var beatSeries = 0
        var hrvValues = 0
        /// End of the last asleep segment.
        var sleepEnded: Date?
        /// End of the newest heart rate sample, asleep or not.
        var newestHeartRate: Date?

        var isComplete: Bool { sleepSegments > 0 && heartRates > 0 && beatSeries > 0 }
    }

    /// Counts what is on this device from 6 PM yesterday until now. Heart data is counted only
    /// inside the longest stretch of sleep.
    func lastNight(now: Date = Date(), calendar: Calendar = .current) async throws -> LastNight {
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
            let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: yesterday)
        else { return LastNight() }

        let recent = HKQuery.predicateForSamples(withStart: evening, end: now)
        let asleep = try await samples([.categorySample(type: Self.sleep, predicate: recent)])
            .filter { sample in
                HKCategoryValueSleepAnalysis(rawValue: sample.value)
                    .map(HKCategoryValueSleepAnalysis.allAsleepValues.contains) ?? false
            }
        var night = LastNight()
        night.newestHeartRate = try await edge(
            .quantitySample(type: Self.heartRate, predicate: recent), .reverse)?
            .endDate
        guard
            let window = sleepWindow(
                asleep: asleep.map { DateInterval(start: $0.startDate, end: $0.endDate) })
        else { return night }

        let inside = HKQuery.predicateForSamples(withStart: window.start, end: window.end)
        night.sleepSegments = asleep.count { $0.startDate >= window.start && $0.endDate <= window.end }
        night.sleepEnded = window.end
        night.heartRates = try await samples([.quantitySample(type: Self.heartRate, predicate: inside)]).count
        night.beatSeries = try await samples([.heartbeatSeries(inside)]).count
        night.hrvValues = try await samples([.quantitySample(type: Self.hrv, predicate: inside)]).count
        return night
    }

    struct HowFarBack: Sendable {
        /// Oldest heart rate sample we can see on this device.
        var oldestSample: Date?
        /// The limit the system sets for every app.
        var systemLimit: Date
        /// Set when only part of the history was shared with this app.
        var sharedFrom: Date?
    }

    func howFarBack() async throws -> HowFarBack {
        let shared = try await store.earliestAuthorizedSampleDate(for: [Self.heartRate, Self.sleep])
        return HowFarBack(
            oldestSample: try await edge(.quantitySample(type: Self.heartRate), .forward)?.startDate,
            systemLimit: store.earliestPermittedSampleDate(),
            sharedFrom: shared.values.max())
    }

    // MARK: S2, the finished run

    struct FinishedRun: Sendable {
        enum Plan: Equatable, Sendable {
            case ours
            /// A plan came back, and its ID isn't one of ours.
            case unknown
            case none
            case error(String)
        }
        var plan: Plan
        var ended: Date
        var activities: Int
        var segments: Int
        var laps: Int
        var markers: Int
        /// Timed steps of the plan that turn up as an activity or a segment of the same length.
        var stepsFound: Int
        var stepsPlanned: Int
        /// Of the activities, how many come with heart rate figures.
        var activitiesWithHeartRate: Int
        /// Names of the labels Apple puts on segments, without their values.
        var segmentLabels: [String]
    }

    /// The newest run of the last day, or the newest one that carries one of our plans.
    func finishedRun(started plans: [UUID], now: Date = Date()) async throws -> FinishedRun? {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .running),
            HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-24 * 3600), end: now),
        ])
        let runs = try await samples([.workout(predicate)], newestFirst: 5)
        var newest: FinishedRun?
        for run in runs {
            let report = await report(on: run, started: plans)
            if report.plan == .ours { return report }
            newest = newest ?? report
        }
        return newest
    }

    private func report(on run: HKWorkout, started plans: [UUID]) async -> FinishedRun {
        let plan: FinishedRun.Plan
        do {
            if let id = try await run.workoutPlan?.id {
                plan = plans.contains(id) ? .ours : .unknown
            } else {
                plan = .none
            }
        } catch {
            plan = .error(plainWords(error))
        }
        let events = run.workoutEvents ?? []
        let segments = events.filter { $0.type == .segment }
        let planned = TestRuns.sessionStepLengths
        let asActivities = timedStepsFound(planned: planned, found: run.workoutActivities.map(\.duration))
        let asSegments = timedStepsFound(planned: planned, found: segments.map(\.dateInterval.duration))
        return FinishedRun(
            plan: plan,
            ended: run.endDate,
            activities: run.workoutActivities.count,
            segments: segments.count,
            laps: events.count { $0.type == .lap },
            markers: events.count { $0.type == .marker },
            stepsFound: max(asActivities.found, asSegments.found),
            stepsPlanned: asActivities.of,
            activitiesWithHeartRate: run.workoutActivities.count {
                $0.statistics(for: Self.heartRate) != nil
            },
            segmentLabels: Set(segments.flatMap { ($0.metadata ?? [:]).keys }).sorted())
    }

    // MARK: Day totals

    /// Compares statistics queries with the samples, for steps and distance on the last 7 full days.
    func dayTotals(now: Date = Date(), calendar: Calendar = .current) async throws -> [DayTotal] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -7, to: today) else { return [] }
        let week = HKQuery.predicateForSamples(withStart: start, end: today)
        var totals: [DayTotal] = []
        for (type, unit) in [(Self.steps, HKUnit.count()), (Self.distance, HKUnit.meter())] {
            let found = try await samples([.quantitySample(type: type, predicate: week)])
            let statistics = try await HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: week),
                options: [.cumulativeSum, .separateBySource],
                anchorDate: start,
                intervalComponents: DateComponents(day: 1)
            ).result(for: store)

            for offset in 0..<7 {
                guard let from = calendar.date(byAdding: .day, value: offset, to: start),
                    let to = calendar.date(byAdding: .day, value: offset + 1, to: start)
                else { continue }
                let day = DateInterval(start: from, end: to)
                var sums: [String: Double] = [:]
                for sample in found {
                    let span = DateInterval(start: sample.startDate, end: sample.endDate)
                    let part = amount(sample.quantity.doubleValue(for: unit), of: span, in: day)
                    if part > 0 { sums[sample.sourceRevision.source.bundleIdentifier, default: 0] += part }
                }
                let result = statistics.statistics(for: from)
                var bySource: [String: Double] = [:]
                for source in result?.sources ?? [] {
                    bySource[source.bundleIdentifier] = result?.sumQuantity(for: source)?.doubleValue(
                        for: unit)
                }
                totals.append(
                    DayTotal(
                        samples: sums, statistics: bySource,
                        merged: result?.sumQuantity()?.doubleValue(for: unit)))
            }
        }
        return totals
    }

    // MARK: Test workouts

    /// Marks a workout as made by a test. The real app ignores any workout that has it.
    static let testKey = "TestWorkout"

    /// Saves a one-minute workout with no distance, energy or heart rate, so Health has
    /// something new to tell the other device about.
    func saveTestWorkout(now: Date = Date()) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .other
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        try await builder.beginCollection(at: now.addingTimeInterval(-60))
        try await builder.addMetadata([Self.testKey: true, HKMetadataKeyWasUserEntered: true])
        try await builder.endCollection(at: now)
        _ = try await builder.finishWorkout()
    }

    /// Removes the workouts this app saved with their routes, and nothing else. Returns how many workouts.
    func removeTestWorkouts() async throws -> Int {
        // This app has no other routes and distances. Without permission to write them there are none.
        for type in [HKSeriesType.workoutRoute(), Self.distance]
        where store.authorizationStatus(for: type) == .sharingAuthorized {
            let own = HKQuery.predicateForObjects(from: HKSource.default())
            do {
                try await store.deleteObjects(of: type, predicate: own)
            } catch let error as HKError where error.code == .errorNoData {}
        }
        let ours = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: Self.testKey),
        ])
        do {
            return try await store.deleteObjects(of: .workoutType(), predicate: ours)
        } catch let error as HKError where error.code == .errorNoData {
            return 0
        }
    }

    // MARK: Helpers

    func samples<Sample: HKSample>(
        _ predicates: [HKSamplePredicate<Sample>], newestFirst limit: Int? = nil
    ) async throws -> [Sample] {
        try await HKSampleQueryDescriptor(
            predicates: predicates,
            sortDescriptors: limit == nil ? [] : [SortDescriptor(\.endDate, order: .reverse)],
            limit: limit
        ).result(for: store)
    }

    /// The oldest or newest sample.
    private func edge<Sample: HKSample>(
        _ predicate: HKSamplePredicate<Sample>, _ order: SortOrder
    ) async throws -> Sample? {
        try await HKSampleQueryDescriptor(
            predicates: [predicate], sortDescriptors: [SortDescriptor(\.startDate, order: order)], limit: 1
        ).result(for: store).first
    }
}

/// An error the owner can act on.
func plainWords(_ error: any Error) -> String {
    switch (error as? HKError)?.code {
    case .errorDatabaseInaccessible: "Health can't be read while this device is locked"
    case .errorAuthorizationDenied, .errorAuthorizationNotDetermined: "Tap Allow Health first"
    default: "\((error as NSError).domain) \((error as NSError).code): \(error.localizedDescription)"
    }
}
