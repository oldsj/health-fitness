import Core
import Foundation

// What lifting saves: the gym, the exercises, the workouts, and the log of each lift. The tables are
// described in docs/architecture.md.

/// Far past what anyone lifts, and small enough that no sum in the rules overflows.
private let mostMilli = 10_000_000

private func requireLoad(_ values: [Int], _ field: String) throws {
    try require(values.allSatisfy((0...mostMilli).contains), field)
}

private func requireIDs(_ values: [String], _ field: String) throws {
    try require(values.allSatisfy { RecordID($0) != nil }, field)
}

// MARK: Types of the lifting rules, as fields

extension WeightUnit: FieldValue {}
extension LiftEquipment: FieldValue {}
extension AreaLoad: FieldValue {}
extension Muscle: FieldValue {}
extension TrackScope: FieldValue {}
extension LiftMode: FieldValue {}
extension SetRole: FieldValue {}
extension LiftSlot.Size: FieldValue {}
extension Departure.Reason: FieldValue {}

extension Weight: FieldGroup {
    public static var keys: Set<String> { ["milli", "unit"] }
    public init(_ fields: Fields) throws {
        self.init(milli: try fields.need("milli"), unit: try fields.need("unit"))
        try require((-mostMilli...mostMilli).contains(milli), "milli")
    }
    public var json: JSON { .object(["milli": milli.json, "unit": unit.json]) }
}

extension Gym.Plate: FieldGroup {
    public static var keys: Set<String> { ["weight", "pairs"] }
    public init(_ fields: Fields) throws {
        self.init(try fields.need("weight"), pairs: try fields.need("pairs"))
        try requireLoad([weight], "weight")
        try require((0...99).contains(pairs), "pairs")
    }
    public var json: JSON { .object(["weight": weight.json, "pairs": pairs.json]) }
}

extension Gym: FieldGroup {
    public static var keys: Set<String> {
        ["unit", "bar", "plates", "dumbbells", "other_bars", "pins", "assistance"]
    }
    public init(_ fields: Fields) throws {
        self.init(
            unit: try fields.need("unit"), bar: try fields.need("bar"), plates: try fields.need("plates"),
            dumbbells: try fields.need("dumbbells"), otherBars: try fields.need("other_bars"),
            pins: try fields.need("pins"), assistance: try fields.need("assistance"))
        try requireLoad([bar] + dumbbells + otherBars.values, "bar")
        try requireLoad((Array(pins.values) + assistance.values).flatMap(\.self), "pins")
        try requireIDs(Array(otherBars.keys) + pins.keys + assistance.keys, "exercise")
    }
    public var json: JSON {
        .object([
            "unit": unit.json, "bar": bar.json, "plates": plates.json, "dumbbells": dumbbells.json,
            "other_bars": otherBars.json, "pins": pins.json, "assistance": assistance.json,
        ])
    }

    /// Only what these exercises use.
    func only(for exercises: Set<String>) -> Gym {
        var gym = self
        gym.otherBars = otherBars.filter { exercises.contains($0.key) }
        gym.pins = pins.filter { exercises.contains($0.key) }
        gym.assistance = assistance.filter { exercises.contains($0.key) }
        return gym
    }
}

extension LiftExercise.Substitute: FieldGroup {
    public static var keys: Set<String> { ["exercise_id", "track_id"] }
    public init(_ fields: Fields) throws {
        self.init(exerciseID: try fields.need("exercise_id"), trackID: try fields.need("track_id"))
        try requireIDs([exerciseID, trackID], "exercise_id")
    }
    public var json: JSON { .object(["exercise_id": exerciseID.json, "track_id": trackID.json]) }
}

/// What the rules know about an exercise, apart from its ID.
struct ExerciseRules: Hashable, FieldGroup {
    private let exercise: LiftExercise

    init(_ exercise: LiftExercise) {
        var exercise = exercise
        exercise.id = ""
        self.exercise = exercise
    }

    func exercise(_ id: String) -> LiftExercise {
        var exercise = exercise
        exercise.id = id
        return exercise
    }

