import Core
import Foundation
import Invented
import RunPlan
import Store
import Testing

@testable import AppLogic
@testable import RunFollowing

/// A phone and a watch, and what is on its way between them. Nothing arrives until the test says so.
struct Pair {
    let phone: Phone
    let watch = try! Phone(as: .watch)
    let days: SentDayFile
    let phoneSide: Exchange
    let watchSide: Exchange

    init(_ person: InventedHealth.Person = .runner, installed: Date = now) async throws {
        phone = try Phone(installed: installed)
        days = SentDayFile(
            beside: FileManager.default.temporaryDirectory.appending(path: "day-\(UUID().uuidString).sqlite"))
        phoneSide = Exchange(phone.store, file: phone.file)
        watchSide = Exchange(watch.store, file: watch.file)
        var week = WeekSettings(locale: Locale(identifier: "de_DE"))
        week.mix = StartingMix.running.mix()
        week.heartRateLimit = 145
        try phone.store.write(now: now.addingTimeInterval(-9 * 86_400)) { try week.save($0) }
        try await phone.read(InventedHealth(person, now: now, calendar: calendar))
        _ = try phoneSide.receive(watchSide.hello(asksForDay: true), now: now)
    }

    /// The phone works everything out again, and the watch gets it.
    @discardableResult
    func sendDay(at time: Date = now) throws -> Bool {
        let known = try phone.known(at: time)
        if known.hasPlan { try phone.store.write(now: time) { try $0.keep(known.decide(), known) } }
        guard
            let day = try phoneSide.day(
                known.snapshot, lastNight: known.lastNight, wishes: phone.file.state.liftWishes,
                past: known.pastFacts, waitsForServer: known.waitsForServer, now: time)
        else { return false }
        #expect(day.data.count < Exchange.mostBytes)
        try phoneSide.sent(day.sent)
        return try watchSide.receive(day: day.data, into: days, now: time)
    }

    /// Everything that waits on one side goes to the other, and the receipts come back.
    func send(_ from: Exchange, to other: Exchange, at time: Date) throws {
        for message in try from.unsent() {
            guard let reply = try other.receive(message, now: time).reply else { continue }
            #expect(try from.receive(reply, now: time).reply == nil)
        }
    }

    func today(at time: Date = now) throws -> WatchToday? {
        try days.day().map {
            try watch.store.watchToday(sent: $0, health: watch.file.state.health, now: time, in: zone)
        }
    }

    /// Described on the phone, with a stop sign. Nothing is sent.
    fileprivate func kneeStops(at time: Date) throws -> RecordID {
        var draft = SpotDraft(area: .knee)
        (draft.side, draft.isNew, draft.signs) = (.left, true, [.cantBearWeight])
        let known = try phone.known(at: time)
        var id: RecordID?
        try phone.store.write(now: time) { id = try $0.openSpot(draft, known) }
        return try #require(id)
    }

    /// Closed on the phone as a mistake. Nothing is sent.
    fileprivate func close(_ knee: RecordID, at time: Date) throws {
        let known = try phone.known(at: time)
        let spot = try #require(known.spots.first { $0.id == knee })
        try phone.store.write(now: time) {
            try $0.closeIssue(knee, shown: spot.issue.body, checks: spot.checks, today: Day(known.today))
        }
    }
}

private func hasRun(_ pick: Recommendation) -> Bool {
    ([pick.pick, pick.second?.workout].compactMap(\.self)
        + (pick.alternatives + pick.somethingElse).map(\.workout)).contains(where: \.kind.isRun)
}

// MARK: The day

@Test func theWatchPicksByItselfButNeverWithoutADay() async throws {
    let pair = try await Pair()
    #expect(try pair.today() == nil)
    try pair.sendDay()
    let known = try pair.phone.known()
    #expect(try pair.today()?.pick == known.decide())

    // The next morning, with the phone off.
    let tomorrow = now.addingTimeInterval(18 * 3_600)
    let next = try #require(try pair.today(at: tomorrow)?.pick)
    #expect(next.day == today.adding(days: 1))

    // Neither answers the other's pick with another one.
    try pair.send(pair.watchSide, to: pair.phoneSide, at: tomorrow)
    try pair.sendDay(at: tomorrow)
    try pair.send(pair.phoneSide, to: pair.watchSide, at: tomorrow)
    _ = try pair.today(at: tomorrow)
    try pair.send(pair.watchSide, to: pair.phoneSide, at: tomorrow)
    #expect(try !pair.sendDay(at: tomorrow))
    #expect(try pair.today(at: tomorrow) != nil)
    #expect(try pair.watchSide.unsent().isEmpty && pair.phoneSide.unsent().isEmpty)
}

private func morning(_ days: Int) -> Date {
    calendar.date(byAdding: .day, value: days, to: now)!.addingTimeInterval(-5 * 3_600)
}

/// The phone sends its day on Wednesday. From then on each one picks for itself, and both see the same week.
@Test(arguments: [true, false])
func theWatchKeepsToThePhonesWeek(daysCanMove: Bool) async throws {
    let pair = try await Pair(.nothing)
    try pair.phone.store.write(now: morning(-9)) {
        var week = try #require(try WeekSettings($0.reader))
        (week.minutes, week.restDays, week.daysCanMove) = ([60, 60, 60, 60, 0, 90, 90], [5], daysCanMove)
        week.mix = StartingMix.bitOfBoth.mix()
        try week.save($0)
    }
    let health = FakeHealth(InventedHealth(.runner, now: morning(-2), calendar: calendar).all)
    for days in -2...6 {
        let time = morning(days)
        try await pair.phone.read(health, at: time)
        let known = try pair.phone.known(at: time)
        let phone = known.decide()
        try pair.phone.store.write(now: time) { try $0.keep(phone, known) }
        if days == 0 { try pair.sendDay(at: time) }
        if days >= 0 {
            try await pair.watch.read(health, at: time)
            let watch = try #require(try pair.today(at: time)?.pick)
            func ahead(_ pick: Recommendation) -> [[WorkoutKind]] {
                pick.week.days.filter { $0.day >= pick.day }.map { $0.workouts.map(\.kind) }
            }
            #expect(ahead(watch) == ahead(phone), "\(phone.day)")
            #expect(watch.missedDay == phone.missedDay, "\(phone.day)")
        }
        // Monday's, Wednesday's and Thursday's don't happen.
        if ![-2, 0, 1].contains(days) {
            await health.record(phone.pick, at: time.addingTimeInterval(3_600))
        }
    }
}

