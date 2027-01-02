import AppLogic
import Core
import Foundation
import OSLog
import Observation
import Store
import WatchKit

/// A lift on the watch: the haptics, the timer and the recording for Health. What is on the screen and what a tap does
/// is in `LiftFlow`, the same as on the phone. The timer counts up by itself from each logged set, and says something at
/// the end only to those who chose that. A lift stays open until the user finishes it or its day is over.
///
/// The lift itself is only ever what the database says. A tap is saved first. Then the haptic says so, and
/// the screen follows.
@Observable @MainActor
final class LiftModel {
    typealias Changeover = LiftFlow.Changeover
    typealias Skip = LiftFlow.Skip
    typealias Screen = LiftFlow.Screen

    private var flow: LiftFlow?
    /// The last tap didn't reach the disk.
    private(set) var isNotSaved = false
    private(set) var recorder: LiftRecorder?
    /// What the watch asks before the lift can start.
    private(set) var questions: [Question] = []
    enum Question { case health, reminder }

    /// Nothing is being recorded: nothing was found after a launch, or it ended in a long break.
    @ObservationIgnored private var recordsFromNextSet = false
    @ObservationIgnored private var openedByPhone = Date.distantPast
    @ObservationIgnored private let bell = RestBell()
    /// Beside the lift, which never waits for it.
    @ObservationIgnored let motion = WristMotion()
    @ObservationIgnored private var store: Store?
    @ObservationIgnored private var file: LocalStateFile?
    @ObservationIgnored private var saver: LiftsToHealth?
    @ObservationIgnored private var send: ([Record]) -> Void = { _ in }
    @ObservationIgnored private var hasChanged: () -> Void = {}
    @ObservationIgnored private var mayRecord: () async -> Bool = { true }
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private var isPaused = false

    /// - Parameters:
    ///   - mayRecord: Asked before a recording starts, because the watch has one session at a time. It can take a
    ///     moment to save a run first.
    ///   - send: Gets what was just saved, for the phone.
    ///   - hasChanged: Works out today again after a lift has ended.
    func open(
        _ store: Store, _ file: LocalStateFile, recorder: LiftRecorder?,
        mayRecord: @escaping () async -> Bool, send: @escaping ([Record]) -> Void,
        hasChanged: @escaping () -> Void
    ) {
        (self.store, self.file, self.recorder) = (store, file, recorder)
        (self.mayRecord, self.send, self.hasChanged) = (mayRecord, send, hasChanged)
        saver = recorder.map { LiftsToHealth(store, $0.health, file) }
        recorder?.hasChanged = { [weak self] in self?.schedule() }
        flow = LiftFlow(store, file)
        Link.heart = { [weak self] in try? self?.liveHeart.map { try JSONEncoder().encode($0) } }
        #if DEBUG
            // `-rest 5` makes every rest that short.
            flow?.longestRest = UserDefaults.standard.string(forKey: "rest").flatMap(Int.init)
        #endif
        // One for a rest from before a restart. If that still goes on, it is set again.
        bell.cancel()
    }

    // MARK: What is on the screen

