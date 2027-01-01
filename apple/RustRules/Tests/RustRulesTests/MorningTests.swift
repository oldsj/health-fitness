import BarVideo
import Foundation
import Store
import Testing

@testable import AppLogic
@testable import Core
@testable import RustRules

// The essential test: no day that "fits" is one that the app itself forbids on its own morning.

private enum Who: CaseIterable {
    case healthy, relaxed, aggressive, knee, kneeForWeeks, shin, seenByPhysio, ill, justWell, afterBreak,
        raceSoon, littleTime, oneRunAWeek
}

@Test func whatFitsIsNeverForbiddenOnItsOwnMorning() async throws {
    let found = try await withThrowingTaskGroup(of: [String: Int].self) { group in
        for (number, who) in Who.allCases.enumerated() {
            for person in 0..<3 {
                group.addTask { try await wordsHold(for: who, UInt64(number * 100 + person)) }
            }
        }
        return try await group.reduce(into: [String: Int]()) { $0.merge($1, uniquingKeysWith: +) }
    }
    // Enough of each, or this would show nothing.
    #expect(found["fits", default: 0] > 500 && found["fits but", default: 0] > 500)
    #expect(found["not possible", default: 0] > 200, "\(found)")
}

/// Random plans for one person, each with its words and then its mornings.
private func wordsHold(for who: Who, _ seed: UInt64) async throws -> [String: Int] {
    var random = Random(state: seed)
    let km = who == .oneRunAWeek ? 4 : Double(random.int(4...9))
    let phone = try await invented(who, &random, km: km)
    let known = try phone.known()
    let rules = try #require(known.rulesToday, "\(who)")
    let sent = RulesInput(rules.input, daysToRace: rules.input.daysToRace)
    #expect(changed(rules.input, sent) == [], "\(who)")
    let maker = WorkoutMaker(known, known.decide())
    var found: [String: Int] = [:]
    for _ in 0..<12 {
        let asked = (0..<random.pick([5, 12, 19])).map { ahead in
            let workouts = random.chance(35) ? [] : somePlan(&random, km: km)
            return AskedDay(day: today.adding(days: ahead), workouts: workouts.map(maker.spelledOut))
        }
        let words = try RustWeekCheck().words(for: asked, known)
        // A race has no word, and the app says so itself (`SuggestionFlow`).
        let isRace = { (day: LocalDate) in known.race?.day == day && words[day] == nil }
        #expect(asked.allSatisfy { words[$0.day] != nil || isRace($0.day) }, "\(who)")
        var done: [(day: LocalDate, workouts: [Core::Workout])] = []
        for one in asked {
            let workouts = one.workouts!.compactMap(maker.whole)
            try #require(workouts.count == one.workouts!.count)
            switch words[one.day] {
            case .fits:
                found["fits", default: 0] += workouts.isEmpty ? 0 : 1
                // Also if nobody answers anything about a sore spot until then.
                for hurts in [false, nil] {
                    let forbidden = forbidden(
                        workouts, on: one.day, rules, known, after: done, asked, maker, hurts: hurts)
                    #expect(forbidden == nil, "\(who) \(seed): \(one.day) \(forbidden ?? "")")
                }
            case .fitsBut(let why):
                found["fits but", default: 0] += 1
                #expect(!why.isEmpty, "\(who) \(seed): \(one.day)")
            case .notPossible: found["not possible", default: 0] += 1
            case nil where isRace(one.day): continue
            case .madeSmaller, nil: Issue.record("no such word yet")
            }
            if case .notPossible = words[one.day] { continue }
            done.append((one.day, workouts))
        }
    }
    return found
}

private func invented(_ who: Who, _ random: inout Random, km: Double) async throws -> Phone {
    if who == .oneRunAWeek { return try await .oneRunAWeek(withThisMonday: random.chance(70)) }
    let isLate = who == .afterBreak
    let source = SomeHealth(
        &random, days: random.int(40...85), daysOff: isLate ? random.int(9...35) : 0, km: km)
    let (minutes, runs) = (random.int(25...50), random.int(0...2))
    let phone = try await Phone(source) { week in
        switch who {
        case .relaxed: week.level = .relaxed
        case .aggressive: week.level = .aggressive
        case .littleTime: week.minutes = [minutes, minutes, 0, minutes, minutes, 60, 60]
        default: week.minutes = .init(repeating: 120, count: 7)
        }
        week.allowsTwoWorkouts = true
        week.daysAWeek = 6
        if runs == 0 { (week.mix.long, week.mix.quality, week.mix.easy) = (0, 0, 1) }
    }
    try phone.say(.fine)
    func sore(_ area: BodyArea, for days: Int) throws -> RecordID {
        let spot = try phone.openSpot(area, daysAgo: days)
        for ago in (0..<days).reversed() where !random.chance(10) {
            try phone.morning(spot, pain: random.int(0...3), daysAgo: ago)
        }
        return spot
    }
    switch who {
    case .healthy, .relaxed, .aggressive, .afterBreak, .littleTime, .oneRunAWeek: break
    case .knee: try phone.openSpot(random.pick([.knee, .calf, .hip, .lowerBack, .shoulder]))
    case .kneeForWeeks:
        _ = try sore(random.pick([.knee, .calf, .backOfHeel, .shoulder]), for: random.int(8...25))
    case .shin: _ = try sore(.shin, for: random.int(3...25))
    case .seenByPhysio:
        let spot = try sore(.knee, for: random.int(5...15))
        let most = Double(random.int(3...5))
        try phone.store.write(now: now) {
            _ = try $0.saveVisit(
                .init(
                    issueID: spot, date: Day(today), seenBy: .physio, result: .okWithLimits,
                    limits: .init(longestKm: most, runsPerWeek: 2), painAtVisit: 1))
        }
    case .ill: try phone.say(.ill, daysAgo: random.int(0...5))
    case .justWell:
        try phone.say(.ill, daysAgo: random.int(2...6))
        try phone.store.write(now: now) {
            try $0.takeBack(try $0.reader.openReports(), because: .passed, undoMinutes: 10, today: Day(today))
        }
        try phone.say(.fine)
    case .raceSoon:
        let race = RaceGoal(
            km: random.pick([5, 10, 21.1]), day: today.adding(days: random.int(3...18)), setOn: today)
        try phone.store.write(now: now) { try $0.setRace(race) }
    }
    return phone
}