/// The phone sent a day with the rest day kept. Then only the answer that opens it again arrives.
@Test func openingARestDayAgainReachesTheWatch() async throws {
    let pair = try await Pair(.nothing)
    try pair.phone.store.write(now: morning(-9)) {
        var week = try #require(try WeekSettings($0.reader))
        week.mix = WeekMix(easy: 3)
        (week.minutes, week.restDays) = ([0, 60, 60, 0, 0, 60, 0], [5])
        try week.save($0)
    }
    // Tuesday's run doesn't happen.
    let health = FakeHealth(InventedHealth(.runner, now: morning(-1), calendar: calendar).all)
    for days in [-1, 0] {
        try await pair.phone.read(health, at: morning(days))
        try await pair.watch.read(health, at: morning(days))
        try pair.sendDay(at: morning(days))
    }
    let friday = today.adding(days: 2)
    for (minutes, isKept) in [(10.0, true), (20, false)] {
        let time = morning(0).addingTimeInterval(minutes * 60)
        try pair.phone.store.write(now: time) { try $0.answer(Question.keepRest, .bool(isKept), on: friday) }
        if isKept { try pair.sendDay(at: time.addingTimeInterval(1)) }
        try pair.send(pair.phoneSide, to: pair.watchSide, at: time.addingTimeInterval(2))
        let missed = try pair.today(at: time.addingTimeInterval(3))?.pick?.missedDay
        #expect(missed?.restDay == friday && missed?.isOpen == !isKept)
    }
}

@Test func theWatchHasLastNightFromThePhone() async throws {
    let pair = try await Pair()
    let nights = InventedNights(.runner, lastNight: .poor, now: now, calendar: calendar)
    try await NightImport(into: pair.phone.store, from: nights, file: pair.phone.file).run(now: now, in: zone)
    try pair.sendDay()
    let pick = try #require(try pair.today()?.pick)
    #expect(pick.facts.recovery?.score != nil)
    #expect(try pick == pair.phone.known().decide())
    // The morning after, it isn't last night anymore.
    let next = try #require(try pair.today(at: now.addingTimeInterval(18 * 3_600))?.pick)
    #expect(next.facts.recovery?.score == nil)
}

@Test func anOldDayIsHeldBack() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    func pick(after days: Int) throws -> Recommendation {
        let time = now.addingTimeInterval(Double(days) * 86_400)
        // Fine every day, so that nothing else holds it back.
        try pair.watch.store.write(now: time) { try $0.saveFeel(.fine, on: Day(today.adding(days: days))) }
        return try #require(try pair.today(at: time)?.pick)
    }
    let order: [Recommendation.Confidence] = [.low, .medium, .high]
    func rank(_ pick: Recommendation) -> Int { order.firstIndex(of: pick.confidence)! }

    let fresh = try pick(after: 0)
    let old = try pick(after: 4)
    #expect(rank(old) < rank(fresh))
    for days in 8...14 {
        let pick = try pick(after: days)
        #expect(pick.confidence == .low)
        let all = [pick.pick] + pick.alternatives.map(\.workout)
        #expect(all.allSatisfy { !$0.kind.isHardRun && $0.kind != .long && ($0.kind != .lift || $0.isLight) })
    }

    // An older one that comes late changes nothing, and one that can't be read leaves no pick.
    let late = try #require(
        try pair.phoneSide.day(pair.phone.known().snapshot, again: true, now: now.addingTimeInterval(-60)))
    try pair.sendDay(at: now.addingTimeInterval(86_400))
    let held = try pair.days.day()
    #expect(late.sent.made < held!.made)
    #expect(try !pair.watchSide.receive(day: late.data, into: pair.days, now: now))
    #expect(try pair.days.day() == held)
    _ = try pair.watchSide.receive(day: Data("newer".utf8), into: pair.days, now: now)
    #expect(throws: StoreError.fromNewerApp) { try pair.today() }
}

// MARK: Answers

@Test func aCheckInMadeWithThePhoneOffArrivesOnce() async throws {
    let pair = try await Pair()
    let knee = try pair.phone.openKnee()
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)

    let tomorrow = now.addingTimeInterval(18 * 3_600)
    let day = today.adding(days: 1)
    func checkIn(_ pain: Int, at time: Date) throws {
        let known = try #require(try pair.today(at: time)?.known)
        let spot = try #require(known.spots.first)
        let ask =
            try spot.checks.last.flatMap { spot.change($0, known) }
            ?? #require(spot.asks(known, now: time).first { $0.moment == .morning })
        var answers = CheckInAnswers(ask.shown?.body)
        (answers.thisMorning, answers.signs) = (pain, [])
        if ask.asksDuring { answers.during = 1 }
        try pair.watch.store.write(now: time) {
            try $0.saveCheckIn(answers, to: ask, issue: knee, config: known.config, today: known.today)
        }
    }
    try checkIn(2, at: tomorrow)
    let first = try pair.watchSide.unsent()
    #expect(!first.isEmpty)

    // Lost, sent again and then twice at once, with the receipts lost too.
    for message in try pair.watchSide.unsent() + first {
        #expect(try pair.phoneSide.receive(message, now: tomorrow).reply != nil)
    }
    #expect(try pair.watchSide.unsent().count == first.count)
    func checks() throws -> [Saved<PainCheck>] {
        try pair.phone.store.read { try $0.painChecks(issue: knee) }
    }
    #expect(try checks().map(\.body.day) == [Day(day)])
    #expect(try checks().first?.body.thisMorning?.value == 2)

    // Corrected before the receipt for the first one comes. The old message arriving late loses nothing.
    let receipt = try #require(try pair.phoneSide.receive(first[0], now: tomorrow).reply)
    try checkIn(4, at: tomorrow.addingTimeInterval(60))
    _ = try pair.watchSide.receive(receipt, now: tomorrow)
    #expect(try !pair.watchSide.unsent().isEmpty)
    try pair.send(pair.watchSide, to: pair.phoneSide, at: tomorrow)
    _ = try pair.phoneSide.receive(first[0], now: tomorrow)
    #expect(try checks().map(\.body.thisMorning?.value) == [4])
    #expect(try pair.watchSide.unsent().isEmpty)
}

@Test func aNewPhoneGetsEverythingAgain() async throws {
    let pair = try await Pair()
    let knee = try pair.phone.openKnee()
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    try pair.watch.store.write(now: now) { try $0.saveFeel(.tired, on: Day(today)) }
    try pair.send(pair.watchSide, to: pair.phoneSide, at: now)
    #expect(try pair.watchSide.unsent().isEmpty)

    let other = try Phone()
    let side = Exchange(other.store, file: other.file)
    _ = try pair.watchSide.receive(side.hello(asksForDay: false), now: now)
    try pair.send(pair.watchSide, to: side, at: now)
    #expect(try other.store.read { try $0.issue(knee) } != nil)
    #expect(try other.store.read { try $0.feel(on: Day(today)) }?.feel?.value == .tired)
}

// MARK: Stops

private enum Stop: CaseIterable {
    case emergency, sign, newSoreSpot

    /// As the screens on both devices save it.
    func report(on device: Phone, _ known: Known, at time: Date) throws {
        try device.store.write(now: time) { writer in
            switch self {
            case .emergency:
                try writer.reportEmergency(
                    EmergencySign.chestFaintOrBreath.rawValue, on: Day(known.today))
            case .newSoreSpot: try writer.answer(Answer.newSoreSpot, .bool(true), on: known.today)
            case .sign:
                let spot = known.spots[0]
                let ask = spot.asks(known, now: time)[0]
                var answers = CheckInAnswers()
                (answers.during, answers.thisMorning, answers.signs) = (1, 1, [.limpWalking])
                try writer.saveCheckIn(
                    answers, to: ask, issue: spot.id, config: known.config, today: known.today)
            }
        }
    }
}