    static let keys: Set = [
        "equipment", "main_muscles", "helper_muscles", "areas", "swaps", "step", "successes_per_step",
        "rest_s", "rest_miss_s", "one_sided", "warms_up",
    ]
    init(_ fields: Fields) throws {
        let areas: [String: AreaLoad] = try fields.need("areas")
        let known = areas.compactMap { name, load in BodyArea(rawValue: name).map { ($0, load) } }
        try require(known.count == areas.count, "areas")
        exercise = LiftExercise(
            id: "", equipment: try fields.need("equipment"),
            mainMuscles: Set(try fields.need("main_muscles") as [Muscle]),
            helperMuscles: Set(try fields.need("helper_muscles") as [Muscle]),
            areas: Dictionary(uniqueKeysWithValues: known), substitutes: try fields.need("swaps"),
            step: try fields.maybe("step"), successesPerStep: try fields.maybe("successes_per_step"),
            rest: try fields.maybe("rest_s"), restAfterMiss: try fields.maybe("rest_miss_s"),
            oneSided: try fields.need("one_sided"), warmsUp: try fields.need("warms_up"))
        try require((1...99).contains(exercise.successesPerStep ?? 1), "successes_per_step")
        try require((0...3600).contains(exercise.rest ?? 0), "rest_s")
        try require((0...3600).contains(exercise.restAfterMiss ?? 0), "rest_miss_s")
    }
    var json: JSON {
        func sorted(_ muscles: Set<Muscle>) -> JSON { muscles.sorted { $0.rawValue < $1.rawValue }.json }
        return .fields([
            "equipment": exercise.equipment.json, "main_muscles": sorted(exercise.mainMuscles),
            "helper_muscles": sorted(exercise.helperMuscles),
            "areas": .object(
                Dictionary(uniqueKeysWithValues: exercise.areas.map { ($0.key.rawValue, $0.value.json) })),
            "swaps": exercise.substitutes.json, "step": exercise.step?.json,
            "successes_per_step": exercise.successesPerStep?.json, "rest_s": exercise.rest?.json,
            "rest_miss_s": exercise.restAfterMiss?.json, "one_sided": exercise.oneSided.json,
            "warms_up": exercise.warmsUp.json,
        ])
    }
}

extension RepTarget: FieldGroup {
    public static var keys: Set<String> { ["low", "high", "seconds"] }
    public init(_ fields: Fields) throws {
        self.init(
            try fields.need("low"), to: try fields.maybe("high"), isSeconds: try fields.need("seconds"))
        try require((1...999).contains(low) && (1...999).contains(high), "low")
    }
    /// `high` is only there for a range.
    public var json: JSON {
        .fields(["low": low.json, "high": high > low ? high.json : nil, "seconds": isSeconds.json])
    }
}

extension SetScheme: FieldGroup {
    private enum Style: String, FieldValue {
        case straight, ramp
        case topAndBackoff = "top_backoff"
    }

    public static var keys: Set<String> { ["style", "sets", "target", "percents"] }
    public init(_ fields: Fields) throws {
        let style: Style = try fields.need("style")
        switch style {
        case .straight:
            let sets: Int = try fields.need("sets")
            try require((1...99).contains(sets), "sets")
            self = .straight(sets: sets)
        case .topAndBackoff:
            let backoffs: Int = try fields.need("sets")
            try require((1...99).contains(backoffs), "sets")
            self = .topAndBackoff(backoffs: backoffs, reps: try fields.need("target"))
        case .ramp:
            let percents: [Int] = try fields.need("percents")
            try require(percents.allSatisfy((1...99).contains), "percents")
            self = .ramp(percents: percents)
        }
    }
    public var json: JSON {
        switch self {
        case .straight(let sets): .object(["style": Style.straight.json, "sets": sets.json])
        case .topAndBackoff(let backoffs, let reps):
            .object(["style": Style.topAndBackoff.json, "sets": backoffs.json, "target": reps.json])
        case .ramp(let percents): .object(["style": Style.ramp.json, "percents": percents.json])
        }
    }
}

