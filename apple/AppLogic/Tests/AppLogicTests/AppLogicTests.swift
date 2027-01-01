import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

let zone = TimeZone(identifier: "America/Chicago")!
var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}
/// Noon on a Wednesday.
let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 18, hour: 12))!
let today = LocalDate("2026-03-18")!

/// A database in a folder of its own.
struct Phone {
    let url: URL
    let store: Store
    let file: LocalStateFile

    /// - Parameter installed: When the app was installed. Just now, unless a test says so.
    init(as role: Store.Role = .phone, installed: Date = now) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "logic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appending(path: "app.sqlite")
        store = try Store(url: url, as: role, now: installed)
        file = LocalStateFile(beside: url, of: store, now: now)
    }

    func known(at time: Date = now) throws -> Known {
        try store.refresh(health: file.state.health, now: time, in: zone)
    }
    func read(_ source: any HealthSource, at time: Date = now) async throws {
        try await HealthImport(into: store, from: source, file: file, own: "com.example.app")
            .run(now: time, in: zone)
    }
    /// Everything older, once the newest is in.
    func readOlder(_ source: any HealthSource, _ nights: any NightSource, at time: Date = now) async throws {
        try await OlderImport(
            into: store, workouts: source, nights: nights, file: file, own: "com.example.app"
        ).run(now: time, in: zone)
    }
    func openKnee() throws -> RecordID { try openSpot(.knee) }

    func openSpot(_ area: BodyArea) throws -> RecordID {
        var draft = SpotDraft(area: area)
        (draft.side, draft.isNew, draft.signs, draft.bone) = (.left, true, [], [.oneSpotOnBone: false])
        draft.tissueAnswer = .yes
        #expect(draft.isComplete)
        let known = try known()
        var id: RecordID?
        try store.write(now: now) { id = try $0.openSpot(draft, known) }
        return try #require(id)
    }

    /// A check-in from before Health had the workout.
    func checkIn(_ spot: RecordID, during pain: Int, at time: Date) throws {
        var answers = CheckInAnswers()
        (answers.during, answers.signs) = (pain, [])
        let ask = CheckInAsk(
            moment: .afterSession, day: today, session: nil, asksDuring: true, asksThisMorning: false,
            shown: nil)
        try store.write(now: time) {
            try $0.saveCheckIn(answers, to: ask, issue: spot, config: .init(), today: today)
        }
    }

    /// The workout of each check-in, by its pain.
    func checkedWorkouts(_ spot: RecordID, at time: Date) throws -> [Int: RecordID?] {
        let checks = try known(at: time).spots.first { $0.id == spot }?.checks.map(\.body) ?? []
        return Dictionary(uniqueKeysWithValues: checks.map { ($0.during!.value, $0.workoutUUID) })
    }
}

/// Today, some hours after `now`, and 40 minutes long.
private func workout(_ kind: HealthWorkout.Kind, afterHours hours: Double) -> HealthWorkout {
    let start = now.addingTimeInterval(hours * 3_600)
    return HealthWorkout(
        id: UUID(), kind: kind, start: start, end: start.addingTimeInterval(2_400), timeZone: zone,
        source: "com.example.app.watchkitapp", km: kind == .run ? 5 : nil)
}

// MARK: Reading Health

