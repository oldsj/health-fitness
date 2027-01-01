import BarVideo
import Foundation
import Invented
import Testing

@testable import AppLogic
@testable import Core
@testable import RustRules
@testable import Store

private let run = Proposal.Workout(.runEasy, length: .init(meters: 5_000))

extension Phone {
    /// The word for one workout so many days ahead, with nothing else until that Sunday.
    fileprivate func word(_ workout: Proposal.Workout = run, in ahead: Int = 2) throws -> DayWord? {
        let known = try known()
        let maker = WorkoutMaker(known, known.decide())
        let days = (0..<max(5, ahead + 1)).map { number in
            AskedDay(
                day: today.adding(days: number), workouts: number == ahead ? [maker.spelledOut(workout)] : [])
        }
        return try RustWeekCheck().words(for: days, known)[today.adding(days: ahead)]
    }
}

private func has(_ word: DayWord?, _ rule: RuleID?, _ group: ClaudeGroup?) -> Bool {
    word?.reasons.contains { $0.rule == rule && $0.group == group } == true
}
private func isPossible(_ word: DayWord?) -> Bool {
    if case .notPossible = word { false } else { word != nil }
}

@Test func eachLimitChangesTheWordAndNamesItsGroup() async throws {
    #expect(try await Phone.runner().word() == .fits)

    // The distance cap.
    let far = try await Phone.runner().word(.init(.runEasy, length: .init(meters: 42_000)))
    #expect(!isPossible(far) && has(far, .distanceCap, nil))
    // By hand: their longest run is 10.5 km, and 10% more is 11.55.
    #expect(
        far!.reasons.map(\.line).contains("At most 11.5 km, because your longest run grows in small steps."))
    #expect(try await isPossible(Phone.runner().word(.init(.runEasy, length: .init(meters: 11_500)))))
    #expect(try await !isPossible(Phone.runner().word(.init(.runEasy, length: .init(meters: 11_600)))))

    // The time of that weekday, a Friday.
    let short = try await Phone.runner { $0.minutes = .init(repeating: 20, count: 7) }.word()
    #expect(has(short, .time, nil))

    // What they said for today is a limit. The app can't ask for it yet.
    let rules = try #require(try await Phone.runner().known().rulesToday)
    func word(today workout: Proposal.Workout, _ change: (inout DailyInput) -> Void = { _ in }) throws
        -> DayWord?
    {
        var input = rules.input
        change(&input)
        let changed = RulesToday(
            input: input, config: rules.config, freeDays: rules.freeDays, daysOff: rules.daysOff,
            maxTrainDays: rules.maxTrainDays)
        let day = rules.input.day
        return try RustWeekCheck().words(
            for: [AskedDay(day: day, workouts: [workout])], changed, race: nil)[day]
    }
    #expect(try isPossible(word(today: run)))
    let little = try word(today: run) { $0.minutesAvailable = 20 }
    #expect(!isPossible(little) && has(little, .time, nil))

    // By hand: 20 easy minutes and 34 at threshold are about 10.4 km at their usual pace. After 18 minutes for 5 km they
    // are about 12.1, which is over the cap.
    let hard = Proposal.Workout(
        .runQuality,
        steps: [
            .init(
                repeats: 1,
                steps: [.init(.easy, .init(seconds: 1_200)), .init(.threshold, .init(seconds: 2_040))])
        ])
    #expect(try !has(word(today: hard), .distanceCap, nil))
    let fast = BestResult(day: rules.input.day.adding(days: -10), km: 5, seconds: 1_080)
    #expect(try has(word(today: hard) { $0.log.best = fast }, .distanceCap, nil))

    // What they did yesterday: a hard run, or a lift that makes the legs tired.
    let yesterday = rules.input.day.adding(days: -1)
    let quick = Proposal.Workout(.runQuality, session: .threshold, length: .init(meters: 5_000))
    #expect(try !has(word(today: quick) { $0.log.forget(yesterday) }, .spacing, nil))
    let afterHard = try word(today: quick) {
        $0.log.forget(yesterday)
        $0.log.add(
            runs: [
                Run(
                    id: "hard", day: yesterday, start: now, minutes: 30, km: 5, kind: .quality,
                    effort: Effort(9))
            ],
            config: rules.config.training)
    }
    #expect(has(afterHard, .spacing, nil))
    let afterLift = try word(today: quick) {
        $0.log.forget(yesterday)
        $0.log.add(
            lifts: [Lift(id: "lift", day: yesterday, minutes: 60, legs: .unknown)],
            config: rules.config.training)
    }
    #expect(has(afterLift, .spacing, nil))

    // A new sore spot from the watch, and the first day after a warning sign that a doctor cleared.
    let new = try word(today: run) { $0.hasNewSoreSpot = true }
    #expect(
        has(new, .gettingWorse, .painAndIllness)
            && new!.reasons.contains { $0.line.contains("new sore spot") })
    let cleared = Report(
        at: now.addingTimeInterval(-86_400), deviceID: "phone",
        cleared: .init(.doctor, day: rules.input.day, at: now.addingTimeInterval(-3_600)))
    let back = try word(today: quick) {
        $0.wellbeing.days.append(WellbeingDay(day: yesterday, emergencies: [.chestPain: [cleared]]))
    }
    #expect(
        has(back, .ill, .painAndIllness)
            && back!.reasons.contains { $0.line.contains("after a warning sign") })

    // Sick, now or until just now.
    let ill = try await Phone.runner()
    try ill.say(.ill)
    #expect(try ill.word() != .fits && ill.word()!.reasons.allSatisfy { $0.group == .painAndIllness })
    #expect(try has(ill.word(in: 0), .ill, .painAndIllness))
    let emergency = try await Phone.runner()
    try emergency.store.write(now: now) { try $0.reportEmergency("chest_pain", on: Day(today)) }
    #expect(try !isPossible(emergency.word()) && has(emergency.word(), .emergency, .painAndIllness))

    // A sore spot, and one that is a stop.
    let sore = try await Phone.runner()
    try sore.openSpot(.knee)
    #expect(try has(sore.word(.init(.runQuality, session: .threshold)), .painLimits, .painAndIllness))
    #expect(try has(sore.word(), .painLimits, .painAndIllness))
    // One that no run touches, which Claude may know nothing of all the same.
    let shoulder = try await Phone.runner()
    try shoulder.openSpot(.shoulder)
    let farWithIt = try shoulder.word(.init(.runEasy, length: .init(meters: 42_000)))
    #expect(has(farWithIt, .distanceCap, .painAndIllness) && !has(farWithIt, .distanceCap, nil))
    // One that still hurts a little: all that a later day needs is that it goes on like that.
    let better = try await Phone.runner()
    let knee = try better.openSpot(.knee, daysAgo: 14)
    for ago in (0..<14).reversed() { try better.morning(knee, pain: 2, daysAgo: ago) }
    let later = try better.word(in: 11)
    #expect(isPossible(later) && later!.reasons.map(\.group) == [.painAndIllness])
    #expect(later!.reasons.map(\.line) == ["It fits if nothing hurts on all the mornings until then."])
    let stopped = try await Phone.runner()
    try stopped.openSpot(.knee, signs: [.cantBearWeight])
    #expect(try !isPossible(stopped.word()) && has(stopped.word(), .stop, .painAndIllness))

    // What a doctor said.
    let told = try await Phone.runner()
    let spot = try told.openSpot(.knee)
    let visit = Store::Visit(
        issueID: spot, date: Day(today), seenBy: .doctor, result: .noRunning,
        noRunUntil: Day(today.adding(days: 20)), painAtVisit: 1)
    try told.store.write(now: now) { _ = try $0.saveVisit(visit) }
    #expect(try !isPossible(told.word()) && has(told.word(), .stop, .painAndIllness))
    #expect(try isPossible(told.word(.init(.lift))))

    // A bad night, which counts for today only.
    let tired = try await Phone.runner()
    let nights = InventedNights(.runner, lastNight: .poor, now: now, calendar: calendar)
    try await NightImport(into: tired.store, from: nights, file: tired.file).run(now: now, in: zone)
    let threshold = Proposal.Workout(.runQuality, session: .threshold)
    let words = try (tired.word(threshold, in: 0), tired.word(threshold, in: 3))
    #expect(words.0!.reasons.contains { $0.group == .sleepAndHeart })
    #expect(!words.1!.reasons.contains { $0.group != nil })

    // The user asked for rides.
    let rides = try await Phone.runner { $0.ridesForRuns = true }
    #expect(try rides.word()!.reasons.contains { $0.line.contains("rides instead") })
}

