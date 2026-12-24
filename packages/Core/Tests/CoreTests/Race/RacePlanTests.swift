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

    struct Way: Sendable {
        var weekKm: Double
        var longKm: Double
        var km: Double
        var weeks: Int
        var isAccepted = false
    }

    static let ways: [Way] = [
        Way(weekKm: 24, longKm: 10, km: 21.0975, weeks: 14),
        Way(weekKm: 14, longKm: 6, km: 21.0975, weeks: 8, isAccepted: true),
        Way(weekKm: 20, longKm: 8, km: 10, weeks: 9),
        Way(weekKm: 30, longKm: 12, km: 42.195, weeks: 18),
    ]

    /// Follows the plan from the first Monday to three weeks after the race, one morning at a time.
    @Test(arguments: ways)
    func theWholeWayToARace(way: Way) throws {
        var history = runner(way.weekKm, way.longKm)
        var goal = race(way.km, weeks: way.weeks)
        goal.riskAccepted = way.isAccepted
        history.race = goal
        let config = Config()
        let promised = racePlan(for: goal, history, config: config)
        var longs: [Double] = []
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
            if pick.pick.kind == .long { longs.append(planned?.km ?? 0) }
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
    }

    @Test func aStopWritesNoPlanAndASoreSpotNeverHelps() throws {
        var checked = 0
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
            var last = racePlan(for: goal, history, config: Config())
            for spot in spots {
                history.pain.append(spot.record)
                let plan = racePlan(for: goal, history, config: Config())
                #expect(plan.verdict <= last.verdict, "seed \(seed)")
                let log = DayLog(history, TrainingConfig())
                let states = history.pain.map { $0.status(on: day, log: log) }
                if states.contains(where: { $0.state == .stop && $0.area.affectsRunning }) {
                    #expect(plan.verdict == .onHold && plan.weeks.isEmpty && plan.offers.isEmpty)
                } else if plan.verdict < last.verdict {
                    checked += 1
                }
                last = plan
            }
        }
        #expect(checked > 20)
    }
}
