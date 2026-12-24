import Core
import Foundation
import Testing

@testable import Store

private let today = day("2026-03-02")

/// A phone and a watch with the same gym, two exercises and two workouts, all invented. A has squats
/// with a top set and two back-offs, and three sets of rows. B has only rows.
private struct Home {
    let folder: TestFolder
    let phone: Store
    let watch: Store
    let gym = id(31)
    let squat = id(1)
    let row = id(2)
    let a = id(21)
    let b = id(22)

    init() throws {
        folder = try TestFolder()
        phone = try folder.store("phone")
        watch = try folder.store("watch", as: .watch)
        try phone.write(now: at("01T08:00")) { writer in
            let gear = Gym(
                unit: .lb, bar: 45_000,
                plates: [45_000, 25_000, 10_000, 5_000, 2_500].map { .init($0, pairs: 4) })
            try writer.save(SavedGym(name: "Garage", gear: gear), id: gym)
            try writer.save(
                SavedExercise(
                    name: "Squat", LiftExercise(id: "", equipment: .barbell, mainMuscles: [.quads])),
                id: squat)
            try writer.save(
                SavedExercise(name: "Row", LiftExercise(id: "", equipment: .barbell, mainMuscles: [.back])),
                id: row)
            let saved = try writer.saveRoutine([
                workout(
                    "A", a,
                    [
                        slot(51, squat, .topAndBackoff(backoffs: 2, reps: RepTarget(8))), slot(52, row),
                    ]),
                workout("B", b, [slot(53, row)]),
            ])
            try writer.setWeight(.lb(185), track: saved.track(51))
            try writer.setWeight(.lb(95), track: saved.track(52))
        }
        try watch.merge(phone.read { try $0.records() })
    }

    func workout(_ name: String, _ id: RecordID, _ slots: [LiftSlot]) -> NamedWorkout {
        NamedWorkout(name: name, workout: LiftWorkout(id: id.text, slots: slots))
    }

    func slot(
        _ number: Int, _ exercise: RecordID, _ scheme: SetScheme = .straight(sets: 3), reps: Int = 5
    ) -> LiftSlot {
        LiftSlot(
            id: id(number).text, exerciseID: exercise.text, trackID: "", target: RepTarget(reps),
            scheme: scheme)
    }

    func start(
        _ workout: RecordID? = nil, on store: Store, _ time: String = "02T07:00", planned: RecordID? = nil
    ) throws -> LiftSession {
        try store.make(time) { writer in
            let on = day("2026-03-\(time.prefix(2))")
            let book = try #require(try writer.reader.liftBook(gym: gym))
            let plan = try #require(book.plan((workout ?? a).text, on: on.date))
            return try writer.startLift(
                plan, from: book, gym: gym, plannedSession: planned, day: on, tz: "UTC")
        }
    }

    /// Does what is left of a lift as planned, and finishes it.
    @discardableResult
    func complete(_ lift: LiftSession, on store: Store, _ time: String) throws -> LiftSession {
        try store.make(time) { writer in
            var lift = lift
            while let set = lift.current {
                lift = try writer.logSet(set.id, in: lift.id, reps: set.plan.reps)
            }
            return try writer.finishLift(lift.id)
        }
    }

    /// Brings both up to date and checks that they agree on everything.
    func sync() throws {
        let fromPhone = try phone.read { try $0.records() }
        try phone.merge(try watch.read { try $0.records() })
        try watch.merge(fromPhone)
        #expect(try phone.export() == watch.export())
        #expect(try derived(phone) == derived(watch))
    }

    func weight(_ slot: Int, on store: Store) throws -> Weight? {
        try store.read { reader in
            try reader.track(reader.workouts().track(slot))?.weight
        }
    }
}

extension [NamedWorkout] {
    fileprivate func track(_ slot: Int) -> RecordID {
        RecordID(flatMap(\.workout.slots).first { $0.id == id(slot).text }!.trackID)!
    }
}

extension LiftSession {
    fileprivate var all: [LiftSession.Set] { exercises.flatMap(\.sets) }
    fileprivate func sets(_ role: SetRole, _ exercise: Int = 0) -> [LiftSession.Set] {
        exercises[exercise].sets.filter { $0.role == role }
    }
    fileprivate var done: [LiftSession.Set] { all.filter { $0.state == .done } }
}

