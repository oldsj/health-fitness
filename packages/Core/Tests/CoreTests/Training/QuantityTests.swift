import Foundation
import Testing

@testable import Core

/// A run `ago` days before `today`, at 5 PM. By itself it takes 45 minutes, or as long as someone needs for it.
func run(
    _ ago: Int, _ km: Double, _ kind: RunKind? = .easy, id: String? = nil, minutes: Double? = nil,
    at minute: Double = 0, effort: Effort? = nil
) -> Run {
    Run(
        id: id ?? "run\(ago)-\(minute)", day: today.adding(days: -ago),
        start: at("2026-02-20 17:00").addingTimeInterval(Double(-ago) * 86_400 + minute * 60),
        minutes: minutes ?? max(45, 3 * km), km: km, kind: kind, effort: effort)
}

func lift(_ ago: Int, _ legs: LegWork, minutes: Double? = 45, isFromOtherApp: Bool = false) -> Lift {
    Lift(
        id: "lift\(ago)", day: today.adding(days: -ago), minutes: minutes, legs: legs,
        isFromOtherApp: isFromOtherApp)
}

func log(
    _ runs: [Run] = [], _ lifts: [Lift] = [], known days: Int? = 60, through: Int = 0, stated: Double? = nil
) -> DayLog {
    DayLog(
        runs: runs, lifts: lifts, from: days.map { today.adding(days: -$0) },
        through: today.adding(days: -through), statedLongestKm: stated)
}

@Suite struct Quantities {
    @Test func windowsEndToday() {
        let days = log([run(0, 1), run(6, 2), run(7, 10), run(27, 20), run(28, 100)])
        #expect(days.weekKm(on: today) == 3)
        #expect(days.usualWeekKm(on: today) == 10)
        #expect(days.acwr(on: today, plannedKm: 9) == 1.2)
    }

    @Test func ratioIsHiddenWithoutEnoughHistory() {
        let runs = (0..<4).map { run($0 * 7 + 1, 10) }
        #expect(log(runs).acwr(on: today, plannedKm: 0) == 1)
        #expect(log(runs, known: 27).acwr(on: today, plannedKm: 0) == 1)
        #expect(log(runs, known: 26).acwr(on: today, plannedKm: 0) == nil)
        #expect(log((0..<4).map { run($0 * 7 + 1, 7.9) }).acwr(on: today, plannedKm: 0) == nil)
        // A day that hasn't synced isn't a day off.
        #expect(log(runs, through: 1).acwr(on: today, plannedKm: 0) == nil)
        #expect(log(runs, through: 1).weekKm(on: today) == nil)
        #expect(log(runs, through: 1)[today] == nil)
        #expect(log(runs)[today]?.isTraining == false)
    }

    /// One device saw a walk or a short run on a day since the last sync. There may have been more.
    @Test func anOpenDayIsNeverADayOff() {
        let yesterday = today.adding(days: -1)
        let before = log([run(2, 6), run(3, 6), run(4, 6)], through: 2)
        for km in [0, 1, 8.0] {
            var days = before
            days.add(runs: km > 0 ? [run(1, km)] : [], lifts: [lift(1, .none)])
            // At least an even share of the week, and today isn't one of these days.
            days.add(lifts: [lift(0, .none)])
            #expect(days.kmLeft(on: today, of: 35) == 35 - 18 - max(km, 5))
        }
        // An easy ride is no training day.
        var days = before
        days.add(rides: [Ride(id: "ride", day: yesterday, minutes: 30)])
        #expect(days[yesterday]?.isTraining == false && days.daysInRow(through: yesterday) == 4)
        // Neither does a plan for the days after it close the gap.
        days.plan(from: today, through: today.adding(days: 1))
        #expect(days.isOpen(yesterday) && !days.isOpen(today))
        #expect(days.kmLeft(on: today.adding(days: 1), of: 35) == 35 - 18 - 5)
        // In a week that is known, it was a day off.
        #expect(log([run(2, 6), run(3, 6), run(4, 6)]).kmLeft(on: today, of: 35) == 35 - 18)
    }

