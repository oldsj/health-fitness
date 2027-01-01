import Testing

@testable import Core

// B1 to B11 from docs/records.md, without the test days of B8, B10 and B11.

private func effort(
    _ id: String, _ on: LocalDate, _ times: [RunDistance: Int], indoor: Bool? = false,
    meters: Double = 12_000,
    over: Bool = false, answer: Bool? = nil
) -> RunEffort {
    RunEffort(
        workoutID: id, day: on, isIndoor: indoor, meters: meters,
        stretches: BestStretches(isTrusted: true, times: times.mapValues { $0 * 1000 }), isOverLimit: over,
        answer: answer)
}

private func typed(
    _ id: String, _ on: LocalDate, _ distance: RunDistance, _ seconds: Double,
    _ method: ResultMethod = .handTimed, run: String? = nil, over: Bool = false
) -> TypedRun {
    TypedRun(
        id: id, day: on, distance: distance, milliseconds: Int((seconds * 1000).rounded()), method: method,
        workoutID: run, isOverLimit: over)
}

private func lifted(
    _ exercise: String, _ id: String, _ on: LocalDate, _ weight: Weight, _ reps: Int, sets: Int = 3,
    light: Bool = false, over: Bool = false, origin: LiftedExercise.Origin = .logged
) -> LiftedExercise {
    LiftedExercise(
        exerciseID: exercise, workoutID: id, day: on,
        sets: Array(repeating: LiftSetResult(planned: weight, reps: reps), count: sets), isLight: light,
        origin: origin, isOverLimit: over)
}

private func mark(_ line: RecordLine?) -> LiftMark? {
    if case .lift(let mark) = line?.result { mark } else { nil }
}

@Test func b1BeginnerWithoutRecords() throws {
    let squat = slot("squat", 3, RepTarget(8))
    var book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [squat])],
        tracks: ["squat": LiftTrack(weight: .kg(30))], gym: kgGym)
    var entries: [LiftedExercise] = []
    for (index, weight) in [Weight.kg(30), .kg(32.5), .kg(35)].enumerated() {
        let entry = lifted("squat", "\(index + 1)", day(index * 3), weight, 8)
        entries.append(entry)
        _ = book.record(
            LiftExerciseResult(sets: entry.sets), slot: squat, exerciseID: "squat", trackID: "squat",
            on: entry.day)
    }
    var bests = LiftBests(entries, exercises: lifts)
    #expect(bests.line(for: "1")?.kind == .startingPoint)
    #expect(bests.line(for: "2") == nil)
    let line = bests.line(for: "3")
    #expect(line?.kind == .newBest && mark(line)?.weight == .kg(35) && mark(line)?.reps == 8)
    #expect(bests.card("squat", book: book, today: day(6)).next == .kg(37.5))

    entries.append(lifted("squat", "4", day(13), .kg(37.5), 8))
    bests = LiftBests(entries, exercises: lifts)
    #expect(bests.line(for: "4", lastSaid: [.lift("squat"): day(6)]) == nil)
    #expect(bests.line(for: "4") != nil)
    #expect(bests.repBests("squat", today: day(13)).first?.best.weight == .kg(37.5))
}

@Test func b2LifterWithoutAGoal() throws {
    var entries = [
        lifted("bench", "1", day(30), .kg(80), 5), lifted("bench", "2", day(93), .kg(82.5), 5),
        // Neither of these sets a record.
        lifted("bench", "light", day(94), .kg(90), 5, light: true),
    ]
    entries[0].sets.append(LiftSetResult(.warmup, planned: .kg(100), reps: 5))
    var bests = LiftBests(entries, exercises: lifts)
    func weights() -> [Int: Weight] {
        Dictionary(
            uniqueKeysWithValues: bests.repBests("bench", today: day(100)).map { ($0.reps, $0.best.weight) })
    }
    #expect(weights() == [1: .kg(82.5), 3: .kg(82.5), 5: .kg(82.5)])
    let change = try #require(bests.card("bench", today: day(100)).lately)
    #expect(change.verdict == .better && change.wholePercent == 3 && change.earlierDay == day(30))

    entries.append(lifted("bench", "3", day(100), .kg(85), 3, sets: 1))
    bests = LiftBests(entries, exercises: lifts)
    #expect(weights() == [1: .kg(85), 3: .kg(85), 5: .kg(82.5)])
    #expect(bests.card("bench", today: day(100)).lately?.recent == 96.25)
}

