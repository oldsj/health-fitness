import Testing

@testable import Core

// L1 to L14, and the lift contents of examples 5 and 6, from docs/recommendation.md.

private let topAndBackoff = SetScheme.topAndBackoff(backoffs: 2, reps: RepTarget(8))

private func planned(_ book: LiftBook, _ workout: String, on date: LocalDate) -> [String: Weight?] {
    let exercises = book.plan(workout, on: date)?.exercises ?? []
    return Dictionary(uniqueKeysWithValues: exercises.map { ($0.exerciseID, $0.sets.last?.weight) })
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

@Test func example5SwapsAwayFromAWorseKnee() throws {
    let workout = LiftWorkout(id: "A", slots: [slot("squat"), slot("bench"), slot("barbell row")])
    var book = LiftBook(exercises: lifts, workouts: [workout], gym: kgGym)
    let knee = LiftNeeds(areas: [.knee: .avoid])
    // The leg press comes first in the list but loads the knee high too.
    let plan = try #require(book.plan("A", on: day(1), needs: knee))
    #expect(plan.exercises.map(\.exerciseID) == ["hip thrust", "bench", "barbell row"])
    #expect(plan.exercises[0].trackID == "hip thrust")
    #expect(plan.exercises[0].notes.contains(.insteadOf(exerciseID: "squat")))

    book.exercises["squat"]?.substitutes = []
    let without = try #require(book.plan("A", on: day(1), needs: knee))
    #expect(without.exercises.map(\.exerciseID) == ["bench", "barbell row"])
    #expect(without.skipped == [SkippedExercise(slotID: "squat", exerciseID: "squat", area: .knee)])
}

@Test func example6StopLeavesOnlySeatedUpperBody() throws {
    let workouts = [
        LiftWorkout(id: "Lower", slots: [slot("squat"), slot("leg press")]),
        LiftWorkout(id: "Upper", slots: [slot("press"), slot("bench"), slot("row")]),
    ]
    let book = LiftBook(exercises: lifts, workouts: workouts, gym: kgGym)
    let foot = LiftNeeds(areas: [.foot: .stop])
    #expect(book.nextWorkout(after: [], on: day(2), needs: foot)?.workoutID == "Upper")
    // The standing press loads the foot a little, which is too much with a stop.
    let plan = try #require(book.plan("Upper", on: day(2), needs: foot))
    #expect(plan.exercises.map(\.exerciseID) == ["bench", "row"])
}