    @Test func runCap() {
        func cap(_ log: DayLog, _ step: Double? = nil) -> Double { log.runCapKm(on: today, step: step) }
        #expect(abs(cap(log([run(14, 8), run(3, 6)])) - 8.8) < 1e-9)
        #expect(cap(log([run(14, 8), run(6, 9)])) == 9, "a new longest run in the last 6 days")
        #expect(abs(cap(log([run(14, 8), run(7, 9)])) - 9.9) < 1e-9)
        #expect(abs(cap(log([run(29, 10)])) - 11) < 1e-9)
        #expect(cap(log([run(30, 10)])) == 3, "never under the floor")
        #expect(abs(cap(log([run(14, 12)]), 0.05) - 12.6) < 1e-9)
        #expect(cap(log(known: nil)) == 3, "nothing known")
        #expect(cap(log([run(9, 21.1, .race), run(12, 8)])) == 8.8, "races don't count")
        // The user's own answer, until there are 30 days of history.
        #expect(cap(log(known: 10, stated: 10)) == 11)
        #expect(cap(log(known: 29, stated: 10)) == 3)
        #expect(cap(log([run(2, 12)], known: 10, stated: 10)) == 12)
    }

    /// Runs of 6 km and one of 21.1: until the user says that it was no race, nobody runs 23 km because of it.
    @Test func aRaceThatNobodyNamedRaisesNoCap() {
        let usual = stride(from: 2, to: 60, by: 3).map { run($0, 6, nil) }
        func with(_ km: Double, ago: Int = 9, _ kind: RunKind? = nil, mayBeRace: Bool? = nil) -> DayLog {
            var long = run(ago, km, kind, id: "long", minutes: 130, at: 200)
            long.mayBeRace = mayBeRace
            return log(usual + [long])
        }
        let open = with(21.1)
        #expect(abs(open.runCapKm(on: today) - 6.6) < 1e-9)
        #expect(open.possibleRace(on: today)?.km == 21.1)
        #expect(open.possibleRace(on: today)?.day == today.adding(days: -9))
        #expect(open.afterRace(on: today)?.isOnlyPossible == true)

        // Yes: the same limits, and nothing more to ask. No: a run like any other.
        let (yes, no) = (with(21.1, .race), with(21.1, mayBeRace: false))
        #expect(yes.possibleRace(on: today) == nil && no.possibleRace(on: today) == nil)
        #expect(
            yes.runCapKm(on: today) == open.runCapKm(on: today)
                && yes.baseKm(on: today) == open.baseKm(on: today))
        #expect(yes.afterRace(on: today)?.isOnlyPossible == false && no.afterRace(on: today) == nil)
        #expect(abs(no.runCapKm(on: today) - 23.21) < 1e-9)

        // One that the watch adds to the day from the phone. A kind that is only a guess from its day's plan.
        var watch = log(usual)
        watch.add(runs: [run(0, 10, nil, id: "long")])
        #expect(watch.possibleRace(on: today)?.km == 10 && abs(watch.runCapKm(on: today) - 6.6) < 1e-9)
        #expect(with(10, .long, mayBeRace: true).possibleRace(on: today) != nil)

