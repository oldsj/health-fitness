import Core
import Foundation

@testable import Store

/// An ID that is the same on every run.
func id(_ number: Int) -> RecordID {
    let digits = String(number)
    return RecordID("0c0c0c0c-0000-4000-8001-" + String(repeating: "0", count: 12 - digits.count) + digits)!
}

extension Samples {
    static let squat = id(1)
    static let row = id(2)
    static let split = id(3)
    static let squatTrack = id(11)
    static let rowTrack = id(12)
    static let workout = id(21)
    static let gym = id(31)
    static let lift = id(41)

    /// Invented records of lifting, among them a whole finished lift.
    static var lifts: [(RecordID, any RecordBody)] {
        let gear = Gym(
            unit: .kg, bar: 20_000, plates: [.init(20_000, pairs: 4), .init(10_000, pairs: 1)],
            dumbbells: [8_000], otherBars: [split.text: 10_000], pins: [row.text: [5_000, 10_000]],
            assistance: [squat.text: [12_000]])
        let full = LiftExercise(
            id: squat.text, equipment: .barbell, mainMuscles: [.quads, .glutes], helperMuscles: [.core],
            areas: [.knee: .high, .lowerBack: .low],
            substitutes: [.init(exerciseID: split.text, trackID: id(13).text)], step: .kg(5),
            successesPerStep: 2, rest: 150, restAfterMiss: 240)
        let plain = LiftExercise(id: row.text, equipment: .machine, mainMuscles: [.back], oneSided: true)
        let slots = [
            LiftSlot(
                id: id(51).text, exerciseID: squat.text, trackID: squatTrack.text, target: RepTarget(5),
                scheme: .topAndBackoff(backoffs: 2, reps: RepTarget(8, to: 12)), size: .main,
                isOptional: false, backoffDrop: 12),
            LiftSlot(
                id: id(52).text, exerciseID: row.text, trackID: rowTrack.text,
                target: RepTarget(30, isSeconds: true), scheme: .straight(sets: 3), isOptional: true),
            LiftSlot(
                id: id(53).text, exerciseID: split.text, trackID: id(13).text, target: RepTarget(8),
                scheme: .ramp(percents: [60, 80])),
        ]
        let start = LiftStart(
            day: day("2026-03-02"), tz: "Europe/Lisbon", workoutID: workout, workoutName: "A",
            plannedSessionID: other, gymID: gym, gym: gear, mode: .normal,
            departure: Departure(passedOver: id(22).text, reason: .keyRunTomorrow), minutes: 45,
            cuts: json(#"[{"shorterRests":{}}]"#), skipped: json("[]"), settings: json(#"{"missLimit":2}"#),
            exercises: [
                ExercisePlan(
                    id: id(61), name: "Agachamento 🏋️", exercise: full, trackID: squatTrack, slot: slots[0],
                    isHeld: false, isLight: false,
                    sets: [
                        SetPlan(id: id(71), role: .top, weight: .kg(80), reps: 5, aim: 6, restSeconds: 0),
                        SetPlan(id: id(72), role: .backoff, weight: nil, reps: 8, aim: 8, restSeconds: 90),
                    ], core: json("{}"))
            ])
        let small = LiftStart(
            day: day("2026-03-03"), tz: "UTC", workoutID: workout, workoutName: "A", plannedSessionID: nil,
            gymID: nil, gym: Gym(unit: .lb, bar: 45_000, plates: []), mode: .taper, departure: nil,
            minutes: nil, cuts: nil, skipped: nil, settings: nil,
            exercises: [
                ExercisePlan(
                    id: id(62), name: "Row", exercise: plain, trackID: rowTrack, slot: slots[1], isHeld: true,
                    isLight: true,
                    sets: [SetPlan(id: id(73), role: .work, weight: nil, reps: 5, aim: 5, restSeconds: 0)],
                    core: json("{}"))
            ])
        let top = LoggedSet(
            setID: id(71), reps: 5, otherSideReps: 6, weight: .kg(82.5), effort: 8.5, restSeconds: 90,
            backoffWeight: .kg(72.5), doneAt: moment("02T06:10"))
        let added = SetPlan(id: id(74), role: .backoff, weight: .kg(70), reps: 8, aim: 8, restSeconds: 90)
        let another = SetPlan(id: id(75), role: .backoff, weight: .kg(70), reps: 8, aim: 8, restSeconds: 90)
        let events: [LiftEvent.What] = [
            .started(start), .weightChanged([id(71)], to: .kg(82.5), backoffs: .kg(72.5)), .setLogged(top),
            .setLogged(LoggedSet(setID: id(72), reps: 0)), .setEdited(LoggedSet(setID: id(72), reps: 7)),
            .setAdded(added, exercise: id(61), insteadOf: nil), .setsDropped([id(74)], .tired),
            .setReopened(id(74), undoes: []), .setReopened(id(72), undoes: [id(999)]),
            .setsDropped([id(74)], nil), .weightChanged([id(74)], to: .kg(60), backoffs: nil),
            .exerciseSkipped(id(61), .pain), .exerciseSkipped(id(61), nil), .exerciseResumed(id(61)),
            .noteChanged("Slow \"down\"", exercise: id(61)), .noteChanged("", exercise: nil),
            .finished(at: moment("02T06:40")), .resumed, .discarded(seen: [id(103)]), .kept,
            .detailsChanged(
                startedAt: moment("02T06:01"), endedAt: moment("02T06:41"), day: day("2026-03-02"),
                effort: 7.5, healthID: device),
            .detailsChanged(startedAt: nil, endedAt: nil, day: nil, effort: nil, healthID: nil),
            // With a field that no app has written. It is kept, and read as one set more.
            .setAdded(another, exercise: id(61), insteadOf: id(74)),
            .setLogged(LoggedSet(setID: id(75), reps: 8, doneAt: moment("02T06:20"))),
            .finished(at: moment("02T06:42")),
        ]
        let records: [(RecordID, any RecordBody)] = [
            (gym, SavedGym(name: "Garage", gear: gear)),
            (squat, SavedExercise(name: "Squat", full, trackScope: .perWorkout, note: "Knees out")),
            (row, SavedExercise(name: "Row", plain, isArchived: true)),
            (
                split,
                SavedExercise(name: "Split squat", LiftExercise(id: "", equipment: .added, mainMuscles: []))
            ),
            (
                id(81),
                RoutineVersion(
                    number: 1,
                    workouts: [
                        .init(name: "A", workout: LiftWorkout(id: workout.text, slots: slots, minutes: 45)),
                        .init(name: "B", workout: LiftWorkout(id: id(22).text, slots: [])),
                    ])
            ),
            (id(91), TrackEvent(trackID: squatTrack, .weightSet(.kg(80)))),
            (id(92), TrackEvent(trackID: squatTrack, .usualBackoffDrop)),
            (id(93), TrackEvent(trackID: id(14), .copied(from: squatTrack))),
            (id(200), LiftEvent(sessionID: id(42), counter: 1, .started(small))),
        ]
        return records
            + events.enumerated().map { index, event in
                (id(101 + index), LiftEvent(sessionID: lift, counter: index + 1, event))
            }
    }
}