/// Health with a few workouts, which can fail and change.
actor FakeHealth: HealthSource {
    var all: [HealthWorkout]
    var deleted: [UUID] = []
    /// Those that were there before the user let the app read them. Health never tells of these as news.
    private var opened: Set<UUID> = []
    var monthsUntilFailure = Int.max
    /// The next read of workouts waits here until `answer`.
    private var hangs = false
    private var waiting: CheckedContinuation<Void, Never>?
    /// The user shared only what is newer than this.
    let shared: Date?
    private(set) var asked: [Date] = []
    /// How many questions of any kind.
    private(set) var questions = 0

    /// - Parameter isNews: `false` if Health had them all along, and only the access is new.
    init(_ all: [HealthWorkout], from shared: Date? = nil, isNews: Bool = true) {
        (self.all, self.shared) = (all.filter { $0.start >= shared ?? .distantPast }, shared)
        if !isNews { opened = Set(all.map(\.id)) }
    }
    func fail(after months: Int) { monthsUntilFailure = months }
    func hang() { hangs = true }
    var isHanging: Bool { waiting != nil }
    func answer() {
        waiting?.resume()
        waiting = nil
    }
    func add(_ workout: HealthWorkout) { all.append(workout) }
    /// The user lets the app read this one too.
    func open(_ workout: HealthWorkout) {
        all.append(workout)
        opened.insert(workout.id)
    }
    /// Done as planned, on that day. Health tells of it the next time it is asked.
    func record(_ workout: Core::Workout, at start: Date) {
        let kind: HealthWorkout.Kind
        switch workout.kind {
        case .rest: return
        case .lift: kind = .lift
        case .ride: kind = .ride
        case .walk: kind = .walk
        case .easy, .quality, .long, .race: kind = .run
        }
        let minutes = Double(workout.minutes ?? 40)
        all.append(
            HealthWorkout(
                id: UUID(), kind: kind, start: start, end: start.addingTimeInterval(minutes * 60),
                timeZone: zone, source: "com.example.app.watchkitapp", km: workout.run?.km,
                activeMinutes: minutes))
    }
    func delete(_ id: UUID) {
        all.removeAll { $0.id == id }
        deleted.append(id)
    }
    /// The user deletes it right after the app has asked what changed.
    private var deletedNext: UUID?
    func deleteAfterChanges(_ id: UUID) { deletedNext = id }
    /// No bookmark from before now can be read any more.
    private var isBookmarkLost = false
    func loseBookmark() { isBookmarkLost = true }

    func workouts(from: Date, to: Date) async throws -> [HealthWorkout] {
        if hangs {
            hangs = false
            await withCheckedContinuation { waiting = $0 }
        }
        if monthsUntilFailure == 0 { throw CocoaError(.fileReadUnknown) }
        monthsUntilFailure -= 1
        questions += 1
        asked.append(from)
        return all.filter { from <= $0.start && $0.start < to }
    }
    func bookmark() -> Data {
        isBookmarkLost = false
        return Data(([String(deleted.count)] + all.map(\.id.uuidString)).joined(separator: " ").utf8)
    }
    func changes(
        since bookmark: Data
    ) throws -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data) {
        if isBookmarkLost { throw UnreadableBookmark() }
        questions += 1
        defer {
            if let id = deletedNext { delete(id) }
            deletedNext = nil
        }
        let known = String(decoding: bookmark, as: UTF8.self).split(separator: " ").map(String.init)
        let ids = Set(known.dropFirst())
        return (
            all.filter { !ids.contains($0.id.uuidString) && !opened.contains($0.id) },
            Array(deleted.dropFirst(known.first.flatMap { Int($0) } ?? 0)), self.bookmark()
        )
    }
    private var isLockedForIDs = false
    func lockForIDs(_ isLocked: Bool) { isLockedForIDs = isLocked }
    func stillThere(of ids: Set<UUID>) throws -> Set<UUID> {
        if isLockedForIDs { throw CocoaError(.fileReadUnknown) }
        questions += 1
        return ids.intersection(all.map(\.id))
    }
    private var efforts = 0
    /// Rates a workout, or brings in the rest of its heart rate, and Health says nothing about the workout.
    func rate(_ id: UUID, _ effort: Double) {
        tie(id, effort)
        tellOfEffort()
    }
    /// The two parts of it, which can come one after the other.
    func tellOfEffort() { efforts += 1 }
    func tie(_ id: UUID, _ effort: Double) {
        for index in all.indices where all[index].id == id { all[index].effort = effort }
    }
    func heart(_ id: UUID, _ average: Double?) {
        for index in all.indices where all[index].id == id { all[index].averageHeartRate = average }
    }
    func effortChanges(since bookmark: Data?) -> (hasChanged: Bool, bookmark: Data) {
        questions += 1
        let now = Data([UInt8(efforts)])
        return (bookmark != now, now)
    }
    func averageHeartRate(from: Date, to: Date) -> Double? {
        questions += 1
        return all.first { abs($0.start.timeIntervalSince(from)) < 1 }?.averageHeartRate
    }
    func sharedFrom() -> Date? { shared }
    func oldest() -> Date? {
        questions += 1
        return all.map(\.start).min()
    }
}

