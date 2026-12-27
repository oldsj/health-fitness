import Testing

@testable import Core

/// SplitMix64, so a seed always gives the same sessions.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func randomGym(_ unit: WeightUnit, _ random: inout Seeded) -> Gym {
    var gym = unit == .kg ? kgGym : lbGym
    gym.plates = gym.plates.map { .init($0.weight, pairs: Int.random(in: 0...3, using: &random)) }
    gym.dumbbells = gym.dumbbells.filter { _ in Int.random(in: 0..<4, using: &random) > 0 }
    if Bool.random(using: &random) { gym.assistance = [:] }
    return gym
}

/// Tries every way to load the plates, without the code under test.
private func canLoad(_ weight: Weight, _ exercise: LiftExercise, _ gym: Gym) -> Bool {
    func fill(_ left: Int, _ plates: ArraySlice<Gym.Plate>, each: Int) -> Bool {
        if left == 0 { return true }
        guard let plate = plates.first, left > 0 else { return false }
        return (0...plate.pairs * each).contains {
            fill(left - $0 * plate.weight, plates.dropFirst(), each: each)
        }
    }
    guard weight.unit == gym.unit else { return false }
    switch exercise.equipment {
    case .barbell:
        let side = weight.milli - gym.bar
        return side >= 0 && side % 2 == 0 && fill(side / 2, gym.plates[...], each: 1)
    case .dumbbells: return gym.dumbbells.contains(weight.milli)
    case .machine: return gym.pins[exercise.id]?.contains(weight.milli) ?? false
    case .added:
        if weight.milli < 0 { return gym.assistance[exercise.id]?.contains(-weight.milli) ?? false }
        return fill(weight.milli, gym.plates[...], each: 2)
    }
}

private let workouts = [
    LiftWorkout(
        id: "A",
        slots: [
            slot("squat", scheme: .topAndBackoff(backoffs: 2, reps: RepTarget(8))), slot("bench"),
            slot("row", 3, RepTarget(8, to: 12)), slot("curl", 3, RepTarget(8, to: 12), isOptional: true),
        ]),
    LiftWorkout(
        id: "B",
        slots: [
            slot("hip thrust", scheme: .ramp(percents: [70, 85])), slot("press"),
            slot("pull-up", 3, RepTarget(5, to: 8)), slot("dumbbell press", 3, RepTarget(8, to: 12)),
            slot("calf"),
        ]),
]

@Test(arguments: 0..<20)
func randomSessionsKeepTheRules(seed: UInt64) throws {
    var random = Seeded(state: seed)
    func chance(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &random) < percent }
    var book = LiftBook(exercises: lifts, workouts: workouts, gym: randomGym(.kg, &random))
    var past: [PastLift] = []
    var today = 0
    let areas: [BodyArea] = [.knee, .hip, .shoulder, .lowerBack, .foot]

    for _ in 0..<60 {
        today += chance(5) ? Int.random(in: 20...70, using: &random) : Int.random(in: 1...6, using: &random)
        if chance(20) { book.gym = randomGym(chance(50) ? .kg : .lb, &random) }
        var needs = LiftNeeds(minutes: Int.random(in: 15...80, using: &random))
        if chance(20) { needs.mode = [.light, .maintain, .taper].randomElement(using: &random)! }
        if chance(10) { needs.mostSets = 6 }
        if chance(25) {
            needs.areas[areas.randomElement(using: &random)!] =
                [.noIncrease, .goEasy, .avoid, .stop].randomElement(using: &random)!
        }
        let choice = try #require(
            book.nextWorkout(after: past, on: day(today), needs: needs, keyRunTomorrow: chance(20)))
        needs.lightLegs = choice.lightLegs
        let plan = try #require(book.plan(choice.workoutID, on: day(today), needs: needs))
        #expect(plan == book.plan(choice.workoutID, on: day(today), needs: needs))
        var doneSets = 0

        for planned in plan.exercises {
            let exercise = try #require(book.exercises[planned.exerciseID])
            for (area, limit) in needs.areas where limit >= .avoid {
                #expect(exercise.areas[area] != .high && (limit != .stop || exercise.areas[area] == nil))
            }
            for set in planned.warmUps + planned.sets {
                if let weight = set.weight {
                    #expect(canLoad(weight, exercise, book.gym), "\(exercise.id) \(weight)")
                }
            }
            if let top = planned.sets.first(where: { $0.role == .top })?.weight,
                let backoff = planned.sets.first(where: { $0.role == .backoff })?.weight
            {
                let lightest = book.gym.pins[exercise.id]?.min() ?? book.gym.bar
                #expect(backoff.isLighter(than: top) || top.milli == lightest)
            }

            // 0 skips it, 1 stops early, 2 misses a set, the rest go well.
            let kind = Int.random(in: 0..<8, using: &random)
            let slot = try #require(book.workout(plan.workoutID)?.slots.first { $0.id == planned.slotID })
            var sets = planned.sets.map { set in
                LiftSetResult(
                    set.role, planned: set.weight,
                    weight: set.weight == nil ? startingWeight(exercise, book.gym) : nil,
                    reps: kind == 0 ? nil : set.aim)
            }
            if kind == 1 { sets[sets.count - 1].reps = nil }
            if kind == 2 {
                let index = Int.random(in: sets.indices, using: &random)
                sets[index].reps = planned.sets[index].reps - 1
            }
            doneSets += sets.count { $0.reps != nil }

            let before = book.tracks[planned.trackID] ?? LiftTrack()
            let result = LiftExerciseResult(sets: sets, isHeld: planned.isHeld)
            let recorded = book.record(
                result, slot: slot, exerciseID: planned.exerciseID, trackID: planned.trackID,
                on: day(today))
            let update = try #require(recorded)
            let after = update.track
            if kind == 0 {
                var expected = before
                expected.skipsInARow = after.skipsInARow
                #expect(after == expected && update.outcome == .skipped)
            }
            if kind == 1 {
                #expect(after.misses <= before.misses && update.outcome != .missed)
            }
            if planned.isHeld { #expect(after.last == before.last && update.outcome != .success) }
            if let weight = after.weight, let was = before.weight, weight != was {
                // A changed weight is one this gym has.
                #expect(canLoad(weight, exercise, book.gym))
            }
        }
        past.append(
            PastLift(
                workoutID: plan.workoutID, date: day(today), plannedSets: plan.workSets, doneSets: doneSets,
                departure: choice.departure))
    }
}

