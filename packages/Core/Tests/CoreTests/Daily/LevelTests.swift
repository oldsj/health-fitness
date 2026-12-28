import Foundation
import Testing
import Vectors

@testable import Core

/// Everything that a pick lets the user do today without asking for something else.
private func workouts(_ pick: Recommendation) -> [(workout: Workout, isOptional: Bool)] {
    [(pick.pick, false)] + (pick.second.map { [($0.workout, false)] } ?? [])
        + (pick.optional.map { [($0, true)] } ?? [])
}

/// The rules that don't depend on what the plan has for today: those of the body, the distance cap, a break, a race
/// and rest.
private let fixedRules: Set<RuleID> = [
    .emergency, .ill, .stop, .gettingWorse, .afterRace, .restDue, .painLimits, .distanceCap, .backFromBreak,
    .raceWeek, .oldData, .spacing,
]

/// The same random day on Normal and on another level.
private struct TwoLevels {
    let level: TrainingLevel
    let normal: RandomDay
    let before: Recommendation
    let after: Recommendation
    let onLevel: Config
    let place: Comment

    init(_ level: TrainingLevel, _ day: RandomDay, _ place: Comment) {
        self.level = level
        self.place = place
        normal = day
        before = normal.decide()
        var other = normal
        other.person.config.plan.level = level
        after = other.decide()
        onLevel = other.person.config
    }

    /// The rules themselves, for the same day with nothing planned.
    func rules(_ level: TrainingLevel, hasNewSoreSpot: Bool) -> Limits {
        var log = normal.derived.log
        log.through = max(log.through, normal.today.day)
        var input = DailyInput(
            day: normal.today.day, log: log, wellbeing: normal.derived.wellbeing, pain: normal.derived.pain,
            hasNewSoreSpot: hasNewSoreSpot, plannedKm: 0)
        input.wellbeing.days += normal.today.wellbeing
        input.recovery = before.facts.recovery
        var config = normal.person.config
        config.plan.level = level
        return DailyRules(input, config: config).limits
    }

    /// Everything that the level lets the user do without asking for something else, against every rule of Normal
    /// that isn't about its own plan for today.
    func expectInsideNormal() {
        let firm = Limits.strictest(before.rulesFired.filter { fixedRules.contains($0.rule) }.map(\.limits))
        for (workout, isOptional) in workouts(after) {
            #expect(firm.allows(workout, isOptional: isOptional), place)
            #expect(after.limits.allows(workout, isOptional: isOptional) || after.isDone, place)
            if workout.kind != .race, let km = workout.run?.km, let cap = before.facts.running?.capKm {
                #expect(km <= cap + 1e-6, place)
            }
        }
    }

    /// The score made today easier than on Normal.
    var isFromScore: Bool {
        after.rulesFired.contains { fired in
            fired.reasons.contains { if case .recoveryForLevel = $0 { true } else { false } }
        }
    }