extension LiftSlot: FieldGroup {
    public static var keys: Set<String> {
        ["id", "exercise_id", "track_id", "target", "scheme", "size", "optional", "backoff_drop"]
    }
    public init(_ fields: Fields) throws {
        self.init(
            id: try fields.need("id"), exerciseID: try fields.need("exercise_id"),
            trackID: try fields.need("track_id"), target: try fields.need("target"),
            scheme: try fields.need("scheme"), size: try fields.maybe("size"),
            isOptional: try fields.need("optional"), backoffDrop: try fields.maybe("backoff_drop"))
        try requireIDs([id, exerciseID, trackID], "id")
        try require((0...99).contains(backoffDrop ?? 0), "backoff_drop")
    }
    public var json: JSON {
        .fields([
            "id": id.json, "exercise_id": exerciseID.json, "track_id": trackID.json, "target": target.json,
            "scheme": scheme.json, "size": size?.json, "optional": isOptional.json,
            "backoff_drop": backoffDrop?.json,
        ])
    }
}

extension Departure: FieldGroup {
    public static var keys: Set<String> { ["passed_over", "reason"] }
    public init(_ fields: Fields) throws {
        self.init(passedOver: try fields.need("passed_over"), reason: try fields.need("reason"))
        try requireIDs([passedOver], "passed_over")
    }
    public var json: JSON { .object(["passed_over": passedOver.json, "reason": reason.json]) }
}

// MARK: Gym, exercises and workouts

/// What there is to lift in one place.
public struct SavedGym: RecordBody {
    public var name: String
    public var gear: Gym

    public init(name: String, gear: Gym) {
        self.name = name
        self.gear = gear
    }

    public static let kind = Kind.gym
    public static let rule = MergeRule.latest
    public static let columns: [Column] = [.text("name"), .json("gear")]
    public init(_ fields: Fields) throws {
        name = try fields.need("name")
        gear = try fields.need("gear")
    }
    public var json: JSON { .object(["name": name.json, "gear": gear.json]) }
}

/// One of the user's exercises. Its ID is the record's.
public struct SavedExercise: RecordBody {
    public var name: String
    /// Whether the same exercise in two workouts moves one weight or two. Save the routine again after
    /// changing it.
    public var trackScope: TrackScope
    public var note: String?
    public var isArchived: Bool
    private var rules: ExerciseRules

    /// The ID of `exercise` is left out: it's the one it's saved under.
    public init(
        name: String, _ exercise: LiftExercise, trackScope: TrackScope = .auto, note: String? = nil,
        isArchived: Bool = false
    ) {
        self.name = name
        self.trackScope = trackScope
        self.note = note
        self.isArchived = isArchived
        rules = ExerciseRules(exercise)
    }

    public func exercise(_ id: RecordID) -> LiftExercise { rules.exercise(id.text) }

    public static let kind = Kind.exercise
    public static let rule = MergeRule.latest
    public static let columns: [Column] = [
        .text("name"), .json("rules"), .text("track_scope"), .text("note"), .bool("archived"),
    ]
    public init(_ fields: Fields) throws {
        name = try fields.need("name")
        rules = try fields.need("rules")
        trackScope = try fields.need("track_scope")
        note = try fields.maybe("note")
        isArchived = try fields.need("archived")
    }
    public var json: JSON {
        .fields([
            "name": name.json, "rules": rules.json, "track_scope": trackScope.json, "note": note?.json,
            "archived": isArchived.json,
        ])
    }
}

/// A workout such as A or B, with the name the user gave it.
public struct NamedWorkout: Hashable, FieldGroup {
    public var name: String
    /// Its ID and those of its slots stay the same from version to version.
    public var workout: LiftWorkout

    public init(name: String, workout: LiftWorkout) {
        self.name = name
        self.workout = workout
    }

