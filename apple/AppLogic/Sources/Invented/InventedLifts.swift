import Core
import Store

/// Two invented workouts, a gym and starting weights, for the test copy and the tests, until the phone can
/// make them. Nothing here comes from anyone's training.
public enum InventedLifts {
    public static let gym = id(1)
    public static let frontSquat = id(11)
    public static let bench = id(12)
    public static let row = id(13)
    public static let calfRaise = id(14)
    public static let deadlift = id(15)
    public static let press = id(16)
    public static let pullUp = id(17)
    public static let plank = id(18)
    public static let legPress = id(19)
    public static let liftA = id(31)
    public static let liftB = id(32)

    /// The same on every device.
    private static func id(_ number: Int) -> RecordID {
        RecordID("0c0c0c0c-0000-4000-8020-0000000000\(number < 10 ? "0" : "")\(number)")!
    }

    private static let exercises: [(RecordID, String, LiftExercise)] = [
        (
            frontSquat, "Front squat",
            LiftExercise(
                id: "", equipment: .barbell, mainMuscles: [.quads, .glutes], helperMuscles: [.core],
                areas: [.knee: .high, .hip: .high, .lowerBack: .low],
                substitutes: [.init(exerciseID: legPress.text, trackID: id(59).text)])
        ),
        (
            bench, "Bench",
            LiftExercise(
                id: "", equipment: .barbell, mainMuscles: [.chest], helperMuscles: [.triceps],
                areas: [.shoulder: .high, .elbow: .low])
        ),
        (
            row, "Cable row",
            LiftExercise(
                id: "", equipment: .machine, mainMuscles: [.back], helperMuscles: [.biceps],
                areas: [.lowerBack: .low, .elbow: .low], rest: 120)
        ),
        (
            calfRaise, "Calf raise",
            LiftExercise(
                id: "", equipment: .machine, mainMuscles: [.calves], areas: [.calf: .high, .shin: .low],
                rest: 90)
        ),
        (
            deadlift, "Deadlift",
            LiftExercise(
                id: "", equipment: .barbell, mainMuscles: [.hamstrings, .glutes], helperMuscles: [.back],
                areas: [.lowerBack: .high, .hip: .high, .knee: .low])
        ),
        (
            press, "Press",
            LiftExercise(
                id: "", equipment: .barbell, mainMuscles: [.shoulders], helperMuscles: [.triceps],
                areas: [.shoulder: .high])
        ),
        (
            pullUp, "Pull-up",
            LiftExercise(
                id: "", equipment: .added, mainMuscles: [.back], helperMuscles: [.biceps],
                areas: [.elbow: .high, .shoulder: .low])
        ),
        (
            plank, "Side plank",
            LiftExercise(id: "", equipment: .added, mainMuscles: [.core], rest: 60, oneSided: true)
        ),
        (
            legPress, "Leg press",
            LiftExercise(id: "", equipment: .machine, mainMuscles: [.quads, .glutes], areas: [.hip: .low])
        ),
    ]

    private static func slot(
        _ number: Int, _ exercise: RecordID, _ target: RepTarget, _ scheme: SetScheme
    ) -> LiftSlot {
        LiftSlot(
            id: id(number).text, exerciseID: exercise.text, trackID: id(number + 20).text, target: target,
            scheme: scheme)
    }

    public static let workouts = [
        NamedWorkout(
            name: "Lift A",
            workout: LiftWorkout(
                id: liftA.text,
                slots: [
                    slot(41, frontSquat, RepTarget(5), .topAndBackoff(backoffs: 2, reps: RepTarget(8))),
                    slot(42, bench, RepTarget(5), .straight(sets: 3)),
                    slot(43, row, RepTarget(8, to: 10), .straight(sets: 3)),
                    slot(44, calfRaise, RepTarget(12), .straight(sets: 3)),
                ], minutes: 60)),
        NamedWorkout(
            name: "Lift B",
            workout: LiftWorkout(
                id: liftB.text,
                slots: [
                    slot(45, deadlift, RepTarget(5), .straight(sets: 2)),
                    slot(46, press, RepTarget(5), .straight(sets: 3)),
                    slot(47, pullUp, RepTarget(5, to: 8), .straight(sets: 3)),
                    slot(48, plank, RepTarget(30, isSeconds: true), .straight(sets: 2)),
                ], minutes: 60)),
    ]

    private static let weights: [(slot: Int, Weight)] = [
        (41, .lb(185)), (42, .lb(145)), (43, .lb(100)), (44, .lb(85)), (45, .lb(225)), (46, .lb(95)),
        (47, .lb(0)), (48, .lb(0)),
    ]

    /// Saves all of it. For a database that has no workouts yet.
    public static func save(_ writer: Writer) throws {
        let pins = Array(stride(from: 10_000, through: 200_000, by: 5_000))
        let gear = Gym(
            unit: .lb, bar: 45_000,
            plates: [
                .init(45_000, pairs: 4), .init(25_000, pairs: 1), .init(10_000, pairs: 2),
                .init(5_000, pairs: 1), .init(2_500, pairs: 1),
            ], pins: Dictionary(uniqueKeysWithValues: [row, calfRaise, legPress].map { ($0.text, pins) }))
        try writer.save(SavedGym(name: "Home gym", gear: gear), id: gym)
        for (id, name, exercise) in exercises { try writer.save(SavedExercise(name: name, exercise), id: id) }
        let saved = try writer.saveRoutine(workouts)
        let slots = saved.flatMap(\.workout.slots)
        for (number, weight) in weights {
            guard let slot = slots.first(where: { $0.id == id(number).text }),
                let track = RecordID(slot.trackID)
            else { continue }
            try writer.setWeight(weight, track: track)
        }
    }
}
