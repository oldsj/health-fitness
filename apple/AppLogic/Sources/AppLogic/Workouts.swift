import Core
import Foundation
import Store

/// One workout while the user changes it, with its exercises, their next weights and the gym. Nothing is
/// saved before `Writer.save`.
public struct WorkoutDraft: Equatable, Sendable {
    public let id: String
    public var name: String
    /// `nil` takes the usual time for a lift.
    public var minutes: Int?
    public var slots: [LiftSlot]
    /// Every exercise that the user has, by ID. A change here is for all workouts.
    public private(set) var exercises: [String: SavedExercise]
    /// Those that are saved, as they were when the draft was made.
    let savedExercises: [String: SavedExercise]
    public var gym: Gym
    let gymID: RecordID?
    /// The next weight, by slot. Without one, the user finds it in the first lift.
    public private(set) var weights: [String: Weight]
    private var savedWeights: [String: Weight]
    let config: LiftConfig
    /// Exercises of the other workouts.
    private let elsewhere: Set<String>

    /// - Parameter workout: `nil` for a new one.
    public init(_ workout: NamedWorkout? = nil, in lifting: Lifting, unit: WeightUnit) {
        id = workout?.workout.id ?? RecordID.new().text
        name = workout?.name ?? lifting.nextName
        minutes = workout?.workout.minutes
        slots = workout?.workout.slots ?? []
        exercises = Dictionary(uniqueKeysWithValues: lifting.exercises.map { ($0.key.text, $0.value) })
        savedExercises = exercises
        gym = lifting.gym?.body.gear ?? .usual(unit)
        gymID = lifting.gym?.id
        config = lifting.book?.config ?? LiftConfig()
        elsewhere = Set(
            lifting.workouts.filter { $0.workout.id != workout?.workout.id }
                .flatMap { $0.workout.slots.map(\.exerciseID) })
        weights = [:]
        for slot in slots { weights[slot.id] = lifting.book?.tracks[slot.trackID]?.weight }
        savedWeights = weights
    }

    /// Something to do in it, and a name.
    public var isReady: Bool { !slots.isEmpty && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    // MARK: Exercises

    public func exercise(_ id: String) -> SavedExercise? {
        exercises[id] ?? RecordID(id).flatMap { KnownExercise.byID[$0]?.saved }
    }

    public mutating func setExercise(_ exercise: SavedExercise, _ id: String) { exercises[id] = exercise }

    /// Puts an exercise at the end, with sets and reps to begin from.
    @discardableResult
    public mutating func add(_ exerciseID: RecordID, sets: Int = 3) -> String? {
        guard let exercise = exercise(exerciseID.text) else { return nil }
        exercises[exerciseID.text] = exercise
        gym.prepare(for: exerciseID.text, exercise.rules)
        let slot = LiftSlot(
            id: RecordID.new().text, exerciseID: exerciseID.text, trackID: RecordID.new().text,
            target: KnownExercise.byID[exerciseID]?.target ?? RepTarget(8, to: 12),
            scheme: .straight(sets: sets))
        slots.append(slot)
        // An exercise that needs no weight starts without any.
        if exercise.rules.equipment == .added { weights[slot.id] = Weight(milli: 0, unit: gym.unit) }
        return slot.id
    }

    /// Adds one that the user made up.
    public mutating func add(_ exercise: SavedExercise) {
        let id = RecordID.new()
        exercises[id.text] = exercise
        add(id)
    }

    public mutating func copySlot(_ id: String) {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return }
        var copy = slots[index]
        (copy.id, copy.trackID) = (RecordID.new().text, RecordID.new().text)
        slots.insert(copy, at: index + 1)
        weights[copy.id] = weights[id]
    }

    public mutating func removeSlot(_ id: String) { slots.removeAll { $0.id == id } }

    /// `nil` goes back to the weight that is saved, because a weight can be changed but not forgotten.
    public mutating func setWeight(_ weight: Weight?, of slot: String) {
        weights[slot] = weight ?? savedWeights[slot]
    }

    public func loads(_ exerciseID: String) -> LoadableWeights? {
        exercise(exerciseID).map { exercise in
            var rules = exercise.rules
            rules.id = exerciseID
            return LoadableWeights(for: rules, in: gym, config: config)
        }
    }

    // MARK: What it comes to

    /// The whole workout on a normal day, without any cut for time.
    public var plan: LiftPlan? {
        let own = slots.map { slot in
            var slot = slot
            slot.trackID = slot.id
            return slot
        }
        let known = Set(slots.map(\.exerciseID)).compactMap { id in
            exercise(id).map { exercise in
                var rules = exercise.rules
                rules.id = id
                return rules
            }
        }
        let book = LiftBook(
            exercises: known, workouts: [LiftWorkout(id: id, slots: own)],
            tracks: weights.mapValues { LiftTrack(weight: $0) }, gym: gym, config: config)
        return book.plan(id, on: LocalDate(year: 2026, month: 1, day: 1)!, needs: LiftNeeds(minutes: 100_000))
    }

    var workout: NamedWorkout {
        NamedWorkout(
            name: name.trimmingCharacters(in: .whitespaces),
            workout: LiftWorkout(id: id, slots: slots, minutes: minutes))
    }

    var changedWeights: [String: Weight] { weights.filter { savedWeights[$0.key] != $0.value } }
}

/// Two weights become one, and the user has to say which one stays.
public struct WeightQuestion: Error {
    public let choices: [TrackChoice]
}

