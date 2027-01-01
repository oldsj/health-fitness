import Core
import Foundation
import Store

/// A lift under way: what is on the screen, and what each tap does. The watch and the phone both run this one, each over
/// its own database, so they can't differ. Haptics, timers and Apple Health are the app's.
///
/// The lift itself is only ever what the database says, and a tap is saved before the screen follows. Each tap names the
/// set that it was shown for. So a tap on both devices is one set, and a tap on a screen that is behind can never log a
/// set that the user didn't see.
///
/// A tap returns `nil` when it did nothing, and throws when it didn't reach the disk. Then nothing has changed.
public struct LiftFlow: Sendable {
    /// After an exercise is over. It goes on to the next one by itself.
    public struct Changeover: Equatable, Sendable {
        public let done: LiftSession.Exercise
        /// The weight next time, and whether it changes.
        public let result: LiftResult?
        public let end: Date
    }

    /// Right after a skip, to say why. Nobody has to.
    public struct Skip: Equatable, Sendable {
        /// With the skip, so that only this one is taken back.
        public let exercise: LiftSession.Exercise
        public let end: Date
    }

    public enum Screen: Equatable, Sendable {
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

    /// What a tap did.
    public struct Outcome: Sendable {
        /// What the user should feel or hear.
        public enum Touch: Sendable { case started, logged, changed, over, next, restOver }

        /// For the other device, at once. Hand it over also when it is empty: a choice that is no event goes with it.
        public var records: [Record] = []
        public var touch: Touch?
        /// The lift that this ended. It was discarded if no work set was done in it.
        public var ended: LiftSession?
        /// The other device ended the lift a moment before. What was tapped is in it, and the app has to look again.
        public var isOver = false
    }

    /// Something that the other device did and that changed this screen.
    public struct News: Equatable, Sendable {
        public enum What: Equatable, Sendable {
            case logged(LiftSession.Set)
            case takenBack(LiftSession.Set)
            /// It was finished there, or dropped because no set was done.
            case finished
            /// Another exercise first, a skip, a weight, or the rest is over.
            case changed
        }
        public let what: What
        public let at: Date
    }

    /// Reps always say whose they are.
    public struct Reps: Equatable, Sendable {
        public let set: LiftSession.Set
        public let exercise: LiftSession.Exercise
        public let count: Int
    }

    /// The lift under way, or the one that was just finished, until its summary is closed.
    public private(set) var lift: LiftSession?
    /// What Start would begin. `nil` if today isn't a lift or rules one out, or there are no workouts yet.
    public private(set) var next: LiftToday?
    /// Of the lift that was just finished here.
    public private(set) var results: [LiftResult] = []
    public private(set) var news: News?
    /// Chosen on the weight page, but not with Done yet. It is here because that page goes away with the wrist down.
    public var picked: Weight?
    /// For the test copy, which can make every rest shorter.
    public var longestRest: Int?

    private var rest: LiftSession.Break?
    private var changeover: Changeover?
    private var skip: Skip?
    public private(set) var ruledOut: [LiftSession.Exercise] = []
    /// The day that `look` was given last.
    public private(set) var known: Known?
    /// What to do when a rest is over. `nil` as long as nobody has said it. Both devices keep it, and the later one counts.
    public private(set) var reminder: RestReminder?
    /// The seconds that the user chose for each exercise, on either device.
    private var rests: [String: Int] = [:]
    /// Something hurts that the rules can't place, so the user is asked about the exercise they're in.
    private var stopQuestion: LiftSession.Exercise?
    private var isIll = false
    /// As it was last read or said here. `chosen` has what still holds of it.
    private var nextUp: NextUp?
    /// When a tap last logged a set, or answered a question that took the place of another screen.
    private var lastTap = Date.distantPast
    private var taps = TapGuard()

    private let store: Store
    private let file: LocalStateFile
    private let zone: TimeZone

    public static let changeoverSeconds = 8.0
    static let skipSeconds = 6.0
    /// So long after a tap that logged a set, a quick extra tap can't start the next one. And so long after the other
    /// device changed the screen, a tap was meant for the one before.
    static let extraTapSeconds = 1.5
    /// The day after, nobody looks at the summary anymore.
    static let summarySeconds = 12 * 3_600.0