@Test func b3RunnerWithoutARace() {
    let old = typed("old", day(0), .k5, 24 * 60 + 10, .race)
    let today = day(2200)
    let records = RunRecords(
        efforts: [effort("new", day(2190), [.k5: 29 * 60 + 40, .mile: 8 * 60 + 12])], typed: [old])
    let card = records.card(.k5, today: today)
    #expect(card.best?.id == "old" && card.bestInYear?.id == "new" && card.next == 29 * 60 + 30)
    #expect(records.card(.mile, today: today).next == 8 * 60 + 5)
    // Gone while something else comes first.
    for state in [
        CardState(isSore: true), CardState(isIll: true), CardState(hasRace: true), CardState(timeOff: .still),
        CardState(timeOff: .backSince(day(2173))),
    ] {
        #expect(records.card(.k5, today: today, state: state).next == nil)
    }
    #expect(records.card(.k5, today: today, state: CardState(timeOff: .backSince(day(2172)))).next != nil)
}

@Test func b4EasyRunsOnly() throws {
    func runs(_ from: Int, pace: Double, heartRate: Double) -> [EasyEffort] {
        (0..<7).map {
            EasyEffort(day: day(from + $0 * 3), minutes: pace * 6 / 60, meters: 6000, heartRate: heartRate)
        }
    }
    let new = runs(80, pace: 410, heartRate: 141)
    let config = RecordConfig()
    let change = try #require(
        config.easyPace(new + runs(20, pace: 428, heartRate: 143), today: day(100)))
    #expect(change.verdict == .better && change.wholePercent == 4)
    #expect(config.easyPace(new + runs(20, pace: 428, heartRate: 150), today: day(100)) == nil)
    #expect(config.easyPaceNow(new, today: day(100)) == 410)
}

// Too little to go by, and the days on which comparing would push somebody.
@Test func easyRunsAreNotComparedWhenTheyShouldNotBe() {
    func run(_ on: Int, minutes: Double = 41, meters: Double = 6000, heartRate: Double? = 141) -> EasyEffort {
        EasyEffort(day: day(on), minutes: minutes, meters: meters, heartRate: heartRate)
    }
    let config = RecordConfig()
    let (before, now) = ([20, 30, 40].map { run($0) }, [80, 90, 100].map { run($0) })
    func change(_ runs: [EasyEffort], _ state: CardState = CardState()) -> Change? {
        config.easyPace(runs, today: day(100), state: state)
    }
    #expect(change(before + now)?.verdict == .aboutTheSame)
    // A third run that is too short, or whose heart rate or distance nobody knows, is none.
    for third in [run(100, minutes: 19), run(100, heartRate: nil), run(100, meters: 0)] {
        let runs = now.dropLast() + [third]
        #expect(change(before + runs) == nil && config.easyPaceNow(Array(runs), today: day(100)) == nil)
    }
    #expect(change(before + now, CardState(isSore: true)) == nil)
    #expect(change(before + now, CardState(timeOff: .still)) == nil)
    // Back for two weeks: the runs from before the break are no measure for these.
    let back = CardState(timeOff: .backSince(day(86)))
    #expect(change(before + now, back) == nil)
    #expect(config.easyPaceNow(now, today: day(100), state: back) == nil)
    // Being ill only takes the next mark away.
    #expect(change(before + now, CardState(isIll: true)) != nil)
}

@Test func b5Walker() {
    let config = RecordConfig()
    let walks = [ActiveSession(day: day(90), minutes: 42), ActiveSession(day: day(20), minutes: 60)]
    #expect(config.nextMinutes(walks, today: day(100)) == 45)
    #expect(config.nextMinutes(walks + [.init(day: day(99), minutes: 45)], today: day(100)) == 50)
    for state in [
        CardState(isSore: true), CardState(isIll: true), CardState(timeOff: .still),
        CardState(timeOff: .backSince(day(73))),
    ] { #expect(config.nextMinutes(walks, today: day(100), state: state) == nil) }
    #expect(config.nextMinutes(walks, today: day(100), state: CardState(timeOff: .backSince(day(72)))) == 45)
    #expect(config.nextMinutes(walks, today: day(100), state: CardState(isCutting: true)) == 45)

    let weeks = (0..<4).flatMap {
        [
            ActiveSession(day: day(20 + $0 * 7), minutes: 70),
            ActiveSession(day: day(76 + $0 * 7), minutes: 95),
        ]
    }
    #expect(
        config.weeklyMinutes(weeks, historyStart: day(0), today: day(100)) == .init(recent: 95, earlier: 70))
    // Not known isn't zero.
    #expect(config.weeklyMinutes(weeks, historyStart: day(40), today: day(100)).earlier == nil)
    #expect(
        config.weeklyMinutes(weeks, historyStart: day(74), today: day(100))
            == .init(recent: nil, earlier: nil))
    for state in [
        CardState(isSore: true), CardState(timeOff: .still), CardState(timeOff: .backSince(day(18))),
    ] {
        #expect(
            config.weeklyMinutes(weeks, historyStart: day(0), today: day(100), state: state)
                == .init(recent: 95, earlier: nil))
    }
}

