import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

extension Pair {
    /// The user has workouts, and chose a lift for the day of `time`. Works without the phone.
    fileprivate func liftDay(at time: Date) throws -> (LiftToday, Recommendation, Known) {
        let first = try #require(try today(at: time))
        if first.pick?.pick.kind != .lift, let pick = first.pick {
            try watch.store.write(now: time) {
                try $0.choose(Core::Choice(.lift), insteadOf: pick, first.known)
            }
        }
        let now = try #require(try today(at: time))
        let pick = try #require(now.pick)
        return (
            try #require(
                try watch.store.liftToday(
                    pick, now.known, wishes: watch.file.state.wishes(now.known), now: time)), pick, now.known
        )
    }

    /// Every set as planned, a minute apart. Returns the lift, finished.
    fileprivate func doLift(at time: Date) throws -> LiftSession {
        let (plan, pick, known) = try liftDay(at: time)
        var lift = try watch.store.startLift(plan, pick, known, now: time, in: zone).lift
        var clock = time
        while let set = lift.current {
            clock += 60
            try watch.store.write(now: clock) { lift = try $0.log(set, reps: set.goal, in: lift) }
        }
        try watch.store.write(now: clock + 8) { lift = try $0.finishLift(lift.id) }
        return lift
    }

    /// Described on the phone. The swelling makes it "worse". From 7 on it would be a stop.
    fileprivate func kneeHurts(at time: Date) throws -> Known {
        let knee = try phone.openKnee()
        let checked = try phone.known()
        let spot = try #require(checked.spots.first)
        let ask = try #require(spot.asks(checked, runStarted: nil, isLifting: true, now: now).first)
        #expect(ask.moment == .afterSession && ask.session == nil)
        var answers = CheckInAnswers()
        (answers.during, answers.thisMorning, answers.signs) = (4, 1, [.swelling])
        try phone.store.write(now: now) {
            try $0.saveCheckIn(answers, to: ask, issue: knee, config: checked.config, today: checked.today)
        }
        try sendDay(at: time)
        try send(phoneSide, to: watchSide, at: time)
        return try #require(try today(at: time)).known
    }

    fileprivate func withWorkouts() throws -> Pair {
        try phone.store.write(now: now) { try InventedLifts.save($0) }
        try sendDay()
        try send(phoneSide, to: watchSide, at: now)
        return self
    }
}

// MARK: The phone and the watch

@Test func liftsFromBeforeAnUpdateReachTheOtherDevice() async throws {
    let pair = try await Pair().withWorkouts()
    // As the version before lifts left it: connected, but not for lifts.
    let lifting: Set<Kind> = [.gym, .exercise, .routineVersion, .trackEvent, .liftEvent]
    let old = Exchange(
        pair.watch.store, file: pair.watch.file, sends: Exchange.kinds.subtracting(lifting))
    _ = try old.unsent()
    try pair.watch.file.update { $0.peerKinds = nil }
    let lift = try pair.doLift(at: now)
    #expect(try pair.phone.store.read { try $0.lift(lift.id) } == nil)

    // The first time the new version has something to send.
    try pair.send(pair.watchSide, to: pair.phoneSide, at: now)
    #expect(try pair.phone.store.read { try $0.lift(lift.id) } == lift)
    // Only once.
    #expect(try pair.watchSide.unsent().isEmpty)
}

@Test func twoLiftsWithoutThePhone() async throws {
    let pair = try await Pair().withWorkouts()
    let first = try pair.doLift(at: now)
    let later = now + 2 * 86_400
    let second = try pair.doLift(at: later)
    #expect(first.start.workoutName == "Lift A" && second.start.workoutName == "Lift B")

    // The one after that is A again, heavier.
    let (third, _, _) = try pair.liftDay(at: now + 5 * 86_400)
    #expect(third.name == "Lift A")
    let results = try pair.watch.store.read { try $0.results(of: first.id) }
    #expect(results.first { $0.exercise == first.exercises[1].id }?.track.weight == .lb(150))

    try pair.send(pair.watchSide, to: pair.phoneSide, at: later)
    let there = try pair.phone.store.read { try $0.lifts().map(\.id) }
    #expect(there == [first.id, second.id])
    #expect(try pair.phone.store.read { try $0.liftCount() } == 2)
    #expect(try Store.liftCount(inExport: pair.phone.store.export()) == 2)
    #expect(try pair.phone.store.read { try $0.lift(second.id) } == second)
}

@Test func aSwapForASoreSpotOnThePhoneHoldsOnTheWatch() async throws {
    let pair = try await Pair().withWorkouts()
    #expect(try pair.liftDay(at: now).0.lift.plan.exercises[0].exerciseID == InventedLifts.frontSquat.text)

    var wishes = LiftWishes(day: today)
    wishes.swapped = [InventedLifts.frontSquat.text]
    try pair.phone.file.update { $0.liftWishes = wishes }
    try pair.sendDay()
    let (watch, pick, _) = try pair.liftDay(at: now)
    #expect(watch.lift.plan.exercises[0].exerciseID == InventedLifts.legPress.text)
    let phone = try pair.phone.store.read {
        try $0.nextLift(Lifting($0), for: pick, wishes: wishes, now: now)
    }
    #expect(phone?.plan == watch.lift.plan)

    // Only for that day.
    let next = try pair.liftDay(at: now + 86_400).0
    #expect(next.lift.plan.exercises[0].exerciseID == InventedLifts.frontSquat.text)
}

// MARK: Without a pick