// MARK: One result

/// A week of lifting by two devices that hear from each other only now and then, by chance.
private func events(seed: Int, in home: Home) throws -> [Record] {
    var random = SeededRandom(seed)
    for (number, time) in ["02T07", "04T07", "06T07"].enumerated() {
        let first = random.chance(0.5) ? home.phone : home.watch
        var lift = try home.start([home.a, home.b][number % 2], on: first, "\(time):00")
        try home.sync()
        for minute in 10..<30 {
            let store = random.chance(0.5) ? home.phone : home.watch
            lift = try store.make("\(time):\(minute)") { writer in
                lift = try writer.reader.lift(lift.id)!
                guard lift.state != .discarded else { return try writer.keepLift(lift.id) }
                let set = lift.all.randomElement(using: &random)!
                let exercise = lift.exercises.randomElement(using: &random)!
                switch Int.random(in: 0..<14, using: &random) {
                case 0..<6:
                    return try writer.logSet(set.id, in: lift.id, reps: .random(in: 2...9, using: &random))
                case 6: return try writer.reopenSet(set, in: lift.id)
                case 7: return try writer.skipExercise(exercise.id, in: lift.id, because: .tired)
                case 8: return try writer.resumeExercise(exercise.id, in: lift.id)
                case 9: return try writer.dropSets([set.id], in: lift.id, because: .time)
                case 10: return try writer.addSet(to: exercise.id, in: lift.id)
                case 11: return try writer.finishLift(lift.id)
                case 12: return try writer.discardLift(lift)
                default:
                    guard set.state == .open else { return lift }
                    return try writer.changeWeight(of: set.id, to: .lb(150), in: lift.id)
                }
            }
            if random.chance(0.2) { try home.sync() }
        }
        try home.sync()
        lift = try home.phone.make("\(time):35") { writer in
            let now = try writer.reader.lift(lift.id)!
            return now.state == .discarded ? try writer.keepLift(now.id) : now
        }
        try home.complete(lift, on: home.phone, "\(time):40")
        try home.sync()
    }
    return try home.phone.read { try $0.records() }
}

@Test(arguments: 0..<6) func theSameEventsInAnyOrderOrTwiceGiveOneResult(seed: Int) throws {
    let home = try Home()
    let records = try events(seed: seed, in: home)
    let expected = try derived(home.phone)
    var random = SeededRandom(seed + 100)
    for round in 0..<3 {
        let store = try home.folder.store("other-\(round)")
        var left = records.shuffled(using: &random)
        if round > 0 { left += records.shuffled(using: &random) }
        while !left.isEmpty {
            let count = min(left.count, .random(in: 1...40, using: &random))
            try store.merge(Array(left.prefix(count)))
            left.removeFirst(count)
        }
        #expect(try derived(store) == expected)
        #expect(try store.export() == home.phone.export())
    }
}

// MARK: Nothing is lost

@Test func stoppingAfterAnyEventLosesNothing() throws {
    let home = try Home()
    let url = home.folder.file("watch")
    var lift = try home.start(on: home.watch)
    let started = lift
    /// Closes the app and opens it again, and expects the lift as it was.
    func restart() throws {
        let store = try Store(url: url, as: .watch)
        let after = try store.read { try $0.liveLift() }
        #expect(after == lift)
        #expect(after?.current == lift.current && after?.rest == lift.rest)
        #expect(try store.read { try $0.records() } == home.watch.read { try $0.records() })
    }
    try restart()
    let squats = lift.exercises[0].id
    let rows = lift.exercises[1].id
    let steps: [(Writer, LiftSession) throws -> LiftSession] = [
        { try $0.logSet($1.current!.id, in: $1.id, reps: 5) },
        { try $0.changeWeight(of: $1.sets(.top)[0].id, to: .lb(195), in: $1.id) },
        { try $0.logSet($1.sets(.top)[0].id, in: $1.id, reps: 5, effort: 8) },
        { try $0.logSet($1.current!.id, in: $1.id, reps: 7) },
        { try $0.logSet($1.lastLogged!.id, in: $1.id, reps: 8) },
        { try $0.reopenSet($1.lastLogged!, in: $1.id) },
        { try $0.saveNote("Left shoe was loose", on: squats, in: $1.id) },
        { try $0.skipExercise(squats, in: $1.id, because: .time) },
        { try $0.resumeExercise(squats, in: $1.id) },
        { try $0.addSet(to: rows, in: $1.id) },
        { try $0.dropSets([$1.sets(.work, 1)[0].id], in: $1.id) },
        { try $0.skipExercise(rows, in: $1.id) },
        { try $0.resumeExercise(rows, in: $1.id) },
        { try $0.finishLift($1.id) },
        { try $0.resumeLift($1.id) },
        { try $0.logSet($1.current!.id, in: $1.id, reps: 5) },
    ]
    for (number, step) in steps.enumerated() {
        lift = try home.watch.make("02T07:\(10 + number)") { try step($0, lift) }
        if lift.state == .live { try restart() }
    }
    #expect(lift.id == started.id && lift.done.count == 3)
    #expect(lift.exercises[0].note == "Left shoe was loose")
}

