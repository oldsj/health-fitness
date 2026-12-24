import Core
import Foundation
import Store

// Starting a lift and going on with one. The watch does all of it by itself, from its own copy of the
// user's workouts and log.

/// The lift that Start would begin now.
public struct LiftToday: Equatable, Sendable {
    /// "Lift A"
    public let name: String
    public let plan: LiftPlan
    /// What the user calls each exercise of the plan.
    public let exercises: [String]
    /// Why it isn't the workout whose turn it is.
    public let departure: Departure?
    let book: LiftBook
    let gym: RecordID
    let mode: LiftMode
    let minutes: Int?
}

extension Store {
    /// Plans today's lift. `nil` when today isn't a lift, or as long as the user has no workouts or no gym in
    /// this app.
    public func liftToday(_ pick: Recommendation, _ known: Known, now: Date) throws -> LiftToday? {
        guard !pick.isDone, pick.pick.kind == .lift, var needs = pick.limits.liftNeeds else { return nil }
        return try read { reader in
            guard let gym = try reader.usualGym(), var book = try reader.liftBook(gym: gym),
                !book.workouts.isEmpty
            else { return nil }
            // On the watch the settings come with the day.
            book.config = known.config.lifting
            if pick.pick.lift?.mode == .light { needs.mode = .light }
            guard
                let choice = book.nextWorkout(
                    after: try reader.pastLifts(), on: known.today, needs: needs,
                    keyRunTomorrow: pick.tomorrow.main.kind.isHardRun,
                    recentMuscles: try reader.musclesLifted(before: now, known.today))
            else { return nil }
            needs.lightLegs = choice.lightLegs || pick.pick.lift?.hasLightLegs == true
            let own = book.workout(choice.workoutID)?.minutes ?? pick.pick.minutes
            needs.minutes = [own, needs.minutes].compactMap(\.self).min()
            guard let plan = book.plan(choice.workoutID, on: known.today, needs: needs),
                !plan.exercises.isEmpty,
                let name = try reader.workouts().first(where: { $0.workout.id == plan.workoutID })?.name
            else { return nil }
            return LiftToday(
                name: name, plan: plan,
                exercises: try plan.exercises.map { planned in
                    try RecordID(planned.exerciseID).flatMap { try reader.find(SavedExercise.self, $0) }?.body
                        .name ?? "?"
                }, departure: choice.departure, book: book, gym: gym, mode: needs.mode, minutes: needs.minutes
            )
        }
    }

    /// Starts today's lift. Returns it, with what has to go to the other device.
    public func startLift(
        _ lift: LiftToday, _ pick: Recommendation, _ known: Known, now: Date, in timeZone: TimeZone
    ) throws -> (lift: LiftSession, records: [Record]) {
        var session: LiftSession?
        let records = try write(now: now) { writer in
            let plan = try writer.start(pick, known)
            session = try writer.startLift(
                lift.plan, from: lift.book, gym: lift.gym, mode: lift.mode, departure: lift.departure,
                minutes: lift.minutes, plannedSession: RecordID(plan), day: Day(known.today),
                tz: timeZone.identifier)
        }
        return (session!, records)
    }
}

extension Reader {
    /// The main muscles of what was lifted in the 48 hours before `now`.
    fileprivate func musclesLifted(before now: Date, _ today: LocalDate) throws -> Set<Muscle> {
        try lifts(days: Day(today.adding(days: -2))...Day(today)).filter {
            $0.state == .finished && now.timeIntervalSince($0.startedAt.date) < 48 * 3_600
        }.reduce(into: []) { muscles, summary in
            for exercise in try lift(summary.id)?.exercises ?? [] where exercise.doneWork > 0 {
                muscles.formUnion(exercise.plan.exercise.mainMuscles)
            }
        }
    }
}