/// Health always gives an app its own workouts, also when it may read nothing else.
@Test func readingAgainBringsInWhatWasClosedBefore() async throws {
    let phone = try Phone()
    let ours = HealthWorkout(
        id: UUID(), kind: .run, start: now.addingTimeInterval(-7_200), end: now.addingTimeInterval(-5_400),
        timeZone: zone, source: "com.example.app.watchkitapp", km: 3, activeMinutes: 30)
    let health = FakeHealth([ours])
    func gap() throws -> PastGap {
        try phone.known().pastGap(phone.file.state.health, in: zone, own: "com.example.app")
    }
    try await phone.read(health)
    #expect(try !phone.known().hasPlan && gap() == .nothingFound)

    for workout in InventedHealth(.runner, now: now, calendar: calendar).all { await health.open(workout) }
    try phone.file.update { $0.health.readAgain() }
    // What was known stays until all of it is read again.
    let before = phone.file.state.health
    await health.fail(after: 1)
    await #expect(throws: CocoaError.self) { try await phone.read(health) }
    #expect(phone.file.state.health == before && before.lastRead != nil)
    await health.fail(after: .max)
    try await phone.read(health)
    let known = try phone.known()
    // Only the week is missing then.
    #expect(try known.needsWeek && gap() == .allRead)
    #expect(known.log[today]?.runs == 1)
}

/// What is deleted in Health while everything is read again is gone here too. A bookmark that can't be read any more
/// makes one read fail, and not all of them.
@Test func readingAgainMissesNoDeletion() async throws {
    let phone = try Phone()
    let health = FakeHealth(InventedHealth(.runner, now: now, calendar: calendar).all)
    try await phone.read(health)
    let run = try #require(try phone.known().workouts.last { $0.body.type == "run" }).id
    await health.deleteAfterChanges(try #require(UUID(uuidString: run.text)))
    try phone.file.update { $0.health.readAgain() }
    try await phone.read(health, at: now.addingTimeInterval(60))
    #expect(try !phone.known().workouts.contains { $0.id == run })

    await health.loseBookmark()
    let later = now.addingTimeInterval(120)
    await #expect(throws: UnreadableBookmark.self) { try await phone.read(health, at: later) }
    try await phone.read(health, at: later)
    #expect(phone.file.state.health.lastRead == later)
}

/// Neither changes the workout itself, so Health doesn't name it.
@Test func aLaterEffortAndLateHeartRateArrive() async throws {
    let phone = try Phone()
    var all = InventedHealth(.runner, now: now, calendar: calendar).all
    let run = workout(.run, afterHours: -3)
    all.append(run)
    let health = FakeHealth(all)
    try await phone.read(health)
    func saved(_ id: UUID) throws -> Store::Workout? {
        try phone.store.read { try $0.find(Store::Workout.self, RecordID(id)) }?.body
    }
    #expect(try saved(run.id)?.avgHR == nil && saved(run.id)?.effort == nil)

    await health.heart(run.id, 151)
    try await phone.read(health, at: now.addingTimeInterval(600))
    #expect(try saved(run.id)?.avgHR == 151)
    // Of another day, too.
    let older = try #require(
        all.filter { $0.start < now.addingTimeInterval(-3 * 86_400) }.max { $0.start < $1.start })
    await health.rate(older.id, 8)
    await health.rate(run.id, 6)
    try await phone.read(health, at: now.addingTimeInterval(1_200))
    #expect(try saved(run.id)?.effort == 6 && saved(older.id)?.effort == 8)
}

