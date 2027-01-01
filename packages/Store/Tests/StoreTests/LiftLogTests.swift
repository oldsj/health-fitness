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

    /// What the apps say once both starts of a lift are here.
    func join(on store: Store) throws {
        let lifts = try store.read { try $0.recentLifts(since: at("01T00:00")) }
        _ = try store.write(now: at("02T07:20")) { try $0.join(lifts) }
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
                case 7:
                    let reason: LiftEvent.Reason = random.chance(0.5) ? .tired : .pain
                    return try writer.skipExercise(exercise.id, in: lift.id, because: reason)
                case 8: return try writer.resumeExercise(exercise, in: lift.id)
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
        { try $0.resumeExercise($1.exercises[0], in: $1.id) },
        { try $0.addSet(to: rows, in: $1.id) },
        { try $0.dropSets([$1.sets(.work, 1)[0].id], in: $1.id) },
        { try $0.skipExercise(rows, in: $1.id) },
        { try $0.resumeExercise($1.exercises[1], in: $1.id) },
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

@Test(arguments: [true, false]) func oneStopsForPainWhileTheOtherLogs(phoneIsFirst: Bool) throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    try home.sync()
    // More than one event, so that one of the two has the higher counter.
    _ = try home.phone.make("02T07:10") { writer in
        if !phoneIsFirst { try writer.saveNote("Rainy", in: lift.id) }
        return try writer.skipExercise(lift.exercises[0].id, in: lift.id, because: .pain)
    }
    _ = try home.watch.make("02T07:10") { writer in
        if phoneIsFirst { try writer.saveNote("Rainy", in: lift.id) }
        return try writer.logSet(lift.sets(.top)[0].id, in: lift.id, reps: 5)
    }
    try home.sync()
    let after = try #require(try home.watch.read { try $0.liveLift() })
    #expect(after.done.count == 1 && after.exercises[0].reason == .pain)
    // It goes on with the rows, and the squats keep their weight.
    #expect(after.exercise(of: after.current!.id)?.id == lift.exercises[1].id)
    try home.complete(after, on: home.watch, "02T07:20")
    #expect(try home.watch.read { try $0.results(of: lift.id) }.map(\.outcome) == [.held, .success])
    #expect(try home.weight(51, on: home.watch) == .lb(185))
}

/// Out of reach, the watch stops an exercise for pain. The phone skips the same one, or stops it, and takes it up again, not
/// having heard of that. Nobody takes back a stop that they didn't know of.
@Test(arguments: [true, false], [true, false])
func aStopForPainOutlivesAResumeThatHadNotHeardOfIt(hasDoneSet: Bool, watchIsFirst: Bool) throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    if hasDoneSet {
        _ = try home.phone.make("02T07:05") { try $0.logSet(lift.sets(.top)[0].id, in: lift.id, reps: 5) }
    }
    try home.sync()
    let squats = lift.exercises[0].id
    func wait(_ writer: Writer, _ isNeeded: Bool) throws {
        // More events of its own, so that its counter is higher than the other one's.
        guard isNeeded else { return }
        for note in ["Rainy", "Dry", "Rainy again"] { try writer.saveNote(note, in: lift.id) }
    }
    _ = try home.watch.make("02T07:10") { writer in
        try wait(writer, !watchIsFirst)
        return try writer.skipExercise(squats, in: lift.id, because: .pain)
    }
    for (time, reason) in [("02T07:10", nil), ("02T07:11", LiftEvent.Reason.pain)] {
        let resumed = try home.phone.make(time) { writer in
            try wait(writer, watchIsFirst)
            let skipped = try writer.skipExercise(squats, in: lift.id, because: reason)
            return try writer.resumeExercise(skipped.exercises[0], in: lift.id)
        }
        #expect(resumed.exercises[0].reason == nil && resumed.exercise(of: resumed.current!.id)?.id == squats)
    }
    // It hears of the stop while it still shows its own skip.
    let shown = try home.phone.make("02T07:12") { try $0.skipExercise(squats, in: lift.id) }.exercises[0]
    try home.sync()
    _ = try home.phone.make("02T07:13") { writer in
        _ = try writer.resumeExercise(shown, in: lift.id)
        // A set that it still shows as open.
        return try writer.reopenSet(lift.sets(.backoff)[0], in: lift.id)
    }
    try home.sync()
    for store in [home.phone, home.watch] {
        let after = try #require(try store.read { try $0.liveLift() })
        #expect(after.exercises[0].reason == .pain)
        #expect(after.exercise(of: after.current!.id)?.id == lift.exercises[1].id)
    }
    // And then the sets are done all the same. The weight doesn't go up.
    _ = try home.phone.make("02T07:20") { writer in
        for set in lift.exercises[0].sets where !hasDoneSet || set.role != .top {
            try writer.logSet(set.id, in: lift.id, reps: set.plan.reps)
        }
        return try writer.finishLift(lift.id)
    }
    try home.sync()
    for store in [home.phone, home.watch] {
        #expect(try store.read { try $0.results(of: lift.id) }.first?.outcome == .held)
        #expect(try home.weight(51, on: store) == .lb(185))
    }
    // Whoever knows of it can take it back, on either device.
    let resumed = try home.phone.make("02T07:30") { writer in
        try writer.resumeExercise(writer.find(lift.id).exercises[0], in: lift.id)
    }
    #expect(resumed.exercises[0].reason == nil)
    try home.sync()
    #expect(try home.weight(51, on: home.watch) == .lb(190))
}

