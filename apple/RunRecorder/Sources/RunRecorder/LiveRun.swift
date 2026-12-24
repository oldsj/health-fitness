#if os(watchOS)
    import CoreLocation
    import Foundation
    import HealthKit
    import RunFollowing

    /// Where the time, the distance and the heart rate of a run come from: the watch, or in the simulator an
    /// invented runner.
    @MainActor
    protocol RunSource: AnyObject {
        var events: AsyncStream<WorkoutSession.Event> { get }
        var now: Date { get }
        /// Waits for a second of the run.
        func tick() async throws
        func prepare()
        func start(at date: Date) async throws
        func reading() -> RunFollower.Reading
        func pause()
        func resume()
        func stop(at date: Date) async
        /// Saves it to Health.
        func save(_ history: RunHistory) async throws
        func discard()
    }

    /// A run that the watch records.
    @MainActor
    final class LiveRun: RunSource {
        private let session: WorkoutSession
        private let health: RunHealth
        private let hasRoute: Bool
        private var background: CLBackgroundActivitySession?
        private var route: Task<Void, Never>?

        init(isIndoor: Bool, health: RunHealth) throws {
            self.health = health
            hasRoute = !isIndoor
            session = try WorkoutSession(.running, isIndoor ? .indoor : .outdoor, in: health.store)
        }

        /// Goes on with a session after a crash. The route goes on too, in the same builder.
        init(recovered session: WorkoutSession, isIndoor: Bool, health: RunHealth) {
            self.health = health
            self.session = session
            hasRoute = !isIndoor
            // Also the points that waited while the app was gone.
            followRoute(since: session.startDate ?? .now)
        }

        var events: AsyncStream<WorkoutSession.Event> { session.events }
        var now: Date { .now }
        var isPaused: Bool { session.isPaused }

        func tick() async throws { try await Task.sleep(for: .seconds(1)) }
        func prepare() { session.prepare() }

        func start(at date: Date) async throws {
            try await session.start(at: date)
            followRoute(since: date)
        }

        func pause() { session.pause() }
        func resume() { session.resume() }

        /// The numbers of the builder, which are the ones that Health gets. We never add up a distance.
        func reading() -> RunFollower.Reading {
            let builder = session.builder
            let distance = builder.statistics(for: RunHealth.distance)
            let heartRate = builder.statistics(for: RunHealth.heartRate)
            func seconds(_ statistics: HKStatistics) -> Double {
                builder.elapsedTime(
                    at: statistics.mostRecentQuantityDateInterval()?.end ?? statistics.endDate)
            }
            return RunFollower.Reading(
                seconds: builder.elapsedTime(at: .now),
                distance: distance.flatMap { distance in
                    distance.sumQuantity().map {
                        RunMark(seconds: seconds(distance), km: $0.doubleValue(for: .meterUnit(with: .kilo)))
                    }
                },
                heartRate: heartRate?.mostRecentQuantity().map {
                    Int($0.doubleValue(for: .count().unitDivided(by: .minute())).rounded())
                },
                heartRateSeconds: heartRate.map(seconds))
        }

        func stop(at date: Date) async {
            route?.cancel()
            background?.invalidate()
            await session.stop(at: date)
        }

        func save(_ history: RunHistory) async throws {
            try await session.save(
                endingAt: history.record.endedAt, events: health.segments(of: history),
                metadata: health.metadata(for: history.script))
        }

        func discard() { session.discard() }

        /// Hands each point to Health and keeps none. A point is never logged, saved or shown.
        private func followRoute(since start: Date) {
            guard hasRoute else { return }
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
