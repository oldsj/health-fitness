import Core
import Foundation
import Store
import Testing

@testable import AppLogic

extension Phone {
    fileprivate func lifting() throws -> Lifting { try store.read { try Lifting($0) } }

    func start(_ unit: WeightUnit = .kg) throws -> Lifting {
        try store.write(now: now) { try $0.startWithTwoWorkouts(Lifting($0.reader), unit: unit) }
        return try lifting()
    }

    /// A day on which the user picked a lift.
    func liftDay(_ change: (inout Recommendation) -> Void = { _ in }) throws -> Recommendation {
        var pick = try known().decide(choosing: Core::Choice(.lift))
        pick.limits.lift = .normal
        pick.limits.maxMinutes = nil
        pick.pick.lift?.mode = .normal
        pick.tomorrow.main = pick.week.days.first { !$0.main.kind.isHardRun }?.main ?? pick.pick
        pick.tomorrow.second = nil
        change(&pick)
        return pick
    }

    func next(_ pick: Recommendation, _ wishes: LiftWishes? = nil, at time: Date = now) throws
        -> NextLift?
    { try store.read { try $0.nextLift(Lifting($0), for: pick, wishes: wishes, now: time) } }
}

@Test func theSimpleRoutineCanBeLoadedAndTakesTurns() throws {
    let phone = try Phone()
    let lifting = try phone.start()
    #expect(lifting.workouts.map(\.name) == ["A", "B"])
    #expect(lifting.book?.workouts.allSatisfy { $0.slots.count == 3 } == true)

    let first = try #require(try phone.next(phone.liftDay()))
    #expect(lifting.workoutName(first.plan.workoutID) == "A")
    #expect(first.plan.exercises.allSatisfy { $0.reason == .findStart })
    #expect(first.plan.skipped.isEmpty)

    let done = try first.start(in: phone, at: now.addingTimeInterval(60))
    #expect(done.state == .finished)
    // Two days on, so that no muscle is tired.
    let later = now.addingTimeInterval(3 * 86_400)
    let second = try #require(try phone.next(phone.liftDay(), at: later))
    #expect(lifting.workoutName(second.plan.workoutID) == "B")
    var wishes = LiftWishes(day: today)
    wishes.workoutID = first.plan.workoutID
    let again = try #require(try phone.next(phone.liftDay(), wishes, at: later))
    #expect(again.isChosen && again.plan.workoutID == first.plan.workoutID)
    #expect(again.plan.exercises[0].sets[0].weight == .kg(40))
    #expect(again.plan.exercises[0].last != nil)
}

