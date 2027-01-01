import Foundation
import Store

// What the phone and the watch tell each other about a lift besides its events, and whether both have the same.
//
// The events are the lift. They go over the queue that always arrives, and at once if the other app can be reached. What
// is here goes along with them in the same messages. Losing it loses no set.

/// What the user chose before a set is logged. A changed weight, a skip or an undo isn't here: those are events.
struct NextUp: Codable, Equatable, Sendable {
    var lift: String
    /// The last logged set when it was chosen. It holds until another one is logged or this one is taken back.
    var after: String?
    /// "Do another first"
    var exercise: String?
    /// The reps that were set before logging, and for which set.
    var set: String?
    var reps: Int?
    /// "Start set 2" was tapped before the rest was over.
    var isRestOver: Bool?

    /// Goes up with each choice on either device, whatever their clocks say. With the same number the greater device leads.
    var version = 0
    var device = ""
    /// By the clock of that device.
    var at = Date.distantPast

    func isLater(than other: NextUp?) -> Bool {
        guard let other else { return true }
        return (version, device) > (other.version, other.device)
    }
}

/// The part of a message that is about one lift.
struct LiftNote: Codable, Equatable, Sendable {
    var lift: String
    /// How many events of it the sender has.
    var events: Int
    /// The last choice that the sender knows of, from either device.
    var nextUp: NextUp?
    /// The watch records it for Health, as far as the sender knows.
    var isRecorded: Bool?
    /// It says that a message came in, so it needs no answer itself.
    var isAnswer: Bool?
    /// When it was sent, by the clock of the sender, and what the sender knows of the other clock. See `Clocks`.
    var sentAt: Date?
    var ahead: Double?
}

/// How many seconds the clock of the other device is ahead of this one's. A message never arrives before it was sent, so
/// each one says how much it is at least. What the other device found in the same way says how much it is at most.
struct Clocks: Codable, Equatable, Sendable {
    var atLeast: Double
    var atMost: Double?
    var since: Date

    init?(_ note: LiftNote, after old: Clocks?, now: Date) {
        guard let sentAt = note.sentAt else { return nil }
        let new = sentAt.timeIntervalSince(now)
        // They run at the same speed, but the user or the system can set one. Then what the other device found before that
        // says nothing anymore.
        (atLeast, atMost, since) = (new, note.ahead.map { -$0 }.flatMap { $0 >= new - 0.01 ? $0 : nil }, now)
        guard let old, (0..<86_400).contains(now.timeIntervalSince(old.since)) else { return }
        let (least, most) = (max(new, old.atLeast), [atMost, old.atMost].compactMap(\.self).min())
        if least <= (most ?? least) + 0.01 { (atLeast, atMost, since) = (least, most, old.since) }
    }

    /// `nil` until a message went each way without waiting long. That takes a second once they are in reach.
    var ahead: ClosedRange<Double>? {
        atMost.flatMap { $0 - atLeast < LiftSession.secondsOfOneSet ? atLeast...max(atLeast, $0) : nil }
    }
}

extension Clocks? {
    /// Whether the user did one set at these two times, one by each clock. Nobody does two so soon after each other. `nil`
    /// if it may be. As long as the clocks aren't known, that goes by what they show.
    func areOneSet(here: Date, there: Date) -> Bool? {
        let seconds = here.timeIntervalSince(there)
        guard let ahead = self?.ahead else { return abs(seconds) < LiftSession.secondsOfOneSet ? nil : false }
        let ends = [seconds + ahead.lowerBound, seconds + ahead.upperBound]
        let isIn = ends.map { abs($0) < LiftSession.secondsOfOneSet }
        return isIn[0] == isIn[1] ? isIn[0] : nil
    }

    /// So much time is between them, as well as the clocks are known.
    func seconds(here: Date, there: Date) -> Double {
        let ahead = self?.ahead.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0
        return abs(here.timeIntervalSince(there) + ahead)
    }
}

/// What a device remembers of all this.
struct LiftSync: Codable, Equatable, Sendable {
    /// The last choice, from either device.
    var nextUp: NextUp?
    /// What the other device said last.
    var said: LiftNote?
    /// When it first said that it has more than this one, as long as that is so.
    var isMissingSince: Date?
    /// The lifts that the watch recorded for Health, the last few.
    var recorded: [String] = []
    /// On the watch: the last lift from the phone that it tried to record by itself.
    var tried: String?
    var clocks: Clocks?

    /// So many lifts are remembered. Health is looked after for a week.
    private static let most = 30

    mutating func isRecorded(_ lift: String) {
        if !recorded.contains(lift) { recorded = (recorded + [lift]).suffix(Self.most) }
    }

    /// What this device has to say about a lift.
    func note(on lift: LiftSession, events: Int, now: Date) -> LiftNote {
        LiftNote(
            lift: lift.id.text, events: events,
            nextUp: nextUp.flatMap { lift.isStarted(as: $0.lift) ? $0 : nil },
            isRecorded: isRecorded(lift) ? true : nil, sentAt: now, ahead: clocks?.atLeast)
    }

    func isRecorded(_ lift: LiftSession) -> Bool { recorded.contains(where: lift.isStarted) }

