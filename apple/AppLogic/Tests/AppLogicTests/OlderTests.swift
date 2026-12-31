import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

// Everything that Health has from before the last 90 days.

extension Phone {
    fileprivate func saved() throws -> (workouts: Int, nights: Int) {
        try store.read { (try $0.all(Store::Workout.self).count, try $0.all(DailyMetric.self).count) }
    }
}

@Test func theOlderPastStopsAnywhereAndGoesOn() async throws {
    let phone = try Phone()
    let everything = InventedHealth(.runner, days: 300, now: now, calendar: calendar).all
    let (health, nights) = (FakeHealth(everything), FakeNights(days: 120, at: now))

    // Not before the newest 90 days are in.
    try await phone.readOlder(health, nights)
    #expect(try phone.saved() == (0, 0) && phone.file.state.older == nil)
    try await phone.read(health)
    try await phone.read(nights)
    let recent = try phone.known()
    let before = try phone.saved()

    // Both go back side by side. One stops after two more months and the other after ten nights, and what came
    // before them is still to do.
    await health.fail(after: 2)
    await nights.fail(after: 1)
    await #expect(throws: CocoaError.self) { try await phone.readOlder(health, nights) }
    let half = try phone.saved()
    #expect(half.workouts > before.workouts && half.workouts < everything.count)
    #expect(half.nights == before.nights + 10)
    let from = try #require(phone.file.state.older?.workoutsFrom)
    #expect(from == today.adding(days: -150) && phone.file.state.older?.finishedAt == nil)

    // The next start reads only what is missing, and stops once more in the nights.
    await health.fail(after: .max)
    await nights.fail(after: 1)
    let file = LocalStateFile(beside: phone.url, of: phone.store, now: now)
    let older = OlderImport(
        into: phone.store, workouts: health, nights: nights, file: file, own: "com.example.app")
    let asked = await health.asked.count
    await #expect(throws: CocoaError.self) { try await older.run(now: now, in: zone) }
    #expect(
        await health.asked.dropFirst(asked).allSatisfy {
            $0 < calendar.date(byAdding: .day, value: -170, to: now)!
        })
    #expect(try phone.saved().workouts == everything.count)
    await nights.fail(after: .max)
    try await older.run(now: now, in: zone)
    #expect(try phone.saved() == (everything.count, 120) && file.state.older?.finishedAt == now)

    // Reading everything a second time changes nothing.
    let export = try phone.store.export()
    try file.update { $0.older = nil }
    try await older.run(now: now.addingTimeInterval(60), in: zone)
    #expect(try phone.store.export() == export)

    // And the rules see what they saw before. Only the days before the first workout of the newest 90 are
    // known now, because there is one from before them.
    let known = try phone.known()
    let read = today.adding(days: -89)
    #expect(known.log.from == read && recent.log.from == recent.workouts.map(\.body.day.date).min())
    var log = recent.log
    log.from = read
    #expect(known.log == log && known.decide() == recent.decide())
    let (after, first) = (known.snapshot.derived, recent.snapshot.derived)
    #expect(after.recovery == first.recovery && after.pain == first.pain && after.race == first.race)
}

/// The newest 90 days start over then, on a later day, and what is older has to go on from there.
@Test(arguments: [("closed", 10), ("only ours", 0), ("only ours", 10), ("a month", 30)])
func noDayIsLeftOutWhenHealthOpensLater(_ first: String, after days: Int) async throws {
    let phone = try Phone()
    // Health always gives an app its own workouts, also those from before it was installed again.
    let ours = [5, 200].map { ago in
        let start = now.addingTimeInterval(-Double(ago) * 86_400)
        return HealthWorkout(
            id: UUID(), kind: .run, start: start, end: start.addingTimeInterval(1_800), timeZone: zone,
            source: "com.example.app.watchkitapp", km: 3)
    }
    let everything = InventedHealth(.runner, days: 300, now: now, calendar: calendar).all + ours
    let before =
        switch first {
        case "closed": FakeHealth([])
        case "only ours": FakeHealth(ours)
        default: FakeHealth(everything, from: now.addingTimeInterval(-30 * 86_400))
        }
    let noNights = FakeNights(days: 1, at: now)
    await noNights.shutOff()
    try await phone.read(before)
    try await phone.read(noNights)
    try await phone.readOlder(before, noNights)
    #expect(phone.file.state.older?.finishedAt == now)

    let later = now.addingTimeInterval(Double(days) * 86_400 + 60)
    if first == "only ours" { try phone.file.update { $0.health.readAgain() } }
    let (health, nights) = (FakeHealth(everything, isNews: false), FakeNights(days: 120, at: now))
    try await phone.read(health, at: later)
    try await phone.read(nights, at: later)
    try await phone.readOlder(health, nights, at: later)
    #expect(try phone.saved() == (everything.count, 120) && phone.file.state.older?.finishedAt == later)

    // And after that there is nothing left to read.
    let asked = await health.asked.count
    try await phone.readOlder(health, nights, at: later)
    #expect(await health.asked.count == asked)
}

/// A file from before the app remembered where the older reading began can have such a hole in it.
@Test func aHoleFromAnEarlierVersionClosesByItself() async throws {
    let phone = try Phone()
    let everything = InventedHealth(.runner, days: 300, now: now, calendar: calendar).all
    let (health, nights) = (FakeHealth(everything), FakeNights(days: 120, at: now))
    try await phone.read(health)
    try await phone.read(nights)
    try phone.file.update {
        $0.older = .init(
            workoutsFrom: today.adding(days: -300), nightsFrom: today.adding(days: -120),
            nightsMethod: NightImport.method, finishedAt: now)
    }
    let file = LocalStateFile(beside: phone.url, of: phone.store, now: now)
    #expect(file.state.older?.finishedAt == now)
    try await OlderImport(
        into: phone.store, workouts: health, nights: nights, file: file, own: "com.example.app"
    ).run(now: now, in: zone)
    #expect(try phone.saved() == (everything.count, 120))
}