    /// The lift under way, or the one that was just finished, until its summary is closed.
    var lift: LiftSession? { flow?.lift }
    /// What Start would begin. `nil` if today isn't a lift or rules one out, or there are no workouts yet.
    var next: LiftToday? { flow?.next }
    /// Of the lift that was just finished.
    var results: [LiftResult] { flow?.results ?? [] }
    /// What to do when a rest is over. `nil` as long as nobody has said it, here or on the phone.
    var reminder: RestReminder? { flow?.reminder }
    /// The lift has the whole screen.
    var isOn: Bool { lift != nil }
    var screen: Screen { flow?.screen ?? .nothingLeft }
    /// The set to do now or after the rest.
    var current: LiftSession.Set? { flow?.current }
    func exercise(of set: LiftSession.Set?) -> LiftSession.Exercise? { flow?.exercise(of: set) }
    /// What the button logs. The phone can have set another number for it.
    func reps(of set: LiftSession.Set) -> Int { flow?.reps(of: set) ?? set.goal }
    /// When the last set was logged. The screen counts up from it.
    var restStart: Date? { flow?.restStart(at: .now) }
    /// The planned seconds of the rest that began with the last set, also once they are over. `nil` if none was planned,
    /// such as before a warm-up.
    var restSeconds: Int? { flow?.restSeconds(at: .now) }
    func restSeconds(of exercise: LiftSession.Exercise) -> Int { flow?.restSeconds(of: exercise) ?? 0 }
    /// The other exercises that have sets left.
    var others: [LiftSession.Exercise] { flow?.others ?? [] }
    /// What was skipped or stopped and can be taken up again.
    var resumable: [LiftSession.Exercise] { flow?.resumable ?? [] }
    /// The exercise that one more set would be for: the one on the screen, or the one that was just done.
    var exerciseToAddTo: LiftSession.Exercise? { flow?.exerciseToAddTo }
    var canUndo: Bool { flow?.canUndo == true }
    /// One set or two? Only the user can tell.
    var loggedTwice: LoggedTwice? { flow?.loggedTwice }
    func words(for twice: LoggedTwice) -> (exercises: String, what: String)? { flow?.words(for: twice) }
    /// 5 seconds of a hold count as one rep.
    var repStep: Int { flow?.repStep(of: lift?.lastLogged) ?? 1 }
    /// Nobody is told to go on with something that may be over.
    var mayGoOn: Bool { flow?.mayGoOn == true }
    /// Chosen on the weight page, but not with Done yet.
    var picked: Weight? {
        get { flow?.picked }
        set { flow?.picked = newValue }
    }

    /// Whether the phone shows the same.
    func inStep(at now: Date) -> InStep { flow?.inStep(at: now) ?? .alone }

    /// For the phone's screen.
    private var liveHeart: LiveHeart? {
        guard let recorder, let lift, lift.state == .live else { return nil }
        return switch recorder.heart {
        case .beats(let beats): LiveHeart(lift: lift.id, .measuring, beats: beats)
        case .waiting: LiveHeart(lift: lift.id, .waiting)
        case .none(let reason): LiveHeart(lift: lift.id, reason.state)
        }
    }

    // MARK: Opening

    /// With every look at today, also after a message from the phone.
    func update(_ today: WatchToday?, isEmergency: Bool, now: Date = .now) throws {
        guard let store else { return }
        #if DEBUG
            try saveInventedWorkouts(in: store, now: now)
        #endif
        let isIll =
            try today?.known.wellbeing.isIll
            ?? store.read { try $0.openReports() }.contains { $0.what == .ill }
        if let gone = try flow?.look(today?.known, today?.pick, today?.own, isIll: isIll, now: now),
            gone.state == .live
        {
            timer?.cancel()
            Task { await oneAtATime { await endRecording(of: gone.id) } }
        }
        pause(isEmergency && lift?.state == .live)
        if !endIfLeftOpen() { join() }
    }

    /// The user started the lift on the phone, which opened this app. That is the one time the system lets it begin a
    /// recording without being in front.
    func wasOpenedByPhone() {
        openedByPhone = .now
        join()
    }

    /// A lift that was started on the phone is recorded here too, as soon as the app is in front. Start on the phone meant
    /// that, as a tap here does. The lift doesn't wait for it.
    ///
    /// Only once, also if the app is started again: when the recording ended since, the user may have another app's workout
    /// by now. Then, and after a long break, the next set here starts it, as for every other lift.
    private func join() {
        guard let recorder, let store, let file, let lift, lift.state == .live,
            !lift.starts.contains(where: { $0.deviceID == store.deviceID }),
            !file.hasTried(lift), !file.hasNotedRecording(of: lift),
            recorder.startDate == nil, !isPaused,
            WKApplication.shared().applicationState == .active
                || abs(openedByPhone.timeIntervalSinceNow) < 60,
            Date.now.timeIntervalSince(lift.lastActivity.date) < LiftSession.longBreak
        else { return }
        // If this can't be saved, there is no telling later that it was tried.
        guard (try? file.noteTry(of: lift)) != nil else {
            recordsFromNextSet = true
            return
        }
        Task { await recover(mayStart: true) }
    }

