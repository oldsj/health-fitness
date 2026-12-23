import Testing

@testable import Core

// L1 to L14, and the lift contents of examples 5 and 6, from docs/recommendation.md.

@Test func l1StraightSets() {
    var press = Follow(slot("press"), at: .kg(40))
    #expect(press.session([5, 5, 5]) == .success)
    #expect(press.track.weight == .kg(42.5))
    #expect(press.track.reason == .stepUp(from: .kg(40)))

    var small = lift("press")
    small.step = .kg(1)
    var gym = kgGym
    gym.plates.append(.init(500, pairs: 1))
    var fine = Follow(slot("press"), at: .kg(40), gym: gym, exercise: small)
    fine.session([5, 5, 5])
    #expect(fine.track.weight == .kg(41))
}

@Test func l2Misses() {
    var squat = Follow(slot("squat"), at: .kg(80))
    #expect(squat.session([5, 5, 3]) == .missed)
    #expect(squat.track.weight == .kg(80) && squat.track.misses == 1)
    squat.session([5, 4, 4])
    #expect(squat.track.weight == .kg(80) && squat.track.misses == 2)
    squat.session([5, 5, 4])
    #expect(squat.track.weight == .kg(72.5) && squat.track.misses == 0)
}

@Test func l3RepRangeAndBigStep() {
    var press = Follow(slot("dumbbell press", 3, RepTarget(8, to: 12)), at: .kg(16))
    press.session([12, 12, 12])
    #expect(press.track.weight == .kg(16) && press.track.aims == [14, 14, 14])
    press.session([14, 14, 14])
    #expect(press.track.weight == .kg(18) && press.track.aims.isEmpty)
}

private let topAndBackoff = SetScheme.topAndBackoff(backoffs: 2, reps: RepTarget(8))

private func squatBook(top: Weight) -> LiftBook {
    LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [slot("squat", scheme: topAndBackoff)])],
        tracks: ["squat": LiftTrack(weight: top)], gym: lbGym)
}

@Test func l4TopSetAndBackoff() throws {
    let plan = try #require(squatBook(top: .lb(185)).plan("A", on: day(0))?.exercises.first)
    #expect(plan.sets.map(\.role) == [.top, .backoff, .backoff])
    #expect(plan.sets.map(\.weight) == [.lb(185), .lb(165), .lb(165)])

    var hit = Follow(slot("squat", scheme: topAndBackoff), at: .lb(185), gym: lbGym)
    hit.session([5], backoffs: [8, 8])
    #expect(hit.track.weight == .lb(190))
    let next = try #require(squatBook(top: .lb(190)).plan("A", on: day(0))?.exercises.first)
    #expect(next.sets[1].weight == .lb(170))

    let book = squatBook(top: .lb(185))
    let heavier = LiftSetResult(.top, planned: .lb(185), weight: .lb(195), reps: 5)
    #expect(book.backoffWeight(after: heavier, in: plan) == .lb(175))
    var raised = Follow(slot("squat", scheme: topAndBackoff), at: .lb(185), gym: lbGym)
    raised.session([5], at: .lb(195), backoffs: [8, 8])
    #expect(raised.track.weight == .lb(200))

    #expect(book.backoffWeight(after: LiftSetResult(.top, planned: .lb(190), reps: 3), in: next) == .lb(160))
    #expect(hit.session([3], backoffs: [8, 8]) == .missed)
    #expect(hit.track.weight == .lb(190) && hit.track.misses == 1)
}

@Test func l5FewerSets() {
    var top = Follow(slot("squat", scheme: topAndBackoff), at: .lb(185), gym: lbGym)
    #expect(top.session([5], backoffs: [8, nil]) == .success)
    #expect(top.track.weight == .lb(190))

    var straight = Follow(slot("bench"), at: .kg(60))
    straight.session([5, 5, 4])
    #expect(straight.session([5, 5, nil]) == .fewer)
    #expect(straight.track.weight == .kg(60) && straight.track.misses == 1)
}

private func planned(_ book: LiftBook, _ workout: String, on date: LocalDate) -> [String: Weight?] {
    let exercises = book.plan(workout, on: date)?.exercises ?? []
    return Dictionary(uniqueKeysWithValues: exercises.map { ($0.exerciseID, $0.sets.last?.weight) })
}

