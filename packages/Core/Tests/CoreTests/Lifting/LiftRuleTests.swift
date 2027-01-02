import Foundation
import Testing

@testable import Core

@Test func loadsOnlyWhatThePlatesAllow() {
    let gym = Gym(unit: .kg, bar: 20_000, plates: [.init(20_000, pairs: 1), .init(15_000, pairs: 2)])
    let loads = LoadableWeights(for: lift("squat"), in: gym)
    #expect(loads.values == [20_000, 50_000, 60_000, 80_000, 90_000, 120_000])
    // Heaviest plate first would leave 10 kg over.
    #expect(gym.platesPerSide(for: .kg(80), exerciseID: "squat") == [15_000, 15_000])
    #expect(gym.platesPerSide(for: .kg(70), exerciseID: "squat") == nil)
    #expect(loads.nearest(Weight.kg(55).mass) == .kg(50), "ties go down")
    #expect(loads.up(from: .kg(120)) == nil)
}

@Test(arguments: 0..<30)
func plateLooksChangeNoWeightAndTheFewestGoOn(seed: UInt64) throws {
    var random = Seeded(state: seed)
    var gym = Gym(unit: .lb, bar: 45_000, plates: [])
    for weight in [45_000, 45_000, 35_000, 25_000, 25_000, 10_000, 5000, 2500, 1000, 500] {
        gym.plates.append(.init(weight, pairs: Int.random(in: 0...2, using: &random)))
    }
    let plain = LoadableWeights(for: lift("squat"), in: gym)
    for index in gym.plates.indices {
        gym.plates[index].color = Gym.Plate.Color.allCases.randomElement(using: &random)
        gym.plates[index].kind = Gym.Plate.Kind.allCases.randomElement(using: &random)
    }
    gym.plateOrder = Gym.Plate.Kind.allCases.shuffled(using: &random)
    #expect(LoadableWeights(for: lift("squat"), in: gym).values == plain.values)

    // The fewest for every sum, one pair at a time and without the code under test.
    var fewest = [0: 0]
    for plate in gym.plates {
        for _ in 0..<plate.pairs {
            for (sum, count) in fewest {
                fewest[sum + plate.weight] = min(fewest[sum + plate.weight] ?? .max, count + 1)
            }
        }
    }
    #expect(plain.values == fewest.keys.map { 45_000 + 2 * $0 }.sorted())
    for (sum, count) in fewest {
        let side = try #require(
            gym.platesOnSide(for: Weight(milli: 45_000 + 2 * sum, unit: .lb), exerciseID: "squat"))
        #expect(side.count == count && side.reduce(0) { $0 + $1.weight } == sum)
        #expect(side.map(\.weight) == side.map(\.weight).sorted(by: >))
        for (weight, used) in Dictionary(grouping: side, by: \.weight) {
            let pairs = gym.plates.filter { $0.weight == weight }.reduce(0) { $0 + $1.pairs }
            #expect(used.count <= pairs)
        }
    }
}

@Test func aCutIsAlwaysLighterIfItCanBe() {
    let gym = Gym(unit: .kg, bar: 20_000, plates: [], dumbbells: [15_000, 20_000])
    #expect(LoadableWeights(for: lift("dumbbell press"), in: gym).cut(.kg(20), percent: 10) == .kg(15))
    #expect(LoadableWeights(for: lift("squat"), in: gym).cut(.kg(20), percent: 10) == .kg(20))
}

@Test(arguments: [(20, 70.0), (21, 62.5), (34, 62.5), (35, 60), (55, 60), (56, 52.5)])
func gapBands(days: Int, weight: Double) {
    var row = Follow(slot("barbell row"), at: .kg(70))
    row.session([5, 5, 4])
    let after = row.track.afterGap(on: day(row.today + days), loads: row.loads, config: LiftConfig()).0
    #expect(after.weight == .kg(weight))
}

@Test func aLightDayAfterAGapKeepsTheCut() {
    var row = Follow(slot("barbell row"), at: .kg(70))
    row.session([5, 5, 5])
    #expect(row.session([5, 5], held: true, after: 30) == .held)
    #expect(row.track.weight == .kg(62.5) && row.track.returnTo == .kg(70))
}

@Test func theUsersOwnWeight() {
    var squat = Follow(slot("squat"), at: .kg(80))
    squat.session([5, 5, 5], at: .kg(75))
    #expect(squat.track.weight == .kg(80) && squat.track.reason == .backToPlanned)
    squat.session([5, 5, 5], at: .kg(75))
    #expect(squat.track.weight == .kg(77.5), "twice lighter carries on from there")
    squat.session([5, 5, 3], at: .kg(90))
    #expect(squat.track.weight == .kg(77.5) && squat.track.misses == 1, "a miss above the plan")

    // Two misses, then the offered 10% less for the last set.
    var bench = Follow(slot("bench"), at: .kg(80))
    let sets = [(80.0, 3), (80, 3), (72.5, 5)].map {
        LiftSetResult(planned: .kg(80), weight: .kg($0.0), reps: $0.1)
    }
    bench.track =
        bench.track.recording(
            LiftExerciseResult(sets: sets), on: day(0), slot: bench.slot, exercise: bench.exercise,
            loads: bench.loads
        ).track
    #expect(bench.track.weight == .kg(80) && bench.track.misses == 1)
}

