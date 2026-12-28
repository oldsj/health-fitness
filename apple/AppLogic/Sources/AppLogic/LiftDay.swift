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
    /// Said before Start, once.
    public var safetyBars: String? {
        lift.needSafetyBars { names[$0] ?? "" }.isEmpty ? nil : NextLift.safetyBars
    }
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
        return try liftToday(known) { try $0.nextLift($1, for: pick, wishes: wishes, now: now) }
    }

    /// The next of the user's own workouts, without a pick. `nil` when today rules out a lift.
    public func liftToday(
        _ own: OwnWorkouts, _ known: Known, wishes: LiftWishes?, now: Date
    ) throws -> LiftToday? {
        try liftToday(known) { try $0.nextLift($1, own, on: known.today, wishes: wishes, now: now) }
    }

    private func liftToday(
        _ known: Known, _ next: (Reader, Lifting) throws -> NextLift?
    ) throws -> LiftToday? {
        try read { reader in
            // The settings come with the day.
            let lifting = try Lifting(reader, config: known.config.lifting)
            return try next(reader, lifting).map { next in
                let ids = Set(next.plan.exercises.map(\.exerciseID))
                return LiftToday(
                    name: lifting.workoutName(next.plan.workoutID), lift: next,
                    names: Dictionary(uniqueKeysWithValues: ids.map { ($0, lifting.name($0)) }),
                    others: lifting.workouts.filter { $0.workout.id != next.plan.workoutID })
            }
        }
    }

    /// Starts today's lift. Returns it, with what has to go to the other device.
    ///
    /// - Parameter pick: `nil` for one of the user's own, which then says nothing about a plan.
    public func startLift(
        _ today: LiftToday, _ pick: Recommendation?, _ known: Known, now: Date, in timeZone: TimeZone
    ) throws -> (lift: LiftSession, records: [Record]) {
        let next = today.lift
        var session: LiftSession?
        let records = try write(now: now) { writer in
            let plan = try pick.map { try writer.start($0, known) }
            session = try writer.startLift(
                next.plan, from: next.book, gym: next.gymID, mode: next.needs.mode, departure: next.departure,
                minutes: next.minutes, plannedSession: plan.map { RecordID($0) }, day: Day(known.today),
                tz: timeZone.identifier)
        }
        return (session!, records)
    }
}