/// On the day itself a rule only leaves alone what the user was told of it days before. So a reason has the rule only if it
/// was that rule, and not if it was the race of the next day or the number of days in that week.
@Test func whoeverWasToldOfSomethingElseHearsOfAHardDayBefore() async throws {
    let easy = #"{"effort": "easy", "seconds": 600}"#
    let steps = #"[{"repeats": 1, "steps": [\#(easy), {"effort": "threshold", "seconds": 720}, \#(easy)]}]"#
    /// They take a hard run on Friday, and hear only of the race on Saturday or of Thursday's lift.
    func friday(hasRace: Bool, thursday: HealthWorkout) async throws -> (
        told: [DayReason], pick: Recommendation
    ) {
        let phone = try await Phone.runner()
        if hasRace {
            let race = RaceGoal(km: 10, day: today.adding(days: 3), setOn: today)
            try phone.store.write(now: now) { try $0.setRace(race) }
        }
        try phone.suggest([
            1: #"{"kind": "\#(hasRace ? "rest" : "lift")"}"#,
            2: #"{"kind": "run_quality", "steps": \#(steps)}"#,
        ])
        let flow = SuggestionFlow(phone.store, phone.file, in: zone, check: RustWeekCheck())
        let shown = try #require(try flow.look(phone.known(at: later(2))))
        let word = try #require(
            shown.days.first { $0.day == today.adding(days: 2) && $0.state == .taken }?.word)
        #expect(try flow.use(shown, now: later(3)) == .used)
        let morning = later(2 * 86_400 - 3_600)
        try await phone.read(SomeHealth(new: [thursday]), at: morning)
        try phone.store.write(now: morning) { try $0.saveFeel(.fine, on: Day(today.adding(days: 2))) }
        return (word.reasons, try phone.known(at: morning.addingTimeInterval(1)).decide())
    }
    let ride = HealthWorkout(.ride, daysAgo: -1, minutes: 60, effort: 9)
    let race = try await friday(hasRace: true, thursday: ride)
    #expect(race.told.contains { $0.line.contains("right before one") && $0.rule == nil })
    #expect(race.pick.rulesFired.contains { $0.rule == .spacing } && race.pick.pick.kind != .quality)
    let other = try await friday(hasRace: false, thursday: ride)
    #expect(other.told.contains { $0.rule == .spacing } && other.pick.pick.kind != .quality)
    // The lift is what they were told of.
    let lift = HealthWorkout(.lift, daysAgo: -1, minutes: 45, effort: 5)
    let same = try await friday(hasRace: false, thursday: lift)
    #expect(same.pick.rulesFired.contains { $0.rule == .spacing } && same.pick.pick.kind == .quality)

    // Six days in a row are the daily rule. Two are only too many for somebody who wants two.
    let rules = try #require(try await Phone.runner().known().rulesToday)
    func word(after days: Int, of most: Int) throws -> DayWord? {
        var input = rules.input
        for ago in 1...6 {
            let day = today.adding(days: -ago)
            input.log.forget(day)
            guard ago <= days else { continue }
            input.log.add(
                rides: [Ride(id: "\(ago)", day: day, minutes: 40, isPlanned: true)],
                config: rules.config.training)
        }
        let changed = RulesToday(
            input: input, config: rules.config, freeDays: rules.freeDays, daysOff: rules.daysOff,
            maxTrainDays: most)
        return try RustWeekCheck().words(for: [AskedDay(day: today, workouts: [run])], changed, race: nil)[
            today]
    }
    #expect(try has(word(after: 6, of: 7), .restDue, nil))
    let only = try word(after: 2, of: 2)
    #expect(!has(only, .restDue, nil) && only!.reasons.contains { $0.line.contains("too few rest days") })
}