/// Health tells of the effort first, and only later that it belongs to the run.
@Test func anEffortThatIsTiedToItsRunLaterArrives() async throws {
    let phone = try Phone()
    let run = workout(.run, afterHours: -3)
    let health = FakeHealth(InventedHealth(.runner, now: now, calendar: calendar).all + [run])
    try await phone.read(health)
    func read(after hours: Double) async throws -> Double? {
        try await phone.read(health, at: now.addingTimeInterval(hours * 3_600))
        return try phone.store.read { try $0.find(Store::Workout.self, RecordID(run.id)) }?.body.effort
    }
    _ = try await read(after: 1.5)
    await health.tellOfEffort()
    #expect(try await read(after: 2) == nil)
    await health.tie(run.id, 7)
    // Nobody looked in the hour after it.
    #expect(try await read(after: 6) == 7)
    let asked = await health.asked.count
    _ = try await read(after: 7)
    #expect(await health.asked.count == asked, "And after that not again")
}

/// Health can't be read while the phone is locked. What is known then isn't from that day.
@Test func aLockedPhoneKeepsTheDayItHad() async throws {
    let phone = try Phone()
    let health = FakeHealth(InventedHealth(.runner, now: now, calendar: calendar).all)
    try await phone.read(health)
    let before = phone.file.state.health
    let tomorrow = now.addingTimeInterval(86_400)
    await health.fail(after: 0)
    await #expect(throws: CocoaError.self) { try await phone.read(health, at: tomorrow) }
    #expect(phone.file.state.health == before)
    #expect(try phone.known(at: tomorrow).history.through == today)
    #expect(try !phone.known(at: tomorrow).log.isKnown(today.adding(days: 1)))
}

/// Health can answer hours later. What was given up then must not take back what is known by now.
@Test func anAnswerThatCameTooLateChangesNothing() async throws {
    let phone = try Phone()
    let source = FakeHealth(InventedHealth(.runner, now: now, calendar: calendar).all)
    await source.hang()
    let first = Task { try await phone.read(source) }
    while await !source.isHanging { await Task.yield() }
    first.cancel()
    try await phone.read(source, at: now.addingTimeInterval(60))
    let before = (phone.file.state.health, try phone.known().history)
    await source.answer()
    await #expect(throws: CancellationError.self) { try await first.value }
    #expect(before.0.lastRead != nil && phone.file.state.health == before.0)
    #expect(try phone.known().history == before.1)
}

@Test func importStopsAndGoesOn() async throws {
    let phone = try Phone()
    let everything = InventedHealth(.runner, now: now, calendar: calendar).all
    let health = FakeHealth(everything)
    await health.fail(after: 1)
    await #expect(throws: CocoaError.self) { try await phone.read(health) }

    // The newest month is there. The rules look at three, so it counts as nothing known.
    let first = try phone.known()
    #expect(!first.workouts.isEmpty && first.workouts.count < everything.count / 2)
    #expect(!first.isPastRead && first.log.from == nil)

    await health.fail(after: .max)
    try await phone.read(health)
    let copies = everything.count { $0.source == "com.example.runs" }
    #expect(copies > 0)
    #expect(try phone.known().workouts.count == everything.count - copies)
    #expect(try phone.known().log.isKnown(today.adding(days: -80)))
    let asked = await health.asked
    #expect(asked.prefix(3) == asked.prefix(3).sorted(by: >)[...], "The newest month comes first")

    // Reading it all again changes nothing.
    let before = try phone.store.export()
    try await phone.read(health, at: now.addingTimeInterval(60))
    #expect(try phone.store.export() == before)
}

