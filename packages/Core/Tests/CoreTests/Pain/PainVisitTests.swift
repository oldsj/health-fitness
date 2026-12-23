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

    /// "No running, but riding is fine" holds until something new is wrong.
    @Test func ridingDuringAStop() {
        func ride(
            _ ridingOK: Bool?, _ checkIns: [PainCheckIn] = [], _ change: (inout Visit) -> Void = { _ in }
        )
            -> RideLimit
        {
            var visit = visit
            visit.result = .noRunning(until: nil)
            visit.ridingOK = ridingOK
            change(&visit)
            let status = PainRecord(issue: shin, checkIns: checkIns, visits: [visit])
                .status(on: RandomHistory.day(15), log: DayLog(from: nil, through: RandomHistory.day(15)))
            #expect(status.state == .stop && status.limits.forbidsRuns)
            return status.limits.ride
        }
        #expect(ride(true) == .planned && ride(false) == .none && ride(nil) == .none)
        #expect(ride(true, [checkIn(15, 1)]) == .planned)
        #expect(ride(true, [checkIn(14, 1, [.gaveWay: 8])]) == .none, "a new sign")
        #expect(ride(true, [checkIn(14, 1, [.swelling: 8])]) == .none)
        #expect(ride(true, [checkIn(13, 1, [.swelling: 8]), checkIn(14, 1)]) == .planned)
        #expect(ride(true) { $0.signs = [] } == .none, "a sign they didn't look at")
        #expect(ride(true) { $0.date = RandomHistory.day(16) } == .none, "still to come")
        var after = checkIn(14, 1)
        after.moment = .afterSession(id: "ride")
        after.session = PainSession(id: "ride", day: RandomHistory.day(14), kind: .ride)
        after.during = PainLevel(5, at: RandomHistory.moment(14, 19))
        #expect(ride(true, [after]) == .none, "the last ride hurt")
    }

    /// The watch hears of an old visit late. It doesn't know what happened since, so no ride yet.
    @Test func ridingFromALateVisitWaitsForThePhone() {
        let day = RandomHistory.day(30)
        let log = DayLog(from: nil, through: day)
        var visit = visit
        visit.result = .noRunning(until: nil)
        visit.ridingOK = true
        let record = PainRecord(issue: shin)
        for (var record, wanted) in [
            (record, RideLimit.planned), (record.compacted(on: day, log: log), .none),
        ] {
            record.add(visits: [visit])
            let limits = record.status(on: day, log: log).limits
            #expect(limits.ride == wanted && limits.forbidsRuns)
        }
    }

    /// A healing bone closes without running only if there was none before it. Unknown isn't none.
    @Test func aHealingBoneNeedsToKnowThereWasNoRunning() {
        func state(_ usualWeekKm: Double?) -> PainState {
            var issue = shin
            issue.before = RunningBefore(usualWeekKm: usualWeekKm)
            var visit = visit
            visit.tissue = nil
            let day = RandomHistory.day(80)
            return PainRecord(issue: issue, checkIns: (1...80).map { checkIn($0, 0) }, visits: [visit])
                .status(on: day, log: DayLog(from: RandomHistory.opened, through: day)).state
        }
        #expect(state(0) == .resolved && state(nil) == .managed && state(20) == .managed)
    }

    /// A ride within limits doesn't bring speed back, and says nothing about the last lift.
    @Test func aRideIsNoRunAndNoLift() {
        func status(_ kinds: [PainSession.Kind], lastRide: Int = 1) -> PainStatus {
            var record = PainRecord(
                issue: PainIssue(
                    id: "shin", area: .knee, openedOn: RandomHistory.opened, signs: [:], tissueAnswer: .yes,
                    before: RunningBefore()))
            for (index, kind) in kinds.enumerated() {
                var next = checkIn(index + 1, 0)
                next.session = PainSession(day: RandomHistory.day(index), kind: kind)
                next.during = PainLevel(
                    index == kinds.count - 1 && kind == .ride ? lastRide : 1,
                    at: RandomHistory.moment(index + 1, 7))
                record.add(checkIns: [next])
            }
            let day = RandomHistory.day(kinds.count)
            return record.status(on: day, log: DayLog(from: nil, through: day))
        }
        func allowsSpeed(_ kinds: [PainSession.Kind]) -> Bool {
            !status(kinds).limits.blockedRuns.contains(.quality)
        }
        let lifts = Array(repeating: PainSession.Kind.lift, count: 5)
        #expect(allowsSpeed(lifts + [.run, .run, .run]) && !allowsSpeed(lifts + [.ride, .ride, .ride]))
        #expect(!allowsSpeed(lifts + [.run, .run, .ride]) && allowsSpeed(lifts + [.run, .ride, .run, .run]))
        #expect(status(lifts + [.lift, .ride, .ride], lastRide: 3).allowsWeightIncrease)
        #expect(!status(lifts + [.ride, .ride], lastRide: 5).allowsWeightIncrease, "over the limit")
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

    /// The watch corrects a visit to "no running". The phone hasn't heard of that when it takes the
    /// same visit back, so that only takes back what it knew.
    @Test func aWithdrawalDoesNotHideAnotherDevicesNoRunning() {
        let day = RandomHistory.day(25)
        let log = DayLog(from: nil, through: day)
        let issue = PainIssue(
            id: "issue", area: .knee, openedOn: RandomHistory.opened, signs: [:], tissueAnswer: .no,
            before: RunningBefore())
        let first = visit("a")
        let onWatch = visit("b", hour: 13, .noRunning(until: nil), replaces: "a")
        for hour in [12.5, 14] {
            let onPhone = visit("c", hour: hour, .withdrawn, replaces: "a")
            #expect(counted(first, onWatch, onPhone) == ["b"])
            var phone = PainRecord(issue: issue, visits: [first, onPhone])
            var watch = PainRecord(issue: issue, visits: [first, onWatch])
            #expect(phone.status(on: day, log: log).state != .stop)
            phone.add(visits: [onWatch])
            watch.add(visits: [onPhone])
            for record in [phone, watch, phone.compacted(on: day, log: log)] {
                #expect(record.status(on: day, log: log).cause == .toldNotToRun)
            }
            // Once it has been shown, it can be taken back too.
            let known = visit("d", hour: 15, .withdrawn, replaces: "b")
            #expect(counted(first, onWatch, onPhone, known).isEmpty)
        }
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
