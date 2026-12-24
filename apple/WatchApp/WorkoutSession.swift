// Step 44 has one like it for runs in apple/RunRecorder. It joins the two.

#if os(watchOS)
    import Foundation
    import HealthKit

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

        /// The session that was going on when the app crashed or was closed. `nil` when there was none, or when
        /// it hadn't begun. An error means that nobody knows.
        public static func recovered(in store: HKHealthStore) async throws -> WorkoutSession? {
            guard let session = try await store.recoverActiveWorkoutSession() else { return nil }
            guard session.associatedWorkoutBuilder().startDate != nil else {
                session.end()
                return nil
            }
            return WorkoutSession(session, in: store)
        }

        public var activity: HKWorkoutActivityType { session.workoutConfiguration.activityType }
        public var startDate: Date? { builder.startDate }
        public var isPaused: Bool { session.state == .paused }

        /// Warms up the sensors. Call it before a countdown.
        public func prepare() { session.prepare() }

        /// - Parameter metadata: Is there from the start on, so that a crash can't separate it from the workout.
        public func start(at date: Date, metadata: [String: any Sendable]) async throws {
            session.startActivity(with: date)
            try await builder.beginCollection(at: date)
            // `save` adds it again. The recording goes on without it.
            try? await builder.addMetadata(metadata)
        }

        public func pause() { session.pause() }
        public func resume() { session.resume() }

        /// Ends the measuring. The app keeps running in the background until `save` or `discard`.
        public func stop(at date: Date) async {
            guard session.state != .stopped, session.state != .ended else { return }
            session.stopActivity(with: date)
            // The last samples come in until it has stopped. That takes a moment.
            for _ in 0..<100 where session.state != .stopped && session.state != .ended {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }

        /// Saves it to Health and then ends the session. `nil` means that it is saved, and can't be read because
        /// the watch is locked. After an error everything is still here for another try.
        @discardableResult
        public func save(
            endingAt date: Date, events: [HKWorkoutEvent] = [], metadata: [String: any Sendable]
        ) async throws -> HKWorkout? {
            // Nothing can be added once the collection has ended.
            if builder.endDate == nil {
                try await builder.addMetadata(metadata)
                // Without its parts it is still the workout.
                if !events.isEmpty { try? await builder.addWorkoutEvents(events) }
                try await builder.endCollection(at: date)
            }
            let workout = try await builder.finishWorkout()
            session.end()
            return workout
        }

        /// Ends it without a workout in Health.
        public func discard() {
            session.end()
            builder.discardWorkout()
        }

        /// HealthKit calls this on a queue of its own.
        private final class Listener: NSObject, HKWorkoutSessionDelegate, Sendable {
            private let events: AsyncStream<Event>.Continuation

            init(_ events: AsyncStream<Event>.Continuation) { self.events = events }

            func workoutSession(
                _ session: HKWorkoutSession, didChangeTo state: HKWorkoutSessionState,
                from old: HKWorkoutSessionState, date: Date
            ) {
                switch state {
                case .paused: events.yield(.paused(date))
                case .running: if old == .paused { events.yield(.resumed(date)) }
                case .ended: events.yield(.ended)
                default: break
                }
            }

            func workoutSession(_ session: HKWorkoutSession, didFailWithError error: any Error) {
                events.yield(.ended)
            }

            func workoutSession(_ session: HKWorkoutSession, didGenerate event: HKWorkoutEvent) {
                switch event.type {
                case .pauseOrResumeRequest: events.yield(.pauseOrResumeRequested)
                case .motionPaused: events.yield(.paused(event.dateInterval.start))
                case .motionResumed: events.yield(.resumed(event.dateInterval.start))
                default: break
                }
            }
        }
    }
#endif
