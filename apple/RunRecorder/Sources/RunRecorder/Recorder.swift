#if os(watchOS)
    import Foundation
    import HealthKit
    import OSLog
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
            /// If something wasn't saved, the log stays, and it tries again after `done`.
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
        /// The run goes on after a crash, after this many seconds of running without a line in its log.
        /// "Carried on", for a moment.
        public private(set) var carriedOnAfter: Double?
        /// The user said no to location. The run is recorded without a route.
        public private(set) var isWithoutLocation = false
        /// Another app started a workout, which ended ours.
        public private(set) var wasEndedBySystem = false
        /// Who asked for the look that found the run after a crash.
        public private(set) var foundAfter: Call?
        /// The log of a run can't be understood. It is kept for a later version. `noted` when the user knows.
        public private(set) var hasUnreadRun = false

        /// A run is going on, or there is something to say about one: the run screens show.
        public var isOn: Bool {
            switch phase {
            case .idle, .failed: false
            default: true
            }
        }

        @ObservationIgnored private let folder: URL

        /// Whether an emergency is open. Then no run begins, and one that begins or is found after a crash ends at
        /// once and is kept. Call `stop` when an emergency comes up during a run.
        @ObservationIgnored public var mustStop: () -> Bool = { false }

        /// Whether a sore spot rules out running by now. Then no run begins, and one that is found after a crash
        /// has no steps left. Call `somethingFeelsWrong` when that comes up during a run.
        @ObservationIgnored public var endsSteps: () -> Bool = { false }

        /// Whether the run that is counted down is still the one for today. It isn't when the user says they are
        /// ill, or a lower limit comes in. Nobody asks once the run is going on.
        @ObservationIgnored public var mayStart: () -> Bool = { true }

        @ObservationIgnored private let health: RunHealth
        @ObservationIgnored private let hasRecord: (UUID) throws -> Bool
        @ObservationIgnored private let saveRecord: (RunRecord) throws -> Void
        @ObservationIgnored private var follower: RunFollower?
        @ObservationIgnored private var log: RunLog?
        /// `nil` for a run that is only a log.
        @ObservationIgnored private var source: (any RunSource)?
        @ObservationIgnored private var tasks: [Task<Void, Never>] = []
        @ObservationIgnored private var countdown: Task<Void, Never>?
        @ObservationIgnored private var isRecovering = false
        /// Another call came while it was looking.
        @ObservationIgnored private var nextCall: Call?
        /// Something isn't saved yet, or nobody could say whether there is a run.
        @ObservationIgnored private var isUnfinished = false
        /// The watch is locked, so nobody can look in Health.
        @ObservationIgnored private var isHealthLocked = false
        @ObservationIgnored private var tries = 0
        @ObservationIgnored private var nextTry: Task<Void, Never>?
        @ObservationIgnored private var plain = RunScript(title: "Run", unit: .km, parts: [])
        @ObservationIgnored private let logger = Logger(
            subsystem: Bundle.main.bundleIdentifier ?? "RunRecorder", category: "Recorder")

        /// - Parameters:
        ///   - folder: Where the app keeps its data. The logs go in `Runs`, with the folder's file protection.
        ///   - metadata: Put on every workout, for example to mark it as a test.
        ///   - hasRecord: Whether our database has the run with this ID.
        ///   - save: Puts the run in our database. It can come again with the same ID, and then replaces it.
        public init(
            in folder: URL, metadata: [String: any Sendable] = [:],
            hasRecord: @escaping (UUID) throws -> Bool, save: @escaping (RunRecord) throws -> Void
        ) {
            self.folder = folder.appending(path: "Runs", directoryHint: .isDirectory)
            health = RunHealth(metadata: metadata)
            self.hasRecord = hasRecord
            saveRecord = save
        }

        // MARK: Start

        /// Whether the next start asks for Health or location. Say why on a screen of our own first.
        public func needsToAsk() async -> Bool { await health.needsToAsk() }

        /// Counts down and starts. It comes back when the run is going, or has failed to.
        public func start(_ script: RunScript) async {
            // An older run may still be found or saved. It takes a moment.
            while isRecovering { try? await Task.sleep(for: .milliseconds(100)) }
            if source != nil { await recover(after: .again) }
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
            (carriedOnAfter, foundAfter, wasEndedBySystem, now) = (nil, nil, false, nil)
            phase = .countdown(3)
            source.prepare()
            let countdown = Task {
                for left in [3, 2, 1] where !mustStop() && !endsSteps() && mayStart() {
                    phase = .countdown(left)
                    do { try await source.tick() } catch { return }
                }
            }
            self.countdown = countdown
            await countdown.value
            guard !mustStop(), !endsSteps(), mayStart() else {
                source.discard()
                phase = .failed(.notStarted)
                return
            }

            Self.make(folder)
            let startedAt = source.now
            var log = RunLog(in: folder, script: script, startedAt: startedAt, timeZone: .current)
            // The run goes on without a file. The next line tries again.
            try? log.add([], at: startedAt)
            self.log = log
            do {
                try await source.start(script, at: startedAt)
            } catch {
                source.discard()
                try? log.delete()
                self.log = nil
                phase = .failed(.notStarted)
                return
            }
            follow(RunFollower(script), from: source)
            holdBack()
        }

        /// Another kind of workout is about to start, and the watch has one session at a time. Returns whether no
        /// run is in its way. One that waits to be saved is saved first.
        public func makeRoom() async -> Bool {
            while isRecovering || phase == .saving { try? await Task.sleep(for: .milliseconds(100)) }
            if source != nil { await recover(after: .again) }
            return switch phase {
            case .starting, .countdown: false
            default: source == nil
            }
        }

        /// Nothing is going on, so a run can start.
        var isFree: Bool {
            guard !isRecovering, source == nil else { return false }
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

        /// Ends the steps, and nothing is cued anymore. The way back is still recorded.
        public func somethingFeelsWrong() { tap(.feelsWrong) }

        /// After an emergency sign, or when the user is ill: ends the run and keeps what there is of it, without
        /// a question that nobody would answer then. Nobody sees the last screen either, so what wasn't saved
        /// doesn't wait for its button. "Keep it?" is answered with yes.
        public func stop() {
            switch phase {
            case .saved(_, isComplete: false): done()
            case .askingToKeep: Task { await keep() }
            default:
                somethingFeelsWrong()
                end()
            }
        }

        /// Ask once before it if the plan isn't done.
        public func end() {
            guard phase == .running else { return }
            tap(.end)
            phase = .saving
            Task { await finish() }
        }

        private func tap(_ event: RunFollower.Event) {
            guard phase == .running else { return }
            let shown = now?.partIndex
            // Nobody is told to go faster in the moment that they stop.
            read(isSilent: event == .feelsWrong || event == .end)
            // The part that the user saw has just ended by itself, and the tap wasn't for the one after it.
            if event == .next || event == .skip, now?.partIndex != shown { return }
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
                read(at: date)
                tell(.pause, at: date)
            case .resumed(let date): tell(.resume, at: date)
            case .pauseOrResumeRequested:
                if follower?.state.isPaused == true { source.resume() } else { source.pause() }
            case .ended:
                wasEndedBySystem = true
                end()
            }
        }

        /// - Parameter isSilent: What it ends goes in the log, but without a haptic.
        private func read(at date: Date? = nil, isSilent: Bool = false) {
            if let reading = reading(at: date) { tell(.reading(reading), isSilent: isSilent) }
        }

        /// How long the run has gone on is only in our log. Health's own number goes on during Auto-Pause.
        private func reading(at date: Date?) -> RunFollower.Reading? {
            guard let source, let history = log?.history else { return nil }
            let measured = source.measured()
            return RunFollower.Reading(
                seconds: history.activeSeconds(at: date ?? source.now),
                distance: measured.km.map {
                    RunMark(seconds: history.activeSeconds(at: $0.at), km: $0.value)
                },
                heartRate: measured.heartRate?.value,
                heartRateSeconds: measured.heartRate.map { history.activeSeconds(at: $0.at) })
        }

        private func tell(_ event: RunFollower.Event, at date: Date? = nil, isSilent: Bool = false) {
            guard let source, let cues = follower?.take(event) else { return }
            // On disk before it is felt, so that a crash never repeats or forgets a part.
            try? log?.add(follower?.takeSteps() ?? [], at: date ?? source.now)
            now = follower?.now
            guard !isSilent else { return }
            for cue in cues { WKInterfaceDevice.current().play(cue.haptic) }
        }

        // MARK: The end

        private func finish() async {
            guard let source, let log else { return }
            for task in tasks { task.cancel() }
            await source.stop(at: log.history.lastLineAt)
            let record = log.history.record
            // After a crash it can be answered already.
            if log.history.asksToKeep { askToKeep(record) } else { await save() }
        }

        /// In an emergency nobody sees the question, so the run is kept.
        private func askToKeep(_ record: RunRecord) {
            phase = .askingToKeep(record)
            if mustStop() { stop() }
        }

        public func keep() async {
            guard case .askingToKeep = phase, let log else { return }
            phase = .saving
            guard source == nil else {
                try? self.log?.keep()
                return await save()
            }
            // Only one can get a session, so a look that is going on ends first. It may find the run. The answer
            // isn't in the log yet, because it would end a run that goes on.
            while isRecovering { try? await Task.sleep(for: .milliseconds(100)) }
            guard phase == .saving, source == nil else { return }
            self.log = log
            // Health gets a copy from the log only if no session has the run after all.
            do {
                if let session = try await session(for: .keep) { return await goOn(in: session, with: [log]) }
                try? self.log?.keep()
                await save()
            } catch {
                try? self.log?.keep()
                await save(toHealth: false)
            }
        }

        public func drop() {
            guard case .askingToKeep = phase, var log else { return }
            let source = source
            source?.discard()
            // If the app is closed now, the next launch goes on with it.
            try? log.drop()
            forget()
            phase = .idle
            Task { [log] in
                // A session may have the run after all. Whatever this finds of it goes, because the log says so.
                guard let source else { return await recover(after: .drop) }
                await remove(log, from: source)
                if isUnfinished { tryAgainLater() }
            }
        }

        /// Health may have a run that the user doesn't want: it saves an open recording by itself when the watch
        /// shuts down.
        private func remove(_ log: RunLog, from source: (any RunSource)? = nil) async {
            do {
                let run = log.history.script.id
                if let source { try await source.remove(run) } else { try await health.delete(run) }
                try log.delete()
            } catch {
                note("not removed from Health", error)
                isUnfinished = true
            }
        }

        /// To our database first, then to Health. The log goes when both have it.
        ///
        /// - Parameters:
        ///   - isQuiet: Nobody has to see that an older run is saved now.
        ///   - toHealth: `false` while it isn't sure that a copy from the log would be the only one.
        private func save(isQuiet: Bool = false, toHealth: Bool = true) async {
            guard let log else { return }
            if !isQuiet { phase = .saving }
            let record = log.history.record
            var isRecorded = true
            do { try saveRecord(record) } catch { isRecorded = false }
            let isInHealth = toHealth ? await saveToHealth(log.history) : false
            let isComplete = isRecorded && isInHealth
            if isComplete { try? log.delete() } else { isUnfinished = true }
            // The session of a run that isn't in Health still has its route and heart rate.
            if isInHealth || source == nil { forget() }
            guard !isQuiet else { return }
            phase = .saved(record, isComplete: isComplete)
            if mustStop() { stop() }
        }

        private func saveToHealth(_ history: RunHistory) async -> Bool {
            for wait in [0, 1, 3] {
                try? await Task.sleep(for: .seconds(wait))
                do {
                    if let source {
                        try await source.save(history)
                    } else {
                        try await health.save(rebuilt: history)
                    }
                    return true
                } catch {
                    isHealthLocked = (error as? HKError)?.code == .errorDatabaseInaccessible
                    note("not saved to Health", error)
                }
            }
            return false
        }

        private func forget() {
            for task in tasks { task.cancel() }
            (follower, log, source, tasks) = (nil, nil, nil, [])
        }

        /// "How hard was it?" From 1 to 10, on the workout in Health.
        public func rate(_ record: RunRecord, effort: Int) async throws {
            try await health.rate(record.id, effort: effort)
        }

        /// Back to `idle` after the last screen. If something wasn't saved, it tries again.
        public func done() {
            switch phase {
            case .saved, .failed: (phase, now) = (.idle, nil)
            default: return
            }
            if isUnfinished { Task { await recover(after: .again) } }
        }

        // MARK: After a crash

        public enum Call: String, Hashable, Sendable {
            case launch
            /// `handleActiveWorkoutRecovery`
            case system
            /// The user wants to keep a run that looks lost, or doesn't.
            case keep, drop
            /// Something wasn't finished the last time.
            case again
        }

        /// Call it at every launch, and when the system says that there is a workout to recover. It goes on with
        /// a run that was interrupted, asks about one that was lost, and saves what wasn't saved.
        ///
        /// - Parameter plain: What to go on with if the log can't be read: a script without steps and with
        ///   today's limit.
        public func recover(after call: Call = .launch, orElse plain: RunScript? = nil) async {
            if let plain { self.plain = plain }
            logger.notice("Called after \(call.rawValue, privacy: .public)")
            guard !isRecovering else {
                nextCall = call
                while isRecovering { try? await Task.sleep(for: .milliseconds(100)) }
                return
            }
            guard canLook else {
                // After the run that is going on now.
                isUnfinished = true
                return
            }
            isRecovering = true
            nextCall = call
            while let call = nextCall, canLook {
                (nextCall, isUnfinished) = (nil, false)
                await look(after: call)
            }
            isRecovering = false
            if isUnfinished, canLook { tryAgainLater() } else { tries = 0 }
        }

        /// A run that looks lost may be there after all when the system calls.
        private var canLook: Bool {
            switch phase {
            case .idle: true
            case .askingToKeep: source == nil
            default: false
            }
        }

        private func tryAgainLater() {
            let wait = min(30 * pow(2, Double(tries)), 1800)
            tries += 1
            nextTry?.cancel()
            nextTry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                await self?.recover(after: .again)
            }
        }

        private func look(after call: Call) async {
            var isSure = true
            if let source {
                // It couldn't be saved, and its session is still there. After this try the log has to do, unless
                // the watch is locked: then a copy from the log can't be saved either.
                await save(isQuiet: true)
                if self.source != nil {
                    guard !isHealthLocked else { return }
                    source.discard()
                    forget()
                }
                isUnfinished = false
            } else {
                // This can take seconds, and a question stays on the screen. The user may answer it meanwhile.
                let found: WorkoutSession?
                do { found = try await session(for: call) } catch {
                    // There may be one, and with a copy from the log Health would have the run twice. After some
                    // minutes the run goes at least to our database, and the user is asked about a lost one.
                    isUnfinished = true
                    guard tries >= 3 else { return }
                    found = nil
                    isSure = false
                }
                // The question comes again if it still fits. After "Keep it" `keep` goes on from here.
                if phase != .saving { (phase, log) = (.idle, nil) }
                if let found {
                    return await goOn(in: found, with: await logs(whileRunning: runID(of: found)))
                }
            }
            let logs = await logs()
            for log in logs where !log.history.asksToKeep {
                guard !log.history.state.isDropped else {
                    // Without its log, a session that is found later would bring the run back.
                    if isSure { await remove(log) }
                    continue
                }
                self.log = log
                await save(isQuiet: true, toHealth: isSure)
            }
            if phase != .saving, let log = logs.first(where: \.history.asksToKeep) {
                self.log = log
                askToKeep(log.history.record)
            }
        }

        /// The session from before a crash. It throws when nobody can say whether there is one.
        private func session(for call: Call) async throws -> WorkoutSession? {
            var problem: any Error = CancellationError()
            for wait in [0, 1, 2, 4] {
                try? await Task.sleep(for: .seconds(wait))
                do {
                    let session = try await WorkoutSession.recovered(.running, in: health.store)
                    let state = session.map { $0.stopDate != nil ? "stopped" : $0.isPaused ? "paused" : "on" }
                    logger.notice(
                        "Looked after \(call.rawValue, privacy: .public): session \(state ?? "none", privacy: .public)"
                    )
                    if session != nil { foundAfter = call }
                    return session
                } catch is WorkoutSession.AnotherKind {
                    // There is only one session at a time, so no run is in one.
                    return nil
                } catch {
                    note("couldn't look after \(call.rawValue)", error)
                    problem = error
                }
            }
            throw problem
        }

        /// The logs that are still there, the last run first. None is deleted here before Health has all of its
        /// run.
        ///
        /// - Parameter run: It goes on now, so it can't wait long for its file if that doesn't open.
        private func logs(whileRunning run: UUID? = nil) async -> [RunLog] {
            var logs: [RunLog] = []
            var closed: URL?
            for url in RunLog.files(in: folder) {
                do {
                    let log = try RunLog(reading: url)
                    // Its run may have gone on without it, and be saved. As long as Health can't be asked, nobody
                    // knows, and "Drop it" would take all of that run out of Health. So that error skips the log.
                    if RunLog.isAside(url), log.history.script.id != run, !log.history.state.isDropped,
                        try await health.hasAll(of: log.history)
                    {
                        // The run may have gone on after this log, so it never replaces a record.
                        let record = log.history.record
                        if try !hasRecord(record.id) { try saveRecord(record) }
                        try? log.delete()
                        continue
                    }
                    logs.append(log)
                } catch is RunLog.NotUnderstood {
                    guard !RunLog.isAside(url) else { continue }
                    try? RunLog.setAside(url)
                    hasUnreadRun = true
                } catch {
                    // Not now, for example because the watch is locked.
                    note("a log can't be used", error)
                    isUnfinished = true
                    if url.deletingPathExtension().lastPathComponent == run?.uuidString { closed = url }
                }
            }
            for _ in 0..<5 {
                guard let url = closed else { break }
                try? await Task.sleep(for: .seconds(1))
                if let log = try? RunLog(reading: url) {
                    logs.append(log)
                    closed = nil
                }
            }
            if let closed {
                try? RunLog.setAside(closed)
                hasUnreadRun = true
            }
            return logs.sorted { $0.history.startedAt > $1.history.startedAt }
        }

        private func goOn(in session: WorkoutSession, with logs: [RunLog]) async {
            let start = session.startDate ?? .now
            let run = runID(of: session)
            let log =
                logs.first { $0.history.script.id == run }
                ?? logs.first { abs($0.history.startedAt.timeIntervalSince(start)) < 5 }
                ?? {
                    var script = plain
                    script.id = run ?? UUID()
                    script.pickID = id(RunHealth.pickKey, of: session)
                    script.isIndoor = session.isIndoor
                    // Never over a file that is there and can't be read.
                    let file = folder.appending(path: "\(script.id.uuidString).jsonl")
                    if FileManager.default.fileExists(atPath: file.path) { script.id = UUID() }
                    Self.make(folder)
                    return RunLog(in: folder, script: script, startedAt: start, timeZone: .current)
                }()
            guard !log.history.state.isDropped else {
                session.discard()
                return await remove(log)
            }
            let source = LiveRun(recovered: session, isIndoor: log.history.script.isIndoor, health: health)
            (self.log, self.source) = (log, source)
            if log.history.state.end != nil { return await finish() }
            carriedOnAfter = log.history.secondsMissing(at: source.now)
            follow(log.history.follower, from: source)
            // It may have been paused or resumed while the app was gone.
            for pause in session.pauses where pause.date > log.history.lastLineAt {
                tell(pause.isPause ? .pause : .resume, at: pause.date)
            }
            if let stopped = session.stopDate {
                // The end didn't get into the log anymore.
                read(at: stopped, isSilent: true)
                tell(.end, at: stopped)
                phase = .saving
                return await finish()
            }
            if session.isPaused != follower?.state.isPaused { tell(session.isPaused ? .pause : .resume) }
            read(isSilent: mustStop() || endsSteps())
            holdBack()
        }

        /// What came up while the run was being started, or while the app was gone.
        private func holdBack() {
            if mustStop() { stop() } else if endsSteps() { somethingFeelsWrong() }
        }

        private func runID(of session: WorkoutSession) -> UUID? { id(HKMetadataKeyExternalUUID, of: session) }

        private func id(_ key: String, of session: WorkoutSession) -> UUID? {
            (session.builder.metadata[key] as? String).flatMap(UUID.init(uuidString:))
        }

        /// The user knows about the run that can't be read.
        public func noted() { hasUnreadRun = false }

        /// Never anything of the run itself.
        private func note(_ what: String, _ error: any Error) {
            let error = error as NSError
            logger.error(
                "\(what, privacy: .public): \(error.domain, privacy: .public) \(error.code, privacy: .public)"
            )
        }

        #if DEBUG && targetEnvironment(simulator)
            var liveRun: LiveRun? { source as? LiveRun }
        #endif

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