@Test func aRaceCountsWithTheDaysAroundItAndHasNoWord() async throws {
    let phone = try await Phone.runner()
    let known = try phone.known()
    let race = Proposal.Workout(.race, length: .init(meters: 10_000))
    let days = (0..<12).map {
        AskedDay(day: today.adding(days: $0), workouts: $0 == 9 ? [race] : $0 == 8 ? [run] : [])
    }
    let words = try RustWeekCheck().words(for: days, known)
    #expect(words[today.adding(days: 9)] == nil && words.count == 11)
    #expect(words[today.adding(days: 8)]?.reasons.isEmpty == false)
}

/// What isn't known has a line that says what. It goes away only beside a clear reason, and never where it may be about a
/// sore spot. Then it names the group, so that Claude isn't told.
@Test func whatIsNotKnownIsSaidAndNeverHidesASoreSpot() async throws {
    let lift = Proposal.Workout(.lift)
    func reasons(
        _ phone: Phone, _ plan: [[Proposal.Workout]?], _ change: (inout DailyInput) -> Void = { _ in }
    ) throws -> [[DayReason]] {
        let rules = try #require(try phone.known().rulesToday)
        var input = rules.input
        change(&input)
        let changed = RulesToday(
            input: input, config: rules.config, freeDays: rules.freeDays, daysOff: rules.daysOff,
            maxTrainDays: rules.maxTrainDays)
        let days = (0..<5).map { ahead in
            AskedDay(day: today.adding(days: ahead), workouts: ahead < plan.count ? plan[ahead] : [])
        }
        let words = try RustWeekCheck().words(for: days, changed, race: nil)
        return days.map { words[$0.day]?.reasons ?? [] }
    }
    let plan: [[Proposal.Workout]?] = [[], nil, [lift], [lift]]
    let twoLifts = DayReason("It makes two days of lifting in a row.")
    let thursday = "Thursday has no clear plan yet, and this depends on it."

    let well = try await Phone.runner()
    let words = try reasons(well, plan)
    #expect(words[2] == [DayReason(thursday)] && words[3] == [twoLifts])
    #expect(
        try reasons(well, [[], nil, nil, [lift]])[3].map(\.line)
            == ["Some other days have no clear plan yet, and this depends on them."])
    // Here they can do something, so it stays.
    let late = try reasons(well, [[run], []]) { $0.log.through = today.adding(days: -2) }
    #expect(late[0].contains(DayReason("Yesterday hasn't synced yet, and this depends on it.")))

    let sore = try await Phone.runner()
    try sore.openSpot(.shoulder)
    let withIt = try reasons(sore, plan)
    #expect(withIt[2].contains(DayReason(thursday, group: .painAndIllness)))
    #expect(withIt[3].contains(twoLifts) && withIt[3].contains(DayReason(thursday, group: .painAndIllness)))

    let ill = try await Phone.runner()
    try ill.say(.ill)
    let whenWell = DayReason(
        "It depends on when you feel well again. Say so on Today then.", group: .painAndIllness)
    #expect(try reasons(ill, [[], [run]])[1].contains(whenWell))
}

