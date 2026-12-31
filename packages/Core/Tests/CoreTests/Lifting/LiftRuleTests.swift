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

@Test func theFewestPlatesAndTheColoredOnesFirst() {
    var gym = Gym(
        unit: .lb, bar: 45_000,
        plates: [
            .init(45_000, pairs: 1, .gray, .iron), .init(45_000, pairs: 1, .blue, .bumper),
            .init(25_000, pairs: 2), .init(2500, pairs: 2),
        ])
    func side(_ weight: Double) -> [PlateOnBar] { gym.platesOnSide(for: .lb(weight), exerciseID: "squat")! }
    #expect(side(145).map(\.weight) == [25_000, 25_000], "and not 45, 2.5 and 2.5")
    #expect(side(135).map(\.color) == [.blue])
    #expect(side(225).map(\.color) == [.blue, .gray])
    gym.plateOrder = [.iron, .bumper, .small]
    #expect(side(135).map(\.color) == [.gray])
    #expect(side(225).map(\.color) == [.gray, .blue])
}

@Test func aVideoNeedsToKnowHowWideThePlateIs() {
    func plate(_ plates: [Gym.Plate], _ weight: Double) -> PlateOnVideo {
        Gym(unit: .lb, bar: 45_000, plates: plates).plateOnVideo(for: .lb(weight), exerciseID: "squat")
    }
    let blue = Gym.Plate(45_000, pairs: 1, .blue, .bumper, diameter: 450)
    let iron = Gym.Plate(25_000, pairs: 1, .gray, .iron)
    #expect(plate([.init(45_000, pairs: 1)], 135) == .plate(diameter: nil, hue: nil), "as before colors")
    #expect(plate([blue, iron], 185) == .plate(diameter: 450, hue: 220))
    #expect(plate([blue, .init(25_000, pairs: 1, .black, .bumper)], 185) == .plate(diameter: 450, hue: nil))
    #expect(plate([blue, iron], 95) == .noNumbers, "smaller, and nobody said how wide")
    #expect(plate([blue, iron], 45) == .noNumbers, "an empty bar")
    #expect(
        plate([.init(25_000, pairs: 1, .gray, .iron, diameter: 280)], 95) == .plate(diameter: 280, hue: nil))
    #expect(
        plate([iron, .init(5000, pairs: 1, .blue, .small, diameter: 190)], 105) == .noNumbers,
        "the small one isn't the largest")
}

@Test func aCutIsAlwaysLighterIfItCanBe() {
    let gym = Gym(unit: .kg, bar: 20_000, plates: [], dumbbells: [15_000, 20_000])
    #expect(LoadableWeights(for: lift("dumbbell press"), in: gym).cut(.kg(20), percent: 10) == .kg(15))
    #expect(LoadableWeights(for: lift("squat"), in: gym).cut(.kg(20), percent: 10) == .kg(20))
}

@Test func addedWeightAndAssistanceMoveInSteps() {
    var pullUp = Follow(slot("pull-up", 3, RepTarget(5, to: 8)), at: .kg(-20))
    pullUp.session([8, 8, 8])
    #expect(pullUp.track.weight == .kg(-15), "less help")
    for _ in 0..<3 { pullUp.session([4, 4, 3]) }
    #expect(pullUp.track.weight == .kg(-20), "two steps back, to what the machine has")

    var bodyweight = Follow(slot("pull-up", 3, RepTarget(5, to: 8)), at: .kg(0))
    bodyweight.gym.assistance = [:]
    for _ in 0..<3 { bodyweight.session([4, 4, 3]) }
    #expect(bodyweight.track.weight == .kg(0), "no help in this gym")
    #expect(bodyweight.loads.fit(.kg(-20)) == nil)
}