/// The version before knew fewer kinds. What it saved of the others has to go out after the update.
@Test(arguments: [true, false])
func aNewKindGoesOutAfterAnUpdate(doesOldVersionRemember: Bool) async throws {
    let pair = try await Pair()
    let old = Exchange(pair.watch.store, file: pair.watch.file, sends: Exchange.kinds.subtracting([.dayFeel]))
    _ = try old.receive(pair.phoneSide.hello(asksForDay: false), now: now)
    if !doesOldVersionRemember { try pair.watch.file.update { $0.peerKinds = nil } }
    try pair.watch.store.write(now: now) { try $0.saveFeel(.tired, on: Day(today)) }
    func feel() throws -> DayFeel.Feel? {
        try pair.phone.store.read { try $0.feel(on: Day(today))?.feel?.value }
    }
    if doesOldVersionRemember { #expect(try old.unsent().isEmpty) }
    #expect(try feel() == nil)

    try pair.send(pair.watchSide, to: pair.phoneSide, at: now)
    #expect(try feel() == .tired)
    // Only once.
    #expect(try pair.watchSide.unsent().isEmpty)
}

@Test(arguments: Stop.allCases, [true, false])
private func aStopTakesTheRunAwayOnBoth(_ stop: Stop, isOnWatch: Bool) async throws {
    let pair = try await Pair()
    _ = try pair.phone.openKnee()
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    func onPhone(_ time: Date) throws -> (known: Known, pick: Recommendation) {
        let known = try pair.phone.known(at: time)
        return (known, known.decide())
    }
    let before = try #require(try pair.today())
    #expect(try hasRun(#require(before.pick)) && hasRun(onPhone(now).pick))
    #expect(!before.known.endsSteps)

    let time = now.addingTimeInterval(60)
    if isOnWatch {
        try stop.report(on: pair.watch, before.known, at: time)
        // Here at once, and there with the message.
        #expect(try !hasRun(#require(try pair.today(at: time)?.pick)))
        try pair.send(pair.watchSide, to: pair.phoneSide, at: time)
    } else {
        try stop.report(on: pair.phone, onPhone(time).known, at: time)
        #expect(try !hasRun(onPhone(time).pick))
        // The answer alone is enough, before a new day comes.
        try pair.send(pair.phoneSide, to: pair.watchSide, at: time)
    }
    #expect(try !hasRun(onPhone(time).pick))
    #expect(try !hasRun(#require(try pair.today(at: time)?.pick)))
    // A run that is going on by then has no steps left. An emergency ends the run itself.
    if stop == .sign { #expect(try #require(try pair.today(at: time)).known.endsSteps) }

    // No choice by hand brings it back, on either.
    let later = now.addingTimeInterval(120)
    for kind in [WorkoutKind.easy, .quality, .long, .race] {
        #expect(try !onPhone(later).known.decide(choosing: Choice(kind)).pick.kind.isRun)
        #expect(try !#require(try pair.today(at: later)).known.decide(choosing: Choice(kind)).pick.kind.isRun)
    }
    try pair.watch.store.write(now: later) { writer in
        let today = try #require(before.pick)
        try writer.choose(Choice(.easy), insteadOf: today, before.known)
    }
    try pair.send(pair.watchSide, to: pair.phoneSide, at: later)
    try pair.sendDay(at: later)
    #expect(try !hasRun(onPhone(later).pick))
    #expect(try !hasRun(#require(try pair.today(at: later)?.pick)))
}

/// "Yes, but only easy for now": every day is easy on both, also by hand, until the doctor allows everything.
@Test func onlyEasyForNowHoldsOnBoth() async throws {
    let pair = try await Pair()
    let before = now.addingTimeInterval(-3 * 86_400)
    try pair.phone.store.write(now: before) {
        try $0.reportEmergency(EmergencySign.fainted.rawValue, on: Day(today.adding(days: -3)))
    }
    #expect(try pair.phone.known().decide().limits.allowsNoRun)
    try pair.phone.store.write(now: now) {
        try $0.allowOnlyEasy(after: $0.reader.openReports(), today: Day(today))
    }
    try pair.sendDay()
    for known in [try pair.phone.known(), try #require(try pair.today()).known] {
        #expect(known.wellbeing.emergencies.isEmpty && known.wellbeing.isEasyOnly)
        #expect(!known.decide().limits.allowsNoRun)
        for kind in [WorkoutKind.quality, .long, .race] {
            #expect(known.decide(choosing: Choice(kind)).pick.kind != kind)
        }
    }

    // A new sign ends all training again, and a doctor who allows everything ends that too.
    try pair.watch.store.write(now: now) {
        try $0.reportEmergency(EmergencySign.racingHeart.rawValue, on: Day(today))
    }
    try pair.send(pair.watchSide, to: pair.phoneSide, at: now)
    #expect(try pair.phone.known().wellbeing.emergencies == [.racingHeart])
    try pair.phone.store.write(now: now) {
        try $0.takeBack($0.reader.openReports(), because: .doctor, undoMinutes: 0, today: Day(today))
    }
    #expect(try !pair.phone.known().wellbeing.isEasyOnly)
}

/// A lock hides advice, never a limit. Here nothing is known of the past, so everything is locked.
@Test(arguments: Stop.allCases, [true, false])
private func aStopHoldsWhileEverythingIsLocked(_ stop: Stop, isOnWatch: Bool) async throws {
    let pair = try await Pair(.nothing)
    let knee = try pair.phone.openKnee()
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    func onWatch(_ time: Date) throws -> WatchToday { try #require(try pair.today(at: time)) }
    let before = try onWatch(now)
    for known in [before.known, try pair.phone.known()] {
        #expect(!known.hasPlan && known.steps.open.isEmpty)
        // Unknown isn't zero: the smallest limit, and not none.
        #expect(known.ownWorkouts().run?.mostKm == known.config.training.runCapFloorKm)
        #expect(known.ownWorkouts().runNote != nil, "the sore spot to mind")
    }
    #expect(before.pick == nil && before.own == before.known.ownWorkouts())
    #expect(try pair.watch.store.read { try $0.all(Store::Pick.self) }.isEmpty, "Nobody saw one")

    let time = now.addingTimeInterval(60)
    let device = isOnWatch ? pair.watch : pair.phone
    try stop.report(on: device, isOnWatch ? before.known : pair.phone.known(at: time), at: time)
    // Here at once, and there with the message alone, before a new day comes.
    func own() throws -> OwnWorkouts {
        try isOnWatch ? #require(onWatch(time).own) : pair.phone.known(at: time).ownWorkouts()
    }
    #expect(try own().run == nil && own().runNote != nil)
    if isOnWatch {
        try pair.send(pair.watchSide, to: pair.phoneSide, at: time)
    } else {
        try pair.send(pair.phoneSide, to: pair.watchSide, at: time)
    }
    let there = try [pair.phone.known(at: time).ownWorkouts(), #require(onWatch(time).own)]
    #expect(there.allSatisfy { $0.run == nil && $0.runNote != nil })
    #expect(there.allSatisfy { ($0.lift == nil) == (stop == .emergency) })
    // What was said about it stays within reach on both.
    #expect(try onWatch(time).known.spots.map(\.id) == [knee])
    if stop == .sign { #expect(try onWatch(time).known.spots[0].status.state == .stop) }
}

/// The day knows of every sore spot. One that arrives before it leaves the watch without a pick.
@Test func aSoreSpotBeforeItsDayLeavesNoPick() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    #expect(try pair.today()?.pick != nil)
    _ = try pair.phone.openKnee()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    let before = try #require(try pair.today())
    // It isn't a reason to end a run, because it doesn't stop anything.
    #expect(before.pick == nil && before.own == nil && !before.known.endsSteps)
    try pair.sendDay()
    #expect(try pair.today()?.pick != nil)
}

/// Described again on the same day, it keeps its ID and gets a stop sign.
@Test func aStopInAKnownSoreSpotLeavesNoPickUntilItsDay() async throws {
    let pair = try await Pair()
    let knee = try pair.phone.openKnee()
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    let first = try #require(try pair.today())
    #expect(try hasRun(#require(first.pick)) && !first.known.endsSteps)

    let time = now.addingTimeInterval(60)
    #expect(try pair.kneeStops(at: time) == knee)
    #expect(try !hasRun(pair.phone.known(at: time).decide()))
    try pair.send(pair.phoneSide, to: pair.watchSide, at: time)
    let between = try #require(try pair.today(at: time))
    // A run that is going on doesn't wait for the day.
    #expect(between.pick == nil && between.known.endsSteps)
    try pair.sendDay(at: time)
    let after = try #require(try pair.today(at: time))
    #expect(try !hasRun(#require(after.pick)) && after.known.endsSteps)
}

@Test func aStopInANewSoreSpotHoldsAlsoIfTheDayIsFirst() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    #expect(try !#require(try pair.today()).known.endsSteps)

    let time = now.addingTimeInterval(60)
    _ = try pair.kneeStops(at: time)
    try pair.sendDay(at: time)
    let between = try #require(try pair.today(at: time)).known
    #expect(between.spots.isEmpty && between.endsSteps)
    try pair.send(pair.phoneSide, to: pair.watchSide, at: time)
    #expect(try #require(try pair.today(at: time)).known.endsSteps)
}

/// The watch says so in full, and in place of a lift that is going on.
@Test func aPossibleClotIsKnownFromTheDayAlone() async throws {
    let pair = try await Pair()
    var draft = SpotDraft(area: .calf)
    (draft.side, draft.isNew, draft.signs) = (.left, true, [.clotSigns])
    let before = try pair.phone.known()
    try pair.phone.store.write(now: now) { _ = try $0.openSpot(draft, before) }
    try pair.sendDay()
    let known = try #require(try pair.today()).known
    #expect(known.spots.isEmpty && known.hasPossibleClot)
}

/// Closed as a mistake, it is over for the watch too, also while the other half still has it.
@Test(arguments: [true, false]) func aStopThatWasLiftedDoesNotComeBack(isDayFirst: Bool) async throws {
    let pair = try await Pair()
    let knee = try pair.kneeStops(at: now)
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    #expect(try #require(try pair.today()).known.endsSteps)

    let time = now.addingTimeInterval(60)
    try pair.close(knee, at: time)
    if isDayFirst {
        try pair.sendDay(at: time)
        // Nobody here knows yet which of the two is newer, so the stop holds.
        #expect(try #require(try pair.today(at: time)).known.endsSteps)
    }
    try pair.send(pair.phoneSide, to: pair.watchSide, at: time)
    #expect(try !#require(try pair.today(at: time)).known.endsSteps)
    try pair.sendDay(at: time)
    #expect(try !#require(try pair.today(at: time)).known.endsSteps)
}

@Test func aClosedSoreSpotStopsAgainOnlyOnceItIsOpenedAgain() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    func endsSteps(after seconds: Double) throws -> Bool {
        try #require(try pair.today(at: now + seconds)).known.endsSteps
    }
    let knee = try pair.kneeStops(at: now + 60)
    let old = try #require(try pair.phoneSide.day(pair.phone.known(at: now + 60).snapshot, now: now + 60))
    try pair.phoneSide.sent(old.sent)
    try pair.close(knee, at: now + 120)
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now + 120)
    #expect(try !endsSteps(after: 120))
    // From before it was closed, and late.
    #expect(try pair.watchSide.receive(day: old.data, into: pair.days, now: now + 130))
    #expect(try !endsSteps(after: 130))

    #expect(try pair.kneeStops(at: now + 180) == knee)
    try pair.sendDay(at: now + 180)
    #expect(try endsSteps(after: 180))
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now + 180)
    #expect(try endsSteps(after: 180))
}

