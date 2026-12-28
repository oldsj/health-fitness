import AppLogic
import Core
import Foundation
import Store

extension Store {
    /// Does a planned lift that ends now, with a rest before each set and one long break. A weight that isn't known yet
    /// is a light one.
    ///
    /// - Parameters:
    ///   - missing: The last set of the first exercise is a rep short.
    ///   - stopsAfter: So many sets, and then it stays open.
    public func doLift(
        _ next: NextLift, missing: Bool, stopsAfter most: Int? = nil, day: Day, now: Date
    ) throws {
        let gym = next.book.gym
        // The seconds before each set.
        var rests = next.plan.exercises.flatMap(\.allSets).indices.map { 95 + Double($0 * 37 % 160) }
        if let most { rests = Array(rests.prefix(most)) }
        if rests.count > 7 { rests[6] = 47 * 60 }
        var time = now - rests.reduce(0, +) - 20
        var lift: LiftSession!
        try write(now: time) {
            lift = try $0.startLift(
                next.plan, from: next.book, gym: next.gymID, mode: next.needs.mode, departure: next.departure,
                minutes: next.minutes, day: day, tz: TimeZone.current.identifier)
        }
        var done = 0
        let short = missing ? lift.exercises.first?.sets.last?.id : nil
        for exercise in lift.exercises {
            let rules = exercise.plan.exercise
            let light = next.book.loads(for: rules.id)?.fit(Weight(milli: 40_000, unit: gym.unit))
            for set in exercise.sets {
                let reps = set.plan.aim - (set.id == short ? 1 : 0)
                guard done < rests.count else { return }
                time += rests[done]
                done += 1
                try write(now: time) {
                    lift = try $0.logSet(
                        set.id, in: lift.id, reps: reps, otherSideReps: rules.oneSided ? reps : nil,
                        weight: set.plan.weight == nil ? light : nil)
                }
            }
        }
        guard most == nil else { return }
        try write(now: now) { _ = try $0.finishLift(lift.id) }
    }
}

extension PlannedExercise {
    fileprivate var allSets: [PlannedSet] { warmUps + sets }
}
