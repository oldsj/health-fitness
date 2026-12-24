// Only in the simulator, and never in a release build: nothing here was run by anyone.
#if os(watchOS) && targetEnvironment(simulator) && DEBUG
    import Foundation
    import RunFollowing

    /// An invented runner who does what the plan says, as many times faster as you like.
    @MainActor
    final class ReplayedRun: RunSource {
        let events: AsyncStream<WorkoutSession.Event>
        private let tell: AsyncStream<WorkoutSession.Event>.Continuation
        private let timesFaster: Double
        private let part: () -> RunScript.Part.Role?
        private(set) var now = Date()
        private var seconds = 0.0
        private var km = 0.0
        private var heartRate = 95.0
        private var hasStarted = false
        private var isPaused = false

        init(timesFaster: Double, part: @escaping () -> RunScript.Part.Role?) {
            self.timesFaster = max(timesFaster, 0.1)
            self.part = part
            (events, tell) = AsyncStream.makeStream()
        }

        func tick() async throws {
            try await Task.sleep(for: .seconds(1 / timesFaster))
            now += 1
            guard hasStarted, !isPaused else { return }
            let (minutesPerKm, wanted): (Double, Double) =
                switch part() {
                case .hard, .quick: (5, 172)
                case .walk: (11, 112)
                case .recovery, .coolDown, .warmUp: (7.5, 138)
                case .run, nil: (6.5, 146)
                }
            // A little up and down, so that the screen is alive.
            let wobble = sin(seconds / 17)
            heartRate += (wanted + 5 * wobble - heartRate) / 25
            seconds += 1
            km += 1 / (minutesPerKm * 60) * (1 + 0.03 * wobble)
        }

        func prepare() {}
        func start(_ script: RunScript, at date: Date) async throws { hasStarted = true }

        func measured() -> Measured {
            Measured(km: (km, now), heartRate: (Int(heartRate.rounded()), now))
        }

        func pause() {
            isPaused = true
            tell.yield(.paused(now))
        }

        func resume() {
            isPaused = false
            tell.yield(.resumed(now))
        }

        func stop(at date: Date) async {}
        func save(_ history: RunHistory) async throws {}
        func discard() {}
        func remove(_ run: UUID) async throws {}
    }

    extension Recorder {
        /// Plays the whole flow with an invented runner: countdown, parts, cues, log and record. Every button
        /// works. Nothing is asked for, and nothing goes to Health.
        public func replay(_ script: RunScript, timesFaster: Double = 20) async {
            guard isFree else { return }
            // Not beside the real logs, or a replay that is cut off would come back as a run to keep.
            await begin(
                script, from: ReplayedRun(timesFaster: timesFaster) { [weak self] in self?.now?.part?.role },
                in: .temporaryDirectory)
        }

        /// In a run with a real session: the runner stands still, or moves again. Only a watch notices that by
        /// itself, but what follows from it is the same here.
        public func rehearseAutoPause() { liveRun?.session.rehearseAutoPause() }
    }
#endif
