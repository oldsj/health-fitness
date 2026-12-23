import Foundation
import Testing

@testable import Core

/// The edges of quiet signs and of taking a sign back.
@Suite struct PainVisitTests {
    private let shin = PainIssue(
        id: "shin", area: .shin, openedOn: RandomHistory.opened, signs: [.oneSpotOnBone], tissueAnswer: .no,
        before: RunningBefore())
    /// Day 10, pain 2: looked at the sore spot on the bone.
    private let visit = Visit(
        id: "visit", issueID: "shin", date: RandomHistory.day(10), at: RandomHistory.moment(10, 12),
        seenBy: .doctor, painThatDay: 2, result: .ok, tissue: .muscle, signs: [.oneSpotOnBone])

    private func checkIn(
        _ day: Int, _ pain: Int?, _ signs: [PainSign: Double] = [:], takenBack: [PainSign: Double] = [:]
    ) -> PainCheckIn {
        PainCheckIn(
            issueID: "shin", day: RandomHistory.day(day), moment: .morning,
            thisMorning: pain.map { PainLevel($0, at: RandomHistory.moment(day, 7)) }, signsAnswered: true,
            signs: signs.mapValues { RandomHistory.moment(day, $0) },
            takenBack: takenBack.mapValues { RandomHistory.moment(day, $0) })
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

    /// The phone's mis-tap is taken back. The watch's own report, made later, isn't.
    @Test func takingASignBackLeavesALaterReport() {
        let phone = checkIn(15, 1, [.gaveWay: 7], takenBack: [.gaveWay: 7.1])
        let watch = checkIn(15, 1, [.gaveWay: 9])
        #expect(state(15, [phone]) != .stop)
        #expect(state(15, [phone, watch]) == .stop)
        #expect(state(15, [watch, phone]) == .stop)
        #expect(state(15, [watch, phone, checkIn(15, 1, takenBack: [.gaveWay: 9.1])]) != .stop)
    }
}
