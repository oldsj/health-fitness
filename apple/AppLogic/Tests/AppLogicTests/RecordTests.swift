import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

/// Health's distances, which can stop working, and remember what was asked for.
private actor FakeDistances: DistanceSource {
    struct Locked: Error {}
    let source: InventedDistances
    private(set) var asked: [UUID] = []
    private var left = Int.max

    init(_ workouts: [HealthWorkout]) { source = InventedDistances(workouts) }
    func stop(after count: Int) { left = count }
    func distances(of workout: UUID) throws -> [DistanceSample]? {
        guard left > 0 else { throw Locked() }
        left -= 1
        asked.append(workout)
        return source.distances(of: workout)
    }
}

extension Phone {
    fileprivate func readRuns(_ source: any DistanceSource, days: Int? = nil) async throws {
        try await EffortImport(into: store, from: source).run(days: days, now: now, in: zone)
    }
    fileprivate func efforts() throws -> [SavedRunEffort] {
        try store.read { try $0.all(SavedRunEffort.self) }.map(\.body)
    }
    fileprivate func records(areRunsRead: Bool = true) throws -> RecordLog {
        let known = try known()
        return try store.read { try RecordLog($0, known, Lifting($0), areRunsRead: areRunsRead) }
    }
    /// The app is closed and opened again.
    fileprivate func reopened() throws -> Phone { try Phone(reopening: self) }

    private init(reopening phone: Phone) throws {
        (url, store, file) = (phone.url, try Store(url: phone.url, as: .phone), phone.file)
    }

    /// A run of just this distance, some days ago.
    @discardableResult
    fileprivate func run(
        _ ago: Int, _ distance: RunDistance, _ seconds: Double, indoor: Bool? = false, effort: Double? = nil
    ) throws -> RecordID {
        let start = now.addingTimeInterval(Double(-ago) * 86_400 - 7_200)
        let day = Day(today.adding(days: -ago))
        return try store.make(start.addingTimeInterval(seconds)) { writer in
            let id = try writer.save(
                Store::Workout(
                    type: "run", startedAt: Moment(start), endedAt: Moment(start.addingTimeInterval(seconds)),
                    day: day, tz: zone.identifier, sourceBundle: "com.example.runs", indoor: indoor,
                    km: distance.meters / 1000, effort: effort, effortSource: effort == nil ? nil : .user))
            try writer.save(
                SavedRunEffort(
                    workoutUUID: id, day: day, methodVersion: EffortImport.method, trusted: true,
                    indoor: indoor, efforts: [.init(what: distance.rawValue, seconds: seconds)]))
            return id
        }
    }
    fileprivate func answer(_ id: RecordID, notARecord: Bool) throws {
        try store.write(now: now) {
            try $0.answer(Question.notARecord, .bool(notARecord), on: today, about: id)
        }
    }
}

extension Store {
    fileprivate func make<Value>(_ now: Date, _ body: (Writer) throws -> Value) throws -> Value {
        var value: Value?
        try write(now: now) { value = try body($0) }
        return value!
    }
}

extension RecordLog {
    fileprivate func best(_ distance: RunDistance, isTreadmill: Bool = false) -> RecordRow.Value? {
        card(.run(distance, isTreadmill: isTreadmill))?.best?.value
    }
}

private func run(_ ago: Int, copy: Bool = false) -> HealthWorkout {
    let start = now.addingTimeInterval(Double(-ago) * 86_400 + (copy ? 60 : 0))
    return HealthWorkout(
        id: UUID(), kind: .run, start: start, end: start.addingTimeInterval(1_800), timeZone: zone,
        source: copy ? "com.example.runs" : "com.apple.health", isIndoor: false, km: 5.2, activeMinutes: 30)
}

// MARK: Reading runs