extension Writer {
    /// Saves a workout with its exercises, weights and gym, all or nothing.
    ///
    /// Throws `WeightQuestion` if there is something to ask first. Call it again with the tracks that stay
    /// in `keeping`.
    public func save(_ draft: WorkoutDraft, keeping: Set<RecordID> = []) throws {
        // Also what stands in for an exercise, or there would be nothing to swap to.
        var ids = Set(draft.exercises.keys)
        for slot in draft.slots {
            ids.formUnion(draft.exercise(slot.exerciseID)?.rules.substitutes.map(\.exerciseID) ?? [])
        }
        var gym = draft.gym.tidy
        for text in ids.sorted() {
            guard let id = RecordID(text), let exercise = draft.exercise(text) else { continue }
            // One that this draft didn't change may have been changed elsewhere since.
            if exercise != draft.savedExercises[text] { try save(exercise, id: id) }
            gym.prepare(for: text, exercise.rules)
        }
        try save(SavedGym(name: draft.gymName(reader), gear: gym), id: draft.gymID ?? .new())

        var workouts = try reader.workouts()
        if let index = workouts.firstIndex(where: { $0.workout.id == draft.id }) {
            workouts[index] = draft.workout
        } else {
            workouts.append(draft.workout)
        }
        let open = try reader.trackChoices(for: workouts).filter { keeping.isDisjoint(with: $0.tracks.keys) }
        guard open.isEmpty else { throw WeightQuestion(choices: open) }
        let saved = try saveRoutine(workouts, keeping: keeping)
        for slot in saved.first(where: { $0.workout.id == draft.id })?.workout.slots ?? [] {
            guard let weight = draft.changedWeights[slot.id], let track = RecordID(slot.trackID) else {
                continue
            }
            try setWeight(weight, track: track)
        }
    }

    /// A simple A and B to begin from: three exercises each, legs, a push and a pull. The weights are
    /// found in the first lifts or typed in.
    public func startWithTwoWorkouts(_ lifting: Lifting, unit: WeightUnit) throws {
        var taken = Set(try reader.workouts().map(\.name))
        for (name, exercises) in [("A", [1, 20, 40]), ("B", [3, 22, 42])] {
            // What A saved, such as the gym, is where B goes on from.
            let now = try Lifting(reader)
            var draft = WorkoutDraft(in: now, unit: unit)
            draft.name = taken.insert(name).inserted ? name : now.nextName
            for number in exercises { draft.add(KnownExercise.number(number).id) }
            try save(draft)
        }
    }

    /// A copy at the end of the list. An exercise in both moves one weight, as long as its reps are the same.
    public func copyWorkout(_ id: String) throws {
        var workouts = try reader.workouts()
        guard var copy = workouts.first(where: { $0.workout.id == id }) else { return }
        copy.name = try Lifting(reader).nextName
        copy.workout.id = RecordID.new().text
        for index in copy.workout.slots.indices {
            copy.workout.slots[index].id = RecordID.new().text
            copy.workout.slots[index].trackID = RecordID.new().text
        }
        workouts.append(copy)
        try saveRoutine(workouts)
    }

    /// Saves the gym. The first one has no ID yet.
    public func saveGym(_ gear: Gym, _ old: Saved<SavedGym>?, on day: LocalDate) throws {
        try saveGym(
            SavedGym(name: old?.body.name ?? "Gym", gear: gear.tidy), id: old?.id ?? .new(), on: Day(day))
    }
}

extension WorkoutDraft {
    fileprivate func gymName(_ reader: Reader) throws -> String {
        try gymID.flatMap { try reader.find(SavedGym.self, $0)?.body.name } ?? "Gym"
    }
}

extension Gym {
    /// Without the plates there are none of.
    fileprivate var tidy: Gym {
        var gym = self
        gym.plates = plates.filter { $0.pairs > 0 && $0.weight > 0 }.sorted { $0.weight > $1.weight }
        return gym
    }
}

// MARK: For the screens

/// An exercise to choose from: one that the app knows, as the user may have changed it, or one of their own.
public struct ListedExercise: Hashable, Sendable, Identifiable {
    public let id: RecordID
    public let saved: SavedExercise
    fileprivate let words: String

    public func matches(_ search: String) -> Bool {
        let text = "\(saved.name) \(words)"
        return search.split(separator: " ").allSatisfy { text.localizedStandardContains($0) }
    }

    static func all(_ exercises: [RecordID: SavedExercise]) -> [ListedExercise] {
        let own = exercises.compactMap { id, saved in
            KnownExercise.byID[id] == nil && !saved.isArchived
                ? ListedExercise(id: id, saved: saved, words: "") : nil
        }.sorted { $0.saved.name < $1.saved.name }
        return own
            + KnownExercise.all.map {
                ListedExercise(id: $0.id, saved: exercises[$0.id] ?? $0.saved, words: $0.words)
            }
    }
}

extension WorkoutDraft {
    /// The user's own first, then the ones the app knows.
    public var allExercises: [ListedExercise] {
        ListedExercise.all(
            Dictionary(
                uniqueKeysWithValues: exercises.compactMap { id, saved in RecordID(id).map { ($0, saved) } }))
    }

    /// Whether another workout has it too.
    public func isShared(_ exerciseID: String) -> Bool { elsewhere.contains(exerciseID) }

    public func usualStep(_ equipment: LiftEquipment) -> Int {
        let step = equipment == .added ? config.addedStep : config.barbellStep
        return gym.unit == .kg ? step.kg : step.lb
    }

    public func usualRest(_ slot: LiftSlot) -> Int {
        let isMain = slot.size.map { $0 == .main } ?? (slots.prefix(2).contains { $0.id == slot.id })
        let isLong = isMain || exercise(slot.exerciseID)?.rules.needsLongRest == true
        return isLong ? config.rest : config.restSmaller
    }

    public var usualDrop: Int { config.backoffDrop }
}
