import Foundation
import Testing

@testable import Core

/// The edges of quiet signs and of taking a sign back.
@Suite struct PainVisitTests {
    private let shin = PainIssue(
        id: "shin", area: .shin, openedOn: RandomHistory.opened,
        signs: reports([.oneSpotOnBone], at: RandomHistory.start), tissueAnswer: .no,
        before: RunningBefore())
    /// Day 10, pain 2: looked at the sore spot on the bone.
    private let visit = Visit(
        id: "visit", issueID: "shin", date: RandomHistory.day(10), at: RandomHistory.moment(10, 12),
        seenBy: .doctor, painThatDay: 2, result: .ok, tissue: .muscle, signs: [.oneSpotOnBone])

    private func checkIn(
        _ day: Int, _ pain: Int?, _ signs: [PainSign: Double] = [:], by device: String = "phone",
        takenBack: Bool = false
    ) -> PainCheckIn {
        PainCheckIn(
            issueID: "shin", day: RandomHistory.day(day), moment: .morning,
            thisMorning: pain.map { PainLevel($0, at: RandomHistory.moment(day, 7)) }, signsAnswered: true,
            signs: signs.mapValues {
                [
                    Report(
                        at: RandomHistory.moment(day, $0), deviceID: device,
                        cleared: takenBack ? mistake(at: RandomHistory.moment(day, 20)) : nil)
                ]
            })
    }

    private func state(_ day: Int, _ checkIns: [PainCheckIn]) -> PainState {
        PainRecord(issue: shin, checkIns: checkIns, visits: [visit])
            .status(on: RandomHistory.day(day), log: DayLog(from: nil, through: RandomHistory.day(day))).state
    }

    @Test func aSignStaysQuietFor28Days() {
        #expect(state(37, [checkIn(37, 1, [.oneSpotOnBone: 7])]) != .stop)
        #expect(state(38, [checkIn(38, 1, [.oneSpotOnBone: 7])]) == .stop)
    }

    @Test func aSignCountsAgainWithTwoMorePain() {
        #expect(state(15, [checkIn(15, 3, [.oneSpotOnBone: 7])]) != .stop)
        #expect(state(15, [checkIn(15, 4, [.oneSpotOnBone: 7])]) == .stop)
        #expect(state(15, [checkIn(15, nil, [.oneSpotOnBone: 7])]) == .stop, "pain unknown")
        #expect(state(15, [checkIn(15, 0, [.painAtRest: 7])]) == .stop, "not one they looked at")
    }

    /// The phone's mis-tap is taken back. The watch's own report isn't, whether it was made
    /// before or after, because the phone hadn't shown it.
    @Test func takingASignBackLeavesTheOtherReport() {
        let phone = checkIn(15, 1, [.gaveWay: 8], takenBack: true)
        #expect(state(15, [phone]) != .stop)
        #expect(state(15, [checkIn(15, 1, [.gaveWay: 8]), phone]) != .stop)
        for hour in [7.0, 8, 9] {
            let watch = checkIn(15, 1, [.gaveWay: hour], by: "watch")
            #expect(state(15, [phone, watch]) == .stop)
            #expect(state(15, [watch, phone]) == .stop)
            let both = checkIn(15, 1, [.gaveWay: hour], by: "watch", takenBack: true)
            #expect(state(15, [watch, phone, both]) != .stop)
        }
    }

    /// The visit on day 10 can't have looked at what was added to the opening on day 11.
    @Test func aVisitDoesNotCoverAnOpeningSignAddedLater() {
        var issue = shin
        issue.signs[.gaveWay] = [Report(at: RandomHistory.moment(9, 12), deviceID: "phone")]
        var visit = visit
        visit.signs = Set(PainSign.allCases)
        func state() -> PainState {
            PainRecord(issue: issue, visits: [visit])
                .status(on: RandomHistory.day(15), log: DayLog(from: nil, through: RandomHistory.day(15)))
                .state
        }
        #expect(state() != .stop)
        issue.signs[.gaveWay]?.append(Report(at: RandomHistory.moment(11, 12), deviceID: "phone"))
        #expect(state() == .stop)
    }

    /// Being better, or a doctor's OK tapped on the sign itself, is not a visit.
    @Test func onlyAMistakeTakesASignBack() {
        for reason in Report.Clearing.Reason.allCases {
            var sign = checkIn(15, 1)
            let cleared = Report.Clearing(
                reason, day: RandomHistory.day(15), at: RandomHistory.moment(15, 9))
            sign.signs = [
                .gaveWay: [Report(at: RandomHistory.moment(15, 8), deviceID: "x", cleared: cleared)]
            ]
            #expect((state(15, [sign]) == .stop) == (reason != .mistake))
        }
    }
}

