import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

/// 6 in the morning, some days after the Wednesday.
private func morning(_ days: Int) -> Date {
    calendar.date(byAdding: .day, value: days, to: now)!.addingTimeInterval(-6 * 3_600)
}

extension Phone {
    fileprivate func setUp(_ start: StartingMix, _ change: (inout WeekSettings) -> Void = { _ in }) throws {
        var week = WeekSettings(locale: Locale(identifier: "de_DE"))
        week.mix = start.mix()
        change(&week)
        try store.write(now: now.addingTimeInterval(-9 * 86_400)) { try week.save($0) }
    }

    /// What the app does when it opens, and after every change.
    fileprivate func open(at time: Date) throws -> (known: Known, pick: Recommendation) {
        let known = try known(at: time)
        let pick = known.decide()
        try store.write(now: time) { try $0.keep(pick, known) }
        return (known, pick)
    }
}

@Test(arguments: StartingMix.allCases) func everyMixGetsAPick(_ start: StartingMix) async throws {
    let phone = try Phone()
    try phone.setUp(start)
    try await phone.read(InventedHealth(start == .running ? .runner : .lifter, now: now, calendar: calendar))
    let (known, pick) = try phone.open(at: now)
    let cells = known.cells(pick)
    #expect(cells.count == 7 && cells.contains { $0.state == .planned && $0.kind != .rest })
    let text = try String(decoding: JSONEncoder().encode(pick), as: UTF8.self).lowercased()
    #expect(text.contains("long run") == (start == .running))
    #expect(known.config.plan.freeDays.count == 7 && known.config.plan.unit == .km)
}

