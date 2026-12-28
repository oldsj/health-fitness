import Foundation
import Testing

@testable import Core

/// Every sign and what it does in every area, written out by hand from docs/recommendation.md. This
/// is the list that keeps someone from running on a serious injury, so change it only with the docs.
@Suite struct StopSigns {
    private static let everywhere = """
        foot back_of_heel ankle shin calf knee front_of_thigh back_of_thigh hip groin buttock lower_back \
        upper_back shoulder elbow wrist
        """
    private static let bone = "foot shin hip groin"
    private static let notBone = """
        back_of_heel ankle calf knee front_of_thigh back_of_thigh buttock lower_back upper_back shoulder \
        elbow wrist
        """
    private static let arms = "shoulder elbow wrist"

    /// `stops` also when someone looked at it the day before.
    private static let table: [(sign: String, areas: String, state: PainState, evenAfterAVisit: Bool)] = [
        ("cant_bear_weight", everywhere, .stop, true),
        ("limp_walking", everywhere, .stop, true),
        ("gave_way", everywhere, .stop, true),
        ("numbness", everywhere, .stop, true),
        ("pop", everywhere, .stop, true),
        ("big_swelling", everywhere, .stop, true),
        ("clot_signs", everywhere, .stop, true),
        ("severe_pain", everywhere, .stop, true),
        ("one_spot_on_bone", everywhere, .stop, false),
        ("pain_at_rest", everywhere, .stop, false),
        ("sharp_hop", everywhere, .stop, false),
        ("walking_hurts", bone, .stop, false),
        ("walking_hurts", notBone, .worse, false),
        ("limp_running", everywhere, .worse, false),
        ("swelling", everywhere, .worse, false),
        ("dull_hop", everywhere, .worse, false),
    ]

    private let day = RandomHistory.day(10)
    private let at = RandomHistory.moment(10, 7)

    private func areas(_ list: String) -> [BodyArea] {
        list.split(separator: " ").map { BodyArea(rawValue: String($0))! }
    }

    private func check(_ rules: DailyRules, _ area: BodyArea, _ state: PainState, _ place: String) {
        #expect(rules.pain[0].state == state, "\(place)")
        #expect(rules.limits.areas == [area: state == .stop ? .stop : .avoid], "\(place)")
        // A possible clot rules out all training, wherever the spot is.
        let isArm = areas(Self.arms).contains(area) && !rules.pain[0].isPossibleClot
        #expect(rules.limits.allowsNoRun == !isArm, "\(place)")
        #expect(rules.limits.forbidsRuns == (state == .stop && !isArm), "\(place)")
        #expect(rules.limits.blockedRuns.contains(.race) == !isArm, "\(place)")
    }

    @Test func everySignInEveryArea() {
        #expect(Set(Self.table.map(\.sign)) == Set(PainSign.allCases.map(\.rawValue)))
        #expect(Set(areas(Self.everywhere)) == Set(BodyArea.allCases))
        #expect(Set(areas(Self.bone + " " + Self.notBone)) == Set(BodyArea.allCases))

        let log = DayLog(from: RandomHistory.day(-60), through: day)
        for (name, list, state, evenAfterAVisit) in Self.table {
            let sign = PainSign(rawValue: name)!
            for area in areas(list) {
                func issue(_ signs: [PainSign], on opened: LocalDate) -> PainIssue {
                    PainIssue(
                        id: "i", area: area, openedOn: opened, signs: reports(signs, at: at),
                        tissueAnswer: .notSure, before: RunningBefore())
                }
                func checkIn(_ moment: PainCheckIn.Moment, _ pain: Int = 0) -> PainCheckIn {
                    PainCheckIn(
                        issueID: "i", day: day, moment: moment, thisMorning: PainLevel(pain, at: at),
                        signsAnswered: true, signs: reports([sign], at: at))
                }
                func rules(_ record: PainRecord) -> DailyRules {
                    DailyRules(DailyInput(day: day, log: log, pain: [record]))
                }
                let place = "\(name) \(area)"
                check(rules(PainRecord(issue: issue([sign], on: day))), area, state, "\(place), opened with")
                let older = issue([], on: RandomHistory.day(0))
                for moment in [PainCheckIn.Moment.morning, .afterSession(id: "x")] {
                    check(
                        rules(PainRecord(issue: older, checkIns: [checkIn(moment)])), area, state,
                        "\(place), \(moment)")
                }
                let visit = Visit(
                    id: "v", issueID: "i", date: RandomHistory.day(9), at: RandomHistory.moment(9, 12),
                    seenBy: .doctor, painThatDay: 6, result: .ok, signs: Set(PainSign.allCases))
                let seen = rules(PainRecord(issue: older, checkIns: [checkIn(.morning)], visits: [visit]))
                #expect((seen.pain[0].state == .stop) == evenAfterAVisit, "\(place), after a visit")
            }
        }
    }

    /// Pain of 7 or more is a stop sign without anyone ticking it.
    @Test func severeNumbersStop() {
        let log = DayLog(from: RandomHistory.day(-60), through: day)
        let issue = PainIssue(
            id: "i", area: .knee, openedOn: RandomHistory.day(0), signs: [:], tissueAnswer: .yes,
            before: RunningBefore())
        func state(_ during: Int?, _ morning: Int?) -> PainState {
            let checkIn = PainCheckIn(
                issueID: "i", day: day, moment: .morning, during: during.map { PainLevel($0, at: at) },
                thisMorning: morning.map { PainLevel($0, at: at) }, signsAnswered: false)
            return PainRecord(issue: issue, checkIns: [checkIn]).status(on: day, log: log).state
        }
        #expect(state(7, 0) == .stop && state(nil, 7) == .stop && state(10, nil) == .stop)
        #expect(state(6, 0) == .watch && state(nil, 6) == .worse)
        var had = issue
        had.alreadyHad = .init(
            since: RandomHistory.day(-30), trend: .steady, usualDuring: 7, usualMorning: 0)
        #expect(PainRecord(issue: had).status(on: had.openedOn, log: log).state == .stop)
    }

    /// Each of them rules out everything until a doctor says it's OK.
    @Test func everyEmergencySignEndsTraining() {
        let signs = [
            "chest_pain", "fainted", "short_of_breath", "chest_faint_or_breath", "back_nerves",
            "pain_with_effort", "almost_fainted", "racing_heart",
        ]
        #expect(signs == EmergencySign.allCases.map(\.rawValue))
        for name in signs {
            for daysAgo in [0, 1, 40] {
                let sign = EmergencySign(rawValue: name)!
                let reported = day.adding(days: -daysAgo)
                var input = DailyInput(day: day, log: DayLog(from: RandomHistory.day(-60), through: day))
                input.wellbeing.days = [
                    WellbeingDay(day: reported, emergencies: [sign: [Report(at: at, deviceID: "watch")]]),
                    WellbeingDay(day: day, feel: FeelAnswer(.fine, at: at.addingTimeInterval(3_600))),
                ]
                for isRaceDay in [false, true] {
                    input.isRaceDay = isRaceDay
                    let limits = DailyRules(input).limits
                    #expect(limits.blockedRuns == .all && limits.forbidsRuns, "\(name)")
                    #expect(limits.lift == .none && limits.forbidsLifts && limits.liftNeeds == nil, "\(name)")
                    #expect(limits.ride == .none && !limits.allowsWalk, "\(name)")
                }
            }
        }
    }
}