@Test func l6SkippedExercise() throws {
    let a = LiftWorkout(id: "A", slots: [slot("squat"), slot("bench"), slot("barbell row")])
    let b = LiftWorkout(id: "B", slots: [slot("press")])
    var book = LiftBook(
        exercises: lifts, workouts: [a, b],
        tracks: [
            "squat": LiftTrack(weight: .kg(80)), "bench": LiftTrack(weight: .kg(60)),
            "barbell row": LiftTrack(weight: .kg(50)),
        ],
        gym: kgGym)
    func log(_ slot: LiftSlot, _ reps: [Int?], on date: LocalDate) {
        let result = LiftExerciseResult(
            sets: reps.map { LiftSetResult(planned: book.tracks[slot.trackID]?.weight, reps: $0) })
        _ = book.record(result, slot: slot, exerciseID: slot.exerciseID, trackID: slot.trackID, on: date)
    }
    for slot in a.slots { log(slot, [5, 5, 5], on: day(0)) }
    let before = try #require(book.tracks["barbell row"])
    for slot in a.slots { log(slot, slot.id == "barbell row" ? [nil, nil, nil] : [5, 5, 5], on: day(7)) }

    let past = [
        PastLift(workoutID: "B", date: day(3), plannedSets: 3, doneSets: 3),
        PastLift(workoutID: "A", date: day(7), plannedSets: 9, doneSets: 6),
    ]
    #expect(book.nextWorkout(after: past, on: day(10))?.workoutID == "B")
    let row = try #require(book.plan("A", on: day(14))?.exercises.last)
    #expect(row.sets.first?.weight == before.weight)
    #expect(row.last?.date == day(0))
}

@Test func l7AddedWeight() throws {
    var pullUp = Follow(slot("pull-up", 3, RepTarget(5, to: 8)), at: .lb(10), gym: lbGym)
    // A single 2.5 lb plate makes 12.5 with a 10.
    pullUp.session([8, 8, 8])
    #expect(pullUp.track.weight == .lb(12.5) && pullUp.track.aims.isEmpty)
    pullUp.session([7, 6, 6])
    #expect(pullUp.track.weight == .lb(12.5) && pullUp.track.aims == [8, 7, 7])

    let sets = try #require(pullUp.track.last?.sets)
    let max = try #require(pullUp.exercise.estimatedMax(sets, bodyWeight: .lb(160), in: .lb))
    #expect(abs(max - 212.75) < 0.001)
    #expect(pullUp.exercise.volume(sets, bodyWeight: .lb(160), in: .lb) == 3277.5)
    #expect(pullUp.exercise.volume(sets, in: .lb) == nil)
}

@Test func l8SameLiftInTwoWorkouts() throws {
    let inA = slot("bench")
    #expect(inA.sharesTrack(with: slot("bench"), scope: .auto))
    #expect(!inA.sharesTrack(with: slot("bench", 3, RepTarget(10)), scope: .auto))
    #expect(inA.sharesTrack(with: slot("bench", 3, RepTarget(10)), scope: .shared))
    #expect(!inA.sharesTrack(with: slot("bench"), scope: .perWorkout))

    let inB = slot("bench", 3, RepTarget(10), track: "bench 10s")
    var book = LiftBook(
        exercises: lifts,
        workouts: [LiftWorkout(id: "A", slots: [inA]), LiftWorkout(id: "B", slots: [slot("bench")])],
        tracks: ["bench": LiftTrack(weight: .kg(60)), "bench 10s": LiftTrack(weight: .kg(40))], gym: kgGym)
    let result = LiftExerciseResult(sets: [5, 5, 5].map { LiftSetResult(planned: .kg(60), reps: $0) })
    _ = book.record(result, slot: inA, exerciseID: "bench", trackID: "bench", on: day(0))
    #expect(planned(book, "B", on: day(4)) == ["bench": .kg(62.5)])

    book.workouts[1].slots = [inB]
    #expect(planned(book, "B", on: day(4)) == ["bench": .kg(40)])
    let other = try #require(book.lastElsewhere(for: inB, in: "B").first)
    #expect(other.workoutID == "A" && day(4).days(since: other.last.date) == 4)
    #expect(other.last.sets.map(\.reps) == [5, 5, 5] && other.last.sets[0].lifted == .kg(60))
}