/// The past isn't in yet, so there is no pick. The user's own workouts are there all the same.
@Test func aLiftWithoutAPickIsSavedOnce() async throws {
    let pair = try await Pair(.nothing).withWorkouts()
    func plan(at time: Date) throws -> (own: OwnWorkouts, lift: LiftToday?, known: Known) {
        let today = try #require(try pair.today(at: time))
        let own = try #require(today.own)
        return (own, try pair.watch.store.liftToday(own, today.known, wishes: nil, now: time), today.known)
    }
    let (own, planned, known) = try plan(at: now)
    let lift = try #require(planned)
    #expect(!known.hasPlan && lift.canStart)
    #expect(
        try pair.phone.store.read {
            try $0.nextLift(Lifting($0), own, on: today, now: now)?.plan == lift.lift.plan
        }, "The phone shows the same one")

    var session = try pair.watch.store.startLift(lift, nil, known, now: now, in: zone).lift
    // A second tap on Start.
    #expect(throws: StoreError.self) {
        try pair.watch.store.startLift(lift, nil, known, now: now + 1, in: zone)
    }
    var clock = now
    while let set = session.current {
        clock += 60
        try pair.watch.store.write(now: clock) { session = try $0.log(set, reps: set.goal, in: session) }
        try pair.send(pair.watchSide, to: pair.phoneSide, at: clock)
    }
    let end = clock + 8
    try pair.watch.store.write(now: end) { session = try $0.finishLift(session.id) }

    func check(_ what: Comment) throws {
        for log in try [pair.phone.known(at: end).log, plan(at: end).known.log] {
            #expect(log[today]?.lifts == 1, what)
        }
        #expect(try pair.phone.store.read { try $0.lift(session.id)?.doneSets } == session.doneSets, what)
        // Done, so Start isn't there again.
        #expect(try plan(at: end).lift == nil && plan(at: end).own.liftNote != nil, what)
    }
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    try check("From the watch")
    try pair.sendDay(at: end)
    try check("The phone's day has it")
}

// MARK: Not losing a set

@Test func aCrashAfterAnyTapGoesOnWithEverySet() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    var time = now
    func isTheSameAfterACrash() throws {
        // What a new launch of the app does.
        let store = try Store(url: pair.watch.url, as: .watch)
        let found = try #require(try store.read { try $0.liveLift() })
        #expect(found == lift && found.current == lift.current && found.rested == lift.rested)
    }
    func tap(_ change: (Writer) throws -> LiftSession) throws {
        time += 30
        try pair.watch.store.write(now: time) { lift = try change($0) }
        try isTheSameAfterACrash()
    }
    try isTheSameAfterACrash()

    var taps = 0
    var hasUndone = false
    while let set = lift.current, taps < 60 {
        try tap { try $0.log(set, reps: set.goal, in: lift) }
        taps += 1
        guard set.role != .warmup else { continue }
        switch lift.doneSets {
        case 2 where !hasUndone:
            hasUndone = true
            // One rep fewer, then undo and again.
            try tap { try $0.log(set, reps: set.goal - 1, in: lift) }
            try tap { try $0.reopenSet(lift.lastLogged!, in: lift.id) }
            #expect(lift.current?.id == set.id)
        case 4: try tap { try $0.changeWeight(of: lift.current!.id, to: .lb(140), in: lift.id) }
        case 7:
            let exercise = lift.exercise(of: lift.current!.id)!
            try tap { try $0.skipExercise(exercise.id, in: lift.id) }
            let skipped = lift.exercises.first { $0.id == exercise.id }!
            try tap { try $0.explainSkip(of: skipped, in: lift.id, because: .time) }
            #expect(lift.exercises.first { $0.id == exercise.id }?.reason == .time)
        default: break
        }
    }
    #expect(taps > 15 && lift.doneSets == lift.plannedSets - 2)
}