/// "Only what's needed": 6 sets with the weights of last time, and nothing moves them. All sets count for the load,
/// however long the lift took.
@Test func aShortLiftKeepsTheWeights() throws {
    let phone = try Phone()
    _ = try phone.start()
    let first = try #require(try phone.next(phone.liftDay()))
    _ = try first.start(in: phone, at: now.addingTimeInterval(60))
    var wishes = LiftWishes(day: today)
    wishes.workoutID = first.plan.workoutID
    let later = now.addingTimeInterval(3 * 86_400)
    let day = Data(
        #"{"mode": "normal", "hasLightLegs": false, "avoid": [], "goEasy": [], "mostSets": 6}"#.utf8)
    let needed = try JSONDecoder().decode(LiftDay.self, from: day)
    let short = try #require(try phone.next(phone.liftDay { $0.pick.lift = needed }, wishes, at: later))
    #expect(short.plan.workSets == 6 && short.allSets == 6 && short.plan.cuts.isEmpty)
    #expect(short.plan.exercises.flatMap(\.sets).allSatisfy { $0.weight == .kg(40) })
    let before = try phone.store.read { try Lifting($0).book?.tracks.mapValues(\.weight) }
    let done = try short.start(in: phone, at: later)
    #expect(try phone.store.read { try Lifting($0).book?.tracks.mapValues(\.weight) } == before)
    #expect(try phone.known(at: later).history.lifts.first { $0.id == done.id.text }?.sets == 6)
}

extension NextLift {
    /// Does it all at 40, as planned.
    fileprivate func start(in phone: Phone, at time: Date) throws -> LiftSession {
        var lift: LiftSession?
        try phone.store.write(now: time) { writer in
            var session = try writer.startLift(
                plan, from: book, gym: gymID, day: Day(today), tz: zone.identifier)
            for set in session.exercises.flatMap(\.sets) {
                session = try writer.logSet(set.id, in: session.id, reps: set.plan.reps, weight: .kg(40))
            }
            lift = try writer.finishLift(session.id)
        }
        return lift!
    }
}

@Test func nothingIsCutWithoutATimeLimit() throws {
    let phone = try Phone()
    try phone.store.write(now: now) { writer in
        var draft = WorkoutDraft(in: try Lifting(writer.reader), unit: .kg)
        for number in [1, 20, 40] {
            let slot = draft.add(KnownExercise.number(number).id)
            let index = try #require(draft.slots.firstIndex { $0.id == slot })
            (draft.slots[index].target, draft.slots[index].scheme) = (RepTarget(5), .straight(sets: 5))
        }
        try writer.save(draft)
    }
    let next = try #require(try phone.next(phone.liftDay()))
    #expect(next.plan.exercises.map(\.sets.count) == [5, 5, 5] && next.plan.cuts.isEmpty)
    #expect(next.minutes == nil && next.plan.minutes > 40)

    // The user has less time today, or the day has.
    var wishes = LiftWishes(day: today)
    wishes.minutes = 30
    let short = try #require(try phone.next(phone.liftDay(), wishes))
    #expect(short.minutes == 30 && short.plan.workSets < 15 && short.allSets == 15)
    let ruled = try #require(try phone.next(phone.liftDay { $0.limits.maxMinutes = 30 }))
    #expect(ruled.plan == short.plan)
}

@Test func aWholeRoutineIsSavedAsTyped() throws {
    let phone = try Phone()
    var draft = WorkoutDraft(in: try phone.lifting(), unit: .lb)
    #expect(draft.name == "A" && !draft.isReady)
    let squat = draft.add(KnownExercise.number(1).id)!
    draft.slots[0].target = RepTarget(5)
    draft.slots[0].scheme = .topAndBackoff(backoffs: 2, reps: RepTarget(8))
    draft.setWeight(.lb(200), of: squat)
    let pullUp = draft.add(KnownExercise.number(42).id)!
    draft.gym.assistance[draft.slots[1].exerciseID] = Gym.usualHelp(.lb)
    draft.setWeight(.lb(-40), of: pullUp)
    draft.add(SavedExercise(name: "Sled", equipment: .machine, mainMuscles: [.quads]))
    try phone.store.write(now: now) { try $0.save(draft) }

    let next = try #require(try phone.next(phone.liftDay()))
    #expect(
        next.plan.exercises.map { $0.sets.map(\.weight) } == [
            [.lb(200), .lb(180), .lb(180)], [.lb(-40), .lb(-40), .lb(-40)], [nil, nil, nil],
        ])
    // Saving it again as it is changes nothing, and weights stay where they are.
    let lifting = try phone.lifting()
    let same = WorkoutDraft(lifting.workouts[0], in: lifting, unit: .lb)
    #expect(try phone.store.write(now: now) { try $0.save(same) }.isEmpty)
}

@Test func twoWeightsBecomeOneOnlyWhenTheUserSaysWhich() throws {
    let phone = try Phone()
    func save(_ draft: WorkoutDraft, keeping: Set<RecordID> = []) throws {
        try phone.store.write(now: now) { try $0.save(draft, keeping: keeping) }
    }
    var a = WorkoutDraft(in: try phone.lifting(), unit: .kg)
    let squat = a.add(KnownExercise.number(1).id)!
    a.setWeight(.kg(80), of: squat)
    try save(a)
    var b = WorkoutDraft(in: try phone.lifting(), unit: .kg)
    let light = b.add(KnownExercise.number(1).id)!
    b.slots[0].target = RepTarget(10)
    b.setWeight(.kg(60), of: light)
    try save(b)

    let before = try phone.lifting()
    var same = WorkoutDraft(before.workouts[1], in: before, unit: .kg)
    same.slots[0].target = RepTarget(5)
    let question = try #require(throws: WeightQuestion.self) { try save(same) }
    #expect(try phone.lifting().workouts == before.workouts)
    let heavy = try #require(question.choices.first?.tracks.first { $0.value.weight == .kg(80) }?.key)
    try save(same, keeping: [heavy])
    #expect(try Set(phone.lifting().workouts.map { $0.workout.slots[0].trackID }) == [heavy.text])
}

