import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

/// Health's distances, which remember what was asked for.
actor FakeDistances: DistanceSource {
    let source: InventedDistances
    private var asked: [UUID] = []
    /// Runs whose samples haven't come in.
    private var empty: Set<UUID> = []

    init(_ workouts: [HealthWorkout]) { source = InventedDistances(workouts) }
    func set(empty: [HealthWorkout]) { self.empty = Set(empty.map(\.id)) }
    /// What was asked for since the last time.
    func newlyAsked() -> [UUID] {
        defer { asked = [] }
        return asked
    }
    func distances(of workout: UUID) throws -> [DistanceSample]? {
        asked.append(workout)
        return empty.contains(workout) ? [] : source.distances(of: workout)
    }
}

extension Phone {
    fileprivate func readRuns(_ source: any DistanceSource, days: Int? = nil) async throws {
        try await EffortImport(into: store, from: source, file: file).run(days: days, now: now, in: zone)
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

// MARK: What counts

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