    public static let keys: Set = ["id", "name", "minutes", "slots"]
    public init(_ fields: Fields) throws {
        name = try fields.need("name")
        workout = LiftWorkout(
            id: try fields.need("id"), slots: try fields.need("slots"), minutes: try fields.maybe("minutes"))
        try requireIDs([workout.id], "id")
        try require((1...999).contains(workout.minutes ?? 1), "minutes")
    }
    public var json: JSON {
        .fields([
            "id": workout.id.json, "name": name.json, "minutes": workout.minutes?.json,
            "slots": workout.slots.json,
        ])
    }
}

/// The user's workouts, in their order. Never edited: a change is a new version, and the latest one
/// counts. Written with `Writer.saveRoutine`.
public struct RoutineVersion: RecordBody {
    public let number: Int
    public let workouts: [NamedWorkout]

    init(number: Int, workouts: [NamedWorkout]) {
        self.number = number
        self.workouts = workouts
    }

    public static let kind = Kind.routineVersion
    public static let rule = MergeRule.addOnly
    public static let columns: [Column] = [.integer("number"), .json("workouts")]
    public init(_ fields: Fields) throws {
        number = try fields.need("number")
        workouts = try fields.need("workouts")
    }
    public var json: JSON { .object(["number": number.json, "workouts": workouts.json]) }
    public func check() throws { try require(number >= 1, "number") }
}

/// Something the user did to a line of progression between two lifts.
public struct TrackEvent: RecordBody {
    public enum What: Hashable, Sendable {
        case weightSet(Weight)
        /// They took the offer to go back to the usual back-off drop.
        case usualBackoffDrop
        /// It was split off, and goes on from where the other one was.
        case copied(from: RecordID)
    }
    private enum Name: String, FieldValue {
        case weightSet = "weight_set"
        case usualBackoffDrop = "usual_backoff_drop"
        case copied
    }

    public let trackID: RecordID
    public let what: What

    init(trackID: RecordID, _ what: What) {
        self.trackID = trackID
        self.what = what
    }

    public static let kind = Kind.trackEvent
    public static let rule = MergeRule.addOnly
    public static let columns: [Column] = [
        .text("track_id"), .text("kind"), .json("weight"), .text("from_track_id"),
    ]
    public init(_ fields: Fields) throws {
        trackID = try fields.need("track_id")
        let name: Name = try fields.need("kind")
        what =
            switch name {
            case .weightSet: .weightSet(try fields.need("weight"))
            case .usualBackoffDrop: .usualBackoffDrop
            case .copied: .copied(from: try fields.need("from_track_id"))
            }
    }
    public var json: JSON {
        let (name, weight, from): (Name, Weight?, RecordID?) =
            switch what {
            case .weightSet(let weight): (.weightSet, weight, nil)
            case .usualBackoffDrop: (.usualBackoffDrop, nil, nil)
            case .copied(let from): (.copied, nil, from)
            }
        return .fields([
            "track_id": trackID.json, "kind": name.json, "weight": weight?.json,
            "from_track_id": from?.json,
        ])
    }
}

// MARK: The log of a lift

/// One set of the plan a lift started with.
public struct SetPlan: Hashable, FieldGroup {
    public let id: RecordID
    public let role: SetRole
    /// `nil` while the user still has to find one.
    public let weight: Weight?
    /// Reps that make it a success, or seconds for a hold.
    public let reps: Int
    /// Reps to try for. The same, or more.
    public let aim: Int
    /// Rest before it.
    public let restSeconds: Int

    init(id: RecordID, role: SetRole, weight: Weight?, reps: Int, aim: Int, restSeconds: Int) {
        self.id = id
        self.role = role
        self.weight = weight
        self.reps = reps
        self.aim = aim
        self.restSeconds = restSeconds
    }

    public static let keys: Set = ["id", "role", "weight", "reps", "aim", "rest_s"]
    public init(_ fields: Fields) throws {
        id = try fields.need("id")
        role = try fields.need("role")
        weight = try fields.maybe("weight")
        reps = try fields.need("reps")
        aim = try fields.need("aim")
        restSeconds = try fields.need("rest_s")
        try require((1...999).contains(reps), "reps")
        try require((1...999).contains(aim), "aim")
        try require((0...3600).contains(restSeconds), "rest_s")
    }
    public var json: JSON {
        .fields([
            "id": id.json, "role": role.json, "weight": weight?.json, "reps": reps.json, "aim": aim.json,
            "rest_s": restSeconds.json,
        ])
    }

