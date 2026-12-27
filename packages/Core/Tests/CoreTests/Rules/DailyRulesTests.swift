import Foundation
import Testing

@testable import Core

private func night(
    hrv: (Double, base: Double, sd: Double), heart: (Double, base: Double, sd: Double),
    hours: Double = 7.5, before: [Double] = [7.5, 7.5, 7.5], yesterday: (hrv: Double, heart: Double)? = nil,
    on day: LocalDate = today
) -> RecoveryReport {
    let baselines = RecoveryBaselines(
        rmssd: Baseline(mean: Foundation.log(hrv.base), sd: hrv.sd, nights: 40), sdnn: nil,
        heartRate: Baseline(mean: heart.base, sd: heart.sd, nights: 40),
        sleep: Baseline(mean: 7.5, sd: 1, nights: 40))
    let yesterday = yesterday.flatMap {
        RecoveryScore(
            night: NightValues(
                day: day.adding(days: -1), hoursAsleep: 7, rmssd: $0.hrv, sdnn: nil,
                sleepingHeartRate: $0.heart), baselines: baselines)
    }
    return RecoveryReport(
        at: LocalMoment(day: day, hour: 7),
        lastNight: NightValues(
            day: day, hoursAsleep: hours, rmssd: hrv.0, sdnn: nil, sleepingHeartRate: heart.0),
        history: RecoveryHistory(
            baselines: baselines,
            recentNights: before.enumerated().map { index, hours in
                NightValues(
                    day: day.adding(days: -1 - index), hoursAsleep: hours, rmssd: nil, sdnn: nil,
                    sleepingHeartRate: nil)
            }, recentScores: [yesterday].compactMap(\.self)))
}

private let good = night(hrv: (47, 45, 0.16), heart: (57, 58, 2.2), hours: 7.4)
/// 3 runs a week, longest 12 km two weeks ago.
private let steady = [
    run(2, 6), run(5, 5), run(7, 9), run(9, 6), run(14, 12), run(16, 6), run(19, 5), run(21, 9),
]

private func input(
    _ runs: [Run] = steady, _ lifts: [Lift] = [], recovery: RecoveryReport? = good, feel: Feel? = .fine
) -> DailyInput {
    var input = DailyInput(day: today, log: log(runs, lifts))
    input.recovery = recovery
    if let feel {
        input.wellbeing.days = [WellbeingDay(day: today, feel: FeelAnswer(feel, at: at("2026-02-20 07:00")))]
    }
    return input
}

private func soreSpot(
    _ area: BodyArea, _ answer: TissueAnswer = .no, signs: Set<PainSign> = [],
    had: PainIssue.AlreadyHad? = nil,
    openedAgo: Int = 0, _ days: DayLog, checkIns: [(ago: Int, during: Int?, morning: Int)] = []
) -> PainRecord {
    let opened = today.adding(days: -openedAgo)
    return PainRecord(
        issue: PainIssue(
            id: "\(area)", area: area, openedOn: opened, signs: reports(signs, at: at("2026-02-20 06:00")),
            tissueAnswer: answer, alreadyHad: had,
            before: days.runningBefore(opened)),
        checkIns: checkIns.map {
            let when = at("2026-02-20 07:00").addingTimeInterval(Double(-$0.ago) * 86_400)
            return PainCheckIn(
                issueID: "\(area)", day: today.adding(days: -$0.ago), moment: .morning,
                during: $0.during.map { PainLevel($0, at: when) },
                thisMorning: PainLevel($0.morning, at: when),
                signsAnswered: true)
        })
}

extension DailyRules {
    fileprivate var ids: [RuleID] { fired.map(\.rule) }
}

/// The rule part of the day examples in docs/recommendation.md. What the week then looks like is
/// step 3's.
@Suite struct DayExamples {
    @Test func normalQualityDay() {
        let rules = DailyRules(input())
        #expect(rules.ids == [.distanceCap])
        #expect(rules.limits.blockedRuns.isEmpty && rules.limits.lift == .normal)
        #expect(rules.caution.points == 0 && rules.missing.isEmpty)
    }

