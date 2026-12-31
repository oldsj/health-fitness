import AppLogic
import Core
import Foundation
import OSLog
import Observation
import Store
import WatchKit

/// A lift on the watch: what is on the screen, the taps, and the rest timer. The timer counts up by itself from each
/// logged set, and says something at the end only to those who chose that. A lift stays open until the user finishes it
/// or its day is over.
///
/// The lift itself is only ever what the database says. A tap is saved first. Then the haptic says so, and
/// the screen follows.
@Observable @MainActor
final class LiftModel {
    /// After an exercise is over. It goes on to the next one by itself.
    struct Changeover: Equatable {
        let done: LiftSession.Exercise
        /// The weight next time, and whether it changes.
        var result: LiftResult?
        var end: Date
    }

    /// Right after a skip, to say why. Nobody has to.
    struct Skip: Equatable {
        let exercise: LiftSession.Exercise
        let end: Date
    }

    enum Screen: Equatable {
        case set(LiftSession.Set)
        case rest(LiftSession.Break)
        case changeover(Changeover)
        case skipped(Skip)
        /// A sore spot rules these out. Until the user has answered, nothing else is offered.
        case stop([LiftSession.Exercise], isRuledOut: Bool)
        case ill
        case nothingLeft
        case summary
    }

    /// The lift under way, or the one that was just finished, until its summary is closed.
    private(set) var lift: LiftSession?
    /// What Start would begin. `nil` if today isn't a lift or rules one out, or there are no workouts yet.
    private(set) var next: LiftToday?
    /// Of the lift that was just finished.
    private(set) var results: [LiftResult] = []
    /// The last tap didn't reach the disk.
    private(set) var isNotSaved = false
    private(set) var recorder: LiftRecorder?
    /// What to do when a rest is over. `nil` as long as nobody has said it.
    private(set) var reminder: RestReminder?
    /// The seconds that the user chose, for each exercise.
    private var rests: [String: Int] = [:]
    /// What the watch asks before the lift can start.
    private(set) var questions: [Question] = []
    enum Question { case health, reminder }

    private var rest: LiftSession.Break?
    private var changeover: Changeover?
    private var skip: Skip?
    private var ruledOut: [LiftSession.Exercise] = []
    @ObservationIgnored private var known: Known?
    /// Something hurts that the rules can't place, so the user is asked about the exercise they're in.
    private var stopQuestion: LiftSession.Exercise?
    private var isIll = false
    /// "Do another first"
    private var chosen: RecordID?
    /// Nothing is being recorded: nothing was found after a launch, or it ended in a long break.
    @ObservationIgnored private var recordsFromNextSet = false
    /// When a tap last logged a set.
    private var lastTap = Date.distantPast
    @ObservationIgnored private var taps = TapGuard()
    @ObservationIgnored private let bell = RestBell()
    /// Chosen on the weight page, but not with Done yet. It is here because that page goes away with the wrist
    /// down.
    var picked: Weight?

    @ObservationIgnored private var store: Store?
    @ObservationIgnored private var file: LocalStateFile?
    @ObservationIgnored private var saver: LiftsToHealth?
    @ObservationIgnored private var send: ([Record]) -> Void = { _ in }
    @ObservationIgnored private var hasChanged: () -> Void = {}
    @ObservationIgnored private var mayRecord: () async -> Bool = { true }
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private var isPaused = false