/// The watch's screens go through these answers one at a time, so they never show a sign next to its switch.
@Test func changingACheckInOnTheWatchKeepsItsStop() async throws {
    let pair = try await Pair()
    _ = try pair.phone.openKnee()
    let time = now.addingTimeInterval(60)
    try Stop.sign.report(on: pair.phone, pair.phone.known(at: time), at: time)
    try pair.sendDay(at: time)
    try pair.send(pair.phoneSide, to: pair.watchSide, at: time)

    func change(at time: Date, _ change: (inout CheckInAnswers) -> Void) throws {
        let known = try #require(try pair.today(at: time)).known
        let last = try #require(known.spots[0].checks.last)
        let ask = try #require(known.spots[0].change(last, known))
        var answers = CheckInAnswers(ask.shown?.body)
        change(&answers)
        try pair.watch.store.write(now: time) {
            try $0.saveCheckIn(
                answers, to: ask, issue: known.spots[0].id, config: known.config, today: known.today)
        }
        try pair.send(pair.watchSide, to: pair.phoneSide, at: time)
    }
    func canRun(at time: Date) throws -> (watch: Bool, phone: Bool) {
        (
            try hasRun(#require(try pair.today(at: time)?.pick)),
            try hasRun(pair.phone.known(at: time).decide())
        )
    }
    let second = now.addingTimeInterval(120)
    try change(at: second) { answers in
        answers.during = 2
        answers.sayNothingNew()
    }
    #expect(try canRun(at: second) == (false, false))
    let third = now.addingTimeInterval(180)
    try change(at: third) { answers in
        answers.say(.limpRunning)
        answers.sayNothingNew()
    }
    #expect(try canRun(at: third) == (false, false))
    // Only taking back both signs clears it.
    let fourth = now.addingTimeInterval(240)
    try change(at: fourth) { answers in
        answers.takeBack(.limpWalking)
        answers.takeBack(.limpRunning)
    }
    #expect(try canRun(at: fourth) == (true, true))
}

@Test func painDuringARunIsAboutThatRun() async throws {
    let pair = try await Pair()
    _ = try pair.phone.openKnee()
    try pair.sendDay()
    try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
    let known = try #require(try pair.today()).known
    let time = now.addingTimeInterval(600)
    #expect(
        Set(known.spots[0].asks(known, runStarted: nil, now: time).map(\.moment)) == [
            .morning, .afterSession,
        ])
    let asks = known.spots[0].asks(known, runStarted: now, now: time)
    #expect(asks.map(\.moment) == [.afterSession] && asks[0].session == nil && asks[0].asksDuring)
}

// MARK: Running it

