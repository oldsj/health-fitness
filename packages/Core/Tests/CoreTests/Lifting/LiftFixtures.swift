import Testing

@testable import Core

// Everything here is invented.

let kgGym = Gym(
    unit: .kg, bar: 20_000,
    plates: [(20_000, 4), (15_000, 1), (10_000, 2), (5000, 2), (2500, 2), (1250, 1)].map {
        .init($0.0, pairs: $0.1)
    },
    dumbbells: [10_000, 12_000, 14_000, 16_000, 18_000, 20_000, 24_000],
    pins: Dictionary(
        uniqueKeysWithValues: ["row", "calf", "curl", "leg press"].map { ($0, pinSteps(5000, to: 200_000)) }),
    assistance: ["pull-up": pinSteps(5000, to: 40_000)])

let lbGym = Gym(
    unit: .lb, bar: 45_000,
    plates: [(45_000, 4), (25_000, 1), (10_000, 2), (5000, 2), (2500, 1)].map { .init($0.0, pairs: $0.1) },
    dumbbells: [20_000, 25_000, 30_000, 35_000, 40_000, 50_000],
    pins: Dictionary(
        uniqueKeysWithValues: ["row", "calf", "curl", "leg press"].map { ($0, pinSteps(10_000, to: 400_000)) }
    ),
    assistance: ["pull-up": pinSteps(10_000, to: 90_000)])

func pinSteps(_ step: Int, to end: Int) -> [Int] { Array(stride(from: step, through: end, by: step)) }

let lifts: [LiftExercise] = [
    LiftExercise(
        id: "squat", equipment: .barbell, mainMuscles: [.quads, .glutes], helperMuscles: [.core],
        areas: ["knee": .high, "hip": .high, "lower back": .low, "foot": .low],
        substitutes: [
            .init(exerciseID: "leg press", trackID: "leg press"),
            .init(exerciseID: "hip thrust", trackID: "hip thrust"),
        ]),
    LiftExercise(
        id: "leg press", equipment: .machine, mainMuscles: [.quads], areas: ["knee": .high, "foot": .low]),
    LiftExercise(
        id: "hip thrust", equipment: .barbell, mainMuscles: [.glutes], areas: ["hip": .high, "foot": .low]),
    LiftExercise(
        id: "bench", equipment: .barbell, mainMuscles: [.chest], helperMuscles: [.triceps, .shoulders],
        areas: ["shoulder": .high]),
    LiftExercise(
        id: "press", equipment: .barbell, mainMuscles: [.shoulders], helperMuscles: [.triceps],
        areas: ["shoulder": .high, "lower back": .low, "foot": .low]),
    LiftExercise(
        id: "row", equipment: .machine, mainMuscles: [.back], helperMuscles: [.biceps],
        areas: ["shoulder": .low]),
    LiftExercise(id: "barbell row", equipment: .barbell, mainMuscles: [.back], helperMuscles: [.biceps]),
    LiftExercise(
        id: "calf", equipment: .machine, mainMuscles: [.calves], areas: ["calf": .high, "shin": .low]),
    LiftExercise(id: "curl", equipment: .machine, mainMuscles: [.biceps]),
    LiftExercise(id: "pull-up", equipment: .added, mainMuscles: [.back], helperMuscles: [.biceps]),
    LiftExercise(
        id: "dumbbell press", equipment: .dumbbells, mainMuscles: [.chest], areas: ["shoulder": .high]),
]

func lift(_ id: String) -> LiftExercise { lifts.first { $0.id == id }! }

/// A slot whose slot, exercise and track share one ID, unless told otherwise.
func slot(
    _ id: String, _ sets: Int = 3, _ target: RepTarget = RepTarget(5), scheme: SetScheme? = nil,
    track: String? = nil,
    size: LiftSlot.Size? = nil, isOptional: Bool = false
) -> LiftSlot {
    LiftSlot(
        id: id, exerciseID: id, trackID: track ?? id, target: target, scheme: scheme ?? .straight(sets: sets),
        size: size, isOptional: isOptional)
}

/// Days counted from an invented Monday.
func day(_ offset: Int) -> LocalDate {
    var (date, month) = (offset + 5, 1)
    let lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    var year = 2026
    while date > lengths[month - 1] {
        date -= lengths[month - 1]
        month += 1
        if month > 12 { (month, year) = (1, year + 1) }
    }
    return LocalDate(year: year, month: month, day: date)!
}

/// One exercise followed over sessions, a week apart unless told otherwise.
struct Follow {
    let slot: LiftSlot
    var exercise: LiftExercise
    var gym: Gym
    var track: LiftTrack
    var today = 0
    var suggestions: [LiftSuggestion] = []

    init(_ slot: LiftSlot, at weight: Weight?, gym: Gym = kgGym, exercise: LiftExercise? = nil) {
        self.slot = slot
        self.exercise = exercise ?? lift(slot.exerciseID)
        self.gym = gym
        track = LiftTrack(weight: weight)
    }

    var loads: LoadableWeights { LoadableWeights(for: exercise, in: gym) }

    /// `nil` reps are sets that weren't done.
    @discardableResult
    mutating func session(
        _ reps: [Int?], at weight: Weight? = nil, backoffs: [Int?] = [], effort: Double? = nil,
        held: Bool = false,
        after days: Int = 7
    ) -> LiftOutcome {
        today += days
        let planned = track.weight.flatMap { loads.fit($0) }
        var role = SetRole.work
        if case .topAndBackoff = slot.scheme { role = .top }
        if case .ramp = slot.scheme { role = .ramp }
        let sets =
            reps.map { LiftSetResult(role, planned: planned, weight: weight, reps: $0) }
            + backoffs.map { LiftSetResult(.backoff, planned: planned, reps: $0) }
        let update = track.recording(
            LiftExerciseResult(sets: sets, effort: effort, isHeld: held), on: day(today), slot: slot,
            exercise: exercise, loads: loads)
        track = update.track
        suggestions = update.suggestions
        return update.outcome
    }
}
