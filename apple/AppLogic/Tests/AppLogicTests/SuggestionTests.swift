import Core
import Foundation
import Invented
import Testing

@testable import AppLogic
@testable import Store

/// In place of the check in the Rust core: it says what a test wants.
private struct Says: SuggestionCheck {
    var word: @Sendable (AskedDay, [AskedDay]) -> DayWord? = { _, _ in .fits }
    func words(for days: [AskedDay], _ known: Known) -> [LocalDate: DayWord] {
        days.reduce(into: [:]) { $0[$1.day] = word($1, days) }
    }
}

private func later(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
private func day(_ ahead: Int) -> LocalDate { today.adding(days: ahead) }

extension Phone {
    fileprivate static func runner() async throws -> Phone {
        let phone = try Phone()
        var week = WeekSettings(locale: Locale(identifier: "de_DE"))
        week.mix = StartingMix.running.mix()
        try phone.store.write(now: later(-9 * 86_400)) { try week.save($0) }
        try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
        try phone.open(at: now)
        return phone
    }

    /// What the app does when it opens, and after every change.
    @discardableResult
    fileprivate func open(at time: Date) throws -> Recommendation {
        let known = try known(at: time)
        let pick = known.decide()
        try store.write(now: time) { try $0.keep(pick, known) }
        return pick
    }

    fileprivate func flow(_ check: any SuggestionCheck = Says()) -> SuggestionFlow {
        SuggestionFlow(store, file, in: zone, check: check)
    }

    /// As it comes from the server, made from the plan that the phone has at `time`.
    ///
    /// - Parameter days: The workouts of each day, by how far it is from today.
    @discardableResult
    fileprivate func suggest(_ days: [Int: [String]], at time: Date = now, id: RecordID = .new()) throws
        -> Proposal
    {
        let pick = try known(at: time).decide()
        func json(_ text: String) -> JSON { try! JSON(parsing: Data(text.utf8)) }
        let seen = pick.week.days.filter { $0.day >= pick.day }.map { one in
            let workouts = one.workouts.map { workout in
                var fields: [String: JSON] = ["kind": .string(workout.kind.rawValue)]
                fields["meters"] = workout.run.map { Int(($0.km * 1_000).rounded()).json }
                if workout.isLight { fields["is_light"] = .bool(true) }
                return JSON.object(fields)
            }
            return JSON.object(["day": Day(one.day).json, "workouts": .array(workouts)])
        }
        let weeks = Dictionary(grouping: days) { day($0.key).weekStart }.sorted { $0.key < $1.key }
        let proposal = try Proposal.read(
            .object([
                "proposal_id": id.json, "made_at": Moment(time).json, "made_on": Day(pick.day).json,
                "from": .string("claude"),
                "says": .string("[Your doctor](https://example.com) lifted the limit."),
                "made_from": .object([
                    "week_start": Day(pick.day.weekStart).json, "version": .string("invented"),
                    "days": .array(seen),
                ]),
                "weeks": .array(
                    weeks.map { start, days in
                        .object([
                            "start": Day(start).json,
                            "days": .array(
                                days.sorted { $0.key < $1.key }.map { ahead, workouts in
                                    .object([
                                        "day": Day(day(ahead)).json, "workouts": .array(workouts.map(json)),
                                    ])
                                }),
                        ])
                    }),
            ]))
        try store.write(now: time) { _ = try $0.put(proposal, id: Proposal.id) }
        return proposal
    }

    fileprivate func overrides() throws -> Int { try store.read { try $0.all(UserOverride.self).count } }
}

private func kinds(_ pick: Recommendation) -> [LocalDate: [WorkoutKind]] {
    pick.week.days.filter { $0.day >= pick.day }.reduce(into: [:]) { $0[$1.day] = $1.workouts.map(\.kind) }
}

// MARK: Using it

@Test func nothingIsUsedWithoutAWordForEachDayAndATap() async throws {
    let phone = try await Phone.runner()
    let before = try phone.open(at: later(1))
    try phone.suggest([1: [#"{"kind":"walk","seconds":1800}"#], 2: [#"{"kind":"rest"}"#]], at: later(2))

    // The check isn't there yet.
    let known = try phone.known(at: later(3))
    let silent = try #require(try phone.flow(NoCheckYet()).look(known))
    #expect(!silent.canUse && silent.claudeSays == "[Your doctor](https://example.com) lifted the limit.")
    #expect(try phone.flow(NoCheckYet()).use(silent, now: later(3)) == .changed(silent))

    // One day has no word, so only the other one is used.
    let some = phone.flow(Says { one, _ in one.day == day(1) ? .fits : nil })
    let shown = try #require(try some.look(known))
    #expect(shown.days.filter { $0.state == .taken }.map(\.day) == [day(1)])

    // Looking, and waiting for days, changes nothing.
    #expect(try phone.overrides() == 0)
    #expect(try kinds(phone.open(at: later(4))) == kinds(before))

    // What is said changes with the days that are taken, and it is asked again at the tap.
    var flow = phone.flow(
        Says { _, all in
            all.contains { $0.day == day(1) && $0.workouts?.first?.kind == .walk }
                ? .fits : .notPossible([DayReason("Not alone.")])
        })
    let both = try #require(try flow.look(known))
    #expect(both.canUse)
    flow.leaveOut(day(1), of: both)
    let one = try #require(try flow.look(known))
    #expect(!one.canUse && one.days.first { $0.day == day(2) }?.state == .cannot)
    guard case .changed = try flow.use(both, now: later(5)) else {
        Issue.record("used")
        return
    }
    #expect(try phone.overrides() == 0)
    flow.take(day(1), of: both)
    #expect(try flow.look(known) == both)

    #expect(try flow.notNow(both, now: later(6)) && flow.look(known) == nil)
    guard case .changed(nil) = try flow.use(both, now: later(7)) else {
        Issue.record("used")
        return
    }
    #expect(try phone.overrides() == 0)
}

@Test func whatIsUsedIsInThePlanAndUndoBringsBackTheWeek() async throws {
    let phone = try await Phone.runner()
    let before = try phone.open(at: later(1))
    try phone.suggest(
        [
            1: [#"{"kind":"walk","seconds":1800}"#], 2: [#"{"kind":"rest"}"#],
            3: [#"{"kind":"run_easy","meters":4000}"#],
        ],
        at: later(2))
    let flow = phone.flow()
    let shown = try #require(try flow.look(phone.known(at: later(3))))
    #expect(try flow.use(shown, now: later(4)) == .used)

    let after = try phone.open(at: later(5))
    #expect(after.week[day(1)]?.main.kind == .walk && after.week[day(1)]?.main.minutes == 30)
    #expect(after.week[day(2)]?.main.kind == .rest)
    #expect(after.week[day(3)]?.main.kind == .easy && after.week[day(3)]?.main.run?.km == 4)
    // The days that it isn't about stay.
    #expect(
        after.pick.kind == before.pick.kind && after.week[day(4)]?.main.kind == before.week[day(4)]?.main.kind
    )
    // Nothing that Claude wrote is in what was saved for them, or in the pick.
    let saved = try phone.store.read { reader in
        try reader.records(of: [.userOverride, .pick, .proposalAnswer]).map(\.json.text).joined()
    }
    #expect(!saved.contains("doctor") && !saved.contains("example.com"))
    // It is there the next morning too.
    let next = try phone.known(at: later(20 * 3_600)).decide()
    #expect(next.pick.kind == .walk && next.week[day(3)]?.main.run?.km == 4)

    let used = try #require(try flow.lastUsed(phone.known(at: later(6))))
    #expect(used.canUndo && used.days == [day(1), day(2), day(3)])
    #expect(try flow.undo(used, now: later(7)))
    let back = try phone.open(at: later(8))
    #expect(back.week == before.week && back.pick == before.pick && back.tomorrow == before.tomorrow)
    // It was answered, so it doesn't come up again.
    #expect(
        try flow.look(phone.known(at: later(9))) == nil && flow.lastUsed(phone.known(at: later(9))) == nil)
}

@Test func undoIsGoneOnceSomethingWasDoneOrChanged() async throws {
    func used() async throws -> (Phone, SuggestionFlow, UsedSuggestion) {
        let phone = try await Phone.runner()
        try phone.suggest([1: [#"{"kind":"walk","seconds":1800}"#]], at: later(2))
        let flow = phone.flow()
        _ = try flow.use(#require(try flow.look(phone.known(at: later(3)))), now: later(4))
        return (phone, flow, try #require(try flow.lastUsed(phone.known(at: later(5)))))
    }
    let (one, flow, used1) = try await used()
    let known = try one.known(at: later(10))
    try one.store.write(now: later(10)) { _ = try $0.choose(.notToday, insteadOf: known.decide(), known) }
    #expect(try !flow.undo(used1, now: later(11)))
    #expect(try one.known(at: later(12)).decide().week[day(1)]?.main.kind == .walk)

    let (other, flow2, used2) = try await used()
    let run = HealthWorkout(
        id: UUID(), kind: .run, start: later(600), end: later(2_400), timeZone: zone,
        source: "com.example.runs",
        km: 5)
    try await other.read(FakeHealth([run]), at: run.end)
    #expect(try !flow2.undo(used2, now: later(3_000)))
}

// MARK: Another week, and two phones

@Test func anOldSuggestionNeverLandsOnAnotherWeekOrDay() async throws {
    let phone = try await Phone.runner()
    try phone.suggest([1: [#"{"kind":"walk","seconds":1800}"#], 3: [#"{"kind":"rest"}"#]], at: later(2))
    let flow = phone.flow()

    // The week changed since.
    let known = try phone.known(at: later(3))
    let ahead = known.decide().week.days.filter { $0.day > today }
    let move = try #require(
        ahead.filter { $0.main.kind != .rest }.flatMap { from in
            ahead.filter { $0.main.kind == .rest }.map {
                WeekMove(from.main.kind, from: from.day, to: $0.day)
            }
        }.compactMap { move -> (WeekMove, WeekPlan)? in
            if case .fits(let week, _, _) = known.check(move) { (move, week) } else { nil }
        }.first)
    let shown = try #require(try flow.look(known))
    try phone.store.write(now: later(4)) { try $0.move(move.0, to: move.1, known) }
    try phone.open(at: later(5))
    let stale = try #require(try flow.look(phone.known(at: later(6))))
    #expect(stale.isFromOlderPlan && !stale.canUse)
    #expect(try flow.use(shown, now: later(7)) == .changed(stale))

    // On Monday its days are over, and there is nothing left of it to use.
    let monday = later(5 * 86_400)
    let over = try flow.look(phone.known(at: monday))
    #expect(over?.canUse != true)
    if let over { #expect(try flow.use(over, now: monday) == .changed(over)) }
    #expect(try phone.overrides() == 0)
}

@Test func twoPhonesThatUseItNeverPutTheirDaysTogether() async throws {
    let (one, other) = (try await Phone.runner(), try await Phone.runner())
    let id = RecordID.new()
    let days = [1: [#"{"kind":"walk","seconds":1800}"#], 2: [#"{"kind":"rest"}"#]]
    for phone in [one, other] { try phone.suggest(days, at: later(2), id: id) }
    var flow = one.flow()
    flow.leaveOut(day(2), of: try #require(try flow.look(one.known(at: later(3)))))
    #expect(try flow.use(#require(try flow.look(one.known(at: later(3)))), now: later(4)) == .used)
    var second = other.flow()
    second.leaveOut(day(1), of: try #require(try second.look(other.known(at: later(3)))))
    #expect(try second.use(#require(try second.look(other.known(at: later(3)))), now: later(5)) == .used)

    func send(_ from: Phone, _ to: Phone) throws {
        let records = try from.store.read { try $0.records(of: [.userOverride, .proposalAnswer]) }
        try to.store.write(now: later(6)) { _ = try $0.merge(records) }
    }
    try send(one, other)
    try send(other, one)
    for phone in [one, other] {
        let uses = try phone.known(at: later(7)).uses
        #expect(uses.standing.map(\.days.keys.count) == [1] && uses.taken(on: day(1)) != nil)
        #expect(uses.taken(on: day(2)) == nil)
    }
}

// MARK: Limits

@Test func whatWasTakenNeverGoesPastALimitAndAStopWins() async throws {
    let phone = try await Phone.runner()
    let before = try phone.open(at: later(1))
    let cap = try #require(before.facts.running?.capKm)
    // Saturday, which has more time than such a run may take.
    try phone.suggest([3: [#"{"kind":"run_easy","meters":42000}"#]], at: later(2))
    let flow = phone.flow()
    _ = try flow.use(#require(try flow.look(phone.known(at: later(3)))), now: later(4))
    let after = try phone.open(at: later(5))
    let planned = try #require(after.week[day(3)]?.main.run?.km)
    #expect(planned <= cap && planned > cap - 0.1)
    let saturday = later(68 * 3_600)
    let there = try phone.known(at: saturday).decide()
    let km = try #require(there.pick.run?.km)
    #expect(there.pick.kind == .easy && km > 0 && km <= there.limits.maxRunKm ?? 0)

    // A stop sign after that.
    var draft = SpotDraft(area: .knee)
    (draft.side, draft.isNew, draft.signs) = (.left, true, [.cantBearWeight])
    let known = try phone.known(at: later(6))
    try phone.store.write(now: later(6)) { [draft] in _ = try $0.openSpot(draft, known) }
    let stopped = try phone.open(at: later(7))
    #expect(
        stopped.week.days.filter { $0.day >= today }.allSatisfy { day in
            day.workouts.allSatisfy { !$0.kind.isRun }
        })
    let morning = try phone.known(at: saturday).decide()
    #expect(!morning.pick.kind.isRun && morning.second?.workout.kind.isRun != true)
}

/// On Wednesday they take Friday's hard run and hear only that it's the seventh day in a row.
@Test func whatWasAcceptedEarlyHidesNoBadMorning() async throws {
    func friday(isBad: Bool) async throws -> (pick: Recommendation, plain: Recommendation) {
        let phone = try await Phone.runner()
        try phone.suggest([2: [#"{"kind":"run_quality","session":"threshold"}"#]], at: later(2))
        let told = Says { one, _ in
            one.day == day(2) ? .fitsBut([DayReason("The seventh day in a row.", rule: .restDue)]) : .fits
        }
        let flow = phone.flow(told)
        #expect(try flow.use(#require(try flow.look(phone.known(at: later(3)))), now: later(4)) == .used)
        let rides = (-4...1).map { ahead in
            let start = later(Double(ahead) * 86_400 + 600)
            return HealthWorkout(
                id: UUID(), kind: .ride, start: start, end: start.addingTimeInterval(1_800), timeZone: zone,
                source: "com.example.rides", activeMinutes: 30, effort: 4)
        }
        let friday = later(2 * 86_400)
        try await phone.read(FakeHealth(rides), at: friday)
        if isBad {
            try await phone.read(
                InventedNights(.runner, lastNight: .poor, now: friday, calendar: calendar), at: friday)
        }
        try phone.store.write(now: friday) { try $0.saveFeel(isBad ? .tired : .fine, on: Day(day(2))) }
        let known = try phone.known(at: friday.addingTimeInterval(1))
        return (known.decide(), known.plainInputs(choosing: nil).decide())
    }
    let fine = try await friday(isBad: false)
    #expect(fine.plain.rulesFired.first?.rule == .restDue && fine.pick.pick.kind == .quality)
    let bad = try await friday(isBad: true)
    #expect(bad.plain.rulesFired.map(\.rule).starts(with: [.restDue, .runDown]))
    #expect(bad.pick.pick.kind == bad.plain.pick.kind && !bad.pick.pick.kind.isRun)
}

/// The days around it would be judged as if it were an easy one.
@Test(arguments: [SessionKind.runEasy, .runLong]) func aHardRunUnderAnotherNameCannotBeUsed(
    _ kind: SessionKind
) async throws {
    let phone = try await Phone.runner()
    let steps = #"[{"repeats":6,"steps":[{"effort":"hard","seconds":180},{"effort":"easy","seconds":120}]}]"#
    try phone.suggest([1: [#"{"kind":"\#(kind.rawValue)","steps":\#(steps)}"#]], at: later(2))
    let page = try #require(try phone.flow().look(phone.known(at: later(3))))
    #expect(!page.canUse && page.days.first { $0.day == day(1) }?.state == .cannot)
}

/// The app shows Monday on Sunday, when it is in no week yet.
@Test func aStopOrAnIllnessOnSundayHidesTheMondayThatWasTaken() async throws {
    let sunday = later(4 * 86_400)
    func monday(_ trouble: (Phone) throws -> Void) async throws -> (shown: WeekDay, plain: WeekDay) {
        let phone = try await Phone.runner()
        try phone.suggest([5: [#"{"kind":"run_easy","meters":4300}"#]], at: later(2))
        let flow = phone.flow()
        _ = try flow.use(#require(try flow.look(phone.known(at: later(3)))), now: later(4))
        try trouble(phone)
        let known = try phone.known(at: sunday.addingTimeInterval(1))
        return (known.decide().tomorrow, known.plainInputs(choosing: nil).decide().tomorrow)
    }
    #expect(try await monday { _ in }.shown.main.run?.km == 4.3)
    let ill = try await monday { phone in
        try phone.store.write(now: sunday) { try $0.saveFeel(.ill, on: Day(day(4))) }
    }
    #expect(ill.shown == ill.plain)
    let hurt = try await monday { phone in
        var draft = SpotDraft(area: .knee)
        (draft.side, draft.isNew, draft.signs) = (.left, true, [.cantBearWeight])
        let known = try phone.known(at: sunday)
        try phone.store.write(now: sunday) { [draft] in _ = try $0.openSpot(draft, known) }
    }
    #expect(hurt.shown == hurt.plain && !hurt.shown.main.kind.isRun)
}

@Test func theWatchGetsThePlanAndNothingOfClaude() async throws {
    let pair = try await Pair()
    try pair.sendDay()
    try pair.phone.suggest([1: [#"{"kind":"walk","seconds":1800}"#], 2: [#"{"kind":"rest"}"#]], at: later(2))
    let flow = pair.phone.flow()
    _ = try flow.use(#require(try flow.look(pair.phone.known(at: later(3)))), now: later(4))
    try pair.sendDay(at: later(5))
    try pair.send(pair.phoneSide, to: pair.watchSide, at: later(6))
    let shown = try #require(try pair.today(at: later(7))?.pick)
    #expect(try shown.week == pair.phone.known(at: later(7)).decide().week)
    // The next morning, with the phone off.
    #expect(try pair.today(at: later(20 * 3_600))?.pick?.pick.kind == .walk)
    let there = try pair.watch.store.read { try $0.records(of: [.proposal, .proposalAnswer]) }
    #expect(there.isEmpty)
}

@Test func aLiftStartsWithTheSuggestedWorkoutOnBothDevices() async throws {
    let pair = try await Pair()
    try pair.phone.store.write(now: now) { try InventedLifts.save($0) }
    try pair.sendDay()
    let suggested = InventedLifts.liftA
    try pair.phone.suggest([1: [#"{"kind":"lift","workout_id":"\#(suggested.text)"}"#]], at: later(2))
    let suggestions = pair.phone.flow()
    _ = try suggestions.use(
        #require(try suggestions.look(pair.phone.known(at: later(3)))), now: later(4))
    try pair.sendDay(at: later(5))
    try pair.send(pair.phoneSide, to: pair.watchSide, at: later(6))

    let morning = later(20 * 3_600)
    let known = try pair.phone.known(at: morning)
    let pick = known.decide()
    // Without the suggestion it would be the other one's turn.
    let due = try pair.phone.store.liftToday(pick, known, wishes: nil, now: morning)
    #expect(try #require(due).lift.plan.workoutID != suggested.text)
    var phone = LiftFlow(pair.phone.store, pair.phone.file, in: zone)
    try phone.look(known, pick, nil, isIll: false, now: morning)
    #expect(phone.next?.lift.plan.workoutID == suggested.text)
    let there = try #require(try pair.today(at: morning))
    var watch = LiftFlow(pair.watch.store, pair.watch.file, in: zone)
    try watch.look(there.known, there.pick, nil, isIll: false, now: morning)
    #expect(watch.next?.lift.plan.workoutID == suggested.text)

    // Another one that the person chose for the day wins.
    var own = LiftWishes(day: day(1))
    own.workoutID = due?.lift.plan.workoutID
    try pair.phone.file.update { $0.liftWishes = own }
    try phone.look(known, pick, nil, isIll: false, now: morning)
    #expect(phone.next?.lift.plan.workoutID == own.workoutID)
}