/// Someone new, whose first long run is by far the longest here. Whether it followed its pick is known for as long as
/// it counts for the most to run, and also on a day after which the pick itself is no longer looked at.
@Test(arguments: [true, false], [true, false])
func aRunIsHeldAgainstItsPickForAMonth(asPlanned: Bool, isStarted: Bool) async throws {
    let phone = try Phone()
    try phone.setUp(.running)
    func run(_ days: Int, km: Double, pick: UUID? = nil) -> HealthWorkout {
        let start = morning(days).addingTimeInterval(3_600)
        return HealthWorkout(
            id: UUID(), kind: .run, start: start, end: start.addingTimeInterval(km * 380), timeZone: zone,
            source: "com.example.runs", km: km, activeMinutes: km * 6.3, planID: pick)
    }
    let health = FakeHealth([-6, -4, -2].map { run($0, km: 5) })
    try await phone.read(health)
    try phone.store.write(now: now) { writer in
        try writer.answer(Question.nothingOlder(.workouts), .bool(true), on: today)
        try writer.answer(Question.longestRunKm, .number(12), on: today)
    }
    var long: Int?
    for day in 1...35 {
        try await phone.read(health, at: morning(day))
        let (known, pick) = try phone.open(at: morning(day))
        if long == nil, pick.pick.kind == .long, let planned = pick.pick.run?.km {
            #expect(planned > 1.25 * 5)
            long = day
            let kept = try phone.store.read { try $0.all(Store::Pick.self) }.last {
                $0.body.day.date == known.today
            }
            let id = UUID(uuidString: try #require(kept).id.text)
            await health.add(run(day, km: asPlanned ? planned : 21.1, pick: isStarted ? id : nil))
        } else if let long, day > long {
            if (day - long) % 3 == 0 { await health.add(run(day, km: 5)) }
            let isOpen = known.possibleRace != nil
            #expect(isOpen == (!asPlanned && day < long + 30), "\(day - long) days later")
        }
    }
    #expect(long != nil)
}

/// A Tuesday with a quality run, which needs the user to feel fine.
@Test func tiredIsNotForGood() async throws {
    let phone = try Phone()
    try phone.setUp(.running)
    let monday = morning(-2)
    try await phone.read(InventedHealth(.runner, now: monday, calendar: calendar), at: monday)
    _ = try phone.open(at: monday)

    let tuesday = morning(-1)
    try await phone.read(InventedHealth(.runner, now: tuesday, calendar: calendar), at: tuesday)
    let day = Day(today.adding(days: -1))
    try phone.store.write(now: tuesday) { try $0.saveFeel(.tired, on: day) }
    let tired = try phone.open(at: tuesday.addingTimeInterval(1))
    #expect(tired.pick.pick.kind != .quality && tired.pick.changes.map(\.kind) == [.quality])
    try phone.store.write(now: tuesday.addingTimeInterval(2)) { try $0.saveFeel(.fine, on: day) }
    let fine = try phone.open(at: tuesday.addingTimeInterval(3))
    #expect(fine.pick.pick.kind == .quality)
    #expect(fine.known.cells(fine.pick).prefix(2).map(\.state) == [.skipped, .today])

    // Looking again keeps no second copy.
    _ = try phone.open(at: tuesday.addingTimeInterval(4))
    #expect(try phone.store.read { try $0.all(Pick.self, days: day...day) }.count == 2)

    // The run comes in, and nobody said what it was.
    let km = try #require(fine.pick.pick.run?.km)
    func run(km: Double) throws -> (known: Known, pick: Recommendation) {
        let at = tuesday.addingTimeInterval(7_200)
        try phone.store.write(now: at) { writer in
            try writer.save(
                Store::Workout(
                    type: "run", startedAt: Moment(at.addingTimeInterval(-2_000)), endedAt: Moment(at),
                    day: day,
                    tz: zone.identifier, sourceBundle: "com.example.runs", km: km),
                id: RecordID("0c0c0c0c-0000-4000-8000-0000000000aa")!)
        }
        return try phone.open(at: at.addingTimeInterval(1))
    }
    // Far longer than the pick, so it was another run.
    #expect(try run(km: 2 * km).known.history.runs.last?.kind == nil)
    let done = try run(km: km)
    #expect(done.known.history.runs.last?.kind == .quality)
    #expect(done.pick.isDone && done.known.cells(done.pick)[1].state == .done)
}

/// From the watch, for example. The phone opens later, and only then does it read Health again.
@Test func aRunCountsBeforeHealthIsReadAgain() async throws {
    let phone = try Phone()
    try phone.setUp(.running)
    let tuesday = morning(-1)
    try await phone.read(InventedHealth(.runner, now: tuesday, calendar: calendar), at: tuesday)
    let before = try phone.open(at: now)
    #expect(!before.pick.isDone && before.pick.pick.kind.isRun)
    try phone.store.write(now: now) { writer in
        try writer.save(
            Store::Workout(
                type: "run", startedAt: Moment(now.addingTimeInterval(-2_000)), endedAt: Moment(now),
                day: Day(today), tz: zone.identifier, sourceBundle: "com.example.app",
                km: before.pick.pick.run?.km))
    }
    let after = try phone.open(at: now.addingTimeInterval(60))
    #expect(after.pick.isDone)
    // The days since the last look don't turn into days off.
    #expect(after.known.history.through == today.adding(days: -1))
    #expect(after.known.inputs(choosing: nil).today.trainingThrough == today.adding(days: -1))
}

/// Only a ride of yesterday is here. Whether there was a run too, nobody knows.
@Test func aDayThatIsPartlyKnownStillCountsAsUnknown() async throws {
    let phone = try Phone()
    try phone.setUp(.running)
    let monday = morning(-2)
    try await phone.read(InventedHealth(.runner, now: monday, calendar: calendar), at: monday)
    // Nothing but the days since then holds a hard session back.
    try phone.store.write(now: now) { try $0.saveFeel(.fine, on: Day(today)) }
    let before = try phone.open(at: now).pick
    #expect(before.limits.blockedRuns.contains(.quality))
    let yesterday = now.addingTimeInterval(-86_400)
    try phone.store.write(now: now) { writer in
        try writer.save(
            Store::Workout(
                type: "ride", startedAt: Moment(yesterday), endedAt: Moment(yesterday + 1_800),
                day: Day(today.adding(days: -1)), tz: zone.identifier, sourceBundle: "com.example.app"))
    }
    let after = try phone.open(at: now.addingTimeInterval(60)).pick
    #expect(after.limits.blockedRuns.contains(.quality) && !after.pick.kind.isHardRun)
}

@Test func aChoiceHoldsForTheDayAndNeverBeatsAStop() async throws {
    let phone = try Phone()
    try phone.setUp(.running)
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    let own = try phone.open(at: now)
    func choose(_ choice: Core::Choice?, after seconds: Double) throws -> Recommendation {
        let time = now.addingTimeInterval(seconds)
        let before = try phone.open(at: time)
        try phone.store.write(now: time) { try $0.choose(choice, insteadOf: before.pick, before.known) }
        return try phone.open(at: time.addingTimeInterval(1)).pick
    }
    let easy = try choose(Core::Choice(.easy), after: 10)
    #expect(easy.isByHand && easy.pick.kind == .easy)
    // It was planned for a later day, so it only moved.
    #expect(own.pick.week.days.contains { $0.day > today && $0.main.kind == .easy })
    #expect(!easy.shifts(from: own.pick).contains { $0.kind == .easy })
    #expect(try choose(nil, after: 20).pick == own.pick.pick)
    let rest = try choose(.notToday, after: 30)
    #expect(rest.isByHand && rest.pick.kind == .rest)
    #expect(try phone.known(at: morning(1)).choice == nil)

    #expect(try choose(Core::Choice(.easy), after: 40).pick.kind == .easy)
    var draft = SpotDraft(area: .knee)
    (draft.side, draft.isNew, draft.signs) = (.left, true, [.gaveWay])
    let known = try phone.known(at: now.addingTimeInterval(50))
    try phone.store.write(now: now.addingTimeInterval(60)) { try $0.openSpot(draft, known) }
    let stopped = try phone.open(at: now.addingTimeInterval(70)).pick
    #expect(!stopped.isByHand && !stopped.pick.kind.isRun)
    #expect(!(stopped.alternatives + stopped.somethingElse).contains { $0.workout.kind.isRun })
}

/// Three runs on the three days with time. Tuesday's doesn't happen, and Friday is the usual rest day.
@Test func aMissedDayOpensTheUsualRestDayUntilTheUserKeepsIt() async throws {
    let phone = try Phone()
    try phone.setUp(.running) {
        $0.mix = WeekMix(easy: 3)
        ($0.minutes, $0.restDays) = ([0, 60, 60, 0, 0, 60, 0], [5])
    }
    let (tuesday, friday) = (today.adding(days: -1), today.adding(days: 2))
    let health = InventedHealth(.runner, now: morning(-1), calendar: calendar)
    try await phone.read(health, at: morning(-1))
    let before = try phone.open(at: morning(-1)).pick
    #expect(before.pick.kind.isTraining && before.week[friday]?.main.kind == .rest)

    // Nobody has read Tuesday to its end yet.
    #expect(try phone.open(at: now).pick.missedDay == nil)
    try await phone.read(health, at: now)
    let open = try phone.open(at: now.addingTimeInterval(1)).pick
    #expect(open.missedDay?.rested == tuesday && open.missedDay?.restDay == friday)
    #expect(open.missedDay?.isOpen == true)
    #expect(open.week.days.map(\.main.kind.isRun) == [false, false, true, false, true, true, false])

    try phone.store.write(now: now.addingTimeInterval(2)) {
        try $0.answer(Question.keepRest, .bool(true), on: friday)
    }
    let kept = try phone.open(at: now.addingTimeInterval(3)).pick
    #expect(kept.missedDay?.isOpen == false && kept.week[friday]?.main.kind == .rest)

    // Saving the settings again keeps both of them. A day with time is no rest day.
    var week = try #require(try phone.store.read { try WeekSettings($0) })
    #expect(week.restDays == [5] && week.daysCanMove)
    (week.minutes[4], week.daysCanMove) = (30, false)
    try phone.store.write(now: now.addingTimeInterval(4)) { [week] in try week.save($0) }
    let saved = try #require(try phone.store.read { try WeekSettings($0) })
    #expect(saved.restDays.isEmpty && !saved.daysCanMove)
}

/// "Not today" on a lift is the same as simply not doing it, on every morning of the rest of the week.
@Test(arguments: [[60, 0, 60, 60, 60, 60, 90], [60, 0, 60, 60, 0, 90, 90], [60, 60, 60, 60, 60, 0, 90]])
func notTodayOnALiftIsLikeMissingIt(minutes: [Int]) async throws {
    var weeks: [[WeekPlan]] = []
    for isTapped in [false, true] {
        let phone = try Phone()
        try phone.setUp(.running) {
            $0.mix = WeekMix(long: 1, easy: 2, lift: 2)
            ($0.minutes, $0.restDays) = (minutes, [])
        }
        let health = FakeHealth(InventedHealth(.runner, now: morning(-2), calendar: calendar).all)
        var (seen, isMissed): ([WeekPlan], Bool) = ([], false)
        // From Monday on, with everything done but the first lift.
        for days in -2...4 {
            let time = morning(days)
            try await phone.read(health, at: time)
            let (known, pick) = try phone.open(at: time)
            if isMissed { seen.append(pick.week) }
            if !isMissed, pick.pick.kind == .lift {
                isMissed = true
                guard isTapped else { continue }
                let later = time.addingTimeInterval(60)
                try phone.store.write(now: later) { try $0.choose(.notToday, insteadOf: pick, known) }
                #expect(try phone.open(at: later.addingTimeInterval(1)).pick.pick.kind == .rest)
            } else {
                await health.record(pick.pick, at: time.addingTimeInterval(3_600))
            }
        }
        #expect(!seen.isEmpty)
        weeks.append(seen)
    }
    #expect(weeks[0] == weeks[1])
}

/// No lift for two weeks, and this week's first one is missed. So the long run gives way to it, and the app says so each
/// morning until the lift is done.
@Test func aRunThatGivesWayToALiftIsNamedUntilTheLiftIsDone() async throws {
    let phone = try Phone()
    try phone.setUp(.running) {
        $0.mix = WeekMix(long: 1, quality: 1, easy: 0, lift: 1)
        ($0.minutes, $0.restDays) = ([60, 0, 60, 0, 0, 0, 90], [])
    }
    let health = FakeHealth(
        InventedHealth(.runner, now: morning(-2), calendar: calendar).all.filter { $0.kind != .lift })
    var (named, isMissed): ([Core::WorkoutKind], Bool) = ([], false)
    // From Monday on, with everything done but the first lift.
    for days in -2...4 {
        try await phone.read(health, at: morning(days))
        try phone.store.write(now: morning(days)) {
            try $0.saveFeel(.fine, on: Day(today.adding(days: days)))
        }
        let pick = try phone.open(at: morning(days)).pick
        if let run = pick.madeRoom {
            #expect(isMissed && run.kind == .long && run.from == today.adding(days: 4) && run.to == nil)
            named.append(pick.pick.kind)
            if pick.pick.kind == .lift {
                #expect(pick.reason.text.hasPrefix("No lift for two weeks"))
                #expect(pick.reason.text.contains("long run"))
            }
        }
        if !isMissed, pick.pick.kind == .lift {
            isMissed = true
        } else {
            await health.record(pick.pick, at: morning(days).addingTimeInterval(3_600))
        }
    }
    #expect(named == [.rest, .rest, .rest, .lift])
}

/// The first pick of a week makes its plan, and the ones after it on that day are held to it.
@Test(arguments: StartingMix.allCases, [true, false])
func openingAgainOnTheSameDayChangesNothing(_ start: StartingMix, daysCanMove: Bool) async throws {
    let phone = try Phone()
    try phone.setUp(start) {
        ($0.minutes, $0.restDays) = ([60, 0, 60, 60, 0, 90, 90], [2])
        $0.daysCanMove = daysCanMove
    }
    let health = FakeHealth(InventedHealth(.runner, now: now, calendar: calendar).all)
    // Wednesday to the Thursday of the next week, without Saturday's workout.
    for days in 0...8 {
        let time = morning(days)
        try await phone.read(health, at: time)
        if days == 5 {
            try phone.store.write(now: time) { try $0.saveFeel(.tired, on: Day(today.adding(days: days))) }
        }
        let first = try phone.open(at: time).pick
        for again in 1...2 {
            #expect(
                try phone.open(at: time.addingTimeInterval(Double(again) * 60)).pick.week == first.week,
                "\(first.day)")
        }
        guard days != 3 else { continue }
        await health.record(first.pick, at: time.addingTimeInterval(3_600))
    }
}