private func somePlan(_ random: inout Random, km: Double) -> [Proposal.Workout] {
    func length(_ tenths: ClosedRange<Int>) -> Proposal.Length {
        .init(meters: Int(km * 100) * random.int(tenths))
    }
    func minutes(_ range: ClosedRange<Int>) -> Proposal.Length { .init(seconds: random.int(range) * 60) }
    let lift = Proposal.Workout(.lift)
    switch random.int(1...10) {
    case 1...4: return [.init(.runEasy, length: length(3...11))]
    case 5: return [.init(.runLong, length: length(8...16))]
    case 6: return [.init(.runQuality, session: .threshold)]
    case 7: return [lift]
    case 8: return [.init(.ride, length: minutes(20...60))]
    case 9: return [.init(.walk, length: minutes(20...60))]
    default: return [lift, .init(.runEasy, length: length(3...8))]
    }
}

// MARK: One run a week

/// They wanted one run a week, so the start with walking breaks counted weeks with one. In a week with two it asks for two,
/// and no week had that yet. What was done this week is one of the two.
@Test func aSecondRunInTheWeekOfSomebodyWhoWantsOneNeedsWalkingBreaks() async throws {
    func friday(_ phone: Phone, thursday: [Proposal.Workout]? = []) throws -> DayWord? {
        let run = Proposal.Workout(.runEasy, length: .init(meters: 3_000))
        let days = (0..<5).map { ahead in
            AskedDay(
                day: today.adding(days: ahead), workouts: ahead == 2 ? [run] : ahead == 1 ? thursday : [])
        }
        return try RustWeekCheck().words(for: days, phone.known())[today.adding(days: 2)]
    }
    func needsBreaks(_ word: DayWord?) -> Bool {
        if case .notPossible(let why) = word { why.contains { $0.rule == .backFromBreak } } else { false }
    }
    let (second, first) = (try await Phone.oneRunAWeek(), try await Phone.oneRunAWeek(withThisMonday: false))
    #expect(try needsBreaks(friday(second)) && !needsBreaks(friday(first)))
    // Nobody knows what Thursday has, or what Monday and Tuesday had.
    #expect(try needsBreaks(friday(first, thursday: nil)))
    let rules = try #require(try first.known().rulesToday)
    var input = rules.input
    input.log.through = today.adding(days: -3)
    let late = RulesToday(
        input: input, config: rules.config, freeDays: rules.freeDays, daysOff: rules.daysOff,
        maxTrainDays: rules.maxTrainDays)
    #expect(rules.runsThisWeek == 0 && late.runsThisWeek == 2)

    // What the app itself has on that morning, if Friday's run was taken all the same.
    try second.suggest([2: #"{"kind": "run_easy", "meters": 3000}"#])
    let flow = SuggestionFlow(second.store, second.file, in: zone, check: AllFits())
    let shown = try #require(try flow.look(second.known(at: later(2))))
    #expect(try flow.use(shown, now: later(3)) == .used)
    try await second.read(SomeHealth(mondaysWithThisOne: true), at: later(2 * 86_400))
    #expect(try second.known(at: later(2 * 86_400 + 1)).decide().pick.run?.isRunWalk == true)
}

/// As if nothing were ever against it, to see what the app does by itself.
private struct AllFits: SuggestionCheck {
    func words(for days: [AskedDay], _ known: Known) -> [LocalDate: DayWord] {
        .init(uniqueKeysWithValues: days.map { ($0.day, .fits) })
    }
}

// MARK: The morning

/// What the app's own rules have against it on that morning, with the days before done as planned.
///
/// - Parameter hurts: What every morning until then says. `nil` if nobody says anything.
private func forbidden(
    _ workouts: [Core::Workout], on day: LocalDate, _ rules: RulesToday, _ known: Known,
    after done: [(day: LocalDate, workouts: [Core::Workout])], _ asked: [AskedDay], _ maker: WorkoutMaker,
    hurts: Bool?
) -> String? {
    var (input, config) = (rules.input, rules.config)
    for (day, workouts) in done { input.log.add(workouts, on: day, config.training) }
    // Health was read that morning.
    input.log.through = max(input.log.through, day)
    input.day = day
    input.plannedKm = workouts.reduce(0) { $0 + ($1.run?.km ?? 0) }
    input.plannedLoad = workouts.reduce(0) {
        $0 + $1.load(config.training, usualSets: input.log.usualLiftSets)
    }
    input.minutesAvailable = rules.freeDays.first { $0.weekday == day.weekday }?.minutes
    // A lift takes the time that is left (`WorkoutRoom`).
    let others = workouts.filter { $0.kind != .lift }.reduce(0) { $0 + ($1.minutes ?? 0) }
    let left = input.minutesAvailable.map { $0 - others } ?? .max
    let workouts = workouts.map { workout in
        var workout = workout
        if workout.kind == .lift { workout.minutes = workout.minutes.map { min($0, left) } }
        return workout
    }
    input.minutesNeeded = workouts.reduce(0) { $0 + ($1.minutes ?? 0) }
    input.daysToRace = known.race.map { $0.day.days(since: day) }.flatMap { $0 >= 0 ? $0 : nil }
    if day > today {
        // How a day feels is asked on the day, and it is asked again then.
        (input.recovery, input.isDone) = (nil, false)
        input.wellbeing.days.append(WellbeingDay(day: day, feel: FeelAnswer(.fine, at: now)))
    }
    if hurts == false {
        input.pain = input.pain.map { record in
            var record = record
            let days = stride(from: 0, through: day.days(since: today), by: 1).map { today.adding(days: $0) }
            record.add(
                checkIns: days.filter { day in
                    day > record.issue.openedOn && !record.checkIns.contains { $0.day == day }
                }.map { day in
                    let ran = input.log[day.adding(days: -1)]?.runs ?? 0 > 0
                    return PainCheckIn(
                        issueID: record.issue.id, day: day, moment: .morning,
                        session: ran ? PainSession(day: day.adding(days: -1), kind: .run) : nil,
                        during: ran ? PainLevel(0, at: now) : nil, thisMorning: PainLevel(0, at: now),
                        signsAnswered: true)
                }, visits: [])
            return record
        }
    }
    let week = (0..<7).map { day.weekStart.adding(days: $0) }
    let runs = asked.filter { week.contains($0.day) && $0.day >= day }.flatMap { $0.workouts ?? [] }
        .compactMap(maker.whole).compactMap(\.run?.km)
    let before = input.log.days.filter { week.contains($0.day) && $0.day < day }
    // Only a week with one run is the week of somebody who wants one (`HeldWeek`).
    if runs.count + before.reduce(0, { $0 + $1.runs }) != 1 { config.plan.isMixGuessed = true }
    var daily = DailyRules(input, config: config)
    // A joint's share is of the whole week, and of the usual one before it was sore if that has two runs at most.
    let usual = input.pain.compactMap(\.issue.before.usualWeekKm).min()
    daily.setWeek(
        km: runs.reduce(0, +) + before.reduce(0) { $0 + $1.runKm },
        least: runs.count + before.reduce(0) { $0 + $1.runs } <= 2 ? usual ?? 0 : 0)
    for workout in workouts {
        var workout = workout
        // The app says to skip hills wherever a limit does.
        workout.run?.noHills = true
        if !daily.limits.allows(workout) {
            let rules = daily.fired.filter { !$0.limits.allows(workout) }.map(\.rule)
            return "\(workout.kind) \(workout.run?.km ?? 0) km against \(rules)"
        }
    }
    return nil
}

extension DayLog {
    /// As Health would have it that evening.
    fileprivate mutating func add(_ workouts: [Core::Workout], on day: LocalDate, _ config: TrainingConfig) {
        for (number, it) in workouts.enumerated() {
            let (id, minutes) = ("\(day) \(number)", Double(it.minutes ?? 45))
            switch it.kind {
            case .lift: add(lifts: [Lift(id: id, day: day, minutes: minutes, legs: .unknown)], config: config)
            case .ride:
                add(rides: [Ride(id: id, day: day, minutes: minutes, isPlanned: true)], config: config)
            case .walk:
                add(walks: [Walk(id: id, day: day, minutes: minutes, isPlanned: true)], config: config)
            case .easy, .long, .quality, .race:
                let run = Run(
                    id: id, day: day, start: now, minutes: minutes, km: it.run?.km ?? 0,
                    kind: it.kind.runKind,
                    effort: Effort(it.kind == .quality ? 7 : 3))
                add(runs: [run], config: config)
            case .rest: break
            }
        }
    }
}
