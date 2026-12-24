import Core
import Foundation
import Store

// Starting a lift. The watch does it by itself, from its own copy of the user's workouts and log.

/// The lift that Start would begin now.
public struct LiftToday: Equatable, Sendable {
    /// "Lift A"
    public let name: String
    public let lift: NextLift
    /// Not if everything in it is ruled out for today.
    public var canStart: Bool { !lift.plan.exercises.isEmpty }
}

extension Store {
    /// Today's lift, the same one that the phone shows. `nil` when today isn't a lift, or as long as the user
    /// has no workouts or no gym in this app.
    public func liftToday(_ pick: Recommendation, _ known: Known, now: Date) throws -> LiftToday? {
        guard !pick.isDone, pick.pick.kind == .lift else { return nil }
        return try read { reader in
            // The settings, and what the user asked of today's lift on the phone, come with the day.
            let lifting = try Lifting(reader, config: known.config.lifting)
            return try reader.nextLift(lifting, for: pick, wishes: known.sent?.liftWishes, now: now).map {
                LiftToday(name: lifting.workoutName($0.plan.workoutID), lift: $0)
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