/// Time on Monday, Wednesday and Saturday, and Tuesday is the usual rest day.
@Test(arguments: [true, false])
func aMissedMondayCountsAlsoIfTheAppWasNotOpened(sundayWasOpened: Bool) async throws {
    let phone = try Phone()
    try phone.setUp(.running) {
        $0.mix = WeekMix(easy: 3)
        ($0.minutes, $0.restDays) = ([60, 0, 60, 0, 0, 60, 0], [2])
    }
    let health = FakeHealth(InventedHealth(.runner, now: now, calendar: calendar).all)
    for days in [0, 3] + (sundayWasOpened ? [4] : []) {
        try await phone.read(health, at: morning(days))
        await health.record(try phone.open(at: morning(days)).pick.pick, at: morning(days))
    }
    let (monday, tuesday) = (today.adding(days: 5), today.adding(days: 6))
    try await phone.read(health, at: morning(6))
    let missed = try phone.open(at: morning(6)).pick.missedDay
    // Without Sunday's pick nobody knows what Monday was for.
    #expect((missed?.rested == monday && missed?.restDay == tuesday) == sundayWasOpened)
    #expect(sundayWasOpened || missed == nil)
}

/// With Keep my days a missed Saturday is an extra on Tuesday, the usual rest day, in place of a later run. That
/// day makes the plan of its week.
@Test func anExtraThatWasOnlyChosenLeavesTheLaterRun() async throws {
    let phone = try Phone()
    try phone.setUp(.running) {
        $0.mix = WeekMix(easy: 3)
        ($0.minutes, $0.restDays) = ([60, 0, 60, 0, 0, 60, 0], [2])
        $0.daysCanMove = false
    }
    let health = InventedHealth(.runner, now: now, calendar: calendar)
    for days in [0, 3] {
        try await phone.read(health, at: morning(days))
        _ = try phone.open(at: morning(days))
    }
    try await phone.read(health, at: morning(6))
    let (known, own) = try phone.open(at: morning(6))
    let missed = try #require(own.missedDay)
    let (extra, later) = (try #require(missed.extra), try #require(missed.insteadOf))
    #expect(own.week[later]?.main.kind.isRun == true)
    let time = morning(6).addingTimeInterval(60)
    try phone.store.write(now: time) { try $0.choose(extra, insteadOf: own, known) }
    let chosen = try phone.open(at: time).pick
    #expect(chosen.pick.kind.isRun && chosen.week[later]?.main.kind == .rest)

    // The day is over, and nothing was done.
    try await phone.read(health, at: morning(7))
    #expect(try phone.open(at: morning(7)).pick.week[later]?.main.kind.isRun == true)
}

@Test func theLastMorningsAreBesideWhatWasDone() async throws {
    let phone = try Phone()
    try phone.setUp(.running)
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    let known = try phone.known()
    let mornings = known.mornings()
    #expect(mornings.map(\.day) == (1...30).map { today.adding(days: -$0) })
    #expect(mornings.contains { !$0.done.isEmpty } && mornings.contains { $0.done.isEmpty })
    #expect(mornings.allSatisfy { morning in morning.done.allSatisfy { $0.body.day.date == morning.day } })
    // What was done that day or later doesn't change it.
    #expect(mornings.allSatisfy { !$0.pick.isDone })
}

/// Four easy runs a week, and never the quality run that the mix asks for.
@Test func theLastMorningsGiveUpWhatWasMissed() async throws {
    let phone = try Phone()
    try phone.setUp(.running) { $0.mix.lift = 0 }
    let runs = (1..<90).compactMap { ago -> HealthWorkout? in
        let day = calendar.date(byAdding: .day, value: -ago, to: now)!
        guard [1, 3, 5, 6].contains(today.adding(days: -ago).weekday) else { return nil }
        return HealthWorkout(
            id: UUID(), kind: .run, start: day, end: day.addingTimeInterval(2_100), timeZone: zone,
            source: "com.apple.health", km: 5.5, effort: 3)
    }
    try await phone.read(FakeHealth(runs))
    let known = try phone.known()
    let mornings = known.mornings()
    for monday in mornings where monday.day.weekday == 1 {
        let planned = try #require(monday.pick.week.days.first { $0.main.kind == .quality }).day
        let late = mornings.filter {
            $0.day.weekStart == monday.day && $0.pick.pick.kind == .quality
                && $0.day > planned.adding(days: 2)
        }
        #expect(late.isEmpty, "\(late.map(\.day))")
    }
    // The first one shown knows its week too.
    for count in 1...7 {
        #expect(known.mornings(count).map(\.pick) == mornings.prefix(count).map(\.pick))
    }
}

/// Another sport ends today and is never a run, also on a phone that was set up before the app read them. One
/// app's nameless copy of a run is no second workout.
@Test func anotherSportCountsOnce() async throws {
    let phone = try Phone()
    try phone.setUp(.running)
    let health = FakeHealth(InventedHealth(.runner, now: now, calendar: calendar).all)
    try await phone.read(health)
    let before = try phone.open(at: now)
    #expect(!before.pick.isDone)

    func other(_ start: Date, minutes: Double) -> HealthWorkout {
        HealthWorkout(
            id: UUID(), kind: .other, start: start, end: start.addingTimeInterval(minutes * 60),
            timeZone: zone, source: "com.example.other", effort: 5)
    }
    let runs = before.known.workouts.filter { $0.body.type == "run" }
    let (gone, run) = (runs[runs.count - 2], runs.last!.body)
    let old = now.addingTimeInterval(-20 * 86_400)
    // A walk that another app has without its name, and one in the middle of a match.
    func walk(_ start: Date) -> HealthWorkout {
        HealthWorkout(
            id: UUID(), kind: .walk, start: start, end: start.addingTimeInterval(1_800), timeZone: zone,
            source: "com.apple.health", km: 2)
    }
    let stroll = now.addingTimeInterval(-15 * 86_400)
    for one in [
        other(run.startedAt.date, minutes: run.minutes), other(old, minutes: 50),
        walk(old.addingTimeInterval(600)), walk(stroll), other(stroll, minutes: 32),
    ] {
        await health.add(one)
    }
    // As an older version left it, and the user deleted a run in Health since.
    await health.delete(try #require(UUID(uuidString: gone.id.text)))
    try phone.file.update { $0.health.hasOthers = nil }
    try await phone.read(health)
    let read = try phone.open(at: now)
    #expect(read.known.history.others?.map(\.minutes) == [50])
    #expect(read.known.history.runs == before.known.history.runs.filter { $0.id != gone.id.text })
    #expect(!read.pick.isDone)

    // Our own record of a run that isn't in Health yet, and another app's nameless copy of it.
    let own = RecordID.new()
    let start = now.addingTimeInterval(-5 * 86_400 - 3 * 3_600)
    try phone.store.write(now: now) {
        try $0.save(
            RunSession(
                startedAt: Moment(start), endedAt: Moment(start + 1_500), day: Day(today.adding(days: -5)),
                tz: zone.identifier, indoor: false, activeSeconds: 1_470, km: 4, endedAs: .done),
            id: own)
    }
    await health.add(other(start, minutes: 26))
    try await phone.read(health, at: now.addingTimeInterval(30))
    let recorded = try phone.open(at: now.addingTimeInterval(30)).known.history
    #expect(recorded.others?.map(\.minutes) == [50] && recorded.runs.contains { $0.id == own.text })

    await health.add(other(now.addingTimeInterval(-3_600), minutes: 50))
    try await phone.read(health, at: now.addingTimeInterval(60))
    let after = try phone.open(at: now.addingTimeInterval(120))
    #expect(after.pick.isDone && after.pick.facts.done == before.pick.facts.done)
    #expect(after.known.cells(after.pick).first { $0.day == today }?.hasOther == true)
}