    static let changeoverSeconds = 8.0
    private static let skipSeconds = 6.0
    /// So long after a tap that logged a set, a quick extra tap can't start the next one.
    private static let extraTapSeconds = 1.5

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
        saver = recorder.map { LiftsToHealth(store, $0.health) }
        recorder?.hasChanged = { [weak self] in self?.schedule() }
        // One for a rest from before a restart. If that still goes on, it is set again.
        bell.cancel()
    }

    // MARK: What is on the screen

    /// The lift has the whole screen.
    var isOn: Bool { lift != nil }

    var screen: Screen {
        guard let lift else { return .nothingLeft }
        if lift.state == .finished { return .summary }
        if isIll { return .ill }
        if !ruledOut.isEmpty { return .stop(ruledOut, isRuledOut: true) }
        if let stopQuestion { return .stop([stopQuestion], isRuledOut: false) }
        if let skip { return .skipped(skip) }
        if let changeover { return .changeover(changeover) }
        if let rest { return .rest(rest) }
        return current.map(Screen.set) ?? .nothingLeft
    }

    /// The set to do now or after the rest.
    var current: LiftSession.Set? {
        guard let lift, lift.state == .live else { return nil }
        return lift.exercises.first { $0.id == chosen }?.next ?? lift.current
    }

    func exercise(of set: LiftSession.Set?) -> LiftSession.Exercise? {
        set.flatMap { lift?.exercise(of: $0.id) }
    }

    /// When the last set was logged. The screen counts up from it.
    var restStart: Date? { lift?.restStart(at: .now) }

    /// The planned seconds of the rest that began with the last set, also once they are over. `nil` if none was planned,
    /// such as before a warm-up.
    var restSeconds: Int? { newRest(lift)?.seconds }

    /// In the test copy `-rest 5` makes every rest that short.
    private func newRest(_ lift: LiftSession?) -> LiftSession.Break? {
        guard let last = lift?.rested(rests) else { return nil }
        // The clock may have been set back since.
        let rest = LiftSession.Break(start: min(last.start, .now), seconds: last.seconds)
        #if DEBUG
            if let seconds = UserDefaults.standard.string(forKey: "rest").flatMap(Int.init) {
                return LiftSession.Break(start: rest.start, seconds: min(rest.seconds, seconds))
            }
        #endif
        return rest
    }

    /// The other exercises that have sets left.
    var others: [LiftSession.Exercise] {
        let now = exercise(of: current)?.id
        return lift?.exercises.filter { $0.isOpen && $0.id != now } ?? []
    }

    /// What was skipped or stopped and can be taken up again.
    var resumable: [LiftSession.Exercise] {
        guard let lift, lift.state == .live else { return [] }
        // Without a day from the phone, nobody knows of a sore spot either.
        return known?.resumable(in: lift) ?? lift.exercises.filter(\.canResume)
    }

    // MARK: Opening

    /// With every look at today, also after a message from the phone.
    func update(_ today: WatchToday?, isEmergency: Bool, now: Date = .now) throws {
        guard let store else { return }
        #if DEBUG
            try saveInventedWorkouts(in: store, now: now)
        #endif
        if lift?.state != .finished {
            let live = try store.read { try $0.liveLift() }
            let isNews = live?.lastLogged?.loggedAt != lift?.lastLogged?.loggedAt || live?.id != lift?.id
            // One that was finished or deleted on the phone has no summary here.
            if live == nil, let lift {
                stop()
                Task { await oneAtATime { await endRecording(of: lift.id) } }
            }
            lift = live
            if isNews { rest = newRest(live).flatMap { $0.end > now ? $0 : nil } }
        }
        // A day that can't be read says nothing new, so a lift that is going on keeps what was known.
        if today != nil || lift?.state != .live { known = today?.known }
        let wasOn = known?.sent?.tapsWhenRestIsOver == true
        let oldRests = rests
        (reminder, rests) = try store.read { (try $0.restReminder(wasOn: wasOn), try $0.chosenRests()) }
        if rests != oldRests, rest != nil { rest = newRest(lift) }
        next = nil
        if lift == nil, let today {
            let wishes = file?.state.wishes(today.known)
            if let pick = today.pick {
                next = try store.liftToday(pick, today.known, wishes: wishes, now: now)
            } else if let own = today.own {
                next = try store.liftToday(own, today.known, wishes: wishes, now: now)
            }
        }
        ruledOut = lift.flatMap { known?.ruledOut(in: $0) } ?? []
        isIll =
            try today?.known.wellbeing.isIll
            ?? store.read { try $0.openReports() }.contains { $0.what == .ill }
        pause(isEmergency && lift?.state == .live)
        endIfLeftOpen()
    }

    /// After a launch, and when the system says that it started the app again: goes on with the recording,
    /// and saves to Health what a crash kept from it.
    ///
    /// - Parameter mayStart: The user is lifting right now. Without that a new recording could end the
    ///   workout of another app.
    func recover(mayStart: Bool = false) async {
        guard let recorder else { return }
        await oneAtATime {
            let id = lift.flatMap { $0.state == .live ? UUID(uuidString: $0.id.text) : nil }
            var found = await recorder.recover(id)
            for _ in 0..<2 where found == .unknown {
                try? await Task.sleep(for: .seconds(1))
                found = await recorder.recover(id)
            }
            recordsFromNextSet = false
            switch found {
            case .found:
                if let lift, lift.state == .live, isRecording(lift) {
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
        await recorder?.start(id, at: lift.startedAt.date)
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

    /// The recording has the ID of its lift, unless Health refused it at the start.
    private func isRecording(_ lift: LiftSession) -> Bool {
        guard let recorder, let started = recorder.startDate else { return false }
        if let id = recorder.liftID { return id == UUID(uuidString: lift.id.text) }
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
        } else {
            recorder?.resume()
            schedule()
        }
    }

    // MARK: Taps

    /// Returns whether it is on the disk. Only then the haptic plays.
    @discardableResult
    private func change(
        _ haptic: WKHapticType? = .click, _ change: (Writer, LiftSession) throws -> LiftSession
    ) -> Bool {
        guard let store, let lift else { return false }
        #if DEBUG
            let start = ContinuousClock.now
        #endif
        do {
            var new = lift
            let records = try store.write(now: .now) { new = try change($0, lift) }
            #if DEBUG
                let time = (ContinuousClock.now - start).formatted(
                    .units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))
                Logger(subsystem: "lift", category: "speed").notice("on disk after \(time, privacy: .public)")
            #endif
            if let haptic { WKInterfaceDevice.current().play(haptic) }
            (self.lift, isNotSaved) = (new, false)
            // Undo can open an exercise again that a sore spot has ruled out since.
            ruledOut = known?.ruledOut(in: new) ?? []
            send(records)
            return true
        } catch {
            isNotSaved = true
            WKInterfaceDevice.current().play(.failure)
            return false
        }
    }

    func start(_ today: LiftToday, _ pick: Recommendation?, _ known: Known) throws {
        guard let store else { return }
        let now = Date.now
        let started = try store.startLift(today, pick, known, now: now, in: .current)
        WKInterfaceDevice.current().play(.start)
        clear()
        (lift, next) = (started.lift, nil)
        send(started.records)
        schedule()
        Task { await oneAtATime { await record() } }
    }

    /// Before Start: "Do B instead"
    func choose(_ workout: NamedWorkout) {
        guard let known else { return }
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

    /// For every lift from now on, on the phone too.
    func choose(_ reminder: RestReminder) async {
        guard save({ try $0.save(reminder, on: LocalDate(.now), now: .now) }) else { return }
        self.reminder = reminder
        questions.removeAll { $0 == .reminder }
        bell.play(reminder)
        schedule()
        if reminder != .off { await bell.askForPermission() }
    }

    /// The rest after the sets of an exercise, from now on and next time.
    func setRest(_ seconds: Int, of exercise: LiftSession.Exercise) {
        let id = exercise.plan.exercise.id
        guard let record = RecordID(id), seconds != restSeconds(of: exercise),
            save({ try $0.saveRest(seconds, of: record, on: LocalDate(.now), now: .now) })
        else { return }
        rests[id] = seconds
        if changeover == nil, skip == nil { rest = newRest(lift).flatMap { $0.end > .now ? $0 : nil } }
        schedule()
    }

    func restSeconds(of exercise: LiftSession.Exercise) -> Int { lift?.rest(of: exercise, rests) ?? 0 }

    /// Something that isn't part of the lift.
    private func save(_ change: (Writer) throws -> Void) -> Bool {
        do {
            guard let records = try store?.write(now: .now, change) else { return false }
            send(records)
            return true
        } catch {
            WKInterfaceDevice.current().play(.failure)
            return false
        }
    }

    /// The page over the lift has changed, so a tap may have been meant for the one before.
    func notePage() { taps.note(.now) }

    /// The big button.
    func log() {
        // Yesterday's lift can still be on the screen. Then the tap wasn't meant for it.
        guard !endIfLeftOpen(), let set = current, taps.allows(.now) else { return }
        guard change(.success, { try $0.log(set, reps: set.goal, in: $1) }) else { return }
        (chosen, lastTap, picked) = (nil, .now, nil)
        taps.note(.now)
        rest = newRest(lift)
        if set.role != .warmup, let done = exercise(of: set), !done.isOpen { showChangeover(done) }
        schedule()
        tryToRecord(.set)
    }

    /// 5 seconds of a hold count as one rep.
    var repStep: Int { exercise(of: lift?.lastLogged)?.plan.planned?.isSeconds == true ? 5 : 1 }

    /// The Crown has a haptic of its own.
    func setReps(_ reps: Int, haptic: WKHapticType? = nil) {
        guard let last = lift?.lastLogged, let old = last.result?.reps, max(0, reps) != old,
            change(haptic, { try $0.log(last, reps: max(0, reps), in: $1) })
        else { return }
        taps.note(.now)
        if rest != nil { rest = newRest(lift) }
        if changeover != nil, let done = exercise(of: last) { showChangeover(done) }
        schedule()
    }

    /// "Start set 1" or Next. Right after a logged set it may be a second tap or Double Tap, which does nothing.
    func goNow() { if Date.now.timeIntervalSince(lastTap) >= Self.extraTapSeconds { moveOn() } }

    var canUndo: Bool { skip != nil || lift?.lastLogged != nil }

    /// Takes back the last set, or right after a skip the skip.
    func undo() {
        guard taps.allows(.now) else { return }
        if let skip { return resume(skip.exercise) }
        guard let last = lift?.lastLogged, let exercise = exercise(of: last),
            change(.click, { try $0.reopenSet(last, in: $1.id) })
        else { return }
        clear()
        chosen = exercise.id
        schedule()
    }

    func setWeight(_ weight: Weight) {
        picked = nil
        guard let set = current, weight != set.weight else { return }
        change { try $0.changeWeight(of: set.id, to: weight, in: $1.id) }
    }

    func doFirst(_ exercise: LiftSession.Exercise) {
        clear()
        chosen = exercise.id
        schedule()
    }

    func resume(_ exercise: LiftSession.Exercise) {
        guard change(.click, { try $0.resumeExercise(exercise.id, in: $1.id) }) else { return }
        doFirst(exercise)
    }

    func skipWarmUps() {
        guard let exercise = exercise(of: current) else { return }
        let sets = exercise.openSets.filter { $0.role == .warmup }.map(\.id)
        change { try $0.dropSets(sets, in: $1.id) }
    }

    /// The exercise that one more set would be for: the one on the screen, or the one that was just done.
    var exerciseToAddTo: LiftSession.Exercise? {
        let exercise =
            changeover != nil || current == nil ? exercise(of: lift?.lastLogged) : exercise(of: current)
        return exercise.flatMap { known?.mayAddSet(to: $0) ?? $0.canAddSet ? $0 : nil }
    }

    /// One set more than planned. It can't be a miss, and it changes no weight.
    @discardableResult
    func addSet() -> Bool {
        guard taps.allows(.now), let exercise = exerciseToAddTo else { return false }
        let wasOver = !exercise.isOpen
        guard change(.click, { try $0.addSet(to: exercise.id, in: $1.id) }) else { return false }
        if wasOver {
            // Back to it, with the rest after the set that was the last one.
            clear()
            chosen = exercise.id
            rest = newRest(lift).flatMap { $0.end > .now ? $0 : nil }
        }
        schedule()
        return true
    }

    func skipExercise() {
        guard let exercise = exercise(of: current),
            change(.click, { try $0.skipExercise(exercise.id, in: $1.id) })
        else { return }
        clear()
        skip = Skip(exercise: exercise, end: .now + Self.skipSeconds)
        schedule()
    }

    func explainSkip(_ reason: LiftEvent.Reason) {
        guard let skip, change(nil, { try $0.explainSkip(of: skip.exercise.id, in: $1.id, because: reason) })
        else { return }
        clear()
        schedule()
    }

    // MARK: Something hurts

    /// After "Something feels wrong": what the rules leave out now is already known. If the user said that
    /// something is sore and the rules can't tell which exercise loads it, they are asked.
    func askToStop(because isSore: Bool) {
        guard isSore, ruledOut.isEmpty, let lift, lift.state == .live else { return }
        stopQuestion = lift.exerciseThatHurts(current: current, isChangeover: changeover != nil)
        schedule()
    }

    /// Stops these exercises and goes on with the rest. To the rules it isn't a miss.
    func stopExercises(_ exercises: [LiftSession.Exercise]) {
        guard taps.allows(.now) else { return }
        let isSaved = change { writer, lift in
            var lift = lift
            for exercise in exercises {
                lift = try writer.skipExercise(exercise.id, in: lift.id, because: .pain)
            }
            return lift
        }
        guard isSaved else { return }
        clear()
        schedule()
    }

    func keepGoing() {
        guard taps.allows(.now) else { return }
        stopQuestion = nil
        schedule()
    }

    // MARK: The end

    /// The button. If the last set was long ago, the lift was over then.
    func finish() {
        guard taps.allows(.now) else { return }
        end()
    }

    /// A lift that stayed open until its day was over is saved as of its last set, whatever is on the screen. Nobody is
    /// asked, and the new day opens without its summary. A set can still be corrected on the phone.
    @discardableResult
    private func endIfLeftOpen() -> Bool {
        guard let lift, lift.isLeftOpen(at: .now, in: .current) else { return false }
        // "Did it hurt?" was never answered, so its weight doesn't go up.
        for exercise in ruledOut + [stopQuestion].compactMap(\.self) {
            change(nil) { try $0.skipExercise(exercise.id, in: $1.id, because: .pain) }
        }
        end(haptic: nil, hasSummary: false)
        return true
    }

    private func end(haptic: WKHapticType? = .stop, hasSummary: Bool = true) {
        guard let lift, lift.state == .live else { return }
        guard change(haptic, { try $0.endLift($1, now: .now) }), let done = self.lift else { return }
        guard done.state == .finished else {
            stop()
            self.lift = nil
            recorder?.discard()
            return hasChanged()
        }
        results = hasSummary ? (try? store?.read { try $0.results(of: done.id) }) ?? [] : []
        stop()
        if !hasSummary { self.lift = nil }
        Task { await oneAtATime { await save(done) } }
        hasChanged()
    }

    func rate(_ effort: Double) {
        guard change(.click, { try $0.editLift($1.id, effort: effort) }), let lift else { return }
        Task { await oneAtATime { await save(lift) } }
    }

    /// Closes the summary.
    func close() {
        stop()
        (lift, results) = (nil, [])
        hasChanged()
    }

    // MARK: Time

    private func clear() {
        taps.note(.now)
        picked = nil
        (rest, changeover, skip, stopQuestion, chosen) = (nil, nil, nil, nil, nil)
    }

    private func stop() {
        clear()
        timer?.cancel()
        bell.cancel()
    }

    private func showChangeover(_ done: LiftSession.Exercise) {
        let results = lift.flatMap { lift in try? store?.resultsSoFar(of: lift, now: .now) } ?? []
        changeover = Changeover(
            done: done, result: results.first { $0.exercise == done.id }, end: .now + Self.changeoverSeconds)
    }

    /// On to the next set, or to the end after the last one.
    func moveOn(isByItself: Bool = false) {
        let isRestOver = isByItself && rest != nil && skip == nil && changeover == nil
        taps.note(.now)
        (rest, changeover, skip) = (nil, nil, nil)
        // Only a tap finishes. The user may want to undo something, or take an exercise up again.
        guard current != nil || isByItself else { return end() }
        if isByItself {
            if isRestOver { bell.restIsOver() } else { WKInterfaceDevice.current().play(.directionUp) }
        }
        schedule()
    }

    /// Wakes up when a screen goes on by itself, and when a long break ends the recording. While Health records the
    /// lift, this also runs with the wrist down.
    private func schedule() {
        timer?.cancel()
        guard !isPaused, let lift, lift.state == .live else { return bell.cancel() }
        let coming = current.flatMap { set in
            exercise(of: set).map { "Next: \($0.plan.name), \($0.name(of: set))" }
        }
        bell.wait(
            for: mayGoOn && skip == nil && changeover == nil ? rest : nil, reminder ?? .off,
            isMeasuring: recorder?.isMeasuring == true, next: coming ?? "")
        let next = mayGoOn ? skip?.end ?? changeover?.end ?? rest?.end : nil
        let end = next ?? lift.lastActivity.date + LiftSession.longBreak
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)), tolerance: .zero)
            guard !Task.isCancelled else { return }
            if next == nil { await self?.endRecordingInBreak() } else { self?.moveOn(isByItself: true) }
        }
    }

    /// Nobody is told to go on with something that may be over.
    var mayGoOn: Bool { stopQuestion == nil && ruledOut.isEmpty && !isIll }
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