    func with(id: RecordID) -> SetPlan {
        SetPlan(id: id, role: role, weight: weight, reps: reps, aim: aim, restSeconds: restSeconds)
    }
}

/// One exercise of the plan a lift started with, and what the rules need to judge it later. All of it
/// is a copy, so changing the exercise, the gym or the routine never changes history.
public struct ExercisePlan: Hashable, FieldGroup {
    public let id: RecordID
    public let name: String
    /// The one that was done. After a swap that isn't the slot's.
    public let exercise: LiftExercise
    public let trackID: RecordID
    public let slot: LiftSlot
    /// Nothing moves the weight: a light day, or a sore area held it back.
    public let isHeld: Bool
    /// A light day for it. It sets no record.
    public let isLight: Bool
    /// Warm-ups first.
    public let sets: [SetPlan]
    /// `PlannedExercise` as `Core` writes it. Only for the lift under way.
    let core: JSON

    /// Why this weight, notes, last time's sets, and more, to show during the lift. `nil` if another
    /// version of the app wrote it in a way that this one can't read.
    public var planned: PlannedExercise? {
        try? JSONDecoder().decode(PlannedExercise.self, from: Data(core.text.utf8))
    }

    init(
        id: RecordID, name: String, exercise: LiftExercise, trackID: RecordID, slot: LiftSlot,
        isHeld: Bool, isLight: Bool, sets: [SetPlan], core: JSON
    ) {
        self.id = id
        self.name = name
        self.exercise = exercise
        self.trackID = trackID
        self.slot = slot
        self.isHeld = isHeld
        self.isLight = isLight
        self.sets = sets
        self.core = core
    }

    public static let keys: Set = [
        "id", "name", "exercise_id", "track_id", "rules", "slot", "held", "light", "sets", "core",
    ]
    public init(_ fields: Fields) throws {
        id = try fields.need("id")
        name = try fields.need("name")
        let exerciseID: RecordID = try fields.need("exercise_id")
        let rules: ExerciseRules = try fields.need("rules")
        exercise = rules.exercise(exerciseID.text)
        trackID = try fields.need("track_id")
        slot = try fields.need("slot")
        isHeld = try fields.need("held")
        isLight = try fields.need("light")
        sets = try fields.need("sets")
        core = try fields.need("core")
        try require(!sets.isEmpty, "sets")
    }
    public var json: JSON {
        .object([
            "id": id.json, "name": name.json, "exercise_id": exercise.id.json, "track_id": trackID.json,
            "rules": ExerciseRules(exercise).json, "slot": slot.json, "held": isHeld.json,
            "light": isLight.json, "sets": sets.json, "core": core,
        ])
    }
}

/// The plan a lift started with.
public struct LiftStart: Hashable, FieldGroup {
    /// The user's local day.
    public let day: Day
    public let tz: String
    public let workoutID: RecordID
    public let workoutName: String
    public let plannedSessionID: RecordID?
    public let gymID: RecordID?
    /// Only what this lift uses of it.
    public internal(set) var gym: Gym
    public let mode: LiftMode
    /// Why the workout that was next was passed over.
    public let departure: Departure?
    /// The time the user had.
    public let minutes: Int?
    /// Cuts to fit the time, and exercises left out for pain, as `Core` writes them. The sets aren't in
    /// `exercises`, because they were not part of the plan.
    public let cuts: JSON?
    public let skipped: JSON?
    /// The lifting settings that weren't the usual ones.
    let settings: JSON?
    public let exercises: [ExercisePlan]

    /// The lifting settings that day.
    var config: LiftConfig { (try? LiftConfig(saved: settings)) ?? LiftConfig() }