@Test func theLongestRunIsKnownAndRecent() {
    func run(_ id: String, _ on: Int, _ meters: Double, answer: Bool? = nil) -> RunEffort {
        effort(id, day(on), [:], meters: meters, answer: answer)
    }
    let runs = [
        run("old", 0, 21_000), run("new", 500, 16_000), run("wrong", 510, 30_000, answer: false),
        run("unknown", 520, 0),
    ]
    #expect(RecordConfig().longestRuns(runs, today: day(530)).map(\.workoutID) == ["new", "old"])
    #expect(RecordConfig().longestRuns([run("unknown", 520, 0)], today: day(530)).isEmpty)
}

@Test func b6Track() {
    let before = effort("before", day(0), [.mile: 451])
    var laps = effort("laps", day(60), [.mile: 429])
    var records = RunRecords(efforts: [laps, before])
    #expect(records.results(.mile).last?.status == .asks(comparedWith: 451_000))
    #expect(records.card(.mile, today: day(60)).best?.id == "before" && records.line(for: "laps") == nil)

    laps.answer = true
    #expect(RunRecords(efforts: [before, laps]).card(.mile, today: day(60)).best?.id == "laps")
    laps.answer = false
    records = RunRecords(efforts: [before, laps], typed: [typed("typed", day(60), .mile, 447)])
    let best = records.card(.mile, today: day(60)).best
    #expect(best?.milliseconds == 447_000 && best?.method == .handTimed)
}

@Test func b7RaceMeasuredLong() {
    let race = effort("race", day(0), [.k10: 49 * 60 + 35])
    let official = typed("clock", day(0), .k10, 50 * 60 + 20, .race, run: "race")
    let training = effort("training", day(60), [.k10: 49 * 60 + 50])
    let records = RunRecords(efforts: [race, training], typed: [official])
    #expect(records.results(.k10).map(\.status) == [.counts, .replaced, .counts])
    #expect(records.card(.k10, today: day(60)).best?.id == "clock")
    #expect(records.line(for: "training") == nil)
    // 2% faster is enough.
    let faster = effort("faster", day(70), [.k10: 49 * 60 + 19])
    #expect(
        RunRecords(efforts: [race, faster], typed: [official]).card(.k10, today: day(70)).best?.id == "faster"
    )
}

@Test func b8AndB10OverALimit() {
    let sprints = RunRecords(
        efforts: [],
        typed: [
            typed("1", day(0), .m200, 35), typed("2", day(20), .m200, 33.4, over: true),
        ])
    #expect(sprints.results(.m200).count == 2 && sprints.line(for: "2") == nil)

    let runs = [
        effort("1", day(0), [.k10: 3700]), effort("2", day(10), [.k10: 3650]),
        effort("3", day(20), [.k10: 3600]),
    ]
    let before = RunRecords(efforts: runs)
    let after = RunRecords(efforts: runs + [effort("4", day(30), [.k10: 3520], meters: 12_500, over: true)])
    #expect(after.results(.k10).last?.milliseconds == 3_520_000 && after.line(for: "4") == nil)
    #expect(after.card(.k10, today: day(30)).next == before.card(.k10, today: day(30)).next)
    let over = effort("4", day(30), [.k10: 3520], meters: 12_500, over: true)
    #expect(RecordConfig().longestRuns(runs + [over], today: day(30)).map(\.workoutID) == ["4"])
}

@Test func b9OnlyLooksLikeARecord() throws {
    func jump(_ id: String, _ on: Int, _ cm: Double, _ kind: JumpKind = .handsOnHips) -> JumpResult {
        JumpResult(
            id: id, day: day(on), kind: kind, method: .phoneApp, milli: Int((cm * 1000).rounded()), unit: .cm)
    }
    let records = JumpRecords([
        jump("1", 0, 37.6), jump("2", 3, 38), jump("3", 7, 37.2), jump("arms", 8, 44.5, .armsSwinging),
        jump("4", 21, 38.6), jump("5", 63, 40.2),
    ])
    #expect(records.line(for: "arms")?.kind == .startingPoint)
    #expect(records.line(for: "4") == nil)
    #expect(records.line(for: "5")?.kind == .newBest)
    let change = try #require(records.card(.handsOnHips, .phoneApp, today: day(63)).lately)
    #expect(change.verdict == .better && change.wholePercent == 6)
}