/// Newest first, one at a time. It stops when Health does, goes on from there, and never reads a run twice.
@Test func bestStretchesAreReadOnceAndGoOn() async throws {
    let phone = try Phone()
    // One of them is there twice.
    let runs = [run(1), run(3), run(3, copy: true), run(9), run(30), run(300)]
    try await phone.read(FakeHealth(runs))
    try await phone.readOlder(FakeHealth(runs), InventedNights(.nothing, now: now, calendar: calendar))
    let source = FakeDistances(runs)

    await source.stop(after: 2)
    await #expect(throws: FakeDistances.Locked.self) { try await phone.readRuns(source) }
    #expect(await source.asked == [runs[0].id, runs[1].id])
    #expect(try phone.efforts().count == 2)
    #expect(
        try phone.efforts().allSatisfy {
            $0.trusted && $0.efforts.map(\.what) == ["run_1k", "run_5k", "run_mile"]
        })

    await source.stop(after: .max)
    try await phone.reopened().readRuns(source, days: 90)
    try await phone.readRuns(source)
    try await phone.readRuns(source)
    #expect(await source.asked == [0, 1, 3, 4, 5].map { runs[$0].id })
}

@Test func aRunThatLeavesHealthTakesItsTimesWithIt() async throws {
    let phone = try Phone()
    let runs = [run(1), run(3)]
    let health = FakeHealth(runs)
    try await phone.read(health)
    try await phone.readRuns(InventedDistances(runs))
    #expect(try phone.efforts().count == 2)
    await health.delete(runs[0].id)
    try await phone.read(health)
    #expect(try phone.efforts().map(\.workoutUUID) == [RecordID(runs[1].id)])
}

@Test func timesFromAnOlderMethodAreWorkedOutAgain() async throws {
    let phone = try Phone()
    let runs = [run(5), run(6)]
    try await phone.read(FakeHealth(runs))
    func save(_ run: HealthWorkout, method: Int) throws {
        try phone.store.write(now: now) {
            try $0.save(
                SavedRunEffort(
                    workoutUUID: RecordID(run.id), day: Day(today), methodVersion: method, trusted: false,
                    indoor: nil, efforts: []))
        }
    }
    // One from this method that couldn't be trusted, and one from a newer version of the app.
    try save(runs[0], method: EffortImport.method)
    try save(runs[1], method: EffortImport.method + 1)
    let source = FakeDistances(runs)
    try await phone.readRuns(source)
    #expect(await source.asked.isEmpty)
    let open = try phone.store.read {
        try $0.runsWithoutEfforts(method: EffortImport.method + 1, fresh: Day(today))
    }
    #expect(open.map(\.id) == [RecordID(runs[0].id)])
}

// MARK: What counts

@Test func aTreadmillAndARunOfAnUnknownPlaceAreNoRoadBest() throws {
    let phone = try Phone()
    try phone.run(20, .k5, 1_700)
    try phone.run(10, .k5, 1_650, indoor: true)
    let unknown = try phone.run(5, .k5, 1_600, indoor: nil)
    let log = try phone.records()
    #expect(log.best(.k5) == .time(milliseconds: 1_700_000))
    #expect(log.best(.k5, isTreadmill: true) == .time(milliseconds: 1_650_000))
    #expect(log.card(.run(.k5, isTreadmill: false))?.question?.row.about == unknown)
}

/// It stays out until someone says that it is right, also after the app was closed.
@Test func aTimeThatLooksTooFastWaitsForAnAnswer() throws {
    let phone = try Phone()
    for ago in [40, 30, 20] { try phone.run(ago, .k5, 1_700) }
    let fast = try phone.run(1, .k5, 1_500)
    for log in [try phone.records(), try phone.reopened().records()] {
        #expect(log.best(.k5) == .time(milliseconds: 1_700_000))
        guard case .asks(let row, let old) = log.note(on: fast)?.what else {
            Issue.record("not asked")
            return
        }
        #expect(row.about == fast && old == 1_700_000)
    }
    try phone.answer(fast, notARecord: true)
    #expect(try phone.reopened().records().best(.k5) == .time(milliseconds: 1_700_000))
    #expect(try phone.records().note(on: fast)?.what == .notARecord)
    // The last answer counts.
    try phone.answer(fast, notARecord: false)
    #expect(try phone.reopened().records().best(.k5) == .time(milliseconds: 1_500_000))
}

