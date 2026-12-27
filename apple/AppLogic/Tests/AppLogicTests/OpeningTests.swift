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
        try store.guessWeek(known(), locale: locale)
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
    // The careful start wants more runs of a week that is only a guess.
    #expect(try phone.known().config.plan.isMixGuessed)
    try phone.store.save(week!, saying: .mix, now: now)
    #expect(try !phone.known().config.plan.isMixGuessed)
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
    // Another unit for the gym says nothing about the week.
    week.weightUnit = .kg
    try other.store.write(now: now) { [week] in try $0.save(week) }
    #expect(try other.settings().week == week && other.settings().guess!.parts.contains(.time))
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

    // Also if they had said only a part of it.
    let (partly, new) = (try Phone(), try Phone())
    for phone in [partly, new] {
        try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
        try phone.guess()
    }
    try partly.store.save(own(.strength), saying: .mix, now: now)
    _ = try new.store.bringIn(partly.store.export())
    #expect(try new.settings().week == own(.strength) && !new.settings().guess!.parts.contains(.mix))
}

/// What the user said on this phone stays, whatever the dates are, and the rest of a guess comes from the copy.
@Test func aCopyReplacesOnlyWhatIsStillAGuess() async throws {
    let before = try Phone()
    var old = own(.strength)
    (old.minutes, old.daysAWeek, old.liftsTrainLegs) = ([0, 45, 45, 45, 45, 90, 0], 4, true)
    try before.store.write(now: now.addingTimeInterval(-90 * 86_400)) { [old] in try old.save($0) }

    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    try phone.guess()
    let guessed = try #require(try phone.settings().week)
    try phone.store.save(guessed, saying: .mix, now: now)
    _ = try phone.store.bringIn(before.store.export())
    var expected = old
    expected.mix = guessed.mix
    #expect(try phone.settings().week == expected && phone.settings().guess == nil)

    // Yes to all of it, with nothing changed: from then on it is as new as any other word of theirs.
    let other = try Phone()
    try await other.read(InventedHealth(.runner, now: now, calendar: calendar))
    try other.guess()
    for part in try #require(try other.settings().guess).parts {
        try other.store.save(guessed, saying: part, now: now)
    }
    _ = try other.store.bringIn(before.store.export())
    #expect(try other.settings().week == guessed && other.settings().guess == nil)
}

/// A day off is closed only once the user says so, and a copy never opens one or takes it for a rest day.
@Test func aDayOffIsTheUsersWord() async throws {
    let (phone, before) = (try Phone(), try Phone())
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    try phone.guess()
    #expect(try phone.settings().guess?.daysOff == [1, 5] && phone.settings().week?.closedDays == [])

    var old = own(.running)
    old.close([3], asRestDays: true)
    try before.store.write(now: now) { [old] in try old.save($0) }
    // Another answer says nothing about Wednesday.
    let other = try Phone()
    try await other.read(InventedHealth(.busy, now: now, calendar: calendar))
    try other.guess()
    #expect(try other.settings().guess?.daysOff == [7])
    try other.store.save(other.settings().week!, saying: .longRunDay, now: now)
    _ = try other.store.bringIn(before.store.export())
    #expect(try other.settings().week?.closedDays == [3] && other.settings().week?.restDays == [3])

    var said = try #require(try phone.settings().week)
    said.close([1, 5], asRestDays: false)
    try phone.store.save(said, saying: .daysOff, now: now)
    _ = try phone.store.bringIn(before.store.export())
    #expect(try phone.settings().week?.closedDays == [1, 3, 5] && phone.settings().week?.restDays == [3])

    // With the time said too, and a day that nobody asked about called a rest day there.
    for (person, asked, own) in [(InventedHealth.Person.runner, [1, 5], [1, 5]), (.lifter, [], [2])] {
        let both = try Phone()
        try await both.read(InventedHealth(person, now: now, calendar: calendar))
        try both.guess()
        #expect(try both.settings().guess?.daysOff == asked)
        var said = try #require(try both.settings().week)
        said.close(own, asRestDays: true)
        if !asked.isEmpty { try both.store.save(said, saying: .daysOff, now: now) }
        try both.store.save(said, saying: .time, now: now)
        _ = try both.store.bringIn(before.store.export())
        let days = own + [3]
        #expect(try both.settings().week?.closedDays == days.sorted())
        #expect(try both.settings().week?.restDays == Set(days))
    }
}