/// The warm-up is done, everything planned is skipped, and then "One more set" four times. That is a lift, with its load
/// and its heavy legs. Without those sets there is nothing to keep.
@Test(arguments: [4, 0])
func aLiftWithOnlyAddedSetsIsKept(sets: Int) async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    var time = now
    func tap(_ change: (Writer) throws -> LiftSession) throws {
        time += 60
        try pair.watch.store.write(now: time) { lift = try change($0) }
    }
    let warmUp = try #require(lift.current)
    #expect(warmUp.role == .warmup)
    try tap { try $0.log(warmUp, reps: warmUp.goal, in: lift) }
    while let set = lift.current {
        try tap { try $0.skipExercise(#require(lift.exercise(of: set.id)).id, in: lift.id) }
    }
    for _ in 0..<sets {
        // "Nothing left to do" offers it for the exercise of the last set.
        let last = try #require(lift.lastLogged.flatMap { lift.exercise(of: $0.id) })
        #expect(known.mayAddSet(to: last) && last.plan.exercise.isLegs)
        try tap { try $0.addSet(to: last.id, in: lift.id) }
        let more = try #require(lift.current)
        #expect(more.isAdded && more.role != .warmup)
        try tap { try $0.log(more, reps: more.goal, in: lift) }
    }
    try tap { try $0.endLift(lift, now: time) }
    #expect(lift.state == (sets > 0 ? .finished : .discarded))
    #expect(try pair.watch.store.read { try $0.results(of: lift.id) }.allSatisfy { $0.outcome != .missed })

    // On the watch, and on the phone once it has it.
    try pair.send(pair.watchSide, to: pair.phoneSide, at: time)
    #expect(try pair.phone.store.read { try $0.lifts() }.map(\.allDoneSets) == (sets > 0 ? [sets] : []))
    for (device, log) in try [
        ("watch", #require(try pair.today(at: time)).known.log), ("phone", pair.phone.known(at: time).log),
    ] {
        let day = log[today]
        #expect(day?.lifts == (sets > 0 ? 1 : 0), "\(device)")
        #expect(day?.load == Double(15 * sets), "\(device)")
        #expect(day?.isTraining == (sets > 0) && day?.hasHeavyLegs == (sets > 0), "\(device)")
    }
}

/// Hours between two sets, a crash in between, and nobody taps Finish.
@Test func aLiftWithLongBreaksKeepsEverySetOnce() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    var time = now
    var logged: [RecordID] = []
    while let set = lift.current {
        time += logged.count == 6 ? 3 * 3_600 : 200
        #expect(!lift.isLeftOpen(at: time, in: zone))
        lift = try #require(try Store(url: pair.watch.url, as: .watch).read { try $0.liveLift() })
        try pair.watch.store.write(now: time) { lift = try $0.log(set, reps: set.goal, in: lift) }
        logged.append(set.id)
        try pair.send(pair.watchSide, to: pair.phoneSide, at: time)
    }
    #expect(lift.rests.values.filter { $0 > LiftSession.longRest } == [3 * 3_600])
    let last = lift.lastActivity
    let midnight = calendar.startOfDay(for: time) + 86_400
    #expect(!lift.isLeftOpen(at: midnight - 1, in: zone) && lift.isLeftOpen(at: midnight + 3_600, in: zone))

    // The phone may still wait for sets, so it is later. Then both end it, without knowing of each other.
    let morning = midnight + 7 * 3_600
    try pair.phone.store.endLiftsLeftOpen(now: last.date + 3 * 3_600, in: zone)
    #expect(try pair.phone.store.read { try $0.liveLift() } != nil)
    try pair.phone.store.endLiftsLeftOpen(now: morning, in: zone)
    try pair.watch.store.write(now: morning) { lift = try $0.endLift(lift, now: morning) }
    try pair.send(pair.watchSide, to: pair.phoneSide, at: morning)
    try pair.send(pair.phoneSide, to: pair.watchSide, at: morning)
    for store in [pair.phone.store, pair.watch.store] {
        let all = try store.read { try $0.lifts() }
        let there = try #require(try store.read { try $0.lift(lift.id) })
        #expect(all.count == 1 && there.state == .finished && there.endedAt == last)
        let done = there.exercises.flatMap(\.sets).filter { $0.state == .done }.map(\.id)
        #expect(done.count == logged.count && Set(done) == Set(logged))
    }

    // The breaks are no load.
    let quick = try await Pair().withWorkouts()
    try quick.send(quick.watchSide, to: quick.phoneSide, at: quick.doLift(at: now).lastActivity.date)
    let loads = try [pair, quick].map { try $0.phone.known(at: morning).log[today]?.load }
    #expect(loads[0] != nil && loads[0] == loads[1])
}

@Test func aLiftPastMidnightGoesOn() async throws {
    let pair = try await Pair().withWorkouts()
    let midnight = calendar.startOfDay(for: now) + 86_400
    let (plan, pick, known) = try pair.liftDay(at: midnight - 600)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: midnight - 600, in: zone).lift
    try pair.watch.store.write(now: midnight - 300) {
        lift = try $0.log(#require(lift.current), reps: 5, in: lift)
    }
    #expect(!lift.isLeftOpen(at: midnight + 1_200, in: zone))
    try pair.watch.store.write(now: midnight + 1_200) {
        lift = try $0.log(#require(lift.current), reps: 5, in: lift)
    }
    #expect(!lift.isLeftOpen(at: midnight + 8 * 3_600, in: zone))
}

@Test func onlyASetThatWasLoggedAtItsTimeHasARest() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    let sets = Array(lift.exercises[0].sets.map(\.id).prefix(5))
    func log(_ index: Int, at seconds: Double, reps: Int = 5) throws {
        try pair.watch.store.write(now: now + seconds) {
            lift = try $0.logSet(sets[index], in: lift.id, reps: reps)
        }
    }
    for (index, seconds) in [100.0, 290, 500].enumerated() { try log(index, at: seconds) }
    // A correction during the rest keeps the time of the set.
    try log(2, at: 560, reps: 4)
    #expect(lift.rests == [sets[1]: 190, sets[2]: 210])
    // Two that were logged together: nobody knows when the first of them was done.
    try log(3, at: 900)
    try log(4, at: 903)
    #expect(lift.rests == [sets[1]: 190, sets[2]: 210])

    // The second is taken back later, and then filled in again. The third rested after that one.
    let end = now + 5_000
    try pair.watch.store.write(now: end) {
        _ = try $0.finishLift(lift.id)
        let set = lift.exercises[0].sets[1]
        _ = try $0.reopenSet(set, in: lift.id)
        lift = try $0.logSet(set.id, in: lift.id, reps: 5)
    }
    #expect(lift.exercises[0].sets[1].state == .done && lift.rests.isEmpty)
}

@Test func theTapAfterARestIsOffUntilItIsTurnedOn() async throws {
    let pair = try await Pair().withWorkouts()
    // As before the update.
    #expect(pair.phone.file.state.tapsWhenRestIsOver == nil)
    #expect(try pair.days.day()?.tapsWhenRestIsOver == nil)
    let snapshot = try pair.phone.known().snapshot
    let on = try #require(try pair.phoneSide.day(snapshot, tapsWhenRestIsOver: true, now: now))
    #expect(try SentDay(on.data).tapsWhenRestIsOver == true)
    try pair.phoneSide.sent(on.sent)
    let off = try #require(try pair.phoneSide.day(snapshot, now: now), "Turning it off is news too")
    #expect(try SentDay(off.data).tapsWhenRestIsOver == nil)
}

@Test func theRestGrowsWhenRepsAreTakenOff() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    func log(_ set: LiftSession.Set, _ reps: Int) throws {
        try pair.watch.store.write(now: now + 60) { lift = try $0.log(set, reps: reps, in: lift) }
    }
    while let set = lift.current, set.role == .warmup { try log(set, set.goal) }
    let top = try #require(lift.current)
    try log(top, 5)
    #expect(lift.rested?.seconds == 180)
    try log(top, 3)
    #expect(lift.rested?.seconds == 300)
    #expect(lift.current?.weight == .lb(155), "Back-offs drop more after a bad miss")
    try log(top, 5)
    #expect(lift.rested?.seconds == 180)
}