        // Not asked about: one that followed a plan, one that others lead up to, a short one, and one that has
        // left the month.
        #expect(with(10, .long).possibleRace(on: today) == nil && with(7.5).possibleRace(on: today) == nil)
        #expect(log([run(9, 4.4, nil), run(3, 2, nil)]).possibleRace(on: today) == nil)
        #expect(with(21.1, ago: 30).possibleRace(on: today) == nil)
        #expect(abs(with(21.1, ago: 30).runCapKm(on: today) - 6.6) < 1e-9)
        // It doesn't hide a newer one either.
        let two = log(usual + [run(31, 21.1, nil, id: "old"), run(4, 10, nil, id: "new")])
        #expect(two.possibleRace(on: today)?.km == 10 && abs(two.runCapKm(on: today) - 6.6) < 1e-9)
    }

    /// Someone new to running, once a week for five weeks. That is what they want only if they said so.
    @Test func oneRunAWeekIsEnoughOnlyIfTheUserWantsOne() {
        let new = log((0..<5).map { run(1 + 7 * $0, 2.5) })
        func week(_ mix: Mix, isGuessed: Bool = false) -> Int? {
            var config = Config()
            (config.plan.mix, config.plan.isMixGuessed) = (mix, isGuessed)
            return new.runWalkStart(on: today, pain: [], statuses: [], config: config)
        }
        #expect(week(Mix(easy: 1)) == nil)
        #expect(week(Mix()) == 1 && week(Mix(easy: 1), isGuessed: true) == 1 && week(Mix(easy: 3)) == 1)
    }

    /// A slower pace would make a hard session look shorter than it is, and so let it past the cap.
    @Test(arguments: [RunKind.easy, .long, nil])
    func aRunWithoutADistanceSaysNothingAboutThePace(kind: RunKind?) {
        let runs = [run(2, 5, minutes: 30), run(9, 5, minutes: 30)]
        let more = log(runs + (3...5).map { run($0, 0, kind, minutes: 60) })
        #expect(more.paceMinutes(on: today, config: PlanConfig()) == 6)
        let nextWeek = today.adding(days: 7)
        #expect(more.usualEasyKm(on: nextWeek) == log(runs).usualEasyKm(on: nextWeek))
        // It still was a run.
        #expect(more[today.adding(days: -3)]?.runs == 1)
    }

    @Test func roundingNeverBreaksACap() {
        #expect(DistanceUnit.km.roundedDown(km: 12.6) == 12.5)
        #expect(DistanceUnit.km.roundedDown(km: 8.8) == 8.5)
        #expect(DistanceUnit.km.roundedDown(km: 0.4) == 0)
        for unit in [DistanceUnit.km, .miles] {
            for km in stride(from: 0, through: 45, by: 0.013) {
                let left = km - unit.roundedDown(km: km)
                #expect(left > -1e-6 && left < 0.501, "\(km) \(unit)")
            }
        }
    }

    @Test func baseIsAMedianWithoutRaceDays() {
        let runs = [run(1, 10), run(8, 20), run(15, 30), run(22, 40), run(2, 21.1, .race)]
        #expect(log(runs).baseKm(on: today) == 25)
        #expect(log(runs, known: 13).baseKm(on: today) == 15, "only the weeks that are known")
        #expect(log(runs, known: 3).baseKm(on: today) == nil)
    }

    @Test func partsOfOneRunAreJoined() {
        let parts = [run(1, 5, minutes: 30), run(1, 4, minutes: 25, at: 44)]
        #expect(log(parts).longestKm(on: today) == 9)
        let apart = [run(1, 5, minutes: 30), run(1, 4, minutes: 25, at: 46)]
        #expect(log(apart).longestKm(on: today) == 5)
        #expect(log(apart).weekKm(on: today) == 9)
        // The watch and another app recorded the same run.
        let twice = [run(1, 5, id: "a", minutes: 30), run(1, 5.1, id: "b", minutes: 31, at: -0.5)]
        #expect(log(twice).weekKm(on: today) == 5.1)
        // A run with a stop, recorded by two apps, in two parts or as a whole.
        let copy = [run(1, 5, id: "c", minutes: 30, at: 0.2), run(1, 4, id: "d", minutes: 25, at: 44.3)]
        let whole = run(1, 9, id: "e", minutes: 69, at: 0.2)
        for more in [copy, [whole], copy + [whole]] {
            #expect(log(parts + more).longestKm(on: today) == 9)
            #expect(log(parts + more).weekKm(on: today) == 9)
        }
    }

    @Test func addingTwiceChangesNothing() {
        let (runs, lifts) = ([run(1, 5), run(3, 6)], [lift(1, .hardSets(4))])
        let ride = Ride(id: "ride", day: today, minutes: 45, isPlanned: true)
        var days = log()
        days.add(runs: runs, lifts: lifts, rides: [ride])
        let once = days
        days.add(runs: runs, lifts: lifts, rides: [ride])
        #expect(days == once && days.weekKm(on: today) == 11 && days[today.adding(days: -1)]?.lifts == 1)
        days.add(runs: runs + [run(0, 2)])
        #expect(days.weekKm(on: today) == 13)
    }

    @Test func hardRunsAndHeavyLegs() {
        func isHard(_ kind: RunKind?, _ effort: Effort? = nil) -> Bool {
            log([run(1, 5, kind, effort: effort)])[today.adding(days: -1)]!.hasHardRun
        }
        #expect(!isHard(.easy))
        #expect(isHard(.long) && isHard(.quality) && isHard(.race))
        #expect(isHard(.easy, Effort(7)) && !isHard(.easy, Effort(6)))
        #expect(isHard(nil), "nobody knows, so it may have been")
        func ride(_ effort: Double?, minutes: Double = 45, isPlanned: Bool = false) -> TrainingDay {
            let ride = Ride(
                id: "ride", day: today, minutes: minutes, effort: effort.map { Effort($0) },
                isPlanned: isPlanned)
            return DayLog(rides: [ride], from: today, through: today)[today]!
        }
        #expect(ride(7).hasHardRun && !ride(6).hasHardRun && !ride(nil, isPlanned: true).hasHardRun)
        #expect(
            ride(6).isTraining && ride(nil, minutes: 61).isTraining && ride(3, isPlanned: true).isTraining)
        #expect(!ride(3, minutes: 60).isTraining && !ride(nil).isTraining)
        #expect(ride(7).runs == 0 && ride(7).runKm == 0)

        func isHeavy(_ lift: Lift) -> Bool { log([], [lift])[lift.day]!.hasHeavyLegs }
        #expect(isHeavy(lift(1, .hardSets(4))) && !isHeavy(lift(1, .hardSets(3))))
        #expect(isHeavy(lift(1, .unknown)) && isHeavy(lift(1, .trained)) && !isHeavy(lift(1, .none)))
        let short = lift(1, .trained, minutes: 19, isFromOtherApp: true)
        #expect(!log([], [short])[short.day]!.isTraining)
    }

    /// Like a ride, but it is no distance, and a short easy one is rest also when it was planned.
    @Test func aWalkCountsByItsSize() {
        func walk(
            _ effort: Double?, by source: Effort.Source = .user, minutes: Double, isPlanned: Bool = false
        ) -> TrainingDay {
            let walk = Walk(
                id: "walk", day: today, minutes: minutes, effort: effort.map { Effort($0, by: source) },
                isPlanned: isPlanned)
            return DayLog(walks: [walk], from: today, through: today, config: TrainingConfig())[today]!
        }
        #expect(walk(nil, minutes: 91).isTraining && walk(4, minutes: 15).isTraining)
        for rest in [walk(nil, minutes: 90, isPlanned: true), walk(3, minutes: 90), walk(8, minutes: 14)] {
            #expect(!rest.isTraining && !rest.hasHardRun && rest.load == 0)
        }
        #expect(walk(7, minutes: 90).hasHardRun && !walk(6, minutes: 90).hasHardRun)
        // Apple's estimate makes no walk a workout, and none a hard one.
        #expect(!walk(9, by: .apple, minutes: 90).isTraining && walk(9, by: .apple, minutes: 90).load == 0)
        #expect(walk(9, by: .apple, minutes: 91).isTraining && !walk(9, by: .apple, minutes: 91).hasHardRun)
        #expect(walk(nil, minutes: 100).load == 300 && walk(5, minutes: 100).load == 500)
        // It uses up a training day only if the user rated it hard, or if there was something else that day.
        #expect(!walk(6, minutes: 300).usesTrainingDay && walk(7, minutes: 300).usesTrainingDay)
        var walks = log((2...6).map { run($0, 5) })
        let yesterday = today.adding(days: -1)
        walks.add(walks: [Walk(id: "walk", day: yesterday, minutes: 300)], config: TrainingConfig())
        #expect(walks.daysInRow(through: yesterday) == 0 && walks[yesterday]?.isTraining == true)
        walks.add(lifts: [lift(1, .none)], config: TrainingConfig())
        #expect(walks.daysInRow(through: yesterday) == 6)
        #expect(walk(8, minutes: 300).runs == 0 && walk(8, minutes: 300).runKm == 0)
    }

    /// It makes no training day, but no limit on running is looser for it.
    @Test func aShortRunThatNobodyPlannedIsNoTrainingDay() {
        func day(_ runs: Run...) -> TrainingDay { log(runs)[today.adding(days: -1)]! }
        let easy = Effort(3)
        func jog(_ kind: RunKind? = nil, minutes: Double = 14, _ effort: Effort? = easy) -> TrainingDay {
            day(run(1, 2, kind, minutes: minutes, effort: effort))
        }
        #expect(!jog().isTraining && !jog(nil, Effort(6, by: .apple)).isTraining && !jog().hasHardRun)
        #expect(jog(.easy).isTraining && jog(.race).isTraining && jog(nil, Effort(7)).isTraining)
        #expect(jog(minutes: 15).isTraining && jog(minutes: 0).isTraining, "long enough, or nobody knows")
        #expect(jog(nil, nil).isTraining && jog(nil, nil).hasHardRun, "it may have been hard")
        let (short, long) = (jog(), jog(minutes: 15))
        #expect(short.runs == 1 && short.runKm == long.runKm && short.longestRunKm == long.longestRunKm)
        // Two parts of one run are as long as both, and a part that was planned makes the whole one planned.
        func parts(_ kind: RunKind?, minutes: Double) -> TrainingDay {
            day(
                run(1, 1, nil, minutes: minutes, effort: easy),
                run(1, 1, kind, minutes: minutes, at: minutes + 2, effort: easy))
        }
        #expect(!parts(nil, minutes: 5).isTraining && parts(nil, minutes: 9).isTraining)
        #expect(parts(.easy, minutes: 5).isTraining)

        // The distance cap, the week and the way back from a break.
        let before = stride(from: 3, to: 40, by: 3).map { run($0, 2.8) }
        let some = log(before + [run(1, 3, nil, minutes: 14, effort: easy)])
        let whole = log(before + [run(1, 3, nil, minutes: 45, effort: easy)])
        #expect(some.weekKm(on: today) == log(before).weekKm(on: today).map { $0 + 3 })
        #expect(some.runCapKm(on: today) == whole.runCapKm(on: today))
        #expect(some.weekKm(on: today) == whole.weekKm(on: today))
        #expect(some.kmLeft(on: today, of: 20) == whole.kmLeft(on: today, of: 20))
        #expect(some.qualityInWeek(on: today) == whole.qualityInWeek(on: today))
        #expect(some.runBreak(on: today) == whole.runBreak(on: today))
    }

    @Test func daysInRowCountsUnsyncedDays() {
        let runs = (1...6).map { run($0, 5) }
        let yesterday = today.adding(days: -1)
        #expect(log(runs).daysInRow(through: yesterday) == 6)
        #expect(log(Array(runs.dropLast())).daysInRow(through: yesterday) == 5)
        #expect(log(Array(runs.dropFirst(2)), through: 3).daysInRow(through: yesterday) == 6)
        #expect(log(known: nil).daysInRow(through: yesterday) == 0)
    }

    @Test func breaks() {
        func away(_ days: Int, _ later: [Run] = []) -> DayLog.RunBreak? {
            let before = (0..<4).map { run(days + 1 + $0 * 7, 20) }
            return log(before + later, known: 90).runBreak(on: today)
        }
        #expect(away(6) == nil)
        #expect(away(7) == .init(daysOff: 7, isRunWalk: false, maxWeekKm: 15))
        #expect(away(13)?.maxWeekKm == 15 && away(14)?.maxWeekKm == 10)
        #expect(away(28) == .init(daysOff: 28, isRunWalk: true, maxWeekKm: 6))
        // The first week back is still limited, the second isn't.
        #expect(away(16, [run(6, 4)])?.daysOff == 10)
        #expect(away(17, [run(7, 4), run(3, 4)]) == nil)
    }

    /// A share of no usual week would be a ban, and no answer must not mean no limit.
    @Test func aBreakWithoutAUsualWeek() {
        func away(_ runs: [Run], known: Int? = 90, stated: Double? = nil) -> DayLog.RunBreak? {
            var days = log(runs, known: known)
            days.statedLongestKm = stated
            return days.runBreak(on: today)
        }
        #expect(away([run(9, 5)]) == .init(daysOff: 8, isRunWalk: true, maxWeekKm: nil))
        #expect(away([run(20, 5)]) == .init(daysOff: 19, isRunWalk: true, maxWeekKm: nil))
        #expect(away([]) == .init(daysOff: 90, isRunWalk: true, maxWeekKm: nil))
        #expect(away([], known: nil) == .init(daysOff: nil, isRunWalk: true, maxWeekKm: nil))
        // "I haven't run" is not looser than no answer.
        #expect(away([], known: nil, stated: 0)?.isRunWalk == true)
        #expect(away([run(1, 3)], known: 2, stated: 0)?.isRunWalk == true)
        #expect(away([run(1, 3)], known: 2) == away([run(1, 3)], known: 2, stated: 0))
        #expect(away([], known: nil, stated: 8) == .init(daysOff: nil, isRunWalk: false, maxWeekKm: nil))
        // With a month of history, the old answer says nothing anymore.
        #expect(away([run(9, 5)], stated: 8)?.isRunWalk == true)
    }

    @Test func daysAfterARace() {
        func after(_ km: Double, _ ago: Int) -> Bool? {
            log([run(ago, km, .race)]).afterRace(on: today).map(\.isRest)
        }
        #expect(after(5, 1) == true && after(5, 2) == false && after(5, 3) == false && after(5, 4) == nil)
        #expect(after(21.1, 3) == true && after(21.3, 10) == false && after(21.1, 11) == nil)
        #expect(after(42.2, 7) == true && after(42.2, 21) == false && after(42.2, 22) == nil)
    }
}

