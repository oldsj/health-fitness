import Foundation
import Testing

@testable import Core

private func on(_ number: Int) -> LocalDate { RandomHistory.day(number) }
private func moment(_ number: Int, _ hour: Double) -> Date { RandomHistory.moment(number, hour) }

private func runs(_ days: some Sequence<Int>, _ km: Double, _ kind: RunKind = .easy) -> [Run] {
    days.map {
        Run(id: "run\($0)", day: on($0), start: moment($0, 17), minutes: km * 6, km: km, kind: kind)
    }
}

private func known(_ runs: [Run], through last: Int, from first: Int = -90) -> DayLog {
    DayLog(runs: runs, from: on(first), through: on(last))
}

private func morning(
    _ number: Int, during: Int? = nil, _ pain: Int, signs: [PainSign: [Report]] = [:]
) -> PainCheckIn {
    let at = moment(number, 7)
    return PainCheckIn(
        issueID: "i", day: on(number), moment: .morning,
        session: during.map { _ in PainSession(day: on(number - 1), kind: .run) },
        during: during.map { PainLevel($0, at: at) }, thisMorning: PainLevel(pain, at: at),
        signsAnswered: true, signs: signs)
}

/// Mornings at one level, with the runs in between at another.
private func mornings(_ days: ClosedRange<Int>, _ pain: Int, after runs: [Run] = []) -> [PainCheckIn] {
    let ran = Set(runs.map(\.day))
    return days.map { morning($0, during: ran.contains(on($0 - 1)) ? pain : nil, pain) }
}

private func issue(
    _ area: BodyArea = .knee, _ answer: TissueAnswer = .no, signs: [PainSign] = [], before log: DayLog? = nil
) -> PainIssue {
    PainIssue(
        id: "i", area: area, openedOn: on(0), signs: reports(signs, at: RandomHistory.start),
        tissueAnswer: answer, before: log?.runningBefore(on(0)) ?? RunningBefore())
}

private func visit(
    _ number: Int, id: String = "v", _ result: Visit.Result = .ok, limits: Visit.Limits? = nil,
    signs: Set<PainSign> = []
) -> Visit {
    Visit(
        id: id, issueID: "i", date: on(number), at: moment(number, 12), seenBy: .doctor, painThatDay: 0,
        result: result, limits: limits, signs: signs)
}

/// How far a sore spot lets someone run, on the way back and after a visit.
@Suite struct PainLimits {
    /// 33 km a week before. Runs as much as each day allows: half of that from day 0 or 30% from
    /// day 14, held for a week, and then 10% more a week.
    @Test func aBoneComesBackSlowly() {
        let before = runs(stride(from: -60, through: -1, by: 2), 11)
        // With pain that keeps the issue open.
        let bones: [(PainIssue, pain: Int, [Visit], most: [Double])] = [
            (issue(.shin, .yes, before: known(before, through: 0)), 2, [], [20, 22, 24.2, 26.7]),
            (
                issue(.shin, signs: [.oneSpotOnBone], before: known(before, through: 0)), 0,
                [visit(14, signs: [.oneSpotOnBone])], [9.9, 10.9, 12, 13.2]
            ),
        ]
        for (issue, pain, visits, most) in bones {
            var all = before
            var weeks: [Double] = []
            for number in 1...41 {
                let later = all.filter { $0.day >= on(0) }
                let record = PainRecord(
                    issue: issue, checkIns: mornings(1...number, pain, after: later), visits: visits)
                let limits = DailyRules(
                    DailyInput(day: on(number), log: known(all, through: number), pain: [record])
                ).limits
                let km = DistanceUnit.km.roundedDown(km: limits.km(planned: 30))
                if km > 0 { all += runs([number], km) }
                if [20, 27, 34, 41].contains(number) {
                    weeks.append(known(all, through: number).weekKm(on: on(number))!)
                }
            }
            #expect(zip(weeks, most).allSatisfy { $0 <= $1 }, "\(weeks)")
            #expect(weeks[3] > weeks[0], "and it does come back: \(weeks)")
        }
    }

    /// 21 km in a race on one day is not half of the old week.
    @Test func aRaceDoesNotBringAHealingBoneBack() {
        let before = runs(stride(from: -60, through: -1, by: 2), 11)
        let race = runs([35], 21.1, .race)
        let log = known(before + race, through: 38)
        let status = PainRecord(
            issue: issue(.shin, signs: [.oneSpotOnBone], before: log),
            checkIns: mornings(1...38, 0, after: race), visits: [visit(14, signs: [.oneSpotOnBone])]
        ).status(on: on(38), log: log)
        #expect(status.state == .managed && status.limits.isRunWalk)
        #expect(status.limits.blockedRuns.contains(.quality))
    }

