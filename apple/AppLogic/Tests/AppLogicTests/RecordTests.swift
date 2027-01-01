import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

/// Health's distances, which can stop working, and remember what was asked for.
actor FakeDistances: DistanceSource {
    struct Broken: Error {}
    let source: InventedDistances
    private var asked: [UUID] = []
    private var left = Int.max
    /// Runs that give an error, and runs whose samples haven't come in.
    private var broken: Set<UUID> = []
    private var empty: Set<UUID> = []

    init(_ workouts: [HealthWorkout]) { source = InventedDistances(workouts) }
    func lock(after count: Int) { left = count }
    func set(broken: [HealthWorkout] = [], empty: [HealthWorkout] = []) {
        (self.broken, self.empty) = (Set(broken.map(\.id)), Set(empty.map(\.id)))
    }
    /// What was asked for since the last time.
    func newlyAsked() -> [UUID] {
        defer { asked = [] }
        return asked
    }
    func distances(of workout: UUID) throws -> [DistanceSample]? {
        guard left > 0 else { throw HealthIsLocked() }
        left -= 1
        asked.append(workout)
        if broken.contains(workout) { throw Broken() }
        return empty.contains(workout) ? [] : source.distances(of: workout)
    }
}

extension Phone {
    fileprivate func readRuns(_ source: any DistanceSource, days: Int? = nil) async throws {
        try await EffortImport(into: store, from: source, file: file).run(days: days, now: now, in: zone)
    }
    fileprivate func areRunsRead() throws -> Bool {
        try store.read { try EffortImport.isDone($0, file.state) }
    }
    fileprivate func efforts() throws -> [SavedRunEffort] {
        try store.read { try $0.all(SavedRunEffort.self) }.map(\.body)
    }
    fileprivate func records(areRunsRead: Bool = true) throws -> RecordLog {
        try RecordLog(store, known(), store.read { try Lifting($0) }, areRunsRead: areRunsRead)
    }
    /// The app is closed and opened again.
    fileprivate func reopened() throws -> Phone { try Phone(reopening: self) }

    private init(reopening phone: Phone) throws {
        let store = try Store(url: phone.url, as: .phone)
        (url, self.store) = (phone.url, store)
        file = LocalStateFile(beside: phone.url, of: store, now: now)
    }