@Test func aBouncedTapLogsNothing() {
    var taps = TapGuard()
    #expect(taps.allows(now))
    taps.note(now)
    #expect(!taps.allows(now + 0.3) && taps.allows(now + 0.7))
    // The clock was set back.
    #expect(taps.allows(now - 60))
}

@Test func helpIsNotAddedWeight() {
    let pullUp = LiftExercise(id: "x", equipment: .added, mainMuscles: [.back])
    #expect(pullUp.words(for: .lb(-20)) == "20 lb help" && pullUp.words(for: .lb(20)) == "+20 lb")
    #expect(pullUp.words(for: .lb(0)) == "Body weight")
}

// MARK: Health

/// Health on the watch. It can save something and then lose the answer, as in a crash.
private actor FakeLiftHealth: LiftHealth {
    private(set) var workouts: [(lift: UUID, id: UUID, start: Date, end: Date, version: Int)] = []
    private(set) var efforts: [UUID: Double] = [:]
    var isCrashing = false
    var isLocked = false
    var isRefusing = false

    func set(isCrashing: Bool = false, isLocked: Bool = false, isRefusing: Bool = false) {
        (self.isCrashing, self.isLocked, self.isRefusing) = (isCrashing, isLocked, isRefusing)
    }
    /// What Health does by itself when the watch shuts down during a lift.
    func saveByItself(lift: UUID, from start: Date, to end: Date) {
        workouts.append((lift, UUID(), start, end, 1))
    }
    func workouts(ofLift lift: UUID) throws -> [WorkoutOfLift] {
        if isLocked { throw CocoaError(.fileReadNoPermission) }
        return workouts.filter { $0.lift == lift }.map { .init(id: $0.id, end: $0.end, version: $0.version) }
    }
    func save(lift: UUID, from start: Date, to end: Date, version: Int) throws -> UUID {
        if isRefusing { throw CocoaError(.fileWriteNoPermission) }
        workouts.append((lift, UUID(), start, end, version))
        if isCrashing { throw CancellationError() }
        return workouts.last!.id
    }
    func delete(_ ids: [UUID]) { workouts.removeAll { ids.contains($0.id) } }
    func isRated(_ workout: UUID) -> Bool { efforts[workout] != nil }
    func rate(_ workout: UUID, effort: Double) { efforts[workout] = effort }
}

@Test func aLiftIsInHealthOnce() async throws {
    let pair = try await Pair().withWorkouts()
    let lift = try pair.doLift(at: now)
    let health = FakeLiftHealth()
    let saver = LiftsToHealth(pair.watch.store, health)
    func saved() throws -> LiftSession? { try pair.watch.store.read { try $0.lift(lift.id) } }

    // On a locked watch nobody can tell whether it is there, so nothing is saved yet.
    await health.set(isLocked: true)
    await #expect(throws: CocoaError.self) { try await saver.run(now: now) }
    #expect(await health.workouts.isEmpty)

    // The app stops right after Health took it.
    await health.set(isCrashing: true)
    await #expect(throws: CancellationError.self) { try await saver.run(now: now) }
    #expect(try saved()?.healthID == nil)
    await health.set()
    try await saver.run(now: now)
    try await saver.run(now: now)
    try await saver.save(lift, now: now)
    try await saver.rate(lift, effort: 7, now: now)

    let all = await health.workouts
    #expect(all.count == 1)
    #expect(all[0].start == lift.startedAt.date && all[0].end == lift.endedAt?.date)
    #expect(try saved()?.healthID == RecordID(all[0].id) && saved()?.effort == 7)
    #expect(await health.efforts == [all[0].id: 7])

    // The phone has the lift too, and leaves this to the watch.
    try pair.send(pair.watchSide, to: pair.phoneSide, at: now)
    let other = FakeLiftHealth()
    try await LiftsToHealth(pair.phone.store, other).run(now: now)
    #expect(await other.workouts.isEmpty)
}

@Test func aWorkoutThatEndsBeforeTheLastSetIsReplaced() async throws {
    let pair = try await Pair().withWorkouts()
    let lift = try pair.doLift(at: now)
    let id = try #require(UUID(uuidString: lift.id.text))
    let lastSet = try #require(lift.lastSet)
    let health = FakeLiftHealth()
    let saver = LiftsToHealth(pair.watch.store, health)
    await health.saveByItself(lift: id, from: now, to: now + 300)
    let short = await health.workouts[0].id

    // It stays until there is a better one.
    await health.set(isRefusing: true)
    await #expect(throws: CocoaError.self) { try await saver.run(now: now) }
    #expect(await health.workouts.map(\.id) == [short])
    await health.set()
    try await saver.run(now: now)
    let all = await health.workouts
    #expect(all.count == 1 && all[0].id != short && all[0].version == 2 && all[0].end == lift.endedAt?.date)

    // One with the last set in it stays, also when the lift ended later.
    let whole = WorkoutOfLift(id: UUID(), end: lastSet, version: 1)
    let early = WorkoutOfLift(id: UUID(), end: lastSet - 60, version: 2)
    #expect([early, whole].whole(lastSet: lastSet) == whole && [early].whole(lastSet: lastSet) == nil)
}