/// Settings from before the choice: every such day is "I can't" until they say otherwise.
@Test func closedDaysFromBeforeAreAskedAboutOnce() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    var week = own(.running)
    week.close([2, 4], asRestDays: false)
    try phone.store.write(now: now) { [week] in try week.save($0, saysRestDays: false) }
    func asks() throws -> Bool {
        try phone.known().openQuestions(week, nil).contains(.daysOff([2, 4], areClosed: true))
    }
    // Something else that is saved doesn't answer it.
    try phone.store.save(week, now: now)
    #expect(try asks())
    try phone.store.save(week, saying: .daysOff, now: now)
    #expect(try !asks())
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
    #expect(try !phone.known().workouts.isEmpty && phone.known().log.from == nil)
    try phone.guess()
    #expect(try !phone.known().hasPlan)

    // With the newest month in, two days later: nobody knows those two yet.
    await health.fail(after: 5)
    try? await PastImport(
        into: phone.store, workouts: health, nights: nights, file: again, own: "com.example.app"
    ).readRecent(now: now, in: zone)
    #expect(again.state.health.monthsDone == 1 && again.state.health.lastRead == nil)
    let later = try phone.store.refresh(
        health: again.state.health, now: now.addingTimeInterval(2 * 86_400), in: zone)
    #expect(later.history.through == today)
    // One month could allow more than all three do. So there is no pick, whatever the user says, and a run has the
    // limits of someone whose past nobody knows.
    try phone.store.write(now: now) {
        try own(.running).save($0)
        try $0.answer(Question.nothingOlder(.workouts), .bool(true), on: today)
    }
    let partly = try phone.store.refresh(health: again.state.health, now: now, in: zone)
    #expect(partly.hasWeek && !partly.hasPlan && !partly.isPastRead && partly.log.from == nil)
    #expect(partly.log.needsLongestRun(on: today) && partly.ownWorkouts().run?.isEasyOnly == true)

    await health.fail(after: .max)
    await nights.fail(after: .max)
    try await PastImport(
        into: phone.store, workouts: health, nights: nights, file: again, own: "com.example.app"
    ).readRecent(now: now, in: zone)
    #expect(again.state.health.lastRead != nil)
    let recent = everything.count { $0.start > now.addingTimeInterval(-90 * 86_400) }
    #expect(try phone.store.read { try $0.all(Store::Workout.self) }.count == recent)
}

/// The opening draws a day without a workout as a day of rest, so it leaves out what nobody knows.
@Test func onlyWholeKnownWeeksAreDrawn() async throws {
    let phone = try Phone()
    let everything = InventedHealth(.runner, days: 200, now: now, calendar: calendar).all
    let first = today.weekStart.adding(days: -14)
    // Nothing before the Wednesday of two weeks ago: Health can't say whether there was nothing.
    let since = first.adding(days: 2)
    try await phone.read(
        FakeHealth(everything.filter { LocalMoment($0.start, in: zone)!.day >= since }))
    let known = try phone.known()
    #expect(known.workouts.contains { $0.body.day.date < first.adding(days: 7) })
    let weeks = known.pastWeeks(4)
    #expect(weeks.map(\.start) == [first.adding(days: 7)])
    let done = Set(known.workouts.map(\.body.day.date))
    for (index, kinds) in weeks[0].days.enumerated() {
        #expect(kinds.isEmpty == !done.contains(weeks[0].start.adding(days: index)))
    }

    // The same while they come in: read back to a Thursday, that week isn't whole.
    let other = try Phone()
    let health = FakeHealth(everything)
    await health.fail(after: 3)
    try? await HealthImport(into: other.store, from: health, file: other.file, own: "com.example.app")
        .run(now: now, in: zone, byWeek: true)
    #expect(try other.known().pastWeeks(4).isEmpty)
    let coming = try other.known().pastWeeks(4, readBackTo: first.adding(days: 3))
    #expect(coming.map(\.start) == [first.adding(days: 7)])
}

/// The easy days after a race hold in any week, so the question comes in any week.
@Test func aRaceIsAskedAboutInAWeekWithoutRuns() async throws {
    let phone = try Phone()
    var health = InventedHealth(.runner, now: now, calendar: calendar)
    health.raceAgo = 9
    try await phone.read(health)
    try phone.store.write(now: now) { try own(.strength).save($0) }
    let known = try phone.known()
    let race = try #require(known.possibleRace)
    #expect(race.km == 21.1 && known.openQuestions(own(.strength), nil).first == .wasRace(race))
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
    #expect(try next() == .daysOff([1, 5], areClosed: false))
    var closed = try phone.settings().week!
    closed.close([1, 5], asRestDays: true)
    try phone.store.save(closed, saying: .daysOff, now: now)
    #expect(try next() == .time && phone.settings().week == closed)
    // Changing all of it in the settings answers the rest.
    var week = try phone.settings().week!
    week.liftsTrainLegs = false
    try phone.store.write(now: now) { try week.save($0) }
    #expect(try next() == nil)
}