    /// After a launch, and when the system says that it started the app again: goes on with the recording,
    /// and saves to Health what a crash kept from it.
    ///
    /// - Parameter mayStart: The user is lifting right now. Without that a new recording could end the
    ///   workout of another app.
    func recover(mayStart: Bool = false) async {
        guard let recorder else { return }
        await oneAtATime {
            let ids = lift.flatMap { $0.state == .live ? $0.starts.map(\.id.text) : nil } ?? []
            var found = await recorder.recover(ids)
            for _ in 0..<2 where found == .unknown {
                try? await Task.sleep(for: .seconds(1))
                found = await recorder.recover(ids)
            }
            recordsFromNextSet = false
            switch found {
            case .found:
                if let lift, lift.state == .live, isRecording(lift) {
                    claim(lift)
                    if !recorder.isStopped {
                        if isPaused { recorder.pause() }
                    } else if mayStart {
                        // It ended in a long break and Health couldn't take it. The new one covers all of the lift.
                        recorder.discard()
                        await record()
                    } else {
                        recordsFromNextSet = true
                    }
                } else {
                    await endLeftRecording()
                    recordsFromNextSet = true
                }
            // The watch was restarted. A recording that covers all of the lift is still one workout.
            case .none: if mayStart { await record() } else { recordsFromNextSet = true }
            // Another session, or another workout for a finished lift, could be a second one. A lift that
            // goes on without its recording gets a plain workout at the end.
            case .unknown:
                recordsFromNextSet = true
                return
            }
            guard recorder.startDate == nil || lift?.state == .live else { return }
            try? await saver?.run(now: .now)
        }
        // It may have been found in the middle of a long break.
        schedule()
    }

    /// An hour without a set: the recording is saved as it was at the last one, so the watch can rest too. The next set
    /// starts another one from the beginning of the lift, and that takes its place in Health.
    private func endRecordingInBreak() async {
        await oneAtATime {
            guard let recorder, let lift, lift.state == .live, isRecording(lift),
                let id = UUID(uuidString: lift.id.text)
            else { return }
            let last = lift.lastActivity.date
            guard Date.now.timeIntervalSince(last) >= LiftSession.longBreak else { return }
            // First, because a set can be logged meanwhile.
            recordsFromNextSet = true
            guard lift.hasWork else { return recorder.discard() }
            // On a locked watch it stays for the next look, or for the finish.
            _ = try? await recorder.save(lift: id, lastSet: last, endingAt: last)
        }
        lookAtMotion()
    }

    /// When the app comes to the front: Health may not have taken the last recording yet.
    func saveLeftRecording() async {
        await oneAtATime { if recorder?.startDate != nil, lift?.state != .live { await endLeftRecording() } }
    }

    // The next four only inside `oneAtATime`.

    /// Records the lift that goes on, unless that happens already.
    private func record() async {
        guard await mayRecord() else {
            recordsFromNextSet = true
            recorder?.waitForNextSet()
            return
        }
        guard let lift, lift.state == .live, !isPaused, let id = UUID(uuidString: lift.id.text)
        else { return }
        if recorder?.health.isUnasked == true {
            recordsFromNextSet = true
            recorder?.waitForAccess()
            return
        }
        await recorder?.start(id, at: lift.startedAt.date)
        if isRecording(lift) { claim(lift) }
    }

    /// Tells the phone that it doesn't have to save a workout for this lift.
    private func claim(_ lift: LiftSession) {
        try? file?.noteRecording(of: lift)
        send([])
    }

    /// Starts the recording that isn't there, unless that could end the workout of another app. `recover` looks first
    /// whether there is one, so there is never a second.
    func tryToRecord(_ moment: RecordingTries.Moment) {
        guard let recorder, recordsFromNextSet && moment != .front || recorder.hasFailed,
            recorder.mayStart(moment)
        else { return }
        recordsFromNextSet = false
        Task { await recover(mayStart: true) }
    }