    @Test func aLowMorningNeedsASecondSign() {
        let low = night(hrv: (30, 35, 0.20), heart: (63.5, 62, 1.8))
        #expect(DailyRules(input(recovery: low)).ids == [.distanceCap])
        let rules = DailyRules(input(recovery: low, feel: .tired))
        #expect(rules.caution.signs == [.recovery(.recoveryLow), .tired])
        #expect(rules.ids.first == .takeItEasy)
        #expect(rules.limits.blockedRuns == .hard && rules.limits.lift == .light)
        // A short night on top is in the same score.
        let short = night(hrv: (30, 35, 0.20), heart: (63.5, 62, 1.8), hours: 5.5)
        #expect(DailyRules(input(recovery: short)).caution.signs == [.recovery(.recoveryVeryLow)])
        #expect(DailyRules(input(recovery: short)).ids.first == .takeItEasy)
    }

    /// Short sleep makes a day easier only together with something else.
    @Test func shortSleepAloneKeepsThePlan() {
        func rules(_ hrv: Double, _ hours: Double, _ before: [Double], _ feel: Feel = .fine) -> DailyRules {
            DailyRules(
                input(
                    recovery: night(
                        hrv: (hrv, 45, 0.16), heart: (58, 58, 2.2), hours: hours, before: before),
                    feel: feel))
        }
        let usual = [7.5, 7.5, 7.5]
        let short = [6.4, 6.2, 6.3]
        #expect(rules(45, 5.5, usual).caution.points == 0, "one short night")
        // Under 4.5 hours the score is low, so any other sign makes the day easy.
        #expect(rules(45, 4.3, usual).caution.signs == [.recovery(.recoveryLow)])
        #expect(rules(45, 4.3, usual).ids == [.distanceCap])
        #expect(rules(45, 4.3, usual, .tired).ids.first == .takeItEasy)
        // Four short nights: the plan with normal heart measures, easy with a somewhat low HRV.
        #expect(rules(45, 6, short).ids == [.distanceCap])
        #expect(rules(40, 6, short).ids.first == .takeItEasy)
        #expect(rules(40, 7.5, usual).ids == [.distanceCap])
    }

    /// Nothing about the heart: sleep counts as one sign at most, and a quality run needs "fine".
    @Test func sleepAloneIsNeverAnAllClear() {
        func rules(_ hours: Double, _ feel: Feel?) -> DailyRules {
            let history = RecoveryHistory(
                baselines: RecoveryBaselines(
                    rmssd: nil, sdnn: nil, heartRate: nil, sleep: Baseline(mean: 7.5, sd: 1, nights: 40)),
                recentNights: [], recentScores: [])
            let last = NightValues(
                day: today, hoursAsleep: hours, rmssd: nil, sdnn: nil, sleepingHeartRate: nil)
            return DailyRules(
                input(
                    recovery: RecoveryReport(
                        at: LocalMoment(day: today, hour: 7), lastNight: last, history: history), feel: feel))
        }
        #expect(rules(8, .fine).ids == [.distanceCap])
        #expect(rules(8, nil).limits.blockedRuns == .quality)
        #expect(rules(8, nil).missing == [.recoveryScore, .feel])
        #expect(rules(3, .fine).caution.signs == [.recovery(.recoveryLow)])
        #expect(rules(3, .fine).ids == [.distanceCap])
        #expect(rules(3, .tired).ids.first == .takeItEasy)
    }

    @Test func veryLowTwoMorningsRunning() {
        let bad = night(
            hrv: (49, 70, 0.22), heart: (52.5, 49, 2), yesterday: (52.2, 52))
        let rules = DailyRules(input(recovery: bad))
        #expect(rules.caution.points == 4)
        #expect(rules.ids.first == .runDown && !rules.ids.contains(.takeItEasy))
        #expect(rules.limits.allowsNoRun && rules.limits.lift == .none)
        #expect(rules.limits.ride == .none && rules.limits.allowsWalk && !rules.limits.forbidsRuns)
    }

    @Test func aManagedNiggleKeepsTheLongRun() {
        var day = input()
        let checkIns = stride(from: 20, through: 0, by: -2).map { (ago: $0, during: Int?(3), morning: 1) }
        day.pain = [soreSpot(.knee, .yes, openedAgo: 21, day.log, checkIns: checkIns)]
        let rules = DailyRules(day)
        #expect(rules.pain[0].state == .managed)
        #expect(rules.caution.points == 0)
        #expect(!rules.limits.blockedRuns.contains(.long))
        #expect(rules.limits.noHills)
        #expect(abs(rules.runCapKm - 12.6) < 1e-9)
        #expect(DistanceUnit.km.roundedDown(km: rules.limits.km(planned: 14)) == 12.5)
    }

