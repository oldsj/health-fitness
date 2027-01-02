import AppLogic
import Foundation
import HealthKit

/// Our lifts in Apple Health. On each device this is another app to Health, which finds only its own workouts here.
///
/// The test copy on a real device never asks for access and never saves here.
struct HealthKitLifts: LiftHealth {
    #if DEBUG && !targetEnvironment(simulator)
        private static let isOff = true
    #else
        private static let isOff = false
    #endif

    let store = HKHealthStore()

    static let heartRate = HKQuantityType(.heartRate)
    private static let effort = HKQuantityType(.workoutEffortScore)

    private static let shared: Set<HKSampleType> = [.workoutType(), effort]
    /// With the effort, which is only written here: the app reads it elsewhere, and asking for it without
    /// reading made Health forget that answer and ask again.
    private static let read: Set<HKObjectType> = [
        .workoutType(), heartRate, HKQuantityType(.activeEnergyBurned), effort,
    ]

    func isUndecided() async -> Bool {
        guard !Self.isOff, HKHealthStore.isHealthDataAvailable() else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: Self.shared, read: Self.read)
        // Health doesn't always say. Without an answer about workouts nothing can be measured, so it is asked for.
        return status == .shouldRequest || store.authorizationStatus(for: .workoutType()) == .notDetermined
    }

    /// The user doesn't let the app save workouts. Of what it may only read, Health doesn't say so.
    var isRefused: Bool { store.authorizationStatus(for: .workoutType()) == .sharingDenied }

    /// The user hasn't said yet whether the app may save workouts. A lift that was started on the phone gets here without
    /// the question before Start.
    var isUnasked: Bool { store.authorizationStatus(for: .workoutType()) == .notDetermined }

    func askForAccess() async {
        guard !Self.isOff, HKHealthStore.isHealthDataAvailable() else { return }
        try? await store.requestAuthorization(toShare: Self.shared, read: Self.read)
    }

    /// The same for a workout that was recorded and for a plain one. Health keeps one workout for each sync
    /// identifier of an app, the one with the highest version. The sets and weights stay out of it.
    static func metadata(for lift: UUID, version: Int) -> [String: any Sendable] {
        [
            HKMetadataKeyExternalUUID: lift.uuidString, HKMetadataKeySyncIdentifier: lift.uuidString,
            HKMetadataKeySyncVersion: version, HKMetadataKeyIndoorWorkout: true,
            HKMetadataKeyTimeZone: TimeZone.current.identifier,
        ]
    }

    func workouts(ofLift lift: UUID) async throws -> [WorkoutOfLift] {
        try await find(
            HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [lift.uuidString])
        ).map {
            let version = ($0.metadata?[HKMetadataKeySyncVersion] as? NSNumber)?.intValue
            return WorkoutOfLift(id: $0.uuid, end: $0.endDate, version: version ?? 1)
        }
    }

    /// Only workouts of this app.
    private func find(_ condition: NSPredicate) async throws -> [HKWorkout] {
        let ours = NSCompoundPredicate(
            andPredicateWithSubpredicates: [HKQuery.predicateForObjects(from: HKSource.default()), condition])
        return try await HKSampleQueryDescriptor(predicates: [.workout(ours)], sortDescriptors: [])
            .result(for: store)
    }

    func delete(_ workouts: [UUID]) async throws {
        let found = try await find(HKQuery.predicateForObjects(with: Set(workouts)))
        if !found.isEmpty { try await store.delete(found) }
    }

    func save(lift: UUID, from start: Date, to end: Date, version: Int) async throws -> UUID {
        if Self.isOff { throw HKError(.errorHealthDataUnavailable) }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: start)
            try await builder.addMetadata(Self.metadata(for: lift, version: version))
            try await builder.endCollection(at: end)
            guard let workout = try await builder.finishWorkout() else {
                // It is saved, but the watch was locked meanwhile. The next look finds it.
                throw HKError(.errorDatabaseInaccessible)
            }
            return workout.uuid
        } catch {
            if (error as? HKError)?.code != .errorDatabaseInaccessible { builder.discardWorkout() }
            throw error
        }
    }

    /// An app can always read what it wrote itself, also when the user doesn't let it read efforts.
    func isRated(_ workout: UUID) async throws -> Bool {
        guard let workout = try await find(HKQuery.predicateForObject(with: workout)).first else {
            return false
        }
        let related = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
        let efforts = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: Self.effort, predicate: related)], sortDescriptors: [],
            limit: 1)
        return try await !efforts.result(for: store).isEmpty
    }

    func rate(_ workout: UUID, effort: Double) async throws {
        guard let workout = try await find(HKQuery.predicateForObject(with: workout)).first else { return }
        let sample = HKQuantitySample(
            type: Self.effort, quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: effort),
            start: workout.startDate, end: workout.endDate)
        try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
    }
}
