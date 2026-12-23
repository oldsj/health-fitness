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

    /// The phone says 8, and the watch 2 half an hour later without having seen that.
    @Test func aLowerAnswerDoesNotHideSeverePain() {
        func morning(_ pain: Int, hour: Double, _ signs: [PainSign: [Report]] = [:]) -> PainCheckIn {
            var checkIn = checkIn(15, pain)
            checkIn.thisMorning!.at = RandomHistory.moment(15, hour)
            checkIn.signs = signs
            return checkIn
        }
        let (phone, watch) = (morning(8, hour: 7), morning(2, hour: 7.5))
        #expect(state(15, [phone, watch]) == .stop && state(15, [watch, phone]) == .stop)
        // Stored beside the number, it survives when the two were merged before.
        let report = Report(at: RandomHistory.moment(15, 7), deviceID: "phone")
        #expect(state(15, [morning(2, hour: 7.5, [.severePain: [report]])]) == .stop)
        // A real mis-tap: the number is put right, and its report taken back.
        var back = report
        back.cleared = mistake(at: RandomHistory.moment(15, 8))
        #expect(state(15, [phone, morning(2, hour: 8, [.severePain: [back]])]) != .stop)
        #expect(state(15, [morning(8, hour: 7, [.severePain: [back]])]) == .stop, "the number still says 8")
        // Both numbers of a check-in count, not only the higher one: this morning's came after.
        var both = checkIn(10, 7)
        both.during = PainLevel(9, at: RandomHistory.moment(10, 7))
        both.thisMorning!.at = RandomHistory.moment(10, 20)
        #expect(state(10, [both]) == .stop)
    }

    /// After that it takes a visit, because a mis-tap and a sore spot that feels fine look the same.
    @Test func aMistapIsTakenBackTheSameDayOrTheNext() {
        for (days, isStop) in [(0, false), (1, false), (2, true), (9, true)] {
            var sign = checkIn(15, 1)
            let cleared = Report.Clearing(
                .mistake, day: RandomHistory.day(15 + days), at: RandomHistory.moment(15 + days, 20))
            sign.signs = [
                .gaveWay: [Report(at: RandomHistory.moment(15, 8), deviceID: "x", cleared: cleared)]
            ]
            #expect((state(24, [sign]) == .stop) == isStop, "\(days) days later")
        }
        // Added by mistake to an older check-in, and taken back at once.
        var older = checkIn(12, 1)
        let at = RandomHistory.moment(20, 8)
        older.signs = [
            .gaveWay: [
                Report(
                    at: at, deviceID: "x",
                    cleared: .init(.mistake, day: RandomHistory.day(20), at: at.addingTimeInterval(60)))
            ]
        ]
        #expect(state(24, [older]) != .stop)
    }

    /// A run at 10 PM, rated after midnight. It was over the limit and hadn't settled by morning.
    @Test func anEveningCheckInAfterMidnightIsAboutTheRun() {
        let tendon = PainIssue(
            id: "shin", area: .knee, openedOn: RandomHistory.opened, signs: [:], tissueAnswer: .yes,
            before: RunningBefore())
        for (savedOn, hour) in [(20, 23), (21, 0.5)] {
            var after = checkIn(savedOn, nil)
            after.moment = .afterSession(id: "run")
            after.session = PainSession(id: "run", day: RandomHistory.day(20), kind: .run)
            after.during = PainLevel(5, at: RandomHistory.moment(savedOn, hour))
            let status = PainRecord(issue: tendon, checkIns: [checkIn(20, 1), after, checkIn(21, 3)])
                .status(
                    on: RandomHistory.day(21), log: DayLog(from: nil, through: RandomHistory.day(21)))
            #expect(status.state == .worse && status.cause == .overLimitNotSettled, "saved on \(savedOn)")
        }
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

    /// Two edits that hadn't seen each other: no running, then withdrawn, then OK, whichever was last.
    @Test func theStrictestOfTwoUnseenEditsCounts() {
        let first = visit("a")
        for hour in [12.5, 14] {
            let ok = visit("ok", hour: hour, replaces: "a")
            let gone = visit("gone", hour: hour, .withdrawn, replaces: "a")
            let told = visit("told", hour: 13, .noRunning(until: nil), replaces: "a")
            #expect(counted(first, told, ok) == ["told"], "the other only changed the pain number")
            #expect(counted(first, told, gone) == ["told"])
            #expect(counted(first, visit("b", hour: 13, replaces: "a"), gone).isEmpty)
            let sooner = visit(
                "sooner", hour: hour, .noRunning(until: RandomHistory.day(30)), replaces: "a")
            #expect(counted(first, told, sooner) == ["told"])
            // Once it has been shown, it can be taken back too.
            #expect(counted(first, told, gone, visit("d", hour: 15, .withdrawn, replaces: "told")).isEmpty)
        }
    }

    /// The first visit looked at the sign, and its correction didn't. Or it was about another sore
    /// spot, or never happened.
    @Test func aCorrectionTakesTheOKAlong() {
        let log = DayLog(from: nil, through: RandomHistory.day(40))
        func state(on issue: String = "issue", _ visits: Visit...) -> PainState {
            let issue = PainIssue(
                id: issue, area: .knee, openedOn: RandomHistory.opened,
                signs: reports([.gaveWay], at: RandomHistory.start), tissueAnswer: .no,
                before: RunningBefore())
            return PainRecord(issue: issue, visits: visits).status(on: RandomHistory.day(40), log: log).state
        }
        let ok = visit("a", day: 3)
        #expect(state(ok) == .watch)
        var less = visit("b", day: 30, hour: 13, replaces: "a")
        less.signs = [.painAtRest]
        #expect(state(ok, less) == .stop)
        #expect(state(ok, visit("b", day: 3, hour: 13, .withdrawn, replaces: "a")) == .stop)
        let moved = visit("b", on: "other", day: 3, hour: 13, replaces: "a")
        #expect(state(ok, moved) == .stop && state(on: "other", ok, moved) == .watch)
    }
}