    @Test func gettingWorse() {
        var day = input()
        day.pain = [
            soreSpot(.knee, signs: [.swelling], openedAgo: 0, day.log, checkIns: [(0, 4, 4)])
        ]
        let rules = DailyRules(day)
        #expect(rules.ids.first == .gettingWorse)
        #expect(rules.limits.allowsNoRun && !rules.limits.forbidsRuns)
        #expect(rules.limits.lift == .normal && rules.limits.liftNeeds?.areas == [.knee: .avoid])
        day.isRaceDay = true
        #expect(DailyRules(day).limits.blockedRuns == .all && !DailyRules(day).limits.forbidsRuns)
    }

    @Test func stopAndSeeSomeone() {
        var day = input()
        day.pain = [soreSpot(.foot, signs: [.oneSpotOnBone, .painAtRest], day.log)]
        for isRaceDay in [false, true] {
            day.isRaceDay = isRaceDay
            let rules = DailyRules(day)
            #expect(rules.ids.first == .stop)
            #expect(rules.limits.blockedRuns == .all && rules.limits.forbidsRuns)
            #expect(rules.limits.lift == .normal && rules.limits.liftNeeds?.areas == [.foot: .stop])
        }
    }

    @Test func aHighRatioAloneDoesNotBlockButTheCapDoes() throws {
        let runs =
            [(6, 5), (5, 7), (3, 3), (9, 7), (14, 8), (17, 7), (20, 8), (23, 7), (26, 8)].map { run($0, $1) }
        var day = input(runs)
        day.plannedKm = 8.8
        let rules = DailyRules(day)
        #expect(abs(try #require(rules.acwr) - 1.6) < 0.05)
        #expect(rules.caution.points == 1)
        #expect(rules.ids == [.distanceCap])
        #expect(DistanceUnit.km.roundedDown(km: rules.limits.km(planned: 12)) == 8.5)
    }

    @Test func anUnplannedLiftYesterday() {
        let rules = DailyRules(input(steady, [lift(1, .unknown, isFromOtherApp: true)]))
        #expect(rules.ids == [.spacing, .distanceCap])
        #expect(rules.limits.blockedRuns == .hard && !rules.limits.forbidsRuns)
    }
}

@Suite struct DailyRuleTests {
    @Test func spacingAndRest() {
        #expect(DailyRules(input(steady + [run(1, 8, .long)])).fired[0].reasons == [.hardRunYesterday])
        #expect(DailyRules(input(steady + [run(1, 8)])).ids == [.distanceCap])
        let row = DailyRules(input((1...6).map { run($0, 5) }))
        #expect(row.ids.first == .restDue && row.limits.allowsNoRun && row.limits.lift == .none)
    }

    @Test func painRemovesTheRightThings() {
        // An arm doesn't touch running.
        var day = input()
        day.pain = [soreSpot(.elbow, signs: [.numbness], day.log)]
        let arm = DailyRules(day)
        #expect(arm.limits.blockedRuns.isEmpty && !arm.limits.forbidsRuns)
        #expect(arm.limits.liftNeeds?.areas == [.elbow: .stop])
        // Two sore spots: the strictest of both, and one caution point.
        day.pain = [soreSpot(.calf, .notSure, day.log), soreSpot(.knee, signs: [.swelling], day.log)]
        let both = DailyRules(day)
        #expect(both.ids.prefix(1) == [.gettingWorse] && both.ids.contains(.painLimits))
        #expect(both.limits.allowsNoRun && both.caution.points == 1)
        #expect(both.limits.areas == [.calf: .goEasy, .knee: .avoid])
        // Reported on the watch, which can't describe it.
        var new = input()
        new.hasNewSoreSpot = true
        #expect(DailyRules(new).limits.blockedRuns == .all && !DailyRules(new).limits.forbidsRuns)
    }