/// The load of a lift comes from its sets and never from the clock. One that nobody counted has the user's usual
/// number of sets, or 15, and an hour's worth at most. Unknown isn't zero.
@Test func liftLoadIsFromSets() {
    func lift(_ ago: Int, _ minutes: Double?, _ sets: Int?, by effort: Effort? = nil) -> Lift {
        Lift(
            id: "\(ago)", day: today.adding(days: -ago), minutes: minutes, sets: sets, effort: effort,
            legs: .none, isFromOtherApp: sets == nil)
    }
    func load(_ new: Lift, after lifts: [Lift] = []) -> Double? {
        DayLog(
            lifts: [new] + lifts, from: today.adding(days: -90), through: today, config: TrainingConfig()
        )[new.day]?.load
    }
    for minutes in [45.0, 180, nil] { #expect(load(lift(0, minutes, 13)) == 195) }
    let usual = [lift(2, 60, 9), lift(4, 200, 10), lift(6, 30, 14)]
    for minutes in [20.0, 144, 240, nil] {
        #expect(load(lift(0, minutes, nil)) == 225)
        #expect(load(lift(0, minutes, nil), after: usual) == 150)
        #expect(load(lift(0, minutes, nil), after: [lift(2, 45, 40)]) == 300)
        #expect(load(lift(0, minutes, nil, by: Effort(8)), after: usual) == 240)
    }
    // One that the watch adds later goes by the same number.
    var log = DayLog(lifts: usual, from: today.adding(days: -90), through: today, config: TrainingConfig())
    log.add(lifts: [lift(0, 240, nil)], config: TrainingConfig())
    #expect(log[today]?.load == 150)
}