@Test func ourLiftCountsOnceWithAndWithoutHealth() async throws {
    let pair = try await Pair().withWorkouts()
    let lift = try pair.doLift(at: now)
    let end = try #require(lift.endedAt?.date) + 60
    func lifts(_ known: Known) -> Int { known.log[today]?.lifts ?? 0 }

    // From the finish on, before Health has it.
    let done = try #require(try pair.today(at: end))
    #expect(done.pick?.isDone == true && lifts(done.known) == 1)
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    #expect(try lifts(pair.phone.known(at: end)) == 1)

    // Then the phone reads its workout, and a copy that another app made of the same lift.
    let id = UUID()
    func workout(_ id: UUID, _ source: String, _ lift: UUID?) -> HealthWorkout {
        HealthWorkout(
            id: id, kind: .lift, start: now + 5, end: end - 60, timeZone: zone, source: source,
            isIndoor: true, liftID: lift)
    }
    var all = InventedHealth(.runner, now: now, calendar: calendar).all
    all += [
        workout(id, "com.example.app.watchkitapp", UUID(uuidString: lift.id.text)),
        workout(UUID(), "com.example.lifts", nil),
    ]
    try await pair.phone.read(FakeHealth(all), at: end)
    let known = try pair.phone.known(at: end)
    #expect(lifts(known) == 1)
    #expect(known.workouts.last?.id == RecordID(id) && known.liftsToAskAbout.isEmpty)
    // The watch still has only its own log of it.
    try pair.sendDay(at: end)
    #expect(try lifts(#require(try pair.today(at: end)).known) == 1)
}

// MARK: Sore spots

/// Before a lift the plan would make it lighter. This one has begun.
@Test func aSoreSpotDuringALiftAlsoRulesOutWhatLoadsItALittle() async throws {
    let pair = try await Pair().withWorkouts()
    var wishes = LiftWishes(day: today)
    wishes.workoutID = InventedLifts.liftB.text
    try pair.phone.file.update { $0.liftWishes = wishes }
    try pair.sendDay()
    let (plan, pick, known) = try pair.liftDay(at: now)
    let lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    #expect(lift.exercises[0].plan.exercise.areas[.knee] == .low)
    #expect(try pair.kneeHurts(at: now + 60).ruledOut(in: lift).map(\.plan.name) == ["Deadlift"])
}

@Test func whatWasMadeLighterForASoreSpotGoesOn() async throws {
    let pair = try await Pair().withWorkouts()
    var wishes = LiftWishes(day: today)
    wishes.workoutID = InventedLifts.liftB.text
    try pair.phone.file.update { $0.liftWishes = wishes }
    #expect(try pair.kneeHurts(at: now).spots.first?.status.limits.areas[.knee] == .avoid)
    let (plan, pick, known) = try pair.liftDay(at: now + 60)
    let lift = try pair.watch.store.startLift(plan, pick, known, now: now + 60, in: zone).lift
    #expect(lift.exercises.contains { $0.plan.name == "Deadlift" })
    #expect(known.ruledOut(in: lift).isEmpty)
}

@Test func oneMoreSetRestsLikeTheOthersAndIsNoPartOfThePlan() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    let first = lift.exercises[0].id
    let planned = lift.plannedSets
    while let set = lift.current, lift.exercise(of: set.id)?.id == first {
        try pair.watch.store.write(now: now + 60) { lift = try $0.log(set, reps: set.goal, in: lift) }
    }
    let last = try #require(lift.lastLogged)
    #expect(lift.rested == nil)
    try pair.watch.store.write(now: now + 65) { lift = try $0.addSet(to: first, in: lift.id) }
    let more = try #require(lift.current)
    #expect(more.isAdded && more.weight == last.weight && lift.plannedSets == planned)
    #expect(lift.rested == .init(start: now + 60, seconds: last.plan.restSeconds))
}

@Test func whatAVisitRulesOutLeavesTheLift() async throws {
    let pair = try await Pair().withWorkouts()
    let knee = try pair.phone.openKnee()
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    let (plan, pick, known) = try pair.liftDay(at: now)
    let lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    #expect(known.ruledOut(in: lift).isEmpty)

    // One picked from the list, and one that was typed before there was a list.
    let lifting = try pair.phone.store.read { try Lifting($0) }
    let bench = try #require(lifting.exercisesToSkip.first { $0.name == "Bench" })
    var visit = Store::Visit(
        issueID: knee, date: Day(today), seenBy: .physio, result: .okWithLimits, painAtVisit: 1)
    visit.limits = .init(avoid: [bench.id, "Calf raise"])
    let later = now + 60
    try pair.phone.store.write(now: later) { try $0.saveVisit(visit) }
    try pair.sendDay(at: later)
    try pair.send(pair.phoneSide, to: pair.watchSide, at: later)

    let (next, _, after) = try pair.liftDay(at: later)
    #expect(after.ruledOut(in: lift).map(\.plan.name) == ["Bench"])
    #expect(next.lift.plan.skipped.map(\.exerciseID) == [bench.id])
    // Nobody guesses what a typed name means, and it isn't lost either.
    #expect(next.lift.plan.exercises.contains { $0.exerciseID == InventedLifts.calfRaise.text })
    let avoid = after.spots[0].status.limits.avoidExercises
    #expect(lifting.skipped(avoid) == ["Bench"] && lifting.typed(avoid) == ["Calf raise"])
}

@Test func noSetIsAddedToWhatASoreSpotRulesOut() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    while let set = lift.current, lift.exercise(of: set.id)?.plan.name == "Front squat" {
        try pair.watch.store.write(now: now + 30) { lift = try $0.log(set, reps: set.goal, in: lift) }
    }
    // All of its sets are done, so there is nothing to stop anymore.
    #expect(!lift.exercises[0].isOpen && known.mayAddSet(to: lift.exercises[0]))
    let after = try pair.kneeHurts(at: now + 60)
    #expect(after.ruledOut(in: lift).isEmpty)
    #expect(!after.mayAddSet(to: lift.exercises[0]) && after.mayAddSet(to: lift.exercises[1]))
    // Undo opens it again, and then it is ruled out like the others.
    let last = try #require(lift.lastLogged)
    try pair.watch.store.write(now: now + 90) { lift = try $0.reopenSet(last, in: lift.id) }
    #expect(after.ruledOut(in: lift).map(\.plan.name) == ["Front squat"])
}

