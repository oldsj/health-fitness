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