    init(
        day: Day, tz: String, workoutID: RecordID, workoutName: String, plannedSessionID: RecordID?,
        gymID: RecordID?, gym: Gym, mode: LiftMode, departure: Departure?, minutes: Int?, cuts: JSON?,
        skipped: JSON?, settings: JSON?, exercises: [ExercisePlan]
    ) {
        self.day = day
        self.tz = tz
        self.workoutID = workoutID
        self.workoutName = workoutName
        self.plannedSessionID = plannedSessionID
        self.gymID = gymID
        self.gym = gym
        self.mode = mode
        self.departure = departure
        self.minutes = minutes
        self.cuts = cuts
        self.skipped = skipped
        self.settings = settings
        self.exercises = exercises
    }

    public static let keys: Set = [
        "day", "tz", "workout_id", "workout_name", "planned_session_id", "gym_id", "gym", "mode",
        "departure", "minutes", "cuts", "skipped", "settings", "exercises",
    ]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        tz = try fields.need("tz")
        workoutID = try fields.need("workout_id")
        workoutName = try fields.need("workout_name")
        plannedSessionID = try fields.maybe("planned_session_id")
        gymID = try fields.maybe("gym_id")
        gym = try fields.need("gym")
        mode = try fields.need("mode")
        departure = try fields.maybe("departure")
        minutes = try fields.maybe("minutes")
        cuts = try fields.maybe("cuts")
        skipped = try fields.maybe("skipped")
        settings = try fields.maybe("settings")
        exercises = try fields.need("exercises")
        try require((1...999).contains(minutes ?? 1), "minutes")
        let sets = exercises.flatMap(\.sets).map(\.id)
        try require(!sets.isEmpty && Set(sets).count == sets.count, "sets")
        try require(Set(exercises.map(\.id)).count == exercises.count, "exercises")
    }
    public var json: JSON {
        .fields([
            "day": day.json, "tz": tz.json, "workout_id": workoutID.json, "workout_name": workoutName.json,
            "planned_session_id": plannedSessionID?.json, "gym_id": gymID?.json, "gym": gym.json,
            "mode": mode.json, "departure": departure?.json, "minutes": minutes?.json, "cuts": cuts,
            "skipped": skipped, "settings": settings, "exercises": exercises.json,
        ])
    }
}

/// What was done in one set.
public struct LoggedSet: Hashable, FieldGroup {
    public let setID: RecordID
    /// Or seconds, for a hold. 0 is a try that failed.
    public let reps: Int
    /// Of the second side of a one-sided exercise.
    public let otherSideReps: Int?
    /// `nil` only if the user never picked one.
    public let weight: Weight?
    /// 1 to 10.
    public let effort: Double?
    /// The rest it started. Together with the time it was logged, that is the timer.
    public let restSeconds: Int?
    /// After a top set: what the back-off sets that are still open go to.
    let backoffWeight: Weight?
    /// When it was done, if that isn't when it was logged.
    let doneAt: Moment?

    init(
        setID: RecordID, reps: Int, otherSideReps: Int? = nil, weight: Weight? = nil, effort: Double? = nil,
        restSeconds: Int? = nil, backoffWeight: Weight? = nil, doneAt: Moment? = nil
    ) {
        self.setID = setID
        self.reps = reps
        self.otherSideReps = otherSideReps
        self.weight = weight
        self.effort = effort
        self.restSeconds = restSeconds
        self.backoffWeight = backoffWeight
        self.doneAt = doneAt
    }

    public static let keys: Set = [
        "set_id", "reps", "other_side_reps", "weight", "effort", "rest_s", "backoff_weight", "done_at",
    ]
    public init(_ fields: Fields) throws {
        setID = try fields.need("set_id")
        reps = try fields.need("reps")
        otherSideReps = try fields.maybe("other_side_reps")
        weight = try fields.maybe("weight")
        effort = try fields.maybe("effort")
        restSeconds = try fields.maybe("rest_s")
        backoffWeight = try fields.maybe("backoff_weight")
        doneAt = try fields.maybe("done_at")
        try require((0...9999).contains(reps), "reps")
        try require((0...9999).contains(otherSideReps ?? 0), "other_side_reps")
        try require((1...10).contains(effort ?? 1), "effort")
        try require((0...3600).contains(restSeconds ?? 0), "rest_s")
    }
    public var json: JSON {
        .fields([
            "set_id": setID.json, "reps": reps.json, "other_side_reps": otherSideReps?.json,
            "weight": weight?.json, "effort": effort?.json, "rest_s": restSeconds?.json,
            "backoff_weight": backoffWeight?.json, "done_at": doneAt?.json,
        ])
    }
}