@Test func l9TimeBudget() throws {
    let slots = [slot("squat"), slot("bench"), slot("row"), slot("calf"), slot("curl")]
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: slots)],
        tracks: [
            "squat": LiftTrack(weight: .kg(80)), "bench": LiftTrack(weight: .kg(70)),
            "row": LiftTrack(weight: .kg(50)),
            "calf": LiftTrack(weight: .kg(60)), "curl": LiftTrack(weight: .kg(30)),
        ], gym: kgGym)
    func plan(_ minutes: Int, keeping: Set<TimeCut> = []) throws -> LiftPlan {
        try #require(book.plan("A", on: day(0), needs: LiftNeeds(minutes: minutes, keptCuts: keeping)))
    }
    let full = try plan(100)
    #expect(full.seconds == 3835 && full.minutes == 64 && full.cuts.isEmpty)
    #expect(full.exercises.map { book.seconds(of: [$0]) } == [835, 835, 575, 575, 535])

    // Each budget is just what the next cut leaves.
    for (left, count) in [(3565, 1), (3430, 2), (3295, 3), (3160, 4), (2730, 5), (2260, 6)] {
        let plan = try plan((left + 59) / 60)
        #expect(plan.seconds == left && plan.cuts.count == count && plan.fits)
    }
    let forty = try plan(40)
    #expect(forty.seconds == 2260 && forty.minutes == 38 && forty.fits)
    #expect(forty.exercises.map(\.exerciseID) == ["squat", "bench", "row"])
    #expect(
        forty.cuts == [
            .shorterRests, .fewerSets(slotID: "curl", sets: 2), .fewerSets(slotID: "calf", sets: 2),
            .fewerSets(slotID: "row", sets: 2), .dropped(slotID: "curl"), .dropped(slotID: "calf"),
        ])
    let short = try plan(25)
    #expect(short.seconds == 1810 && short.minutes == 30 && !short.fits)
    #expect(try plan(34).seconds == 2035)

    // The user can undo one cut without losing the others.
    let kept = try plan(40, keeping: [.dropped(slotID: "calf")])
    #expect(
        kept.exercises.map(\.exerciseID).contains("calf") && !kept.cuts.contains(.dropped(slotID: "calf")))
}

@Test func l10BackAfterABreak() throws {
    var row = Follow(slot("barbell row"), at: .kg(70))
    row.session([5, 5, 5])
    let (track, gap) = row.track.afterGap(on: day(row.today + 30), loads: row.loads, config: LiftConfig())
    #expect(track.weight == .kg(62.5) && gap?.percent == 10)

    let sessions: [(after: Int, next: Double)] = [(30, 67.5), (7, 70), (7, 72.5)]
    for session in sessions {
        let weight = row.track.afterGap(
            on: day(row.today + session.after), loads: row.loads, config: LiftConfig()
        ).0.weight
        row.today += session.after
        let sets = [5, 5, 5].map { LiftSetResult(planned: weight, reps: $0) }
        row.track =
            row.track.recording(
                LiftExerciseResult(sets: sets), on: day(row.today), slot: row.slot, exercise: row.exercise,
                loads: row.loads
            ).track
        #expect(row.track.weight == .kg(session.next))
    }
}

@Test func l11KeyRunTomorrow() throws {
    let slots = [slot("squat", scheme: topAndBackoff), slot("bench")]
    let book = LiftBook(
        exercises: lifts, workouts: ["A", "B"].map { LiftWorkout(id: $0, slots: slots) },
        tracks: ["squat": LiftTrack(weight: .lb(185)), "bench": LiftTrack(weight: .lb(135))], gym: lbGym)
    let choice = try #require(book.nextWorkout(after: [], on: day(4), keyRunTomorrow: true))
    #expect(choice == WorkoutChoice(workoutID: "A", departure: nil, lightLegs: true))

    let plan = try #require(book.plan("A", on: day(4), needs: LiftNeeds(lightLegs: choice.lightLegs)))
    #expect(plan.exercises[0].sets.map(\.weight) == [.lb(165), .lb(165)])
    #expect(plan.exercises[0].isHeld && plan.exercises[0].effortMax == 6)
    #expect(
        plan.exercises[1].sets.map(\.weight) == [.lb(135), .lb(135), .lb(135)] && !plan.exercises[1].isHeld)

    var squat = Follow(slots[0], at: .lb(185), gym: lbGym)
    squat.session([5], backoffs: [8, 8])
    let before = squat.track
    #expect(squat.session([5, 5], held: true) == .held)
    #expect(squat.track.weight == before.weight && squat.track.misses == 0 && squat.track.last == before.last)
}

