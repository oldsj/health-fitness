import AppLogic
import Foundation
import HealthKit
import OSLog
import Observation
import RunRecorder
import WatchKit

/// Records a lift for Apple Health: heart rate, and one workout at the end. It also keeps the app running
/// with the wrist down, which the reminder at the end of a rest needs.
///
/// The lift never waits for it. Without access, or when another app takes over the watch's one session, the
/// sets are logged all the same.
@Observable @MainActor
final class LiftRecorder {
    /// What the app knows about the heart rate. Health never says that the user doesn't let it be read, so that isn't
    /// here: then no beat comes, as with a loose band.
    enum Heart: Equatable {
        case beats(Int)
        /// It has only just begun.
        case waiting
        case none(Reason)

        enum Reason {
            /// The app may not save workouts, and without that nothing is measured.
            case refused
            case notStarted
            case takenOver
            /// The system ended it and didn't say that it was for another app.
            case ended
            /// It is on, and no beat came for a while.
            case noBeat
            /// Nothing is wrong: after a long break, or a restart of the app, it begins with the next set.
            case untilNextSet
        }
    }

    private(set) var heart = Heart.waiting

    let health = HealthKitLifts()
    /// The measuring begins or ends, also by itself.
    @ObservationIgnored var hasChanged: () -> Void = {}
    @ObservationIgnored private var session: WorkoutSession?
    @ObservationIgnored private var following: [Task<Void, Never>] = []
    @ObservationIgnored private var tries = RecordingTries()
    @ObservationIgnored private var followedSince = Date.now
    @ObservationIgnored private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "LiftRecorder", category: "LiftRecorder")

    /// Longer than the gaps that a watch on a wrist leaves.
    private static let longestGap = 60.0
    /// Has the ID of the lift whose recording the system ended, for after a restart of the app.
    private static let endedFile = URL.cachesDirectory.appending(path: "ended-recording")

    init() {
        let left = WKApplication.didEnterBackgroundNotification
        NotificationCenter.default.addObserver(forName: left, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tries.left() }
        }
    }

    var startDate: Date? { session?.startDate }
    /// It measures nothing more, and only has to be saved.
    var isStopped: Bool { session?.stopDate != nil }
    /// The app runs with the wrist down.
    var isMeasuring: Bool { session?.isRunning == true }
    /// The lift that is being recorded.
    var liftID: UUID? {
        (session?.builder.metadata[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init)
    }

    /// It didn't start, or broke before the first beat.
    var hasFailed: Bool { session == nil && tries.failure != nil }

    func mayStart(_ moment: RecordingTries.Moment) -> Bool {
        tries.mayTry(moment, isRefused: health.isRefused)
    }

    func start(_ lift: UUID, at date: Date) async {
        guard session == nil else { return }
        heart = .waiting
        do {
            let new = try WorkoutSession(.traditionalStrengthTraining, .indoor, in: health.store)
            session = new
            follow(new)
            try await new.start(at: date, metadata: HealthKitLifts.metadata(for: lift, version: 1))
            // It can have broken meanwhile.
            guard session === new else { return }
            tries = RecordingTries()
            hasChanged()
        } catch {
            failed("start", error)
        }
    }

    enum Recovery {
        case found, none
        /// HealthKit failed, or a run is being recorded. There may be a session of a lift.
        case unknown
    }

    /// Goes on with the session from before a crash.
    ///
    /// - Parameter lift: The one that is going on.
    func recover(_ lift: UUID?) async -> Recovery {
        if session != nil { return .found }
        if let lift, (try? String(contentsOf: Self.endedFile, encoding: .utf8)) == lift.uuidString {
            // The other app may still have the watch's one session.
            tries.failed(.ended)
            heart = .none(.ended)
        } else if tries.failure == nil {
            heart = .none(.untilNextSet)
        }
        do {
            guard let old = try await WorkoutSession.recovered(.traditionalStrengthTraining, in: health.store)
            else { return .none }
            session = old
            follow(old)
            hasChanged()
            return .found
        } catch {
            note("recover", error)
            return .unknown
        }
    }

    /// A run had to be saved first, and couldn't.
    func waitForNextSet() {
        guard session == nil else { return }
        (tries, heart) = (RecordingTries(), .none(.untilNextSet))
    }

    private func failed(_ what: String, _ error: any Error) {
        note(what, error)
        stopFollowing()
        session?.discard()
        session = nil
        try? FileManager.default.removeItem(at: Self.endedFile)
        let isRefused = health.isRefused
        tries.failed(isRefused ? .refused : .init(error))
        heart = .none(isRefused ? .refused : .notStarted)
        hasChanged()
    }

    /// Never anything of the lift itself.
    private func note(_ what: String, _ error: any Error) {
        let error = error as NSError
        logger.error(
            "\(what, privacy: .public): \(error.domain, privacy: .public) \(error.code, privacy: .public)")
    }

    func pause() { session?.pause() }
    func resume() {
        session?.resume()
        followedSince = .now
    }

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
        (heart, followedSince) = (.waiting, .now)
        following = [
            Task { [weak self] in
                for await event in session.events {
                    if case .ended = event, let self, self.session === session { hasEnded(session) }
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
        following = []
        if tries.failure != .ended { heart = .none(.untilNextSet) }
    }

    /// The system ended it. What was measured until then is saved with the lift.
    private func hasEnded(_ session: WorkoutSession) {
        let error = session.failure
        let isTakenOver = (error as? HKError)?.code == .errorAnotherWorkoutSessionStarted
        // It never worked, so there is nothing to keep, and it may start again.
        if let error, !isTakenOver, lastBeat(of: session) == nil { return failed("session", error) }
        if let error { note("ended", error) }
        if tries.failure != .ended {
            tries.failed(.ended)
            try? liftID?.uuidString.write(to: Self.endedFile, atomically: true, encoding: .utf8)
            hasChanged()
        }
        heart = .none(isTakenOver ? .takenOver : .ended)
    }

    private func lastBeat(of session: WorkoutSession) -> (beats: Int, at: Date)? {
        let all = session.builder.statistics(for: HealthKitLifts.heartRate)
        guard let last = all?.mostRecentQuantity(), let at = all?.mostRecentQuantityDateInterval()?.end
        else { return nil }
        return (Int(last.doubleValue(for: .count().unitDivided(by: .minute())).rounded()), at)
    }

    private func readHeartRate(of session: WorkoutSession) {
        guard tries.failure != .ended else { return }
        let last = lastBeat(of: session)
        let now: Heart =
            if let last, Date.now.timeIntervalSince(last.at) < Self.longestGap {
                .beats(last.beats)
            } else if Date.now.timeIntervalSince(followedSince) < Self.longestGap { .waiting } else {
                .none(.noBeat)
            }
        if heart != now { heart = now }
    }
}

extension RecordingTries.Failure {
    fileprivate init(_ error: any Error) {
        switch (error as? HKError)?.code {
        case .errorAuthorizationDenied, .errorRequiredAuthorizationDenied: self = .refused
        case .errorDatabaseInaccessible, .errorBackgroundWorkoutSessionNotAllowed: self = .tooEarly
        default: self = .other
        }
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
        // Health doesn't always say. Without an answer about workouts nothing can be measured, so it is asked for.
        return status == .shouldRequest || store.authorizationStatus(for: .workoutType()) == .notDetermined
    }

    /// The user doesn't let the app save workouts. Of what it may only read, Health doesn't say so.
    var isRefused: Bool { store.authorizationStatus(for: .workoutType()) == .sharingDenied }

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
