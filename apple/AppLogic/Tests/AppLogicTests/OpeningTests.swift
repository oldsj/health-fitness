import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

// The first launch: the past comes in, and the week starts from it as a guess that never stands for the user's own.

private let locale = Locale(identifier: "en_US")

extension Phone {
    fileprivate func settings() throws -> (week: WeekSettings?, guess: WeekGuess?) {
        try store.read { (try WeekSettings($0), try $0.weekGuess()) }
    }

    @discardableResult
    fileprivate func guess() throws -> Bool {
        try store.guessWeek(known(), health: file.state.health, locale: locale)
    }
}

private func own(_ start: StartingMix) -> WeekSettings {
    var week = WeekSettings(locale: locale)
    week.mix = start.mix()
    return week
}

@Test func nothingIsPlannedWithoutAWeek() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    // The default of the rules is the week of the examples.
    #expect(try phone.known().config.plan.mix == Mix() && !phone.known().hasPlan && phone.known().needsWeek)
    // There are still limits, and a way to record.
    #expect(try phone.known().ownWorkouts().run != nil)

    try phone.guess()
    let (week, guess) = try phone.settings()
    #expect(week!.mix.runs > 0 && guess!.parts.contains(.mix) && guess!.weeks >= 4)
    #expect(try phone.known().hasPlan)
}

@Test func withoutAUsualWeekOnlyTheUserCanSay() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.little, now: now, calendar: calendar))
    try phone.guess()
    #expect(try phone.settings().week!.isOpen && !phone.known().hasPlan && !phone.known().needsWeek)

    try phone.store.write(now: now) {
        try $0.answer(Question.nothingOlder(.workouts), .bool(true), on: today)
    }
    #expect(try phone.known().needsWeek && !phone.known().hasPlan)
    try phone.store.save(own(.getMoving), saying: .mix, now: now)
    #expect(try phone.known().hasPlan && phone.settings().guess!.parts == [.time])
}

@Test func aGuessNeverReplacesTheUsersOwn() async throws {
    let phone = try Phone()
    try phone.store.write(now: now) { try own(.riding).save($0) }
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    #expect(try !phone.guess())
    #expect(try phone.settings().week == own(.riding) && phone.settings().guess == nil)

    // What they said about a guess stays too, and the rest of it is still one.
    let other = try Phone()
    try await other.read(InventedHealth(.runner, now: now, calendar: calendar))
    try other.guess()
    var week = try #require(try other.settings().week)
    week.mix = StartingMix.strength.mix()
    try other.store.save(week, saying: .mix, now: now)
    #expect(try !other.guess())
    #expect(try other.settings().week == week && !other.settings().guess!.parts.contains(.mix))
    for part in WeekGuess.Part.allCases { try other.store.save(week, saying: part, now: now) }
    #expect(try other.settings().week == week && other.settings().guess == nil)
}

/// Whatever their dates are: the copy can be older than the first launch on this phone.
@Test func aSavedCopyWinsOverAGuess() async throws {
    let before = try Phone()
    try before.store.write(now: now.addingTimeInterval(-90 * 86_400)) { try own(.strength).save($0) }
    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    try phone.guess()
    _ = try phone.store.bringIn(before.store.export())
    #expect(try phone.settings().week == own(.strength) && phone.settings().guess == nil)
    #expect(try !phone.guess())
    #expect(try phone.settings().week == own(.strength))

    // Also if they had said only a part of it, however often the guess was made better here.
    let everything = InventedHealth(.runner, now: now, calendar: calendar).all
    let (partly, new) = (try Phone(), try Phone())
    try await partly.read(FakeHealth(everything))
    try partly.guess()
    try partly.store.save(own(.strength), saying: .mix, now: now)
    let health = FakeHealth(everything)
    for months in [1, 1, .max] {
        await health.fail(after: months)
        try? await new.read(health)
        #expect(try new.guess())
    }
    _ = try new.store.bringIn(partly.store.export())
    #expect(try new.settings().week == own(.strength) && !new.settings().guess!.parts.contains(.mix))
}

@Test func theOpeningGoesOnWhereItStopped() async throws {
    let phone = try Phone()
    let everything = InventedHealth(.runner, days: 200, now: now, calendar: calendar).all
    let (health, nights) = (FakeHealth(everything), FakeNights(days: 60, at: now))
    let past = PastImport(
        into: phone.store, workouts: health, nights: nights, file: phone.file, own: "com.example.app")
    try phone.file.update { $0.isOpeningBegun = true }

    // Two weeks of the newest month, and the app is closed.
    await health.fail(after: 2)
    await nights.fail(after: 0)
    await #expect(throws: CocoaError.self) { try await past.readRecent(now: now, in: zone) }
    // Closed again: only what is on disk is left.
    let again = LocalStateFile(beside: phone.url, of: phone.store, now: now)
    #expect(again.state.hasBegun && !again.state.isSetUp && again.state.health.monthsDone == 0)
    #expect(try !phone.known().pastWeeks(2).flatMap(\.workouts).isEmpty && phone.known().log.from == nil)
    try phone.guess()
    #expect(try !phone.known().hasPlan)

    await health.fail(after: .max)
    await nights.fail(after: .max)
    try await PastImport(
        into: phone.store, workouts: health, nights: nights, file: again, own: "com.example.app"
    ).readRecent(now: now, in: zone)
    #expect(again.state.health.lastRead != nil)
    let recent = everything.count { $0.start > now.addingTimeInterval(-90 * 86_400) }
    #expect(try phone.store.read { try $0.all(Store::Workout.self) }.count == recent)
}

@Test func oneQuestionAtATimeInOrder() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    try phone.guess()
    func next() throws -> OpenQuestion? {
        let (week, guess) = try phone.settings()
        return try phone.known().openQuestions(week!, guess).first
    }
    #expect(try next() == .mix)
    try phone.store.save(phone.settings().week!, saying: .mix, now: now)
    #expect(try next() == .time)
    // Changing all of it in the settings answers the rest.
    var week = try phone.settings().week!
    week.liftsTrainLegs = false
    try phone.store.write(now: now) { try week.save($0) }
    #expect(try next() == nil)
}
