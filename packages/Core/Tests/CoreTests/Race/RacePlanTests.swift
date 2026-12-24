import Foundation
import Testing

@testable import Core

/// A Monday.
private let monday = LocalDate("2026-03-02")!

/// Ten steady weeks of two easy runs and a long one on Sunday, up to the day before `day`.
private func runner(_ weekKm: Double, _ longKm: Double, through day: LocalDate = monday) -> History {
    var history = History(from: monday.adding(days: -80), through: day, timeZone: "UTC")
    for week in 1...10 {
        let start = monday.adding(days: -7 * week)
        let easy = (weekKm - longKm) / 2
        for (offset, km, kind) in [(1, easy, RunKind.easy), (3, easy, .easy), (6, longKm, .long)] {
            history.runs.append(run(start.adding(days: offset), km, kind))
        }
    }
    return history
}

private func run(_ day: LocalDate, _ km: Double, _ kind: RunKind) -> Run {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        .addingTimeInterval(Double(day.days(since: monday)) * 86_400)
    return Run(
        id: "\(kind)-\(day.year)-\(day.month)-\(day.day)", day: day, start: start, minutes: km * 7, km: km,
        kind: kind)
}

/// On the Sunday of the last of `weeks`, this one included.
private func race(_ km: Double, weeks: Int, target: Int? = nil) -> RaceGoal {
    RaceGoal(km: km, day: monday.adding(days: 7 * weeks - 1), targetSeconds: target, setOn: monday)
}

private let half = 21.0975
private let marathon = 42.195

/// "15.5/6.6 17.1/7.2 …", as in the docs.
private func text(_ weeks: some Sequence<RaceWeek>) -> [String] {
    weeks.map { week in
        [week.weekKm, week.longKm].map { String(format: "%.1f", $0) }.joined(separator: "/")
            + (week.phase == .cutback ? "C" : "")
    }
}

@Suite struct RacePlans {
    struct Row: Sendable {
        var weekKm: Double
        var longKm: Double
        /// Build weeks to least and good: 10K, half and marathon, each to finish and with a target.
        var weeks: [[Int]]
    }

    static let table: [Row] = [
        Row(weekKm: 14, longKm: 6, weeks: [[3, 6], [7, 12], [14, 16], [16, 18], [20, 23], [23, 24]]),
        Row(weekKm: 20, longKm: 8, weeks: [[0, 2], [3, 8], [8, 11], [11, 14], [16, 18], [18, 19]]),
        Row(weekKm: 24, longKm: 10, weeks: [[0, 0], [0, 4], [6, 8], [8, 10], [12, 15], [15, 16]]),
        Row(weekKm: 30, longKm: 12, weeks: [[0, 0], [0, 2], [3, 6], [6, 7], [10, 12], [12, 14]]),
    ]

    /// "Is there enough time?" in `docs/recommendation.md`.
    @Test(arguments: table)
    func buildWeeks(row: Row) {
        let history = runner(row.weekKm, row.longKm)
        let goals: [RaceGoal] = [10.0, half, marathon].flatMap { km in
            [race(km, weeks: 30), race(km, weeks: 30, target: 3000)]
        }
        for (goal, weeks) in zip(goals, row.weeks) {
            let plan = racePlan(for: goal, history, config: Config())
            let tapers = Config().race.taper(km: goal.km).count
            let found = [plan.weeksForLeast, plan.weeksForGood].map { ($0 ?? 99) - tapers }
            #expect(found == weeks, "\(row.weekKm)/\(row.longKm) to \(goal)")
        }
    }

    @Test func tooLittleTime() {
        // Example 9: half in 8 weeks.
        let history = runner(14, 6)
        let goal = race(half, weeks: 8)
        let plan = racePlan(for: goal, history, config: Config())
        #expect(plan.verdict == .tooTight)
        #expect(
            text(plan.weeks.prefix(6)) == [
                "15.5/6.6", "17.1/7.2", "18.8/7.9", "14.1/5.5C", "20.6/8.6", "22.7/9.4",
            ])
        #expect(plan.weeks.map(\.phase).suffix(2) == [.taper, .race])
        #expect(plan.weeksForLeast == 16)
        #expect(plan.weeksForGood == 18)
        #expect(racePlan(for: race(10, weeks: 8), history, config: Config()).verdict == .onTrack)