@Test func yearsOfHistoryDontGrowTheDay() async throws {
    func known(days: Int) async throws -> Known {
        let phone = try Phone()
        let health = InventedHealth(.runner, days: days, now: now, calendar: calendar)
        let nights = InventedNights(.nothing, now: now, calendar: calendar)
        try await phone.read(health)
        try await phone.readOlder(health, nights)
        return try phone.known()
    }
    let (months, years) = (try await known(days: 200), try await known(days: 700))
    #expect(years.workouts.map(\.id) == months.workouts.map(\.id) && years.history == months.history)
    #expect(years.snapshot == months.snapshot && years.mornings().count == months.mornings().count)
}

/// A sore spot that settled long ago still knows which workouts its check-ins were about.
@Test func anOldCheckInKeepsItsWorkout() async throws {
    let phone = try Phone()
    let run = HealthWorkout(
        id: UUID(), kind: .run, start: now.addingTimeInterval(3_600), end: now.addingTimeInterval(6_000),
        timeZone: zone, source: "com.example.runs", km: 5)
    let knee = try phone.openKnee()
    try phone.checkIn(knee, during: 4, at: run.end.addingTimeInterval(600))
    try await phone.read(FakeHealth([run]), at: run.end.addingTimeInterval(1_200))
    let soon = try phone.known(at: run.end.addingTimeInterval(1_200)).spots.first?.record
    #expect(soon?.checkIns.first?.session?.id == RecordID(run.id).text)
    #expect(try phone.known(at: now.addingTimeInterval(300 * 86_400)).spots.first?.record == soon)
}

/// Reading all of Health again only shows what is there, and Health's own news of a deletion can be lost. A workout
/// goes only if Health is asked for it and clearly shows the ones around it. Everything else stays.
@Test(arguments: [
    "deleted", "deleted, and the state file is lost", "stopped halfway", "locked while it asks",
    "permission taken away", "only the last month is shared", "a copy on a new phone",
    "most of it is missing",
])
func aFullReadRemovesOnlyWhatWasDeleted(_ what: String) async throws {
    let phone = try Phone()
    func ours(_ kind: HealthWorkout.Kind, daysAgo: Double, lift: UUID? = nil) -> HealthWorkout {
        let start = now.addingTimeInterval(-daysAgo * 86_400)
        return HealthWorkout(
            id: UUID(), kind: kind, start: start, end: start.addingTimeInterval(1_800), timeZone: zone,
            source: "com.example.app.watchkitapp", km: kind == .run ? 3 : nil, liftID: lift)
    }
    let own = [ours(.run, daysAgo: 5), ours(.lift, daysAgo: 40, lift: UUID()), ours(.run, daysAgo: 200)]
    let theirs = InventedHealth(.runner, days: 300, now: now, calendar: calendar).all
    let everything = theirs + own
    let nights = InventedNights(.nothing, now: now, calendar: calendar)
    func ids() throws -> Set<RecordID> {
        try phone.store.read { Set(try $0.all(Store::Workout.self).map(\.id)) }
    }

    let isCopy = what == "a copy on a new phone"
    if isCopy {
        let old = try Phone()
        try await old.read(FakeHealth(everything))
        try await old.readOlder(FakeHealth(everything), nights)
        _ = try phone.store.bringIn(old.store.export(), now: now, in: zone, own: "com.example.app")
    } else {
        try await phone.read(FakeHealth(everything))
        try await phone.readOlder(FakeHealth(everything), nights)
    }
    let before = try ids()
    #expect(before == Set(everything.map { RecordID($0.id) }))

    // Deleted while nobody listened: one of the last days, one of long ago, and one of ours.
    let gone = [theirs[3], theirs[80], own[0]]
    var left = everything.filter { workout in !gone.contains { $0.id == workout.id } }
    switch what {
    case "permission taken away": left = Array(own.dropFirst())
    case "most of it is missing": left = left.enumerated().filter { $0.offset % 3 == 0 }.map(\.element)
    default: break
    }
    let isShort = what == "only the last month is shared"
    let health = FakeHealth(left, from: isShort ? now.addingTimeInterval(-30 * 86_400) : nil)
    await health.loseBookmark()
    let later = now.addingTimeInterval(60)
    var file = phone.file
    if what == "deleted, and the state file is lost" {
        try FileManager.default.removeItem(
            at: phone.url.deletingPathExtension().appendingPathExtension("local.json"))
        file = LocalStateFile(beside: phone.url, of: phone.store, now: later)
    } else {
        try file.update { $0.health.readAgain() }
    }
    func read() async throws {
        try await HealthImport(into: phone.store, from: health, file: file, own: "com.example.app")
            .run(now: later, in: zone)
        try await OlderImport(
            into: phone.store, workouts: health, nights: nights, file: file, own: "com.example.app"
        ).run(now: later, in: zone)
    }
    let removed = before.subtracting([theirs[3], theirs[80]].map { RecordID($0.id) })
    switch what {
    case "deleted", "deleted, and the state file is lost":
        try await read()
        #expect(try ids() == removed)
    case "stopped halfway", "locked while it asks":
        if what == "stopped halfway" { await health.fail(after: 5) } else { await health.lockForIDs(true) }
        await #expect(throws: CocoaError.self) { try await read() }
        #expect(try ids() == before)
        // The next one gets to the end.
        await health.fail(after: .max)
        await health.lockForIDs(false)
        try await read()
        #expect(try ids() == removed)
    default:
        try await read()
        #expect(try ids() == before)
    }
}
