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
            /// The lift was started on the phone, so the watch had no moment to ask for Health.
            case notAsked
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
        newID ?? (session?.builder.metadata[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init)
    }
    /// What `goOn` said about this session.
    @ObservationIgnored private var newID: UUID?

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

    /// The phone had started the same lift while they were apart, and both are one now. The recording goes on.
    func goOn(as lift: UUID) async {
        guard let session else { return }
        newID = lift
        // For after a crash. Saving the workout does it again.
        try? await session.builder.addMetadata(HealthKitLifts.metadata(for: lift, version: 1))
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
    func waitForNextSet() { wait(.untilNextSet) }
    /// The screen of the lift has the question.
    func waitForAccess() { wait(.notAsked) }

    private func wait(_ reason: Heart.Reason) {
        guard session == nil else { return }
        (tries, heart) = (RecordingTries(), .none(reason))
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
        (heart, followedSince, newID) = (.waiting, .now, nil)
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