/// From a version that couldn't say which stops it had heard of. It reads as it did then.
@Test func aResumeWithoutAListEndsEveryStop() throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    let old: [LiftEvent.What] = [
        .exerciseSkipped(lift.exercises[0].id, .pain), .exerciseResumed(lift.exercises[0].id),
        .setsDropped([lift.exercises[1].sets[0].id], .pain),
        .setReopened(lift.exercises[1].sets[0].id, undoes: []),
    ]
    let after = try home.phone.make("02T07:05") { writer in
        for (index, event) in old.enumerated() {
            try writer.put(LiftEvent(sessionID: lift.id, counter: index + 2, event), id: .new())
        }
        try writer.settleLifts()
        return try writer.find(lift.id)
    }
    #expect(after.exercises.allSatisfy { $0.reason == nil && !$0.isSkipped })
    #expect(after.all.allSatisfy { $0.state == .open })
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

@Test func aSetIsSavedAfterTheOtherDiscarded() throws {
    // The discard arrived, but the set was still on the watch's screen.
    let home = try Home()
    let lift = try home.start(on: home.phone)
    try home.sync()
    _ = try home.phone.make("02T07:10") { try $0.discardLift(lift) }
    try home.sync()
    let logged = try home.watch.make("02T07:11") {
        try $0.logSet(lift.sets(.top)[0].id, in: lift.id, reps: 5)
    }
    #expect(logged.asksAboutDiscard && logged.done.map(\.loggedAt) == [moment("02T07:11")])
    try home.sync()
    #expect(try home.phone.read { try $0.liveLift() } == logged)
}

@Test func bothStartTheSamePlannedLiftWhileApart() throws {
    // Only one has sets, so the other goes away.
    let home = try Home()
    let onPhone = try home.start(on: home.phone, planned: id(99))
    let onWatch = try home.start(on: home.watch, "02T07:02", planned: id(99))
    _ = try home.watch.make("02T07:10") { try $0.logSet(onWatch.sets(.top)[0].id, in: onWatch.id, reps: 5) }
    try home.sync()
    #expect(try home.phone.read { try $0.liveLift() }?.id == onWatch.id)
    #expect(try home.phone.read { try $0.lifts() }.map(\.id) == [onWatch.id])

    // The phone logs too, so now there are sets in both. Nobody has said yet that they are one.
    _ = try home.phone.make("02T07:12") { writer in
        let set = onPhone.sets(.top)[0].id
        _ = try writer.logSet(set, in: onPhone.id, reps: 4, weight: .lb(175))
        return try writer.saveNote("On the phone", in: onPhone.id)
    }
    try home.sync()
    #expect(try home.watch.read { try $0.lifts() }.count == 2)
    // Both devices say it, which is the same as once.
    for store in [home.phone, home.watch] { try home.join(on: store) }
    try home.sync()
    #expect(try home.phone.read { try $0.lifts() }.map(\.id) == [onPhone.id])
    let after = try #require(try home.phone.read { try $0.liveLift() })
    #expect(try home.watch.read { try $0.lift(onWatch.id) } == after)
    #expect(after.starts.map(\.id) == [onPhone.id, onWatch.id] && after.note == "On the phone")
    #expect(after.sets(.top)[0].logs.count == 2 && after.done.count == 1)
    let twice = try #require(after.unsure.first)
    #expect([twice.first.at, twice.second.at] == ["02T07:10", "02T07:12"].map(moment))
}

