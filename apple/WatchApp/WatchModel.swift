import AppLogic
import Core
import Foundation
import Observation
import RunFollowing
import RunRecorder
import Store

/// The watch's own database, the last day that the phone sent, and what the screens show from both.
///
/// The watch picks by itself. The phone can be off, locked or at home.
@Observable @MainActor
final class WatchModel {
    enum Phase: Equatable {
        case opening
        case failed(StoreError?)
        case ready
    }

    private(set) var phase = Phase.opening
    /// `nil` until the phone has sent a day, and then there is no pick.
    private(set) var today: WatchToday?
    /// The phone's app is newer than this one, so its day can't be read.
    private(set) var isTooOld = false
    /// Emergency signs and being ill that still count.
    private(set) var reports: [OpenReport] = []
    /// The run didn't start, so the user starts one by hand.
    private(set) var couldNotStart = false
    /// The pick changed between the last look and Start.
    private(set) var hasChanged = false
    /// The user came back without running.
    var isBack = false
    /// Something wasn't saved.
    var hasProblem = false
    /// The screens that can say so, the one on top last.
    var screens: [UUID] = []
    /// The day on which the user was last asked whether they want a harder workout than the pick.
    var warnedOn: LocalDate?

    /// Before the first run: why the watch is about to ask for Health and location.
    private(set) var explainsRun = false
    /// The sore spot that the user stopped the run for.
    var soreOnRun: RecordID?

    /// Our own recorder. It says itself what it is doing, and `Root` shows its screens while it does.
    @ObservationIgnored private(set) lazy var recorder = Recorder(in: DataFolder.url) { [weak self] in
        try self?.save(run: $0)
    }
    @ObservationIgnored private(set) lazy var starter: any RunStarter = {
        let speed = UserDefaults.standard.double(forKey: "replay")
        #if DEBUG && targetEnvironment(simulator)
            return RecorderStarter(recorder, replaySpeed: speed > 0 ? speed : source == nil ? 1 : nil)
        #else
            // The test copy leaves the real Health of a watch alone.
            return source == nil ? WorkoutAppStarter() : RecorderStarter(recorder)
        #endif
    }()
    @ObservationIgnored private var isIndoor = false

    @ObservationIgnored private var store: Store!
    @ObservationIgnored private var file: LocalStateFile!
    @ObservationIgnored private var days: SentDayFile!
    @ObservationIgnored private var exchange: Exchange!
    @ObservationIgnored private let link = Link()
    @ObservationIgnored private var isReadingHealth = false

    var known: Known? { today?.known }
    var pick: Recommendation? { today?.pick }
    var day: LocalDate { known?.today ?? LocalDate(.now) }
    var config: Core::Config { known?.config ?? Core::Config() }
    var unit: WeekSettings.DistanceUnit { config.plan.unit == .km ? .km : .mi }
    /// The week has runs. Without them, nothing on screen is about running.
    var runs: Bool { config.plan.mix.runs > 0 }

    /// No training until a doctor says so. It holds without a day from the phone too.
    var isEmergency: Bool {
        known.map { !$0.wellbeing.emergencies.isEmpty } ?? reports.contains { $0.what != .ill }
    }

    var isOutOnRun: Bool {
        guard let known, pick?.isDone != true, !isBack else { return false }
        return known.isOutOnRun(since: file.state.runStarted, now: .now)
    }

    /// The check-ins for a sore spot that hurts right now.
    func asksNow(_ spot: Known.Spot) -> [CheckInAsk] {
        known.map { spot.asks($0, runStarted: file.state.runStarted, now: .now) } ?? []
    }

    // MARK: Opening

    private func open() {
        guard phase != .ready else { return }
        do {
            let url = try DataFolder.make().appending(path: "app.sqlite")
            store = try Store(url: url, as: .watch)
            file = LocalStateFile(beside: url, of: store, now: .now)
            days = SentDayFile(beside: url)
            exchange = Exchange(store, file: file)
            phase = .ready
            try load()
            Task { await recoverRun(after: .launch) }
        } catch {
            phase = .failed(error as? StoreError)
        }
    }

    /// Runs the rules again on all that is known now, and sends what the phone doesn't have yet.
    private func load() throws {
        do {
            today = try days.day().map {
                try store.watchToday(sent: $0, health: file.state.health, now: .now, in: .current)
            }
            isTooOld = false
        } catch StoreError.fromNewerApp {
            (today, isTooOld) = (nil, true)
        }
        reports = try store.read { try $0.openReports() }
        link.send(try exchange.unsent())
    }

    private func reload() {
        do { try load() } catch {
            // What can't be read could be a stop, so there is no pick.
            today = nil
            phase = .failed(error as? StoreError)
        }
    }

    /// When the app comes to the front.
    func refresh() async {
        open()
        guard phase == .ready, !isRunning else { return }
        if case .saved(let run, _) = recorder.phase, LocalDate(run.endedAt) != LocalDate(.now) {
            recorder.done()
        }
        reload()
        askForDay()
        await readHealth()
    }

    // MARK: Changing something

    /// Saves a change and works everything out again. Returns whether it worked.
    @discardableResult
    func save(_ change: (Writer) throws -> Void) -> Bool {
        do {
            try store.write(now: .now, change)
        } catch {
            hasProblem = true
            return false
        }
        (hasChanged, couldNotStart) = (false, false)
        reload()
        return true
    }

    /// What the rules would say after a change, without saving it.
    func preview(_ change: (Writer) throws -> Void) -> Known? {
        try? store.preview(
            health: file.state.health, now: .now, in: .current, sent: known?.sent, change)
    }