@Test func withoutAnAnswerNoDayHasAWord() async throws {
    let phone = try await Phone.runner()
    let known = try phone.known()
    // Nobody knows what the day holds, or one step has no length.
    let step = Proposal.Workout(.runQuality, steps: [.init(repeats: 3, steps: [.init(.hard, .init())])])
    for workouts in [nil, [step]] {
        let days = [
            AskedDay(day: today.adding(days: 1), workouts: workouts),
            AskedDay(day: today.adding(days: 2), workouts: [run]),
        ]
        let words = try RustWeekCheck().words(for: days, known)
        #expect(words[today.adding(days: 1)] == nil && words[today.adding(days: 2)] != .fits)
    }
    // A value that the core can't take is an error, and never a word.
    let rules = try #require(known.rulesToday)
    #expect(throws: (any Error).self) {
        try weekWords(
            input: RulesInput(rules.input, daysToRace: nil),
            config: RulesConfig(rules.config, isMixGuessed: false),
            week: RulesWeek(rules, raceKm: nil), days: [RulesAskedDay(day: "tomorrow", workouts: [])])
    }
    // The past isn't there yet.
    let new = try await Phone(InventedHealth(.nothing, now: now, calendar: calendar))
    #expect(try RustWeekCheck().words(for: [AskedDay(day: today, workouts: [])], new.known()).isEmpty)
}

@Test func aSuggestionIsCheckedUsedAndThereTheNextMorning() async throws {
    let phone = try await Phone.runner()
    try phone.suggest([
        1: #"{"kind": "run_easy", "meters": 4000}"#, 2: #"{"kind": "rest"}"#,
        4: #"{"kind": "run_easy", "meters": 42000}"#,
    ])

    let flow = SuggestionFlow(phone.store, phone.file, in: zone, check: RustWeekCheck())
    let shown = try #require(try flow.look(phone.known(at: later(2))))
    let states = shown.days.filter { $0.day >= today }.map(\.state)
    #expect(shown.canUse && states == [.same, .taken, .taken, .same, .cannot])
    #expect(try flow.use(shown, now: later(3)) == .used)
    let morning = try phone.known(at: later(20 * 3_600)).decide()
    #expect(morning.pick.kind == .easy && abs(morning.pick.run!.km - 4) < 0.3)
    #expect(morning.week[today.adding(days: 2)]?.main.kind == .rest)
}
