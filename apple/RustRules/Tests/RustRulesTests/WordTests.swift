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
    func later(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
    func day(_ ahead: Int, _ workout: String) -> String {
        #"{"day": "\#(today.adding(days: ahead).text)", "workouts": [\#(workout)]}"#
    }
    let days = [
        day(1, #"{"kind": "run_easy", "meters": 4000}"#), day(2, #"{"kind": "rest"}"#),
        day(4, #"{"kind": "run_easy", "meters": 42000}"#),
    ]
    let proposal = try Proposal.read(
        JSON(
            parsing: Data(
                """
                {"proposal_id": "\(RecordID.new().text)", "made_at": "\(Moment(now).text)", "made_on": "\(today.text)",
                "from": "claude", "made_from": {"week_start": "\(today.weekStart.text)", "version": "invented", "days": []},
                "weeks": [{"start": "\(today.weekStart.text)", "days": [\(days.joined(separator: ","))]}]}
                """.utf8)))
    try phone.store.write(now: later(1)) { _ = try $0.put(proposal, id: Proposal.id) }

    let flow = SuggestionFlow(phone.store, phone.file, in: zone, check: RustWeekCheck())
    let shown = try #require(try flow.look(phone.known(at: later(2))))
    let states = shown.days.filter { $0.day >= today }.map(\.state)
    #expect(shown.canUse && states == [.same, .taken, .taken, .same, .cannot])
    #expect(try flow.use(shown, now: later(3)) == .used)
    let morning = try phone.known(at: later(20 * 3_600)).decide()
    #expect(morning.pick.kind == .easy && abs(morning.pick.run!.km - 4) < 0.3)
    #expect(morning.week[today.adding(days: 2)]?.main.kind == .rest)
}