    /// The recording has the ID of its lift, or of the start that this watch knew of. Unless Health refused it.
    private func isRecording(_ lift: LiftSession) -> Bool {
        guard let recorder, let started = recorder.startDate else { return false }
        if let id = recorder.liftID { return lift.starts.contains { UUID(uuidString: $0.id.text) == id } }
        return abs(lift.startedAt.date.timeIntervalSince(started)) < 5
    }

    /// Its lift was finished, but not the recording.
    private func endLeftRecording() async {
        let lifts = try? store?.read { reader in
            try reader.lifts().suffix(20).compactMap { try reader.lift($0.id) }
        }
        await endRecording(of: lifts?.last { isRecording($0) }?.id)
    }

    /// Saves the recording of a lift that is over, or drops it if there is no such lift anymore.
    private func endRecording(of id: RecordID?) async {
        let lift = id.flatMap { id in try? store?.read { try $0.lift(id) } }
        if let lift, lift.state == .finished, isRecording(lift) {
            await save(lift)
        } else {
            recorder?.discard()
        }
    }

    /// The recording becomes the workout in Health, or without one a plain workout does.
    private func save(_ lift: LiftSession) async {
        guard let id = UUID(uuidString: lift.id.text) else { return }
        do {
            let end = (lift.endedAt ?? lift.lastActivity).date
            let workout =
                isRecording(lift)
                ? try await recorder?.save(lift: id, lastSet: lift.lastSet ?? end, endingAt: end) : nil
            try await saver?.save(lift, as: workout, now: .now)
            if let effort = lift.effort { try await saver?.rate(lift, effort: effort, now: .now) }
        } catch {
            // The next look or launch tries again.
        }
    }

    /// Everything about the recording and Health. Two at the same time could miss each other's session or
    /// workout, and make a second one.
    private func oneAtATime(_ work: () async -> Void) async {
        while isSaving { try? await Task.sleep(for: .milliseconds(100)) }
        isSaving = true
        await work()
        isSaving = false
    }

    /// When the wrist comes up. The set is on the screen already, and working out today again would only
    /// delay the first tap.
    func look() {
        guard !endIfLeftOpen() else { return }
        schedule()
        join()
        tryToRecord(.front)
    }

    /// An emergency stops the timers, the haptics and the recording. The sets stay.
    private func pause(_ isPaused: Bool) {
        guard self.isPaused != isPaused else { return isPaused ? () : schedule() }
        self.isPaused = isPaused
        if isPaused {
            timer?.cancel()
            bell.cancel()
            recorder?.pause()
            lookAtMotion()
        } else {
            recorder?.resume()
            schedule()
        }
    }

    // MARK: Taps