    /// A level never makes more lifts, or other ones. Fewer only when the score made today easier. Once today is done
    /// after a missed day, the days ahead come from that morning's plan, and each level had its own.
    func expectSameLifts() {
        func lifts(_ pick: Recommendation) -> Int {
            pick.week.days.flatMap { day in day.done + day.workouts.map(\.kind) }.count { $0 == .lift }
        }
        guard !isFromScore, !after.isDone else {
            let most = max(lifts(before), normal.person.config.plan.mix.lift)
            #expect(lifts(after) <= most, place)
            return
        }
        #expect(lifts(after) == lifts(before), place)
        if before.pick.lift != nil, after.pick.lift != nil { #expect(after.pick == before.pick, place) }
    }

    /// A usual rest day that opened, or something that Normal doesn't offer. `nil` if there is nothing.
    var extra: String? {
        let isOpened =
            after.pick.kind.isTraining && before.pick.kind == .rest && !after.isDone
            && normal.person.config.plan.freeDay(normal.today.day) == nil
        if isOpened { return "opened" }
        return after.optional == before.optional ? nil : after.optional.map { "offered \($0.kind)" }
    }

    /// A ride or run on top keeps to the step of the week, to what 7 days may come to against the usual ones, and to
    /// the load of the level. Where one of these isn't known, there is none. Adds up what the days hold by itself.
    func expectOfferFits() {
        guard !isFromScore, level == .relaxed || extra != nil else { return }
        let config = normal.person.config.training
        let today = normal.today
        var log = normal.derived.log
        log.add(runs: today.runs, lifts: today.lifts, rides: today.rides, config: config)
        let through = max(log.through, today.trainingThrough ?? log.through)
        let monday = today.day.weekStart
        func days(_ first: LocalDate, _ last: LocalDate) -> [TrainingDay] {
            log.days.filter { first <= $0.day && $0.day <= last }
        }
        func load(_ days: [TrainingDay]) -> Double { days.reduce(0) { $0 + ($1.load ?? $1.leastLoad ?? 0) } }
        let week = days(monday, today.day)
        let ahead = after.week.days.flatMap { $0.workouts }
        let now = after.isDone ? [] : after.week.days.first { $0.day == today.day }?.workouts ?? []

        // On Aggressive the ride that the user likes on days off can be just that of Normal.
        let offer = after.optional.flatMap { level == .relaxed || $0 != before.optional ? $0 : nil }
        // Nothing at all once 7 days are much more than usual with what today has in it: no rest day opens for that,
        // and not even a walk is offered.
        let seven = days(today.day.adding(days: -6), today.day)
        let usual = days(today.day.adding(days: -27), today.day.adding(days: -7))
        let isUsualKnown = !usual.contains { $0.load == nil } && load(usual) / 3 >= config.loadMinUsual
        let sevenLoad = load(seven) + now.reduce(0) { $0 + $1.load(config, usualSets: log.usualLiftSets) }
        if level == .aggressive, isUsualKnown {
            #expect(
                sevenLoad + (offer?.load(config, usualSets: nil) ?? 0) <= config.acwrHigh * load(usual) / 3
                    + 1e-6, place)
        }
        // What nobody knows of these days could be the most of them, and `sevenLoad` has only the rest of it.
        if extra == "opened" {
            let yesterday = today.day.adding(days: -1)
            #expect(isUsualKnown, place)
            #expect(through >= yesterday && !seven.contains { $0.day <= yesterday && $0.load == nil }, place)
        }
        guard let offer, offer.kind != .walk else { return }

        let last = days(monday.adding(days: -21), monday.adding(days: -1))
        if log.isKnown(monday.adding(days: -21)), !last.contains(where: { $0.load == nil }),
            load(last) / 3 >= config.loadMinUsual
        {
            let most = (level == .relaxed ? 1 : 1.2) * load(last) / 3
            let all =
                load(week) + ahead.reduce(0) { $0 + $1.load(config, usualSets: log.usualLiftSets) }
                + offer.load(config, usualSets: nil)
            #expect(all <= most + 1e-6, place)
            #expect(through >= today.day && !week.contains { $0.load == nil }, place)
        } else {
            // Nobody knows what is usual, so Aggressive adds nothing.
            #expect(level == .relaxed, place)
        }
        guard level == .aggressive, offer.kind.isRun, let km = offer.run?.km else { return }
        #expect(!seven.contains { $0.hasUnknownKm == true }, place)
        func runKm(_ workouts: [Workout]) -> Double { workouts.reduce(0) { $0 + ($1.run?.km ?? 0) } }
        let step = Decision(normal.derived, today, onLevel).planner.lengths.mostWeekKm
        #expect(week.reduce(0) { $0 + $1.runKm } + runKm(ahead) + km <= step + 1e-6, place)
        let usualKm = usual.reduce(0) { $0 + $1.runKm } / 3
        if usualKm >= config.acwrMinUsualKm {
            #expect(
                seven.reduce(0) { $0 + $1.runKm } + runKm(now) + km <= config.acwrHigh * usualKm + 1e-6, place
            )
        }
    }

    /// Without a full score only the words may differ. With one it takes a good score, and nothing that asks for care.
    func expectScoreDecides() {
        let score = after.facts.recovery?.score
        let isFull = score.map { !$0.isPartial && !$0.isProvisional } ?? false
        if !isFull {
            var same = after
            same.reason = before.reason
            #expect(same == before, place)
        }
        guard extra != nil, !isFromScore else { return }
        #expect(isFull && score?.band == .ready, place)
        #expect(before.pain.allSatisfy { $0.state < .watch }, place)
        #expect(![.tired, .ill].contains(normal.today.wellbeing[0].feel?.feel), place)
    }
}

