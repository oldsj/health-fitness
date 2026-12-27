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
    let place: Comment

    init(_ level: TrainingLevel, _ day: RandomDay, _ place: Comment) {
        self.level = level
        self.place = place
        normal = day
        before = normal.decide()
        var other = normal
        other.person.config.plan.level = level
        after = other.decide()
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

/// On random days, with sore spots, visits, illness, warning signs, breaks, races and nights of every kind: nothing
/// that a level gives goes past a limit of Normal.
@Test(arguments: [TrainingLevel.relaxed, .aggressive], 0..<5)
func noLevelLoosensALimit(level: TrainingLevel, part: Int) {
    var seen: [String: Int] = [:]
    let seeds = (1...100).filter { $0 % 5 == part }
    for (seed, isFine) in seeds.map({ ($0, false) })
        + seeds.prefix(level == .aggressive ? 20 : 8).map({ ($0, true) })
    {
        let day = TwoLevels(
            level, RandomDay(seed: seed, isFine: isFine), "\(level), seed \(seed)\(isFine ? ", fine" : "")")
        let isNew = seed.isMultiple(of: 40)
        #expect(
            day.rules(level, hasNewSoreSpot: isNew).isAtLeastAsStrict(
                as: day.rules(.normal, hasNewSoreSpot: isNew)), day.place)
        day.expectInsideNormal()
        day.expectSameLifts()
        if level == .aggressive {
            day.expectScoreDecides()
        } else {
            #expect(day.after.second == nil, day.place)
        }
        if let extra = day.extra { seen[extra, default: 0] += 1 }
        guard isFine, level == .aggressive, day.extra != nil else { continue }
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
