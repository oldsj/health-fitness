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

    // The app is closed after two more months. What came before them is still to do.
    await health.fail(after: 2)
    await #expect(throws: CocoaError.self) { try await phone.readOlder(health, nights) }
    let half = try phone.saved()
    #expect(
        half.workouts > before.workouts && half.workouts < everything.count && half.nights == before.nights)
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

    // And the rules see what they saw before.
    let known = try phone.known()
    #expect(known.snapshot == recent.snapshot && known.decide() == recent.decide())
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