        var accepted = goal
        accepted.riskAccepted = true
        let best = racePlan(for: accepted, history, config: Config())
        #expect(best.verdict == .tooTight && best.isBestEffort)
        #expect(
            text(best.weeks) == [
                "15.5/7.2", "17.1/8.6", "18.8/10.3", "14.1/7.2C", "20.6/12.3", "22.7/13.6", "15.9/9.5",
                "10.2/0.0",
            ])
        #expect(best.walkBreaks == .init(run: 2, walk: 1))
        #expect(best.weeks.allSatisfy { $0.mix.quality == 0 && $0.mix.lift == 2 })
        #expect(best.weeks.dropLast().allSatisfy { $0.mix.runs == 3 })
    }

    @Test func justFinishOrATargetTime() {
        // The table under "Just finish vs. target time": half in 14 weeks.
        let history = runner(24, 10)
        let finish = racePlan(for: race(half, weeks: 14), history, config: Config()).weeks
        #expect(
            text(finish.prefix(12)) == [
                "26.4/11.0", "29.0/12.1", "31.9/13.3", "24.0/9.3C", "32.0/14.6", "32.0/16.0", "32.0/17.6",
                "24.0/12.3C", "32.0/18.0", "32.0/18.0", "32.0/18.0", "32.0/18.0",
            ])
        #expect(finish.map(\.mix.quality) == [0, 0, 0, 0, 1, 1, 1, 0, 1, 1, 1, 1, 1, 1])
        let target = racePlan(for: race(half, weeks: 14, target: 7000), history, config: Config()).weeks
        #expect(
            text(target.prefix(12)) == [
                "26.4/11.0", "29.0/12.1", "31.9/13.3", "24.0/9.3C", "35.1/14.6", "38.7/16.0", "42.5/17.6",
                "31.9/12.3C", "45.0/19.3", "45.0/21.0", "45.0/21.0", "45.0/21.0",
            ])
        #expect(target.allSatisfy { $0.mix.quality == 1 })
    }

    @Test func aStrainInTheForecast() {
        // Example 11: half in 12 weeks, hamstring on Monday's run, today is Thursday.
        let thursday = monday.adding(days: 3)
        var history = runner(28, 12, through: thursday)
        let goal = race(half, weeks: 12)
        #expect(racePlan(for: goal, history, config: Config()).verdict == .onTrack)

        history.runs.append(run(monday, 4, .easy))
        let log = DayLog(history, TrainingConfig())
        let issue = PainIssue(
            id: "hamstring", area: .backOfThigh, openedOn: thursday, signs: [:], tissueAnswer: .notSure,
            strainedOn: monday, before: log.runningBefore(thursday))
        history.pain = [PainRecord(issue: issue)]
        let plan = racePlan(for: goal, history, config: Config())
        #expect(plan.verdict == .tooTight && plan.reached.longKm == 13.2)
        #expect(plan.heldBackBy == [.backOfThigh])
        #expect(plan.weeks.prefix(2).allSatisfy { $0.weekKm == 0 })
        #expect(plan.weeks[2].longKm == 6)

        let later = racePlan(for: race(half, weeks: 15), history, config: Config())
        #expect(later.verdict == .thin && later.reached.longKm == 15.9)
    }

    @Test func aFirst5KWithoutEverHavingRun() {
        // Example 15.
        var config = Config()
        config.plan.mix = .getMoving
        let history = History(from: monday.adding(days: -89), through: monday, timeZone: "UTC")
        let plan = racePlan(for: race(5, weeks: 12), history, config: config)
        #expect(plan.verdict == .thin && plan.withAnotherRun == nil)
        var soon = race(5, weeks: 4)
        soon.riskAccepted = true
        #expect(racePlan(for: soon, history, config: config).walkBreaks == .init(run: 1, walk: 1))
        #expect(
            text(plan.weeks.dropFirst(4).prefix(7)) == [
                "6.0/3.0", "6.6/3.3", "7.2/3.6", "5.4/2.5C", "7.8/3.9", "8.4/4.2", "9.2/4.6",
            ])
        #expect(plan.weeks.allSatisfy { $0.mix.lift == 2 && $0.mix.walk == 1 && $0.mix.long == 0 })
    }

    @Test func waysOnWhenItIsTooTight() throws {
        let history = runner(14, 6)
        let goal = race(half, weeks: 8, target: 7000)
        let plan = racePlan(for: goal, history, config: Config())
        #expect(plan.offers.map(\.kind) == [.shorterRace, .laterDate, .laterDate, .goAhead])
        #expect(plan.offers.map(\.verdict) == [.onTrack, .onTrack, .thin, .tooTight])
        // Each says what it would come to if it were the goal.
        for offer in plan.offers {
            let taken = racePlan(for: offer.goal, history, config: Config())
            #expect(taken.verdict == offer.verdict && taken.reached.longKm == offer.longestKm)
        }
        #expect(plan.offers[0].goal.km == 10 && plan.offers[0].goal.day == goal.day)
        #expect(plan.advice == [.tooFar(ratio: half / 9.4)])
        #expect(plan.warning(in: .km)?.contains("about 9.4 km. The race is more than twice that.") == true)
        // The target alone is what makes it too tight.
        let finish = racePlan(for: race(half, weeks: 16, target: 7000), history, config: Config())
        #expect(finish.verdict == .tooTight && finish.offers.contains { $0.kind == .justFinish })
        #expect(racePlan(for: race(10, weeks: 8), history, config: Config()).offers.isEmpty)
    }

    @Test func expectedTime() throws {
        var history = runner(24, 10)
        #expect(racePlan(for: race(10, weeks: 11), history, config: Config()).prediction == nil)
        history.results = [
            BestResult(day: monday.adding(days: -83), km: 5, seconds: 1500),
            BestResult(day: monday.adding(days: -84), km: 5, seconds: 1200),
        ]
        // 1500 × 2^1.06 = 3127.4, and 3% less after 10 build weeks.
        let plan = racePlan(for: race(10, weeks: 11, target: 3030), history, config: Config())
        #expect(plan.prediction?.seconds == 3034 && plan.prediction?.isStretch == true)
        let effort = BestResult(day: monday, km: half, seconds: 6000)
        // Twice the distance at ^1.12, and back again.
        #expect(abs(effort.seconds(over: marathon) - 6000 * 2.1735) < 1)
        #expect(
            abs(
                BestResult(day: monday, km: marathon, seconds: effort.seconds(over: marathon))
                    .seconds(over: half) - 6000) < 0.01)
    }

    /// Every table row of "What a race adds", for mixes from nothing to full.
    @Test func whatARaceAdds() {
        func check(_ own: Mix, _ km: Double, _ target: Int?, _ expected: Mix) {
            #expect(race(km, weeks: 9, target: target).raceMix(own) == expected, "\(own) for \(km)")
        }
        check(.getMoving, 5, nil, Mix(easy: 2, lift: 2, walk: 1))
        check(.getMoving, 5, 1500, Mix(quality: 1, easy: 1, lift: 2, walk: 1))
        check(.strength, half, nil, Mix(long: 1, easy: 2, lift: 3))
        check(.bothWithRides, 10, 3000, Mix(long: 1, quality: 1, easy: 1, lift: 2))
        check(.bothWithRuns, half, nil, Mix(long: 1, easy: 2, lift: 2))
        check(.running, half, 7000, .running)
        check(.running, 5, nil, .running)
        check(Mix(easy: 5, lift: 1), 10, 3000, Mix(long: 1, quality: 1, easy: 3, lift: 1))
    }

    /// The goal is a half marathon in 7000 s.
    @Test func racePaceIsNeverMoreThanTheUserCanDo() {
        var history = runner(30, 12)
        history.race = race(half, weeks: 9, target: 7000)
        func pace(_ best: Double, _ hardRun: HardRun.Result? = nil) -> Double? {
            history.results = [BestResult(day: monday.adding(days: -9), km: half, seconds: best)]
            history.hardRuns =
                hardRun == nil
                ? []
                : [
                    HardRun(id: "a", day: monday.adding(days: -6), kind: .threshold, result: hardRun)
                ]
            return derive(history, config: Config()).race?.racePace.map { ($0 * half).rounded() }
        }
        #expect(pace(6500) == 7000 && pace(7500) == 7500)
        // Nobody can run that, so it says nothing about the goal either.
        #expect(pace(1200) == nil)
        // After a session that was too hard: 2% slower, and an early one, however late it is.
        let late = racePlan(for: history.race!, history, config: Config()).weeks[5].quality
        #expect(pace(7000, .tooHard) == 7140)
        let next = racePlan(for: history.race!, history, config: Config()).weeks[5].quality
        #expect(late == .threshold(minutes: 12) && next == .threshold(minutes: 8))
    }

    /// Lifts take two of three free days, and a run in 60 minutes doesn't get far.
    @Test func onlyRunsThatFitCount() {
        var config = Config()
        config.plan.freeDays = [2, 4, 7].map { .init(weekday: $0) }
        let few = racePlan(for: race(half, weeks: 14), runner(24, 10), config: config)
        #expect(few.verdict == .tooTight && few.runsAWeek == 1 && few.runsLeftOut == 2)
        #expect(few.weeks.dropLast().allSatisfy { $0.mix.runs == 1 && $0.mix.lift == 2 })

        config.plan.freeDays = (1...7).map { .init(weekday: $0, minutes: 60) }
        let short = racePlan(for: race(marathon, weeks: 24), runner(30, 8), config: config)
        #expect(short.verdict == .tooTight && short.reached.longKm == 8.5)

        config.plan.ridesForRuns = true
        let rides = racePlan(for: race(10, weeks: 14), runner(24, 10), config: config)
        #expect(rides.verdict == .tooTight && rides.weeks.allSatisfy { $0.weekKm == 0 })
    }

    /// 18 km every Sunday and no other run. 70% of it in the fourth week, and two weeks before a half.
    @Test(arguments: [(3, 10), (12, 2)])
    func aSingleRunIsShorterInALighterWeek(weeksAgo: Int, weeksLeft: Int) {
        var config = Config()
        config.plan.freeDays = [2, 4, 7].map { .init(weekday: $0) }
        var history = History(from: monday.adding(days: -80), through: monday, timeZone: "UTC")
        history.runs = (1...10).map { run(monday.adding(days: 6 - 7 * $0), 18, .long) }
        history.race = race(half, weeks: weeksLeft)
        history.race?.setOn = monday.adding(days: -7 * weeksAgo)
        let derived = derive(history, config: config)
        #expect(derived.race?.weeks.first.map { [$0.weekKm, $0.longKm] } == [12.6, 12.6])
        var today = Today(at: LocalMoment(day: monday, hour: 7), trainingThrough: monday)
        today.wellbeing = [WellbeingDay(day: monday, feel: FeelAnswer(.fine, at: RandomHistory.start))]
        let week = decide(derived, today, config: config).week
        #expect(week.days.compactMap(\.main.run?.km) == [12.6])
    }

    @Test func leavingOutTheLongRunCosts() {
        var goal = race(half, weeks: 14)
        #expect(racePlan(for: goal, runner(24, 10), config: Config()).verdict == .onTrack)
        goal.mix = Mix(easy: 3, lift: 2)
        // A third of the week, and no more than an hour.
        let plan = racePlan(for: goal, runner(24, 10), config: Config())
        #expect(plan.verdict == .tooTight && plan.reached == RaceLevel(longKm: 8.5, weekKm: 25.5))
    }

    @Test func aBreakInTheTaperKeepsTheTaper() {
        var goal = race(marathon, weeks: 3)
        goal.setOn = monday.adding(days: -70)
        var history = runner(50, 29)
        #expect(racePlan(for: goal, history, config: Config()).verdict == .onTrack)
        // The first of three weeks without a run: 60% of 50 and 29, and 75% of that.
        history.through = monday.adding(days: 7)
        let plan = racePlan(for: goal, history, config: Config())
        #expect(plan.verdict == .thin && text(plan.weeks.prefix(1)) == ["22.5/13.0"])
    }

    /// A marathon in 5 weeks, and no run from today on.
    @Test func theVerdictNeverGetsBetterWithoutARun() {
        var goal = race(marathon, weeks: 5)
        goal.setOn = monday.adding(days: -70)
        var history = runner(50, 29)
        let verdicts = [0, 7, 10, 13, 14, 21, 28].map { offset in
            history.through = monday.adding(days: offset)
            return racePlan(for: goal, history, config: Config()).verdict
        }
        #expect(verdicts == [.onTrack, .thin, .thin, .thin, .tooTight, .tooTight, .tooTight])
    }

    @Test func theWeekAfterABreakStaysTheSame() {
        // 10 days off, and back on Thursday. So last week was the first one back, at 75%, and this one may
        // be 20% more.
        var history = runner(24, 10)
        history.runs.removeAll { $0.day > monday.adding(days: -15) }
        history.runs += [-4, 1, 3].map { run(monday.adding(days: $0), 5, .easy) }
        for offset in 0...6 {
            history.through = monday.adding(days: offset)
            let past = history.morning(of: history.through.adding(days: 1))
            let plan = racePlan(for: race(half, weeks: 14), past, config: Config())
            #expect(text(plan.weeks.prefix(1)) == ["21.6/9.0"], "\(offset)")
        }
    }

    @Test func aRaceSoonAfterAnother() {
        // A marathon yesterday: 7 days of rest, then easy until day 21.
        var history = runner(50, 29)
        history.runs.removeAll { $0.day == monday.adding(days: -1) }
        history.runs.append(run(monday.adding(days: -1), marathon, .race))
        #expect(racePlan(for: race(10, weeks: 4), history, config: Config()).verdict == .thin)
        let weeks = racePlan(for: race(half, weeks: 10), history, config: Config()).weeks.prefix(4)
        #expect(weeks.map(\.phase) == [.recover, .recover, .recover, .build])
        #expect(text(weeks) == ["0.0/0.0", "25.5/8.5", "25.5/8.5", "27.9/9.3"])
        #expect(weeks.prefix(3).allSatisfy { $0.mix.easy == 3 && $0.mix.long + $0.mix.quality == 0 })
    }

    /// It must not raise the distance cap.
    @Test func aRaceThatNobodyNamed() {
        var history = runner(24, 10)
        history.race = race(half, weeks: 1)
        let day = history.race!.day
        var (warmUp, unnamed) = (run(day, 2, .easy), run(day, 21.3, .long))
        warmUp.id = "warm-up"
        (warmUp.kind, unnamed.kind) = (nil, nil)
        history.runs += [warmUp, unnamed]
        history.through = day.adding(days: 1)
        let log = derive(history, config: Config()).log
        #expect(log.longestKm(on: history.through) == 10 && log[day]?.raceKm == 21.3)
    }

    @Test func aHealingBoneRulesOutARaceUntilItHasClosed() {
        // 30% of this week is enough for a 5K, so only the bone rules it out.
        var history = runner(60, 20)
        let opened = monday.adding(days: -5)
        let issue = PainIssue(
            id: "foot", area: .foot, openedOn: opened, signs: [:], tissueAnswer: .no,
            before: DayLog(history, TrainingConfig()).runningBefore(opened))
        let visit = Visit(
            id: "v", issueID: "foot", date: monday.adding(days: -1), at: RandomHistory.start, seenBy: .doctor,
            painThatDay: 0, result: .ok, tissue: .boneStress, signs: [])
        history.pain = [PainRecord(issue: issue, visits: [visit])]
        history.runs.removeAll { $0.day > opened }
        let soon = racePlan(for: race(5, weeks: 2), history, config: Config())
        #expect(soon.verdict == .tooTight && soon.healingBone == .foot)
        #expect(soon.warning(in: .km) == "A healing bone rules out a race until it has closed.")
        // Nobody knows how long the bone takes, so there is no other date to offer.
        #expect(soon.offers.isEmpty)
        #expect(racePlan(for: race(5, weeks: 30), history, config: Config()).verdict == .thin)
    }

    @Test func aStopOnTheWatchPutsTheGoalOnHold() {
        var history = runner(24, 10)
        history.race = race(half, weeks: 14)
        let issue = PainIssue(
            id: "knee", area: .knee, openedOn: monday.adding(days: -1), signs: [:], tissueAnswer: .notSure,
            before: DayLog(history, TrainingConfig()).runningBefore(monday.adding(days: -1)))
        history.pain = [PainRecord(issue: issue)]
        let report = Report(at: RandomHistory.start, deviceID: "watch")
        let checkIn = PainCheckIn(
            issueID: "knee", day: monday, moment: .morning, signsAnswered: true,
            signs: [.cantBearWeight: [report]])
        var today = Today(at: LocalMoment(day: monday, hour: 7), trainingThrough: monday)
        let derived = derive(history, config: Config())
        #expect(decide(derived, today, config: Config()).goal?.verdict != .onHold)
        today.checkIns = [checkIn]
        let pick = decide(derived, today, config: Config())
        #expect(pick.goal?.verdict == .onHold && pick.pick.run == nil)
    }

    @Test func anotherRaceIsAnotherRisk() {
        var goal = race(half, weeks: 8, target: 7000)
        goal.riskAccepted = true
        let changes: [(inout RaceGoal) -> Void] = [
            { $0.km = 10 }, { $0.day = $0.day.adding(days: 7) }, { $0.targetSeconds = nil },
        ]
        for change in changes {
            var other = goal
            change(&other)
            #expect(!other.riskAccepted && other.setOn == goal.setOn)
        }
        (goal.km, goal.mix) = (half, .running)
        #expect(goal.riskAccepted)
    }

    @Test func nothingLongerThanAMarathon() {
        var history = runner(50, 29)
        history.race = race(50, weeks: 12)
        #expect(history.race?.refusal != nil && race(marathon, weeks: 12).refusal == nil)
        #expect(derive(history, config: Config()).race == nil)
    }

    struct Way: Sendable {
        var weekKm: Double
        var longKm: Double
        var km: Double
        var weeks: Int
        var isAccepted = false
        var target: Int?
        var mix = Mix.running
        /// 1 is Monday.
        var freeDays = Array(1...7)
        /// From Monday to Friday. `nil` is all the time there is.
        var minutes: Int?
    }

    static let ways: [Way] = [
        Way(weekKm: 24, longKm: 10, km: 21.0975, weeks: 14),
        Way(weekKm: 14, longKm: 6, km: 21.0975, weeks: 8, isAccepted: true),
        Way(weekKm: 20, longKm: 8, km: 10, weeks: 9),
        Way(weekKm: 30, longKm: 12, km: 42.195, weeks: 18),
        Way(weekKm: 24, longKm: 8, km: 21.0975, weeks: 10, mix: Mix(easy: 3, lift: 2)),
        Way(weekKm: 24, longKm: 10, km: 21.0975, weeks: 10, freeDays: [2, 4, 7]),
        // One long run and one quality run a week, which is as long as its session.
        Way(weekKm: 24, longKm: 10, km: 21.0975, weeks: 10, target: 7000, freeDays: [1, 3, 5]),
        // The race's own sessions take longer than that.
        Way(weekKm: 24, longKm: 10, km: 21.0975, weeks: 10, target: 7000, minutes: 45),
        // The easy and quality runs can't grow, so neither can the long run.
        Way(weekKm: 40, longKm: 16, km: 42.195, weeks: 16, target: 14_400, minutes: 60),
    ]

    /// Follows the plan from the first Monday to three weeks after the race, one morning at a time.
    @Test(arguments: ways)
    func theWholeWayToARace(way: Way) throws {
        var history = runner(way.weekKm, way.longKm)
        var goal = race(way.km, weeks: way.weeks, target: way.target)
        goal.riskAccepted = way.isAccepted
        goal.mix = way.mix
        history.race = goal
        var config = Config()
        config.plan.freeDays = way.freeDays.map {
            .init(weekday: $0, minutes: $0 < 6 ? way.minutes : nil)
        }
        let promised = racePlan(for: goal, history, config: config)
        var longs: [Double] = []
        var qualityRuns = 0
        for offset in 0..<(7 * way.weeks + 28) {
            let day = monday.adding(days: offset)
            history.through = day
            let derived = derive(history, config: config)
            var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
            today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(.fine, at: RandomHistory.start))]
            let pick = decide(derived, today, config: config)
            let planned = pick.pick.run
            if day == goal.day {
                #expect(pick.pick.kind == .race && planned?.km == way.km)
                #expect(planned?.isRunWalk == way.isAccepted && planned?.mostKm == nil)
            } else if let planned {
                // The cap holds on every single day, and nobody lifts just before the race.
                let cap = DayLog(history, config.training).runCapKm(on: day, step: way.isAccepted ? 0.2 : 0.1)
                #expect(planned.km <= cap + 1e-6, "\(day)")
            }
            if (1...2).contains(goal.day.days(since: day)) { #expect(pick.pick.kind != .lift) }
            if pick.pick.kind == .quality, day < goal.day { qualityRuns += 1 }
            if pick.pick.kind == .long || (way.mix.long == 0 && day < goal.day) {
                longs.append(planned?.km ?? 0)
            }
            #expect(pick.goal?.verdict == (day <= goal.day ? promised.verdict : nil), "\(day)")
            if offset > 7 * way.weeks + 24 { #expect(pick.facts.mix.long == 1 && pick.goal == nil) }
            if let planned, let kind = pick.pick.kind.runKind {
                history.runs.append(run(day, planned.km, kind))
            } else if pick.pick.kind == .lift {
                history.lifts.append(
                    Lift(
                        id: "lift-\(offset)", day: day, minutes: 40, legs: .unknown, isFromOtherApp: false))
            }
        }
        // What was promised on the first day is what came of it.
        #expect(abs((longs.max() ?? 0) - promised.reached.longKm) <= 0.6, "\(longs)")
        // One a week, whatever room its day has.
        if way.target != nil { #expect(qualityRuns >= way.weeks - 1) }
    }

    @Test func aStopWritesNoPlanAndASoreSpotNeverHelps() throws {
        var checked = 0
        // Laying out a normal week takes most of the time, and it is the same for all of them.
        let rooms = RaceRooms(on: monday, pace: 7, config: Config())
        for seed in 1...150 {
            var random = SeededRandom(seed)
            let spots = [seed, seed + 1000].map { RandomHistory(seed: $0, days: 20...20) }
            let day = spots[0].day
            var history = History(from: RandomHistory.day(-60), through: day, timeZone: "UTC")
            let km = Double(random.int(3...9))
            for week in 1...10 {
                for (weekday, km, kind) in [(1, km, RunKind.easy), (3, km, .easy), (6, km * 1.5, .long)] {
                    let date = day.weekStart.adding(days: weekday - 7 * week)
                    if random.chance(0.9) { history.runs.append(run(date, km, kind)) }
                }
            }
            var goal = RaceGoal(
                km: random.pick([5, 10, half, marathon]), day: day.adding(days: random.int(0...150)),
                targetSeconds: random.pick([nil, 6000]), setOn: day.adding(days: -random.int(0...60)))
            goal.riskAccepted = random.chance(0.3)
            let log = DayLog(history, TrainingConfig())
            func verdict() -> RaceVerdict {
                RacePlanner(goal, on: day, log: log, pain: history.pain, config: Config(), rooms: rooms)
                    .plan().verdict
            }
            var last = verdict()
            for spot in spots {
                history.pain.append(spot.record)
                let now = verdict()
                #expect(now <= last, "seed \(seed)")
                let states = history.pain.map { $0.status(on: day, log: log) }
                if states.contains(where: { $0.state == .stop && $0.area.affectsRunning }) {
                    let plan = racePlan(for: goal, history, config: Config())
                    #expect(plan.verdict == .onHold && plan.weeks.isEmpty && plan.offers.isEmpty)
                } else if now < last {
                    checked += 1
                }
                last = now
            }
        }
        #expect(checked > 20)
    }
}