/// What takes away everything that a good score gave: one missing half of it, too few nights, or anything that asks
/// for care.
private enum Doubt: CaseIterable {
    case noHeartRate, noHRV, noNight, fewNights, noRecovery
    case tired, ill, newSoreSpot, soreSpot

    var isAboutScore: Bool { [.noHeartRate, .noHRV, .noNight, .fewNights, .noRecovery].contains(self) }

    func put(in day: RandomDay) -> RandomDay {
        var day = day
        let night = day.today.lastNight!
        switch self {
        case .noHeartRate:
            day.today.lastNight = NightValues(
                day: night.day, hoursAsleep: night.hoursAsleep, rmssd: night.rmssd, sdnn: nil,
                sleepingHeartRate: nil)
        case .noHRV:
            day.today.lastNight = NightValues(
                day: night.day, hoursAsleep: night.hoursAsleep, rmssd: nil, sdnn: nil,
                sleepingHeartRate: night.sleepingHeartRate)
        case .noNight: day.today.lastNight = nil
        case .fewNights: day.derived.recovery = RandomDay.recovery(nights: 20)
        case .noRecovery: day.derived.recovery = nil
        case .tired: day.today.wellbeing[0].feel?.feel = .tired
        case .ill: day.today.wellbeing[0].feel?.feel = .ill
        case .newSoreSpot: day.today.hasNewSoreSpot = true
        case .soreSpot:
            // Opened yesterday, and nothing has been said of it since.
            let today = day.today.day
            let opened = today.adding(days: -1)
            let issue = PainIssue(
                id: "issue", area: .knee, openedOn: opened, signs: [:], tissueAnswer: .yes,
                before: day.derived.log.runningBefore(opened, config: TrainingConfig()))
            day.person.history.pain = [PainRecord(issue: issue)]
            let recovery = day.derived.recovery
            day.derived = derive(day.person.history, config: day.person.config)
            day.derived.recovery = recovery
        }
        return day
    }
}

private enum Person: CaseIterable {
    case any
    /// The same, with nothing sore and a good night.
    case fine
    case steady

    func day(_ seed: Int) -> RandomDay {
        self == .steady ? RandomDay(steady: seed) : RandomDay(seed: seed, isFine: self == .fine)
    }
}

/// On random days, with sore spots, visits, illness, warning signs, breaks, races and nights of every kind: nothing
/// that a level gives goes past a limit of Normal.
@Test(arguments: [TrainingLevel.relaxed, .aggressive], 0..<5)
func noLevelLoosensALimit(level: TrainingLevel, part: Int) {
    var seen: [String: Int] = [:]
    let seeds = (1...100).filter { $0 % 5 == part }
    let more = level == .aggressive ? seeds.flatMap { [$0 + 100, $0 + 200, $0 + 300] } : []
    for (seed, person) in Person.allCases.flatMap({ person in seeds.map { ($0, person) } })
        + more.map({ ($0, .steady) })
    {
        let day = TwoLevels(level, person.day(seed), "\(level), seed \(seed), \(person)")
        let isNew = seed.isMultiple(of: 40)
        #expect(
            day.rules(level, hasNewSoreSpot: isNew).isAtLeastAsStrict(
                as: day.rules(.normal, hasNewSoreSpot: isNew)), day.place)
        day.expectInsideNormal()
        day.expectSameLifts()
        day.expectOfferFits()
        if level == .aggressive {
            day.expectScoreDecides()
        } else {
            #expect(day.after.second == nil, day.place)
        }
        if let extra = day.extra { seen[extra, default: 0] += 1 }
        guard person == .fine, level == .aggressive, day.extra != nil else { continue }
        for doubt in Doubt.allCases {
            let place: Comment = "seed \(seed), \(doubt)"
            let less = TwoLevels(level, doubt.put(in: day.normal), place)
            #expect(less.extra == nil, place)
            if doubt.isAboutScore { less.expectScoreDecides() }
        }
    }
    // The days that this is about are among them.
    if level == .aggressive {
        #expect(!seen.isEmpty, "part \(part)")
    }
}

