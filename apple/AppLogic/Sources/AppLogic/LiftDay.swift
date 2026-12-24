import Core
import Foundation
import Store

// Starting a lift. The watch does it by itself, from its own copy of the user's workouts and log.

/// The lift that Start would begin now.
public struct LiftToday: Equatable, Sendable {
    /// "Lift A"
    public let name: String
    public let lift: NextLift
    /// Of each exercise in it, by ID.
    public let names: [String: String]
    /// The user's other workouts.
    public let others: [NamedWorkout]
    /// Not if everything in it is ruled out for today.
    public var canStart: Bool { !lift.plan.exercises.isEmpty }
}

extension Store {
    /// Today's lift, the same one that the phone shows. `nil` when today isn't a lift, or as long as the user
    /// has no workouts or no gym in this app.
    ///
    /// - Parameter wishes: From `LocalState.wishes`.
    public func liftToday(
        _ pick: Recommendation, _ known: Known, wishes: LiftWishes?, now: Date
    ) throws -> LiftToday? {
        guard !pick.isDone, pick.pick.kind == .lift else { return nil }
        return try read { reader in
            // The settings come with the day.
            let lifting = try Lifting(reader, config: known.config.lifting)
            return try reader.nextLift(lifting, for: pick, wishes: wishes, now: now).map { next in
                let ids = Set(next.plan.exercises.map(\.exerciseID))
                return LiftToday(
                    name: lifting.workoutName(next.plan.workoutID), lift: next,
                    names: Dictionary(uniqueKeysWithValues: ids.map { ($0, lifting.name($0)) }),
                    others: lifting.workouts.filter { $0.workout.id != next.plan.workoutID })
            }
        }
    }

    /// Starts today's lift. Returns it, with what has to go to the other device.
    public func startLift(
        _ today: LiftToday, _ pick: Recommendation, _ known: Known, now: Date, in timeZone: TimeZone
    ) throws -> (lift: LiftSession, records: [Record]) {
        let next = today.lift
        var session: LiftSession?
        let records = try write(now: now) { writer in
            let plan = try writer.start(pick, known)
            session = try writer.startLift(
                next.plan, from: next.book, gym: next.gymID, mode: next.needs.mode, departure: next.departure,
                minutes: next.minutes, plannedSession: RecordID(plan), day: Day(known.today),
                tz: timeZone.identifier)
        }
        return (session!, records)
    }
}
