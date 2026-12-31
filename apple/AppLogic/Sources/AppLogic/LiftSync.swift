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
    /// On the phone: lifts that it put into another one, with that one.
    var merged: [String: String] = [:]

    /// So many lifts are remembered. Health is looked after for a week.
    private static let most = 30

    mutating func isRecorded(_ lift: String) {
        if !recorded.contains(lift) { recorded = (recorded + [lift]).suffix(Self.most) }
    }

    mutating func isMerged(_ second: RecordID, into first: RecordID) {
        if merged.count >= Self.most { merged = [:] }
        merged[second.text] = first.text
    }

    /// What this device has to say about a lift.
    func note(on lift: RecordID, events: Int) -> LiftNote {
        LiftNote(
            lift: lift.text, events: events, nextUp: nextUp?.lift == lift.text ? nextUp : nil,
            isRecorded: recorded.contains(lift.text) ? true : nil)
    }

    /// Whether the other device hasn't repeated yet what this one knows about a lift.
    func hasUnsaid(on lift: String) -> Bool {
        let said = said?.lift == lift ? said : nil
        if let nextUp, nextUp.lift == lift, nextUp.isLater(than: said?.nextUp) { return true }
        return recorded.contains(lift) && said?.isRecorded != true
    }

    /// Takes in what the other device said. Returns whether that changes anything here.
    mutating func hear(_ note: LiftNote, events: Int, now: Date) -> Bool {
        let before = self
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
    public func inStep(on lift: RecordID, _ file: LocalStateFile, now: Date) throws -> InStep {
        let state = file.state
        guard let peer = state.peer.flatMap(RecordID.init) else { return .alone }
        let (all, unsent) = try read { try $0.liftEvents(of: lift, unsentTo: peer) }
        let sync = state.lifting
        let said = sync?.said?.lift == lift.text ? sync?.said : nil
        guard said != nil || unsent.count < all else { return .alone }

        // What the other one hasn't confirmed, and since when.
        var waiting = unsent.map(\.date)
        if let next = sync?.nextUp, next.lift == lift.text, next.device == deviceID.text,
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

    /// The phone and the watch both started the same lift while they were apart. The phone puts them together as soon as it
    /// knows both, without a question: each set is in it once, and nobody is in the middle of a decision about data.
    ///
    /// Only lifts that were logged here within the last days, never an imported one.
    ///
    /// - Parameter touched: Lifts that something came in for. The watch may have logged more in one before it heard of this.
    /// - Returns: What has to go to the watch.
    func mergeTwins(_ file: LocalStateFile, touched: Set<RecordID>, now: Date) throws -> [Record] {
        guard role == .phone, !touched.isEmpty else { return [] }
        let known = file.state.lifting?.merged ?? [:]
        let pairs = try read { reader in
            let recent = now.addingTimeInterval(-2 * 86_400)
            var pairs = try reader.liftsToMerge().filter { pair in
                [pair.first, pair.second].allSatisfy { $0.imported == nil && $0.startedAt.date > recent }
            }
            for second in touched {
                guard let first = known[second.text].flatMap(RecordID.init),
                    let into = try reader.lift(first),
                    into.state != .discarded, let second = try reader.lift(second),
                    !pairs.contains(where: { $0.second.id == second.id })
                else { continue }
                pairs.append((into, second))
            }
            return pairs
        }
        guard !pairs.isEmpty else { return [] }
        // Before the merge, so that one that was cut off is done again.
        try file.update { state in
            for pair in pairs {
                state.lifting[orNew: LiftSync()].isMerged(pair.second.id, into: pair.first.id)
            }
        }
        return try write(now: now) { writer in
            for pair in pairs { try writer.mergeLift(pair.second, into: pair.first) }
        }
    }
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
    public func noteRecording(of lift: RecordID) throws {
        guard !hasNotedRecording(of: lift) else { return }
        try update { $0.lifting[orNew: LiftSync()].isRecorded(lift.text) }
    }

    /// Also when that recording is over by now.
    public func hasNotedRecording(of lift: RecordID) -> Bool {
        state.lifting?.recorded.contains(lift.text) == true
    }
}

extension Optional {
    /// For a value of `LocalState` that isn't there before it is first needed.
    subscript(orNew new: @autoclosure () -> Wrapped) -> Wrapped {
        get { self ?? new() }
        set { self = newValue }
    }
}