/// Both started B while apart, and each has a set. The watch's start is the first.
private func twoStarts(_ home: Home) throws -> (first: LiftSession, second: LiftSession) {
    let first = try home.start(home.b, on: home.watch)
    let second = try home.start(home.b, on: home.phone, "02T07:01")
    return (
        try home.watch.make("02T07:05") { try $0.logSet(first.sets(.work)[0].id, in: first.id, reps: 5) },
        try home.phone.make("02T07:06") { try $0.logSet(second.sets(.work)[0].id, in: second.id, reps: 1) }
    )
}

/// The other start goes on while this device says that they are one.
@Test(arguments: [true, false]) func joiningHidesNoSet(isKnown: Bool) throws {
    let home = try Home()
    let (first, second) = try twoStarts(home)
    try home.sync()
    _ = try home.watch.make("02T07:08") { try $0.logSet(first.sets(.work)[1].id, in: first.id, reps: 4) }
    if isKnown { try home.sync() }
    try home.join(on: home.phone)
    try home.sync()
    let twice = try #require(try home.watch.read { try $0.lift(second.id) })
    #expect(twice.done.map(\.result?.reps) == [5, 4] || twice.done.map(\.result?.reps) == [1, 4])

    // The user did both.
    _ = try home.watch.make("02T07:09") { writer in
        let pair = try #require(twice.unsure.first)
        return try writer.settle(pair.first, pair.second, areOne: false, in: twice)
    }
    // A correction of it stays with it, also by its ID in the other start.
    let two = try #require(try home.watch.read { try $0.lift(first.id) })
    let moved = try #require(two.done.first { $0.result?.reps == 1 })
    _ = try home.watch.make("02T07:10") { try $0.logSet(moved.id, in: second.id, reps: 2) }
    try home.sync()
    let after = try #require(try home.phone.read { try $0.lift(first.id) })
    #expect(after.done.map(\.result?.reps) == [5, 4, 2] && after.unsure.isEmpty)
    #expect(after.done.map(\.loggedAt) == ["02T07:05", "02T07:08", "02T07:06"].map(moment))

    // Taken back, it leaves the plan as it was.
    let undone = try home.watch.make("02T07:12") { try $0.reopenSet(after.done[2], in: after.id) }
    #expect(undone.done.count == 2 && undone.sets(.work).map(\.id) == first.sets(.work).map(\.id))
}

/// The phone doesn't know yet that its lift is one with the watch's. What it does and undoes in its own still counts.
@Test func oneStartGoesOnWithoutKnowingOfTheOther() throws {
    let home = try Home()
    let (first, second) = try twoStarts(home)
    try home.watch.merge(try home.phone.read { try $0.records() })
    try home.join(on: home.watch)
    _ = try home.watch.make("02T07:08") { writer in
        let lift = try #require(try writer.reader.lift(first.id))
        let pair = try #require(lift.unsure.first)
        return try writer.settle(pair.first, pair.second, areOne: true, in: lift)
    }
    let sets = second.sets(.work)
    let more = try home.phone.make("02T07:09") { writer in
        _ = try writer.logSet(sets[0].id, in: second.id, reps: 3)
        _ = try writer.logSet(sets[1].id, in: second.id, reps: 5)
        return try writer.logSet(sets[2].id, in: second.id, reps: 5)
    }
    try home.sync()
    let after = try #require(try home.watch.read { try $0.lift(first.id) })
    #expect(after.done.map(\.result?.reps) == [3, 5, 5] && after.unsure.isEmpty)
    #expect(after.sets(.work).map(\.id) == first.sets(.work).map(\.id))
    // Taken back as it was shown before they were one.
    _ = try home.phone.make("02T07:10") { try $0.reopenSet(more.lastLogged!, in: second.id) }
    try home.sync()
    #expect(try home.watch.read { try $0.lift(first.id) }?.done.map(\.result?.reps) == [3, 5])
}