@Test func b11DuringACut() {
    let bests = LiftBests(
        [lifted("squat", "1", day(0), .kg(100), 5), lifted("squat", "2", day(60), .kg(100), 5)],
        exercises: lifts)
    var track = LiftTrack(weight: .kg(100))
    track.last = .init(date: day(60), sets: [LiftSetResult(planned: .kg(97.5), reps: 5)])
    let book = LiftBook(
        exercises: lifts, workouts: [LiftWorkout(id: "A", slots: [slot("squat")])], tracks: ["squat": track],
        gym: kgGym)
    #expect(bests.card("squat", book: book, today: day(60)).next == .kg(100))
    let card = bests.card("squat", book: book, today: day(60), state: CardState(isCutting: true))
    #expect(card.next == nil && card.lately?.verdict == .aboutTheSame)
    #expect(card.holding?.weight == .kg(100) && card.holding?.reps == 5)
}

// What must never count as a road best.
@Test func treadmillAndUnknownRunsAreNoRoadBest() {
    let records = RunRecords(
        efforts: [
            effort("belt", day(0), [.k5: 1500], indoor: true),
            effort("unknown", day(1), [.k5: 1500], indoor: nil),
        ],
        typed: [typed("typo", day(2), .k5, 300), typed("short", day(2), .m400, 60, .watch)])
    #expect(records.card(.k5, today: day(3)).best == nil)
    #expect(records.card(.k5, treadmill: true, today: day(3)).best?.id == "belt")
    #expect(records.card(.m400, today: day(3)).best == nil)
}

@Test func anOldBestLeavesRoomForABestInAYear() {
    let runs = [
        effort("old", day(0), [.mile: 400]), effort("1", day(800), [.mile: 460], answer: true),
        effort("2", day(810), [.mile: 451]),
    ]
    #expect(RunRecords(efforts: runs).line(for: "2")?.kind == .bestInAYear)
    // Under 1% is what a watch can be off by.
    let close = runs.dropLast() + [effort("2", day(810), [.mile: 456])]
    #expect(RunRecords(efforts: Array(close)).line(for: "2") == nil)
}

// A real sprint is faster than 2:10 a km, and must not be taken for an error.
@Test func aTypedSprintCountsButNotATypo() {
    let records = RunRecords(
        efforts: [],
        typed: [typed("real", day(0), .m100, 11.8, .race), typed("typo", day(1), .m100, 1.18, .race)])
    #expect(records.card(.m100, today: day(2)).best?.id == "real")
    #expect(records.results(.m100).last?.status == .impossible)
}

/// An older typed or imported result is history enough for a new best. One of the same day isn't older.
@Test func oneOlderTypedOrImportedResultIsHistory() {
    func run(_ on: LocalDate) -> RecordLine.Kind? {
        RunRecords(
            efforts: [effort("new", day(10), [.k5: 1500], indoor: false, answer: true)],
            typed: [typed("old", on, .k5, 1620, .race, run: "other")]
        ).line(for: "new")?.kind
    }
    #expect(run(day(0)) == .newBest && run(day(10)) == nil)
    func lift(_ on: LocalDate, _ origin: LiftedExercise.Origin) -> RecordLine.Kind? {
        LiftBests(
            [
                lifted("bench", "old", on, .kg(70), 5, origin: origin),
                lifted("bench", "new", day(10), .kg(75), 5),
            ], exercises: lifts
        ).line(for: "new")?.kind
    }
    #expect(lift(day(0), .imported) == .newBest && lift(day(0), .typed) == .newBest)
    #expect(lift(day(10), .typed) == nil && lift(day(0), .logged) == nil)
}

/// Years of old runs come in at once. A step that another run bears out isn't asked about, and one that stands
/// alone still is. A new run is always asked about.
@Test func anOldRunThatAnotherOneBearsOutIsNoError() {
    func status(_ times: [Double], from before: Bool = true) -> [RunResult.Status] {
        let efforts = times.enumerated().map { index, time in
            var run = effort("\(index)", day(index * 30), [.k5: Int(time)])
            run.isFromBefore = before
            return run
        }
        return RunRecords(efforts: efforts).results(.k5).map(\.status)
    }
    #expect(status([1800, 1700, 1500, 1520]).allSatisfy { $0 == .counts })
    let open = RunResult.Status.asks(comparedWith: 1_800_000)
    #expect(status([1800, 1500, 1700]) == [.counts, open, open])
    #expect(status([1800, 1500, 1520], from: false).dropFirst().allSatisfy { $0 != .counts })
}