/// A plan of 3 × 5 at 80 kg, and what someone made of it by hand.
struct OwnSets: Sendable {
    var sets: [(kg: Double, reps: Int?)]
    var outcome: LiftOutcome
    var weight = 80.0
    var misses = 1

    /// Twice in a row, on a track with one miss.
    func track() -> (LiftTrack, [LiftOutcome]) {
        var squat = Follow(slot("squat"), at: .kg(80))
        squat.session([5, 5, 4])
        var outcomes: [LiftOutcome] = []
        for week in 1...2 {
            let update = squat.track.recording(
                LiftExerciseResult(
                    sets: sets.map { LiftSetResult(planned: .kg(80), weight: .kg($0.kg), reps: $0.reps) }),
                on: day(7 * week + 7), slot: squat.slot, exercise: squat.exercise, loads: squat.loads)
            squat.track = update.track
            outcomes.append(update.outcome)
        }
        return (squat.track, outcomes)
    }
}

@Test(arguments: [
    OwnSets(sets: [(80, 5), (70, 5), (70, 5)], outcome: .success),
    OwnSets(sets: [(85, 5), (70, 5), (70, 5)], outcome: .success),
    OwnSets(sets: [(60, 5), (70, 5), (80, 5)], outcome: .success),
    OwnSets(sets: [(80, 5), (70, 5), (70, 3)], outcome: .held),
    OwnSets(sets: [(80, 5), (70, 5), (70, nil)], outcome: .fewer),
    // As before: every set lighter, and a heavy set that fell short, also beside one that was made.
    OwnSets(sets: [(70, 5), (70, 5), (70, 5)], outcome: .success, weight: 72.5, misses: 0),
    OwnSets(sets: [(80, 3), (70, 5), (70, 5)], outcome: .missed, weight: 72.5, misses: 0),
    OwnSets(sets: [(80, 5), (80, 3), (70, 5)], outcome: .missed, weight: 72.5, misses: 0),
])
func lighterSetsAfterAHeavyOne(_ own: OwnSets) {
    let (track, outcomes) = own.track()
    #expect(outcomes == [own.outcome, own.outcome])
    #expect(track.weight == .kg(own.weight) && track.misses == own.misses)
}

@Test func aHeavySetWithLighterOnesIsNoProofForMore() throws {
    let sets = [80.0, 70, 70].map { LiftSetResult(planned: .kg(80), weight: .kg($0), reps: 5) }
    var squat = Follow(slot("squat"), at: .kg(80))
    func record(_ track: LiftTrack, effort: Double? = nil) -> LiftTrack {
        track.recording(
            LiftExerciseResult(sets: sets, effort: effort), on: day(0), slot: squat.slot,
            exercise: squat.exercise, loads: squat.loads
        ).track
    }
    // Judged again after an older session was corrected: from the weight that it was planned with.
    #expect(record(LiftTrack(weight: .kg(77.5))).weight == .kg(80))
    // The easy set was a lighter one, so the next step is a normal one.
    squat.track = record(squat.track, effort: 5)
    #expect(!squat.track.doubleNextStep && squat.track.reason == .backToPlanned)

    // A gap counts from the heavy set. A sore spot gets no more than every set had.
    let gap = squat.track.afterGap(on: day(30), loads: squat.loads, config: LiftConfig()).0
    #expect(gap.weight == .kg(72.5) && gap.returnTo == .kg(80))
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [slot("squat")])],
        tracks: ["squat": squat.track], gym: kgGym)
    let sore = try #require(book.plan("A", on: day(7), needs: LiftNeeds(areas: [.knee: .noIncrease])))
    #expect(sore.exercises[0].sets.map(\.weight) == [.kg(70), .kg(70), .kg(70)])
}

@Test func hardSetsRepeatOnceAndStuckIsNoticed() {
    var squat = Follow(slot("squat"), at: .kg(80))
    squat.session([5, 5, 5], effort: 9.5)
    #expect(squat.track.weight == .kg(80))
    squat.session([5, 5, 5], effort: 10)
    #expect(squat.track.weight == .kg(82.5))

    var stuck = Follow(slot("bench"), at: .kg(60))
    for _ in 0..<3 { stuck.session([5, 4, 4], after: 3) }
    #expect(stuck.track.weight == .kg(55))
    #expect(stuck.suggestions.isEmpty)
    while stuck.track.weight != .kg(60) { stuck.session([5, 5, 5], after: 3) }
    for _ in 0..<3 { stuck.session([5, 4, 4], after: 3) }
    #expect(stuck.suggestions == [.tryAnotherWayForward])
}

