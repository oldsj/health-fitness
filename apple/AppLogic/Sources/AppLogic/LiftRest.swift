import Core
import Foundation
import Store

/// What the watch does when the planned rest is over.
public enum RestReminder: String, CaseIterable, Sendable {
    case off, tap
    /// A tap with the watch's sound.
    case sound
}

// Both are kept as an `Answer`: the phone and the watch can each say it, the later one counts, and a version that
// doesn't know the question passes it on without a word.

extension Reader {
    /// `nil` as long as nobody has said it, on either device.
    ///
    /// - Parameter wasOn: "Tap me when rest is over" is on, from a version that only knew that.
    public func restReminder(wasOn: Bool) throws -> RestReminder? {
        try latest(Answer.restReminder).last.flatMap { String(json: $0.body.value) }.flatMap(
            RestReminder.init)
            ?? (wasOn ? .tap : nil)
    }

    /// The seconds to rest for each exercise where the user chose them, on the phone or during a lift.
    public func chosenRests() throws -> [String: Int] {
        var rests: [String: Int] = [:]
        for exercise in try all(SavedExercise.self) {
            rests[exercise.id.text] = exercise.body.exercise(exercise.id).rest
        }
        for (id, wish) in try restWishes() { rests[id.text] = wish.seconds }
        return rests
    }

    /// What was asked for on the watch, and isn't in the exercise yet.
    fileprivate func restWishes() throws -> [RecordID: (seconds: Int, at: Moment)] {
        var wishes: [RecordID: (seconds: Int, at: Moment)] = [:]
        for answer in try latest(Answer.restSeconds) {
            guard case .object(let fields) = answer.body.value,
                let id = fields["exercise"].flatMap(RecordID.init(json:)),
                let seconds = fields["seconds"].flatMap(Int.init(json:)),
                LiftSession.restBounds.contains(seconds)
            else { continue }
            wishes[id] = (seconds, answer.editedAt)
        }
        for (id, wish) in wishes {
            // Later the user may have changed it in the exercise.
            guard let exercise = try find(SavedExercise.self, id), exercise.editedAt < wish.at else {
                wishes[id] = nil
                continue
            }
        }
        return wishes
    }

    /// Oldest first.
    fileprivate func latest(_ question: String) throws -> [Saved<Answer>] {
        try all(Answer.self).filter { $0.body.question == question }.sorted {
            ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID)
        }
    }
}

extension Writer {
    public func save(_ reminder: RestReminder, on day: LocalDate, now: Date) throws {
        try say(Answer.restReminder, .string(reminder.rawValue), on: day, now: now)
    }

    /// Only the phone changes an exercise, so the watch asks for it, and both go by that until the phone has done it.
    public func saveRest(_ seconds: Int, of exercise: RecordID, on day: LocalDate, now: Date) throws {
        guard LiftSession.restBounds.contains(seconds) else { throw StoreError.refused("rest_s") }
        guard role != .watch else {
            return try say(
                Answer.restSeconds, .object(["exercise": exercise.json, "seconds": seconds.json]), on: day,
                now: now)
        }
        guard var saved = try reader.find(SavedExercise.self, exercise)?.body else {
            throw StoreError.refused("no such exercise")
        }
        saved.change { $0.rest = seconds }
        try save(saved, id: exercise)
    }

    fileprivate func takeRestWishes(on day: LocalDate, now: Date) throws {
        for (id, wish) in try reader.restWishes() {
            // Later than the wish, also if the clock of the watch is ahead, so that it counts only once.
            let now = max(now, wish.at.date + 0.001)
            try at(now) { try saveRest(wish.seconds, of: id, on: day, now: now) }
        }
    }

    /// Later than any before it, also if the clock of the other device is ahead.
    private func say(_ question: String, _ value: JSON, on day: LocalDate, now: Date) throws {
        let last = try reader.latest(question).last?.editedAt.date ?? .distantPast
        try at(max(now, last + 0.001)) { try answer(question, value, on: day) }
    }
}

extension Store {
    /// On the phone: puts what the watch asked for in the exercises. Doing it again changes nothing.
    public func takeRestWishes(on day: LocalDate, now: Date) throws {
        guard try read({ try !$0.restWishes().isEmpty }) else { return }
        try write(now: now) { try $0.takeRestWishes(on: day, now: now) }
    }
}

extension LiftSession {
    public static let restBounds = 15...900
    /// One tap on − or +.
    public static let restStep = 15

    /// `rested`, with the rest that the user has chosen by now. The lift has a copy of the exercises from its start.
    public func rested(_ chosen: [String: Int]) -> Break? {
        guard let rested, let next = current, let exercise = exercise(of: next.id),
            let seconds = changedRest(of: exercise, chosen)
        else { return rested }
        let afterMiss = exercise.plan.exercise.restAfterMiss ?? book.config.restAfterMiss
        return Break(
            start: rested.start, seconds: lastLogged?.isMissed == true ? max(seconds, afterMiss) : seconds)
    }

    /// The rest between the work sets of an exercise.
    public func rest(of exercise: Exercise, _ chosen: [String: Int]) -> Int {
        changedRest(of: exercise, chosen)
            ?? exercise.sets.filter { $0.role != .warmup }.map(\.plan.restSeconds).max() ?? 0
    }

    /// `nil` if it is still as it was at the start. The plan may have shortened it to fit the time.
    private func changedRest(of exercise: Exercise, _ chosen: [String: Int]) -> Int? {
        let rules = exercise.plan.exercise
        return chosen[rules.id].flatMap { $0 == rules.rest ? nil : $0 }
    }
}

/// Makes sure that there is one reminder for each rest. It can come from the lift's own timer or, while the app can't
/// run with the wrist down, from a notification of the system, and the two can meet.
public struct RestAlarm: Sendable {
    public enum Source: Sendable { case timer, notification }
    public enum Way: Sendable {
        /// The app plays it.
        case haptic
        /// The system shows its notification.
        case notification
    }

    /// When the watch wakes up long after the rest, nobody needs it any more.
    static let latest = 5.0
    /// The start of the last rest that had its reminder.
    private var last: Date?

    public init() {}

    /// Whether a notification has to wait for the end of this rest.
    public func needsNotification(_ rest: LiftSession.Break, isMeasuring: Bool, now: Date) -> Bool {
        !isMeasuring && last != rest.start && rest.end > now
    }

    /// The rest is over. `nil` if there is nothing to do.
    ///
    /// - Parameters:
    ///   - isMeasuring: A workout session is on, so the app can play a haptic with the wrist down too.
    ///   - isInFront: The app is on the screen and the wrist is up.
    public mutating func remind(
        of rest: LiftSession.Break, from source: Source, isMeasuring: Bool, isInFront: Bool, now: Date
    ) -> Way? {
        guard last != rest.start, now.timeIntervalSince(rest.end) < Self.latest else { return nil }
        if isMeasuring || isInFront {
            last = rest.start
            return .haptic
        }
        // The system has its own for that moment.
        guard source == .notification else { return nil }
        last = rest.start
        return .notification
    }
}
