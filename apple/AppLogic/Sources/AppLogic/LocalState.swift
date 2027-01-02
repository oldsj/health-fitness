import Core
import Foundation
import Store
import Synchronization

/// What this phone or watch remembers beside the database: how far reading Health got, when the last copy
/// was saved, and the other device. It names the database it belongs to, so with a new one everything starts
/// over.
///
/// A new field has to be optional, or the file of an older version no longer opens.
public struct LocalState: Codable, Equatable, Sendable {
    let deviceID: String
    /// The opening is over: enough of the past was read to go on. In an older version, setup was done.
    public var isSetUp = false
    /// The user tapped the button on the first page, so the next launch goes on reading without it.
    public var isOpeningBegun: Bool?
    /// A saved copy came in before that.
    public var hasCopy: Bool?
    public var health = HealthImport.Progress()
    /// On the phone, how far back everything older was read. `nil` before that began.
    public internal(set) var older: OlderImport.Progress?
    /// On the phone, how far the values of each day and kind were read. `nil` before that began.
    public var days: DayImport.Progress?
    /// On the phone, which runs to look at again for their best stretches. `nil` as long as there was none.
    public var efforts: EffortImport.Progress?
    /// `HealthKind.askVersion` when the user was last asked about all of it, or said not now.
    public var askedVersion: Int?
    /// Apple's question was answered, about everything on the list.
    public mutating func healthWasAsked() {
        askedVersion = HealthKind.askVersion
        // What was read a moment ago was read without the answer.
        days?.wasAsked()
    }
    /// The last one that isn't only on this phone.
    public internal(set) var lastCopy: Date?
    /// How many lifts were in it. `nil` from a version that didn't count them.
    var copiedLifts: Int?
    /// On the phone, the copies it saves every night. `nil` until the user picks a folder for them.
    public internal(set) var nightly: NightlyCopies?
    /// When this database was first opened here. The reminder to save a copy counts from it.
    public var firstOpened: Date
    /// The database on the phone or watch that this one exchanges with.
    var peer: String?
    /// The kinds of records that it was last brought up to date with. `nil` from a version that didn't
    /// remember them.
    var peerKinds: [String]?
    /// On the phone, the last day that went to the watch.
    var lastDay: LastDay?
    /// On the phone, "Tap me when rest is over" from before it was an `Answer`, and only read by now. `nil` is no.
    public var tapsWhenRestIsOver: Bool?
    /// On the watch, when a run was last started. `nil` again if that failed, and once our own recorder has
    /// saved or dropped it.
    public var runStarted: Date?
    /// On the phone, what the user asked of today's lift.
    public var liftWishes: LiftWishes?
    /// On the watch, the same in place of what came from the phone.
    var liftChoice: LiftChoice?
    /// On the watch, what the last tap on Run or Lift beside the pick chose, until it is kept.
    public internal(set) var tapped: TappedStart?
    /// On the phone, what the user said on the page about Claude. `nil` until they answer it.
    var claudeChoice: ClaudeChoice?
    /// On the phone, what the user said about the motion of their wrist. `nil` until they turn it on.
    public var motion: MotionWish?
    /// What the phone and the watch told each other about a lift besides its events.
    var lifting: LiftSync?
    /// On the phone, what each server last said about the yes for Claude's own apps, see `ClaudeAccess`.
    var claudeAtServers: [ClaudeAtServer]?

    /// It holds until the user asks for something else on the phone.
    struct LiftChoice: Codable, Equatable, Sendable {
        var wishes: LiftWishes
        var insteadOf: LiftWishes?
    }

    public struct LastDay: Codable, Equatable, Sendable {
        var made: Date
        var hash: String
    }

    /// "Save a copy" is suggested this long after the last one.
    public static let daysBetweenCopies = 14

    /// So many lifts that are in no copy outside this phone are too many to wait for.
    static let newLiftsThatDoNotWait = 5

    /// There is a copy outside this phone, but nobody knows from when.
    public var hasUndatedCopy: Bool { lastCopy == nil && copiedLifts ?? 0 > 0 }

    /// Reading the past has begun, also in a version that didn't remember the tap.
    public var hasBegun: Bool { isSetUp || isOpeningBegun == true || health.monthsDone > 0 }

    /// Why it is time to save a copy.
    public enum CopyNeed: Equatable, Sendable {
        /// There are lifts, and no copy of them outside this phone. Sets and weights are in no other place that would
        /// bring them back: Health doesn't have them, and the watch has only some, and is erased when the phone is
        /// lost.
        case liftsHaveNone
        /// The copy is from a version that didn't count them, so nobody knows whether it has any.
        case liftsMayBeMissing
        /// The last copy is old and lifts came in since, or many did.
        case newLifts
        /// The user's server has a copy, also if a little still waits, and only the file is old or missing.
        case fileIsOld
        case other
    }