    /// They stopped running before they logged it. The old week is the one before that.
    @Test func theOldWeekIsFromBeforeTheBreak() {
        for daysOff in [0, 7, 21, 40] {
            let log = known(runs(stride(from: -88, through: -1 - daysOff, by: 2), 11), through: 90)
            #expect((33...44).contains(log.runningBefore(on(0)).usualWeekKm ?? 0), "\(daysOff) days off")
            let status = PainRecord(
                issue: issue(.shin, signs: [.oneSpotOnBone], before: log), checkIns: mornings(1...90, 0),
                visits: [visit(14, signs: [.oneSpotOnBone])]
            ).status(on: on(90), log: log)
            #expect(status.state == .managed, "no run since, so it stays open")
        }
    }

    @Test func aHealingBoneClosesWithoutAnOldWeek() {
        func state(_ before: RunningBefore, runs later: [Run] = [], from: Int = -90) -> PainState {
            var bone = issue(.shin, signs: [.oneSpotOnBone])
            bone.before = before
            return PainRecord(
                issue: bone, checkIns: mornings(1...60, 0, after: later),
                visits: [visit(14, signs: [.oneSpotOnBone])]
            ).status(on: on(60), log: known(later, through: 60, from: from)).state
        }
        let three = runs([30, 33, 36], 2)
        #expect(state(RunningBefore(usualWeekKm: 0, hasRunIn90Days: false)) == .resolved)
        #expect(state(RunningBefore(usualWeekKm: 0, hasRunIn90Days: true)) == .managed, "a run a month")
        #expect(state(RunningBefore(usualWeekKm: 0, hasRunIn90Days: true), runs: three) == .resolved)
        #expect(state(RunningBefore()) == .managed, "nobody knows")
        #expect(state(RunningBefore(), runs: three, from: 0) == .resolved)
        #expect(state(RunningBefore(), runs: Array(three.dropLast()), from: 0) == .managed)
        #expect(state(RunningBefore(usualWeekKm: 20, hasRunIn90Days: true), runs: three) == .managed)

        #expect(known([], through: 0).runningBefore(on(0)).hasRunIn90Days == false)
        #expect(known(runs([-80], 5), through: 0).runningBefore(on(0)).hasRunIn90Days == true)
        #expect(known([], through: 0, from: -60).runningBefore(on(0)).hasRunIn90Days == nil)
        #expect(known([], through: -1).runningBefore(on(0)).hasRunIn90Days == nil, "not synced yet")
    }

    /// No history can be read at all. That may not rule out running for good.
    @Test func unreadableHistoryIsNoBan() {
        for (issue, visits) in [
            (issue(.shin, .yes), []),
            (issue(.shin, signs: [.oneSpotOnBone]), [visit(1, signs: [.oneSpotOnBone])]),
        ] {
            let record = PainRecord(issue: issue, checkIns: mornings(1...20, 0), visits: visits)
            for number in [3, 20] {
                let log = DayLog(from: nil, through: on(number))
                let limits = DailyRules(DailyInput(day: on(number), log: log, pain: [record])).limits
                #expect(!limits.allowsNoRun && limits.maxRunKm! <= 3 && limits.maxRunKm! > 0)
            }
            // Runs that are known count, and a day that hasn't synced may have had one.
            #expect(DayLog(runs: runs([17], 10), from: nil, through: on(20)).kmLeft(on: on(20), of: 12) == 2)
            let late = known([], through: 18)
            #expect(record.status(on: on(20), log: late).limits.allowsNoRun)
        }
    }

    /// A share of a very small old week still holds one short run, and never more than that week.
    @Test func aSmallOldWeekLeavesOneShortRun() {
        func most(_ area: BodyArea, _ signs: [PainSign], old: Double) -> Double? {
            var spot = issue(area, .yes, signs: signs)
            spot.before = RunningBefore(usualWeekKm: old, hasRunIn90Days: true)
            return PainRecord(
                issue: spot, checkIns: mornings(1...3, 0), visits: [visit(1, signs: Set(signs))]
            ).status(on: on(3), log: known([], through: 3)).limits.maxWeekKm
        }
        #expect(most(.shin, [], old: 40) == 20 && most(.shin, [], old: 5) == 3)
        #expect(most(.shin, [.oneSpotOnBone], old: 40) == 12 && most(.shin, [.oneSpotOnBone], old: 9) == 3)
        #expect(most(.shin, [.oneSpotOnBone], old: 2) == 2, "never more than the old week")
        // The same after a break.
        let monthOff = known(runs([-31, -38, -45, -52], 5), through: 0)
        #expect(monthOff.runBreak(on: on(0)) == .init(daysOff: 30, isRunWalk: true, maxWeekKm: 3))
    }