@Test func aCrashKeepsEverySetThatWasLogged() async throws {
    let home = try Home()
    let lift = try home.start(on: home.watch)
    let path = home.folder.file("watch").path
    // Dies in the middle of the second write, and right after the first.
    await #expect(processExitsWith: .signal(SIGKILL)) { [path = path as String] in
        let store = try Store(url: URL(filePath: path), as: .watch)
        let lift = try store.read { try $0.liveLift()! }
        let next = try store.make("02T07:05") { try $0.logSet(lift.current!.id, in: lift.id, reps: 5) }
        try store.write(now: at("02T07:06")) {
            try $0.logSet(next.current!.id, in: lift.id, reps: 5)
            die()
        }
    }
    let after = try #require(try Store(url: home.folder.file("watch"), as: .watch).read { try $0.liveLift() })
    #expect(after.done.map(\.id) == [lift.all[0].id])
    #expect(after.current?.id == lift.all[1].id)
}

@Test func aLoggedSetIsNeverHidden() throws {
    // Whatever else happens at the same time on the other device, a set that was logged and not taken
    // back is there, with its reps and weight.
    let others: [(Writer, LiftSession) throws -> LiftSession] = [
        { try $0.skipExercise($1.exercises[0].id, in: $1.id, because: .pain) },
        { try $0.dropSets($1.exercises[0].sets.map(\.id), in: $1.id, because: .tired) },
        { try $0.finishLift($1.id) },
        { try $0.discardLift($1) },
        { try $0.changeWeight(of: $1.sets(.top)[0].id, to: .lb(135), in: $1.id) },
        { try $0.reopenSet($1.sets(.top)[0], in: $1.id) },
        { writer, lift in
            // Logged there too, and taken back.
            let logged = try writer.logSet(lift.sets(.top)[0].id, in: lift.id, reps: 1)
            return try writer.reopenSet(logged.sets(.top)[0], in: lift.id)
        },
    ]
    for (number, other) in others.enumerated() {
        for watchIsFirst in [true, false] {
            let home = try Home()
            let lift = try home.start(on: home.phone)
            try home.sync()
            let top = lift.sets(.top)[0].id
            func log() throws {
                _ = try home.watch.make("02T07:10") {
                    try $0.logSet(top, in: lift.id, reps: 4, weight: .lb(190))
                }
            }
            if watchIsFirst { try log() }
            // More than one event, so that its counter is higher than the watch's.
            _ = try home.phone.make("02T07:10") { writer in
                let noted = try writer.saveNote("Rainy", in: lift.id)
                return try other(writer, noted)
            }
            if !watchIsFirst { try log() }
            try home.sync()
            let after = try #require(try home.phone.read { try $0.lift(lift.id) })
            #expect(after.state != .discarded, "\(number)")
            #expect(after.done.map(\.id) == [top] && !after.exercises[0].isSkipped, "\(number)")
            #expect(after.done.first?.result?.reps == 4 && after.done.first?.weight == .lb(190), "\(number)")
        }
    }
}

// MARK: The phone and the watch disagree. One test for each row of the table in architecture.md.