/// One device had another plan for it. All exercises are there, those of the first start before the rest.
@Test(arguments: [true, false]) func joiningTwoPlansThatDiffer(longIsFirst: Bool) throws {
    let home = try Home()
    let (early, late) = longIsFirst ? (home.phone, home.watch) : (home.watch, home.phone)
    let first = try home.start(longIsFirst ? home.a : home.b, on: early, planned: id(99))
    let second = try home.start(longIsFirst ? home.b : home.a, on: late, "02T07:01", planned: id(99))
    let (long, short) = longIsFirst ? (first, second) : (second, first)
    let (onLong, onShort) = longIsFirst ? (early, late) : (late, early)
    // Three sets of squats on one, and then the rows on the other.
    _ = try onLong.make("02T07:10") { writer in
        var lift = long
        for set in long.sets(.top) + long.sets(.backoff) {
            lift = try writer.logSet(set.id, in: long.id, reps: set.plan.reps)
        }
        return lift
    }
    _ = try onShort.make("02T07:20") { writer in
        _ = try writer.logSet(short.sets(.work)[0].id, in: short.id, reps: 5)
        return try writer.logSet(short.sets(.work)[1].id, in: short.id, reps: 5)
    }
    try home.sync()
    try home.join(on: home.phone)
    try home.sync()
    let after = try #require(try home.watch.read { try $0.liveLift() })
    #expect(after.id == first.id && after.unsure.isEmpty && after.done.count == 5)
    #expect(
        after.exercises.map(\.plan.exercise.id)
            == (longIsFirst ? [home.squat, home.row] : [home.row, home.squat]).map(\.text))
    #expect(try home.phone.read { try $0.lifts() }.count == 1)
    // Each exercise is judged once, with all of its sets.
    let set = try #require(after.exercises.first { $0.plan.exercise.id == home.row.text }?.openSets.last)
    _ = try home.watch.make("02T07:30") { writer in
        _ = try writer.logSet(set.id, in: after.id, reps: 5)
        return try writer.finishLift(after.id)
    }
    #expect(try home.weight(51, on: home.watch) == .lb(190))
    #expect(try home.weight(52, on: home.watch) == .lb(100))
}

@Test func joiningKeepsTheEndPainAndTheWorkoutInHealth() throws {
    let home = try Home()
    let first = try home.start(on: home.phone)
    let second = try home.start(on: home.watch, "02T07:01")
    _ = try home.phone.make("02T07:05") { try $0.logSet(first.all[0].id, in: first.id, reps: 5) }
    _ = try home.watch.make("02T07:06") { writer in
        _ = try writer.logSet(second.sets(.top)[0].id, in: second.id, reps: 5)
        _ = try writer.skipExercise(second.exercises[0].id, in: second.id, because: .pain)
        _ = try writer.finishLift(second.id)
        return try writer.editLift(second.id, healthID: id(900))
    }
    // This phone hasn't heard of any of it, and says that the exercise goes on.
    _ = try home.phone.make("02T07:07") { writer in
        let skipped = try writer.skipExercise(first.exercises[0].id, in: first.id, because: .pain)
        return try writer.resumeExercise(skipped.exercises[0], in: first.id)
    }
    try home.sync()
    try home.join(on: home.phone)
    let after = try #require(try home.phone.read { try $0.lift(first.id) })
    #expect(after.state == .finished && after.endedAt == moment("02T07:06") && after.healthID == id(900))
    #expect(after.exercises[0].reason == .pain)
    #expect(try home.weight(51, on: home.phone) == .lb(185))
    #expect(try home.phone.read { try $0.liveLift() } == nil)
    // Now it knows, so it can take both back.
    let again = try home.phone.make("02T07:20") { writer in
        let lift = try writer.resumeLift(second.id)
        return try writer.resumeExercise(lift.exercises[0], in: second.id)
    }
    #expect(again.state == .live && again.exercises[0].reason == nil)
}

/// The watch logged a set and took a rep off. The phone, out of reach and with more events of its own, logs it as planned.
@Test func aCorrectionIsNotLostToAPlainTapOnTheOther() throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    try home.sync()
    let set = lift.sets(.top)[0].id
    _ = try home.watch.make("02T07:10") {
        _ = try $0.logSet(set, in: lift.id, reps: 5)
        return try $0.logSet(set, in: lift.id, reps: 3)
    }
    _ = try home.phone.make("02T07:10") { writer in
        for warmUp in lift.sets(.warmup) { _ = try writer.logSet(warmUp.id, in: lift.id, reps: 5) }
        return try writer.logSet(set, in: lift.id, reps: 5)
    }
    try home.sync()
    for store in [home.phone, home.watch] {
        #expect(try store.read { try $0.lift(lift.id) }?.sets(.top)[0].result?.reps == 3)
    }
}