    public init(_ store: Store, _ file: LocalStateFile, in zone: TimeZone = .current) {
        (self.store, self.file, self.zone) = (store, file, zone)
    }

    // MARK: What is on the screen

    public var screen: Screen {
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
    public var current: LiftSession.Set? {
        guard let lift, lift.state == .live else { return nil }
        return lift.exercises.first { isChosen($0.id, chosen?.exercise) }?.next ?? lift.current
    }

    /// What was chosen before a set, for as long as it holds.
    private var chosen: NextUp? {
        guard let nextUp, let lift, lift.isStarted(as: nextUp.lift),
            nextUp.after.flatMap(RecordID.init).map(lift.known) == lift.lastLogged?.id
        else { return nil }
        return nextUp
    }

    /// What was chosen can have the ID of another start.
    private func isChosen(_ id: RecordID, _ choice: String?) -> Bool {
        choice.flatMap(RecordID.init).map { lift?.known($0) == id } == true
    }

    public func exercise(of set: LiftSession.Set?) -> LiftSession.Exercise? {
        set.flatMap { lift?.exercise(of: $0.id) }
    }

    /// What the button logs for a set: the plan's reps, or those that were set for it on either device.
    public func reps(of set: LiftSession.Set) -> Int {
        chosen.flatMap { isChosen(set.id, $0.set) ? $0.reps : nil } ?? set.goal
    }

    /// The next set, with the reps that are planned for it.
    public var planned: Reps? {
        guard let set = current, let exercise = exercise(of: set) else { return nil }
        return Reps(set: set, exercise: exercise, count: reps(of: set))
    }

    /// The last set, with the reps that were done in it. `nil` after a warm-up: nothing depends on its reps, and beside
    /// the next set they would read as its plan.
    public var done: Reps? {
        guard let set = lift?.lastLogged, set.role != .warmup, let count = set.result?.reps,
            let exercise = exercise(of: set)
        else { return nil }
        return Reps(set: set, exercise: exercise, count: count)
    }

    /// When the last set was logged. The screen counts up from it.
    public func restStart(at now: Date) -> Date? { lift?.restStart(at: now) }

    /// The planned seconds of the rest that began then, also once they are over. `nil` if none was planned, such as before
    /// a warm-up.
    public func restSeconds(at now: Date) -> Int? { newRest(at: now)?.seconds }

    /// Between the work sets of an exercise.
    public func restSeconds(of exercise: LiftSession.Exercise) -> Int { lift?.rest(of: exercise, rests) ?? 0 }

    private func newRest(at now: Date) -> LiftSession.Break? {
        guard let last = lift?.rested(rests) else { return nil }
        // The clock may have been set back since, or the other device's is ahead.
        return .init(start: min(last.start, now), seconds: min(last.seconds, longestRest ?? .max))
    }

    /// The other exercises that have sets left.
    public var others: [LiftSession.Exercise] {
        let now = exercise(of: current)?.id
        return lift?.exercises.filter { $0.isOpen && $0.id != now } ?? []
    }

    /// What was skipped or stopped and can be taken up again.
    public var resumable: [LiftSession.Exercise] {
        guard let lift, lift.state == .live else { return [] }
        // Without a day from the phone, nobody knows of a sore spot either.
        return known?.resumable(in: lift) ?? lift.exercises.filter(\.canResume)
    }

    /// Nobody is told to go on with something that may be over.
    public var mayGoOn: Bool { stopQuestion == nil && ruledOut.isEmpty && !isIll }

    public var canUndo: Bool { skip != nil || lift?.lastLogged != nil }

    /// 5 seconds of a hold count as one rep.
    public func repStep(of set: LiftSession.Set?) -> Int {
        exercise(of: set)?.plan.planned?.isSeconds == true ? 5 : 1
    }

    /// Whether the other device shows the same.
    public func inStep(at now: Date) -> InStep {
        lift.flatMap { try? store.inStep(on: $0, file, now: now) } ?? .alone
    }

    /// When the screen changes by itself, or a long break begins.
    public var nextChange: (at: Date, isLongBreak: Bool)? {
        guard let lift, lift.state == .live else { return nil }
        if mayGoOn, let end = skip?.end ?? changeover?.end ?? rest?.end { return (end, false) }
        return (lift.lastActivity.date + LiftSession.longBreak, true)
    }

    /// Whether this device says that the rest is over. Only one of the two does: the one that the set before it was logged
    /// on, because that is where the user is. Both work it out from the same events. While they are apart, each knows only
    /// the sets that were logged on it.
    public var remindsHere: Bool { lift?.lastLoggedOn == store.deviceID }

    /// The rest whose end this device has to say. `nil` if the user doesn't want that, or if the other device does it.
    public var restToRemind: LiftSession.Break? {
        guard mayGoOn, skip == nil, changeover == nil, remindsHere, wantsReminder else { return nil }
        return rest
    }

    private var wantsReminder: Bool { reminder.map { $0 != .off } == true }

    // MARK: Looking

    /// With every look at today, also after a message from the other device.
    ///
    /// - Parameters:
    ///   - known: `nil` without a day.
    ///   - isIll: What the reports say, also without a day.
    /// - Returns: The lift that was on the screen and isn't anymore, by something on the other device.
    @discardableResult
    public mutating func look(
        _ known: Known?, _ pick: Recommendation?, _ own: OwnWorkouts?, isIll: Bool, now: Date
    ) throws -> LiftSession? {
        var gone: LiftSession?
        if let done = lift, done.state == .finished { try lookAgain(at: done, now) }
        if lift?.state != .finished {
            let (before, place, choice, oldRests) = (lift, place, nextUp, rests)
            let live = try store.read {
                rests = try $0.chosenRests()
                return try $0.liveLift()
            }
            // One that was finished or deleted on the other device has no summary here.
            if live == nil, before != nil { clear(now) }
            if let before, live?.isStarted(as: before.id.text) != true { gone = before }
            (lift, nextUp) = (live, file.state.lifting?.nextUp ?? nextUp)
            if live != before || nextUp != choice || rests != oldRests { follow(from: before, place, now) }
            if live == nil, store.role == .phone { try openForQuestion(now) }
        }
        // A day that can't be read says nothing new, so a lift that is going on keeps what was known.
        if known != nil || lift?.state != .live { self.known = known }
        // From a version that knew only yes or no.
        let wasOn = (self.known?.sent?.tapsWhenRestIsOver ?? file.state.tapsWhenRestIsOver) == true
        reminder = try store.read { try $0.restReminder(wasOn: wasOn) }
        next = nil
        if lift == nil, let known {
            let wishes =
                store.role == .phone ? known.liftWishes(file.state.liftWishes) : file.state.wishes(known)
            if let pick {
                next = try store.liftToday(pick, known, wishes: wishes, now: now)
            } else if let own {
                next = try store.liftToday(own, known, wishes: wishes, now: now)
            }
        }
        ruledOut = lift.flatMap { self.known?.ruledOut(in: $0) } ?? []
        self.isIll = isIll
        return gone
    }

    /// Sets of the other device can still come in under the summary, also with a question.
    private mutating func lookAgain(at done: LiftSession, _ now: Date) throws {
        guard let new = try store.read({ try $0.lift(done.id) }), new.state == .finished, !isOld(new, now)
        else {
            return close(now: now)
        }
        guard new != done else { return }
        lift = new
        results = (try? store.read { try $0.results(of: new.id) }) ?? results
    }

    /// Or they come in once the lift is over and its summary is gone. Nothing may count as one without a word, so the phone
    /// has the summary again, with the question.
    private mutating func openForQuestion(_ now: Date) throws {
        let clocks = file.state.lifting?.clocks
        let lifts = try store.read { try $0.recentLifts(since: now - 2 * Self.summarySeconds) }
        lift = lifts.last {
            $0.state == .finished && !isOld($0, now)
                && !$0.loggedTwice(clocks, on: store.deviceID).toAsk.isEmpty
        }
        if let lift { results = (try? store.read { try $0.results(of: lift.id) }) ?? [] }
    }

    private func isOld(_ lift: LiftSession, _ now: Date) -> Bool {
        now.timeIntervalSince((lift.endedAt ?? lift.lastActivity).date) >= Self.summarySeconds
    }

    /// The rest and the news after a change that wasn't made with a tap here.
    ///
    /// - Parameters:
    ///   - before: The lift as it was on the screen.
    ///   - place: Where the screen was.
    private mutating func follow(from before: LiftSession?, _ place: Place, _ now: Date) {
        guard let lift else {
            if before != nil { say(.finished, now) }
            return
        }
        let last = lift.lastLogged
        let isOther =
            last?.id != before?.lastLogged.map { lift.known($0.id) }
            || last?.loggedAt != before?.lastLogged?.loggedAt
        let isSame = before.map { lift.isStarted(as: $0.id.text) } == true
        if isOther || !isSame { (changeover, skip) = (nil, nil) }
        if let old = skip?.exercise, lift.exercises.contains(where: { $0.id == old.id && $0.isOpen }) {
            skip = nil
        }
        restAgain(now)
        guard let before else { return }

        func done(_ lift: LiftSession) -> [LiftSession.Set] {
            lift.exercises.flatMap(\.sets).filter { $0.state == .done }
        }
        let (old, new) = (done(before), done(lift))
        if isSame, isOther, let last, !old.contains(where: { lift.known($0.id) == last.id }) {
            say(.logged(last), now)
            // Where its reps can be corrected, as on the device that it was logged on.
            if last.role != .warmup, let done = lift.exercise(of: last.id), !done.isOpen,
                let at = last.loggedAt?.date, now.timeIntervalSince(at) < Self.changeoverSeconds,
                chosen?.isRestOver != true
            {
                showChangeover(done, now)
            }
        } else if isSame, let set = old.first(where: { set in !new.contains { $0.id == lift.known(set.id) } })
        {
            say(.takenBack(set), now)
        } else if !isSamePlace(as: place) {
            say(.changed, now)
        }
    }

    /// The rest and the changeover, after something other than a log here. An exercise can have been taken up again, or be
    /// complete, and the rest is longer after a miss that was corrected on the other device.
    private mutating func restAgain(_ now: Date) {
        if let done = changeover?.done,
            lift?.exercises.contains(where: { $0.id == done.id && $0.isOpen }) == true
        {
            changeover = nil
        }
        rest = changeover == nil && skip == nil ? newRest(at: now).flatMap { $0.end > now ? $0 : nil } : nil
        if chosen?.isRestOver == true { (rest, changeover) = (nil, nil) }
    }

    /// Where the screen is. With another weight or other reps it is still the same place.
    private enum Place: Equatable {
        case set(RecordID)
        case rest(RecordID?)
        case between(RecordID)
        case skipped(RecordID)
        case other
    }

    private func isSamePlace(as old: Place) -> Bool {
        func known(_ id: RecordID) -> RecordID { lift?.known(id) ?? id }
        return switch old {
        case .set(let id): place == .set(known(id))
        case .rest(let id): place == .rest(id.map(known))
        case .between(let id): place == .between(known(id))
        case .skipped(let id): place == .skipped(known(id))
        case .other: place == old
        }
    }

    private var place: Place {
        switch screen {
        case .set(let set): .set(set.id)
        case .rest: .rest(current?.id)
        case .changeover(let changeover): .between(changeover.done.id)
        case .skipped(let skip): .skipped(skip.exercise.id)
        case .stop, .ill, .nothingLeft, .summary: .other
        }
    }

    private mutating func say(_ what: News.What, _ now: Date) {
        news = News(what: what, at: now)
        taps.note(now, for: Self.extraTapSeconds)
    }

    /// The screen has changed, so a tap may have been meant for the one before.
    public mutating func notePage(_ now: Date) { taps.note(now) }

    // MARK: Taps

    /// Takes in what has come from the other device since the last look, before a tap changes it.
    private mutating func catchUp(_ now: Date) throws {
        guard let before = lift, before.state == .live, let new = try store.read({ try $0.lift(before.id) }),
            new != before, new.state == .live
        else { return }
        let place = place
        (lift, nextUp) = (new, file.state.lifting?.nextUp ?? nextUp)
        follow(from: before, place, now)
    }

    private mutating func save(
        _ now: Date, touch: Outcome.Touch? = .changed, _ change: (Writer, LiftSession) throws -> LiftSession
    ) throws -> Outcome? {
        try catchUp(now)
        guard let lift else { return nil }
        var (old, new) = (lift, lift)
        let records = try store.write(now: now) { writer in
            old = try writer.reader.lift(lift.id) ?? lift
            new = try change(writer, old)
        }
        guard lift.state != .live || old.state == .live else {
            return Outcome(records: records, touch: touch, isOver: true)
        }
        self.lift = new
        // Undo can open an exercise again that a sore spot has ruled out since.
        ruledOut = known?.ruledOut(in: new) ?? []
        return Outcome(records: records, touch: touch)
    }

    /// Something that is no event. The other device gets it with the next message.
    private mutating func choose(_ now: Date, _ change: (inout NextUp) -> Void) {
        guard let lift else { return }
        let before = chosen ?? NextUp(lift: lift.id.text, after: lift.lastLogged?.id.text)
        var next = before
        change(&next)
        guard next != before else { return }
        (next.version, next.device) = ((file.state.lifting?.nextUp?.version ?? 0) + 1, store.deviceID.text)
        next.at = now
        nextUp = next
        // If it can't be saved, it still holds here until the app is closed.
        try? file.update { $0.lifting[orNew: LiftSync()].nextUp = next }
    }

    /// Starts today's lift, with the same stops on both devices. If one is under way already, also one that came from the
    /// other device a moment ago, this joins it.
    public mutating func start(
        _ today: LiftToday, _ pick: Recommendation?, _ known: Known, now: Date
    ) throws -> Outcome? {
        guard known.wellbeing.emergencies.isEmpty, !known.hasPossibleClot, !known.wellbeing.isIll,
            today.canStart
        else { return nil }
        if let live = try store.read({ try $0.liveLift() }) {
            clear(now)
            (lift, next, nextUp) = (live, nil, file.state.lifting?.nextUp)
            follow(from: nil, .other, now)
            return Outcome()
        }
        let started = try store.startLift(today, pick, known, now: now, in: zone)
        clear(now)
        (lift, next, news) = (started.lift, nil, nil)
        return Outcome(records: started.records, touch: .started)
    }

    /// The big button, for the set that it was shown for. If that one is in already, from the other device, it stays as it
    /// is, and nothing else is logged.
    public mutating func log(_ shown: LiftSession.Set, now: Date) throws -> Outcome? {
        guard taps.allows(now), let lift, lift.state == .live, lift.exercise(of: shown.id) != nil else {
            return nil
        }
        let reps = reps(of: shown)
        // What was on the screen is what was lifted.
        let weight = shown.weight
        let (clocks, device) = (file.state.lifting?.clocks, store.deviceID)
        var isNew = false
        guard
            let outcome = try save(
                now, touch: .logged,
                { writer, lift in
                    let id = lift.known(shown.id)
                    let isDone = lift.exercise(of: id)?.sets.first { $0.id == id }?.state == .done
                    // It is in already, unless the other device logged it a while ago and this screen didn't show that.
                    let logs = lift.logged.filter { $0.set == id }
                    let isIn =
                        logs.isEmpty
                        || logs.contains {
                            $0.device == device || clocks.areOneSet(here: now, there: $0.at.date) == true
                        }
                    if isDone, isIn { return lift }
                    isNew = true
                    return try writer.log(shown, reps: reps, in: lift, weight: weight, isTap: true)
                })
        else { return nil }
        guard !outcome.isOver else { return outcome }
        (lastTap, picked, skip, changeover) = (now, nil, nil, nil)
        // What was logged there may have been the last tap that the user saw, so nothing follows at once.
        taps.note(now, for: isNew ? TapGuard.pause : Self.extraTapSeconds)
        rest = newRest(at: now)
        if shown.role != .warmup, let done = exercise(of: shown), !done.isOpen { showChangeover(done, now) }
        return outcome
    }

    /// The reps that were done in the last set, after they were logged.
    public mutating func setReps(_ reps: Int, of shown: LiftSession.Set, now: Date) throws -> Outcome? {
        guard let last = lift?.lastLogged, last.id == shown.id, let old = last.result?.reps,
            max(0, reps) != old,
            let outcome = try save(now, { try $0.log(last, reps: max(0, reps), in: $1) })
        else { return nil }
        taps.note(now)
        if rest != nil { rest = newRest(at: now) }
        if changeover != nil, let done = exercise(of: last) { showChangeover(done, now) }
        return outcome
    }

    /// The reps that the button will log for the next set. Nothing is logged by it.
    public mutating func planReps(_ reps: Int, of shown: LiftSession.Set, now: Date) -> Outcome? {
        guard let set = current, set.id == shown.id else { return nil }
        choose(now) { ($0.set, $0.reps) = (set.id.text, max(0, reps)) }
        return Outcome(touch: .changed)
    }

    /// "Start set 1" or Next. Right after a logged set it may be a second tap or Double Tap, which does nothing.
    public mutating func goNow(_ now: Date) throws -> Outcome? {
        isExtraTap(now) ? nil : try moveOn(now)
    }

    /// The button for the next step has changed a moment ago, by a tap or by the other device.
    private func isExtraTap(_ now: Date) -> Bool {
        [lastTap, news?.at].contains { at in
            at.map { (0..<Self.extraTapSeconds).contains(now.timeIntervalSince($0)) } == true
        }
    }

    /// Takes back the last tap, or right after a skip the skip. Only of the set that was shown: if another one came in since,
    /// or a correction of this one, that stays. If both devices logged it and nobody knows whether that was one set, it is
    /// still done by the other tap, and Undo takes that back next.
    public mutating func undo(_ shown: LiftSession.Set?, now: Date) throws -> Outcome? {
        guard taps.allows(now) else { return nil }
        if let skip { return try resume(skip.exercise, now: now) }
        guard let shown, lift?.lastLogged?.id == shown.id, let exercise = exercise(of: shown),
            let outcome = try save(now, { try $0.reopenSet(shown, in: $1.id, isLastTap: true) })
        else { return nil }
        if lift?.lastLogged?.id == shown.id {
            // Still done, so its rest goes on.
            choose(now) { $0.isRestOver = nil }
            restAgain(now)
        } else {
            first(exercise, now)
        }
        return outcome
    }

    /// Of the set that was shown and the ones after it.
    public mutating func setWeight(
        _ weight: Weight, of shown: LiftSession.Set, now: Date
    ) throws -> Outcome? {
        picked = nil
        guard let set = current, set.id == shown.id, weight != set.weight else { return nil }
        return try save(now) { try $0.changeWeight(of: set.id, to: weight, in: $1.id) }
    }

    /// The rest after the sets of an exercise, from now on and next time. Both devices count by it.
    public mutating func setRest(
        _ seconds: Int, of exercise: LiftSession.Exercise, now: Date
    ) throws -> Outcome? {
        let id = exercise.plan.exercise.id
        guard let record = RecordID(id), let day = LocalMoment(now, in: zone)?.day,
            seconds != restSeconds(of: exercise)
        else { return nil }
        let records = try store.write(now: now) { try $0.saveRest(seconds, of: record, on: day, now: now) }
        rests[id] = seconds
        if changeover == nil, skip == nil, chosen?.isRestOver != true {
            rest = newRest(at: now).flatMap { $0.end > now ? $0 : nil }
        }
        return Outcome(records: records)
    }

    /// For every lift from now on, on both devices.
    public mutating func setReminder(_ reminder: RestReminder, now: Date) throws -> Outcome? {
        guard let day = LocalMoment(now, in: zone)?.day else { return nil }
        let records = try store.write(now: now) { try $0.save(reminder, on: day, now: now) }
        self.reminder = reminder
        return Outcome(records: records)
    }

    /// "Do another first"
    public mutating func doFirst(_ exercise: LiftSession.Exercise, now: Date) -> Outcome? {
        first(exercise, now)
        return Outcome()
    }

    private mutating func first(_ exercise: LiftSession.Exercise, _ now: Date) {
        clear(now)
        choose(now) { ($0.exercise, $0.isRestOver) = (exercise.id.text, true) }
    }

    public mutating func resume(_ exercise: LiftSession.Exercise, now: Date) throws -> Outcome? {
        guard let outcome = try save(now, { try $0.resumeExercise(exercise, in: $1.id) }) else {
            return nil
        }
        first(exercise, now)
        return outcome
    }

    public mutating func skipWarmUps(of shown: LiftSession.Set, now: Date) throws -> Outcome? {
        guard let exercise = exercise(of: shown) else { return nil }
        let sets = exercise.openSets.filter { $0.role == .warmup }.map(\.id)
        return try save(now) { try $0.dropSets(sets, in: $1.id) }
    }

    /// The exercise that one more set would be for: the one on the screen, or the one that was just done.
    public var exerciseToAddTo: LiftSession.Exercise? {
        let exercise =
            changeover != nil || current == nil ? exercise(of: lift?.lastLogged) : exercise(of: current)
        return exercise.flatMap { known?.mayAddSet(to: $0) ?? $0.canAddSet ? $0 : nil }
    }

    /// One set more than planned. It can't be a miss, and it changes no weight.
    public mutating func addSet(now: Date) throws -> Outcome? {
        guard taps.allows(now), let exercise = exerciseToAddTo else { return nil }
        let wasOver = !exercise.isOpen
        guard let outcome = try save(now, { try $0.addSet(to: exercise.id, in: $1.id) }) else { return nil }
        if wasOver {
            // Back to it, with the rest after the set that was the last one.
            clear(now)
            choose(now) { $0.exercise = exercise.id.text }
            rest = newRest(at: now).flatMap { $0.end > now ? $0 : nil }
        }
        return outcome
    }

    /// The exercise of the set that was shown.
    public mutating func skipExercise(of shown: LiftSession.Set, now: Date) throws -> Outcome? {
        guard let exercise = exercise(of: shown), exercise.id == self.exercise(of: current)?.id,
            let outcome = try save(now, { try $0.skipExercise(exercise.id, in: $1.id) })
        else { return nil }
        clear(now)
        skip = lift?.exercises.first { $0.id == exercise.id }.map {
            Skip(exercise: $0, end: now + Self.skipSeconds)
        }
        return outcome
    }

    public mutating func explainSkip(_ reason: LiftEvent.Reason, now: Date) throws -> Outcome? {
        guard let skip,
            let outcome = try save(
                now, touch: nil, { try $0.explainSkip(of: skip.exercise, in: $1.id, because: reason) })
        else { return nil }
        clear(now)
        return outcome
    }

    // MARK: Logged twice

    /// Two logs that may be one set or two, because the devices hadn't heard of each other. Only the user knows. Only at a
    /// quiet moment: in a rest, between exercises, and at the end.
    public var loggedTwice: LoggedTwice? {
        guard let lift, lift.state != .live || rest != nil || changeover != nil || current == nil else {
            return nil
        }
        return lift.loggedTwice(file.state.lifting?.clocks, on: store.deviceID).toAsk.first
    }

    /// By the right time of both clocks. `nil` as long as nobody knows it.
    func secondsApart(_ twice: LoggedTwice) -> Int? {
        file.state.lifting?.clocks?.ahead.map { ahead in
            let (a, b) = (twice.first, twice.second)
            let (here, there) = a.device == store.deviceID ? (a, b) : (b, a)
            let seconds = here.at.date.timeIntervalSince(there.at.date)
            return Int(abs(seconds + (ahead.lowerBound + ahead.upperBound) / 2).rounded())
        }
    }

    /// Answered on both devices, it is the same as once.
    public mutating func settle(_ twice: LoggedTwice, areOne: Bool, now: Date) throws -> Outcome? {
        guard taps.allows(now),
            let outcome = try save(now, { try $0.settle(twice.first, twice.second, areOne: areOne, in: $1) })
        else { return nil }
        // Where the answer was, there is another button now.
        taps.note(now)
        lastTap = now
        if let lift, lift.state == .finished {
            results = (try? store.read { try $0.results(of: lift.id) }) ?? results
        } else {
            // Two can complete the exercise, and one can open it again. Then the user has only just done that set, also if
            // they ended its rest here to log it a second time.
            if areOne { choose(now) { $0.isRestOver = nil } }
            restAgain(now)
        }
        return outcome
    }

    // MARK: Something hurts

    /// After "Something feels wrong": what the rules leave out now is already known. If the user said that
    /// something is sore and the rules can't tell which exercise loads it, they are asked.
    public mutating func askToStop(because isSore: Bool) {
        guard isSore, ruledOut.isEmpty, let lift, lift.state == .live else { return }
        stopQuestion = lift.exerciseThatHurts(current: current, isChangeover: changeover != nil)
    }

    /// Stops these exercises and goes on with the rest. To the rules it isn't a miss.
    public mutating func stopExercises(
        _ exercises: [LiftSession.Exercise], now: Date
    ) throws -> Outcome? {
        guard taps.allows(now),
            let outcome = try save(
                now,
                { writer, lift in
                    var lift = lift
                    for exercise in exercises {
                        lift = try writer.skipExercise(exercise.id, in: lift.id, because: .pain)
                    }
                    return lift
                })
        else { return nil }
        clear(now)
        return outcome
    }

    public mutating func keepGoing(now: Date) -> Outcome? {
        guard taps.allows(now) else { return nil }
        stopQuestion = nil
        return Outcome()
    }

    // MARK: The end

    /// The button. If the last set was long ago, the lift was over then. After the last set it is where the log button was.
    public mutating func finish(now: Date) throws -> Outcome? {
        taps.allows(now) && !isExtraTap(now) ? try end(now) : nil
    }

    /// A lift that stayed open until its day was over is saved as of its last set, whatever is on the screen. Nobody is
    /// asked, and the new day opens without its summary. A set can still be corrected on the phone.
    ///
    /// The phone waits longer: the last sets may still be on a watch that is out of reach.
    public mutating func endIfLeftOpen(now: Date) throws -> Outcome? {
        guard let lift, lift.isLeftOpen(at: now, in: zone),
            store.role != .phone || now.timeIntervalSince(lift.lastActivity.date) >= 4 * LiftSession.longBreak
        else { return nil }
        // "Did it hurt?" was never answered, so its weight doesn't go up.
        var records: [Record] = []
        for exercise in ruledOut + [stopQuestion].compactMap(\.self) {
            let stopped = try? save(now, touch: nil) {
                try $0.skipExercise(exercise.id, in: $1.id, because: .pain)
            }
            records += stopped?.records ?? []
        }
        guard var outcome = try end(now, nil, hasSummary: false) else { return nil }
        outcome.records = records + outcome.records
        return outcome
    }

    private mutating func end(
        _ now: Date, _ touch: Outcome.Touch? = .over, hasSummary: Bool = true
    ) throws -> Outcome? {
        guard lift?.state == .live,
            var outcome = try save(now, touch: touch, { try $0.endLift($1, now: now) }),
            let done = lift
        else { return nil }
        clear(now)
        outcome.ended = done
        if done.state == .finished, hasSummary {
            results = (try? store.read { try $0.results(of: done.id) }) ?? []
        } else {
            (lift, results) = (nil, [])
        }
        return outcome
    }

    /// 1 to 10, for the lift that was just finished.
    public mutating func rate(_ effort: Double, now: Date) throws -> Outcome? {
        try save(now) { try $0.editLift($1.id, effort: effort) }
    }

    /// Closes the summary.
    public mutating func close(now: Date) {
        clear(now)
        (lift, results, news) = (nil, [], nil)
    }

    // MARK: Time

    private mutating func clear(_ now: Date) {
        taps.note(now)
        picked = nil
        (rest, changeover, skip, stopQuestion) = (nil, nil, nil, nil)
        choose(now) { ($0.exercise, $0.set, $0.reps, $0.isRestOver) = (nil, nil, nil, nil) }
    }

    private mutating func showChangeover(_ done: LiftSession.Exercise, _ now: Date) {
        let results = lift.flatMap { lift in try? store.resultsSoFar(of: lift, now: now) } ?? []
        changeover = Changeover(
            done: done, result: results.first { $0.exercise == done.id }, end: now + Self.changeoverSeconds)
    }

    /// On to the next set, or to the end after the last one.
    ///
    /// - Parameter isByItself: The time of the screen is over.
    public mutating func moveOn(_ now: Date, isByItself: Bool = false) throws -> Outcome? {
        let (restEnd, wasBetween) = (rest?.end, rest != nil || changeover != nil)
        let isHere = skip != nil || remindsHere
        taps.note(now)
        (rest, changeover, skip) = (nil, nil, nil)
        // Only a tap finishes. The user may want to undo something, or take an exercise up again.
        guard current != nil || isByItself else { return try end(now) }
        guard isByItself else {
            if wasBetween { choose(now) { $0.isRestOver = true } }
            return Outcome()
        }
        guard let restEnd else { return Outcome(touch: isHere ? .next : nil) }
        // Only for those who asked for it, and not when the device wakes up long after.
        let isNow = now.timeIntervalSince(restEnd) < 5
        return Outcome(touch: wantsReminder && isNow && isHere ? .restOver : nil)
    }
}