private func startingWeight(_ exercise: LiftExercise, _ gym: Gym) -> Weight? {
    LoadableWeights(for: exercise, in: gym).nearest(0)
}

/// Skips, light days and stopping early, thrown between the same real sessions, end in the same place.
@Test(arguments: 0..<50)
func skipsNeverBreakProgression(seed: UInt64) {
    var random = Seeded(state: 1000 + seed)
    var plain = Follow(slot("bench"), at: .kg(60))
    var messy = plain
    for _ in 0..<30 {
        let reps = [5, 5, Int.random(in: 0..<4, using: &random) == 0 ? 4 : 5]
        plain.session(reps, after: 4)
        messy.session([nil, nil, nil], after: 1)
        if Bool.random(using: &random) { messy.session([5, 5, nil], after: 1) } else { messy.today += 1 }
        messy.session([5, 5], held: true, after: 1)
        messy.session(reps, after: 1)
        #expect(messy.track.weight == plain.track.weight && messy.track.misses == plain.track.misses)
    }
}

/// Hundreds of sessions in gyms that keep changing unit. Nothing gained means nothing moved.
@Test(arguments: 0..<20)
func poundsAndKilogramsDontDrift(seed: UInt64) {
    var random = Seeded(state: 2000 + seed)
    let start = Weight.kg(Double(Int.random(in: 16...60, using: &random)) * 2.5)
    var squat = Follow(slot("squat"), at: start)
    for _ in 0..<200 {
        squat.gym = Bool.random(using: &random) ? kgGym : lbGym
        // Fewer sets, an easy win in the way of a third miss, or a day off: the weight stays.
        switch Int.random(in: 0..<4, using: &random) {
        case 0: squat.session([5, 5, nil])
        case 1:
            squat.session([5, 5, 5], effort: 10)
            squat.track.repeatedAfterHardSet = false
        case 2: squat.session([nil, nil, nil], after: 1)
        default: squat.session([5, 5], held: true)
        }
        #expect(squat.track.weight == start)
        #expect(
            squat.track.weight.flatMap { LoadableWeights(for: squat.exercise, in: kgGym).fit($0) } == start)
    }
}

/// Alternating gyms: each suggestion is within half a step of the exact weight, and
/// each success adds a step and never two.
@Test func steppingUpInBothUnits() throws {
    var gyms = (kgGym, lbGym)
    gyms.0.plates = [(20_000, 9), (10_000, 1), (5000, 1), (2500, 1), (1250, 1)].map {
        .init($0.0, pairs: $0.1)
    }
    gyms.1.plates = [(45_000, 9), (25_000, 1), (10_000, 2), (5000, 1), (2500, 1)].map {
        .init($0.0, pairs: $0.1)
    }
    var squat = Follow(slot("squat"), at: .kg(60), gym: gyms.0)
    for index in 0..<40 {
        squat.gym = index % 2 == 0 ? gyms.0 : gyms.1
        let stored = try #require(squat.track.weight)
        let suggested = try #require(squat.loads.fit(stored)).value(in: .kg)
        #expect(abs(suggested - stored.value(in: .kg)) <= 1.25)
        squat.session([5, 5, 5])
        let gained = try #require(squat.track.weight).value(in: .kg) - suggested
        #expect(gained > 2.2 && gained <= 2.5)
    }
}