/// The phone corrected a set that the watch took back, not knowing of that. Then the user did it again.
@Test func aCorrectionDoesNotOutliveItsSet() throws {
    let home = try Home()
    let lift = try home.start(home.b, on: home.watch)
    let set = lift.sets(.work)[0].id
    let logged = try home.watch.make("02T07:10") { try $0.logSet(set, in: lift.id, reps: 5) }
    try home.sync()
    _ = try home.phone.make("02T07:11") { try $0.logSet(set, in: lift.id, reps: 2) }
    _ = try home.watch.make("02T07:12") { try $0.reopenSet(logged.lastLogged!, in: lift.id) }
    _ = try home.watch.make("02T07:14") { try $0.logSet(set, in: lift.id, reps: 5) }
    try home.sync()
    #expect(try home.phone.read { try $0.lift(lift.id) }?.done.map(\.result?.reps) == [5])
}

/// The phone still showed the first set when the user did the second. It counts once until they say so.
@Test(arguments: [true, false]) func aSetLoggedTwiceIsAskedAbout(areOne: Bool) throws {
    let home = try Home()
    let lift = try home.start(home.b, on: home.watch)
    try home.sync()
    let set = lift.sets(.work)[0].id
    _ = try home.watch.make("02T07:10") { try $0.logSet(set, in: lift.id, reps: 5) }
    _ = try home.phone.make("02T07:11") { try $0.logSet(set, in: lift.id, reps: 4) }
    try home.sync()
    let before = try #require(try home.phone.read { try $0.lift(lift.id) })
    #expect(before.done.count == 1)
    let pair = try #require(before.unsure.first)
    // Answered on both, not knowing of each other, is the same as once.
    for store in [home.phone, home.watch] {
        let after = try store.make("02T07:20") {
            try $0.settle(pair.first, pair.second, areOne: areOne, in: before)
        }
        #expect(after.done.count == (areOne ? 1 : 2) && after.unsure.isEmpty)
    }
    try home.sync()
    let after = try #require(try home.watch.read { try $0.lift(lift.id) })
    #expect(after.done.map(\.result?.reps) == (areOne ? before.done.map(\.result?.reps) : [5, 4]))
    #expect(areOne || after.done.map(\.loggedAt) == ["02T07:10", "02T07:11"].map(moment))
    // The last answer counts, and what the user said counts more than the clocks.
    let other = try home.phone.make("02T07:21") { writer in
        let lift = try writer.settle(pair.first, pair.second, areOne: !areOne, in: after)
        return try writer.settle(pair.first, pair.second, areOne: areOne, isByClock: true, in: lift)
    }
    #expect(other.done.count == (areOne ? 2 : 1))
}

/// Every set of the exercise is done, and one more was. It isn't part of the plan.
@Test func oneSetMoreThanPlannedHasTheSameIDOnBoth() throws {
    let home = try Home()
    let lift = try home.start(home.b, on: home.watch)
    try home.sync()
    let sets = lift.sets(.work)
    for (minute, set) in zip(10..., sets) {
        _ = try home.watch.make("02T07:\(minute)") { try $0.logSet(set.id, in: lift.id, reps: 5) }
    }
    _ = try home.phone.make("02T07:14") { try $0.logSet(sets[0].id, in: lift.id, reps: 4) }
    try home.sync()
    let pair = try #require(try home.phone.read { try $0.lift(lift.id) }?.unsure.first)
    for store in [home.phone, home.watch] {
        _ = try store.make("02T07:20") { try $0.settle(pair.first, pair.second, areOne: false, in: lift) }
    }
    try home.sync()
    let more = try #require(try home.phone.read { try $0.lift(lift.id) }?.done.last)
    #expect(more.isAdded && more.result?.reps == 4)
    _ = try home.phone.make("02T07:21") { try $0.logSet(more.id, in: lift.id, reps: 6) }
    try home.sync()
    let after = try home.watch.make("02T07:22") { try $0.finishLift(lift.id) }
    #expect(after.done.map(\.result?.reps) == [5, 5, 5, 6])
    #expect(after.plannedSets == 3 && after.doneSets == 3)
    try home.sync()
    #expect(try home.weight(53, on: home.phone) == .lb(100))
    // It was the first set after all, and then the correction is of that one.
    _ = try home.phone.make("02T07:23") { try $0.settle(pair.first, pair.second, areOne: true, in: lift) }
    try home.sync()
    for store in [home.phone, home.watch] {
        #expect(try store.read { try $0.lift(lift.id) }?.done.map(\.result?.reps) == [6, 5, 5])
    }
}

