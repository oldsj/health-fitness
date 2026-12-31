import AppLogic
import Core
import Foundation
import Store

/// What a watch measured in the invented runs: an even pace from start to end, one sample every 5 seconds.
public struct InventedDistances: DistanceSource {
    private let runs: [UUID: HealthWorkout]

    public init(_ workouts: [HealthWorkout]) {
        runs = Dictionary(workouts.filter { $0.kind == .run }.map { ($0.id, $0) }) { first, _ in first }
    }

    public func distances(of workout: UUID) -> [DistanceSample]? {
        guard let run = runs[workout], let km = run.km else { return [] }
        let seconds = run.end.timeIntervalSince(run.start)
        let count = Int(seconds / 5)
        return (0..<count).map { index in
            let start = run.start.addingTimeInterval(seconds * Double(index) / Double(count))
            return DistanceSample(
                source: InventedNights.watch, start: start,
                end: start.addingTimeInterval(seconds / Double(count)), meters: km * 1000 / Double(count))
        }
    }
}

/// The invented history behind Progress: a few months of runs, lifts and jumps, saved the way real ones are. A new
/// best a day and two days ago, and a mile that looks too fast. Nothing here comes from anyone's training.
public enum InventedRecords {
    private struct Lifted { let ago: Int, weight: Double, reps: Int }

    /// Days ago and seconds, as the watch found them inside a run.
    private static let runs: [(ago: Int, distance: RunDistance, seconds: Double)] = [
        (110, .mile, 460), (52, .mile, 457), (26, .mile, 455), (19, .mile, 459), (12, .mile, 451),
        (4, .mile, 425), (106, .k5, 1535), (21, .k5, 1490), (15, .k5, 1485), (2, .k5, 1448),
    ]
    private static let typed:
        [(ago: Int, what: String, milli: Int, unit: SavedResult.Unit, method: ResultMethod)] = [
            (83, "run_mile", 469_000, .s, .handTimed), (65, "run_5k", 1_501_000, .s, .handTimed),
            (43, "run_5k", 1_480_000, .s, .race), (31, "run_mile", 481_000, .s, .treadmill),
            (45, "run_10k", 3_124_000, .s, .race), (77, "jump_broad", 218_000, .cm, .tape),
            (64, "jump_broad", 224_000, .cm, .tape), (36, "jump_broad", 215_000, .cm, .tape),
            (18, "jump_broad", 206_000, .cm, .tape), (8, "jump_broad", 209_000, .cm, .tape),
        ]
    private static let bench: [Lifted] = [
        .init(ago: 80, weight: 65, reps: 10), .init(ago: 72, weight: 70, reps: 8),
        .init(ago: 64, weight: 75, reps: 5), .init(ago: 46, weight: 77.5, reps: 5),
        .init(ago: 30, weight: 80, reps: 5), .init(ago: 24, weight: 75, reps: 8),
        .init(ago: 17, weight: 77.5, reps: 5), .init(ago: 10, weight: 80, reps: 5),
        .init(ago: 6, weight: 80, reps: 5), .init(ago: 1, weight: 82.5, reps: 5),
    ]
    private static let squat: [Lifted] = [
        .init(ago: 93, weight: 75, reps: 10), .init(ago: 68, weight: 80, reps: 8),
        .init(ago: 48, weight: 85, reps: 5), .init(ago: 14, weight: 87.5, reps: 5),
        .init(ago: 7, weight: 87.5, reps: 5),
    ]

    /// Saves all of it. For a database that has no workouts of the user yet.
    public static func save(into store: Store, now: Date, calendar: Calendar) throws {
        func time(_ ago: Int, _ hour: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -ago, to: now)!
            return calendar.date(bySettingHour: hour, minute: 30, second: 0, of: day)!
        }
        func day(_ ago: Int) -> Day { Day(LocalMoment(time(ago, 12), in: calendar.timeZone)!.day) }
        for run in runs {
            let start = time(run.ago, 12)
            let end = start.addingTimeInterval(run.seconds + 20)
            try store.write(now: end) { writer in
                let id = try writer.save(
                    Store::Workout(
                        type: "run", startedAt: Moment(start), endedAt: Moment(end), day: day(run.ago),
                        tz: calendar.timeZone.identifier, sourceBundle: "com.example.records",
                        indoor: false, km: run.distance.meters / 1000 + 0.02))
                try writer.save(
                    SavedRunEffort(
                        workoutUUID: id, day: day(run.ago), methodVersion: 1, trusted: true, indoor: false,
                        efforts: [.init(what: run.distance.rawValue, seconds: run.seconds)]))
            }
        }
        try store.write(now: now) { writer in
            for result in typed {
                try writer.save(
                    SavedResult(
                        day: day(result.ago), what: result.what, valueMilli: result.milli, unit: result.unit,
                        method: result.method.rawValue, race: result.method == .race ? true : nil))
            }
        }
        try saveLifts(into: store, time: { time($0, 16) }, day: day, timeZone: calendar.timeZone)
    }

    private static func id(_ number: Int) -> RecordID {
        RecordID("0c0c0c0c-0000-4000-8021-0000000000\(number)")!
    }

    /// Two workouts with one exercise each, three sets of it.
    private static func saveLifts(
        into store: Store, time: (Int) -> Date, day: (Int) -> Day, timeZone: TimeZone
    ) throws {
        let gym = id(10)
        let things = ["Bench press", "Front squat"].enumerated().map { index, name in
            (
                exercise: KnownExercise.all.first { $0.name == name }!, workout: id(20 + index),
                slot: id(30 + index)
            )
        }
        try store.write(now: time(120)) { writer in
            let gear = Gym(
                unit: .kg, bar: 20_000,
                plates: [20_000, 10_000, 5_000, 2_500, 1_250].map { Gym.Plate($0, pairs: 2) })
            try writer.save(SavedGym(name: "Gym", gear: gear), id: gym)
            for thing in things { try writer.save(thing.exercise.saved, id: thing.exercise.id) }
            try writer.saveRoutine(
                things.map { thing in
                    NamedWorkout(
                        name: thing.exercise.name,
                        workout: LiftWorkout(
                            id: thing.workout.text,
                            slots: [
                                LiftSlot(
                                    id: thing.slot.text, exerciseID: thing.exercise.id.text,
                                    trackID: thing.slot.text, target: RepTarget(5),
                                    scheme: .straight(sets: 3))
                            ]))
                })
        }
        let all = bench.map { ($0, things[0]) } + squat.map { ($0, things[1]) }
        for (done, thing) in all.sorted(by: { $0.0.ago > $1.0.ago }) {
            // Two lifts on one day don't overlap.
            var clock = time(done.ago).addingTimeInterval(thing.workout == things[0].workout ? 0 : 3_600)
            var lift: LiftSession!
            try store.write(now: clock) { writer in
                guard let book = try writer.reader.liftBook(gym: gym),
                    let plan = book.plan(thing.workout.text, on: day(done.ago).date)
                else { throw StoreError.refused("no invented lift") }
                lift = try writer.startLift(
                    plan, from: book, gym: gym, day: day(done.ago), tz: timeZone.identifier)
            }
            for set in lift.exercises[0].sets where set.role != .warmup {
                clock += 180
                try store.write(now: clock) {
                    lift = try $0.logSet(set.id, in: lift.id, reps: done.reps, weight: .kg(done.weight))
                }
            }
            try store.write(now: clock.addingTimeInterval(60)) { _ = try $0.finishLift(lift.id) }
        }
    }
}