@Test func theWatchCanChooseTheOtherWorkoutUntilThePhoneAsksForSomethingElse() async throws {
    let pair = try await Pair().withWorkouts()
    let (first, _, known) = try pair.liftDay(at: now)
    #expect(first.name == "Lift A" && first.others.map(\.name) == ["Lift B"])
    try pair.watch.file.update { $0.choose(first.others[0].workout.id, known) }
    #expect(try pair.liftDay(at: now).0.name == "Lift B")

    var wishes = LiftWishes(day: today)
    wishes.minutes = 30
    try pair.phone.file.update { $0.liftWishes = wishes }
    try pair.sendDay(at: now + 60)
    let asked = try pair.liftDay(at: now + 60).0
    #expect(asked.name == "Lift A" && asked.lift.minutes == 30)
}

@Test func aLiftThatIsFinishedLateWasOverAtItsLastSet() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    // With sets left the user may only be waiting for a rack.
    #expect(lift.end(finishedAt: now + 15 * 60) == nil && lift.end(finishedAt: now + 3_600) == now)
    while let set = lift.current {
        try pair.watch.store.write(now: now + 60) { lift = try $0.log(set, reps: set.goal, in: lift) }
    }
    #expect(lift.end(finishedAt: now + 5 * 60) == nil && lift.end(finishedAt: now + 15 * 60) == now + 60)
}

@Test func painBetweenTwoExercisesIsAboutTheOneBefore() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    func hurts(_ isChangeover: Bool = false) -> String? {
        lift.exerciseThatHurts(current: lift.current, isChangeover: isChangeover)?.plan.name
    }
    #expect(hurts() == "Front squat")
    while let set = lift.current, lift.exercise(of: set.id)?.plan.name == "Front squat" {
        try pair.watch.store.write(now: now) { lift = try $0.log(set, reps: set.goal, in: lift) }
        #expect(hurts() == "Front squat")
    }
    // The bench is next, first on the changeover and then without a set.
    #expect(hurts(true) == "Front squat" && hurts() == "Front squat")
    let first = try #require(lift.current)
    try pair.watch.store.write(now: now) { lift = try $0.log(first, reps: first.goal, in: lift) }
    #expect(hurts() == "Bench")
}

@Test func aSoreSpotDuringALiftRulesOutWhatLoadsIt() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    let lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    #expect(known.ruledOut(in: lift).isEmpty)

    let after = try pair.kneeHurts(at: now + 60)
    #expect(after.ruledOut(in: lift).map(\.plan.name) == ["Front squat"])
    // It is no miss, and it isn't offered again.
    var going = lift
    try pair.watch.store.write(now: now + 90) {
        going = try $0.skipExercise(lift.exercises[0].id, in: lift.id, because: .pain)
    }
    #expect(after.ruledOut(in: going).isEmpty)
    let next = try #require(going.current)
    #expect(going.exercise(of: next.id)?.plan.name == "Bench")
    #expect(!going.exercises[0].isOpen && after.resumable(in: going).isEmpty)
    // The bench hasn't begun and the squat was stopped for pain already.
    #expect(going.exerciseThatHurts(current: next, isChangeover: false)?.plan.name == "Bench")
    // Stopped without a sore spot that rules it out, it can be taken up again.
    #expect(known.resumable(in: going).map(\.plan.name) == ["Front squat"])
    try pair.watch.store.write(now: now + 100) {
        going = try $0.resumeExercise(going.exercises[0], in: going.id)
    }
    #expect(going.current?.id == lift.current?.id && known.resumable(in: going).isEmpty)
}

// MARK: Beside the pick