/// The watch had heard of the top set and showed the next one, when it was tapped for the same set as well.
@Test func oneSetLoggedAsTwoIsTheFirst() throws {
    let home = try Home()
    let lift = try home.start(on: home.phone)
    let (top, lighter) = (lift.sets(.top)[0], lift.sets(.backoff)[0])
    _ = try home.phone.make("02T07:10") { try $0.logSet(top.id, in: lift.id, reps: 4) }
    try home.sync()
    _ = try home.watch.make("02T07:11") { try $0.logSet(lighter.id, in: lift.id, reps: 8) }
    try home.sync()
    let before = try #require(try home.phone.read { try $0.lift(lift.id) })
    #expect(before.done.map(\.id) == [top.id, lighter.id] && before.unsure.isEmpty)
    _ = try home.watch.make("02T07:12") {
        try $0.settle(before.logged[0], before.logged[1], areOne: true, in: before)
    }
    try home.sync()
    // With its own weight and reps, and its rest.
    let after = try #require(try home.phone.read { try $0.lift(lift.id) })
    #expect(after.done.map(\.id) == [top.id] && after.done[0].result?.reps == 4)
    #expect(after.done[0].weight == before.done[0].weight && after.done[0].weight != lighter.weight)
    #expect(after.current?.id == lighter.id && after.rest != nil)
    // The next one is still to come.
    let more = try home.watch.make("02T07:15") { try $0.logSet(lighter.id, in: lift.id, reps: 7) }
    #expect(more.done.map(\.id) == [top.id, lighter.id] && more.done.map(\.result?.reps) == [4, 7])
    // Taken back, and then the one set as well.
    let undone = try home.watch.make("02T07:16") { writer in
        try writer.reopenSet(try writer.reopenSet(more.done[1], in: lift.id).done[0], in: lift.id)
    }
    #expect(undone.done.isEmpty)
}