/// On Relaxed the week is held at the usual load. A lift of this week that nobody knows the length of isn't one
/// without any load, so it never leaves more room for the days ahead, and often less.
@Test func anUnknownLiftLeavesNoMoreRoomOnRelaxed() {
    var less = 0
    for seed in 1...60 {
        var person = RandomDay(steady: seed, hidesSome: false).person
        person.config.plan.level = .relaxed
        let monday = person.day.weekStart
        guard let index = person.history.lifts.firstIndex(where: { $0.day >= monday && $0.day < person.day })
        else { continue }
        func ahead(minutes: Double?, sets: Int?) -> Double {
            person.history.lifts[index].minutes = minutes
            person.history.lifts[index].sets = sets
            let pick = decide(
                derive(person.history, config: person.config), person.today, config: person.config)
            return pick.week.days.flatMap(\.workouts).reduce(0) {
                $0 + $1.load(person.config.training, usualSets: nil)
            }
        }
        let (unknown, nothing) = (ahead(minutes: nil, sets: nil), ahead(minutes: 60, sets: 0))
        #expect(unknown <= nothing + 1e-6, "seed \(seed)")
        if unknown < nothing - 1 { less += 1 }
    }
    #expect(less > 0)
}

// MARK: The example weeks

private let weeks: WeekStory.File = try! {
    let folder = URL(filePath: #filePath).deletingLastPathComponent()
    return try .read(Data(contentsOf: folder.appending(path: "../../../../../vectors/weeks.json")))
}()

/// "One week at each level" of `docs/recommendation.md`: the same mornings, from `vectors/weeks.json`.
@Test(arguments: weeks.weeks.map(\.id))
func exampleWeek(id: String) throws {
    let story = try #require(weeks.weeks.first { $0.id == id })
    let lived = try story.live(in: weeks)
    for (day, pick) in zip(story.days, lived.picks) {
        let place = Comment(rawValue: "\(id), \(pick.day): \(pick.reason.text)")
        #expect(pick.pick.kind == day.pick, place)
        #expect(pick.pick.isLight == (day.light ?? false) || day.pick != .lift, place)
        #expect(pick.pick.lift?.mostSets == day.sets, place)
        #expect(pick.optional?.kind == day.offer, place)
        if let reason = day.reason { #expect(pick.reason.text == reason) }
    }
    #expect(lived.load == story.load)
    let (log, monday) = (derive(lived.before, config: Config()).log, lived.picks[0].day)
    #expect(log.usualLoad(inWeekOf: monday, config: TrainingConfig()) == weeks.usualLoad)
}

/// A change of level counts the same morning. What was done stays, and the week still comes to what the user wants in
/// it, no more.
@Test(arguments: weeks.weeks.map(\.id), [3, 6])
func levelChangesTheSameDay(id: String, weekday: Int) throws {
    let story = try #require(weeks.weeks.first { $0.id == id })
    let same = try story.live(in: weeks)
    for level in TrainingLevel.allCases {
        let changed = try story.live(in: weeks, levelOn: (weekday, level))
        for (before, after) in zip(same.picks, changed.picks) where after.day.weekday >= weekday {
            let place = Comment(rawValue: "\(id) to \(level) on \(weekday), \(after.day)")
            #expect(after.week.days.map(\.done) == before.week.days.map(\.done), place)
            let all = after.week.days.flatMap { day in day.done + day.workouts.map(\.kind) }
            for kind in [WorkoutKind.quality, .long, .easy, .lift] {
                #expect(
                    all.count { $0 == kind } <= max(after.facts.mix[kind], after.facts.done[kind] ?? 0), place
                )
            }
        }
        // The score of 31 on Wednesday is the plainest: an easy day on Normal, and rest on the two others.
        if weekday == 3 { #expect((changed.picks[2].pick.kind == .rest) == (level != .normal)) }
    }
}

/// Settings from before there were levels are Normal, and a level that this version doesn't know is an error, not
/// Normal without a word.
@Test func oldSettingsAreNormal() throws {
    let old = Data(#"{"version": 3, "plan": {"maxTrainDays": 4}}"#.utf8)
    let config = try JSONDecoder().decode(Config.self, from: old)
    #expect(config.plan.level == .normal && config.plan.liked.isEmpty && config.plan.onlyNeeded.isEmpty)
    let odd = Data(#"{"version": 3, "plan": {"level": "extreme"}}"#.utf8)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(Config.self, from: odd) }
}
