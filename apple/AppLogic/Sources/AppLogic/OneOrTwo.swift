import Core
import Foundation
import Store

// The phone and the watch can log without hearing of each other. What they did is still one lift, and each set that the user
// did is in it once. The events say what each device knew. The times say the rest, and where they don't, only the user can.

/// Two logs, one on each device, that may be one set or two. No screen asks before a set, only at a quiet moment.
public struct LoggedTwice: Equatable, Sendable {
    public let first: LiftSession.Log
    public let second: LiftSession.Log
    /// How they count until the user has said it. Both were logged as the same set, or else each as another one.
    public let countAsOne: Bool

    /// The question waits so long before it is on a screen. By then the tap that was on its way has come, and the clocks are
    /// known after the devices were apart, which can answer it.
    public static let wait = 2.0
}

extension LiftFlow {
    /// What the question is about: "Front squat" and "Set 3 was logged on both, 40 seconds apart."
    public func words(for twice: LoggedTwice) -> (exercises: String, what: String) {
        let logs = twice.countAsOne ? [twice.first] : [twice.first, twice.second]
        let sets = (lift?.exercises ?? []).flatMap { exercise in
            exercise.sets.filter { set in logs.contains { $0.set == set.id } }.map { (exercise, $0) }
        }
        var names: [String] = []
        for (exercise, _) in sets where !names.contains(exercise.plan.name) {
            names.append(exercise.plan.name)
        }
        let which = sets.map { $0.shortName(of: $1) }.joined(separator: " and ")
        let isOne = twice.countAsOne
        let apart = secondsApart(twice).map { seconds in
            seconds < 120
                ? "\(seconds) second\(seconds == 1 ? "" : "s") apart" : "\(seconds / 60) minutes apart"
        }
        let what =
            which.isEmpty
            ? "A set was logged on both" : which + (isOne ? " was logged on both" : " were logged")
        let when = apart.map { isOne ? ", " + $0 : " " + $0 } ?? (isOne ? "" : " close together")
        return (names.joined(separator: " and "), what.prefix(1).uppercased() + what.dropFirst() + when + ".")
    }
}

extension LiftSession {
    /// For the summary: sets that both devices logged and that count as one. Close together nobody is asked about that, and
    /// now and then they were two.
    public var countedOnce: String? {
        let sets = exercises.flatMap { exercise in
            exercise.sets.filter { set in
                let logs = logged.filter { $0.set == set.id }
                return set.role != .warmup && Swift.Set(logs.map(\.device)).count > 1
                    && !unsure.contains { logs.contains($0.first) && logs.contains($0.second) }
            }.map { (exercise, $0) }
        }
        guard let (exercise, set) = sets.first else { return nil }
        guard sets.count == 1 else { return "\(sets.count) sets were tapped on both and count once each." }
        return "\(exercise.plan.name): \(exercise.shortName(of: set)) was tapped on both and counts once."
    }

    /// Not even with a rest of 15 seconds between them is a set done this soon after another one.
    static let secondsOfOneSet = 15.0
    /// Somebody who taps one set on both devices has done so within a minute.
    static let secondsOfALateTap = 60.0

