import Core
import Foundation
import Store

/// Everything about lifting that the screens show.
public struct Lifting: Sendable {
    /// The one that the user lifts in.
    public let gym: Saved<SavedGym>?
    public let exercises: [RecordID: SavedExercise]
    public let workouts: [NamedWorkout]
    /// `nil` before there is a gym.
    public let book: LiftBook?
    /// Finished lifts, the newest first.
    public let past: [LiftSummary]

    /// - Parameter config: On the watch, which has the settings only in the day from the phone.
    public init(_ reader: Reader, config: LiftConfig? = nil) throws {
        gym = try reader.usualGym().flatMap { try reader.find(SavedGym.self, $0) }
        exercises = Dictionary(
            uniqueKeysWithValues: try reader.all(SavedExercise.self).map { ($0.id, $0.body) })
        workouts = try reader.workouts()
        var book = try gym.flatMap { try reader.liftBook(gym: $0.id) }
        if let config { book?.config = config }
        self.book = book
        past = try reader.lifts().filter { $0.state == .finished }.reversed()
    }

    /// The first letter that no workout has as its name.
    var nextName: String {
        let names = Set(workouts.map(\.name))
        return "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init).first { !names.contains($0) } ?? "New workout"
    }

    public func name(_ exerciseID: String) -> String {
        RecordID(exerciseID).flatMap { exercises[$0]?.name ?? KnownExercise.byID[$0]?.name } ?? "Exercise"
    }

    public func workoutName(_ id: String) -> String {
        workouts.first { $0.workout.id == id }?.name ?? "Workout"
    }
}

/// What the user asked of today's lift on the phone. Only for that day. The watch gets it with the day.
public struct LiftWishes: Codable, Equatable, Sendable {
    public var day: LocalDate
    /// A workout other than the next one.
    public var workoutID: String?
    public var minutes: Int?
    /// Cuts for time that the user put back.
    public var keptCuts: Set<TimeCut> = []
    /// Exercises that the user swapped because of a sore spot.
    public var swapped: Set<String> = []

    public init(day: LocalDate) { self.day = day }
}

/// Today's lift, planned from everything that is known, with weights that the gym has.
public struct NextLift: Equatable, Sendable {
    public let plan: LiftPlan
    /// The app left the order, and why.
    public let departure: Departure?
    /// What the plan was made with, and what `Writer.startLift` has to be given.
    public let needs: LiftNeeds
    public let book: LiftBook
    public let gymID: RecordID
    /// The minutes that the plan had to fit in. `nil` when nobody set any, and then nothing is cut.
    public let minutes: Int?
    /// The work sets without a cut for time.
    public let allSets: Int
    /// The user picked the workout.
    public let isChosen: Bool
    /// When this workout was last done.
    public let lastDone: LocalDate?
    /// With "Only what's needed": how much weaker each main lift has become in 6 weeks, in percent, if it's
    /// enough to say so. By exercise ID.
    public let strengthLost: [String: Double]
}

extension Reader {
    /// The lift for a day, or `nil` without workouts or if the day allows no lift.
    ///
    /// - Parameter wishes: Those of another day don't count.
    public func nextLift(
        _ lifting: Lifting, for pick: Recommendation, wishes: LiftWishes? = nil, now: Date
    ) throws -> NextLift? {
        guard var needs = pick.limits.liftNeeds else { return nil }
        let today = [pick.pick, pick.second?.workout].compactMap { $0?.lift }.first
        if today?.mode == .light { needs.mode = .light }
        if today?.hasLightLegs == true { needs.lightLegs = true }
        needs.mostSets = today?.mostSets
        // A short lift has too few leg sets to matter to the run.
        let isKeyRunTomorrow =
            needs.mostSets == nil
            && [pick.tomorrow.main, pick.tomorrow.second?.workout].compactMap(\.self)
                .contains(where: \.kind.isHardRun)
        return try nextLift(
            lifting, on: pick.day, needs, isKeyRunTomorrow: isKeyRunTomorrow, wishes: wishes, now: now)
    }

    /// The same without a pick, from the order of the user's own workouts and what today rules out.
    public func nextLift(
        _ lifting: Lifting, _ own: OwnWorkouts, on day: LocalDate, wishes: LiftWishes? = nil, now: Date
    ) throws -> NextLift? {
        guard let needs = own.lift else { return nil }
        return try nextLift(lifting, on: day, needs, isKeyRunTomorrow: false, wishes: wishes, now: now)
    }

    private func nextLift(
        _ lifting: Lifting, on day: LocalDate, _ needs: LiftNeeds, isKeyRunTomorrow: Bool,
        wishes: LiftWishes?, now: Date
    ) throws -> NextLift? {
        guard let gym = lifting.gym, let book = lifting.book else { return nil }
        var needs = needs
        let wishes = wishes?.day == day ? wishes : nil
        needs.avoidExercises.formUnion(wishes?.swapped ?? [])
        let past = try pastLifts()
        guard
            let next = book.nextWorkout(
                after: past, on: day, needs: needs, keyRunTomorrow: isKeyRunTomorrow,
                recentMuscles: try recentMuscles(now))
        else { return nil }
        let chosen = wishes?.workoutID.flatMap(book.workout)
        let workout = chosen ?? book.workout(next.workoutID)!
        needs.lightLegs = needs.lightLegs || next.lightLegs || (isKeyRunTomorrow && chosen != nil)

        // The user's minutes for today come first. Else the workout's own limit holds, and what the rules
        // leave for today. "A lift" in Settings is only what the week is planned with.
        let minutes = wishes?.minutes ?? [workout.minutes, needs.minutes].compactMap(\.self).min()
        needs.minutes = Self.anyMinutes
        guard let whole = book.plan(workout.id, on: day, needs: needs) else { return nil }
        needs.minutes = minutes ?? Self.anyMinutes
        needs.keptCuts = wishes?.keptCuts ?? []
        guard let plan = book.plan(workout.id, on: day, needs: needs) else { return nil }
        var strengthLost: [String: Double] = [:]
        if needs.mostSets != nil {
            for exercise in plan.exercises.compactMap({ book.exercises[$0.exerciseID] }) {
                guard let id = RecordID(exercise.id) else { continue }
                strengthLost[exercise.id] = LiftBests(try history(of: id), exercises: [exercise])
                    .strengthLost(exercise.id, today: day)
            }
        }
        return NextLift(
            plan: plan, departure: chosen == nil ? next.departure : nil, needs: needs, book: book,
            gymID: gym.id, minutes: minutes, allSets: whole.workSets, isChosen: chosen != nil,
            lastDone: past.last { $0.workoutID == workout.id && $0.countsAsDone(book.config) }?.date,
            strengthLost: strengthLost)
    }

    /// Without minutes, `Core` would take `config.minutes` as a limit.
    static var anyMinutes: Int { 24 * 60 }

    /// The main muscles of what was lifted in the last 48 hours.
    private func recentMuscles(_ now: Date) throws -> Set<Muscle> {
        let start = now.addingTimeInterval(-48 * 3_600)
        return try lifts().reversed().prefix { $0.startedAt.date > start }.reduce(into: []) {
            muscles, summary in
            guard let lift = try lift(summary.id), !lift.isTimeUnknown else { return }
            for exercise in lift.exercises
            where exercise.sets.contains(where: { $0.state == .done && $0.role != .warmup }) {
                muscles.formUnion(exercise.plan.exercise.mainMuscles)
            }
        }
    }
}