@Test func aCopyCountsOnceAndTakesOver() async throws {
    let phone = try Phone()
    var all = InventedHealth(.runner, now: now, calendar: calendar).all
    let copy = try #require(all.first { $0.source == "com.example.runs" })
    all.removeAll { $0.source == copy.source && $0.id != copy.id }
    let original = try #require(
        all.first { $0.source != copy.source && abs($0.start.timeIntervalSince(copy.start)) < 300 })
    var watch = original
    watch.source += ".\(UUID().uuidString)"
    let health = FakeHealth(all.filter { $0.id != original.id } + [watch])
    try await phone.read(health)

    let known = try phone.known()
    #expect(known.copies == 1)
    #expect(known.workouts.contains { $0.id == RecordID(original.id) })
    #expect(!known.workouts.contains { $0.id == RecordID(copy.id) })
    // The bundle ID of Apple's own workouts holds an ID of the watch.
    #expect(known.workouts.allSatisfy { !$0.body.sourceBundle.hasPrefix("com.apple.health.") })

    // A run stays a race if its copy is the one that counts from now on.
    try phone.store.write(now: now) {
        try $0.save(
            Answer(
                day: Day(today), question: Question.wasRace, workoutUUID: RecordID(copy.id),
                value: .bool(true)))
    }
    #expect(try phone.known().races == [RecordID(original.id)])
    await health.delete(original.id)
    try await phone.read(health)
    #expect(try phone.known().copies == 0)
    #expect(try phone.known().races == [RecordID(copy.id)])
}

@Test func nothingFoundIsUnknownAndNotZero() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.nothing, now: now, calendar: calendar))
    let log = try phone.known().log
    #expect(log.from == nil)
    #expect(log.usualWeekKm(on: today) == nil)

    // Access can come later.
    try await phone.read(InventedHealth(.newRunner, now: now, calendar: calendar))
    let known = try phone.known()
    #expect(!known.workouts.isEmpty)
    // Only 30 days were shared, and nobody said that there is nothing before the first run in them.
    let first = try #require(known.workouts.map(\.body.day.date).min())
    #expect(first > today.adding(days: -29) && known.log.from == first)
    #expect(known.log.needsLongestRun(on: today))
}

@Test func travelDoesNotMoveAWorkout() async throws {
    let phone = try Phone()
    let late = calendar.date(bySettingHour: 23, minute: 30, second: 0, of: now)!
    var run = HealthWorkout(
        id: UUID(), kind: .run, start: late, end: late.addingTimeInterval(1_500), timeZone: zone,
        isTimeZoneKnown: false, source: "com.example.runs", km: 4)
    func read(after days: Double = 0) async throws -> Store::Workout? {
        try await phone.read(FakeHealth([run]), at: run.end.addingTimeInterval(days * 86_400 + 3_600))
        return try phone.store.read { try $0.find(Store::Workout.self, RecordID(run.id)) }?.body
    }
    #expect(try await read()?.day == Day(today))

    // An hour ahead, where it is already the next day.
    run.timeZone = TimeZone(identifier: "America/New_York")!
    let moved = try await read(after: 1)
    #expect(moved?.day == Day(today) && moved?.tz == zone.identifier)
    // What the workout itself says counts.
    run.isTimeZoneKnown = true
    #expect(try await read(after: 2)?.day == Day(today.adding(days: 1)))
}

@Test func theAnswerAboutThePastMonthRunsOut() throws {
    let phone = try Phone()
    func say(_ km: Double) throws {
        try phone.store.write(now: now) { try $0.answer(Question.longestRunKm, .number(km), on: today) }
    }
    try say(16)
    func log(after days: Int) throws -> (longest: Double?, isAskedFor: Bool) {
        let known = try phone.known(at: now.addingTimeInterval(Double(days) * 86_400))
        return (known.log.longestKm(on: known.today), known.log.needsLongestRun(on: known.today))
    }
    #expect(try log(after: 29) == (16, false))
    #expect(try log(after: 30) == (nil, true))
    // "I haven't run" says that the runs since are new. That takes longer than a month to be over.
    try say(0)
    #expect(try log(after: 59) == (nil, false))
    #expect(try log(after: 60) == (nil, true))
}