/// The choice in today's lift: the sets change at once, the weight stays, and the other workout keeps its own.
@Test func todaysSetsGetLighterAfterTheFirst() throws {
    let phone = try Phone()
    for _ in 0..<2 {
        var draft = WorkoutDraft(in: try phone.lifting(), unit: .lb)
        let clean = draft.add(KnownExercise.number(130).id, sets: 4)!
        draft.setWeight(.lb(115), of: clean)
        try phone.store.write(now: now) { writer in
            do { try writer.save(draft) } catch let open as WeightQuestion {
                try writer.save(draft, keeping: [open.choices[0].tracks.keys.min()!])
            }
        }
    }
    let lifting = try phone.lifting()
    let before = try #require(try phone.next(phone.liftDay()))
    let workout = try #require(lifting.workouts.first { $0.workout.id == before.plan.workoutID })
    var draft = WorkoutDraft(workout, in: lifting, unit: .lb)
    draft.slots[0].change(to: .top, draft.exercise(draft.slots[0].exerciseID))
    let shown = try #require(before.planned(draft.slots[0], on: today))
    try phone.store.write(now: now) { try $0.save(draft) }

    let after = try #require(try phone.next(phone.liftDay()))
    #expect(after.plan.exercises[0].sets == shown.sets)
    #expect(shown.sets.map(\.weight) == [.lb(115), .lb(105), .lb(105), .lb(105)])
    #expect(shown.sets.map(\.reps) == [3, 3, 3, 3])
    // They shared one weight. Now each has its own, and it is the same one.
    let saved = try phone.lifting()
    let other = try #require(saved.workouts.first { $0.workout.id != workout.workout.id }).workout.slots[0]
    #expect(other.scheme == .straight(sets: 4) && saved.book?.tracks[other.trackID]?.weight == .lb(115))
    #expect(other.trackID != after.plan.exercises[0].trackID)
}

@Test func aSoreKneeSwapsWhatLoadsIt() throws {
    let phone = try Phone()
    _ = try phone.start()
    let sore = try phone.liftDay { $0.limits.areas = [.knee: .avoid] }
    let plan = try #require(try phone.next(sore)).plan
    let squat = KnownExercise.number(1).id.text
    #expect(plan.exercises.first?.notes.first == .insteadOf(exerciseID: squat))
    #expect(plan.exercises.allSatisfy { $0.exerciseID != squat })
    #expect(try phone.next(phone.liftDay { $0.limits.lift = .none }) == nil)
}

@Test func theBuiltInListHoldsTogether() {
    #expect(Set(KnownExercise.all.map(\.name)).count == KnownExercise.all.count)
    for exercise in KnownExercise.all {
        let rules = exercise.saved.rules
        #expect(!rules.areas.isEmpty)
        for swap in rules.substitutes {
            let other = RecordID(swap.exerciseID).flatMap { KnownExercise.byID[$0] }
            #expect(other != nil && other != exercise)
        }
        // Whatever is sore, there is something to do instead.
        for area in rules.areas.filter({ $0.value == .high }).keys where !rules.substitutes.isEmpty {
            #expect(
                rules.substitutes.contains {
                    KnownExercise.byID[RecordID($0.exerciseID)!]!.saved.rules.areas[area] != .high
                }, "\(exercise.name), \(area)")
        }
    }
}

@Test func aSetOfPlatesCountsNothingTwice() throws {
    var gym = Gym.usual(.lb)
    let before = LoadableWeights(for: KnownExercise.number(1).saved.rules, in: gym).values
    for set in PlateSet.all where set.id == "lb-iron" { gym.add(set) }
    #expect(LoadableWeights(for: KnownExercise.number(1).saved.rules, in: gym).values == before)
    #expect(gym.plates.allSatisfy { $0.kind == .iron } && gym.plates.count == 6)
    for set in PlateSet.all where set.id == "lb-color" { gym.add(set) }
    #expect(gym.plates.filter { $0.weight == 45_000 }.map(\.kind) == [.iron, .bumper])
}
