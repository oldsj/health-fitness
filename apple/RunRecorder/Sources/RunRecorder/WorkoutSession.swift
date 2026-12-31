#if os(watchOS)
    import Foundation
    import HealthKit
    import Synchronization

    /// A workout that the watch is recording: Apple's session with its builder and its live data.
    ///
    /// Nothing here knows about runs, so the lift logger can start, recover and end a workout with it too.
    @MainActor
    public final class WorkoutSession {
        public enum Event: Sendable {
            /// By the app, or by Auto-Pause if that is on in the watch's settings.
            case paused(Date)
            case resumed(Date)
            /// The user pressed both buttons. The app has to pause or resume.
            case pauseOrResumeRequested
            /// The system ended it, for example because another app started a workout.
            case ended
        }

        public let builder: HKLiveWorkoutBuilder
        public let events: AsyncStream<Event>
        private let session: HKWorkoutSession
        private let listener: Listener

        private init(_ session: HKWorkoutSession, in store: HKHealthStore) {
            let (events, continuation) = AsyncStream.makeStream(of: Event.self)
            self.events = events
            self.session = session
            builder = session.associatedWorkoutBuilder()
            listener = Listener(continuation)
            builder.dataSource = HKLiveWorkoutDataSource(
                healthStore: store, workoutConfiguration: session.workoutConfiguration)
            session.delegate = listener
        }

        public convenience init(
            _ activity: HKWorkoutActivityType, _ place: HKWorkoutSessionLocationType, in store: HKHealthStore
        ) throws {
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = activity
            configuration.locationType = place
            self.init(try HKWorkoutSession(healthStore: store, configuration: configuration), in: store)
        }

        /// Another kind of workout is being recorded, for example a lift while the runs look for theirs.
        public struct AnotherKind: Error {}

        /// Found by a part of the app that it doesn't belong to. Health gives a session only to the first one who
        /// asks, and has an error for the next, so it waits here for the part that records its kind.
        private static var waiting: HKWorkoutSession?

        /// The session that was there when the app crashed or was closed. It may be running, paused or stopped.
        ///
        /// `nil` when there was none, or when it hadn't begun. `AnotherKind` when it belongs to another part of
        /// the app, which gets it when it asks. Any other error says nothing about whether there is one, so don't
        /// save a copy of the workout after it.
        public static func recovered(
            _ activity: HKWorkoutActivityType, in store: HKHealthStore
        ) async throws -> WorkoutSession? {
            if waiting == nil {
                try Rehearsal.reach(.recovering)
                if let found = try await store.recoverActiveWorkoutSession() { waiting = found }
            }
            guard let session = waiting, session.state != .ended else {
                waiting = nil
                return nil
            }
            guard session.workoutConfiguration.activityType == activity else { throw AnotherKind() }
            waiting = nil
            let builder = session.associatedWorkoutBuilder()
            guard let start = session.startDate ?? builder.startDate else {
                // It crashed in the countdown.
                session.end()
                return nil
            }
            let recovered = WorkoutSession(session, in: store)
            // It crashed between the two steps of `start`.
            if builder.startDate == nil, session.state == .running || session.state == .paused {
                try? await builder.beginCollection(at: start)
            }
            // Auto-Pause doesn't pause the session, so only the last event says that it was on.
            if session.state == .running, let last = recovered.pauses.last, last.isPause {
                recovered.listener.isStandingStill.withLock { $0 = true }
            }
            return recovered
        }

        public var activity: HKWorkoutActivityType { session.workoutConfiguration.activityType }
        public var isIndoor: Bool { session.workoutConfiguration.locationType == .indoor }
        public var startDate: Date? { session.startDate ?? builder.startDate }
        /// When it was stopped, if it was. It can only be saved or discarded then.
        public var stopDate: Date? { session.state == .stopped ? session.endDate ?? .now : nil }
        /// Why the system ended it, if it said so. For example `errorAnotherWorkoutSessionStarted`.
        public var failure: (any Error)? { listener.failure.withLock { $0 } }
        /// It measures, or is paused. Only then does the app go on with the wrist down.
        public var isRunning: Bool { session.state == .running || session.state == .paused }
        /// By the app or by Auto-Pause.
        public var isPaused: Bool { session.state == .paused || listener.isStandingStill.withLock { $0 } }

        /// Each pause and each end of one until now, also those from before a crash.
        public var pauses: [(date: Date, isPause: Bool)] {
            builder.workoutEvents.compactMap { event -> (date: Date, isPause: Bool)? in
                switch event.type {
                case .pause, .motionPaused: (event.dateInterval.start, true)
                case .resume, .motionResumed: (event.dateInterval.start, false)
                default: nil
                }
            }
            .sorted { $0.date < $1.date }
        }

        /// Warms up the sensors. Call it before a countdown.
        public func prepare() { session.prepare() }

        /// - Parameter metadata: For the workout. If the app loses its own data, the session still says with it
        ///   whose it is.
        public func start(at date: Date, metadata: [String: any Sendable] = [:]) async throws {
            session.startActivity(with: date)
            try Rehearsal.reach(.started)
            try await builder.beginCollection(at: date)
            if !metadata.isEmpty { try? await builder.addMetadata(metadata) }
        }

        public func pause() { session.pause() }

        public func resume() {
            if session.state == .paused {
                session.resume()
            } else {
                // Auto-Pause doesn't pause the session, so there is nothing to resume in it.
                listener.standStill(false, at: .now, in: session)
            }
        }

        /// Ends the measuring. The app keeps running in the background until `save`, `end` or `discard`.
        public func stop(at date: Date) async {
            guard session.state != .stopped, session.state != .ended else { return }
            session.stopActivity(with: date)
            // The last samples come in until it has stopped. That takes a moment.
            for _ in 0..<100 where session.state != .stopped && session.state != .ended {
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? Rehearsal.reach(.stopped)
        }

        /// Saves it to Health and then ends the session. `nil` means that it is saved, and can't be read because
        /// the watch is locked.
        ///
        /// After an error the session is still there with all that it measured. Call it again, or `discard`.
        @discardableResult
        public func save(
            endingAt date: Date, events: [HKWorkoutEvent] = [], metadata: [String: any Sendable]
        ) async throws -> HKWorkout? {
            // The builder takes nothing more once its collection has ended.
            if builder.endDate == nil {
                try await builder.addMetadata(metadata)
                let there = builder.workoutEvents
                let new = events.filter { event in
                    !there.contains { $0.type == event.type && $0.dateInterval == event.dateInterval }
                }
                // Without its parts it is still the workout.
                if !new.isEmpty { try? await builder.addWorkoutEvents(new) }
                try await builder.endCollection(at: date)
            }
            try Rehearsal.reach(.finishing)
            let workout = try await builder.finishWorkout()
            try? Rehearsal.reach(.finished)
            session.end()
            return workout
        }

        /// Ends a session whose workout is in Health already.
        public func end() { session.end() }

        /// Ends it without a workout in Health.
        public func discard() {
            session.end()
            builder.discardWorkout()
        }

        #if DEBUG && targetEnvironment(simulator)
            /// As if Auto-Pause had noticed that the runner stands still, or moves again.
            func rehearseAutoPause() {
                let isStill = listener.isStandingStill.withLock { $0 }
                listener.workoutSession(
                    session,
                    didGenerate: HKWorkoutEvent(
                        type: isStill ? .motionResumed : .motionPaused,
                        dateInterval: DateInterval(start: .now, duration: 0), metadata: nil))
            }
        #endif

        /// HealthKit calls this on a queue of its own.
        private final class Listener: NSObject, HKWorkoutSessionDelegate, Sendable {
            private let events: AsyncStream<Event>.Continuation
            /// Auto-Pause is on right now, and the session itself isn't paused.
            let isStandingStill = Mutex(false)
            let failure = Mutex<(any Error)?>(nil)

            init(_ events: AsyncStream<Event>.Continuation) { self.events = events }

            func workoutSession(
                _ session: HKWorkoutSession, didChangeTo state: HKWorkoutSessionState,
                from old: HKWorkoutSessionState, date: Date
            ) {
                switch state {
                case .paused: events.yield(.paused(date))
                case .running:
                    guard old == .paused else { return }
                    isStandingStill.withLock { $0 = false }
                    events.yield(.resumed(date))
                case .ended: events.yield(.ended)
                default: break
                }
            }

            func workoutSession(_ session: HKWorkoutSession, didFailWithError error: any Error) {
                failure.withLock { $0 = error }
                events.yield(.ended)
            }

            func workoutSession(_ session: HKWorkoutSession, didGenerate event: HKWorkoutEvent) {
                switch event.type {
                case .pauseOrResumeRequest: events.yield(.pauseOrResumeRequested)
                case .motionPaused: standStill(true, at: event.dateInterval.start, in: session)
                case .motionResumed: standStill(false, at: event.dateInterval.start, in: session)
                default: break
                }
            }

            /// Auto-Pause pauses neither the session nor its builder, so Health would count the time as running.
            /// The builder gets a pause of its own for it, but not inside a pause of the session.
            func standStill(_ isStill: Bool, at date: Date, in session: HKWorkoutSession) {
                guard session.state == .running else { return }
                let isNew = isStandingStill.withLock { was in
                    defer { was = isStill }
                    return was != isStill
                }
                guard isNew else { return }
                let event = HKWorkoutEvent(
                    type: isStill ? .pause : .resume, dateInterval: DateInterval(start: date, duration: 0),
                    metadata: nil)
                session.associatedWorkoutBuilder().addWorkoutEvents([event]) { _, _ in }
                events.yield(isStill ? .paused(date) : .resumed(date))
            }
        }
    }
#endif