    /// Every first run back hurts again.
    @Test func halvingNeverEndsAtZero() {
        var all = runs(stride(from: -60, through: -1, by: 2), 5)
        let spot = issue(before: known(all, through: 0))
        var checkIns: [PainCheckIn] = []
        var most: [Double] = []
        for number in stride(from: 1, through: 13, by: 3) {
            checkIns += [morning(number, 4), morning(number + 1, 1), morning(number + 2, 1)]
            let limits = PainRecord(issue: spot, checkIns: checkIns)
                .status(on: on(number + 2), log: known(all, through: number + 2)).limits
            most.append(limits.maxRunKm!)
            all += runs([number + 2], limits.maxRunKm!)
        }
        #expect(most == [2.5, 1.5, 1.5, 1.5, 1.5])
    }

    /// A bad day used to give the faster growth of someone back from a long stop.
    @Test func gettingWorseDoesNotSpeedUpGrowth() {
        let all =
            runs(stride(from: -60, through: -1, by: 2), 8) + runs(stride(from: 1, through: 45, by: 3), 6)
        let log = known(all, through: 45)
        func step(_ change: (inout PainRecord) -> Void) -> Double? {
            var record = PainRecord(
                issue: issue(before: known(all, through: 0)), checkIns: mornings(1...45, 2, after: all))
            change(&record)
            let status = record.status(on: on(45), log: log)
            #expect(status.state == .managed)
            return status.limits.weekStep
        }
        #expect(step { _ in } == 0.05)
        var worse = morning(25, 4)
        worse.thisMorning!.at = moment(25, 9)
        #expect(step { $0.add(checkIns: [worse]) } == 0.05)
        #expect(step { $0.add(visits: [visit(20, .noRunning(until: on(30)))]) } == 0.2, "10 days off")
        #expect(step { $0.add(visits: [visit(20, .noRunning(until: on(22)))]) } == 0.05, "2 days")
    }

    /// Speed comes back after 3 new runs within limits, whatever ended the last ones.
    @Test func aSignStartsTheRunsBeforeSpeedAgain() {
        func allowsSpeed(_ checkIns: [PainCheckIn]) -> Bool {
            let last = checkIns.last!.day
            let status = PainRecord(issue: issue(.knee, .yes), checkIns: checkIns)
                .status(on: last, log: DayLog(from: nil, through: last))
            return status.state == .managed && !status.limits.blockedRuns.contains(.quality)
        }
        let start = [1, 3, 5, 7].map { morning($0, during: 2, 1) }
        let calm = (9...16).map { morning($0, 1) }
        #expect(allowsSpeed(start) && allowsSpeed(start + calm))
        let swollen = morning(8, 1, signs: reports([.swelling], at: moment(8, 7)))
        #expect(!allowsSpeed(start + [swollen] + calm))
    }

    /// Only evenings are answered, or never the question about signs. Silence is no reason to stop.
    @Test func eveningsAloneNeverRunOutOfTime() {
        for pain in [0, 1] {
            let checkIns = stride(from: 1, through: 60, by: 2).map {
                PainCheckIn(
                    issueID: "i", day: on($0), moment: .afterSession(id: "s\($0)"),
                    session: PainSession(id: "s\($0)", day: on($0), kind: .lift),
                    during: PainLevel(pain, at: moment($0, 19)), signsAnswered: true)
            }
            let changes = PainRecord(issue: issue(.shoulder), checkIns: checkIns)
                .changes(through: on(60), log: known([], through: 60), config: Config())
            #expect(!changes.contains { $0.state == .stop }, "pain \(pain)")
        }
    }
}

/// What a doctor or physio said, and for how long.
@Suite struct VisitLimits {
    private let doctors = Visit.Limits(
        maxPain: 1, longestRunKm: 5, runsPerWeek: 3, noSpeed: true, noHills: true, avoidExercises: ["squat"],
        until: on(40))

    private func status(
        _ visits: [Visit], on number: Int, _ checkIns: [PainCheckIn]? = nil, runs some: [Run]? = nil
    ) -> PainStatus {
        let all = some ?? runs(stride(from: -60, through: number, by: 3), 5)
        let log = known(all, through: number)
        return PainRecord(
            issue: issue(before: log), checkIns: checkIns ?? mornings(1...number, 1), visits: visits
        ).status(on: on(number), log: log)
    }