    /// One doctor allows shorter runs, the other fewer.
    @Test func theStrictestLimitWins() {
        var day = input()
        func spot(_ area: BodyArea, _ limits: Visit.Limits) -> PainRecord {
            var spot = soreSpot(area, .yes, openedAgo: 10, day.log)
            spot.add(visits: [
                Visit(
                    id: "\(area)", issueID: "\(area)", date: today.adding(days: -8),
                    at: at("2026-02-12 12:00"), seenBy: .physio, painThatDay: 1, result: .ok, limits: limits,
                    signs: [])
            ])
            return spot
        }
        let knee = spot(.knee, .init(longestRunKm: 5, runsPerWeek: 4))
        let calf = spot(.calf, .init(longestRunKm: 8, runsPerWeek: 3))
        for spots in [[knee, calf], [calf, knee]] {
            day.pain = spots
            let limits = DailyRules(day).limits
            #expect(limits.maxRunKm == 5 && limits.runsPerWeek == 3 && limits.km(planned: 12) == 5)
        }
    }

    @Test func aRaceIsOnlyStoppedByWhatMatters() {
        let bad = night(hrv: (49, 70, 0.22), heart: (52.5, 49, 2), hours: 4, yesterday: (52.2, 52))
        var day = input((1...7).map { run($0, 5, .quality) }, recovery: bad, feel: .tired)
        day.isRaceDay = true
        #expect(DailyRules(day).fired.isEmpty)
        #expect(DailyRules(day).caution.points >= 4, "still counted, but a race ignores them")
        // A sore spot in `watch` doesn't shorten it either, but still counts for a lift.
        var sore = day
        sore.pain = [soreSpot(.knee, .no, day.log)]
        #expect(DailyRules(sore).ids == [.painLimits])
        #expect(DailyRules(sore).limits.areas == [.knee: .goEasy])
        #expect(DailyRules(sore).limits.blockedRuns.isEmpty && DailyRules(sore).limits.km(planned: 21) == 21)
        day.wellbeing.days[0].ill = [Report(at: at("2026-02-20 08:00"), deviceID: "watch")]
        #expect(DailyRules(day).ids == [.ill])
        #expect(DailyRules(day).limits.blockedRuns.contains(.race) && !DailyRules(day).limits.forbidsRuns)
    }

    @Test func theLastDaysBeforeARace() {
        let ways: [(Int, LiftLimit)] = [(8, .normal), (7, .light), (3, .light), (2, .none), (1, .none)]
        for (days, lift) in ways {
            var day = input()
            day.daysToRace = days
            let rules = DailyRules(day)
            #expect(rules.limits.lift == lift, "\(days) days before")
            #expect(rules.ids.contains(.raceWeek) == (days <= 7))
        }
    }

    @Test func weekCapsLeaveWhatIsLeft() {
        // 17 days off after 20 km weeks: half of that, and 4 km are done.
        let runs = (0..<4).map { run(20 + $0 * 7, 20) } + [run(2, 4)]
        let rules = DailyRules(input(runs))
        #expect(rules.ids.contains(.backFromBreak))
        #expect(rules.limits.maxWeekKm == 10 && rules.limits.maxRunKm == 6)
        #expect(rules.limits.blockedRuns.contains(.quality))
    }

    @Test func aNewShinSpotHalvesTheWeekFromNowOn() {
        // 26 km in each of the last 4 weeks. That was before it hurt, so it isn't held against today.
        let before = (0..<4).flatMap { [run(1 + $0 * 7, 8), run(3 + $0 * 7, 9), run(5 + $0 * 7, 9)] }
        func limits(_ later: [Run], openedAgo: Int) -> Limits {
            let days = log(before.map { run(today.days(since: $0.day) + openedAgo, $0.km) } + later)
            let checkIns = (0..<openedAgo).map { (ago: $0, during: Int?.none, morning: 1) }
            let spot = soreSpot(.shin, .yes, openedAgo: openedAgo, days, checkIns: checkIns)
            return spot.status(on: today, log: days).limits
        }
        #expect(limits([], openedAgo: 1).maxWeekKm == 13)
        #expect(limits([], openedAgo: 1).maxRunKm == 13)
        #expect(limits([], openedAgo: 0).allowsNoRun, "a day between runs")
        #expect(limits([run(4, 5), run(2, 5)], openedAgo: 5).maxRunKm == 3)
        #expect(limits([run(4, 6), run(2, 7)], openedAgo: 5).allowsNoRun)
    }

