import AppLogic
import Core
import Foundation
import HealthKit
import WorkoutKit

/// Reads workouts from Apple Health, on the phone and the watch. What the watch records it saves itself.
struct HealthKitSource: HealthSource {
    private let store = HKHealthStore()

    private static let heartRate = HKQuantityType(.heartRate)
    private static let distance = HKQuantityType(.distanceWalkingRunning)
    private static let effort = HKQuantityType(.workoutEffortScore)
    private static let estimatedEffort = HKQuantityType(.estimatedWorkoutEffortScore)
    private static let perMinute = HKUnit.count().unitDivided(by: .minute())

    #if os(iOS)
        /// What the pick is made from.
        private static let types = HealthKitNights.types.union(workouts)
        /// And everything else, in the same question.
        private static let toAsk = types.union(HealthKind.toRead)
    #else
        /// The nights come from the phone.
        private static let types = workouts
        private static let toAsk = types
    #endif
    private static let workouts: Set<HKObjectType> = [
        .workoutType(), heartRate, distance, effort, estimatedEffort,
    ]

    var nights: HealthKitNights { HealthKitNights(store) }
    #if os(iOS)
        var days: HealthKitDays { HealthKitDays(store) }

        /// Whether there are kinds that the user was never asked about, also some that the pick doesn't need.
        func hasMoreToAsk() async throws -> Bool { try await hasQuestion(about: Self.toAsk) }
    #endif

