import AppLogic
import Core
import Foundation
import OSLog
import Observation
import Store
import WatchKit

/// A lift on the watch: what is on the screen, the taps, and the rest timer.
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
        case forgotten
        case nothingLeft
        case summary
    }

    /// The lift under way, or the one that was just finished, until its summary is closed.
    private(set) var lift: LiftSession?
    /// What Start would begin. `nil` if today isn't a lift, or there are no workouts yet.
    private(set) var next: LiftToday?
    /// Of the lift that was just finished.
    private(set) var results: [LiftResult] = []
    /// The last tap didn't reach the disk.
    private(set) var isNotSaved = false
    /// The first tap on the reps gives them the Crown.
    private(set) var hasCrown = false
    private(set) var recorder: LiftRecorder?

    private var rest: LiftSession.Break?
    private var changeover: Changeover?
    private var skip: Skip?
    private var ruledOut: [LiftSession.Exercise] = []
    @ObservationIgnored private var known: Known?
    /// Something hurts that the rules can't place, so the user is asked about the exercise they're in.
    private var stopQuestion: LiftSession.Exercise?
    private var isIll = false
    private var isForgotten = false
    /// The forgotten lift that the user wants to go on with.
    private var keptGoing: RecordID?
    /// "Do another first"
    private var chosen: RecordID?
    /// When a tap last changed the reps or logged a set.
    private var lastTap = Date.distantPast

    @ObservationIgnored private var store: Store?
    @ObservationIgnored private var saver: LiftsToHealth?
    @ObservationIgnored private var send: ([Record]) -> Void = { _ in }
    @ObservationIgnored private var hasChanged: () -> Void = {}
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private let reminders = LiftReminders()

    static let changeoverSeconds = 8.0
    private static let skipSeconds = 6.0
    /// So long after a tap the whole bottom of the rest screen is the reps button, and a quick extra tap
    /// can't start the next set.
    private static let extraTapSeconds = 1.5

    /// - Parameters:
    ///   - send: Gets what was just saved, for the phone.
    ///   - hasChanged: Works out today again after a lift has ended.
    func open(
        _ store: Store, recorder: LiftRecorder?, send: @escaping ([Record]) -> Void,
        hasChanged: @escaping () -> Void
    ) {
        (self.store, self.recorder, self.send, self.hasChanged) = (store, recorder, send, hasChanged)
        saver = recorder.map { LiftsToHealth(store, $0.health) }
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
        if isForgotten { return .forgotten }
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

    /// In the test copy `-rest 5` makes every rest that short.
    private func newRest(_ lift: LiftSession?) -> LiftSession.Break? {
        guard let rest = lift?.rested else { return nil }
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
                Task { await endRecording(of: lift.id) }
            }
            lift = live
            if isNews { rest = newRest(live).flatMap { $0.end > now ? $0 : nil } }
            isForgotten = live.map { $0.isForgotten(at: now) && $0.id != keptGoing } ?? false
        }
        known = today?.known
        next = nil
        if lift == nil, let today, let pick = today.pick {
            next = try store.liftToday(pick, today.known, now: now)
        }
        ruledOut = lift.flatMap { today?.known.ruledOut(in: $0) } ?? []
        isIll = today?.known.wellbeing.isIll == true
        pause(isEmergency && lift?.state == .live)
        // Nobody goes on with it after that.
        if isEmergency, isForgotten, let lift {
            finish(at: lift.lastActivity.date, haptic: nil)
            self.lift = nil
        }
    }

    /// Once after a launch: goes on with the recording, and saves to Health what a crash kept from it.
    func recover() async {
        guard let recorder else { return }
        let isLive = lift?.state == .live && !isForgotten
        if await recorder.recover() {
            if lift?.state != .live {
                // The lift was finished, but not its recording.
                let last = try? store?.read { try $0.lifts().last { $0.state == .finished } }
                let started = recorder.startDate ?? .distantPast
                let isOfLast = last.map { abs($0.startedAt.date.timeIntervalSince(started)) < 5 } ?? false
                await endRecording(of: isOfLast ? last?.id : nil)
            }
        } else if isLive, let lift {
            // The watch was restarted. One that covers all of the lift is still one workout.
            await recorder.start(at: lift.startedAt.date)
        }
        await oneAtATime { [saver] in try? await saver?.run(now: .now) }
    }

    /// Saves the recording of a lift that is over, or drops it if there is no such lift anymore.
    private func endRecording(of id: RecordID?) async {
        let lift = id.flatMap { id in try? store?.read { try $0.lift(id) } }
        if let lift, lift.state == .finished { await save(lift) } else { recorder?.discard() }
    }

    /// Saving to Health twice at the same time could save a lift twice.
    private func oneAtATime(_ work: () async -> Void) async {
        while isSaving { try? await Task.sleep(for: .milliseconds(100)) }
        isSaving = true
        await work()
        isSaving = false
    }

    /// When the wrist comes up. The set is on the screen already, and working out today again would only
    /// delay the first tap.
    func look(now: Date = .now) {
        guard let lift, lift.isForgotten(at: now), lift.id != keptGoing else { return }
        isForgotten = true
    }

    /// An emergency stops the timers, the haptics and the recording. The sets stay.
    private func pause(_ isPaused: Bool) {
        guard self.isPaused != isPaused else { return isPaused ? () : schedule() }
        self.isPaused = isPaused
        if isPaused {
            timer?.cancel()
            reminders.cancel()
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
            send(records)
            return true
        } catch {
            isNotSaved = true
            WKInterfaceDevice.current().play(.failure)
            return false
        }
    }

    func start(_ today: LiftToday, _ pick: Recommendation, _ known: Known) throws {
        guard let store else { return }
        let now = Date.now
        let started = try store.startLift(today, pick, known, now: now, in: .current)
        WKInterfaceDevice.current().play(.start)
        clear()
        (lift, next) = (started.lift, nil)
        send(started.records)
        schedule()
        Task {
            await reminders.ask()
            await recorder?.start(at: started.lift.startedAt.date)
        }
    }

    /// The big button.
    func log() {
        // A finger that bounces must not log the next warm-up too.
        guard let set = current, Date.now.timeIntervalSince(lastTap) > 0.4 else { return }
        guard change(.success, { try $0.log(set, reps: set.goal, in: $1) }) else { return }
        (chosen, hasCrown, lastTap) = (nil, false, .now)
        rest = newRest(lift)
        if set.role != .warmup, let done = exercise(of: set), !done.isOpen { showChangeover(done) }
        schedule()
    }

    /// The reps button during the rest: one less with each tap.
    func fewer() {
        guard let last = lift?.lastLogged?.result else { return }
        setReps(last.reps - repStep, haptic: .click)
        hasCrown = true
    }

    /// 5 seconds of a hold count as one rep.
    var repStep: Int { exercise(of: lift?.lastLogged)?.plan.planned?.isSeconds == true ? 5 : 1 }

    /// The Crown has a haptic of its own.
    func setReps(_ reps: Int, haptic: WKHapticType? = nil) {
        guard let last = lift?.lastLogged, let old = last.result?.reps, max(0, reps) != old,
            change(haptic, { try $0.log(last, reps: max(0, reps), in: $1) })
        else { return }
        lastTap = .now
        if rest != nil { rest = newRest(lift) }
        if changeover != nil, let done = exercise(of: last) { showChangeover(done) }
        schedule()
    }

    /// Go now or Next. Right after a logged set it may be a late tap for one rep less, or on the changeover a
    /// second Double Tap, which does nothing.
    func goNow() {
        guard Date.now.timeIntervalSince(lastTap) < Self.extraTapSeconds else { return moveOn() }
        if changeover == nil { fewer() }
    }

    var canUndo: Bool { skip != nil || lift?.lastLogged != nil }

    /// Takes back the last set, or right after a skip the skip.
    func undo() {
        if let skip { return resume(skip.exercise) }
        guard let last = lift?.lastLogged, let exercise = exercise(of: last),
            change(.click, { try $0.reopenSet(last, in: $1.id) })
        else { return }
        clear()
        chosen = exercise.id
        schedule()
    }

    func setWeight(_ weight: Weight) {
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
        moveOn()
    }

    // MARK: Something hurts

    /// After "Something feels wrong": what the rules leave out now is already known. If the user said that
    /// something is sore and the rules can't tell which exercise loads it, they are asked.
    func askToStop(because isSore: Bool) {
        guard isSore, ruledOut.isEmpty, lift?.state == .live else { return }
        // During the rest it is about the exercise of the set before it.
        stopQuestion = exercise(of: rest == nil ? current : lift?.lastLogged)
    }

    /// Stops these exercises and goes on with the rest. To the rules it isn't a miss.
    func stopExercises(_ exercises: [LiftSession.Exercise]) {
        let isSaved = change { writer, lift in
            var lift = lift
            for exercise in exercises {
                lift = try writer.skipExercise(exercise.id, in: lift.id, because: .pain)
            }
            return lift
        }
        guard isSaved else { return }
        ruledOut = []
        clear()
        moveOn(isByItself: false)
    }

    func keepGoing() {
        if isForgotten, let lift {
            keptGoing = lift.id
            Task { await recorder?.start(at: lift.startedAt.date) }
        }
        (stopQuestion, isForgotten) = (nil, false)
        schedule()
    }

    // MARK: The end

    /// - Parameter end: Now, or when the last set was done in a lift that the user forgot.
    func finish(at end: Date? = nil, haptic: WKHapticType? = .stop) {
        guard let lift, lift.state == .live else { return }
        // Without a set there is nothing to keep.
        guard lift.exercises.contains(where: { $0.sets.contains { $0.state == .done } }) else {
            guard change(haptic, { try $0.discardLift($1) }) else { return }
            stop()
            self.lift = nil
            recorder?.discard()
            return hasChanged()
        }
        guard change(haptic, { try $0.finishLift($1.id, at: end) }), let done = self.lift else { return }
        results = (try? store?.read { try $0.results(of: done.id) }) ?? []
        stop()
        Task { await save(done) }
        hasChanged()
    }

    /// The recording becomes the workout in Health, or without one a plain workout does.
    private func save(_ lift: LiftSession) async {
        guard let id = UUID(uuidString: lift.id.text) else { return }
        await oneAtATime {
            let workout = await recorder?.save(lift: id, endingAt: (lift.endedAt ?? lift.lastActivity).date)
            // If it fails, the next launch tries again.
            _ = try? await saver?.save(lift, as: workout, now: .now)
        }
    }

    func rate(_ effort: Double) {
        guard change(.click, { try $0.editLift($1.id, effort: effort) }), let lift, let saver else { return }
        Task { await oneAtATime { try? await saver.rate(lift, effort: effort, now: .now) } }
    }

    /// Closes the summary.
    func close() {
        stop()
        (lift, results) = (nil, [])
        hasChanged()
    }

    // MARK: Time

    private func clear() {
        (rest, changeover, skip, stopQuestion, chosen, hasCrown) = (nil, nil, nil, nil, nil, false)
        isForgotten = false
    }

    private func stop() {
        clear()
        timer?.cancel()
        reminders.cancel()
    }

    private func showChangeover(_ done: LiftSession.Exercise) {
        let results = lift.flatMap { lift in try? store?.resultsSoFar(of: lift, now: .now) } ?? []
        changeover = Changeover(
            done: done, result: results.first { $0.exercise == done.id }, end: .now + Self.changeoverSeconds)
    }

    /// On to the next set, or to the end after the last one.
    func moveOn(isByItself: Bool = false) {
        let wasRest = rest != nil
        (rest, changeover, skip, hasCrown) = (nil, nil, nil, false)
        guard current != nil else { return finish() }
        if isByItself { WKInterfaceDevice.current().play(wasRest ? .notification : .directionUp) }
        schedule()
    }

    /// Wakes up when the rest is over, or when a screen goes on by itself. While Health records the lift,
    /// this also runs with the wrist down. In case it doesn't, a notification comes a moment later.
    private func schedule() {
        timer?.cancel()
        guard !isPaused, let lift, lift.state == .live else { return reminders.cancel() }
        let end = skip?.end ?? changeover?.end ?? rest?.end
        reminders.set(
            restEnd: rest?.end, next: current.map { words(for: $0) },
            forgottenAt: lift.lastActivity.date + LiftSession.forgottenAfter)
        guard let end, stopQuestion == nil, ruledOut.isEmpty else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)), tolerance: .zero)
            guard !Task.isCancelled else { return }
            self?.moveOn(isByItself: true)
        }
    }

    private func words(for set: LiftSession.Set) -> String {
        [exercise(of: set)?.plan.name, set.load].compactMap(\.self).joined(separator: ", ")
    }
}

#if DEBUG
    import Invented

    extension LiftModel {
        /// The test copy has invented workouts until the phone can make some. `-lifts none` leaves them out.
        fileprivate func saveInventedWorkouts(in store: Store, now: Date) throws {
            guard UserDefaults.standard.string(forKey: "lifts") != "none",
                try store.read({ try $0.workouts() }).isEmpty
            else { return }
            try store.write(now: now) { try InventedLifts.save($0) }
        }
    }
#endif