@Test func bothLogOrEditTheSameSet() throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    try home.sync()
    let set = lift.sets(.top)[0].id
    _ = try home.phone.make("02T07:10") { try $0.logSet(set, in: lift.id, reps: 5) }
    // Its clock is behind, but it knew more, because it logged and then edited.
    _ = try home.watch.make("02T07:01") {
        _ = try $0.logSet(set, in: lift.id, reps: 4)
        return try $0.logSet(set, in: lift.id, reps: 3)
    }
    try home.sync()
    let after = try #require(try home.watch.read { try $0.lift(lift.id) })
    #expect(after.done.count == 1 && after.done[0].result?.reps == 3)
    #expect(after.all.count == lift.all.count)
    let events = try home.watch.read { try $0.saved(LiftEvent.self) }
    #expect(events.count == 4)  // The start and all three.
}

@Test func oneChangesTheWeightWhileTheOtherLogs() throws {
    let home = try Home()
    let lift = try home.start(home.b, on: home.phone)
    try home.sync()
    let sets = lift.sets(.work).map(\.id)
    _ = try home.phone.make("02T07:10") { try $0.changeWeight(of: sets[0], to: .lb(105), in: lift.id) }
    _ = try home.watch.make("02T07:10") { try $0.logSet(sets[0], in: lift.id, reps: 5) }
    try home.sync()
    let after = try #require(try home.watch.read { try $0.lift(lift.id) })
    #expect(after.sets(.work).map(\.weight) == [.lb(95), .lb(105), .lb(105)])
}

@Test func oneSkipsAnExerciseWhileTheOtherLogsASetInIt() throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    try home.sync()
    _ = try home.watch.make("02T07:10") { try $0.logSet(lift.sets(.top)[0].id, in: lift.id, reps: 5) }
    let skipped = try home.phone.make("02T07:11") { try $0.skipExercise(lift.exercises[0].id, in: lift.id) }
    #expect(skipped.exercises[0].isSkipped)
    try home.sync()
    let after = try #require(try home.phone.read { try $0.lift(lift.id) })
    #expect(!after.exercises[0].isSkipped && after.done.count == 1)
}

@Test func oneFinishesAndThenALateSetArrives() throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    try home.sync()
    _ = try home.watch.make("02T07:20") { try $0.logSet(lift.sets(.top)[0].id, in: lift.id, reps: 5) }
    _ = try home.phone.make("02T07:15") { try $0.finishLift(lift.id) }
    try home.sync()
    let after = try #require(try home.phone.read { try $0.lift(lift.id) })
    #expect(after.state == .finished && after.done.count == 1)
    #expect(after.endedAt == moment("02T07:20"))
    // It counts for the next weight too.
    #expect(try home.weight(51, on: home.phone) == .lb(190))
}

@Test func oneDiscardsWhileTheOtherHasNewerSets() throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    try home.sync()
    let set = lift.sets(.top)[0].id
    _ = try home.phone.make("02T07:10") { try $0.discardLift(lift) }
    #expect(try home.phone.read { try $0.liveLift() } == nil)
    _ = try home.watch.make("02T07:11") { try $0.logSet(set, in: lift.id, reps: 5) }
    try home.sync()
    let asked = try #require(try home.phone.read { try $0.liveLift() })
    #expect(asked.asksAboutDiscard && asked.done.count == 1)
    // Either answer ends the question.
    let kept = try home.phone.make("02T07:20") { try $0.keepLift(lift.id) }
    #expect(kept.state == .live && !kept.asksAboutDiscard)
    let gone = try home.watch.make("02T07:20") { try $0.discardLift(asked) }
    #expect(gone.state == .discarded)
}