    /// Two calm weeks used to close the issue, and the limits with it.
    @Test func theyHoldUntilTheirDate() {
        #expect(status([visit(5, limits: doctors)], on: 39).limits.maxRunKm == 5)
        #expect(status([visit(5, limits: doctors)], on: 39).limits.avoidExercises == ["squat"])
        #expect(status([visit(5, limits: doctors)], on: 40).state == .resolved)
        // Also for a sore spot that had closed before the visit.
        #expect(status([visit(25, limits: doctors)], on: 30).limits.maxRunKm == 5)
        // Without a date: until it closes, 2 weeks after the visit or later.
        var open = doctors
        open.until = nil
        #expect(status([visit(25, limits: open)], on: 38).limits.maxRunKm == 5)
        #expect(status([visit(25, limits: open)], on: 39).state == .resolved)
        // A date that isn't after the visit is a typing mistake, and counts as none.
        open.until = on(5)
        #expect(status([visit(5, limits: open)], on: 10).limits.maxRunKm == 5)
    }

    @Test func aLaterVisitWithoutLimitsLeavesThem() {
        for limits in [nil, Visit.Limits()] {
            let later = status(
                [visit(5, id: "a", limits: doctors), visit(10, id: "b", limits: limits)], on: 20)
            #expect(later.limits.maxRunKm == 5 && later.maxPain == 1)
        }
        let named = visit(10, id: "b", limits: .init(longestRunKm: 8))
        #expect(status([visit(5, id: "a", limits: doctors), named], on: 20).limits.maxRunKm == 8)
        // Only one of two edits of the same visit names them.
        let (long, short) = (visit(5, id: "a", limits: doctors), visit(5, id: "b"))
        var (first, second) = (long, short)
        (first.replaces, second.replaces) = ("x", "x")
        second.at = moment(5, 14)
        #expect(Visit.counted([first, second]).map(\.limits) == [doctors])
    }

    /// 8 km runs, then a bad morning on day 30. A doctor who allows 20 km didn't mean the first one.
    @Test func theFirstRunBackIsStillShort() {
        let all = runs(stride(from: -60, through: 28, by: 2), 8)
        let checkIns = mornings(1...29, 1, after: all) + [morning(30, 4), morning(31, 1), morning(32, 1)]
        for longest in [nil, 8, 20.0] {
            let limits = longest.map { Visit.Limits(longestRunKm: $0) }
            #expect(status([visit(5, limits: limits)], on: 32, checkIns, runs: all).limits.maxRunKm == 4)
        }
    }

    @Test func aRaceDay() {
        func limits(_ issue: PainIssue, _ visit: Visit, runs all: [Run] = []) -> Limits {
            let log = known(all, through: 10)
            let record = PainRecord(issue: issue, checkIns: mornings(1...10, 0), visits: [visit])
            var input = DailyInput(day: on(10), log: log, pain: [record])
            input.isRaceDay = true
            return DailyRules(input).limits
        }
        #expect(limits(issue(), visit(5)).km(planned: 21.1) == 21.1, "the app's own limits don't count")
        #expect(limits(issue(), visit(5, limits: .init(longestRunKm: 5))).km(planned: 21.1) == 5)
        #expect(limits(issue(), visit(5, limits: .init(noSpeed: true))).blockedRuns.contains(.race))
        let two = visit(5, limits: .init(runsPerWeek: 2))
        #expect(!limits(issue(), two, runs: runs([5], 3)).blockedRuns.contains(.race))
        #expect(limits(issue(), two, runs: runs([5, 7], 3)).blockedRuns.contains(.race))
        let bone = limits(
            issue(.shin, signs: [.oneSpotOnBone]), visit(5, signs: [.oneSpotOnBone]))
        #expect(bone.blockedRuns == .all && !bone.forbidsRuns, "as for `worse`")
    }

    /// It arrives weeks late. What was reported after it still stands.
    @Test func aLateVisitClearsNothingNewer() {
        let again = morning(20, 1, signs: reports([.gaveWay], at: moment(20, 7)))
        func state(_ visit: Visit, opened signs: [PainSign] = [.gaveWay], _ checkIns: [PainCheckIn] = [])
            -> PainState
        {
            PainRecord(issue: issue(signs: signs), checkIns: checkIns, visits: [visit])
                .status(on: on(40), log: known([], through: 40)).state
        }
        let old = visit(3, .noRunning(until: on(8)), signs: [.gaveWay])
        #expect(state(old) == .watch, "it looked at the first one, and its time has passed")
        #expect(state(old, [again]) == .stop)
        #expect(state(visit(3, signs: [.gaveWay]), [again]) == .stop)
        #expect(state(visit(3, .noRunning(until: on(3))), opened: []) == .stop, "a typing mistake")
        #expect(state(visit(-5, .noRunning(until: on(-6))), opened: []) == .stop, "before it was opened")
        #expect(state(visit(3, .noRunning(until: nil)), opened: []) == .stop)
        // Added on day 6 to the check-in of day 2, so nobody could look at it on day 3.
        let added = morning(2, 1, signs: reports([.gaveWay], at: moment(6, 7)))
        #expect(state(visit(3, signs: [.gaveWay]), opened: [], [added]) == .stop)
    }
}