@Test func theRunInTheWorkoutAppIsTheOneOfThePick() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    try pair.watch.store.write(now: now) { try $0.save(easyRunToday()) }
    let state = try #require(try pair.today())
    let pick = try #require(state.pick)
    #expect(pick.pick.kind == .easy)
    let km = try #require(pick.pick.run?.km)
    let spec = try #require(RunSpec(pick.pick, unit: .km))
    #expect(spec.allSteps.map(\.goal) == [.distance(km, .kilometers)])
    #expect(spec.allSteps.map(\.heartRate) == [.init(ceiling: 145)])
    #expect(spec.place == .outdoor)

    func isOut(at time: Date) throws -> Bool {
        try #require(try pair.today(at: time)).known
            .isOutOnRun(since: pair.watch.file.state.runStarted, now: time)
    }
    let plan = try pair.watch.store.startRun(pick, state.known, file: pair.watch.file, now: now)
    #expect(try isOut(at: now.addingTimeInterval(600)))
    // It failed, and the same pick is started again.
    try pair.watch.file.update { $0.runStarted = nil }
    #expect(try !isOut(at: now.addingTimeInterval(610)))
    let retry = now.addingTimeInterval(620)
    #expect(try pair.watch.store.startRun(pick, state.known, file: pair.watch.file, now: retry) == plan)
    #expect(try isOut(at: now.addingTimeInterval(700)))
    try pair.send(pair.watchSide, to: pair.phoneSide, at: now)

    // Cut short, so only its plan says which run it was.
    let end = now.addingTimeInterval(1_200)
    let run = HealthWorkout(
        id: UUID(), kind: .run, start: now.addingTimeInterval(60), end: end, timeZone: zone,
        source: "com.apple.health", km: km / 4, planID: plan)
    for device in [pair.phone, pair.watch] { try await device.read(FakeHealth([run]), at: end) }
    let onPhone = try pair.phone.known(at: end)
    #expect(onPhone.history.runs.last?.kind == .easy && onPhone.decide().isDone)
    let onWatch = try #require(try pair.today(at: end))
    #expect(try !isOut(at: end) && onWatch.pick?.isDone == true)
}

private func easyRunToday() throws -> UserOverride {
    UserOverride(
        day: Day(today), kind: .swap, from: .null,
        to: try JSON(parsing: JSONEncoder().encode(Choice(.easy))))
}