@Test func bothStartTheSamePlannedLiftWhileApart() throws {
    // Only one has sets, so the other goes away.
    let home = try Home()
    let onPhone = try home.start(on: home.phone, planned: id(99))
    let onWatch = try home.start(on: home.watch, "02T07:02", planned: id(99))
    _ = try home.watch.make("02T07:10") { try $0.logSet(onWatch.current!.id, in: onWatch.id, reps: 5) }
    try home.sync()
    #expect(try home.phone.read { try $0.liveLift() }?.id == onWatch.id)
    #expect(try home.phone.read { try $0.lifts() }.map(\.id) == [onWatch.id])
    #expect(try home.phone.read { try $0.liftsToMerge() }.isEmpty)

    // The phone logs too, so now there are sets in both. The offer keeps all of them.
    _ = try home.phone.make("02T07:12") { writer in
        let set = onPhone.sets(.top)[0].id
        _ = try writer.logSet(set, in: onPhone.id, reps: 4, weight: .lb(175))
        return try writer.saveNote("On the phone", in: onPhone.id)
    }
    try home.sync()
    #expect(try home.watch.read { try $0.lifts() }.count == 2)
    let offer = try #require(try home.watch.read { try $0.liftsToMerge() }.first)
    #expect(offer.first.id == onPhone.id && offer.second.id == onWatch.id)
    // Said yes on both.
    for store in [home.phone, home.watch] {
        _ = try store.make("02T07:20") { try $0.mergeLift(offer.second, into: offer.first) }
    }
    try home.sync()
    #expect(try home.phone.read { try $0.liftsToMerge() }.isEmpty)
    #expect(try home.phone.read { try $0.lifts() }.map(\.id) == [onPhone.id])
    let after = try #require(try home.phone.read { try $0.liveLift() })
    #expect(after.done.count == 2 && after.note == "On the phone")
    #expect(Set(after.done.map(\.loggedAt)) == [moment("02T07:10"), moment("02T07:12")])
}

// MARK: Logging

@Test func theWatchLogsALiftOneTapAtATime() throws {
    let home = try Home()
    var lift = try home.start(on: home.watch)
    #expect(throws: StoreError.self) { try home.start(home.b, on: home.watch) }
    var minute = 10
    func tap(_ reps: Int, _ weight: Weight? = nil) throws {
        minute += 1
        let set = try #require(lift.current).id
        lift = try home.watch.make("02T07:\(minute)") {
            try $0.logSet(set, in: lift.id, reps: reps, weight: weight)
        }
        // The same tap again changes nothing.
        let events = try home.watch.read { try $0.records() }.count
        let again = try home.watch.make("02T07:\(minute)") { try $0.logSet(set, in: lift.id, reps: reps) }
        #expect(try again == lift && home.watch.read { try $0.records() }.count == events)
    }
    let warmUps = lift.sets(.warmup).count
    #expect(warmUps > 1)
    try tap(5)
    #expect(lift.rest == nil)  // None between warm-ups.
    for _ in 1..<warmUps { try tap(3) }
    #expect(lift.rest != nil && lift.current?.role == .top)

    // L4: the back-off sets follow the top set that was really lifted.
    #expect(lift.sets(.backoff).map(\.weight) == [.lb(165), .lb(165)])
    try tap(5, .lb(195))
    #expect(lift.sets(.backoff).map(\.weight) == [.lb(175), .lb(175)])
    #expect(lift.rest?.startedAt == moment("02T07:\(minute)"))
    try tap(8)
    try tap(8)
    #expect(lift.rest == nil)  // None after the last set of an exercise.
    #expect(lift.exercises[1].sets.contains { $0.id == lift.current?.id })
    let done = try home.complete(lift, on: home.watch, "02T08:00")
    #expect(done.doneSets == done.plannedSets && done.current == nil)
    #expect(try home.weight(51, on: home.watch) == .lb(200))
    #expect(try home.weight(52, on: home.watch) == .lb(100))
    let results = try home.watch.read { try $0.results(of: lift.id) }
    #expect(results.map(\.outcome) == [.success, .success])
    #expect(try home.watch.read { try $0.pastLifts() }.map(\.doneSets) == [6])
    #expect(try home.watch.read { try $0.history(of: home.row) }.map(\.sets.count) == [3])

    // Without the phone, the watch knows which workout is next.
    let next = try home.watch.read { reader in
        try reader.liftBook(gym: reader.usualGym()!)?.nextWorkout(
            after: reader.pastLifts(), on: day("2026-03-04").date)
    }
    #expect(next?.workoutID == home.b.text)
}

// MARK: Tracks