    @Test func aVisitsRunsPerWeekHoldToday() {
        func status(_ runs: [Run]) -> Limits {
            let days = log(runs)
            var spot = soreSpot(.knee, .yes, openedAgo: 10, days)
            let date = today.adding(days: -8)
            spot.add(visits: [
                Visit(
                    id: "v", issueID: "knee", date: date, at: at("2026-02-12 12:00"), seenBy: .physio,
                    painThatDay: 1, result: .ok, limits: .init(runsPerWeek: 2), signs: [])
            ])
            return spot.status(on: today, log: days).limits
        }
        #expect(!status([run(2, 5), run(8, 5)]).allowsNoRun)
        #expect(status([run(2, 5), run(6, 5)]).allowsNoRun)
    }

    /// Which rules rule out a planned ride, and which any ride.
    @Test func ridesAndWalks() {
        func limits(_ change: (inout DailyInput) -> Void = { _ in }) -> Limits {
            var day = input()
            change(&day)
            return DailyRules(day).limits
        }
        #expect(limits().ride == .planned && limits().allowsWalk)
        let chest: [EmergencySign: [Report]] = [
            .chestPain: [Report(at: at("2026-02-20 07:00"), deviceID: "phone")]
        ]
        let emergency = limits { $0.wellbeing.days[0].emergencies = chest }
        #expect(emergency.ride == .none && !emergency.allowsWalk)
        let ill = limits { $0.wellbeing.days[0].ill = chest[.chestPain]! }
        #expect(ill.ride == .none && !ill.allowsWalk)
        let done = limits { $0.isDone = true }
        #expect(done.ride == .optional && done.allowsWalk)
        #expect(limits { $0.log = log((1...6).map { run($0, 5) }) }.ride == .optional, "rest due")
        #expect(limits { $0.log = log([run(1, 10, .race)]) }.ride == .optional)
        #expect(limits { $0.log = log([run(2, 10, .race)]) }.ride == .planned, "easy days after a race")
        #expect(limits { $0.log = log([run(1, 10, .long)]) }.ride == .planned, "spacing leaves rides")
        let tired = limits {
            $0.recovery = night(hrv: (30, 35, 0.20), heart: (63.5, 62, 1.8), hours: 5.5)
        }
        #expect(tired.lift == .light && tired.ride == .planned)
        #expect(limits { $0.hasNewSoreSpot = true }.ride == .none)
        // A hard ride is like a hard run for the day after.
        let hard = Ride(id: "ride", day: today.adding(days: -1), minutes: 40, effort: Effort(8))
        #expect(limits { $0.log.add(rides: [hard]) }.blockedRuns == .hard)
    }

    /// A swim, a class or a match is training. It is no run, ride or lift, and adds no distance.
    @Test func anotherSportIsTrainingAndNothingElse() {
        func other(_ ago: Int, _ minutes: Double, _ effort: Double?) -> OtherWorkout {
            OtherWorkout(
                id: "other\(ago)", day: today.adding(days: -ago), minutes: minutes,
                effort: effort.map { Effort($0) })
        }
        func yesterday(_ minutes: Double, _ effort: Double?) -> (entry: TrainingDay, blocked: RunKinds) {
            var day = input()
            day.log.add(others: [other(1, minutes, effort)], config: TrainingConfig())
            return (day.log[today.adding(days: -1)]!, DailyRules(day).limits.blockedRuns)
        }
        // Nobody knows how hard it was, so it may have been hard.
        for effort in [nil, 7.0] {
            let (entry, blocked) = yesterday(45, effort)
            #expect(entry.isTraining && blocked == .hard)
            #expect(entry.runKm == 0 && entry.runs == 0 && entry.kinds.isEmpty && entry.lifts == 0)
        }
        #expect(yesterday(45, 5).entry.isTraining && yesterday(45, 5).blocked == [])
        #expect(!yesterday(45, 3).entry.isTraining && yesterday(90, 3).entry.isTraining)
        #expect(!yesterday(10, nil).entry.isTraining && yesterday(10, nil).blocked == [])

        var week = input()
        week.log.add(others: (1...6).map { other($0, 45, 5) }, config: TrainingConfig())
        #expect(DailyRules(week).fired.contains { $0.rule == .restDue })
    }