/// Which visits count, with corrections from two devices and to other issues.
@Suite struct VisitCorrections {
    private func visit(
        _ id: String, on issue: String = "issue", day: Int = 20, hour: Double = 12,
        _ result: Visit.Result = .ok, replaces: String? = nil
    ) -> Visit {
        Visit(
            id: id, issueID: issue, date: RandomHistory.day(day), at: RandomHistory.moment(day, hour),
            seenBy: .doctor, painThatDay: 1, result: result, signs: Set(PainSign.allCases), replaces: replaces
        )
    }

    private func counted(_ visits: Visit...) -> Set<String> {
        let ids = Set(Visit.counted(visits).map(\.id))
        #expect(Set(Visit.counted(visits.reversed() + visits).map(\.id)) == ids)
        return ids
    }

    @Test func aVisitAndItsCorrectionsCountAsOne() {
        let first = visit("a")
        #expect(counted(first, visit("b")) == ["a", "b"])
        #expect(counted(first, visit("b", hour: 13, replaces: "a")) == ["b"])
        #expect(counted(first, visit("b", hour: 11, replaces: "a")) == ["b"], "the other clock is behind")
        #expect(counted(first, visit("b", hour: 13, .withdrawn, replaces: "a")).isEmpty)
        // Corrected on both devices, then one of those again.
        let two = [visit("b", hour: 13, replaces: "a"), visit("c", hour: 14, replaces: "a")]
        #expect(counted(first, two[0], two[1]) == ["c"])
        #expect(counted(first, two[0], two[1], visit("d", hour: 15, replaces: "b")) == ["d"])
        #expect(counted(two[0], two[1]) == ["c"], "the first one hasn't arrived yet")
        #expect(counted(visit("a", .noRunning(until: nil), replaces: "a")) == ["a"], "names itself")
    }

    /// The first visit looked at the sign, and its correction didn't. A watch that has the first
    /// one built in stays stopped, whenever the correction says the visit was.
    @Test func aCorrectionThatCoversLessBringsTheSignBack() {
        let log = DayLog(from: nil, through: RandomHistory.day(40))
        let issue = PainIssue(
            id: "issue", area: .knee, openedOn: RandomHistory.opened,
            signs: reports([.gaveWay], at: RandomHistory.start), tissueAnswer: .no, before: RunningBefore())
        func state(_ record: PainRecord) -> PainState {
            record.status(on: RandomHistory.day(40), log: log).state
        }
        let record = PainRecord(issue: issue, visits: [visit("a", day: 3)])
        #expect(state(record) != .stop)
        for day in [3, 30, 40] {
            var less = visit("b", day: day, hour: 13, replaces: "a")
            less.signs = [.painAtRest]
            for var record in [record, record.compacted(on: RandomHistory.day(40), log: log)] {
                record.add(visits: [less])
                #expect(state(record) == .stop, "day \(day)")
                record = record.compacted(on: RandomHistory.day(40), log: log)
                #expect(state(record) == .stop, "day \(day), compacted again")
            }
        }
    }

    /// The issue a visit is moved away from loses its OK, also on a watch that has it built in.
    @Test func aMovedOrWithdrawnVisitTakesItsOKAlong() {
        for seed in RandomHistory.seeds {
            let history = RandomHistory(seed: seed, days: 20...45, visits: false, signs: false)
            var stopped = history
            stopped.issue.signs = reports([.gaveWay], at: RandomHistory.start)
            let ok = visit("ok", day: 3)
            func state(_ record: PainRecord) -> PainState {
                record.status(on: history.day, log: history.log).state
            }
            var record = stopped.record
            record.add(visits: [ok])
            let copy = record.compacted(on: history.day, log: history.log)
            for correction in [
                visit("new", on: "other", day: 3, hour: 13, replaces: "ok"),
                visit("new", day: 3, hour: 13, .withdrawn, replaces: "ok"),
            ] {
                var (full, short, early) = (record, copy, stopped.record)
                full.add(visits: [correction])
                #expect(
                    full.status(on: history.day, log: history.log)
                        == stopped.record.status(on: history.day, log: history.log))
                #expect(state(full) == .stop, "seed \(seed)")
                short.add(visits: [correction])
                #expect(state(short) == .stop, "seed \(seed)")
                // The correction arrives first.
                early.add(visits: [correction])
                early = early.compacted(on: history.day, log: history.log)
                early.add(visits: [ok])
                #expect(state(early) == .stop, "seed \(seed)")
            }
            // And the other issue gets it.
            var other = stopped
            other.issue.id = "issue"
            var moved = other.record
            moved.add(visits: [
                visit("ok", on: "wrong", day: 3), visit("new", day: 3, hour: 13, replaces: "ok"),
            ])
            var direct = other.record
            direct.add(visits: [visit("new", day: 3, hour: 13)])
            #expect(state(moved) == state(direct), "seed \(seed)")
        }
    }
}