    /// A run of just this distance, some days ago.
    ///
    /// - Parameter readAfter: The app first saw it so many days later. For the years that come in at once, that is today.
    @discardableResult
    fileprivate func run(
        _ ago: Int, _ distance: RunDistance, _ seconds: Double, indoor: Bool? = false, effort: Double? = nil,
        readAfter: Int = 0
    ) throws -> RecordID {
        let start = now.addingTimeInterval(Double(-ago) * 86_400 - 7_200)
        let day = Day(today.adding(days: -ago))
        let read = min(now, start.addingTimeInterval(seconds + Double(readAfter) * 86_400))
        return try store.make(read) { writer in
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
    /// `nil` takes it back.
    fileprivate func answer(_ id: RecordID, notARecord: Bool?) throws {
        try store.write(now: now) {
            try $0.answer(
                Question.notARecord, notARecord.map(JSON.bool) ?? .string("open"), on: today, about: id)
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

    await source.lock(after: 2)
    await #expect(throws: HealthIsLocked.self) { try await phone.readRuns(source) }
    #expect(await source.newlyAsked() == [runs[0].id, runs[1].id])
    #expect(try phone.efforts().count == 2)
    #expect(
        try phone.efforts().allSatisfy {
            $0.trusted && $0.efforts.map(\.what) == ["run_1k", "run_5k", "run_mile"]
        })

    #expect(try !phone.areRunsRead())

    await source.lock(after: .max)
    try await phone.reopened().readRuns(source, days: 90)
    try await phone.readRuns(source)
    try await phone.readRuns(source)
    #expect(await source.newlyAsked() == [3, 4, 5].map { runs[$0].id })
    #expect(try phone.areRunsRead())
}

/// Its samples can come in long after the run, from the watch or another device. Until then it isn't asked for at
/// every launch.
@Test func aRunWithoutSamplesGetsLaterChances() async throws {
    let phone = try Phone()
    let runs = [run(9), run(20), run(30)]
    try await phone.read(FakeHealth(runs))
    let days = FakeDays([EffortImport.kind: 40])
    func readValues(at time: Date) async throws {
        try await PastImport(
            into: phone.store, workouts: FakeHealth(runs),
            nights: InventedNights(.nothing, now: now, calendar: calendar),
            days: days, file: phone.file, own: "com.example.app"
        ).readOlder(now: time, in: zone)
    }
    try await readValues(at: now)
    // Nobody ever read a night, and still every run is here.
    let older = try #require(phone.file.state.older)
    #expect(older.hasAllWorkouts && older.finishedAt == nil)

    let source = FakeDistances(runs)
    await source.set(empty: runs)
    try await phone.readRuns(source)
    _ = await source.newlyAsked()
    try await phone.readRuns(source)
    #expect(await source.newlyAsked().isEmpty)
    #expect(try phone.efforts().allSatisfy { !$0.trusted })

    // Distances came in for one day. That run is asked for once more, whatever comes of it. They are looked at once a
    // day.
    await days.add(EffortImport.kind, 20, 5.2)
    try await readValues(at: now.addingTimeInterval(86_400))
    for _ in 0..<2 { try await phone.reopened().readRuns(source) }
    #expect(await source.newlyAsked() == [runs[1].id])

    // "Read Apple Health again" is about all of them, also if the app is closed halfway.
    await source.set()
    let again = try phone.reopened()
    try again.file.update { $0.efforts?.readAgain() }
    await source.lock(after: 1)
    await #expect(throws: HealthIsLocked.self) { try await again.readRuns(source) }
    await source.lock(after: .max)
    try await again.reopened().readRuns(source)
    #expect(await source.newlyAsked() == runs.map(\.id))
    #expect(try phone.efforts().allSatisfy(\.trusted))
}

/// Neither now nor at the next launches. It is asked for a few times more, after all the others.
@Test func aRunThatCannotBeReadHoldsUpNoOther() async throws {
    let phone = try Phone()
    let runs = [run(9), run(20), run(30), run(40), run(50)]
    try await phone.read(FakeHealth(runs))
    let source = FakeDistances(runs)
    await source.set(broken: [runs[0], runs[4]])
    try await phone.readRuns(source)
    #expect(try phone.efforts().count == 3 && phone.areRunsRead())
    for _ in 0..<4 { try await phone.reopened().readRuns(source) }
    #expect(await source.newlyAsked() == (runs + [runs[0], runs[4], runs[0], runs[4]]).map(\.id))

    // Three in a row are a problem of Health itself. The next time begins with those behind them.
    let other = try Phone()
    try await other.read(FakeHealth(runs))
    await source.set(broken: Array(runs[0...2]))
    await #expect(throws: FakeDistances.Broken.self) { try await other.readRuns(source) }
    #expect(try !other.areRunsRead())
    try await other.reopened().readRuns(source)
    #expect(try other.efforts().count == 2 && other.areRunsRead())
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
    #expect(await source.newlyAsked().isEmpty)
    let open = try phone.store.read { try $0.runsWithoutEfforts(method: EffortImport.method + 1) }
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

/// The switch off and on again, or "Undo", is no new question about a time that the user said is right.
@Test func takingNotARecordBackRestoresWhatWasSaidBefore() throws {
    let phone = try Phone()
    for ago in [40, 30, 20] { try phone.run(ago, .k5, 1_700) }
    let fast = try phone.run(1, .k5, 1_500)
    func row() throws -> RecordRow? {
        try phone.records().card(.run(.k5, isTreadmill: false))?.rows.first { $0.about == fast }
    }
    #expect(try row()?.answer == nil)
    try phone.answer(fast, notARecord: false)
    #expect(try phone.records().note(on: fast)?.answer == true)
    for _ in 0..<2 {
        try phone.answer(fast, notARecord: true)
        let off = try #require(try row())
        #expect(off.answer == false && off.answerBefore == true)
        try phone.answer(fast, notARecord: off.answerBefore.map { !$0 })
        let log = try phone.records()
        #expect(log.best(.k5) == .time(milliseconds: 1_500_000))
        #expect(log.card(.run(.k5, isTreadmill: false))?.question == nil)
    }
}

/// Years of runs come in at once. Those without a place are asked about once, all together, and none of them counts
/// before that.
@Test func oldRunsOfAnUnknownPlaceAreOneQuestion() throws {
    let phone = try Phone()
    for ago in [600, 400, 300, 40] { try phone.run(ago, .k5, 1_700, readAfter: ago) }
    let old = try [500, 200, 100].map { try phone.run($0, .k5, 1_680, indoor: nil, readAfter: $0) }
    // One of this week still asks for itself.
    let new = try phone.run(2, .k5, 1_600, indoor: nil)
    let road = RecordKey.run(.k5, isTreadmill: false)
    func say(_ place: RunPlace?, _ runs: [RecordID]) throws {
        try phone.store.write(now: now) { try $0.say(place, of: runs, on: today) }
    }

    #expect(try phone.records(areRunsRead: false).unplaced.isEmpty)
    let open = try phone.records()
    #expect(open.unplaced == old && open.card(road)?.question?.row.about == new)
    #expect(open.best(.k5) == .time(milliseconds: 1_700_000))
    #expect(open.card(road)?.rows.contains { old.contains($0.about!) } == false)

    try say(.outside, old)
    let outside = try phone.reopened().records()
    #expect(outside.unplaced.isEmpty && outside.best(.k5) == .time(milliseconds: 1_680_000))
    #expect(outside.card(road)?.question?.row.about == new)

    // One of them was on a treadmill after all.
    try say(.treadmill, [old[1]])
    let moved = try phone.records()
    #expect(moved.card(.run(.k5, isTreadmill: true))?.rows.map(\.about) == [old[1]])
    #expect(moved.card(road)?.rows.contains { $0.about == old[1] } == false)
    try say(nil, old)
    #expect(try phone.records().unplaced == old)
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

/// Being ill or a sore spot holds a line back for as long as it lasts. If nobody could see it in its week, the next
/// best isn't kept quiet because of it.
@Test func aBestThatWasHeldBackWasNotSaid() throws {
    func isSaid(ill days: ClosedRange<Int>? = nil, readAfter: Int) throws -> Bool {
        let phone = try Phone()
        for ago in [40, 30] { try phone.run(ago, .k5, 1_700) }
        try phone.run(12, .k5, 1_670, readAfter: readAfter)
        if let days {
            func day(_ ago: Int) -> Day { Day(today.adding(days: -ago)) }
            func time(_ ago: Int) -> Date { now.addingTimeInterval(Double(-ago) * 86_400) }
            try phone.store.write(now: time(days.upperBound)) {
                try $0.saveFeel(.ill, on: day(days.upperBound))
            }
            let well = days.lowerBound - 1
            try phone.store.write(now: time(well)) {
                try $0.takeBack(
                    $0.reader.openReports(), because: .passed, undoMinutes: 5, today: day(well))
            }
        }
        let new = try phone.run(0, .k5, 1_640)
        return try phone.records().note(on: new) != nil
    }
    #expect(try !isSaid(readAfter: 2))
    #expect(try isSaid(ill: 6...10, readAfter: 2))
    #expect(try !isSaid(ill: 8...10, readAfter: 2), "It was there on the last days of its week")
    #expect(try isSaid(readAfter: 8), "The app read it when its week was over")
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

// MARK: Progress without a new best

/// Easy pace, and walks and rides, are compared as long as nothing speaks against it. Then the comparison and the next
/// mark go, and the card says why.
@Test func whatIsComparedGoesAwayWithASoreSpotAndTheNextMarkWhenIll() async throws {
    func cards(
        _ person: InventedHealth.Person, _ prepare: (Phone) throws -> Void = { _ in }
    ) async throws -> RecordLog {
        let phone = try Phone()
        try await phone.read(InventedHealth(person, now: now, calendar: calendar))
        try prepare(phone)
        return try phone.records()
    }
    func hurt(_ phone: Phone) throws {
        try phone.checkIn(phone.openKnee(), during: 7, at: now)
    }
    func ill(_ phone: Phone) throws {
        try phone.store.write(now: now) { try $0.saveFeel(.ill, on: Day(today)) }
    }
    let easy = RecordKey.easyRuns(isTreadmill: false)

    #expect(try await cards(.runner).card(easy)?.change?.verdict == .aboutTheSame)
    let paused = try #require(try await cards(.runner, hurt).card(easy))
    #expect(paused.pausedBy != nil && paused.change == nil)

    func weekly(_ log: RecordLog) -> WeeklyMinutes? {
        if case .weekly(let minutes) = log.card(.walksAndRides)?.now { minutes } else { nil }
    }
    // The lifter rides 50 minutes and walks 35 each week.
    let well = try await cards(.lifter)
    #expect(weekly(well)?.earlier != nil && well.card(.walksAndRides)?.next == .active(walk: 35, ride: 50))
    let sore = try await cards(.lifter, hurt)
    #expect(weekly(sore)?.earlier == nil && sore.card(.walksAndRides)?.next == nil)
    #expect(sore.card(.walksAndRides)?.pausedBy != nil)
    let sick = try await cards(.lifter, ill)
    #expect(weekly(sick)?.earlier != nil && sick.card(.walksAndRides)?.next == nil)
}

/// A run of an unknown distance, or one that the user called no record, is never the longest.
@Test func theLongestRunNeedsADistanceThatHolds() throws {
    let phone = try Phone()
    try phone.run(30, .k5, 1_700)
    let long = try phone.run(20, .k10, 3_600)
    // 42 km in an hour is a car ride.
    try phone.run(10, .marathon, 3_600)
    func longest() throws -> RecordCard? { try phone.records().card(.longestRun) }
    #expect(try longest()?.best?.value == .distance(km: 10))
    try phone.answer(long, notARecord: true)
    #expect(try longest()?.best?.value == .distance(km: 5))
    // It stays there, so that it can be brought back.
    #expect(try longest()?.rows.contains { $0.about == long } == true)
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

/// Records come from training and never shape it: the pick, the guessed week, the next lift with its weights, every
/// limit, and the day on the watch are the same with a whole history of records, without any, whatever was said about
/// them, and with those of another device.
@Test(arguments: [InventedHealth.Person.runner, .lifter, .newRunner])
func aPickIsTheSameWithAndWithoutRecords(_ person: InventedHealth.Person) async throws {
    struct Plan: Equatable {
        let pick: Recommendation
        let lift: NextLift?
        let history: History
        let own: OwnWorkouts
        let week: Saved<Store::Config>?
        /// Of everything that goes to the watch.
        let sent: String?
        /// A pick made before this went up is out of date.
        let counter: Int
    }
    let phone = try Phone()
    let health = InventedHealth(person, now: now, calendar: calendar)
    try await phone.read(health)
    _ = try phone.start()
    func plan() throws -> Plan {
        _ = try phone.store.guessWeek(phone.known(), locale: Locale(identifier: "en_US"))
        let known = try phone.known()
        let pick = known.decide()
        let day = try Exchange(phone.store, file: phone.file).day(
            known.snapshot, lastNight: known.lastNight, past: known.pastFacts, again: true, now: now)
        return try phone.store.read { reader in
            Plan(
                pick: pick, lift: try reader.nextLift(Lifting(reader), for: pick, now: now),
                history: known.history, own: known.ownWorkouts(), week: try reader.config(),
                sent: day?.sent.hash, counter: known.inputCounter)
        }
    }
    let exercise = try #require(try phone.store.read { try Lifting($0) }.exercises.keys.min())
    func addRecords(_ writer: Writer, faster: Double) throws {
        for (index, workout) in health.all.enumerated() {
            let id = RecordID(workout.id)
            try writer.answer(Question.notARecord, .bool(index.isMultiple(of: 2)), on: today, about: id)
            try writer.say(index.isMultiple(of: 3) ? .outside : .treadmill, of: [id], on: today)
            try writer.save(
                SavedRunEffort(
                    workoutUUID: id, day: Day(today), methodVersion: 2, trusted: true, indoor: nil,
                    efforts: [.init(what: "run_1k", seconds: 200 / faster)]))
        }
        var choice = CardChoice()
        choice.pin(.lift(exercise.text))
        choice.hide(.longestRun)
        choice.showJumps(false)
        try writer.save(choice, on: today, now: now)
        #expect(try writer.reader.cardChoice() == choice)
        for ago in [0, 1, 3, 40] {
            let day = Day(today.adding(days: -ago))
            for (what, milli, unit) in [
                ("run_marathon", 9_000_000, SavedResult.Unit.s), ("run_1k", Int(170_000 / faster), .s),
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

    let before = try plan()
    #expect(before.week != nil && before.sent != nil)
    try await phone.readRuns(InventedDistances(health.all))
    try phone.store.write(now: now) { try addRecords($0, faster: 1) }
    #expect(try !phone.records().cards.isEmpty)
    #expect(try plan() == before)

    let other = try Phone()
    try other.store.write(now: now.addingTimeInterval(60)) { try addRecords($0, faster: 1.1) }
    let count = try phone.store.read { try $0.all(SavedResult.self) }.count
    try phone.store.importFile(other.store.export())
    #expect(try phone.store.read { try $0.all(SavedResult.self) }.count == 2 * count)
    #expect(try plan() == before)
}