    /// Returns whether it did something. Only once that is on the disk, the haptic plays.
    @discardableResult
    private func tap(_ change: (inout LiftFlow) throws -> LiftFlow.Outcome?) -> Bool {
        guard var flow else { return false }
        #if DEBUG
            let start = ContinuousClock.now
        #endif
        do {
            let outcome = try change(&flow)
            self.flow = flow
            guard let outcome else { return false }
            #if DEBUG
                let time = (ContinuousClock.now - start).formatted(
                    .units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))
                Logger(subsystem: "lift", category: "speed").notice("on disk after \(time, privacy: .public)")
            #endif
            switch outcome.touch {
            case .restOver: bell.restIsOver()
            case let touch?: WKInterfaceDevice.current().play(touch.haptic)
            case nil: break
            }
            isNotSaved = false
            send(outcome.records)
            schedule()
            if let lift = outcome.ended { hasEnded(lift) }
            if outcome.isOver { hasChanged() }
            return true
        } catch {
            isNotSaved = true
            WKInterfaceDevice.current().play(.failure)
            return false
        }
    }

    func start(_ today: LiftToday, _ pick: Recommendation?, _ known: Known) throws {
        guard var flow, let outcome = try flow.start(today, pick, known, now: .now) else { return }
        self.flow = flow
        if let touch = outcome.touch { WKInterfaceDevice.current().play(touch.haptic) }
        send(outcome.records)
        schedule()
        if let lift { try? file?.noteTry(of: lift) }
        let isNew = outcome.touch == .started
        Task {
            // It can be one that came from the phone a moment ago.
            if isNew { await oneAtATime { await record() } } else { await recover(mayStart: true) }
        }
    }

    /// Before Start: "Do B instead"
    func choose(_ workout: NamedWorkout) {
        guard let known = flow?.known else { return }
        // If it can't be saved, the screen still shows the one that Start begins.
        try? file?.update { $0.choose(workout.workout.id, known) }
        hasChanged()
    }

    /// The watch has questions before the first lift. During a lift there are none.
    func hasToAsk() async -> Bool {
        let asksHealth = await recorder?.health.isUndecided() == true
        questions = (asksHealth ? [.health] : []) + (reminder == nil ? [.reminder] : [])
        // Chosen on the phone.
        if let reminder, reminder != .off { await bell.askForPermission() }
        return !questions.isEmpty
    }

    /// Whatever the answer is, the lift can start.
    func ask() async {
        await recorder?.health.askForAccess()
        questions.removeAll { $0 == .health }
    }

    /// The same question about Health for a lift that was started on the phone. There it couldn't be asked: the watch has
    /// an answer of its own. Nobody has to answer it to log a set.
    func askInLift() async {
        await recorder?.health.askForAccess()
        await recover(mayStart: true)
    }

    /// For every lift from now on, on the phone too.
    func choose(_ reminder: RestReminder) async {
        guard tap({ try $0.setReminder(reminder, now: .now) }) else { return }
        questions.removeAll { $0 == .reminder }
        bell.play(reminder)
        if reminder != .off { await bell.askForPermission() }
    }

    /// The rest after the sets of an exercise, from now on and next time.
    func setRest(_ seconds: Int, of exercise: LiftSession.Exercise) {
        tap { try $0.setRest(seconds, of: exercise, now: .now) }
    }

    /// The page over the lift has changed, so a tap may have been meant for the one before.
    func notePage() { flow?.notePage(.now) }

    /// The big button, for the set that is on it.
    func log(_ set: LiftSession.Set) {
        // Yesterday's lift can still be on the screen. Then the tap wasn't meant for it.
        guard !endIfLeftOpen(), tap({ try $0.log(set, now: .now) }) else { return }
        tryToRecord(.set)
    }

    /// The reps that were done in the last set.
    func setReps(_ reps: Int, of set: LiftSession.Set) { tap { try $0.setReps(reps, of: set, now: .now) } }

    /// "Start set 1" or Next. Right after a logged set it may be a second tap or Double Tap, which does nothing.
    func goNow() { tap { try $0.goNow(.now) } }

    /// Takes back the last set, or right after a skip the skip.
    func undo() { tap { try $0.undo($0.lift?.lastLogged, now: .now) } }

    func setWeight(_ weight: Weight, of set: LiftSession.Set) {
        tap { try $0.setWeight(weight, of: set, now: .now) }
    }

    func doFirst(_ exercise: LiftSession.Exercise) { tap { $0.doFirst(exercise, now: .now) } }
    func resume(_ exercise: LiftSession.Exercise) { tap { try $0.resume(exercise, now: .now) } }
    func skipWarmUps(of set: LiftSession.Set) { tap { try $0.skipWarmUps(of: set, now: .now) } }

    /// One set more than planned. It can't be a miss, and it changes no weight.
    @discardableResult
    func addSet() -> Bool { tap { try $0.addSet(now: .now) } }

    func skipExercise(of set: LiftSession.Set) { tap { try $0.skipExercise(of: set, now: .now) } }
    func explainSkip(_ reason: LiftEvent.Reason) { tap { try $0.explainSkip(reason, now: .now) } }

    /// On to the next set, or to the end after the last one.
    func moveOn(isByItself: Bool = false) { tap { try $0.moveOn(.now, isByItself: isByItself) } }

    // MARK: Something hurts

    /// After "Something feels wrong": what the rules leave out now is already known. If the user said that
    /// something is sore and the rules can't tell which exercise loads it, they are asked.
    func askToStop(because isSore: Bool) {
        flow?.askToStop(because: isSore)
        schedule()
    }

    /// Stops these exercises and goes on with the rest. To the rules it isn't a miss.
    func stopExercises(_ exercises: [LiftSession.Exercise]) {
        tap { try $0.stopExercises(exercises, now: .now) }
    }

    func keepGoing() { tap { $0.keepGoing(now: .now) } }

    // MARK: The end

    /// The button. If the last set was long ago, the lift was over then.
    func finish() { tap { try $0.finish(now: .now) } }

    /// Saves yesterday's lift. Returns whether it did.
    @discardableResult
    private func endIfLeftOpen() -> Bool { tap { try $0.endIfLeftOpen(now: .now) } }

    private func hasEnded(_ lift: LiftSession) {
        if lift.state == .finished {
            Task { await oneAtATime { await save(lift) } }
        } else {
            recorder?.discard()
        }
        hasChanged()
    }

    func rate(_ effort: Double) {
        guard tap({ try $0.rate(effort, now: .now) }), let lift else { return }
        Task { await oneAtATime { await save(lift) } }
    }

    /// For the two logs that the question was about.
    func settle(_ twice: LoggedTwice, areOne: Bool) {
        tap { try $0.settle(twice, areOne: areOne, now: .now) }
    }

    /// Closes the summary. Not before the question is answered, which comes up in its place.
    func close() {
        guard loggedTwice == nil else { return }
        flow?.close(now: .now)
        schedule()
        hasChanged()
    }

    // MARK: Time

    /// Wakes up when a screen goes on by itself, and when a long break ends the recording. While Health records the
    /// lift, this also runs with the wrist down.
    private func schedule() {
        defer { lookAtMotion() }
        timer?.cancel()
        guard !isPaused, let flow, let next = flow.nextChange else { return bell.cancel() }
        let coming = flow.planned.map { "Next: \($0.exercise.plan.name), \($0.exercise.name(of: $0.set))" }
        bell.wait(
            for: flow.restToRemind, flow.reminder ?? .off, isMeasuring: recorder?.isMeasuring == true,
            next: coming ?? "")
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.at.timeIntervalSinceNow)), tolerance: .zero)
            guard !Task.isCancelled else { return }
            if next.isLongBreak { await self?.endRecordingInBreak() } else { self?.moveOn(isByItself: true) }
        }
    }

    /// Records how the wrist moves while the lift goes on and is measured, if the user turned that on. After it, what was
    /// recorded is cut into sets. It comes after everything else: the set is on the disk and the haptic has played.
    func lookAtMotion() {
        guard let store, let file else { return }
        let live = lift.flatMap { $0.state == .live ? $0.id : nil }
        let wish = flow?.known?.sent?.motion
        // The test copy on a real watch has no recording for Health, so there it runs as long as the app does.
        let isMeasured = recorder.map(\.isMeasuring) ?? true
        motion.record(wish?.isOn == true && isMeasured && !isPaused ? live : nil, wish)
        if live == nil { motion.cut(store, file) }
    }
}

extension LiftRecorder.Heart.Reason {
    fileprivate var state: LiveHeart.State {
        switch self {
        case .notAsked: .notAsked
        case .refused: .refused
        case .notStarted: .notStarted
        case .takenOver: .takenOver
        case .ended: .ended
        case .noBeat: .noBeat
        case .untilNextSet: .untilNextSet
        }
    }
}

extension LiftFlow.Outcome.Touch {
    fileprivate var haptic: WKHapticType {
        switch self {
        case .started: .start
        case .logged: .success
        // One light tap. The others come with a tone. The end of a rest has the reminder that was chosen for it.
        case .changed, .restOver: .click
        case .over: .stop
        case .next: .directionUp
        }
    }
}

#if DEBUG
    import Invented

    extension LiftModel {
        /// With `-lifts invented`, for a watch whose phone has no workouts.
        fileprivate func saveInventedWorkouts(in store: Store, now: Date) throws {
            guard UserDefaults.standard.string(forKey: "lifts") == "invented",
                try store.read({ try $0.workouts() }).isEmpty
            else { return }
            try store.write(now: now) { try InventedLifts.save($0) }
        }
    }
#endif