    /// What the times say about the logs of the two devices.
    ///
    /// - Returns: `areOne` has those that are one set. `toAsk` has those that only the user can tell.
    func loggedTwice(
        _ clocks: Clocks?, on device: RecordID
    ) -> (areOne: [(Log, Log)], toAsk: [LoggedTwice]) {
        func areOne(_ a: Log, _ b: Log) -> Bool? {
            guard a.device != b.device else { return false }
            let (here, there) = a.device == device ? (a, b) : (b, a)
            return clocks.areOneSet(here: here.at.date, there: there.at.date)
        }
        /// Each is of another set, and nobody has said anything about them.
        func areOpen(_ a: Log, _ b: Log) -> Bool {
            a.device != b.device && a.set != b.set && !isSettled(a, b)
        }
        func has(_ set: RecordID, by log: Log) -> Bool {
            logged.contains { $0.set == set && $0.device == log.device }
        }
        /// Both tapped it for the same set. One of them counts as the next by now, because of what else its device did.
        func wereForOne(_ a: Log, _ b: Log) -> Bool { known(a.result.setID) == known(b.result.setID) }
        func seconds(_ a: Log, _ b: Log) -> Double {
            let (here, there) = a.device == device ? (a, b) : (b, a)
            return clocks.seconds(here: here.at.date, there: there.at.date)
        }
        /// One device was a set behind, and the same set was tapped on it some time later. So that tap is nearer to the
        /// other device's next set than to the one that it was logged for, and that is what to ask about.
        func nearer(than pair: Unsure) -> (Log, Log)? {
            let most = min(seconds(pair.first, pair.second), Self.secondsOfALateTap)
            let others = [pair.first, pair.second].flatMap { log in
                logged.filter { areOpen($0, log) && seconds($0, log) < most }.map { ($0, log) }
            }
            return others.min { seconds($0.0, $0.1) < seconds($1.0, $1.1) }
        }
        var (one, ask): ([(Log, Log)], [LoggedTwice]) = ([], [])
        for pair in unsure {
            // One device was behind and still showed a set that was done. The other one logged this set as the next.
            let next = [pair.second, pair.first].lazy.flatMap { log in logged.map { (log, $0) } }.first {
                areOpen($0, $1) && areOne($0, $1) == true
            }
            if areOne(pair.first, pair.second) == true {
                one.append((pair.first, pair.second))
            } else if let next {
                one.append(next)
            } else if let (other, log) = nearer(than: pair) {
                ask.append(LoggedTwice(first: other, second: log, countAsOne: true))
            } else {
                ask.append(LoggedTwice(first: pair.first, second: pair.second, countAsOne: true))
            }
        }
        for (index, first) in logged.enumerated() {
            for second in logged.dropFirst(index + 1)
            where areOpen(first, second) && !has(first.set, by: second) && !has(second.set, by: first)
                && (areOne(first, second) != false || wereForOne(first, second))
            {
                ask.append(LoggedTwice(first: first, second: second, countAsOne: false))
            }
        }
        return (one, ask)
    }

    /// Whether both devices started the same lift, not knowing of each other. Each starts its own pick of the day, so the
    /// same workout can have two plans.
    ///
    /// - Parameter ahead: So many seconds the clock of the other device is ahead of this one's.
    fileprivate func isSame(as other: LiftSession, ahead: Double, on device: RecordID) -> Bool {
        func times(_ lift: LiftSession) -> ClosedRange<Date> {
            let late = lift.deviceID == device ? 0 : ahead
            let start = lift.startedAt.date - late
            return start...max(start, lift.endedAt.map { $0.date - late } ?? .distantFuture)
        }
        let isSamePlan =
            start.plannedSessionID.map { $0 == other.start.plannedSessionID } == true
            || start.workoutID == other.start.workoutID && day == other.day
        let areApart = starts.contains { mine in other.starts.contains { $0.deviceID != mine.deviceID } }
        return isSamePlan && areApart && times(self).overlaps(times(other))
    }
}

extension Store {
    /// After something came in: says that two lifts are one, and that two logs are one set. Both devices do this, and come to
    /// the same. Nothing is copied or taken back for it.
    ///
    /// - Returns: What has to go to the other device.
    func sortOut(_ file: LocalStateFile, now: Date) throws -> [Record] {
        enum Step {
            case workOutAgain(LiftSession)
            case join(LiftSession, LiftSession)
            case one(LiftSession, LiftSession.Log, LiftSession.Log)
        }
        let clocks = file.state.lifting?.clocks
        // As little as the messages allow.
        let ahead = clocks.map { min(max(0, $0.atLeast), $0.atMost ?? .infinity) } ?? 0
        func next() throws -> Step? {
            try read { reader in
                let lifts = try reader.recentLifts(since: now.addingTimeInterval(-2 * 86_400))
                for (index, lift) in lifts.enumerated() {
                    if try !reader.isUpToDate(lift) { return .workOutAgain(lift) }
                    let same = lifts.dropFirst(index + 1).first { other in
                        lift.isSame(as: other, ahead: ahead, on: deviceID)
                    }
                    if let same { return .join(lift, same) }
                    if let (a, b) = lift.loggedTwice(clocks, on: deviceID).areOne.first {
                        return .one(lift, a, b)
                    }
                }
                return nil
            }
        }
        var records: [Record] = []
        // Each step can bring up the next. There are never many.
        for _ in 0..<100 {
            guard let step = try next() else { break }
            records += try write(now: now) { writer in
                switch step {
                case .workOutAgain(let lift): try writer.workOutAgain(lift)
                case .join(let first, let second): try writer.join([first, second])
                case .one(let lift, let a, let b):
                    try writer.settle(a, b, areOne: true, isByClock: true, in: lift)
                }
            }
        }
        return records
    }
}