    /// Whether the other device hasn't repeated yet what this one knows about a lift.
    func hasUnsaid(on lift: LiftSession) -> Bool {
        let said = said.flatMap { lift.isStarted(as: $0.lift) ? $0 : nil }
        if let nextUp, lift.isStarted(as: nextUp.lift), nextUp.isLater(than: said?.nextUp) { return true }
        return isRecorded(lift) && said?.isRecorded != true
    }

    /// Takes in what the other device said. Returns whether that changes anything here.
    mutating func hear(_ note: LiftNote, events: Int, now: Date) -> Bool {
        let before = self
        clocks = Clocks(note, after: clocks, now: now) ?? clocks
        var note = note
        (note.sentAt, note.ahead) = (nil, nil)
        if let next = note.nextUp, next.isLater(than: nextUp) { nextUp = next }
        if note.isRecorded == true { isRecorded(note.lift) }
        if let old = said, old.lift == note.lift, old.events > note.events {
            // An older message that came late.
            said?.isRecorded = note.isRecorded ?? old.isRecorded
        } else {
            said = note
        }
        let isMissing = (said?.events ?? 0) > events
        isMissingSince = isMissing ? (before.said?.lift == note.lift ? isMissingSince : nil) ?? now : nil
        return nextUp != before.nextUp || recorded != before.recorded
    }
}

/// Whether the phone and the watch show the same lift. Being out of reach alone isn't out of step: with nothing new on
/// either side, both still show the same.
public enum InStep: Equatable, Sendable {
    /// The other device has never had this lift, so there is nothing to compare, and nothing to say.
    case alone
    /// Each has confirmed all that the other one has said.
    case together
    /// Something is on its way. That usually takes less than a second.
    case catchingUp
    /// That takes longer. Both go on alone, and nothing is lost.
    case apart(since: Date, behind: Behind)

    public enum Behind: Equatable, Sendable { case this, other, both }

    /// The screens say nothing before this.
    static let patience = 8.0
}

extension Store {
    /// The answer comes from what the other device has confirmed, not from whether it can be reached.
    public func inStep(on lift: LiftSession, _ file: LocalStateFile, now: Date) throws -> InStep {
        let state = file.state
        guard let peer = state.peer.flatMap(RecordID.init) else { return .alone }
        let (all, unsent) = try read { try $0.liftRecords(of: lift.id, unsentTo: peer) }
        let sync = state.lifting
        let said = sync?.said.flatMap { lift.isStarted(as: $0.lift) ? $0 : nil }
        guard said != nil || unsent.count < all else { return .alone }

        // What the other one hasn't confirmed, and since when.
        var waiting = unsent.map(\.date)
        if let next = sync?.nextUp, lift.isStarted(as: next.lift), next.device == deviceID.text,
            next.isLater(than: said?.nextUp)
        {
            waiting.append(next.at)
        }
        let missing = (said?.events ?? 0) > all ? sync?.isMissingSince ?? now : nil
        guard let since = (waiting + [missing].compactMap(\.self)).min() else { return .together }
        // A clock that was set back must not hide it for long.
        guard !(0..<InStep.patience).contains(now.timeIntervalSince(since)) else { return .catchingUp }
        return .apart(
            since: min(since, now), behind: missing == nil ? .other : waiting.isEmpty ? .this : .both)
    }
}

extension LiftSession {
    public func isStarted(as id: String) -> Bool { RecordID(id).map(isStarted) == true }
}

/// The heart rate that the watch measures during a lift, or why there is none. The phone asks for it while the lift is on
/// its screen. It is never kept, on neither device, and is no part of the lift.
public struct LiveHeart: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case measuring
        /// It has only just begun.
        case waiting
        /// The watch asks for Health on the screen of this lift.
        case notAsked
        /// The user doesn't let the app save workouts, and without that nothing is measured.
        case refused
        case notStarted
        /// Another app has started a workout on the watch.
        case takenOver
        case ended
        /// It is on, and no beat came for a while.
        case noBeat
        /// Nothing is wrong: it begins with the next set that is logged on the watch.
        case untilNextSet
    }
    public var lift: String
    public var state: State
    public var beats: Int?

    public init(lift: RecordID, _ state: State, beats: Int? = nil) {
        (self.lift, self.state, self.beats) = (lift.text, state, beats)
    }
}

extension LocalStateFile {
    /// The watch records this lift for Health, so the phone leaves that to it. The phone hears of it with the next
    /// message.
    public func noteRecording(of lift: LiftSession) throws {
        guard !hasNotedRecording(of: lift) else { return }
        try update { $0.lifting[orNew: LiftSync()].isRecorded(lift.id.text) }
    }

    /// Also when that recording is over by now.
    public func hasNotedRecording(of lift: LiftSession) -> Bool { state.lifting?.isRecorded(lift) == true }

    /// The watch tries to record a lift from the phone by itself, once. Another app may have the watch's one workout by the
    /// time that this one is opened again.
    public func noteTry(of lift: LiftSession) throws {
        try update { $0.lifting[orNew: LiftSync()].tried = lift.id.text }
    }

    public func hasTried(_ lift: LiftSession) -> Bool { state.lifting?.tried.map(lift.isStarted) == true }
}

extension Optional {
    /// For a value of `LocalState` that isn't there before it is first needed.
    subscript(orNew new: @autoclosure () -> Wrapped) -> Wrapped {
        get { self ?? new() }
        set { self = newValue }
    }
}