    // MARK: The phone

    /// Call it when the app starts, also in the background.
    func connect() {
        link.onDay = { [weak self] in self?.receive(day: $0) }
        link.onMessage = { [weak self] in self?.receive($0) }
        link.onReady = { [weak self] in
            guard let self else { return }
            open()
            guard phase == .ready else { return }
            if let records = try? exchange.unsent() { link.send(records) }
            askForDay()
        }
        link.start()
    }

    func finishReceiving() async { await link.finishReceiving() }

    /// Wakes the phone's app for a new day, if the one here isn't enough or last night isn't in it. It also
    /// tells the phone that this watch is there.
    private func askForDay() {
        guard pick == nil || known?.age != 0 || pick?.facts.recovery?.status == .waiting,
            let hello = try? exchange.hello(asksForDay: true)
        else {
            return
        }
        link.sayHello(hello)
    }

    private func receive(day data: Data) {
        open()
        guard phase == .ready else { return }
        #if DEBUG
            startOverIfPhoneDid(data)
        #endif
        let before = known?.sent?.phone
        guard (try? exchange.receive(day: data, into: days, now: .now)) == true else { return }
        reload()
        if known?.sent?.phone != before, let hello = try? exchange.hello(asksForDay: false) {
            link.sayHello(hello)
        }
    }

    private func receive(_ message: Data) {
        open()
        guard phase == .ready, let received = try? exchange.receive(message, now: .now) else { return }
        if let reply = received.reply { link.send(receipts: reply) }
        if received.hasChanges || received.isNewDevice { reload() }
    }

    #if DEBUG
        /// In the test copy a new phone is the same one after "Delete everything and start over". A real new
        /// phone gets what is here instead.
        private func startOverIfPhoneDid(_ data: Data) {
            guard let new = try? SentDay(data), let old = try? days.day(), old.phone != new.phone else {
                return
            }
            (exchange, days, store, file, today, phase) = (nil, nil, nil, nil, nil, .opening)
            try? FileManager.default.removeItem(at: DataFolder.url)
            open()
        }
    #endif

    // MARK: Health

    /// The test copy never reads Health on a real watch, and in the simulator only without `-invented`.
    private var source: HealthKitSource? {
        #if DEBUG && !targetEnvironment(simulator)
            nil
        #elseif DEBUG
            UserDefaults.standard.string(forKey: "invented") == nil ? HealthKitSource() : nil
        #else
            HealthKitSource()
        #endif
    }

    /// The workouts since the phone's last day. Asks for access the first time.
    private func readHealth() async {
        guard known != nil, !isReadingHealth, let source else { return }
        isReadingHealth = true
        defer { isReadingHealth = false }
        do {
            try await source.askForAccess()
            try await HealthImport(into: store, from: source, file: file).run(now: .now, in: .current)
        } catch {
            // Without access the days since the phone's are unknown, and the rules are careful.
        }
        guard phase == .ready else { return }
        reload()
    }

    // MARK: Start

    /// Starts today's run, if it is still today's run. The first time a screen of ours says why the watch is
    /// about to ask for access, and `goOn` starts.
    func start(isIndoor: Bool) async {
        self.isIndoor = isIndoor
        if starter is RecorderStarter, source != nil, !explainsRun, await recorder.needsToAsk() {
            explainsRun = true
            return
        }
        let shown = pick?.pick
        (couldNotStart, hasChanged, soreOnRun) = (false, false, nil)
        // An answer, a message or midnight may have come since.
        reload()
        guard phase == .ready, !isEmergency, let known, let pick, pick.pick == shown, !pick.isDone,
            pick.pick.run != nil
        else {
            hasChanged = true
            return
        }
        do {
            let id = try store.startRun(pick, known, file: file, now: .now)
            isBack = false
            reload()
            try await starter.start(
                pick.pick, unit: known.config.plan.unit, isIndoor: isIndoor, id: id)
        } catch {
            try? file.update { $0.runStarted = nil }
            couldNotStart = true
        }
    }

    /// From the screen before the first run.
    func goOn() {
        Task {
            await start(isIndoor: isIndoor)
            explainsRun = false
        }
    }

    func notNow() { explainsRun = false }

    // MARK: Our own recorder

    /// The run is going on or is being saved. Nothing else has to happen then.
    private var isRunning: Bool {
        switch recorder.phase {
        case .starting, .countdown, .running, .saving: true
        default: false
        }
    }

    /// At launch, and when the system says that there is a workout to go on with.
    func recoverRun(after call: Recorder.Call) async {
        open()
        guard phase == .ready, source != nil else { return }
        await recorder.recover(
            after: call,
            orElse: RunScript(
                title: "Run", kind: pick?.pick.kind.isRun == true ? pick!.pick.kind : .easy,
                unit: config.plan.unit, mostKm: pick?.pick.run?.mostKm, parts: []))
    }

    /// It counts from now on, also before Health has it.
    private func save(run: RunRecord) throws {
        try store.write(now: .now) { try $0.save(run) }
        try? file.update { $0.runStarted = nil }
        reload()
    }

    /// An emergency sign or being ill ends the run, and what there is of it is saved.
    func stopRun() {
        recorder.somethingFeelsWrong()
        recorder.end()
    }

    /// The user doesn't keep the run, so the day is as if it never started.
    func dropRun() {
        recorder.drop()
        try? file.update { $0.runStarted = nil }
        reload()
    }
}