@Test func timedHoldsCountFiveSecondsAsARep() {
    var hold = Follow(slot("pull-up", 2, RepTarget(30, to: 45, isSeconds: true)), at: .kg(0))
    hold.session([41, 32])
    #expect(hold.track.aims == [45, 37])
    hold.session([45, 45])
    #expect(hold.track.weight == .kg(1.25))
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

@Test func firstSessionsFindTheWeight() {
    var press = Follow(slot("press"), at: nil)
    let sets = [20.0, 30, 35].map { LiftSetResult(weight: .kg($0), reps: 5) }
    let update = press.track.recording(
        LiftExerciseResult(sets: sets, effort: 6), on: day(0), slot: press.slot, exercise: press.exercise,
        loads: press.loads)
    press.track = update.track
    #expect(press.track.weight == .kg(35))
    press.session([5, 5, 5])
    #expect(press.track.weight == .kg(40), "it was easy, so the first step is doubled")
    press.session([5, 5, 5])
    #expect(press.track.weight == .kg(42.5))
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

@Test func backoffMissesGrowTheDropAndNothingElse() {
    var squat = Follow(slot("squat", scheme: .topAndBackoff(backoffs: 2, reps: RepTarget(8))), at: .kg(100))
    squat.session([5], backoffs: [8, 6])
    squat.session([5], backoffs: [7, 6])
    #expect(squat.track.weight == .kg(105) && squat.track.extraBackoffDrop == 5)
    for _ in 0..<6 { squat.session([5], backoffs: [7, 6]) }
    #expect(squat.track.extraBackoffDrop == 10, "20% at most")
    for _ in 0..<2 { squat.session([5], backoffs: [8, 8]) }
    squat.session([5], backoffs: [8, nil])
    #expect(squat.suggestions.isEmpty, "fewer back-off sets change nothing")
    squat.session([5], backoffs: [8, 8])
    #expect(squat.suggestions == [.normalBackoffDrop])
}

@Test func fewerSetsAndSkipsAskOnTheThirdTime() {
    var bench = Follow(slot("bench"), at: .kg(60))
    for _ in 0..<2 { bench.session([5, 5, nil]) }
    #expect(bench.suggestions.isEmpty)
    bench.session([5, 5, nil])
    #expect(bench.suggestions == [.planFewerSets(2)])
    for _ in 0..<3 { bench.session([nil, nil, nil], after: 2) }
    #expect(bench.suggestions == [.swapOrRemove])
    #expect(bench.track.weight == .kg(60) && bench.track.misses == 0)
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

@Test func rampSetsAreJudgedByTheLast() throws {
    let ramp = slot("squat", scheme: .ramp(percents: [70, 85]))
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [ramp])],
        tracks: ["squat": LiftTrack(weight: .kg(100))],
        gym: kgGym)
    let plan = try #require(book.plan("A", on: day(0))?.exercises.first)
    #expect(plan.sets.map(\.weight) == [.kg(70), .kg(85), .kg(100)])

    var squat = Follow(ramp, at: .kg(100))
    #expect(squat.session([4, 4, 5]) == .success)
    #expect(squat.track.weight == .kg(102.5))
    #expect(squat.session([5, 5, nil]) == .fewer)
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

@Test func setsForTheWeek() {
    let book = LiftBook(exercises: lifts, workouts: [], gym: kgGym)
    let done: [LiftBook.DoneExercise] = [
        .init(exerciseID: "bench", sets: 3), .init(exerciseID: "press", sets: 2),
        .init(exerciseID: "squat", sets: 3, effort: 6),
    ]
    let sets = book.hardSets(done)
    #expect(sets[.chest] == 3 && sets[.shoulders] == 3.5 && sets[.triceps] == 2.5)
    #expect(!book.isHeavyOnLegs(done))
    #expect(book.isHeavyOnLegs([.init(exerciseID: "squat", sets: 4)]))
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

@Test func warmUpsAreQuickToLoad() throws {
    func warmUps(_ work: Weight, _ gym: Gym = finePounds) -> [Double] {
        gym.warmUps(before: work, exerciseID: "squat").map(\.weight.value)
    }
    #expect(warmUps(.lb(95)) == [45, 65, 85])
    #expect(warmUps(.lb(135)) == [45, 65, 95, 115])
    #expect(warmUps(.lb(65)) == [45, 55], "a light press")
    #expect(warmUps(.lb(50)) == [45], "only the empty bar")
    #expect(warmUps(.lb(47.5)).isEmpty && warmUps(.lb(45)).isEmpty, "the bar is the work")
    #expect(warmUps(.lb(225)) == [45, 95, 135, 185])
    #expect(warmUps(.lb(315)) == [45, 135, 225, 275], "adding plates, and none taken off")
    #expect(warmUps(.lb(136.5)) == [45, 65, 95, 115], "the work set can have fractional plates")
    #expect(warmUps(.kg(100), kgGym) == [20, 40, 60, 80])

    let few = Gym(unit: .lb, bar: 45_000, plates: [.init(45_000, pairs: 1), .init(10_000, pairs: 1)])
    #expect(warmUps(.lb(155), few) == [45, 65, 135], "nothing between 65 and 135")

    // One heavy set and lighter ones after it: the heavy one counts, and stays exact.
    var book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [slot("squat", scheme: topAndBackoffs)])],
        tracks: ["squat": LiftTrack(weight: .lb(186.5))], gym: finePounds)
    book.config.minutes = 90
    let squat = try #require(book.plan("A", on: day(0))?.exercises.first)
    #expect(squat.warmUps.map(\.weight) == [.lb(45), .lb(95), .lb(135), .lb(155)])
    #expect(squat.sets.map(\.weight) == [.lb(186.5), .lb(168), .lb(168)])
}

private let topAndBackoffs = SetScheme.topAndBackoff(backoffs: 2, reps: RepTarget(8))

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
