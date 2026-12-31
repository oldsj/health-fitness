import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

/// Health with invented nights, which can fail, lose something and be shut off.
actor FakeNights: NightSource {
    var nights: [InventedNights.Night]
    var changed: Date?
    var hasDeleted = false
    var partsUntilFailure = Int.max
    /// When each night that was read started.
    private(set) var asked: [Date] = []
    /// How many questions of any kind, but for the ones about one night.
    private(set) var questions = 0

    init(_ person: InventedHealth.Person = .runner, days: Int = 90, at now: Date) {
        nights = (0..<days).map(InventedNights(person, days: days, now: now, calendar: calendar).night)
    }
    func fail(after parts: Int) { partsUntilFailure = parts }
    func forgetAsked() { asked = [] }
    func shutOff() { (nights, hasDeleted) = ([], false) }
    /// What the user doesn't let the app read. Health tells nobody when that changes.
    private var hidden: Hidden?
    enum Hidden: CaseIterable { case hrv, lastNight }
    func hide(_ hidden: Hidden?) { self.hidden = hidden }
    /// Leaves only some of a night's sleep.
    func cut(_ ago: Int, to pieces: Int) {
        nights[ago].sleep = Array(nights[ago].sleep.prefix(pieces))
        hasDeleted = true
    }
    /// Health doesn't tell of heart rate as news.
    func bringHeartRate(_ readings: [Reading], _ ago: Int) { nights[ago].heartRate = readings }
    func add(_ night: InventedNights.Night, _ ago: Int) {
        nights[ago] = night
        changed = night.sleep.first?.start
    }

    func sleep(from: Date, to: Date) throws -> [SleepSegment] {
        if partsUntilFailure == 0 { throw CocoaError(.fileReadUnknown) }
        partsUntilFailure -= 1
        questions += 1
        return nights.dropFirst(hidden == .lastNight ? 1 : 0).flatMap(\.sleep)
            .filter { $0.start < to && $0.end > from }
    }
    func beats(during night: DateInterval) -> [BeatSeries] {
        hidden == .hrv ? [] : nights.flatMap(\.beats)
    }
    func sdnn(during night: DateInterval) -> [Reading] { hidden == .hrv ? [] : nights.flatMap(\.sdnn) }
    func heartRate(during night: DateInterval) -> [Reading] {
        asked.append(night.start)
        return nights.flatMap(\.heartRate).filter { night.start <= $0.time && $0.time <= night.end }
    }
    func readings(from: Date, to: Date) -> [NightReading] {
        questions += 1
        return InventedNights.readings(hidden == .hrv ? [] : nights).filter {
            $0.start < to && $0.end > from
        }
    }
    func bookmark(from: Date) -> Data { Data() }
    func changes(since bookmark: Data, from: Date) -> NightChanges {
        defer { (changed, hasDeleted) = (nil, false) }
        questions += 1
        return NightChanges(added: changed, hasDeleted: hasDeleted, bookmark: Data())
    }
    func sharedFrom() -> Date? { nil }
    func oldest() -> Date? {
        questions += 1
        return nights.flatMap(\.sleep).map(\.start).min()
    }
}

extension Phone {
    func read(_ nights: any NightSource, at time: Date = now) async throws {
        try await NightImport(into: store, from: nights, file: file).run(now: time, in: zone)
    }
    fileprivate func night(_ ago: Int) throws -> DailyMetric? {
        let day = Day(today.adding(days: -ago))
        return try store.read { try $0.all(DailyMetric.self, days: day...day) }.first?.body
    }
}

