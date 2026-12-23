import Foundation
import Testing

@testable import Core

private func night(
    hrv: (Double, base: Double, sd: Double), heart: (Double, base: Double, sd: Double), hours: Double,
    yesterday: (hrv: Double, heart: Double)? = nil, on day: LocalDate = today
) -> RecoveryReport {
    let baselines = RecoveryBaselines(
        rmssd: Baseline(mean: Foundation.log(hrv.base), sd: hrv.sd, nights: 40), sdnn: nil,
        heartRate: Baseline(mean: heart.base, sd: heart.sd, nights: 40))
    let before = yesterday.flatMap {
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
            baselines: baselines, recentNights: [], recentScores: [before].compactMap(\.self)))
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

    @Test func twoSmallSignsMakeAnEasyDay() {
        let bad = night(hrv: (30, 35, 0.20), heart: (63.5, 62, 1.8), hours: 5 + 25.0 / 60)
        let rules = DailyRules(input(recovery: bad))
        #expect(rules.caution.signs == [.recovery(.recoveryLow), .recovery(.sleptShort)])
        #expect(rules.ids.first == .takeItEasy)
        #expect(rules.limits.blockedRuns == .hard && rules.limits.lift == .light)
        // One alone changes nothing.
        let short = night(hrv: (47, 45, 0.16), heart: (57, 58, 2.2), hours: 5.4)
        #expect(DailyRules(input(recovery: short)).ids == [.distanceCap])
        #expect(DailyRules(input(recovery: short, feel: .tired)).ids.first == .takeItEasy)
    }

    @Test func veryLowTwoMorningsRunning() {
        let bad = night(
            hrv: (49, 70, 0.22), heart: (52.5, 49, 2), hours: 6 + 40.0 / 60, yesterday: (52.2, 52))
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
        #expect(rules.limits.lift == .normal && rules.limits.liftNeeds.areas == [.knee: .avoid])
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
            #expect(rules.limits.lift == .normal && rules.limits.liftNeeds.areas == [.foot: .stop])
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
        #expect(arm.limits.liftNeeds.areas == [.elbow: .stop])
        // Two sore spots: the strictest of both, and one caution point.
        day.pain = [soreSpot(.calf, .notSure, day.log), soreSpot(.knee, signs: [.swelling], day.log)]
        let both = DailyRules(day)
        #expect(both.ids.prefix(1) == [.gettingWorse] && both.ids.contains(.painLimits))
        #expect(both.limits.allowsNoRun && both.caution.points == 1)
        #expect(both.limits.areas == [.calf: .goEasy, .knee: .avoid])
        // Reported on the watch, which can't describe it.
        var new = input()
        new.hasUndescribedSoreSpot = true
        #expect(DailyRules(new).limits.blockedRuns == .all && !DailyRules(new).limits.forbidsRuns)
    }

    @Test func aRaceIsOnlyStoppedByWhatMatters() {
        let bad = night(hrv: (49, 70, 0.22), heart: (52.5, 49, 2), hours: 4, yesterday: (52.2, 52))
        var day = input((1...7).map { run($0, 5, .quality) }, recovery: bad, feel: .tired)
        day.isRaceDay = true
        #expect(DailyRules(day).fired.isEmpty)
        #expect(DailyRules(day).caution.points >= 4, "still shown")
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
            $0.recovery = night(hrv: (30, 35, 0.20), heart: (63.5, 62, 1.8), hours: 5.4)
        }
        #expect(tired.lift == .light && tired.ride == .planned)
        #expect(limits { $0.hasUndescribedSoreSpot = true }.ride == .none)
        // A hard ride is like a hard run for the day after.
        let hard = Ride(id: "ride", day: today.adding(days: -1), minutes: 40, effort: Effort(8))
        #expect(limits { $0.log.add(rides: [hard]) }.blockedRuns == .hard)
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
        for seed in RandomHistory.seeds {
            var random = SeededRandom(seed)
            // With 90 days, four weeks are known before every run here.
            let known = random.pick([nil, 0, 3, 10, 90])
            let ago = random.int(2...32)
            let hasRun = random.chance(0.6) && ago <= known ?? 0
            let runs = hasRun ? [ago, ago + 30].filter { $0 <= known! }.map { run($0, 5, .easy) } : []
            var day = input()
            day.log = log(runs, known: known)
            day.log.statedLongestKm = random.pick([nil, 0, 8])
            let limits = DailyRules(day).limits
            #expect(!limits.allowsNoRun && limits.km(planned: 3) == 3, "seed \(seed)")
            if !hasRun || ago > 7 {
                #expect(limits.maxWeekKm ?? 1 > 0 && limits.runsPerWeek == 3, "seed \(seed)")
                #expect(limits.restDayBetweenRuns && limits.blockedRuns.contains(.quality), "seed \(seed)")
                let hasAnswer = known ?? 0 < 29 && day.log.statedLongestKm == 8
                #expect(limits.isRunWalk == !hasAnswer, "seed \(seed)")
            }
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
        #expect(!start.allowsNoRun && start.isRunWalk && start.maxRunKm == 1.5 && start.maxWeekKm == nil)
        #expect(start.runsPerWeek == 3 && start.restDayBetweenRuns && start.noHills)
        #expect(start.blockedRuns == .hard)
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

    /// Unknown is never better than the best it could have been.
    @Test func unknownNeverLoosens() {
        for seed in RandomHistory.seeds {
            let history = RandomHistory(seed: seed, days: 0...45)
            var known = DailyInput(day: history.day, log: history.log)
            known.pain = [history.record]
            known.plannedKm = Double(seed % 13)
            known.wellbeing.days = [
                WellbeingDay(day: history.day, feel: FeelAnswer(.fine, at: RandomHistory.start))
            ]
            known.recovery = night(
                hrv: (47, 45, 0.16), heart: (57, 58, 2.2), hours: 7.4, on: history.day)

            var noFeel = known
            noFeel.wellbeing.days = []
            #expect(DailyRules(noFeel).limits.isAtLeastAsStrict(as: DailyRules(known).limits), "seed \(seed)")
            var noScore = known
            noScore.recovery = nil
            #expect(
                DailyRules(noScore).limits.isAtLeastAsStrict(as: DailyRules(known).limits), "seed \(seed)")

            // Some last days haven't synced, or are known to be days off.
            let missing = 1 + seed % 6
            let last = history.day.adding(days: -missing)
            var off = known
            off.log = DayLog(
                runs: history.runs.filter { $0.day <= last }, lifts: history.lifts.filter { $0.day <= last },
                rides: history.rides.filter { $0.day <= last },
                from: history.log.from, through: history.day)
            var unsynced = off
            unsynced.log.through = last
            #expect(
                DailyRules(unsynced).limits.isAtLeastAsStrict(as: DailyRules(off).limits),
                "seed \(seed)\n\(DailyRules(unsynced).limits)\n\(DailyRules(off).limits)")
        }
    }

    /// The combination allows only what each rule allows.
    @Test func theStrictestLimitWins() {
        for seed in RandomHistory.seeds {
            var random = SeededRandom(seed)
            let rules = (0..<3).map { _ in
                var history = RandomHistory(seed: random.int(0...100_000), days: 0...30)
                history.issue.id = "issue"
                return history.record.status(on: history.day, log: history.log).limits
            }
            let all = Limits.strictest(rules)
            for rule in rules { #expect(all.isAtLeastAsStrict(as: rule), "seed \(seed)") }
            #expect(Limits.strictest(rules.reversed()) == all)
            #expect(Limits.strictest([all] + rules) == all)
            for km in [0.0, 4, 12] {
                #expect(all.km(planned: km) <= rules.map { $0.km(planned: km) }.min()!, "seed \(seed)")
            }
        }
    }
}