@Test func nothingIsSaidAboutAnOldRunOrBeforeAllOfThemWereRead() throws {
    let phone = try Phone()
    for ago in [40, 30] { try phone.run(ago, .k5, 1_700) }
    let old = try phone.run(15, .k5, 1_670)
    let new = try phone.run(0, .k5, 1_640)
    #expect(try phone.records(areRunsRead: false).note(on: new) == nil)
    let log = try phone.records()
    #expect(log.note(on: old) == nil)
    guard case .line(let line) = log.note(on: new)?.what else {
        Issue.record("no line")
        return
    }
    #expect(line.kind == .newBest)
    // The one 13 days before said it already.
    let again = try Phone()
    for ago in [40, 30] { try again.run(ago, .k5, 1_700) }
    try again.run(13, .k5, 1_670)
    #expect(try again.records().note(on: again.run(0, .k5, 1_640)) == nil)
}

/// Such a run is in the list, and it is the best. Nothing more is made of it.
@Test func nothingIsSaidAboutARunOverALimit() throws {
    func isSaid(_ prepare: (Phone) throws -> Void) throws -> Bool {
        let phone = try Phone()
        for ago in [40, 30, 20] { try phone.run(ago, .k5, 1_700) }
        try prepare(phone)
        let new = try phone.run(0, .k5, 1_660)
        let log = try phone.records()
        #expect(log.best(.k5) == .time(milliseconds: 1_660_000))
        return log.note(on: new) != nil
    }
    #expect(try isSaid { _ in })
    #expect(
        try !isSaid { phone in try phone.store.write(now: now) { try $0.saveFeel(.ill, on: Day(today)) } })
    #expect(
        try !isSaid { phone in
            let knee = try phone.openKnee()
            try phone.checkIn(knee, during: 6, at: now)
        })
    #expect(
        try !isSaid { phone in
            // The day's own cap was 4 km.
            try phone.store.write(now: now) { writer in
                var pick = try Known(writer.reader, health: phone.file.state.health, now: now, in: zone)
                    .decide()
                pick.isDone = false
                pick.limits.maxRunKm = 4
                try writer.keep(
                    pick, Known(writer.reader, health: phone.file.state.health, now: now, in: zone))
            }
        })
}

// MARK: Lifts and typed results

/// "Save as a record" switched off takes only that exercise's best away. The lift stays as it was logged.
@Test func aLiftThatIsNoRecordStaysInTheLog() throws {
    let phone = try Phone()
    try InventedRecords.save(into: phone.store, now: now, calendar: calendar)
    let bench = RecordKey.lift(KnownExercise.all.first { $0.name == "Bench press" }!.id.text)
    let lift = try #require(try phone.store.read { try Lifting($0) }.past.first)
    let before = try phone.store.read { try $0.lift(lift.id) }
    let log = try phone.records()
    let note = try #require(log.note(on: lift.id))
    guard case .line(let line) = note.what else {
        Issue.record("no line")
        return
    }
    #expect(line.kind == .newBest && note.key == bench)
    #expect(log.card(bench)?.best?.value == .lift(.kg(82.5), reps: 5, isSeconds: false))

    try phone.answer(note.about, notARecord: true)
    let after = try phone.reopened().records()
    #expect(after.card(bench)?.best?.value == .lift(.kg(80), reps: 5, isSeconds: false))
    #expect(after.card(bench)?.rows.count == log.card(bench)?.rows.count)
    #expect(after.note(on: lift.id)?.what == .notARecord)
    #expect(try phone.store.read { try $0.lift(lift.id) } == before)
}

