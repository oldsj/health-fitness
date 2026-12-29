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

/// Workouts on the same weekdays in each of the weeks before a Monday. 1 is Monday.
private func weeks(
    before monday: LocalDate, _ days: [Int: [HealthWorkout.Kind]], count: Int = 12
) -> [HealthWorkout] {
    (1...count).flatMap { week in
        days.flatMap { weekday, kinds in
            kinds.enumerated().map { index, kind in
                let day = monday.adding(days: weekday - 1 - 7 * week)
                let start = calendar.date(
                    from: DateComponents(
                        year: day.year, month: day.month, day: day.day, hour: 7 + 5 * index))!
                return HealthWorkout(
                    id: UUID(), kind: kind, start: start, end: start.addingTimeInterval(2_400),
                    timeZone: zone,
                    source: "com.example.other", km: kind == .run ? 6 : nil)
            }
        }
    }
}

/// Short walks are a habit on top of any day, and lifting is kept up. A week full of walks with one lift was a mistake.
@Test func shortWalksTakeNoDayAndLiftsAreTwo() async throws {
    func guess(
        _ days: [Int: [HealthWorkout.Kind]], spot: Bool = false
    ) async throws -> (Phone, WeekSettings) {
        let phone = try Phone()
        try await phone.read(FakeHealth(weeks(before: today.weekStart, days)))
        // As an older version left it, with a sore spot that keeps the week as it is.
        if spot {
            try phone.guess()
            var old = try #require(try phone.settings().week)
            old.mix = WeekMix(easy: 3, lift: 1, walk: 3)
            let guess = try #require(try phone.settings().guess)
            try phone.store.write(now: WeekGuess.savedAt) { [old] in try old.save($0, guess: guess) }
            _ = try phone.openKnee()
        }
        try phone.guess()
        return (phone, try #require(try phone.settings().week))
    }
    let usual: [Int: [HealthWorkout.Kind]] = [
        1: [.run], 2: [.lift], 3: [.walk], 4: [.run], 5: [.walk], 6: [.run], 7: [.walk],
    ]
    let (phone, week) = try await guess(usual)
    #expect(week.mix == WeekMix(easy: 3, lift: 2))
    #expect(try phone.settings().guess?.holdsLifts == true)
    let planned = try phone.known().decide().week.days.map(\.main.kind)
    #expect(!planned.contains(.walk))

    #expect(try await guess(usual, spot: true).1.mix == WeekMix(easy: 3, lift: 2))
    // Walks are all the training that this one has beside the lift. And no run goes for a second lift.
    #expect(try await guess([1: [.walk], 3: [.lift], 5: [.walk]]).1.mix == WeekMix(lift: 2, walk: 2))
    let runner = try await guess([1: [.run], 2: [.run], 3: [.lift], 4: [.run], 6: [.run]]).1
    #expect(runner.mix == WeekMix(easy: 4, lift: 1))
}

/// The app once asked "Keep that?" about each part of the week. A yes to it isn't the user's own word, and is freed once.
@Test(arguments: ["the mix", "everything", "a sore spot", "a copy", "Change"])
func anOldYesNoLongerCounts(_ what: String) async throws {
    let days: [Int: [HealthWorkout.Kind]] = [
        1: [.run], 2: [.lift, .walk], 3: [.walk], 4: [.run], 5: [.walk], 6: [.run], 7: [.walk],
    ]
    let phone = try Phone()
    try await phone.read(FakeHealth(weeks(before: today.weekStart, days)))
    // As that version saved it, before it knew the lengths as a part.
    var old = WeekSettings(locale: locale)
    (old.mix, old.level) = (WeekMix(easy: 3, lift: 1, walk: 4), .aggressive)
    let asked = try what == "a copy" ? Phone() : phone
    try asked.store.write(now: WeekGuess.savedAt) { [old] in
        try old.save($0, guess: WeekGuess(parts: [.mix, .daysOff, .time, .longRunDay], weeks: 8))
    }
    // Another number, set by hand under "Change", is their own.
    if what == "Change" { old.mix.easy = 2 }
    try asked.store.save(old, saying: .mix, now: now)
    if what == "Change" {
        try phone.guess()
        #expect(try phone.settings().week?.mix == old.mix && phone.settings().guess?.said == [.mix])
        return
    }
    if what != "the mix" {
        // "No, I can't then", and more days than the app plans by itself.
        old.close([5], asRestDays: false)
        old.daysAWeek = 6
        for part in [WeekGuess.Part.daysOff, .time, .longRunDay] {
            try asked.store.save(old, saying: part, now: now)
        }
        #expect(try asked.settings().guess == nil)
    }
    if what == "a sore spot" { _ = try phone.openKnee() }
    if what == "a copy" {
        try phone.guess()
        _ = try phone.store.bringIn(asked.store.export())
        #expect(try phone.settings().week == old)
    }

    #expect(try phone.guess())
    let (week, guess) = try phone.settings()
    #expect(week?.mix == WeekMix(easy: 3, lift: 2) && guess?.parts.contains(.mix) == true)
    #expect(week?.level == .aggressive && week?.daysAWeek == old.daysAWeek)
    // Never a day that they can't train on.
    if what != "the mix" { #expect(week?.closedDays == [5] && guess?.said == [.daysOff, .other]) }
    #expect(try !phone.guess())

    // From now on what they change is theirs, also if it is the same as before, until they say otherwise.
    var own = try #require(week)
    let before = own
    own.mix = old.mix
    try phone.store.write(now: now) { [own] in try $0.save(own, changedFrom: before) }
    try phone.guess()
    #expect(try phone.settings().week == own && phone.settings().guess.hasOwnParts)
    try phone.store.write(now: now) { [own] in try $0.followPast(own, changedFrom: own, locale: locale) }
    #expect(try phone.guess())
    #expect(try phone.settings().week?.mix == before.mix && !phone.settings().guess.hasOwnParts)
}

/// The week follows what is done, from one Monday to the next. How many days and how many workouts a day there are
/// never grows by itself, whatever the past shows.
@Test func aGuessFollowsButNeverAddsDaysOrDoubles() async throws {
    let monday = today.weekStart
    let phone = try Phone()
    let few = weeks(before: monday, [2: [.run], 4: [.lift], 6: [.run]])
    try await phone.read(FakeHealth(few))
    try phone.guess()
    #expect(try phone.settings().week?.mix == WeekMix(easy: 2, lift: 2))
    #expect(try phone.settings().guess?.changed == today)

    // Much more, on every day of the week and twice on one. This week it changes nothing.
    let next = now.addingTimeInterval(5 * 86_400)
    let more = weeks(
        before: monday.adding(days: 7),
        [
            1: [.run], 2: [.run, .lift], 3: [.ride], 4: [.lift], 5: [.ride], 6: [.run], 7: [.run],
        ]
    ).filter { $0.start > now.addingTimeInterval(-3 * 86_400) }
    let health = FakeHealth(few + more)
    let sunday = now.addingTimeInterval(4 * 86_400)
    try await phone.read(health, at: sunday)
    #expect(try !phone.store.guessWeek(phone.known(at: sunday), locale: locale))

    // After weeks of it the guess has it, in the same number of days.
    let all = try Phone()
    try await all.read(FakeHealth(few))
    try all.guess()
    let later = monday.adding(days: 77)
    let busy = weeks(
        before: later,
        [
            1: [.run], 2: [.run, .lift], 3: [.ride], 4: [.lift], 5: [.ride], 6: [.run], 7: [.run],
        ]
    ).filter { $0.start > now }
    let then = next.addingTimeInterval(70 * 86_400)
    try all.file.update { $0.health.readAgain() }
    try await all.read(FakeHealth(few + busy), at: then)
    #expect(try all.store.guessWeek(all.known(at: then), locale: locale))
    let (week, guess) = try all.settings()
    #expect(week?.mix == WeekMix(easy: 4, ride: 2, lift: 2) && guess?.changed == later)
    #expect(week?.daysAWeek == 5 && week?.allowsTwoWorkouts == false)
    #expect(guess?.usualDays == 7 && guess?.doublesUp == true)
    let known = try all.known(at: then)
    #expect(known.config.plan.maxTrainDays == 5 && !known.config.plan.freeDays.contains(where: \.allowsTwo))

    // Only the user turns it on, and then it stays.
    var own = try #require(week)
    let before = own
    (own.daysAWeek, own.allowsTwoWorkouts) = (6, true)
    try all.store.write(now: then) { [own] in try $0.save(own, changedFrom: before) }
    _ = try all.store.guessWeek(all.known(at: then), locale: locale)
    #expect(try all.settings().week == own && all.settings().guess?.usualDays == nil)
    #expect(try all.settings().guess?.parts.contains(.mix) == true)
}

/// Ten weeks played forward from 3 runs and 2 lifts, by someone who does just what the week holds. For the first 5 of
/// them something is in the way, and the week has to come out of that as it was.
@Test(arguments: ["rides for runs", "sore spot", "ill", "relaxed", "really more", "really less"])
func aGuessComesBackAfterWhatWasInTheWay(_ what: String) async throws {
    let phone = try Phone()
    var done = weeks(before: today.weekStart, [2: [.run], 3: [.lift], 4: [.run], 6: [.lift], 7: [.run]])
    try await phone.read(FakeHealth(done))
    try phone.guess()
    let first = try #require(try phone.settings().week)
    #expect(first.mix.runs == 3 && first.mix.lift == 2 && first.closedDays == [1, 5])
    // It lays them out on their own weekdays.
    let plan = try phone.known(at: now).config.plan
    #expect(plan.usualDays[.easy] == [2, 4, 7] && plan.usualDays[.lift] == [3, 6])

    func change(_ edit: (inout WeekSettings) -> Void) throws {
        let before = try #require(try phone.settings().week)
        var week = before
        edit(&week)
        try phone.store.write(now: now) { [week] in try $0.save(week, changedFrom: before) }
    }
    switch what {
    case "rides for runs": try change { $0.ridesForRuns = true }
    case "relaxed": try change { $0.level = .relaxed }
    case "sore spot": _ = try phone.openKnee()
    case "ill": try phone.store.write(now: now) { try $0.saveFeel(.ill, on: Day(today)) }
    default: break
    }
    for number in 1...10 {
        let mix = try #require(try phone.settings().week).mix
        var (runs, lifts, runKind) = (mix.runs, mix.lift, HealthWorkout.Kind.run)
        switch what {
        case "really more": runs = 4
        case "really less": (runs, lifts) = (2, number < 4 ? 1 : 0)
        case _ where number > 5: break
        case "ill": (runs, lifts) = (0, 1)
        case "relaxed": (runs, lifts) = (runs - 1, lifts - 1)
        default: runKind = .ride
        }
        var days: [Int: [HealthWorkout.Kind]] = [:]
        for day in [2, 4, 7, 5, 1].prefix(runs) { days[day, default: []].append(runKind) }
        for day in [3, 6, 1].prefix(lifts) { days[day, default: []].append(.lift) }
        let monday = today.weekStart.adding(days: 7 * number)
        done += weeks(before: monday, days, count: 1)

        let time = now.addingTimeInterval(Double(7 * number - 2) * 86_400)
        if number == 5 {
            switch what {
            case "rides for runs": try change { $0.ridesForRuns = false }
            case "relaxed": try change { $0.level = .normal }
            case "ill":
                try phone.store.write(now: time) {
                    try $0.takeBack(
                        $0.reader.openReports(), because: .passed, undoMinutes: 5, today: Day(monday))
                }
            default: break
            }
        }
        try phone.file.update { $0.health.readAgain() }
        try await phone.read(FakeHealth(done), at: time)
        try phone.store.guessWeek(phone.known(at: time), locale: locale)
        guard !what.hasPrefix("really") else { continue }
        let week = try #require(try phone.settings().week)
        #expect(
            week.mix == first.mix && week.closedDays == first.closedDays
                && week.longRunDays == first.longRunDays, "week \(number)")
    }
    let last = try #require(try phone.settings().week)
    switch what {
    case "really more": #expect(last.mix.runs == 4 && last.mix.lift == 2 && last.closedDays == [1])
    // More days without anything open none of the two that were off.
    // The two lifts stay, and have a day each, until the user says something else.
    case "really less":
        #expect(last.mix.runs == 2 && last.mix.lift == 2 && last.closedDays == [1, 5])
        #expect(try last.workoutsTooMany == 0 && phone.settings().guess?.holdsLifts == true)
        try change { $0.mix.lift = 0 }
        try phone.store.guessWeek(phone.known(at: now.addingTimeInterval(68 * 86_400)), locale: locale)
        #expect(try phone.settings().week?.mix.lift == 0)
    default: break
    }
}

@Test func whatTheUserSetWinsOverAGuess() async throws {
    let changes: [(WeekGuess.Part, (inout WeekSettings) -> Void)] = [
        (.mix, { $0.mix = WeekMix(easy: 1, lift: 1) }),
        (.time, { $0.minutes = [30, 0, 30, 30, 30, 30, 30] }),
        (.longRunDay, { $0.longRunDays = [3] }), (.lengths, { $0.liftMinutes = 25 }),
        (.other, { ($0.daysAWeek, $0.daysCanMove) = (3, false) }),
    ]
    let monday = today.weekStart
    // Another life: rides and walks, and other days off.
    let other = weeks(
        before: monday, [1: [.ride], 3: [.ride], 4: [.walk], 5: [.ride], 6: [.lift], 7: [.ride]])
    for (part, change) in changes {
        let phone = try Phone()
        try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
        try phone.guess()
        let before = try #require(try phone.settings().week)
        var own = before
        change(&own)
        try phone.store.write(now: now) { [own] in try $0.save(own, changedFrom: before) }
        #expect(try phone.settings().week == own && phone.settings().guess?.said.contains(part) == true)

        _ = try phone.guess()
        #expect(try phone.settings().week == own)

        // The past turns out to be another one.
        for workout in try phone.known().workouts {
            try phone.store.write(now: now) { try $0.delete(Store::Workout.self, workout.id) }
        }
        try phone.file.update { $0.health.readAgain() }
        try await phone.read(FakeHealth(other), at: now.addingTimeInterval(60))
        #expect(try phone.guess())
        let after = try #require(try phone.settings().week)
        #expect((after.mix == own.mix) == (part == .mix))
        #expect((after.minutes == own.minutes) == (part == .time))
        if part == .longRunDay { #expect(after.longRunDays == [3]) }
        if part == .lengths { #expect(after.liftMinutes == 25) }
        #expect(after.daysAWeek == own.daysAWeek && after.daysCanMove == own.daysCanMove)
    }
}

/// Nothing is planned on a day that they never train on. A copy never opens one that the user closed.
@Test func daysWithoutTrainingStayFree() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    try phone.guess()
    let guessed = try #require(try phone.settings().week)
    #expect(guessed.closedDays == [1, 5] && guessed.restDays.isEmpty)
    let known = try phone.known()
    let planned = known.decide().week.days.filter { $0.main.kind != .rest }
    #expect(!planned.isEmpty && planned.allSatisfy { ![1, 5].contains($0.day.weekday) })

    // The user opens Monday, and closes Thursday as a usual rest day.
    var said = guessed
    said.minutes[0] = 45
    said.close([4], asRestDays: true)
    try phone.store.write(now: now) { [said] in try $0.save(said, changedFrom: guessed) }
    let before = try Phone()
    var old = own(.running)
    old.close([1, 3], asRestDays: true)
    try before.store.write(now: now) { [old] in try old.save($0) }
    _ = try phone.store.bringIn(before.store.export())
    #expect(try phone.settings().week?.closedDays == [4, 5] && phone.settings().week?.restDays == [4])
    #expect(try phone.settings().week?.minutes[0] == 45)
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
    #expect(race.km == 21.1 && known.openQuestions(own(.strength)).first == .wasRace(race))
}