    /// Two lifts a week, and four in the last seven days. No run says anything about that.
    @Test func muchMoreTrainingThanUsualIsOneSign() {
        let usual = [8, 11, 15, 18, 22, 25].map { lift($0, .none) }
        let much = usual + (1...4).map { lift($0, .none) }
        func rules(_ lifts: [Lift], _ runs: [Run] = [], known: Int = 60, feel: Feel = .fine) -> DailyRules {
            var day = input([], [], feel: feel)
            day.log = log(runs, lifts, known: known)
            return DailyRules(day)
        }
        func isMore(_ rules: DailyRules) -> Bool { rules.caution.hasTrainedMore }
        #expect(isMore(rules(much)) && rules(much).caution.points == 1)
        #expect(!isMore(rules(usual + [lift(1, .none), lift(4, .none)])))
        // Never alone. With another sign the day is easy.
        #expect(!rules(much).fired.contains { $0.rule == .takeItEasy })
        #expect(rules(much, feel: .tired).fired.contains { $0.rule == .takeItEasy })
        // A run is in both, so both are one sign.
        let runs = [8, 11, 15, 18, 22, 25].map { run($0, 5) } + (1...4).map { run($0, 10) }
        #expect(rules(much, runs).caution.hasRunMore && isMore(rules(much, runs)))
        #expect(rules(much, runs).caution.points == 1)

        // A usual week that nobody knows, a lift in it without a length, and hardly any training.
        #expect(!isMore(rules(much, known: 20)))
        #expect(!isMore(rules(much + [lift(20, .none, minutes: nil)])))
        #expect(!isMore(rules([lift(8, .none), lift(1, .none), lift(3, .none)])))
        // One without a length this week hides nothing of what is known, also on the same day.
        var second = lift(1, .none, minutes: nil)
        second.id = "second"
        #expect(isMore(rules(much + [second])))
        // Yesterday hasn't synced, and what is known is more than usual already.
        var open = input([], [])
        open.log = DayLog(
            runs: [], lifts: much.filter { $0.day < today.adding(days: -1) } + [lift(6, .none)],
            from: today.adding(days: -60), through: today.adding(days: -2))
        #expect(isMore(DailyRules(open)))
    }

    @Test func ridesWithASoreSpot() {
        func limits(_ area: BodyArea = .knee, _ signs: Set<PainSign> = [], _ morning: Int = 1) -> Limits {
            var day = input()
            day.pain = [soreSpot(area, signs: signs, day.log, checkIns: [(0, nil, morning)])]
            return DailyRules(day).limits
        }
        #expect(limits().ride == .planned && limits().plannedShare == 0.8, "watch")
        #expect(limits(.knee, [], 4).ride == .optional && limits(.knee, [], 4).allowsWalk, "worse")
        #expect(limits(.knee, [.swelling]).ride == .none && limits(.knee, [.swelling]).allowsWalk)
        #expect(limits(.knee, [.walkingHurts]).ride == .none && !limits(.knee, [.walkingHurts]).allowsWalk)
        #expect(limits(.knee, [.gaveWay]).ride == .none && !limits(.knee, [.gaveWay]).allowsWalk)
        #expect(limits(.elbow, [.numbness]).ride == .planned)
    }

    /// Nobody running, or once a month: limited, but never banned, and never without a limit.
    @Test func littleOrNoRunningIsNeitherABanNorFree() {
        let cases: [(known: Int?, runs: [Int], stated: Double?, isRunWalk: Bool)] = [
            (nil, [], nil, true), (nil, [], 0, true), (nil, [], 8, false), (0, [], nil, true),
            (3, [], 8, false), (10, [], 0, true), (90, [], nil, true), (90, [], 8, true),
            (90, [8], nil, true), (90, [20, 50], nil, true), (90, [32, 62], 8, true),
        ]
        for (known, runs, stated, isRunWalk) in cases {
            var day = input()
            day.log = log(runs.map { run($0, 5) }, known: known, stated: stated)
            let limits = DailyRules(day).limits
            let place = "\(known.map(String.init) ?? "nothing") known, runs \(runs)"
            #expect(!limits.allowsNoRun && limits.km(planned: 3) == 3, "\(place)")
            // Three short runs, or the week that the longest one is 60% of.
            #expect(limits.maxWeekKm == max(9, (stated == 8 && known ?? 0 < 29 ? 8 : 0) / 0.6), "\(place)")
            #expect(limits.runsPerWeek == 3, "\(place)")
            #expect(limits.restDayBetweenRuns && limits.blockedRuns.contains(.quality), "\(place)")
            #expect(limits.isRunWalk == isRunWalk, "\(place)")
        }
        // And it holds: a day between runs, and no fourth.
        func allows(_ runs: [Run], through: Int = 0) -> Bool {
            var day = input()
            day.log = log(runs, through: through)
            return !DailyRules(day).limits.allowsNoRun
        }
        #expect(allows([run(2, 3, .easy)]) && !allows([run(1, 3, .easy)]) && !allows([run(0, 3, .easy)]))
        #expect(allows([run(4, 3, .easy), run(2, 3, .easy)]))
        #expect(!allows([run(6, 3, .easy), run(4, 3, .easy), run(2, 3, .easy)]))
        #expect(!allows([], through: 2), "yesterday hasn't synced")
    }