@Test func aTypedResultIsSavedCorrectedAndDeleted() throws {
    let phone = try Phone()
    var draft = ResultDraft(.run(.m100), on: today, unit: .lb)
    #expect(draft.saved() == nil)
    draft.milli = RunDistance.m100.milliseconds("1.18")
    #expect(draft.saved() == nil)
    draft.milli = RunDistance.m100.milliseconds("11.8")
    let id = try phone.store.make(now) { try $0.save(#require(draft.saved())) }
    #expect(try phone.records().best(.m100) == .time(milliseconds: 11_800))

    let saved = try #require(try phone.records().result(id.text))
    var again = try #require(ResultDraft(saved, unit: .lb))
    #expect(again.milli == 11_800)
    again.milli = RunDistance.m100.milliseconds("12,05")
    try phone.store.write(now: now) { try $0.save(#require(again.saved()), id: id) }
    #expect(try phone.records().best(.m100) == .time(milliseconds: 12_050))
    try phone.store.write(now: now) { try $0.delete(SavedResult.self, id) }
    #expect(try phone.records().cards.isEmpty)
}

@Test func aTypedTimeIsReadAsItWasMeant() {
    #expect(
        RunDistance.k5.milliseconds("24:05") == 1_445_000 && RunDistance.k5.milliseconds("2405") == 1_445_000)
    #expect(
        RunDistance.half.milliseconds("1:52:10") == 6_730_000
            && RunDistance.half.milliseconds("15210") == 6_730_000)
    #expect(RunDistance.m400.milliseconds("1:05.3") == 65_300)
    for text in ["", "24", "24:5", "24:75", "1:2:3:4", "a", "24:05:"] {
        #expect(RunDistance.k5.milliseconds(text) == nil)
    }
}

// MARK: The one rule

/// Records come from training and never shape it: the pick, the week, the next lift with its weights, and every limit
/// are the same with a whole history of records, without any, and whatever was said about them.
@Test(arguments: [InventedHealth.Person.runner, .lifter, .newRunner])
func aPickIsTheSameWithAndWithoutRecords(_ person: InventedHealth.Person) async throws {
    let phone = try Phone()
    let health = InventedHealth(person, now: now, calendar: calendar)
    try await phone.read(health)
    _ = try phone.start()
    func day() throws -> (Recommendation, NextLift?, History, OwnWorkouts) {
        let known = try phone.known()
        let pick = known.decide()
        let lift = try phone.store.read { try $0.nextLift(Lifting($0), for: pick, now: now) }
        return (pick, lift, known.history, known.ownWorkouts())
    }
    let before = try day()

    try await phone.readRuns(InventedDistances(health.all))
    try phone.store.write(now: now) { writer in
        for (index, workout) in health.all.enumerated() {
            try writer.answer(
                Question.notARecord, .bool(index.isMultiple(of: 2)), on: today, about: RecordID(workout.id))
        }
        let exercise = try #require(try Lifting(writer.reader).exercises.keys.min())
        for ago in [0, 1, 3, 40] {
            let day = Day(today.adding(days: -ago))
            for (what, milli, unit) in [
                ("run_marathon", 9_000_000, SavedResult.Unit.s), ("run_1k", 170_000, .s),
                ("jump_cmj", 90_000, .cm),
            ] {
                try writer.save(
                    SavedResult(day: day, what: what, valueMilli: milli, unit: unit, method: "other"))
            }
            try writer.save(
                SavedResult(
                    day: day, what: "lift_own", valueMilli: 300_000, unit: .kg, reps: 5, method: "lifted",
                    exerciseID: exercise))
        }
    }
    #expect(try !phone.records().cards.isEmpty)

    let after = try day()
    #expect(after.0 == before.0)
    #expect(after.1 == before.1)
    #expect(after.2 == before.2)
    #expect(after.3 == before.3)
}
