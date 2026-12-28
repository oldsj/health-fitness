import AppLogic
import Foundation
import HealthKit
import Observation
import RunRecorder

/// Records a lift for Apple Health: heart rate, and one workout at the end. It also keeps the app running
/// with the wrist down, which the tap at the end of a rest needs.
///
/// The lift never waits for it. Without access, or when another app takes over the watch's one session, the
/// sets are logged all the same.
@Observable @MainActor
final class LiftRecorder {
    private(set) var heartRate: Int?
    /// Another app started a workout, so the heart rate stopped.
    private(set) var wasTakenOver = false

    let health = HealthKitLifts()
    @ObservationIgnored private var session: WorkoutSession?
    @ObservationIgnored private var following: [Task<Void, Never>] = []

    var startDate: Date? { session?.startDate }
    /// It measures nothing more, and only has to be saved.
    var isStopped: Bool { session?.stopDate != nil }
    /// The lift that is being recorded.
    var liftID: UUID? {
        (session?.builder.metadata[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init)
    }

    func start(_ lift: UUID, at date: Date) async {
        guard session == nil else { return }
        do {
            let new = try WorkoutSession(.traditionalStrengthTraining, .indoor, in: health.store)
            session = new
            follow(new)
            try await new.start(at: date, metadata: HealthKitLifts.metadata(for: lift, version: 1))
        } catch {
            stopFollowing()
            session?.discard()
            session = nil
        }
    }

    enum Recovery {
        case found, none
        /// HealthKit failed, or a run is being recorded. There may be a session of a lift.
        case unknown
    }

    /// Goes on with the session from before a crash.
    func recover() async -> Recovery {
        if session != nil { return .found }
        do {
            guard let old = try await WorkoutSession.recovered(.traditionalStrengthTraining, in: health.store)
            else { return .none }
            session = old
            follow(old)
            return .found
        } catch {
            return .unknown
        }
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }

    /// Ends the measuring and saves the workout. `nil` if nothing was recorded, if it couldn't be saved, or if
    /// a locked watch can't say. `LiftsToHealth` looks which of these it is.
    ///
    /// Throws while the watch is locked. Then the recording is still here for the next try.
    func save(lift: UUID, lastSet: Date, endingAt end: Date) async throws -> UUID? {
        guard let session else { return nil }
        await session.stop(at: end)
        stopFollowing()
        for triesLeft in [2, 1, 0] {
            do {
                // The app may have stopped right after Health took it.
                let there = try await health.workouts(ofLift: lift)
                if let whole = there.whole(lastSet: lastSet) {
                    // Its builder may be finished, so there is nothing left to discard.
                    session.end()
                    self.session = nil
                    return whole.id
                }
                let workout = try await session.save(
                    endingAt: end,
                    metadata: HealthKitLifts.metadata(for: lift, version: there.nextVersion))
                self.session = nil
                return workout?.uuid
            } catch {
                if triesLeft > 0 {
                    try? await Task.sleep(for: .seconds(2))
                } else if (error as? HKError)?.code == .errorDatabaseInaccessible {
                    throw error
                }
            }
        }
        discard()
        return nil
    }

    func discard() {
        stopFollowing()
        session?.discard()
        session = nil
    }

    private func follow(_ session: WorkoutSession) {
        wasTakenOver = false
        following = [
            Task { [weak self] in
                for await event in session.events {
                    if case .ended = event, let self, self.session === session { wasTakenOver = true }
                }
            },
            // The builder has the last value. Every few seconds is enough for a number to glance at.
            Task { [weak self] in
                while !Task.isCancelled {
                    self?.readHeartRate(of: session)
                    try? await Task.sleep(for: .seconds(3))
                }
            },
        ]
    }

    private func stopFollowing() {
        for task in following { task.cancel() }
        (following, heartRate, wasTakenOver) = ([], nil, false)
    }

    private func readHeartRate(of session: WorkoutSession) {
        let last = session.builder.statistics(for: HealthKitLifts.heartRate)?.mostRecentQuantity()
        let beats = last?.doubleValue(for: .count().unitDivided(by: .minute())).rounded()
        heartRate = wasTakenOver ? nil : beats.map { Int($0) }
    }
}

/// Our lifts in Apple Health.
struct HealthKitLifts: LiftHealth {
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
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: Self.shared, read: Self.read)
        return status == .shouldRequest
    }

    func askForAccess() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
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
