import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

// The past, before the user has said anything about their week.

private func past(_ phone: Phone, _ health: any HealthSource, _ nights: any NightSource) -> PastImport {
    PastImport(
        into: phone.store, workouts: health, nights: nights, file: phone.file, own: "com.example.app")
}

@Test func thePastComesInWithoutAWeek() async throws {
    let phone = try Phone()
    let everything = InventedHealth(.runner, days: 300, now: now, calendar: calendar).all
    let (health, nights) = (FakeHealth(everything), FakeNights(days: 120, at: now))
    let past = past(phone, health, nights)
    #expect(try past.found(now: now, in: zone).stage == .waiting)

    // The newest month is enough to show something, but not to say what is usual. It comes in 5 parts.
    await health.fail(after: 5)
    await nights.fail(after: 0)
    await #expect(throws: CocoaError.self) { try await past.readRecent(now: now, in: zone) }
    let first = try past.found(now: now, in: zone)
    #expect(first.stage == .usable && first.workouts[.run]! > 0 && first.nights == 0)
    #expect(first.firstDay! >= today.adding(days: -31) && first.longestRun!.km > 0)
    #expect(first.usualWeek == .unknown(weeks: 0))

    // The rest of it goes on from there, and every part says more.
    await health.fail(after: .max)
    await nights.fail(after: .max)
    try await past.readRecent(now: now, in: zone)
    let recent = try past.found(now: now, in: zone)
    #expect(recent.stage == .recent && recent.workouts[.run]! > first.workouts[.run]! && recent.nights == 80)
    guard case .week(let week) = recent.usualWeek else { throw CocoaError(.featureUnsupported) }
    #expect(week.runs!.count > 0 && WeekMix(week).runs == week.runs!.count)
    try await past.readOlder(now: now, in: zone)
    let all = try past.found(now: now, in: zone)
    #expect(all.stage == .everything && !all.isNothing && all.nights == 120)
    // One that two apps saved counts once.
    let saved = try phone.store.read { try $0.all(Store::Workout.self) }
    #expect(saved.count == everything.count)
    #expect(all.workouts.values.reduce(0, +) == saved.count(where: \.body.counts))
    #expect(all.usualWeek == recent.usualWeek && all.longestRun == recent.longestRun)
    #expect(all.firstDay! < recent.firstDay!)

    // Nobody has set a week by now, and nothing of it was saved as if they had.
    #expect(try phone.store.read { try WeekSettings($0) == nil && $0.config() == nil })
}

@Test func nothingInHealthIsAnAnswerOfItsOwn() async throws {
    let phone = try Phone()
    let past = past(phone, FakeHealth([]), InventedNights(.nothing, now: now, calendar: calendar))
    try await past.readRecent(now: now, in: zone)
    let recent = try past.found(now: now, in: zone)
    #expect(recent.stage == .recent && !recent.isNothing && recent.usualWeek == .unknown(weeks: 0))
    try await past.readOlder(now: now, in: zone)
    let all = try past.found(now: now, in: zone)
    #expect(all.isNothing && all.firstDay == nil && all.longestRun == nil)

    // Access can come later, and then it isn't nothing any more.
    let health = InventedHealth(.runner, days: 60, now: now, calendar: calendar)
    let again = PastImport(
        into: phone.store, workouts: health, nights: FakeNights(days: 90, at: now), file: phone.file,
        own: "com.example.app")
    try await again.readRecent(now: now, in: zone)
    #expect(try !again.found(now: now, in: zone).isNothing)
}