/// One tap starts it, so what a sore spot, a possible blood clot or being sick rules out isn't there, with why.
@Test func theRunAndTheLiftBesideThePickKeepToTheStops() async throws {
    let pair = try await Pair().withWorkouts()
    func others(at time: Date) throws -> (OtherStarts, Recommendation, Known) {
        let day = try #require(try pair.today(at: time))
        let pick = try #require(day.pick)
        let others = try pair.watch.store.otherStarts(pick, day.known, runs: true, wishes: nil, now: time)
        return (others, pick, day.known)
    }

    // Each is today's workout once it is chosen, as the screen said.
    let first = try #require(try pair.today())
    try pair.watch.store.write(now: now) {
        try $0.choose(.notToday, insteadOf: #require(first.pick), first.known)
    }
    let (rest, pick, known) = try others(at: now)
    #expect(rest.run != nil && rest.lift?.lift?.name == "Lift A" && rest.whyNot.isEmpty)
    let run = try #require(rest.run)
    try pair.watch.store.write(now: now + 1) { try $0.choose(run.option.choice, insteadOf: pick, known) }
    let (withRun, chosen, _) = try others(at: now + 1)
    #expect(chosen.onScreen == run.onScreen && chosen.pick.kind == .easy)
    #expect(withRun.run == nil && withRun.lift != nil, "only the one that isn't the pick")

    // Sick, and well again.
    try pair.watch.store.write(now: now + 2) { try $0.saveFeel(.ill, on: Day(today)) }
    let sick = try others(at: now + 2).0
    #expect(sick.run == nil && sick.lift == nil && sick.whyNot.count == 1)
    try pair.watch.store.write(now: now + 3) {
        let reports = try $0.reader.openReports()
        try $0.takeBack(reports, because: .passed, undoMinutes: 60, today: Day(today))
        try $0.saveFeel(.fine, on: Day(today))
    }
    #expect(try others(at: now + 3).0.lift != nil)

    func open(_ area: BodyArea, _ sign: PainSign, at time: Date) throws {
        var draft = SpotDraft(area: area)
        (draft.side, draft.isNew, draft.signs) = (.left, true, [sign])
        let known = try pair.phone.known(at: time)
        try pair.phone.store.write(now: time) { _ = try $0.openSpot(draft, known) }
        try pair.sendDay(at: time)
        try pair.send(pair.phoneSide, to: pair.watchSide, at: time)
    }
    try open(.knee, .cantBearWeight, at: now + 60)
    let (stopped, _, _) = try others(at: now + 60)
    #expect(stopped.run == nil && !stopped.whyNot.isEmpty)

    try open(.calf, .clotSigns, at: now + 120)
    #expect(try others(at: now + 120).0 == OtherStarts())
}

/// The button on the phone. Each stop counts by itself, also with a pick from before it.
@Test func theButtonOnThePhoneKeepsToTheStops() async throws {
    let pair = try await Pair().withWorkouts()
    func lift(_ pick: Recommendation, at time: Date) throws -> NextLift? {
        try pair.phone.store.read { try $0.nextLift(Lifting($0), for: pick, now: time) }
    }
    func pick(_ choice: Core::Choice, at time: Date) throws -> Recommendation {
        try pair.phone.known(at: time).decide(choosing: choice)
    }
    let before = try pair.phone.known(at: now)
    let first = before.decide()
    let options = first.alternatives + first.somethingElse + (first.yourOwn ?? [])
    let run = try pick(#require(options.first { $0.choice.kind == .easy }).choice, at: now)
    let lifts =
        first.pick.kind == .lift
        ? first : try pick(#require(options.first { $0.choice.kind == .lift }).choice, at: now)
    let next = try #require(try lift(lifts, at: now))
    #expect(before.start(run, lift: nil) == .run && before.start(lifts, lift: next) == .lift)
    #expect(before.start(lifts, lift: nil) == nil, "no workouts in the app")
    #expect(before.start(before.decide(choosing: .notToday), lift: next) == nil)

    func after(_ time: Date, _ change: (Writer) throws -> Void) throws -> Known {
        try pair.phone.store.write(now: time, change)
        return try pair.phone.known(at: time)
    }
    func open(_ area: BodyArea, _ sign: PainSign, at time: Date) throws -> Known {
        var draft = SpotDraft(area: area)
        (draft.side, draft.isNew, draft.signs) = (.left, true, [sign])
        let known = try pair.phone.known(at: time)
        return try after(time) { _ = try $0.openSpot(draft, known) }
    }
    let sick = try after(now + 1) { try $0.saveFeel(.ill, on: Day(today)) }
    #expect(sick.start(run, lift: nil) == nil && sick.start(lifts, lift: next) == nil)
    let well = try after(now + 2) {
        try $0.takeBack($0.reader.openReports(), because: .passed, undoMinutes: 60, today: Day(today))
        try $0.saveFeel(.fine, on: Day(today))
    }
    #expect(well.start(run, lift: nil) == .run)

    let stopped = try open(.knee, .cantBearWeight, at: now + 60)
    #expect(stopped.start(run, lift: nil) == nil)
    let clot = try open(.calf, .clotSigns, at: now + 120)
    #expect(clot.start(run, lift: nil) == nil && clot.start(lifts, lift: next) == nil)
}

/// Nothing came of the tap, so the choice from before it is back. One that the user made since stays.
@Test func aTapThatStartsNothingIsTakenBack() async throws {
    let pair = try await Pair().withWorkouts()
    func day(_ time: Date) throws -> (Recommendation, Known) {
        let day = try #require(try pair.today(at: time))
        return (try #require(day.pick), day.known)
    }
    func tapRun(at time: Date) throws -> TappedStart {
        let (pick, known) = try day(time)
        let others = try pair.watch.store.otherStarts(pick, known, runs: true, wishes: nil, now: time)
        let run = try #require(others.run)
        var tapped: TappedStart?
        try pair.watch.store.write(now: time) { tapped = try $0.choose(run, insteadOf: pick, known) }
        return try #require(tapped)
    }
    func takeBack(_ tapped: TappedStart, at time: Date) throws -> Core::Choice? {
        // As after a restart in the middle of it.
        let saved = try JSONDecoder().decode(TappedStart.self, from: JSONEncoder().encode(tapped))
        let (pick, known) = try day(time)
        try pair.watch.store.write(now: time) { try $0.takeBack(saved, pick, known) }
        return try day(time).1.choice
    }
    let (first, before) = try day(now)
    try pair.watch.store.write(now: now) { try $0.choose(.notToday, insteadOf: first, before) }

    let tapped = try tapRun(at: now + 1)
    #expect(try day(now + 1).0.pick.kind == .easy)
    #expect(try takeBack(tapped, at: now + 2) == .notToday)

    // The same run again, but under Change today.
    let again = try tapRun(at: now + 3)
    let (pick, known) = try day(now + 3)
    let choice = try #require(known.choice)
    try pair.watch.store.write(now: now + 4) { try $0.choose(choice, insteadOf: pick, known) }
    #expect(try takeBack(again, at: now + 5) == choice)
}

/// Starting a recording ends the workout of another app, and the app can't ask whether there is one.
@Test func aRecordingIsNeverStartedOverAnotherApps() {
    typealias Try = RecordingTries.Moment
    func tries(_ failure: RecordingTries.Failure?, hasLeft: Bool = false, isRefused: Bool = false) -> [Try] {
        var tries = RecordingTries()
        if let failure { tries.failed(failure) }
        if hasLeft { tries.left() }
        return [.set, .front, .asked].filter { tries.mayTry($0, isRefused: isRefused) }
    }
    // The system ended ours, most likely for another one.
    #expect(tries(.ended).isEmpty && tries(.ended, hasLeft: true).isEmpty)
    // While the app stayed in front the user can't have started one. After that only they know.
    #expect(tries(.other) == [.set, .asked])
    #expect(tries(.other, hasLeft: true) == [.asked])
    // They were in Settings to allow it, or the watch was locked.
    #expect(tries(.refused, hasLeft: true, isRefused: true).isEmpty)
    #expect(tries(.refused, hasLeft: true) == [.set, .front, .asked])
    #expect(tries(.tooEarly, hasLeft: true) == [.set, .front, .asked])
    // After a long break the next set starts it.
    #expect(tries(nil, hasLeft: true) == [.set, .asked])
}

@Test func theRestAndItsReminderAreTheSameOnBoth() async throws {
    let pair = try await Pair().withWorkouts()
    func sync(at time: Date) throws {
        try pair.send(pair.watchSide, to: pair.phoneSide, at: time)
        try pair.phone.store.takeRestWishes(on: today, now: time)
        try pair.send(pair.phoneSide, to: pair.watchSide, at: time)
    }
    let stores = [pair.phone.store, pair.watch.store]
    #expect(try stores[0].read { try $0.restReminder(wasOn: false) } == nil)
    #expect(try stores[0].read { try $0.restReminder(wasOn: true) } == .tap)
    let counter = try stores[1].read { try $0.inputCounter() }

    // Said on the watch, whose clock is a minute ahead, and then on the phone.
    try pair.watch.store.write(now: now + 60) { try $0.save(RestReminder.sound, on: today, now: now + 60) }
    try sync(at: now)
    for store in stores { #expect(try store.read { try $0.restReminder(wasOn: false) } == .sound) }
    try pair.phone.store.write(now: now + 1) { try $0.save(RestReminder.off, on: today, now: now + 1) }
    try sync(at: now + 2)
    for store in stores { #expect(try store.read { try $0.restReminder(wasOn: true) } == .off) }

    // The rest too. Only the phone writes the exercise, and what it changed there meanwhile stays.
    let squat = InventedLifts.frontSquat
    try pair.watch.store.write(now: now + 60) { try $0.saveRest(240, of: squat, on: today, now: now + 60) }
    #expect(try stores[1].read { try $0.chosenRests() }[squat.text] == 240)
    var saved = try #require(try stores[0].read { try $0.find(SavedExercise.self, squat) }).body
    saved.change { $0.areas[.wrist] = .high }
    try stores[0].write(now: now + 3) { try $0.save(saved, id: squat) }
    try sync(at: now + 4)
    for store in stores {
        let rules = try #require(try store.read { try $0.find(SavedExercise.self, squat) }).body.rules
        #expect(rules.rest == 240 && rules.areas[.wrist] == .high)
    }
    try stores[0].write(now: now + 5) { try $0.saveRest(150, of: squat, on: today, now: now + 5) }
    try sync(at: now + 6)
    for store in stores { #expect(try store.read { try $0.chosenRests() }[squat.text] == 150) }
    #expect(try stores[1].read { try $0.inputCounter() } == counter, "No pick is made anew for it")
}

@Test func aRestHasOneReminder() {
    let rest = LiftSession.Break(start: now, seconds: 180)
    func alarm(
        _ sources: [RestAlarm.Source], isMeasuring: Bool, isInFront: Bool, late: Double = 0
    ) -> [RestAlarm.Way] {
        var alarm = RestAlarm()
        return sources.compactMap {
            alarm.remind(
                of: rest, from: $0, isMeasuring: isMeasuring, isInFront: isInFront, now: rest.end + late)
        }
    }
    let orders: [[RestAlarm.Source]] = [
        [.timer, .notification], [.notification, .timer], [.timer, .timer],
    ]
    for order in orders {
        #expect(alarm(order, isMeasuring: true, isInFront: false) == [.haptic])
        #expect(alarm(order, isMeasuring: false, isInFront: true) == [.haptic])
        #expect(alarm(order, isMeasuring: true, isInFront: true, late: 6).isEmpty)
    }
    // The app can play nothing now, so only the notification of the system is left.
    #expect(alarm(orders[0], isMeasuring: false, isInFront: false) == [.notification])
    #expect(alarm(orders[1], isMeasuring: false, isInFront: false) == [.notification])
    #expect(!RestAlarm().needsNotification(rest, isMeasuring: true, now: now))
    #expect(RestAlarm().needsNotification(rest, isMeasuring: false, now: now))
}

@Test func aRestChangedDuringTheLiftCountsAtOnce() async throws {
    let pair = try await Pair().withWorkouts()
    let (plan, pick, known) = try pair.liftDay(at: now)
    var lift = try pair.watch.store.startLift(plan, pick, known, now: now, in: zone).lift
    func log(_ reps: Int) throws {
        let set = try #require(lift.current)
        try pair.watch.store.write(now: now + 60) { lift = try $0.log(set, reps: reps, in: lift) }
    }
    while lift.current?.role == .warmup { try log(5) }
    try log(5)
    let id = try #require(lift.exercises.first).plan.exercise.id
    #expect(lift.rested([:])?.seconds == 180 && lift.rested([id: 240])?.seconds == 240)
    #expect(lift.rested([id: 240])?.start == lift.rested?.start)
    // After missed reps the longer one of the two.
    let last = try #require(lift.lastLogged)
    try pair.watch.store.write(now: now + 60) { lift = try $0.log(last, reps: 3, in: lift) }
    #expect(lift.rested([id: 240])?.seconds == 300 && lift.rested([id: 400])?.seconds == 400)
}