/// Out of reach, the phone shows the second set and the watch still the first. The user does one set and taps on both.
@Test func oneSetTappedOnBothIsOneWhileTheyShowDifferentOnes() throws {
    let home = try Home()
    let lift = try home.start(home.b, on: home.phone)
    try home.sync()
    let sets = lift.sets(.work)
    _ = try home.phone.make("02T07:10") { try $0.logSet(sets[0].id, in: lift.id, reps: 4) }
    _ = try home.phone.make("02T07:14") { try $0.logSet(sets[1].id, in: lift.id, reps: 5) }
    _ = try home.watch.make("02T07:14") { try $0.logSet(sets[0].id, in: lift.id, reps: 5) }
    _ = try home.watch.make("02T07:18") { try $0.logSet(sets[1].id, in: lift.id, reps: 3) }
    try home.sync()
    let before = try #require(try home.phone.read { try $0.lift(lift.id) })
    let same = before.logged.filter { $0.at == moment("02T07:14") }
    _ = try home.watch.make("02T07:15") {
        try $0.settle(same[0], same[1], areOne: true, isByClock: true, in: before)
    }
    try home.sync()
    let after = try #require(try home.phone.read { try $0.lift(lift.id) })
    // The watch was one behind, so its second set is the third.
    #expect(after.done.map(\.id) == sets.map(\.id) && after.done.map(\.result?.reps) == [4, 5, 3])
    #expect(after.unsure.isEmpty)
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

@Test func painHoldsTheWeightUntilTheExerciseIsResumed() throws {
    let ways: [(Writer, LiftSession) throws -> LiftSession] = [
        { writer, lift in  // After a set was left out for another reason.
            let tired = try writer.dropSets([lift.sets(.backoff)[0].id], in: lift.id, because: .tired)
            return try writer.skipExercise(tired.exercises[0].id, in: lift.id, because: .pain)
        },
        { writer, lift in  // After the last set.
            for set in lift.exercises[0].sets { try writer.logSet(set.id, in: lift.id, reps: set.plan.reps) }
            return try writer.skipExercise(lift.exercises[0].id, in: lift.id, because: .pain)
        },
        { writer, lift in  // And then the sets were done all the same.
            try writer.skipExercise(lift.exercises[0].id, in: lift.id, because: .pain)
            for set in lift.sets(.backoff) { try writer.logSet(set.id, in: lift.id, reps: 8) }
            return try writer.reader.lift(lift.id)!
        },
    ]
    for (number, way) in ways.enumerated() {
        let home = try Home()
        let lift = try home.start(on: home.watch)
        let stopped = try home.watch.make("02T07:10") { writer in
            try way(writer, writer.logSet(lift.sets(.top)[0].id, in: lift.id, reps: 5))
        }
        #expect(stopped.exercises[0].reason == .pain, "\(number)")
        #expect(stopped.exercise(of: stopped.current!.id)?.id == lift.exercises[1].id, "\(number)")
        _ = try home.watch.make("02T07:20") { try $0.finishLift(lift.id) }
        #expect(try home.watch.read { try $0.results(of: lift.id) }.first?.outcome == .held, "\(number)")
        #expect(try home.weight(51, on: home.watch) == .lb(185), "\(number)")

        let resumed = try home.watch.make("02T07:30") {
            try $0.resumeExercise(stopped.exercises[0], in: lift.id)
        }
        #expect(resumed.exercises[0].reason == nil, "\(number)")
        #expect(try home.weight(51, on: home.watch) == .lb(190), "\(number)")
    }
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

@Test func aLaterLiftIsJudgedByItsOwnPlan() throws {
    let home = try Home()
    // Rows of 8 to 12 in A, and of 5 in B, each with its own weight.
    try home.phone.write(now: at("01T09:00")) { writer in
        var workouts = try writer.reader.workouts()
        workouts[0].workout.slots[1].target = RepTarget(8, to: 12)
        try writer.saveRoutine(workouts)
    }
    /// Does the rows of a lift, and finishes it.
    func lift(_ workout: RecordID, _ reps: [Int], _ day: String) throws -> LiftSession {
        let lift = try home.start(workout, on: home.phone, "\(day)T07:00")
        return try home.phone.make("\(day)T07:30") { writer in
            for (set, reps) in zip(lift.all.filter { $0.role == .work }, reps) {
                try writer.logSet(set.id, in: lift.id, reps: reps)
            }
            return try writer.finishLift(lift.id)
        }
    }
    func correct(_ lift: LiftSession, _ reps: Int) throws {
        let last = lift.all.last { $0.role == .work }!.id
        _ = try home.phone.make("09T07:00") { try $0.logSet(last, in: lift.id, reps: reps) }
    }
    // Two misses at 95. The first one was a success after all, but the second still was at 95.
    let missed = try lift(home.b, [5, 5, 4], "02")
    _ = try lift(home.b, [5, 5, 3], "04")
    try correct(missed, 5)
    #expect(try home.weight(53, on: home.phone) == .lb(95))
    // All reps, and then fewer at 100. One less in the first doesn't undo what was lifted since.
    let made = try lift(home.a, [12, 12, 12], "05")
    _ = try lift(home.a, [8, 8, 8], "07")
    try correct(made, 11)
    #expect(try home.weight(52, on: home.phone) == .lb(100))
}

@Test func aCorrectedStartMovesTheDay() throws {
    let home = try Home()
    let lift = try home.complete(home.start(on: home.phone), on: home.phone, "02T07:30")
    let moved = try home.phone.make("03T07:00") { try $0.editLift(lift.id, startedAt: at("01T22:00")) }
    #expect(moved.day == day("2026-03-01") && moved.start.day == day("2026-03-02"))
    #expect(try home.phone.read { try $0.pastLifts() }.map(\.date) == [day("2026-03-01").date])
    #expect(try home.phone.read { try $0.history(of: home.row) }.map(\.day) == [day("2026-03-01").date])
}

@Test func aCopiedWeightDoesNotDependOnChance() throws {
    // All in one write, so all at one time, and then only random IDs could tell the order.
    for _ in 0..<8 {
        let home = try Home()
        try home.phone.write(now: at("03T07:00")) { writer in
            var workouts = try writer.reader.workouts()
            try writer.setWeight(.lb(135), track: workouts.track(52))
            workouts[1].workout.slots[0].target = RepTarget(10)
            let split = try writer.saveRoutine(workouts)
            try writer.setWeight(.lb(115), track: split.track(52))
        }
        #expect(try home.weight(53, on: home.phone) == .lb(135))
        #expect(try home.weight(52, on: home.phone) == .lb(115))
    }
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