// MARK: Setup

@Test(arguments: StartingMix.allCases) func setupIsSaved(_ start: StartingMix) throws {
    let phone = try Phone()
    var week = WeekSettings(locale: Locale(identifier: "en_US"))
    week.mix = start.mix()
    week.liftMinutes = 55
    (week.minutes[0], week.heartRateLimit, week.liftsTrainLegs, week.dayOff) = (0, 148, true, .walk)
    #expect(week.isPossible)
    #expect((week.mix.long > 0) == (start == .running))
    try phone.store.write(now: now) { writer in
        try writer.saveConfig([
            "pain": .object(["tendonMax": .number(3)]), "plan": .object(["runMinutes": .number(20)]),
        ])
        try week.save(writer)
    }
    #expect(try phone.store.read { try WeekSettings($0) } == week)
    let saved = try phone.store.read { try $0.config()?.body.values }
    guard case .object(let plan) = saved?["plan"] else { return #expect(Bool(false), "No plan") }
    #expect(plan["runMinutes"] == .number(20), "Other settings stay")
    #expect(try phone.known().config.pain.tendonMax == 3)
    #expect(try phone.known().config.lifting.minutes == 55, "Core reads what setup saves")
}

// MARK: Sore spots

@Test func severePainIsNotHiddenByALowerAnswer() throws {
    let phone = try Phone()
    let watch = try Phone(as: .watch)
    let knee = try phone.openKnee()
    let ask = CheckInAsk(
        moment: .morning, day: today, session: nil, asksDuring: false, asksThisMorning: true, shown: nil)
    func save(_ pain: Int, on device: Phone, shown: Saved<PainCheck>? = nil, after seconds: Double) throws {
        var answers = CheckInAnswers()
        (answers.thisMorning, answers.signs) = (pain, [])
        let ask = CheckInAsk(
            moment: ask.moment, day: ask.day, session: nil, asksDuring: false, asksThisMorning: true,
            shown: shown)
        try device.store.write(now: now.addingTimeInterval(seconds)) {
            try $0.saveCheckIn(answers, to: ask, issue: knee, config: .init(), today: today)
        }
    }
    try save(7, on: phone, after: 1)
    try save(2, on: watch, after: 2)
    try phone.store.importFile(watch.store.export())

    var spot = try #require(try phone.known().spots.first)
    let check = try #require(spot.checks.first)
    #expect(check.body.thisMorning?.value == 2)
    #expect(check.body.signs?["severe_pain"]?.reports.map(\.at.date) == [now.addingTimeInterval(1)])
    #expect(spot.status.state == .stop)

    // The user corrects the number, and the sign goes with it.
    try save(3, on: phone, shown: check, after: 60)
    spot = try #require(try phone.known().spots.first)
    #expect(spot.checks.first?.body.signs?.on.isEmpty == true)
    #expect(spot.status.state != .stop)
}

@Test func aStopSignEndsTheQuestions() throws {
    var draft = SpotDraft(area: .foot)
    (draft.side, draft.isNew, draft.signs) = (.right, false, [])
    #expect(draft.questions.last == .bone(.oneSpotOnBone))
    draft.bone[.oneSpotOnBone] = false
    #expect(!draft.isComplete)
    draft.bone[.painAtRest] = true
    #expect(draft.isComplete && draft.questions.last == .bone(.painAtRest))

    let phone = try Phone()
    let known = try phone.known()
    try phone.store.write(now: now) { try $0.openSpot(draft, known) }
    let spot = try #require(try phone.known().spots.first)
    #expect(spot.status.state == .stop)
    #expect(spot.status.tissue == .boneStress && spot.issue.body.tissue == .boneStress)
    #expect(try phone.store.read { try $0.painStates(issue: spot.id).map(\.state) } == [.stop])
}

@Test func everySignIsAskedAbout() {
    for area in BodyArea.allCases where area.affectsRunning {
        let asked = Set(area.signGroups(isCheckIn: true).flatMap(\.signs))
        let bone: Set<PainSign> = area.isBoneArea ? [] : [.oneSpotOnBone, .painAtRest, .sharpHop]
        #expect(asked == Set(PainSign.allCases).subtracting(bone).subtracting([.severePain]), "\(area)")
    }
}

@Test func aCheckInAfterMidnightBelongsToTheSession() async throws {
    let phone = try Phone()
    let late = calendar.date(bySettingHour: 23, minute: 0, second: 0, of: now)!
    let run = HealthWorkout(
        id: UUID(), kind: .run, start: late, end: late.addingTimeInterval(1_800), timeZone: zone,
        source: "com.example.runs", km: 4)
    let knee = try phone.openKnee()
    let midnight = late.addingTimeInterval(2 * 3_600)

    // Saved before Health has the run.
    let first = try phone.known(at: midnight)
    #expect(first.today == today.adding(days: 1))
    let unknown = try #require(first.spots[0].asks(first, now: midnight).last)
    #expect(unknown.moment == .afterSession && unknown.session == nil)

    try await phone.read(FakeHealth([run]), at: midnight)
    let known = try phone.known(at: midnight)
    let ask = try #require(known.spots[0].asks(known, now: midnight).first)
    #expect(ask.moment == .afterSession && ask.day == today && ask.session?.id == RecordID(run.id))
    var answers = CheckInAnswers()
    (answers.during, answers.signs) = (3, [])
    try phone.store.write(now: midnight) {
        try $0.saveCheckIn(answers, to: ask, issue: knee, config: known.config, today: known.today)
    }
    let after = try phone.known(at: midnight)
    #expect(after.spots[0].checks.map(\.body.day) == [Day(today)])
    #expect(after.spots[0].asks(after, now: midnight).first?.asksDuring == false)
    // It can be corrected the next day, and not after that.
    #expect(after.spots[0].change(after.spots[0].checks[0], after) != nil)
    let later = try phone.known(at: midnight.addingTimeInterval(86_400))
    #expect(later.spots[0].change(later.spots[0].checks[0], later) == nil)
}

/// Both were checked in before Health had either of them.
@Test func twoWorkoutsOnADayKeepACheckInEach() async throws {
    let phone = try Phone()
    let knee = try phone.openKnee()
    let (run, lift) = (workout(.run, afterHours: 1), workout(.lift, afterHours: 7))
    // Twice during the run, and once during the lift.
    for (pain, time) in [(2, run.start + 600), (3, run.start + 1_200), (4, lift.start + 600)] {
        try phone.checkIn(knee, during: pain, at: time)
    }
    func workouts(with found: [HealthWorkout]) async throws -> [Int: RecordID?] {
        try await phone.read(FakeHealth(found), at: lift.end)
        return try phone.checkedWorkouts(knee, at: lift.end)
    }
    let (runID, liftID) = (RecordID(run.id), RecordID(lift.id))
    #expect(try await workouts(with: [run]) == [2: runID, 3: runID, 4: nil])
    #expect(try await workouts(with: [run, lift]) == [2: runID, 3: runID, 4: liftID])
}

/// The later answer of two about one workout counts, so one about another workout must not get there.
@Test func anAnswerFromLaterHidesNoneFromDuringTheLift() async throws {
    let phone = try Phone()
    let knee = try phone.openKnee()
    let lift = workout(.lift, afterHours: 1)
    let evening = lift.end.addingTimeInterval(5 * 3_600)
    try phone.checkIn(knee, during: 1, at: evening)
    try await phone.read(FakeHealth([lift]), at: evening)
    // From the watch, hours late.
    try phone.checkIn(knee, during: 5, at: lift.start + 600)
    try await phone.read(FakeHealth([lift]), at: evening)
    #expect(try phone.checkedWorkouts(knee, at: evening) == [1: RecordID(lift.id), 5: nil])
}

@Test func aRunTakesNoCheckInOfAShoulder() async throws {
    let phone = try Phone()
    let shoulder = try phone.openSpot(.shoulder)
    let (run, lift) = (workout(.run, afterHours: 1), workout(.lift, afterHours: 3))
    try phone.checkIn(shoulder, during: 4, at: lift.start + 600)
    try await phone.read(FakeHealth([run]), at: lift.end)
    #expect(try phone.checkedWorkouts(shoulder, at: lift.end) == [4: nil])
    try await phone.read(FakeHealth([run, lift]), at: lift.end)
    #expect(try phone.checkedWorkouts(shoulder, at: lift.end) == [4: RecordID(lift.id)])
}

@Test func aCorrectedVisitDoesNotCoverALaterSign() throws {
    let phone = try Phone()
    let knee = try phone.openKnee()
    var visit = Store::Visit(issueID: knee, date: Day(today), seenBy: .physio, result: .ok, painAtVisit: 2)
    visit.limitsUntil = Day(today)
    #expect(throws: StoreError.self) { try phone.store.write(now: now) { try $0.saveVisit(visit) } }
    (visit.limitsUntil, visit.noRunUntil, visit.result) = (nil, Day(today.adding(days: -1)), .noRunning)
    #expect(throws: StoreError.self) { try phone.store.write(now: now) { try $0.saveVisit(visit) } }

    (visit.noRunUntil, visit.result) = (nil, .ok)
    try phone.store.write(now: now.addingTimeInterval(60)) { try $0.saveVisit(visit) }
    var answers = CheckInAnswers()
    (answers.thisMorning, answers.signs) = (2, [.gaveWay])
    let ask = CheckInAsk(
        moment: .morning, day: today, session: nil, asksDuring: false, asksThisMorning: true, shown: nil)
    try phone.store.write(now: now.addingTimeInterval(120)) {
        try $0.saveCheckIn(answers, to: ask, issue: knee, config: .init(), today: today)
    }
    #expect(try phone.known().spots[0].status.state == .stop)

    // Correcting the pain that day, an hour later, must not cover what was reported in between.
    let saved = try #require(try phone.known().visits.first)
    visit.painAtVisit = 1
    try phone.store.write(now: now.addingTimeInterval(3_600)) { try $0.saveVisit(visit, correcting: saved) }
    #expect(try phone.known().spots[0].status.state == .stop)
}

@Test func theWholeStoryComesThroughStorage() throws {
    let file = URL(filePath: #filePath).appending(path: "../../../../../vectors/pain.json").standardized
    for story in try PainStory.read(Data(contentsOf: file)) {
        let phone = try Phone()
        let id = try story.write(into: phone.store, health: .init(), now: now, calendar: calendar)
        let known = try phone.known()
        let spot = try #require(known.spots.first { $0.id == id })
        let opened = today.adding(days: -story.lastDay)
        let direct = story.record(
            openedOn: opened, midnight: calendar.startOfDay(for: now), through: story.lastDay)
        #expect(
            spot.record.changes(through: today, log: known.log, config: known.config)
                == direct.changes(through: today, log: known.log, config: known.config), "\(story.id)")

        // And through a file into a clean install.
        let other = try Phone()
        try other.store.importFile(phone.store.export())
        #expect(try other.known().spots.map(\.status) == known.spots.map(\.status))
    }
}

@Test func daysLeftComeFromTheBuildNumber() {
    #expect(daysLeft(ofBuild: "20260301", today: today) == 73)
    #expect(daysLeft(ofBuild: "202512011530", today: today) == 0)
    #expect(daysLeft(ofBuild: "1", today: today) == nil)
}