@Test func anEditedOldLiftCountsFromThere() throws {
    let home = try Home()
    let first = try home.complete(home.start(home.b, on: home.phone), on: home.phone, "02T07:30")
    let second = try home.complete(home.start(home.b, on: home.phone, "04T07:00"), on: home.phone, "04T07:30")
    #expect(second.sets(.work)[0].plan.weight == .lb(100))
    #expect(try home.weight(53, on: home.phone) == .lb(105))
    try home.sync()

    // The first one was a miss after all. The plan of the second stays what it was.
    let last = first.sets(.work)[2]
    let edited = try home.phone.make("05T07:00") { try $0.logSet(last.id, in: first.id, reps: 3) }
    #expect(edited.endedAt == first.endedAt)
    #expect(try home.phone.read { try $0.results(of: first.id) }.map(\.outcome) == [.missed])
    #expect(try home.phone.read { try $0.results(of: first.id) }.first?.track.weight == .lb(95))
    #expect(try home.phone.read { try $0.lift(second.id) } == second)
    #expect(try home.weight(53, on: home.phone) == .lb(105))

    // A weight that the user picked stays, whatever is edited before it.
    let track = try home.phone.read { try $0.workouts().track(53) }
    try home.phone.write(now: at("05T08:00")) { try $0.setWeight(.lb(135), track: track) }
    _ = try home.phone.make("05T09:00") { try $0.discardLift(second) }
    #expect(try home.weight(53, on: home.phone) == .lb(135))
    #expect(try home.phone.read { try $0.pastLifts() }.count == 1)
    try home.sync()
}

@Test func aRoutineIsNeverEditedAndItsWeightsGoOn() throws {
    let home = try Home()
    let before = try home.phone.read { try $0.workouts() }
    #expect(before.track(52) == before.track(53))
    let lift = try home.complete(home.start(home.b, on: home.phone), on: home.phone, "02T07:30")

    // Other reps in B, so it gets its own weight and goes on from the same one.
    var changed = before
    changed[1].workout.slots[0].target = RepTarget(10)
    let split = try home.phone.make("03T07:00") { try $0.saveRoutine(changed) }
    #expect(split.track(52) == before.track(52) && split.track(53) != before.track(53))
    #expect(try home.weight(53, on: home.phone) == .lb(100))
    try home.phone.write(now: at("03T07:01")) { try $0.setWeight(.lb(70), track: split.track(53)) }
    #expect(try home.weight(52, on: home.phone) == .lb(100))

    // Back together: the user says which weight stays.
    changed[1].workout.slots[0].target = RepTarget(5)
    let choices = try home.phone.read { try $0.trackChoices(for: changed) }
    #expect(choices.map { Set($0.tracks.values.map(\.weight)) } == [[.lb(100), .lb(70)]])
    #expect(throws: StoreError.self) { try home.phone.make("03T07:02") { try $0.saveRoutine(changed) } }
    let joined = try home.phone.make("03T07:03") { try $0.saveRoutine(changed, keeping: [split.track(53)]) }
    #expect(joined.track(52) == split.track(53) && joined.track(53) == split.track(53))

    // The same again is no new version, and the lift still has the plan it had.
    _ = try home.phone.make("03T07:04") { try $0.saveRoutine(joined) }
    #expect(try home.phone.read { try $0.all(RoutineVersion.self) }.map(\.body.number) == [1, 2, 3])
    #expect(try home.phone.read { try $0.lift(lift.id) } == lift)
    try home.sync()
}

// MARK: Export and import

@Test func anExportHasEveryLift() throws {
    let home = try Home()
    let old = try home.complete(home.start(on: home.phone), on: home.phone, "02T08:00")
    let live = try home.start(home.b, on: home.phone, "04T07:00")
    let next = try home.phone.make("04T07:05") { try $0.logSet(live.sets(.work)[0].id, in: live.id, reps: 5) }

    let store = try home.folder.store("new")
    try store.importFile(home.phone.export())
    #expect(try store.export() == home.phone.export())
    #expect(try derived(store) == derived(home.phone))
    #expect(try store.read { try $0.lift(old.id) } == old)
    #expect(try store.read { try $0.liveLift() } == next)
    let book = try home.phone.read { try $0.liftBook(gym: home.gym) }
    #expect(try store.read { try $0.liftBook(gym: home.gym) } == book)
    #expect(try store.importFile(home.phone.export()).added == 0)
}