@Test func nightsAreReadOnceAndThenOnlyWhatChanged() async throws {
    let phone = try Phone()
    let health = FakeNights(at: now)
    await health.fail(after: 2)
    await #expect(throws: CocoaError.self) { try await phone.read(health) }
    // The newest are here, but what is usual isn't known from only those.
    #expect(try phone.night(19) != nil && phone.night(20) == nil)
    #expect(try phone.known().nights == nil && phone.known().decide().facts.recovery == nil)

    await health.fail(after: .max)
    try await phone.read(health)
    let known = try phone.known()
    #expect(known.nights?.count == 80)
    let score = try #require(known.decide().facts.recovery?.score)
    #expect(score.hrvMeasure == .rmssd && score.sleep != nil && !score.isPartial && !score.isProvisional)
    #expect(known.lastRecoveries.count == 14 && known.lastRecoveries.allSatisfy { $0.score != nil })
    #expect(known.lastRecoveries.last == known.decide().facts.recovery)

    // Then only whether more of last night's heart rate came in, and nothing is saved twice. On a new day the last two.
    let before = try phone.store.export()
    await health.forgetAsked()
    try await phone.read(health, at: now.addingTimeInterval(60))
    #expect(await health.asked.count == 1)
    #expect(try phone.store.export() == before)
    await health.forgetAsked()
    try await phone.read(health, at: now.addingTimeInterval(86_400))
    #expect(await health.asked.count == 2)
}

/// The sleep and HRV are there, and the watch brings the heart rate later: soon, hours later because there was none
/// yet, or only after anyone looked for it.
@Test(arguments: [[-4: 50, -3: 70, 20: 999], [-4: 0, 9: 70, 20: 999]])
func lateHeartRateOfLastNightArrives(_ readings: [Double: Int]) async throws {
    let phone = try Phone()
    let health = FakeNights(at: now)
    let whole = await health.nights[0].heartRate
    #expect(whole.count > 80)
    var before: Double?
    for (hours, count) in readings.sorted(by: { $0.key < $1.key }) {
        // Each time another average, so that it shows which of them were read.
        let some = whole.prefix(count).map {
            Reading(source: $0.source, time: $0.time, value: $0.value - Double(count) / 20)
        }
        await health.bringHeartRate(some, 0)
        try await phone.read(health, at: now.addingTimeInterval(hours * 3_600))
        let night = try #require(try phone.night(0))
        #expect(night.hrvRMSSD != nil && (night.sleepingHR == nil) == (count == 0))
        #expect(count == 0 || night.sleepingHR != before)
        before = night.sleepingHR
    }
}

