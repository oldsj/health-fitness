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
    /// The run and the lift that can start beside the pick.
    private(set) var others = OtherStarts()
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
    /// The app is in front of the user.
    var isOnScreen = false
    /// Goes up with every tap on the phone's button.
    private(set) var phoneTaps = 0
    /// The screens that can say so, the one on top last.
    var screens: [UUID] = []
    /// The user chose another workout and starts it right away, as the sheet had it. `PickPage` does it.
    var startsNow: PickOnScreen?

    let lifting = LiftModel()

    /// Before the first run: why the watch is about to ask for Health and location.
    private(set) var explainsRun = false
    /// The sore spot that the user stopped the run for.
    var soreOnRun: RecordID?

    /// Our own recorder. It says itself what it is doing, and `Root` shows its screens while it does.
    @ObservationIgnored private(set) lazy var recorder: Recorder = {
        let recorder = Recorder(
            in: DataFolder.url, hasRecord: { [weak self] in try self?.hasRecord(of: $0) == true },
            save: { [weak self] in try self?.save(run: $0) })
        recorder.mustStop = { [weak self] in self?.isEmergency == true }
        recorder.endsSteps = { [weak self] in self?.known?.endsSteps == true }
        recorder.mayStart = { [weak self] in
            guard let self, let starting else { return true }
            return runOnScreen == starting
        }
        return recorder
    }()
    @ObservationIgnored private(set) lazy var starter: any RunStarter = {
        let speed = UserDefaults.standard.double(forKey: "replay")
        #if DEBUG && targetEnvironment(simulator)
            return RecorderStarter(recorder, replaySpeed: speed > 0 ? speed : source == nil ? 1 : nil)
        #elseif DEBUG
            // The test copy leaves the real Health of a watch alone.
            return NoStarter()
        #else
            return RecorderStarter(recorder)
        #endif
    }()
    @ObservationIgnored private var isIndoor = false
    /// What the screen said at the tap on Start, for as long as the reasons for access are shown.
    @ObservationIgnored private var tapped: RunOnScreen?
    /// The run that is about to begin, as it was once its own start was saved.
    @ObservationIgnored private var starting: RunOnScreen?

    @ObservationIgnored private var store: Store!
    @ObservationIgnored private var file: LocalStateFile!
    @ObservationIgnored private var days: SentDayFile!
    @ObservationIgnored private var exchange: Exchange!
    @ObservationIgnored private let link = Link()
    @ObservationIgnored private var isReadingHealth = false
    /// A lift was going on at launch, so nobody has looked for a run yet.
    @ObservationIgnored private var runsLookLater = false

    var known: Known? { today?.known }
    var pick: Recommendation? { today?.pick }
    /// What can be recorded, as long as there is no pick.
    var own: OwnWorkouts? { pick == nil ? today?.own : nil }
    var day: LocalDate { known?.today ?? LocalDate(.now) }
    var config: Core::Config { known?.config ?? Core::Config() }
    var unit: WeekSettings.DistanceUnit { config.plan.unit == .km ? .km : .mi }
    /// The week has runs, or a race is set, which brings its own. Without them, nothing on screen is about
    /// running. While nobody has said what the week holds, it can have some.
    var runs: Bool {
        config.plan.mix.runs > 0 || known?.sent?.snapshot.derived.race != nil || known?.hasWeek == false
    }

    /// No training until a doctor says so. It holds without a day from the phone too.
    var isEmergency: Bool {
        known.map { !$0.wellbeing.emergencies.isEmpty } ?? reports.contains { $0.what != .ill }
    }

    /// The words for a calf that can be a blood clot come before everything else too. The way to take back a mis-tap
    /// stays, as for every sore spot.
    var isPossibleClot: Bool { known?.hasPossibleClot == true }

    var isOutOnRun: Bool {
        guard let known, !isPossibleClot, pick?.isDone != true, !isBack else { return false }
        return known.isOutOnRun(since: file.state.runStarted, now: .now)
    }

    /// The check-ins for a sore spot that hurts right now.
    func asksNow(_ spot: Known.Spot) -> [CheckInAsk] {
        known.map {
            spot.asks(
                $0, runStarted: file.state.runStarted, isLifting: lifting.lift?.state == .live, now: .now)
        } ?? []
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
            lifting.open(
                store, file, recorder: source == nil ? nil : LiftRecorder(),
                mayRecord: { [weak self] in await self?.recorder.makeRoom() ?? false },
                send: { [weak self] in self?.send($0) },
                hasChanged: { [weak self] in self?.reload() })
            phase = .ready
            try load()
            Task { await recoverWorkout(after: .launch) }
        } catch {
            phase = .failed(error as? StoreError)
        }
    }

    /// Runs the rules again on all that is known now, and sends what the phone doesn't have yet.
    private func load() throws {
        // First, so that an emergency counts whatever fails after it.
        reports = try store.read { try $0.openReports() }
        do {
            today = try days.day().map {
                try store.watchToday(sent: $0, health: file.state.health, now: .now, in: .current)
            }
            isTooOld = false
        } catch StoreError.fromNewerApp {
            (today, isTooOld) = (nil, true)
        }
        // Both can also come from the phone.
        if isEmergency { recorder.stop() } else if known?.endsSteps == true { recorder.somethingFeelsWrong() }
        try lifting.update(today, isEmergency: isEmergency || isPossibleClot)
        // Without them today is still all there.
        others = (try? otherStarts()) ?? OtherStarts()
        link.send(try exchange.unsent())
    }

    /// Not during a lift, which has the whole screen and gets many messages.
    private func otherStarts() throws -> OtherStarts {
        guard let known, let pick, !isEmergency, lifting.lift?.state != .live else { return OtherStarts() }
        return try store.otherStarts(
            pick, known, runs: runs, wishes: file.state.wishes(known), now: .now)
    }

    private func reload() {
        do { try load() } catch {
            // What can't be read could be a stop, so there is no pick.
            (today, others) = (nil, OtherStarts())
            if isEmergency { recorder.stop() }
            phase = .failed(error as? StoreError)
        }
    }

    /// When the app comes to the front.
    func refresh() async {
        open()
        tellPhone()
        guard phase == .ready, !isRunning else { return }
        if case .saved(let run, _) = recorder.phase, LocalDate(run.endedAt) != LocalDate(.now) {
            recorder.done()
        }
        if lifting.lift?.state == .live, !isEmergency, !isPossibleClot {
            lifting.look()
            // Unless it was yesterday's.
            if lifting.lift != nil { return }
        }
        reload()
        askForDay()
        await lifting.saveLeftRecording()
        if runsLookLater {
            runsLookLater = false
            await recoverRun(after: .again)
        }
        await readHealth()
    }

    /// After a launch, and when the system says that there is a workout to go on with. The watch has one session
    /// at a time, so the runs and the lifts look one after the other.
    func recoverWorkout(after call: Recorder.Call) async {
        open()
        guard phase == .ready else { return }
        // Someone in the middle of a lift doesn't wait for the runs.
        let isLifting = lifting.lift?.state == .live
        if isLifting {
            await lifting.recover()
            // The session is the lift's, and Health only has an error for the next one who asks for it.
            runsLookLater = lifting.recorder?.startDate != nil
            if runsLookLater { return }
        }
        await recoverRun(after: call)
        if !isLifting, !isRunning { await lifting.recover() }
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

    /// On its way at once. What waits from before stays on its way too.
    private func send(_ records: [Record]) {
        if let messages = try? exchange.messages(with: records) { link.sendToo(messages) }
    }

    /// Being ill has passed, or was a mistake.
    func saysNotIll() {
        save { writer in
            try writer.takeBack(
                reports.filter { $0.what == .ill }, because: .passed, undoMinutes: 0, today: Day(day))
            try writer.saveFeel(.fine, on: Day(day))
        }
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
            tellPhone()
            if let records = try? exchange.unsent() { link.send(records) }
            if lifting.lift?.state != .live { lifting.motion.sendWhatIsLeft() }
            askForDay()
        }
        lifting.motion.send = { [weak self] in self?.link.send(motionOf: $0) }
        link.start()
    }

    func finishReceiving() async { await link.finishReceiving() }

    /// The system may do this in the background. It starts nothing, but a lift that was started on the phone is recorded
    /// from here on.
    func wasOpenedByPhone() {
        phoneTaps += 1
        tellPhone()
        lifting.wasOpenedByPhone()
    }

    /// The phone says that the app was opened only once it hears it from here.
    private func tellPhone() {
        guard isOnScreen else { return }
        link.sayOnScreen(isBusy: isRunning || lifting.lift?.state == .live || isOutOnRun)
    }

    /// Wakes the phone's app for a new day, if the one here isn't enough or last night isn't in it. It also
    /// tells the phone that this watch is there.
    private func askForDay() {
        guard pick == nil && own == nil || known?.age != 0 || pick?.facts.recovery?.status == .waiting,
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
        // The phone may have just said that it has no more sets.
        if received.hasChanges || received.isNewDevice { reload() } else { lifting.lookAtMotion() }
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

    /// What a screen says about today's run. Take it at the tap on Start: news can come while the watch asks
    /// for access or counts down, and then the run that begins isn't the one that the user saw.
    struct RunOnScreen: Equatable {
        fileprivate var pick: PickOnScreen?
        fileprivate var race: Core::Workout?
        fileprivate var run: OwnWorkouts.Run?
        fileprivate var advice: Reason?
    }

    var runOnScreen: RunOnScreen {
        RunOnScreen(pick: pick?.onScreen, race: own?.race, run: own?.run, advice: own?.runAdvice)
    }

    /// Takes the start that the sheet of a new choice asked for. `false` if today isn't what it said anymore.
    func isStillToday(_ shown: PickOnScreen) -> Bool {
        startsNow = nil
        hasChanged = pick?.onScreen != shown
        return !hasChanged
    }

    /// Makes the run or lift that was `shown` beside the pick today's workout, saved like a choice under Change
    /// today. `false` if it can't start, because today isn't what the screen said anymore or it wasn't saved.
    func choose(_ shown: OtherStart) -> Bool {
        // An answer, a message or midnight may have come since.
        reload()
        guard phase == .ready, let known, let pick, [others.run, others.lift].contains(shown) else {
            hasChanged = true
            return false
        }
        var tapped: TappedStart?
        guard save({ tapped = try $0.choose(shown, insteadOf: pick, known) }) else { return false }
        try? file.update { $0.wasTapped(tapped) }
        hasChanged = self.pick?.onScreen != shown.onScreen || lifting.next != shown.lift
        return !hasChanged
    }

    /// Nothing came of a tap on Run or Lift beside the pick, so the choice from before it is back.
    func takeBackTap() {
        guard let tapped = file.state.tapped else { return }
        reload()
        guard phase == .ready, let known, let pick,
            save({ try $0.takeBack(tapped, pick, known) })
        else { return }
        try? file.update { $0.wasTapped(nil) }
    }

    /// The same for a lift.
    struct LiftOnScreen: Equatable {
        fileprivate var pick: PickOnScreen?
        fileprivate var next: LiftToday?
        fileprivate var advice: Reason?
    }

    var liftOnScreen: LiftOnScreen {
        LiftOnScreen(pick: pick?.onScreen, next: lifting.next, advice: own?.liftAdvice)
    }

    /// Starts today's run, if it is still the one that was `shown`. Without a pick it starts one without a
    /// plan, if that is still fine and as far as the screen said. The first time a screen of ours says why the
    /// watch is about to ask for access, and `goOn` starts.
    func start(_ shown: RunOnScreen, isIndoor: Bool) async {
        (self.isIndoor, tapped) = (isIndoor, shown)
        if starter is RecorderStarter, source != nil, !explainsRun, await recorder.needsToAsk() {
            explainsRun = true
            return
        }
        // Its recording would end with the start of ours.
        await lifting.saveLeftRecording()
        (couldNotStart, hasChanged, soreOnRun) = (false, false, nil)
        // An answer, a message or midnight may have come since.
        reload()
        guard phase == .ready, !isEmergency, let known, runOnScreen == shown else {
            hasChanged = true
            return
        }
        defer { starting = nil }
        let unit = known.config.plan.unit
        do {
            if let pick, !pick.isDone, pick.pick.run != nil {
                let id = try store.startRun(pick, known, file: file, now: .now)
                isBack = false
                reload()
                starting = runOnScreen
                try await starter.start(pick.pick, unit: unit, isIndoor: isIndoor, id: id)
            } else if own?.race != nil || own?.run != nil {
                let own = own
                try file.update { $0.runStarted = .now }
                isBack = false
                starting = runOnScreen
                if let race = own?.race {
                    try await starter.start(race, unit: unit, isIndoor: isIndoor, id: nil)
                } else if let run = own?.run {
                    try await starter.start(run, unit: unit, isIndoor: isIndoor)
                }
            } else {
                hasChanged = true
            }
        } catch {
            try? file.update { $0.runStarted = nil }
            // With a stop, or a day that isn't what it was, nobody is told how to do it by hand.
            if self.known?.endsSteps == true || starting.map({ $0 != runOnScreen }) == true {
                hasChanged = true
            } else {
                couldNotStart = !isEmergency
            }
        }
    }

    /// From the screen before the first run.
    func goOn() {
        Task {
            // What the rules read, too. Otherwise that question would come up right after the run.
            try? await source?.askForAccess()
            await start(tapped ?? runOnScreen, isIndoor: isIndoor)
            explainsRun = false
        }
    }

    func notNow() {
        explainsRun = false
        takeBackTap()
    }

    // MARK: Our own recorder

    /// The run is going on or is being saved. Nothing else has to happen then.
    var isRunning: Bool {
        switch recorder.phase {
        case .starting, .countdown, .running, .saving: true
        default: false
        }
    }

    private func recoverRun(after call: Recorder.Call) async {
        guard source != nil else { return }
        let planned = [pick?.pick.kind, own?.race?.kind].compactMap(\.self).first(where: \.isRun) ?? .easy
        // The same as without the crash: a run of their own that may be hard has none.
        let isEasy =
            planned != .quality && planned != .race && own?.run?.isEasyOnly != false
            && pick?.pick.isFree != true
        await recorder.recover(
            after: call,
            orElse: RunScript(
                title: "Run", kind: planned, unit: config.plan.unit,
                mostKm: pick?.pick.run?.mostKm ?? own?.run?.mostKm,
                maxHeartRate: isEasy ? config.plan.easyMaxHeartRate : nil, parts: []))
    }

    /// It counts from now on, also before Health has it.
    private func save(run: RunRecord) throws {
        try store.write(now: .now) { try $0.save(run) }
        try? file.update {
            $0.runStarted = nil
            $0.wasTapped(nil)
        }
        reload()
    }

    private func hasRecord(of run: UUID) throws -> Bool {
        try store.read { try $0.find(RunSession.self, RecordID(run)) } != nil
    }

    /// An emergency sign or being ill ends the run, and what there is of it is saved.
    func stopRun() { recorder.stop() }

    /// The user doesn't keep the run, so the day is as if it never started.
    func dropRun() {
        recorder.drop()
        try? file.update { $0.runStarted = nil }
        reload()
        takeBackTap()
    }

    // MARK: A lift

    /// Starts today's lift, if it is still the one that was `shown`. Without a pick it is the user's own.
    func startLift(_ shown: LiftOnScreen) {
        hasChanged = false
        reload()
        guard phase == .ready, !isEmergency, let known, let lift = lifting.next, liftOnScreen == shown else {
            hasChanged = true
            return
        }
        do {
            try lifting.start(lift, pick, known)
            try? file.update { $0.wasTapped(nil) }
        } catch { hasProblem = true }
    }
}