    /// `nil` as long as it can wait. For lifts without any copy it can't.
    ///
    /// A date that is still to come is from a time when the clock was wrong, and says nothing.
    ///
    /// - Parameters:
    ///   - lifts: `Reader.liftCount`.
    ///   - server: Once it has confirmed all lifts, they have a second copy. A file is still wanted every two weeks.
    ///     One that sending was stopped to doesn't count.
    public func needsCopy(now: Date, lifts: Int, server: ServerLink? = nil) -> CopyNeed? {
        let server = server?.isOn == true ? server : nil
        let copy = lastCopy.flatMap { $0 <= now ? $0 : nil }
        let onServer = server?.liftsSent ?? 0
        // A copy from before the first lift has none of them.
        if lifts > 0, onServer == 0 {
            if copiedLifts == 0 || copiedLifts == nil && copy == nil { return .liftsHaveNone }
            if copiedLifts == nil { return .liftsMayBeMissing }
        }
        // Many at once, such as an import, don't wait either.
        if lifts - max(copiedLifts ?? 0, onServer) >= Self.newLiftsThatDoNotWait { return .newLifts }
        if let last = copy ?? (firstOpened <= now ? firstOpened : nil),
            now.timeIntervalSince(last) < Double(Self.daysBetweenCopies) * 86_400
        {
            return nil
        }
        // The server can be away, or not take the key any more. Then the newest ones are only here.
        if onServer > 0, lifts > max(copiedLifts ?? 0, onServer) { return .newLifts }
        // The readings can take days, and Apple Health has them.
        if let server,
            onServer > 0 || server.sentAllAt != nil || server.hasReadOthers && !server.hasNewBesidesReadings
        {
            return .fileIsOld
        }
        return copiedLifts.map { lifts > $0 } == true ? .newLifts : .other
    }

    /// A copy that is only on this phone is lost with it, so it doesn't count.
    ///
    /// - Parameters:
    ///   - path: Of the copy, or of its folder.
    ///   - lifts: How many are in it.
    public mutating func copyWasSaved(in path: String, at now: Date, lifts: Int) {
        if !NightlyCopies.isOnThisPhone(path) { (lastCopy, copiedLifts) = (now, lifts) }
    }

    /// The file of a copy that was brought in is still there, so it counts like one that was saved. Not if it is
    /// only on this phone, or if one is known that is as new.
    ///
    /// - Parameters:
    ///   - lifts: How many are in the file.
    ///   - day: The start of the day it was made on, if that is known. Without it the date stays open.
    public mutating func copyWasBroughtIn(from path: String, lifts: Int, madeOn day: Date?, now: Date) {
        guard !NightlyCopies.isOnThisPhone(path), lifts >= copiedLifts ?? 0 else { return }
        if let day, day <= now {
            guard lastCopy.map({ $0 < day || $0 > now }) ?? true else { return }
            (lastCopy, copiedLifts) = (day, lifts)
        } else if lastCopy == nil {
            copiedLifts = lifts
        }
    }

    /// On the watch, what the user asked of today's lift, there or on the phone.
    public func wishes(_ known: Known) -> LiftWishes? {
        let sent = known.sent?.liftWishes
        guard let liftChoice, liftChoice.insteadOf == sent, liftChoice.wishes.day == known.today else {
            return known.liftWishes(sent)
        }
        return liftChoice.wishes
    }

    /// Another of the user's workouts for today, chosen on the watch. The time they have stays.
    public mutating func choose(_ workoutID: String, _ known: Known) {
        var wishes = LiftWishes(day: known.today)
        if let now = self.wishes(known), now.day == known.today { wishes.minutes = now.minutes }
        wishes.workoutID = workoutID
        liftChoice = LiftChoice(wishes: wishes, insteadOf: known.sent?.liftWishes)
    }
}

/// Keeps `LocalState` in a file in the folder of the database.
public final class LocalStateFile: Sendable {
    private let url: URL
    private let current: Mutex<LocalState>

    /// A file that is missing, damaged or about another database counts as empty. At worst Health is
    /// read again, which changes nothing.
    public init(beside database: URL, of store: Store, now: Date) {
        url = database.deletingPathExtension().appendingPathExtension("local.json")
        let id = store.deviceID.text
        let saved = (try? Data(contentsOf: url)).flatMap {
            try? JSONDecoder().decode(LocalState.self, from: $0)
        }
        current = Mutex(saved?.deviceID == id ? saved! : LocalState(deviceID: id, firstOpened: now))
    }

    public var state: LocalState { current.withLock { $0 } }

    public func update(_ change: (inout LocalState) -> Void) throws {
        try current.withLock { state in
            change(&state)
            try JSONEncoder().encode(state).write(to: url, options: .atomic)
        }
    }
}

/// How long this build still opens. TestFlight builds last 90 days, and the system doesn't say when one
/// was uploaded, so the build number is the date it was made: `20260301`, or `202603011530`.
public func daysLeft(ofBuild number: String, today: LocalDate) -> Int? {
    guard number.count >= 8, let whole = Int(number.prefix(8)),
        let made = LocalDate(year: whole / 10_000, month: whole / 100 % 100, day: whole % 100)
    else { return nil }
    return max(0, 90 - today.days(since: made))
}
