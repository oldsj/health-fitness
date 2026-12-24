#if os(watchOS)
    import Foundation
    import HealthKit
    import Observation
    import RunFollowing
    import WatchKit

    /// Records a run with the steps from the plan. One for the whole app, made at launch.
    ///
    /// A screen shows `phase` and `now`, and calls the functions for its buttons.
    @MainActor @Observable
    public final class Recorder {
        public enum Phase: Hashable, Sendable {
            case idle
            /// Asks for access and gets the sensors ready.
            case starting
            /// 3, 2, 1. `skipCountdown` for a tap.
            case countdown(Int)
            /// `now` has the rest.
            case running
            /// Shorter than a minute, or the watch went off in the middle of it. Then `keep` or `drop`.
            case askingToKeep(RunRecord)
            case saving
            /// If something wasn't saved, the log stays and `recover` tries again at the next launch.
            case saved(RunRecord, isComplete: Bool)
            case failed(Problem)
        }

        public enum Problem: Hashable, Sendable {
            /// The run can't be saved to Health, so Apple's Workout app has to record it.
            case healthRefused
            case notStarted
        }

        public private(set) var phase = Phase.idle
        /// What the run screen shows. It changes about once a second.
        public private(set) var now: RunNow?
        /// The run goes on after a crash, after this many seconds without a line in its log. "Carried on", for
        /// a moment.
        public private(set) var carriedOnAfter: Double?
        /// The user said no to location. The run is recorded without a route.
        public private(set) var isWithoutLocation = false
        /// Another app started a workout, which ended ours.
        public private(set) var wasEndedBySystem = false

        /// A run is going on, or there is something to say about one: the run screens show.
        public var isOn: Bool {
            switch phase {
            case .idle, .failed: false
            default: true
            }
        }

        @ObservationIgnored private let folder: URL
        @ObservationIgnored private let health: RunHealth
        @ObservationIgnored private let saveRecord: (RunRecord) throws -> Void
        @ObservationIgnored private var follower: RunFollower?
        @ObservationIgnored private var log: RunLog?
        /// `nil` for a run that is only a log.
        @ObservationIgnored private var source: (any RunSource)?
        @ObservationIgnored private var tasks: [Task<Void, Never>] = []
        @ObservationIgnored private var countdown: Task<Void, Never>?
        @ObservationIgnored private var isRecovering = false

        /// - Parameters:
        ///   - folder: Where the app keeps its data. The logs go in `Runs`, with the folder's file protection.
        ///   - metadata: Put on every workout, for example to mark it as a test.
        ///   - save: Puts the run in our database. It can come again with the same ID, and then replaces it.
        public init(
            in folder: URL, metadata: [String: any Sendable] = [:], save: @escaping (RunRecord) throws -> Void
        ) {
            self.folder = folder.appending(path: "Runs", directoryHint: .isDirectory)
            health = RunHealth(metadata: metadata)
            saveRecord = save
        }

        // MARK: Start

        /// Whether the next start asks for Health or location. Say why on a screen of our own first.
        public func needsToAsk() async -> Bool { await health.needsToAsk() }

        /// Counts down and starts. It comes back when the run is going, or has failed to.
        public func start(_ script: RunScript) async {
            guard isFree else { return }
            phase = .starting
            guard await health.ask() else {
                phase = .failed(.healthRefused)
                return
            }
            isWithoutLocation = script.isIndoor ? false : await !health.askForLocation()
            guard let source = try? LiveRun(isIndoor: script.isIndoor, health: health) else {
                phase = .failed(.notStarted)
                return
            }
            await begin(script, from: source, in: folder)
        }

        public func skipCountdown() { countdown?.cancel() }

        func begin(_ script: RunScript, from source: any RunSource, in folder: URL) async {
            (carriedOnAfter, wasEndedBySystem, now) = (nil, false, nil)
            phase = .countdown(3)
            source.prepare()
            let countdown = Task {
                for left in [3, 2, 1] {
                    phase = .countdown(left)
                    do { try await source.tick() } catch { return }
                }
            }
            self.countdown = countdown
            await countdown.value

            Self.make(folder)
            let startedAt = source.now
            var log = RunLog(in: folder, script: script, startedAt: startedAt, timeZone: .current)
            // The run goes on without a file. The next line tries again.
            try? log.add([], at: startedAt)
            self.log = log
            do {
                try await source.start(at: startedAt)
            } catch {
                source.discard()
                try? log.delete()
                self.log = nil
                phase = .failed(.notStarted)
                return
            }
            follow(RunFollower(script), from: source)
        }

        /// Nothing is going on, so a run can start.
        var isFree: Bool {
            guard !isRecovering else { return false }
            return switch phase {
            case .idle, .saved, .failed: true
            default: false
            }
        }

        // MARK: During the run

        public func pause() { if phase == .running { source?.pause() } }
        public func resume() { if phase == .running { source?.resume() } }
        /// A part that ends by a tap.
        public func next() { tap(.next) }
        public func skip() { tap(.skip) }
        public func oneMore() { tap(.oneMore) }

        /// Ends the steps, and nothing is cued anymore. The way back is still recorded. After an emergency sign
        /// call `end` too.
        public func somethingFeelsWrong() { tap(.feelsWrong) }

        /// Ask once before it if the plan isn't done.
        public func end() {
            guard phase == .running else { return }
            tap(.end)
            phase = .saving
            Task { await finish() }
        }

        private func tap(_ event: RunFollower.Event) {
            guard phase == .running else { return }
            read()
            tell(event)
        }

        private func follow(_ follower: RunFollower, from source: any RunSource) {
            self.follower = follower
            self.source = source
            now = follower.now
            phase = .running
            tasks = [
                Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await source.tick() } catch { return }
                        guard let self, phase == .running else { return }
                        read()
                    }
                },
                Task { [weak self] in
                    for await event in source.events { self?.handle(event) }
                },
            ]
        }

        private func handle(_ event: WorkoutSession.Event) {
            guard phase == .running, let source else { return }
            switch event {
            case .paused(let date):
                read()
                tell(.pause, at: date)
            case .resumed(let date): tell(.resume, at: date)
            case .pauseOrResumeRequested:
                if follower?.state.isPaused == true { source.resume() } else { source.pause() }
            case .ended:
                wasEndedBySystem = true
                end()
            }
        }

        private func read() {
            guard let source else { return }
            tell(.reading(source.reading()))
        }

        private func tell(_ event: RunFollower.Event, at date: Date? = nil) {
            guard let source, let cues = follower?.take(event) else { return }
            // On disk before it is felt, so that a crash never repeats or forgets a part.
            try? log?.add(follower?.takeSteps() ?? [], at: date ?? source.now)
            now = follower?.now
            for cue in cues { WKInterfaceDevice.current().play(cue.haptic) }
        }

        // MARK: The end

        private func finish() async {
            guard let source, let log else { return }
            for task in tasks { task.cancel() }
            await source.stop(at: log.history.lastLineAt)
            let record = log.history.record
            if record.activeSeconds < 60, record.end != .feltWrong {
                phase = .askingToKeep(record)
            } else {
                await save()
            }
        }

        public func keep() async {
            guard case .askingToKeep = phase else { return }
            if source == nil { try? log?.endAsLost() }
            await save()
        }

        public func drop() {
            guard case .askingToKeep = phase else { return }
            source?.discard()
            try? log?.delete()
            forget()
            phase = .idle
        }

        /// To our database first, then to Health. The log goes when both have it.
        private func save() async {
            guard let log else { return }
            phase = .saving
            let record = log.history.record
            var isComplete = true
            do { try saveRecord(record) } catch { isComplete = false }
            do {
                if let source {
                    try await source.save(log.history)
                } else {
                    try await health.save(rebuilt: log.history)
                }
            } catch { isComplete = false }
            if isComplete { try? log.delete() }
            forget()
            phase = .saved(record, isComplete: isComplete)
        }

        private func forget() {
            for task in tasks { task.cancel() }
            (follower, log, source, tasks) = (nil, nil, nil, [])
        }

        /// "How hard was it?" From 1 to 10, on the workout in Health.
        public func rate(_ record: RunRecord, effort: Int) async throws {
            try await health.rate(record.id, effort: effort)
        }

        /// Back to `idle` after the last screen.
        public func done() { if isFree { (phase, now) = (.idle, nil) } }

        // MARK: After a crash

        /// Call it at every launch, and when the system says that there is a workout to recover. It goes on with
        /// a run that was interrupted, asks about one that was lost, and saves what wasn't saved.
        ///
        /// - Parameter plain: What to go on with if the log can't be read: a script without steps and with
        ///   today's limit.
        public func recover(orElse plain: RunScript? = nil) async {
            // A run that looked lost at launch may be there after all when the system calls.
            guard phase == .idle || source == nil && log != nil, !isRecovering else { return }
            isRecovering = true
            defer { isRecovering = false }
            var logs = RunLog.files(in: folder).compactMap { url -> RunLog? in
                if let log = try? RunLog(reading: url) { return log }
                // Without its first line nobody can tell what it was.
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            logs.sort { $0.history.startedAt > $1.history.startedAt }
            if let session = try? await WorkoutSession.recovered(in: health.store),
                session.activity == .running
            {
                let start = session.startDate ?? .now
                let found = logs.first { abs($0.history.startedAt.timeIntervalSince(start)) < 5 }
                let script = plain ?? RunScript(title: "Run", unit: .km, parts: [])
                return await goOn(
                    with: found ?? RunLog(in: folder, script: script, startedAt: start, timeZone: .current),
                    in: session)
            }
            for log in logs where log.history.state.end != nil {
                self.log = log
                await save()
                // Nobody has to see that it worked now.
                phase = .idle
            }
            if let log = logs.first(where: { $0.history.state.end == nil }) {
                self.log = log
                phase = .askingToKeep(log.history.record)
            }
        }

        private func goOn(with log: RunLog, in session: WorkoutSession) async {
            self.log = log
            let source = LiveRun(recovered: session, isIndoor: log.history.script.isIndoor, health: health)
            self.source = source
            guard log.history.state.end == nil else { return await finish() }
            carriedOnAfter = source.now.timeIntervalSince(log.history.lastLineAt)
            follow(log.history.follower, from: source)
            // It may have been paused or resumed while the app was gone.
            if source.isPaused != log.history.state.isPaused { tell(source.isPaused ? .pause : .resume) }
            read()
        }

        /// It gets the protection of the folder that it is in, and stays out of backups.
        private static func make(_ folder: URL) {
            var folder = folder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
    }

    extension RunFollower.Cue {
        /// Short ones: the heart rate isn't measured while one plays.
        fileprivate var haptic: WKHapticType {
            switch self {
            case .getReady: .click
            case .go: .directionUp
            case .easeOff: .directionDown
            case .thatsTheRun: .success
            case .todaysLimit: .notification
            }
        }
    }
#endif