@Test func l12PartialWorkout() {
    let book = LiftBook(
        exercises: lifts, workouts: ["A", "B"].map { LiftWorkout(id: $0, slots: [slot("bench")]) }, gym: kgGym
    )
    func next(doneOfTen: Int) -> String? {
        let past = [
            PastLift(workoutID: "A", date: day(0), plannedSets: 9, doneSets: 9),
            PastLift(workoutID: "B", date: day(3), plannedSets: 10, doneSets: doneOfTen),
        ]
        return book.nextWorkout(after: past, on: day(5))?.workoutID
    }
    #expect(next(doneOfTen: 4) == "B")
    #expect(next(doneOfTen: 5) == "A")
}

@Test func l13LeavingTheOrder() throws {
    let lower = LiftWorkout(id: "Lower", slots: [slot("squat", 4), slot("calf", 3)])
    let upper = LiftWorkout(id: "Upper", slots: [slot("bench"), slot("row")])
    var noSwaps = lifts
    noSwaps[0].substitutes = []
    let book = LiftBook(exercises: noSwaps, workouts: [lower, upper], gym: kgGym)

    var past = [
        PastLift(workoutID: "Lower", date: day(0), plannedSets: 7, doneSets: 7),
        PastLift(workoutID: "Upper", date: day(3), plannedSets: 6, doneSets: 6),
    ]
    let passed = Departure(passedOver: "Lower", reason: .keyRunTomorrow)
    let choice = try #require(book.nextWorkout(after: past, on: day(7), keyRunTomorrow: true))
    #expect(choice == WorkoutChoice(workoutID: "Upper", departure: passed, lightLegs: false))
    past.append(PastLift(workoutID: "Upper", date: day(7), plannedSets: 6, doneSets: 6, departure: passed))
    #expect(
        book.nextWorkout(after: past, on: day(10), keyRunTomorrow: true)
            == WorkoutChoice(workoutID: "Lower", departure: nil, lightLegs: true))

    let sore = LiftNeeds(areas: ["knee": .avoid])
    for date in [14, 17, 21] {
        let choice = try #require(book.nextWorkout(after: past, on: day(date), needs: sore))
        #expect(choice.workoutID == "Upper" && choice.departure?.reason == .pain)
        past.append(
            PastLift(
                workoutID: "Upper", date: day(date), plannedSets: 6, doneSets: 6, departure: choice.departure)
        )
    }
    #expect(book.nextWorkout(after: past, on: day(24))?.workoutID == "Lower")
}

@Test func l14ThreeWorkouts() {
    let book = LiftBook(
        exercises: lifts, workouts: ["A", "B", "C"].map { LiftWorkout(id: $0, slots: [slot("bench")]) },
        gym: kgGym)
    let past = ["A", "C"].enumerated().map {
        PastLift(workoutID: $0.element, date: day($0.offset * 3), plannedSets: 3, doneSets: 3)
    }
    #expect(book.nextWorkout(after: past, on: day(7))?.workoutID == "B")
}

@Test func example5SwapsAwayFromAWorseKnee() throws {
    let workout = LiftWorkout(id: "A", slots: [slot("squat"), slot("bench"), slot("barbell row")])
    var book = LiftBook(exercises: lifts, workouts: [workout], gym: kgGym)
    let knee = LiftNeeds(areas: ["knee": .avoid])
    // The leg press comes first in the list but loads the knee high too.
    let plan = try #require(book.plan("A", on: day(1), needs: knee))
    #expect(plan.exercises.map(\.exerciseID) == ["hip thrust", "bench", "barbell row"])
    #expect(plan.exercises[0].trackID == "hip thrust")
    #expect(plan.exercises[0].notes.contains(.insteadOf(exerciseID: "squat")))

    book.exercises["squat"]?.substitutes = []
    let without = try #require(book.plan("A", on: day(1), needs: knee))
    #expect(without.exercises.map(\.exerciseID) == ["bench", "barbell row"])
    #expect(without.skipped == [SkippedExercise(slotID: "squat", exerciseID: "squat", area: "knee")])
}

@Test func example6StopLeavesOnlySeatedUpperBody() throws {
    let workouts = [
        LiftWorkout(id: "Lower", slots: [slot("squat"), slot("leg press")]),
        LiftWorkout(id: "Upper", slots: [slot("press"), slot("bench"), slot("row")]),
    ]
    let book = LiftBook(exercises: lifts, workouts: workouts, gym: kgGym)
    let foot = LiftNeeds(areas: ["foot": .stop])
    #expect(book.nextWorkout(after: [], on: day(2), needs: foot)?.workoutID == "Upper")
    // The standing press loads the foot a little, which is too much with a stop.
    let plan = try #require(book.plan("Upper", on: day(2), needs: foot))
    #expect(plan.exercises.map(\.exerciseID) == ["bench", "row"])
}