/// Something that happened in a lift. Never edited: what a lift looks like is worked out from all its
/// events, by `LiftSession`. The record says when and on which device. Written with the lift methods of
/// `Writer`.
public struct LiftEvent: RecordBody {
    /// Why sets were left out.
    public enum Reason: String, FieldValue, CaseIterable { case time, tired, pain, other }

    enum What: Hashable, Sendable {
        case started(LiftStart)
        case setLogged(LoggedSet)
        /// A correction. It doesn't change when the set was done.
        case setEdited(LoggedSet)
        /// Takes back exactly these logs and edits of a set, the ones that the user saw. Also puts a
        /// dropped set back.
        case setReopened(RecordID, undoes: [RecordID])
        /// By the user, or from a merged lift. A merged one stands in for `insteadOf`, a set that was
        /// still open, until that one is logged too.
        case setAdded(SetPlan, exercise: RecordID, insteadOf: RecordID?)
        case setsDropped([RecordID], Reason?)
        case weightChanged([RecordID], to: Weight, backoffs: Weight?)
        case exerciseSkipped(RecordID, Reason?)
        case exerciseResumed(RecordID)
        case noteChanged(String, exercise: RecordID?)
        case finished(at: Moment)
        case resumed
        case detailsChanged(
            startedAt: Moment?, endedAt: Moment?, day: Day?, effort: Double?, healthID: RecordID?)
        /// Discards a lift with exactly these logs and edits in it, the ones that the user saw.
        case discarded(seen: [RecordID])
        case kept
    }
    private enum Name: String, FieldValue {
        case started
        case setLogged = "set_logged"
        case setEdited = "set_edited"
        case setReopened = "set_reopened"
        case setAdded = "set_added"
        case setsDropped = "sets_dropped"
        case weightChanged = "weight_changed"
        case exerciseSkipped = "exercise_skipped"
        case exerciseResumed = "exercise_resumed"
        case noteChanged = "note_changed"
        case finished, resumed
        case detailsChanged = "details_changed"
        case discarded, kept
    }

    let sessionID: RecordID
    /// One higher than any the device had seen in this lift. The order of events, and never the clock.
    let counter: Int
    let what: What

    init(sessionID: RecordID, counter: Int, _ what: What) {
        self.sessionID = sessionID
        self.counter = counter
        self.what = what
    }