@Test func aRunIsNeverLongerThanThePick() throws {
    func workout(_ kind: String, _ blocks: String) throws -> Core::Workout {
        let json = """
            {"kind": "\(kind)", "title": "Run", "isLight": false, "maxHeartRate": 140,
             "run": {"km": 6, "effort": 3, "noHills": false, "blocks": [\(blocks)]}}
            """
        return try JSONDecoder().decode(Core::Workout.self, from: Data(json.utf8))
    }
    let miles = 4.25 * 1.609344
    let long = try workout(
        "run_long", #"{"repeats": 1, "steps": [{"kind": "run", "length": {"km": {"_0": \#(miles)}}}]}"#)
    #expect(RunSpec(long, unit: .miles)?.allSteps.map(\.goal) == [.distance(4.25, .miles)])

    let calm = #"{"repeats": 1, "steps": [{"kind": "easy", "length": {"seconds": {"_0": 600}}}]}"#
    let hard = #"""
        {"repeats": 6, "steps": [{"kind": "hard", "length": {"seconds": {"_0": 120}}},
        {"kind": "easy", "length": {"seconds": {"_0": 90}}}]}
        """#
    let spec = try #require(
        RunSpec(workout("run_quality", [calm, hard, calm].joined(separator: ",")), unit: .km))
    #expect(spec.warmUp?.goal == .time(seconds: 600) && spec.coolDown?.goal == .time(seconds: 600))
    #expect(spec.blocks.map(\.repeats) == [6])
    #expect(spec.blocks[0].steps.map(\.kind) == [.work, .recovery])
    #expect(spec.blocks[0].steps.map(\.step.heartRate) == [nil, .init(ceiling: 140)])
    #expect(try RunSpec(workout("lift", calm), unit: .km) == nil)
}

// MARK: What the past is enough for

@Test func anImportOpensThePlanAtOnceAndARunOfOursOnlyWithTime() async throws {
    let runner = try await Pair()
    try runner.sendDay()
    let imported = try #require(try runner.today()).known
    #expect(imported.steps == (try runner.phone.known().steps) && imported.hasPlan)
    #expect(imported.steps.open.contains(.load) && !imported.steps.open.contains(.score))

    // Health gives nothing, which can also mean that the app may not read it.
    let new = try await Pair(.nothing)
    try new.phone.store.write(now: now) { try $0.save(recorded(nil, km: 3)) }
    func steps(after days: Double) throws -> [PastSteps] {
        let time = now.addingTimeInterval(days * 86_400)
        try new.sendDay(at: time)
        return try [new.phone.known(at: time).steps, #require(try new.today(at: time)).known.steps]
    }
    #expect(try steps(after: 26).allSatisfy { !$0.open.contains(.plan) && $0.next?.left == 1 })
    #expect(try steps(after: 27).allSatisfy { $0.open.contains(.plan) })
    #expect(try new.today(at: now.addingTimeInterval(27 * 86_400))?.pick != nil)
}

/// Lifts from a file say nothing about runs, rides or walks. Unknown stays unknown.
@Test func aFileOfLiftsIsThePastOnlyOfAWeekOfLifts() async throws {
    let pair = try await Pair(.nothing)
    let rows = (1...9).map { "2026/01/0\($0),\($0),A,Squat,18:00,18:40,5,60" }
    let head = "Date,Workout,Workout Name,Exercise,Start Time,End Time,Set 1 (Reps),Set 1 (KG)"
    let file = try StrongLiftsFile(Data(([head] + rows).joined(separator: "\n").utf8), today: today)
    try pair.phone.store.write(now: now) { writer in
        try writer.save(LiftImportDraft(file, writer.reader, now: now, in: zone), tz: zone.identifier)
    }
    // Before anybody has said what a week holds, there is nothing else to wait for.
    let mixes: [StartingMix?] = [nil, .running, .riding, .getMoving, .strength]
    for mix in mixes {
        try pair.phone.store.write(now: now) { writer in
            var week = try #require(try WeekSettings(writer.reader))
            week.mix = mix?.mix() ?? WeekMix()
            try week.save(writer)
        }
        try pair.sendDay()
        for known in try [pair.phone.known(), #require(try pair.today()).known] {
            #expect(known.hasPlan == (mix == .strength) && known.needsWeek == (mix == nil))
        }
    }

    // One walk in Health changes nothing about that, and neither does Health that can't be read.
    let walk = HealthWorkout(
        id: UUID(), kind: .walk, start: now.addingTimeInterval(-86_400), end: now.addingTimeInterval(-84_600),
        timeZone: zone, source: "com.example.other", km: 2)
    for health in [FakeHealth([walk]), nil] {
        let phone = try Phone()
        if let health { try await phone.read(health) }
        try phone.store.write(now: now) { writer in
            try writer.save(LiftImportDraft(file, writer.reader, now: now, in: zone), tz: zone.identifier)
        }
        #expect(try phone.known().needsWeek)
        for mix in [StartingMix.running, .strength] {
            var week = WeekSettings(locale: Locale(identifier: "en_US"))
            week.mix = mix.mix()
            try phone.store.write(now: now) { [week] in try week.save($0) }
            #expect(try phone.known().hasPlan == (mix == .strength))
        }
        // The watch has the day of the lifts. With runs in the week it has to hear that there is no plan.
        if health == nil {
            let side = Exchange(phone.store, file: phone.file)
            func send() throws -> Bool {
                let known = try phone.known()
                guard side.isDay(known) else { return false }
                guard let day = try side.day(known.snapshot, past: known.pastFacts, now: now) else {
                    return false
                }
                try side.sent(day.sent)
                return true
            }
            var week = WeekSettings(locale: Locale(identifier: "en_US"))
            week.mix = StartingMix.running.mix()
            try phone.store.write(now: now) { [week] in try week.save($0) }
            #expect(try !send())
            week.mix = StartingMix.strength.mix()
            try phone.store.write(now: now) { [week] in try week.save($0) }
            #expect(try send())
            week.mix = StartingMix.running.mix()
            try phone.store.write(now: now) { [week] in try week.save($0) }
            #expect(try send() && !send())
        }
    }
}

/// Only the last days have a workout, so the ones before are unknown to the rules on both devices, until the
/// user says that there was nothing. Then what they ran this month is asked again, and it counts.
@Test func theRulesKnowNoDayBeforeTheFirstWorkout() async throws {
    let pair = try await Pair(.nothing)
    let runs = [6.0, 4, 2].map { ago in
        let start = now.addingTimeInterval(-ago * 86_400)
        return HealthWorkout(
            id: UUID(), kind: .run, start: start, end: start.addingTimeInterval(2_160), timeZone: zone,
            source: "com.example.other", km: 6)
    }
    try await HealthImport(into: pair.phone.store, from: FakeHealth(runs), file: pair.phone.file)
        .run(now: now, in: zone)
    func check(_ from: Int, isAsked: Bool, after seconds: Double, _ change: (Writer) throws -> Void) throws {
        let time = now.addingTimeInterval(seconds)
        try pair.phone.store.write(now: time, change)
        try pair.sendDay(at: time)
        for known in try [pair.phone.known(at: time), #require(try pair.today(at: time)).known] {
            #expect(known.log.from == today.adding(days: -from))
            #expect(known.log.needsLongestRun(on: today) == isAsked)
        }
    }
    try check(6, isAsked: true, after: 0) { _ in }
    try check(89, isAsked: true, after: 60) {
        try $0.answer(Question.nothingOlder(.workouts), .bool(true), on: today)
    }
    // 90 for 9 is soon typed. Both devices go by the answer as it was put right.
    for (seconds, km) in [(120.0, 90.0), (130, 9)] {
        try check(6, isAsked: false, after: seconds) {
            try $0.answer(Question.longestRunKm, .number(km), on: today)
        }
        let log = try #require(try pair.today(at: now.addingTimeInterval(seconds))).known.log
        #expect(log.longestRunAnswer(on: today) == km)
        #expect(abs(log.runCapKm(on: today, config: TrainingConfig()) - km * 1.1) < 0.01)
    }
    try check(89, isAsked: false, after: 180) { try $0.answer(Question.longestRunKm, .number(0), on: today) }
}

/// It is the user's own word, for one source, and they can take it back.
@Test func nothingOlderOpensThePlanAndNeverTheScore() async throws {
    let pair = try await Pair(.nothing)
    func say(_ isSo: Bool, at time: Date) throws -> [PastSteps] {
        try pair.phone.store.write(now: time) { writer in
            for source in PastSource.allCases {
                try writer.answer(Question.nothingOlder(source), .bool(isSo), on: today)
            }
        }
        try pair.sendDay(at: time)
        return try [pair.phone.known(at: time).steps, #require(try pair.today(at: time)).known.steps]
    }
    #expect(try say(true, at: now).allSatisfy { $0.open == [.plan] })
    #expect(try say(false, at: now.addingTimeInterval(60)).allSatisfy(\.open.isEmpty))
}

// MARK: Our own recorder

/// A run that the recorder saved for a pick.
private func recorded(
    _ pick: UUID?, km: Double, minutes: Double = 24, parts: [PartResult] = [], daysAgo: Double = 0
) -> RunRecord {
    let start = now.addingTimeInterval(-daysAgo * 86_400)
    return RunRecord(
        id: UUID(), pickID: pick, title: "Run", kind: .easy, startedAt: start,
        endedAt: start.addingTimeInterval(minutes * 60 + 60), timeZone: zone.identifier, isIndoor: false,
        activeSeconds: minutes * 60, km: km, mostKm: 6, end: .done,
        parts: parts, splits: [Split(km: 1, seconds: 360)])
}

@Test func ourOwnRunCountsOnceBeforeAndAfterHealthHasIt() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    try pair.watch.store.write(now: now) { try $0.save(easyRunToday()) }
    let state = try #require(try pair.today())
    let pick = try #require(state.pick)
    let before = try #require(state.known.log.weekKm(on: today))
    let id = try pair.watch.store.startRun(pick, state.known, file: pair.watch.file, now: now)
    let run = recorded(id, km: 4)
    let end = now.addingTimeInterval(1_600)
    // Twice, as after a crash.
    for _ in 1...2 { try pair.watch.store.write(now: end) { try $0.save(run) } }

    func check(_ what: Comment) throws {
        let watch = try #require(try pair.today(at: end))
        let phone = try pair.phone.known(at: end)
        #expect(watch.pick?.isDone == true && phone.decide().isDone, what)
        for log in [watch.known.log, phone.log] {
            let km = try #require(log.weekKm(on: today))
            #expect(abs(km - before - 4) < 1e-9, what)
        }
    }
    #expect(try pair.today(at: end)?.pick?.isDone == true)
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    try check("Before Health has it")

    // One device reads Health before the other, and Apple's app recorded the run too.
    func inHealth(_ source: String, _ km: Double) -> HealthWorkout {
        HealthWorkout(
            id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt, timeZone: zone, source: source,
            km: km, activeMinutes: 24)
    }
    let ours = inHealth("com.example.app.watchkitapp", 4)
    let health = FakeHealth([inHealth("com.apple.health.1", 4.3), ours])
    func read(_ device: Phone) async throws {
        try await HealthImport(into: device.store, from: health, file: device.file, own: "com.example.app")
            .run(now: end, in: zone)
    }
    try pair.sendDay(at: end)
    try await read(pair.watch)
    try check("Only the watch has read Health")
    try await read(pair.phone)
    try check("Both have")
    try pair.sendDay(at: end)
    try check("The phone's day has it")

    // Deleted by the user, both copies.
    for workout in await health.all { await health.delete(workout.id) }
    try await read(pair.phone)
    #expect(try pair.phone.known(at: end).log.weekKm(on: today) == before)
}

/// Whoever starts a race with the app's own pick runs much further than it said.
@Test(arguments: [true, false]) func aRaceStartedFromThePickIsAskedAbout(_ isRace: Bool) async throws {
    let pair = try await Pair()
    try pair.sendDay()
    try pair.watch.store.write(now: now) { try $0.save(easyRunToday()) }
    let state = try #require(try pair.today())
    let pick = try #require(state.pick)
    let before = try #require(state.known.log.longestKm(on: today))
    let id = try pair.watch.store.startRun(pick, state.known, file: pair.watch.file, now: now)
    let km = try isRace ? 21.1 : #require(pick.pick.run?.km)
    let run = recorded(id, km: km, minutes: isRace ? 130 : 24)
    let end = run.endedAt.addingTimeInterval(100)
    try pair.watch.store.write(now: end) { try $0.save(run) }

    func check(_ known: Known) throws {
        #expect((known.possibleRace?.km == km) == isRace)
        #expect(try #require(known.log.longestKm(on: today)) == before)
    }
    try check(#require(try pair.today(at: end)).known)
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    try check(pair.phone.known(at: end))
    let ours = HealthWorkout(
        id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt, timeZone: zone,
        source: "com.example.app.watchkitapp", km: km, activeMinutes: run.activeSeconds / 60)
    try await HealthImport(
        into: pair.phone.store, from: FakeHealth([ours]), file: pair.phone.file, own: "com.example.app"
    ).run(now: end, in: zone)
    try check(pair.phone.known(at: end))
}

@Test func ourDistanceCountsWhenHealthHasNone() async throws {
    let phone = try Phone()
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    let run = recorded(UUID(), km: 4)
    try phone.store.write(now: run.endedAt) { try $0.save(run) }
    func weekKm() throws -> Double? { try phone.known(at: run.endedAt).log.weekKm(on: today) }
    let before = try #require(try weekKm())
    let workout = HealthWorkout(
        id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt, timeZone: zone,
        source: "com.example.app.watchkitapp")
    try await phone.read(FakeHealth([workout]), at: run.endedAt)
    #expect(try phone.known(at: run.endedAt).workouts.contains { $0.id == RecordID(workout.id) })
    #expect(try weekKm() == before)
}

/// The past isn't in yet, so there is no pick that could name it or tell it from the one in Health.
@Test func aRunWithoutAPickIsSavedOnce() async throws {
    let pair = try await Pair(.nothing)
    try pair.sendDay()
    #expect(try pair.today()?.own?.run != nil)
    let run = recorded(nil, km: 2.5)
    let end = now.addingTimeInterval(1_600)
    // Twice, as after a crash.
    for _ in 1...2 { try pair.watch.store.write(now: end) { try $0.save(run) } }

    func check(_ what: Comment) throws {
        let watch = try #require(try pair.today(at: end))
        for known in [watch.known, try pair.phone.known(at: end)] {
            #expect(known.log[today]?.runs == 1 && known.log[today]?.runKm == 2.5, what)
        }
        #expect(watch.own?.run == nil && watch.own?.runNote != nil, "One run a day, as with a pick")
    }
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    try check("Before Health has it")

    let health = FakeHealth([
        HealthWorkout(
            id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt, timeZone: zone,
            source: "com.example.app.watchkitapp", km: 2.5, activeMinutes: 24)
    ])
    for device in [pair.phone, pair.watch] {
        try await HealthImport(into: device.store, from: health, file: device.file, own: "com.example.app")
            .run(now: end, in: zone)
        try check("Health has it")
    }
    try pair.sendDay(at: end)
    try check("The phone's day has it")
}

/// A run without a plan counts as what it was, also at the length of an easy one. The pick that was up when it
/// began can't say how it went. One more after it is open until it is done, and is no plan for the day.
@Test func aRunOfTheirOwnCountsAsWhatItWas() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    func choose(_ choice: Core::Choice, at time: Date) throws -> WatchToday {
        let before = try #require(try pair.today(at: time))
        try pair.watch.store.write(now: time) { try $0.choose(choice, insteadOf: before.pick!, before.known) }
        return try #require(try pair.today(at: time))
    }
    _ = try choose(Core::Choice(.easy), at: now)
    let free = try #require(try pair.today()?.pick?.yourOwn?.first)
    let chosen = try choose(free.choice, at: now + 5)
    let pick = try #require(chosen.pick)
    #expect(pick.pick == free.workout && pick.pick.isFree)
    #expect(try pair.watch.store.startRun(pick, chosen.known, file: pair.watch.file, now: now + 10) == nil)
    let script = try #require(RunScript(pick.pick, unit: .km))
    #expect(script.parts.isEmpty && script.mostKm == pick.pick.run?.mostKm)

    let run = recorded(nil, km: try #require(pick.pick.run?.km))
    let end = now + 1_600
    try pair.watch.store.write(now: end) { try $0.save(run) }
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    func check(_ what: Comment) throws {
        for known in [try #require(try pair.today(at: end)).known, try pair.phone.known(at: end)] {
            #expect(known.decide().isDone, what)
            #expect(known.history.runs.last?.kind == nil && known.log[today]?.hasHardRun == true, what)
        }
    }
    try check("Before Health has it")
    let ours = HealthWorkout(
        id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt, timeZone: zone,
        source: "com.example.app.watchkitapp", km: run.km, activeMinutes: 24)
    for device in [pair.phone, pair.watch] {
        try await HealthImport(
            into: device.store, from: FakeHealth([ours]), file: device.file, own: "com.example.app"
        ).run(now: end, in: zone)
    }
    try check("Health has it")

    let done = try #require(try pair.today(at: end)?.pick)
    let lift = (done.somethingElse + (done.yourOwn ?? [])).first { $0.choice.kind == .lift }
    let more = try choose(#require(lift).choice, at: end + 60)
    #expect(more.pick?.isDone == false && more.pick?.isExtra == true)
    let next = try #require(try pair.today(at: morning(1))).known
    let plan = next.past.plan(before: next.today, next.config.plan, keptRest: [])
    #expect(plan.workouts.filter { $0.day == today }.map(\.kind) == [.easy])
}

/// The plan of the day names a run from another app. One of ours without a plan was none, as after a swim, when the
/// easy run of the day still stood there.
@Test(arguments: [false, true]) func theDaysPlanNamesNoFreeRun(isOurs: Bool) async throws {
    let phone = try await Pair().phone
    let known = try phone.known(at: now)
    var pick = known.decide(choosing: Core::Choice(.easy))
    pick.isByHand = false
    try phone.store.write(now: now) { try $0.keep(pick, known) }
    let run = recorded(nil, km: try #require(pick.pick.run?.km))
    if isOurs { try phone.store.write(now: run.endedAt) { try $0.save(run) } }
    let inHealth = HealthWorkout(
        id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt, timeZone: zone,
        source: isOurs ? "com.example.app.watchkitapp" : "com.example.other", km: run.km, activeMinutes: 24)
    try await HealthImport(
        into: phone.store, from: FakeHealth([inHealth]), file: phone.file, own: "com.example.app"
    ).run(now: run.endedAt, in: zone)
    let last = try phone.known(at: run.endedAt).history.runs.filter { $0.day == today }
    #expect(last.map(\.kind) == [isOurs ? nil : .easy])
}

/// A line that comes between the choice and the start has to be read first, also when the workout stays the same.
@Test func aNewLineIsNotTheScreenThatWasTapped() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    let before = try #require(try pair.today())
    let again = try #require(before.pick?.yourOwn?.first { $0.choice.own?.like != nil && $0.note == nil })
    try pair.watch.store.write(now: now) {
        try $0.choose(again.choice, insteadOf: before.pick!, before.known)
    }
    let chosen = try #require(try pair.today()?.pick)
    #expect(
        chosen.pick == again.workout
            && chosen.onScreen == before.known.decide(choosing: again.choice).onScreen)
    try pair.watch.store.write(now: now + 5) { try $0.saveFeel(.ill, on: Day(today)) }
    let ill = try #require(try pair.today(at: now + 5)?.pick)
    #expect(ill.pick == chosen.pick && ill.onScreen != chosen.onScreen)
}

/// The week is read from the picks of the last 14 days. What a run was counts for longer.
@Test func aRunKeepsItsKind() async throws {
    let phone = try Phone()
    try phone.store.write(now: now) { writer in
        for week in 0..<4 {
            let id = try writer.savePick(
                Pick(
                    day: Day(today.adding(days: -7 * week)), kind: .runQuality, output: .object([:]),
                    engineVersion: "1", configVersion: 1, madeOn: .watch, hasLastNight: true,
                    inputCounter: 1), inputs: .object([:]))
            try writer.save(recorded(UUID(uuidString: id.text)!, km: 6, daysAgo: Double(7 * week)))
        }
    }
    func qualityRuns(after days: Int) throws -> Int {
        try phone.known(at: now.addingTimeInterval(Double(days) * 86_400)).log.days
            .reduce(0) { $0 + ($1.kinds[.quality] ?? 0) }
    }
    for days in [0, 14, 15, 40] { #expect(try qualityRuns(after: days) == 4, "\(days) days later") }
}

@Test func onlyThePhoneDeletesARunThatLeftHealth() async throws {
    let pair = try await Pair()
    let run = recorded(UUID(), km: 4)
    let end = run.endedAt
    func has(_ device: Phone) throws -> Bool {
        try device.store.read { try $0.find(RunSession.self, RecordID(run.id)) } != nil
    }
    try pair.watch.store.write(now: end) { try $0.save(run) }
    try pair.sendDay(at: end)
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    let workout = HealthWorkout(
        id: UUID(), kind: .run, start: run.startedAt, end: end, timeZone: zone,
        source: "com.example.app.watchkitapp", km: 4)
    // Another app recorded it too, and the user deletes that one before Health has ours.
    var copy = workout
    (copy.id, copy.source) = (UUID(), "com.example.runs")
    let early = FakeHealth([copy])
    try await pair.phone.read(early, at: end)
    await early.delete(copy.id)
    try await pair.phone.read(early, at: end)
    #expect(try has(pair.phone))

    let health = FakeHealth([workout])
    for device in [pair.watch, pair.phone] { try await device.read(health, at: end) }

    // The watch keeps about a week of Health, and clears the rest by itself.
    await health.delete(workout.id)
    try await pair.watch.read(health, at: end)
    try pair.send(pair.watchSide, to: pair.phoneSide, at: end)
    #expect(try has(pair.watch) && has(pair.phone))

    // On the phone only the user deletes one.
    try await pair.phone.read(health, at: end)
    try pair.send(pair.phoneSide, to: pair.watchSide, at: end)
    #expect(try !has(pair.phone) && !has(pair.watch))
}

/// Another app recorded it too, and the user deletes ours first.
@Test func ourRunGoesWithOurOwnCopy() async throws {
    let phone = try Phone()
    let run = recorded(UUID(), km: 4)
    try phone.store.write(now: run.endedAt) { try $0.save(run) }
    let workouts = ["com.example.app.watchkitapp", "com.example.runs"].map { source in
        HealthWorkout(
            id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt, timeZone: zone,
            source: source, km: 4)
    }
    let health = FakeHealth(workouts)
    func left(after deleted: Int) async throws -> (records: Int, km: Double?) {
        for workout in workouts.prefix(deleted) { await health.delete(workout.id) }
        try await phone.read(health, at: run.endedAt)
        return (
            try phone.store.read { try $0.all(RunSession.self).count },
            try phone.known(at: run.endedAt).log[today]?.runKm
        )
    }
    #expect(try await left(after: 0) == (1, 4))
    #expect(try await left(after: 1) == (0, 4))
    // Without any workout in Health nobody knows the day.
    #expect(try await left(after: 2) == (0, nil))
}

/// The watch shut down in the run. Health saved what it had, and the recorder put the whole run in its place.
@Test func aRunStaysWhenOnlyItsShortCopyLeftHealth() async throws {
    let phone = try Phone()
    let run = recorded(UUID(), km: 4)
    func has() throws -> Bool {
        try phone.store.read { try $0.find(RunSession.self, RecordID(run.id)) } != nil
    }
    func workout(endingEarlyBy seconds: Double) -> HealthWorkout {
        HealthWorkout(
            id: UUID(), kind: .run, start: run.startedAt, end: run.endedAt.addingTimeInterval(-seconds),
            timeZone: zone, source: "com.example.app.watchkitapp", km: 4)
    }
    try phone.store.write(now: run.endedAt) { try $0.save(run) }
    let short = workout(endingEarlyBy: 600)
    let health = FakeHealth([short])
    try await phone.read(health, at: run.endedAt)

    // The phone hears that the short one went before it has the whole one.
    await health.delete(short.id)
    try await phone.read(health, at: run.endedAt)
    #expect(try has())

    // Health may end the whole one a little early. When the user deletes that, the run goes too.
    let whole = workout(endingEarlyBy: 20)
    await health.add(whole)
    try await phone.read(health, at: run.endedAt)
    #expect(try has())
    await health.delete(whole.id)
    try await phone.read(health, at: run.endedAt)
    #expect(try !has())
}

@Test func theKindsOfHardRunsComeFromOurOwnRuns() async throws {
    let phone = try Phone()
    let output = """
        {"pick": {"kind": "run_quality", "title": "Quality run", "isLight": false,
         "run": {"km": 8, "effort": 8, "noHills": false, "session": "short_repeats", "blocks": [{"repeats": 2,
         "steps": [{"kind": "hard", "length": {"seconds": {"_0": 180}}, "target": {"pace": {"fastest": 280,
         "slowest": 290}}}]}]}}}
        """
    let hard = RunScript.Part(.hard, .seconds(180), target: .pace(fastest: 280, slowest: 290), of: 2)
    let whole = PartResult(
        part: hard, from: .init(seconds: 0, km: 0), to: .init(seconds: 180, km: 0.64), result: .done)
    var short = whole
    (short.to, short.result) = (.init(seconds: 60, km: 0.2), .short)
    var id: RecordID?
    try phone.store.write(now: now) { writer in
        id = try writer.savePick(
            Pick(
                day: Day(today), kind: .runQuality, output: JSON(parsing: Data(output.utf8)),
                engineVersion: "1", configVersion: 1, madeOn: .watch, hasLastNight: true, inputCounter: 1),
            inputs: .object([:]))
        try writer.save(recorded(UUID(uuidString: id!.text)!, km: 1, parts: [whole, short]))
    }
    let runs = try phone.known().history.hardRuns
    #expect(runs.map(\.kind) == [.short] && runs.map(\.result) == [.tooHard])
}