    /// Someone who never ran and has a healing bone.
    @Test func aHealingBoneWithoutRunningBefore() {
        func limits(_ runs: [Run]) -> Limits {
            let days = log(runs)
            var spot = soreSpot(
                .foot, .no, openedAgo: 5, days, checkIns: (0..<5).map { ($0, nil, 0) })
            spot.add(visits: [
                Visit(
                    id: "v", issueID: "foot", date: today.adding(days: -4), at: at("2026-02-16 12:00"),
                    seenBy: .doctor, painThatDay: 0, result: .ok, tissue: .boneStress, signs: [])
            ])
            return spot.status(on: today, log: days).limits
        }
        let start = limits([])
        #expect(!start.allowsNoRun && start.isRunWalk && start.maxRunKm == 1.5 && start.maxWeekKm == 9)
        #expect(start.runsPerWeek == 3 && start.restDayBetweenRuns && start.noHills)
        #expect(start.blockedRuns == [.long, .quality, .race])
        #expect(limits([run(2, 1.5, .easy)]).maxRunKm == 3)
        #expect(limits([run(1, 1.5, .easy)]).allowsNoRun)
    }

    @Test func missingThingsAreNamed() {
        let rules = DailyRules(DailyInput(day: today, log: log(known: nil)))
        #expect(rules.missing == [.recoveryScore, .hoursAsleep, .feel, .training, .longestRun])
        #expect(rules.runCapKm == 3)
        #expect(rules.limits.blockedRuns.isSuperset(of: .hard) && !rules.limits.allowsNoRun)
        // A report from another day is as good as none.
        var stale = input()
        stale.day = today.adding(days: 1)
        #expect(DailyRules(stale).missing.contains(.recoveryScore))
    }

    /// No answer about how they feel and no score are never better than "fine" and a good night.
    @Test func unknownNeverLoosens() {
        for lifts in [[], [lift(1, .unknown)]] {
            let best = DailyRules(input(steady, lifts)).limits
            #expect(DailyRules(input(steady, lifts, feel: nil)).limits.isAtLeastAsStrict(as: best))
            let nothing = DailyRules(input(steady, lifts, recovery: nil, feel: nil))
            #expect(nothing.limits.isAtLeastAsStrict(as: best))
            #expect(nothing.limits.blockedRuns.contains(.quality))
        }
    }

    /// Health was last read two days ago, and the other device saw only a part of yesterday.
    @Test(arguments: [steady, [], [run(3, 4)], (12...40).map { run($0, 5) }])
    func whatWasSeenOfADayNeverLoosens(runs: [Run]) {
        let seen: [(lifts: [Lift], rides: [Ride])] = [
            ([lift(1, .none)], []), ([], [Ride(id: "ride", day: today.adding(days: -1), minutes: 30)]),
        ]
        func limits(_ lifts: [Lift] = [], _ rides: [Ride] = []) -> Limits {
            var day = input()
            day.log = log(runs, through: 2)
            day.log.add(lifts: lifts, rides: rides)
            return DailyRules(day).limits
        }
        #expect(limits().blockedRuns.isSuperset(of: .hard))
        for (lifts, rides) in seen {
            #expect(limits(lifts, rides).isAtLeastAsStrict(as: limits()), "\(lifts) \(rides)")
        }
    }
}
