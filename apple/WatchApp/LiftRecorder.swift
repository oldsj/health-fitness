import AppLogic
import Foundation
import HealthKit
import Observation

/// Records a lift for Apple Health: heart rate, and one workout at the end. It also keeps the app running
/// with the wrist down, which the rest timer needs.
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

    /// Asks for access the first time.
    func start(_ lift: UUID, at date: Date) async {
        guard session == nil else { return }
        await health.askForAccess()
        do {
            let new = try WorkoutSession(.traditionalStrengthTraining, .indoor, in: health.store)
            session = new
            follow(new)
            try await new.start(at: date)
            // From the start on it can be told which lift it is. Without it now, `save` adds it.
            try? await new.builder.addMetadata(HealthKitLifts.metadata(for: lift))
        } catch {
            stopFollowing()
            session?.discard()
            session = nil
        }
    }

    enum Recovery {
        case found, none
        /// HealthKit failed, or something else is being recorded. There may be a session of a lift.
        case unknown
    }

    /// Goes on with the session from before a crash.
    func recover() async -> Recovery {
        if session != nil { return .found }
        do {
            guard let old = try await WorkoutSession.recovered(in: health.store) else { return .none }
            guard old.activity == .traditionalStrengthTraining else { return .unknown }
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
    func save(lift: UUID, endingAt end: Date) async throws -> UUID? {
        guard let session else { return nil }
        await session.stop(at: end)
        stopFollowing()
        for triesLeft in [2, 1, 0] {
            do {
                // The app may have stopped right after Health took it.
                if let saved = try await health.workout(ofLift: lift) {
                    discard()
                    return saved
                }
                let metadata = HealthKitLifts.metadata(for: lift)
                if session.builder.metadata[HKMetadataKeyExternalUUID] == nil, session.builder.endDate == nil
                {
                    try await session.builder.addMetadata(metadata)
                }
                let workout = try await session.save(endingAt: end, metadata: metadata)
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

    func askForAccess() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try? await store.requestAuthorization(
            toShare: [.workoutType(), Self.effort],
            read: [.workoutType(), Self.heartRate, HKQuantityType(.activeEnergyBurned)])
    }

    /// The same for a workout that was recorded and for a plain one. Health keeps one workout for each sync
    /// identifier of an app. The sets and weights stay out of it.
    static func metadata(for lift: UUID) -> [String: any Sendable] {
        [
            HKMetadataKeyExternalUUID: lift.uuidString, HKMetadataKeySyncIdentifier: lift.uuidString,
            HKMetadataKeySyncVersion: 1, HKMetadataKeyIndoorWorkout: true,
            HKMetadataKeyTimeZone: TimeZone.current.identifier,
        ]
    }

    func workout(ofLift lift: UUID) async throws -> UUID? {
        try await find([
            HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [lift.uuidString])
        ])?.uuid
    }

    private func find(_ conditions: [NSPredicate]) async throws -> HKWorkout? {
        let ours = [HKQuery.predicateForObjects(from: HKSource.default())] + conditions
        return try await HKSampleQueryDescriptor(
            predicates: [.workout(NSCompoundPredicate(andPredicateWithSubpredicates: ours))],
            sortDescriptors: [], limit: 1
        ).result(for: store).first
    }

    func save(lift: UUID, from start: Date, to end: Date) async throws -> UUID {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: start)
            try await builder.addMetadata(Self.metadata(for: lift))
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

    func rate(_ workout: UUID, effort: Double) async throws {
        guard let workout = try await find([HKQuery.predicateForObject(with: workout)]) else { return }
        let sample = HKQuantitySample(
            type: Self.effort, quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: effort),
            start: workout.startDate, end: workout.endDate)
        try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
    }
}