/// The table under "Pain and lifting". The squat loads the knee high and the lower back low.
@Test func aSessionIsJudgedByItsOwnPlan() {
    // The track is no longer the one that the plan came from, because an older session was corrected.
    func weight(_ stored: Weight?, planned: Weight, _ reps: [Int?], _ target: RepTarget) -> Weight? {
        let row = lift("barbell row")
        let sets = reps.map { LiftSetResult(planned: planned, reps: $0) }
        return LiftTrack(weight: stored).recording(
            LiftExerciseResult(sets: sets), on: day(0), slot: slot("barbell row", 3, target), exercise: row,
            loads: LoadableWeights(for: row, in: kgGym)
        ).track.weight
    }
    #expect(weight(.kg(62.5), planned: .kg(60), [5, 5, 3], RepTarget(5)) == .kg(60))
    #expect(weight(.kg(60), planned: .kg(62.5), [8, 8, 8], RepTarget(8, to: 12)) == .kg(62.5))
    #expect(weight(nil, planned: .kg(60), [5, 5, 5], RepTarget(5)) == .kg(62.5))
}

@Test func soreAreasLimitTheLoad() throws {
    var squat = lift("squat")
    squat.substitutes = []
    var track = LiftTrack(weight: .kg(82.5))
    track.lastWeight = .kg(80)
    let book = LiftBook(
        exercises: [squat], workouts: [LiftWorkout(id: "A", slots: [slot("squat")])],
        tracks: ["squat": track], gym: kgGym)
    func weight(_ areas: [BodyArea: AreaLimit]) -> Weight? {
        let exercise = book.plan("A", on: day(0), needs: LiftNeeds(areas: areas))?.exercises.first
        #expect(exercise?.isHeld ?? true)
        return exercise?.sets.first?.weight
    }
    #expect(weight([.knee: .stop]) == nil && weight([.lowerBack: .stop]) == nil)
    #expect(weight([.knee: .avoid]) == nil)
    #expect(weight([.lowerBack: .avoid]) == .kg(65), "20% off 80 is 64")
    #expect(weight([.knee: .goEasy]) == .kg(72.5))
    #expect(weight([.lowerBack: .goEasy]) == .kg(80), "no increase")
    #expect(weight([.knee: .noIncrease]) == .kg(80))
    #expect(weight([.knee: .noIncrease, .lowerBack: .avoid]) == .kg(65), "the strictest wins")
}

@Test func aWorseAreaIsNeverLoadedWhenNothingIsLighter() throws {
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [slot("press"), slot("bench")])],
        tracks: ["press": LiftTrack(weight: .kg(20)), "bench": LiftTrack(weight: .kg(60))], gym: kgGym)
    let plan = try #require(book.plan("A", on: day(0), needs: LiftNeeds(areas: [.lowerBack: .avoid])))
    #expect(plan.exercises.map(\.exerciseID) == ["bench"])
}

@Test func lightMaintainAndTaper() throws {
    let slots = [slot("squat", 5), slot("bench", 1)]
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: slots, minutes: 90)],
        tracks: ["squat": LiftTrack(weight: .kg(100)), "bench": LiftTrack(weight: .kg(60))], gym: kgGym)
    func plan(_ mode: LiftMode) throws -> [PlannedExercise] {
        try #require(book.plan("A", on: day(0), needs: LiftNeeds(mode: mode))).exercises
    }
    let expected: [(LiftMode, Int, Double)] = [(.light, 3, 90), (.maintain, 3, 100), (.taper, 3, 100)]
    for (mode, sets, weight) in expected {
        let plan = try plan(mode)
        #expect(plan[0].sets.map(\.weight) == Array(repeating: .kg(weight), count: sets), "\(mode)")
        #expect(plan[1].sets.count == 1 && plan.allSatisfy(\.isHeld))
    }
}