/// The watch was away from the phone all morning. It brings the sleep and an hour of heart rate, and then the rest.
@Test func aNightThatComesInLateGetsAllOfItsHeartRate() async throws {
    let phone = try Phone()
    let health = FakeNights(at: now)
    let last = await health.nights[0]
    await health.hide(.lastNight)
    try await phone.read(health, at: now.addingTimeInterval(-4 * 3_600))
    #expect(try phone.night(0) == nil)

    func read(at hours: Double) async throws -> Int {
        await health.forgetAsked()
        try await phone.read(health, at: now.addingTimeInterval(hours * 3_600))
        return await health.asked.count
    }
    await health.hide(nil)
    var some = last
    some.heartRate = last.heartRate.prefix(50).map {
        Reading(source: $0.source, time: $0.time, value: $0.value + 9)
    }
    await health.add(some, 0)
    _ = try await read(at: 1.5)
    let first = try #require(try phone.night(0)?.sleepingHR)
    await health.bringHeartRate(last.heartRate, 0)
    _ = try await read(at: 1.6)
    #expect(try #require(try phone.night(0)?.sleepingHR) < first - 5)

    // It is looked for as long after that, and looking gives it no more time.
    for hours in [3.0, 5, 7.5] { #expect(try await read(at: hours) == 1) }
    for hours in [7.7, 9, 11] { #expect(try await read(at: hours) == 0) }
    // Then only when the watch brings something else.
    await health.add(last, 0)
    #expect(try await read(at: 11.5) == 1)
}

/// Health doesn't tell of what was there before.
@Test(arguments: FakeNights.Hidden.allCases)
func accessGivenLaterTheSameDayBringsLastNight(_ hidden: FakeNights.Hidden) async throws {
    let phone = try Phone()
    let health = FakeNights(at: now)
    await health.hide(hidden)
    try await phone.read(health)
    #expect(try phone.night(0)?.hrvRMSSD == nil && phone.night(1) != nil)
    await health.hide(nil)
    try await phone.read(health, at: now.addingTimeInterval(8 * 3_600))
    #expect(try phone.night(0)?.hrvRMSSD != nil && phone.night(0)?.sleepingHR != nil)
}

@Test func aChangeInHealthChangesAPastNight() async throws {
    let phone = try Phone()
    let health = FakeNights(at: now)
    try await phone.read(health)
    let whole = try #require(try phone.night(30)?.asleepMin)

    // Half of one night is deleted, and all of another.
    await health.cut(30, to: 4)
    await health.cut(31, to: 0)
    await health.forgetAsked()
    try await phone.read(health)
    #expect(try #require(try phone.night(30)?.asleepMin) < 0.6 * whole)
    #expect(try phone.night(31) == nil)
    #expect(await health.asked.count == 2, "Only the night that changed, and last night's heart rate")

    // It comes back later, from a watch that hadn't synced.
    await health.add(InventedNights(.runner, now: now, calendar: calendar).night(31), 31)
    try await phone.read(health)
    #expect(try phone.night(31) != nil)

    // Health looks empty once the user takes the permission back. That isn't the same as deleted.
    await health.shutOff()
    try await phone.read(health)
    #expect(try phone.known().nights?.count == 80)
}

/// After the app was installed again, the nights came back from the server or a copy, and this phone is another device.
@Test func aNightThatThisPhoneDidNotReadIsNeverDeleted() async throws {
    let (first, second) = (try Phone(), try Phone())
    let health = FakeNights(at: now)
    try await first.read(health)
    _ = try second.store.bringIn(first.store.export(), now: now, in: zone, own: nil)
    await health.cut(31, to: 0)
    try await second.read(health)
    #expect(try second.night(31) != nil && second.known().nights?.count == 80)

    // One that it read itself still goes with the one in Health.
    await health.cut(30, to: 4)
    try await second.read(health)
    await health.cut(30, to: 0)
    try await second.read(health)
    #expect(try second.night(30) == nil)
}

/// A Tuesday with a quality run.
@Test func waitsForLastNightAndSaysWhatItChanged() async throws {
    let phone = try Phone()
    var week = WeekSettings(locale: Locale(identifier: "de_DE"))
    week.mix = StartingMix.running.mix()
    try phone.store.write(now: now.addingTimeInterval(-9 * 86_400)) { try week.save($0) }
    let sixAM = now.addingTimeInterval(-30 * 3_600)
    func open(_ lastNight: InventedNights.LastNight, hours: Double) async throws -> (Known, Recommendation) {
        let time = sixAM.addingTimeInterval(hours * 3_600)
        try await phone.read(InventedHealth(.runner, now: time, calendar: calendar), at: time)
        try await phone.read(
            InventedNights(.runner, lastNight: lastNight, now: time, calendar: calendar), at: time)
        let known = try phone.known(at: time)
        let pick = known.decide()
        try phone.store.write(now: time) { try $0.keep(pick, known) }
        return (known, pick)
    }

    var (known, pick) = try await open(.missing, hours: 0)
    #expect(pick.facts.recovery?.status == .waiting && pick.pick.kind == .quality)
    #expect(known.nights?.isEmpty == false && known.lastNight == nil)
    // The sleep is there before the readings of the heart. That still waits.
    (known, pick) = try await open(.withoutHeart, hours: 2)
    #expect(pick.facts.recovery?.status == .waiting && pick.pick.kind == .quality)
    #expect(known.beforeLastNight(pick) == nil)

    (known, pick) = try await open(.poor, hours: 2.5)
    #expect(pick.facts.recovery?.score?.band == .veryLow && pick.pick.kind != .quality)
    #expect(known.beforeLastNight(pick)?.kind == .quality)
    let picks = try phone.store.read { try $0.all(Pick.self, days: Day(known.today)...Day(known.today)) }
    #expect(picks.sorted { $0.editedAt < $1.editedAt }.map(\.body.hasLastNight) == [false, false, true])

    // Later on it says the same, and nothing about it once the user chose something else.
    (known, pick) = try await open(.poor, hours: 5)
    #expect(known.beforeLastNight(pick)?.kind == .quality)
    try phone.store.write(now: sixAM.addingTimeInterval(6 * 3_600)) {
        try $0.choose(.notToday, insteadOf: pick, known)
    }
    (known, pick) = try await open(.poor, hours: 7)
    #expect(pick.pick.kind == .rest && known.beforeLastNight(pick) == nil)
}

@Test func anUnknownNightIsNotAShortOne() async throws {
    func read(
        _ person: InventedHealth.Person, _ lastNight: InventedNights.LastNight
    ) async throws -> (phone: Phone, known: Known, report: RecoveryReport?) {
        let phone = try Phone()
        try await phone.read(InventedNights(person, lastNight: lastNight, now: now, calendar: calendar))
        let known = try phone.known()
        return (phone, known, known.decide().facts.recovery)
    }

    // Nothing in Health by noon: no score, and yesterday's isn't used.
    let missing = try await read(.runner, .missing)
    #expect(missing.report?.status == .noNight && missing.report?.hoursAsleep == nil)
    #expect(missing.known.nightParts.allSatisfy { $0.value == nil && $0.usual != nil })
    #expect(missing.known.lastSleep.map { $0.hours != nil } == [false, true, true, true])

    // The watch recorded half of the night. Its readings count, and its hours don't.
    let half = try await read(.runner, .batteryRanOut)
    let saved = try #require(try half.phone.night(0))
    #expect(saved.asleepMin == nil && saved.missing == ["asleep"] && saved.hrvRMSSD != nil)
    #expect(half.report?.missedSleep == true && half.report?.score?.sleep == nil)
    #expect(half.report?.score?.hrv != nil)

    // Without a watch there is only sleep, and nothing stands in for the rest.
    let hoursOnly = try await read(.lifter, .usual)
    let night = try #require(try hoursOnly.phone.night(0))
    #expect(night.hrvRMSSD == nil && night.hrvSDNN == nil && night.sleepingHR == nil && night.napMin == nil)
    #expect(night.missing == ["hrv", "sleeping_hr"])
    #expect(hoursOnly.report?.score?.isPartial == true && hoursOnly.report?.score?.heartBand == nil)

    #expect(try await read(.newRunner, .usual).report?.status == .calibrating(nights: 8))

    // No nights at all: as if the app didn't read any, and never "waiting".
    let nothing = try await read(.nothing, .usual)
    #expect(nothing.known.nights == nil && nothing.report == nil)
}

/// The owner set the app up with the first version, which didn't read sleep.
@Test func anUpdateKeepsWhatWasReadAndReadsTheNightsOnce() async throws {
    let phone = try Phone()
    let health = InventedHealth(.runner, now: now, calendar: calendar)
    try await phone.read(health)
    let workouts = try phone.known().workouts.count

    // What the first version wrote beside its database, with every field it had.
    let id = phone.store.deviceID.text
    let old = """
        {"deviceID":"\(id)","isSetUp":true,"firstOpened":794000000,"lastCopy":795000000,"health":\
        {"startedAt":795549600,"monthsDone":3,"bookmark":"AAAA","lastRead":795549600,"hasFound":true}}
        """
    let folder = FileManager.default.temporaryDirectory.appending(path: "logic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(old.utf8).write(to: folder.appending(path: "app.local.json"))
    let file = LocalStateFile(beside: folder.appending(path: "app.sqlite"), of: phone.store, now: now)
    // It doesn't see the opening again.
    #expect(file.state.isSetUp && file.state.lastCopy == Date(timeIntervalSinceReferenceDate: 795_000_000))
    #expect(file.state.health.isComplete && file.state.health.nights == nil)

    func known() throws -> Known { try phone.store.refresh(health: file.state.health, now: now, in: zone) }
    #expect(try known().workouts.count == workouts && known().nights == nil)
    #expect(try known().decide().facts.recovery == nil)

    let nights = FakeNights(at: now)
    try await NightImport(into: phone.store, from: nights, file: file).run(now: now, in: zone)
    let first = await nights.asked.count
    #expect(first >= 80)
    try await HealthImport(into: phone.store, from: health, file: file).run(now: now, in: zone)
    try await NightImport(into: phone.store, from: nights, file: file).run(now: now, in: zone)
    #expect(await nights.asked.count == first + 1)
    #expect(try known().workouts.count == workouts && known().nights?.count == 80)
}