    public static let kind = Kind.liftEvent
    public static let rule = MergeRule.addOnly
    public static let columns: [Column] = [
        .text("session_id"), .integer("counter"), .text("kind"), .json("payload"),
    ]
    public init(_ fields: Fields) throws {
        sessionID = try fields.need("session_id")
        counter = try fields.need("counter")
        try require(counter >= 1, "counter")
        let name: Name = try fields.need("kind")
        let json: JSON = try fields.need("payload")
        func payload(_ keys: Set<String>) throws -> Fields {
            guard let payload = Fields(json, keys: keys) else { throw StoreError.damaged("payload") }
            return payload
        }
        func whole<Value: FieldValue>() throws -> Value {
            guard let value = Value(json: json) else { throw StoreError.damaged("payload") }
            return value
        }
        func ids(_ payload: Fields, _ key: String) throws -> [RecordID] {
            let ids: [RecordID] = try payload.need(key)
            try require(!ids.isEmpty, key)
            return ids
        }
        switch name {
        case .started: what = .started(try whole())
        case .setLogged: what = .setLogged(try whole())
        case .setEdited: what = .setEdited(try whole())
        case .setReopened:
            let payload = try payload(["set_id", "undoes"])
            what = .setReopened(try payload.need("set_id"), undoes: try payload.need("undoes"))
        case .setAdded:
            let payload = try payload(["exercise_id", "set", "instead_of"])
            what = .setAdded(
                try payload.need("set"), exercise: try payload.need("exercise_id"),
                insteadOf: try payload.maybe("instead_of"))
        case .setsDropped:
            let payload = try payload(["set_ids", "reason"])
            what = .setsDropped(try ids(payload, "set_ids"), try payload.maybe("reason"))
        case .weightChanged:
            let payload = try payload(["set_ids", "weight", "backoff_weight"])
            what = .weightChanged(
                try ids(payload, "set_ids"), to: try payload.need("weight"),
                backoffs: try payload.maybe("backoff_weight"))
        case .exerciseSkipped:
            let payload = try payload(["exercise_id", "reason"])
            what = .exerciseSkipped(try payload.need("exercise_id"), try payload.maybe("reason"))
        case .exerciseResumed:
            what = .exerciseResumed(try payload(["exercise_id"]).need("exercise_id"))
        case .noteChanged:
            let payload = try payload(["exercise_id", "note"])
            what = .noteChanged(try payload.need("note"), exercise: try payload.maybe("exercise_id"))
        case .finished: what = .finished(at: try payload(["ended_at"]).need("ended_at"))
        case .resumed:
            _ = try payload([])
            what = .resumed
        case .detailsChanged:
            let payload = try payload(["started_at", "ended_at", "day", "effort", "health_id"])
            let effort: Double? = try payload.maybe("effort")
            try require((1...10).contains(effort ?? 1), "effort")
            what = .detailsChanged(
                startedAt: try payload.maybe("started_at"), endedAt: try payload.maybe("ended_at"),
                day: try payload.maybe("day"), effort: effort, healthID: try payload.maybe("health_id"))
        case .discarded: what = .discarded(seen: try payload(["seen"]).need("seen"))
        case .kept:
            _ = try payload([])
            what = .kept
        }
    }
    public var json: JSON {
        let (name, payload): (Name, JSON) =
            switch what {
            case .started(let start): (.started, start.json)
            case .setLogged(let set): (.setLogged, set.json)
            case .setEdited(let set): (.setEdited, set.json)
            case .setReopened(let set, let undoes):
                (.setReopened, .object(["set_id": set.json, "undoes": undoes.json]))
            case .setAdded(let set, let exercise, let insteadOf):
                (
                    .setAdded,
                    .fields([
                        "exercise_id": exercise.json, "set": set.json, "instead_of": insteadOf?.json,
                    ])
                )
            case .setsDropped(let sets, let reason):
                (.setsDropped, .fields(["set_ids": sets.json, "reason": reason?.json]))
            case .weightChanged(let sets, let weight, let backoffs):
                (
                    .weightChanged,
                    .fields([
                        "set_ids": sets.json, "weight": weight.json, "backoff_weight": backoffs?.json,
                    ])
                )
            case .exerciseSkipped(let exercise, let reason):
                (.exerciseSkipped, .fields(["exercise_id": exercise.json, "reason": reason?.json]))
            case .exerciseResumed(let exercise): (.exerciseResumed, .object(["exercise_id": exercise.json]))
            case .noteChanged(let note, let exercise):
                (.noteChanged, .fields(["exercise_id": exercise?.json, "note": note.json]))
            case .finished(let at): (.finished, .object(["ended_at": at.json]))
            case .resumed: (.resumed, .object([:]))
            case .detailsChanged(let startedAt, let endedAt, let day, let effort, let healthID):
                (
                    .detailsChanged,
                    .fields([
                        "started_at": startedAt?.json, "ended_at": endedAt?.json, "day": day?.json,
                        "effort": effort?.json, "health_id": healthID?.json,
                    ])
                )
            case .discarded(let seen): (.discarded, .object(["seen": seen.json]))
            case .kept: (.kept, .object([:]))
            }
        return .object([
            "session_id": sessionID.json, "counter": counter.json, "kind": name.json, "payload": payload,
        ])
    }
}