    /// Shows Apple's question about what the user wasn't asked yet. It can't tell us what they answered.
    func askForAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try await store.requestAuthorization(toShare: [], read: Self.toAsk)
    }

    /// Whether there is something that the pick needs and that the user was never asked about, such as sleep after an
    /// update from a version that didn't read it. Reading that is an error until then.
    func hasNewQuestion() async throws -> Bool { try await hasQuestion(about: Self.types) }

    private func hasQuestion(about types: Set<HKObjectType>) async throws -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        return try await store.statusForAuthorizationRequest(toShare: [], read: types) == .shouldRequest
    }

    func workouts(from: Date, to: Date) async throws -> [HealthWorkout] {
        let days = HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
        let found = try await HKSampleQueryDescriptor(
            predicates: [.workout(days)], sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        // With only `strictStartDate`, one that started exactly at the end is in both months. That's fine.
        return try await read(found)
    }

    func bookmark() async throws -> Data {
        try await changes(after: nil).bookmark
    }

    func changes(
        since bookmark: Data
    ) async throws -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data) {
        guard
            let anchor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: bookmark)
        else { throw UnreadableBookmark() }
        let result = try await changes(after: anchor)
        return (try await read(result.added), result.deleted, result.bookmark)
    }

    private func changes(
        after anchor: HKQueryAnchor?
    ) async throws -> (added: [HKWorkout], deleted: [UUID], bookmark: Data) {
        let result = try await HKAnchoredObjectQueryDescriptor(predicates: [.workout()], anchor: anchor)
            .result(for: store)
        return (
            result.addedSamples, result.deletedObjects.map(\.uuid),
            try NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true)
        )
    }

    func effortChanges(since bookmark: Data?) async throws -> (hasChanged: Bool, bookmark: Data) {
        let anchor = bookmark.flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0)
        }
        // Without one only those of the last day, or Health would first bring all there are.
        let day =
            anchor == nil
            ? HKQuery.predicateForSamples(withStart: Date(timeIntervalSinceNow: -86_400), end: nil) : nil
        let result = try await HKAnchoredObjectQueryDescriptor(
            predicates: [Self.effort, Self.estimatedEffort].map { .quantitySample(type: $0, predicate: day) },
            anchor: anchor
        ).result(for: store)
        return (
            anchor == nil || !result.addedSamples.isEmpty || !result.deletedObjects.isEmpty,
            try NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true)
        )
    }

    func sharedFrom() async throws -> Date? {
        try await store.earliestAuthorizedSampleDate(for: [.workoutType()]).values.max()
    }

    func oldest() async throws -> Date? {
        try await HKSampleQueryDescriptor(
            predicates: [.workout()], sortDescriptors: [SortDescriptor(\.startDate)], limit: 1
        ).result(for: store).first?.startDate
    }

    /// Also one that `read` leaves out, because it is there all the same.
    func stillThere(of ids: Set<UUID>) async throws -> Set<UUID> {
        let all = Array(ids)
        var found: Set<UUID> = []
        // Apple doesn't say how many IDs one question can hold.
        for start in stride(from: 0, to: all.count, by: 200) {
            let part = HKQuery.predicateForObjects(with: Set(all[start..<min(start + 200, all.count)]))
            found.formUnion(
                try await HKSampleQueryDescriptor(predicates: [.workout(part)], sortDescriptors: [])
                    .result(for: store).map(\.uuid))
        }
        return found
    }

    // MARK: One workout

    private func read(_ workouts: [HKWorkout]) async throws -> [HealthWorkout] {
        var result: [HealthWorkout] = []
        for workout in workouts {
            let kind = HealthWorkout.Kind(workout.workoutActivityType)
            let effort = try await effort(of: workout)
            // Stretching isn't training, unless the user or Apple says how hard it was.
            if effort == nil, workout.workoutActivityType.isGentle { continue }
            let zone = (workout.metadata?[HKMetadataKeyTimeZone] as? String).flatMap {
                TimeZone(identifier: $0)
            }
            result.append(
                HealthWorkout(
                    id: workout.uuid, kind: kind, start: workout.startDate, end: workout.endDate,
                    timeZone: zone ?? .current, isTimeZoneKnown: zone != nil,
                    source: workout.sourceRevision.source.bundleIdentifier,
                    isIndoor: workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool,
                    km: workout.statistics(for: Self.distance)?.sumQuantity()?
                        .doubleValue(for: .meterUnit(with: .kilo)),
                    activeMinutes: workout.duration / 60,
                    averageHeartRate: try await averageHeartRate(during: workout),
                    effort: effort?.value, isUsersEffort: effort?.isUsers == true,
                    isTest: workout.metadata?["TestWorkout"] != nil,
                    planID: kind == .run ? await plan(of: workout) : nil,
                    liftID: kind == .lift ? liftID(of: workout) : nil))
        }
        return result
    }

    /// The pick that a run was started from. Our recorder writes it on the workout, and Apple's Workout app
    /// keeps the plan.
    private func plan(of run: HKWorkout) async -> UUID? {
        if isOurs(run.sourceRevision.source.bundleIdentifier),
            let pick = (run.metadata?["PickID"] as? String).flatMap(UUID.init(uuidString:))
        {
            return pick
        }
        return try? await run.workoutPlan?.id
    }

    /// Only from this app, on the watch or the phone. Others use the same key for IDs of their own.
    private func liftID(of workout: HKWorkout) -> UUID? {
        guard isOurs(workout.sourceRevision.source.bundleIdentifier) else { return nil }
        return (workout.metadata?[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init(uuidString:))
    }

    /// From the samples of that time, because other apps don't tie them to the workout. For one that is older than
    /// any day the rules look at, what Health has already worked out is enough: there can be thousands of them.
    private func averageHeartRate(during workout: HKWorkout) async throws -> Double? {
        if workout.endDate.timeIntervalSinceNow < -Double(DayLog.daysKept + 10) * 86_400,
            let average = workout.statistics(for: Self.heartRate)?.averageQuantity()
        {
            return average.doubleValue(for: Self.perMinute)
        }
        return try await averageHeartRate(from: workout.startDate, to: workout.endDate)
    }

    func averageHeartRate(from: Date, to: Date) async throws -> Double? {
        let time = HKQuery.predicateForSamples(withStart: from, end: to)
        return try await HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: Self.heartRate, predicate: time), options: .discreteAverage
        ).result(for: store)?.averageQuantity()?.doubleValue(for: Self.perMinute)
    }

    /// The user's own rating, or else Apple's estimate.
    private func effort(of workout: HKWorkout) async throws -> (value: Double, isUsers: Bool)? {
        let related = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
        for type in [Self.effort, Self.estimatedEffort] {
            let newest = try await HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: type, predicate: related)],
                sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1
            ).result(for: store).first
            if let newest {
                return (newest.quantity.doubleValue(for: .appleEffortScore()), type == Self.effort)
            }
        }
        return nil
    }
}

extension HealthWorkout.Kind {
    fileprivate init(_ type: HKWorkoutActivityType) {
        switch type {
        case .running: self = .run
        case .cycling: self = .ride
        case .walking, .hiking: self = .walk
        case .traditionalStrengthTraining, .functionalStrengthTraining: self = .lift
        default: self = .other
        }
    }
}

extension HKWorkoutActivityType {
    /// Usually no training. Without an effort any other workout counts as one that may have been hard.
    fileprivate var isGentle: Bool {
        switch self {
        case .flexibility, .mindAndBody, .cooldown, .preparationAndRecovery, .yoga, .taiChi,
            .wheelchairWalkPace:
            true
        default: false
        }
    }
}
