#if os(watchOS)
    import CoreLocation
    import Foundation
    import HealthKit
    import RunFollowing

    /// What was measured last, and when. The run log says how many active seconds these times are.
    struct Measured {
        var km: (value: Double, at: Date)?
        var heartRate: (value: Int, at: Date)?
    }

    /// Where the time, the distance and the heart rate of a run come from: the watch, or in the simulator an
    /// invented runner.
    @MainActor
    protocol RunSource: AnyObject {
        var events: AsyncStream<WorkoutSession.Event> { get }
        var now: Date { get }
        /// Waits for a second of the run.
        func tick() async throws
        func prepare()
        func start(_ script: RunScript, at date: Date) async throws
        func measured() -> Measured
        func pause()
        func resume()
        func stop(at date: Date) async
        /// Saves it to Health. After an error it can be called again.
        func save(_ history: RunHistory) async throws
        func discard()
        /// Takes what is there of the run out of Health.
        func remove(_ run: UUID) async throws
    }

    /// A run that the watch records.
    @MainActor
    final class LiveRun: RunSource {
        let session: WorkoutSession
        private let health: RunHealth
        private let hasRoute: Bool
        /// Not after a crash or a failed try, when Health can have the run already.
        private var isFirstTry: Bool
        private var background: CLBackgroundActivitySession?
        private var route: Task<Void, Never>?

        init(isIndoor: Bool, health: RunHealth) throws {
            self.health = health
            hasRoute = !isIndoor
            isFirstTry = true
            session = try WorkoutSession(.running, isIndoor ? .indoor : .outdoor, in: health.store)
        }

        /// Goes on with a session after a crash. The route goes on too, in the same builder, unless the session
        /// was stopped.
        init(recovered session: WorkoutSession, isIndoor: Bool, health: RunHealth) {
            self.health = health
            self.session = session
            hasRoute = !isIndoor
            isFirstTry = false
            // Also the points that waited while the app was gone.
            if session.stopDate == nil { followRoute(since: session.startDate ?? .now) }
        }

        var events: AsyncStream<WorkoutSession.Event> { session.events }
        var now: Date { .now }
        var isPaused: Bool { session.isPaused }

        func tick() async throws { try await Task.sleep(for: .seconds(1)) }
        func prepare() { session.prepare() }

        func start(_ script: RunScript, at date: Date) async throws {
            try await session.start(
                at: date, metadata: health.metadata(for: script, in: TimeZone.current.identifier))
            followRoute(since: date)
        }

        func pause() { session.pause() }
        func resume() { session.resume() }

        /// The numbers of the builder, which are the ones that Health gets. We never add up a distance.
        func measured() -> Measured {
            func last(_ statistics: HKStatistics) -> Date {
                statistics.mostRecentQuantityDateInterval()?.end ?? statistics.endDate
            }
            var measured = Measured()
            if let distance = session.builder.statistics(for: RunHealth.distance),
                let sum = distance.sumQuantity()
            {
                measured.km = (sum.doubleValue(for: .meterUnit(with: .kilo)), last(distance))
            }
            if let heartRate = session.builder.statistics(for: RunHealth.heartRate),
                let rate = heartRate.mostRecentQuantity()
            {
                let beats = rate.doubleValue(for: .count().unitDivided(by: .minute()))
                measured.heartRate = (Int(beats.rounded()), last(heartRate))
            }
            return measured
        }

        func stop(at date: Date) async {
            route?.cancel()
            background?.invalidate()
            await session.stop(at: date)
        }

        func save(_ history: RunHistory) async throws {
            let isFirst = isFirstTry
            isFirstTry = false
            try await health.saveOnce(history, isFirstTry: isFirst) { [session, health] metadata in
                let known = session.builder.workoutEvents
                try await session.save(
                    endingAt: history.record.endedAt,
                    events: health.pauses(of: history, notIn: known) + health.segments(of: history),
                    metadata: metadata)
            }
            // If it was there already, because the app crashed right after saving it.
            session.end()
        }

        func discard() { session.discard() }
        func remove(_ run: UUID) async throws { try await health.delete(run) }

        /// Hands each point to Health and keeps none. A point is never logged, saved or shown.
        private func followRoute(since start: Date) {
            guard hasRoute, health.canSaveRoute else { return }
            // Keeps the location coming with the wrist down.
            background = CLBackgroundActivitySession()
            route = Task { [session] in
                var builder: HKWorkoutRouteBuilder?
                do {
                    for try await update in CLLocationUpdate.liveUpdates(.fitness) {
                        // Apple's advice is to leave out what is more than 50 m off.
                        guard let point = update.location, (0...50).contains(point.horizontalAccuracy),
                            point.timestamp >= start, !session.isPaused
                        else { continue }
                        // Made with the first point, so that a run without location has no empty route.
                        builder =
                            builder ?? session.builder.seriesBuilder(for: .workoutRoute())
                            as? HKWorkoutRouteBuilder
                        try await builder?.insertRouteData([point])
                    }
                } catch {
                    // The run goes on without the rest of its route.
                }
            }
        }
    }
#endif