/// "Only what's needed": 6 sets for legs, push and pull, with the weight of last time, and no heavy legs.
@Test func onlyWhatIsNeeded() throws {
    func plan(_ slots: [LiftSlot], _ mode: LiftMode = .normal) throws -> LiftPlan {
        var tracks: [String: LiftTrack] = [:]
        for slot in slots {
            tracks[slot.trackID] = LiftTrack(weight: .kg(82.5))
            tracks[slot.trackID]?.lastWeight = .kg(80)
        }
        let book = LiftBook(
            exercises: lifts, workouts: [LiftWorkout(id: "A", slots: slots, minutes: 90)], tracks: tracks,
            gym: kgGym)
        return try #require(book.plan("A", on: day(0), needs: LiftNeeds(mode: mode, mostSets: 6)))
    }
    func sets(_ plan: LiftPlan) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: plan.exercises.map { ($0.exerciseID, $0.sets.count) })
    }
    let whole = [slot("squat", 5), slot("bench", 5), slot("barbell row", 4), slot("curl")]
    let short = try plan(whole)
    #expect(sets(short) == ["squat": 2, "bench": 2, "barbell row": 2] && short.cuts.isEmpty)
    #expect(short.exercises.allSatisfy { $0.isHeld && $0.sets.allSatisfy { $0.weight == .kg(80) } })
    #expect(try sets(plan([slot("squat", 5), slot("bench", 5)])) == ["squat": 3, "bench": 3])
    #expect(try sets(plan([slot("squat", 5), slot("hip thrust", 5)])) == ["squat": 3])
    #expect(try plan(whole, .light).exercises.allSatisfy { $0.sets[0].weight!.isLighter(than: .kg(80)) })
}

@Test func duringTheWorkout() throws {
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [slot("squat")])],
        tracks: ["squat": LiftTrack(weight: .kg(80))], gym: kgGym)
    let squat = try #require(book.plan("A", on: day(0))?.exercises.first)
    #expect(squat.warmUps.map(\.weight) == [.kg(20), .kg(40), .kg(50), .kg(65)])
    #expect(squat.warmUps.map(\.reps) == [5, 5, 3, 2])
    #expect(book.rest(before: squat.sets[1], missed: false, exerciseID: "squat") == 180)
    #expect(book.rest(before: squat.sets[1], missed: true, exerciseID: "squat") == 300)
    #expect(book.rest(before: nil, missed: true, exerciseID: "squat") == 0)

    let missed = LiftSetResult(planned: .kg(80), reps: 3)
    #expect(book.lighterOffer(after: [missed], target: RepTarget(5), exerciseID: "squat") == nil)
    #expect(
        book.lighterOffer(after: [missed, missed], target: RepTarget(5), exerciseID: "squat") == .kg(72.5))
}

@Test func sameMusclesWithin48Hours() throws {
    let book = LiftBook(
        exercises: lifts,
        workouts: [
            LiftWorkout(id: "Push", slots: [slot("bench")]), LiftWorkout(id: "Pull", slots: [slot("row")]),
        ],
        gym: kgGym)
    let choice = try #require(book.nextWorkout(after: [], on: day(0), recentMuscles: [.chest]))
    #expect(choice.workoutID == "Pull" && choice.departure?.reason == .sameMuscles)
}

@Test func aBookSurvivesStorage() throws {
    var squat = Follow(slot("squat"), at: .kg(80))
    for _ in 0..<3 { squat.session([5, 5, 4], effort: 8.5) }
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [slot("squat")])],
        tracks: ["squat": squat.track],
        gym: lbGym)
    let copy = try JSONDecoder().decode(LiftBook.self, from: JSONEncoder().encode(book))
    #expect(copy == book)
    #expect(copy.plan("A", on: day(40)) == book.plan("A", on: day(40)))
}

/// Pairs as most gyms have them.
private let usualPounds = Gym(
    unit: .lb, bar: 45_000,
    plates: [(45_000, 4), (35_000, 1), (25_000, 2), (10_000, 2), (5000, 2), (2500, 1)].map {
        .init($0.0, pairs: $0.1)
    })

/// With a pair of each fractional plate too.
private let finePounds = {
    var gym = usualPounds
    gym.plates += [1250, 1000, 750, 500, 250].map { .init($0, pairs: 1) }
    return gym
}()

@Test func noWarmUpIsWorkOrFiddly() throws {
    // With fractional plates there are hundreds, so the heavy ones are left to the gym without.
    for (gym, most) in [(finePounds, 185_000), (usualPounds, 500_000), (kgGym, 250_000)] {
        let loads = LoadableWeights(for: lift("squat"), in: gym)
        for work in loads.values where work <= most {
            let sets = gym.warmUps(before: Weight(milli: work, unit: gym.unit), exerciseID: "squat")
            #expect(sets.allSatisfy { $0.weight.milli * 10 <= work * 9 }, "\(work)")
            let isRising = zip(sets, sets.dropFirst()).allSatisfy { $0.weight.isLighter(than: $1.weight) }
            #expect(isRising, "\(work)")
            for set in sets {
                let side = try #require(gym.platesPerSide(for: set.weight, exerciseID: "squat"))
                #expect(side.allSatisfy { $0 >= (gym.unit == .lb ? 2500 : 1250) }, "\(work)")
            }
        }
    }
}
