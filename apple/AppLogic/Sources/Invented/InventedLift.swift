import AppLogic
import Core
import Foundation
import Store

extension Writer {
    /// Does a planned lift in no time. A weight that isn't known yet is a light one.
    ///
    /// - Parameter missing: The last set of the first exercise is a rep short.
    public func doLift(_ next: NextLift, missing: Bool, day: Day) throws {
        let gym = next.book.gym
        var lift = try startLift(
            next.plan, from: next.book, gym: next.gymID, mode: next.needs.mode, departure: next.departure,
            minutes: next.needs.minutes, day: day, tz: TimeZone.current.identifier)
        let short = missing ? lift.exercises.first?.sets.last?.id : nil
        for exercise in lift.exercises {
            let rules = exercise.plan.exercise
            let light = next.book.loads(for: rules.id)?.fit(Weight(milli: 40_000, unit: gym.unit))
            for set in exercise.sets {
                let reps = set.plan.aim - (set.id == short ? 1 : 0)
                lift = try logSet(
                    set.id, in: lift.id, reps: reps, otherSideReps: rules.oneSided ? reps : nil,
                    weight: set.plan.weight == nil ? light : nil)
            }
        }
        try finishLift(lift.id)
    }
}
