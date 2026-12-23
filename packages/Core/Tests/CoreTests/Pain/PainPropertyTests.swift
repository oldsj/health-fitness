import Foundation
import Testing

@testable import Core

private let seeds = RandomHistory.seeds

private func rules(_ history: RandomHistory, _ record: PainRecord? = nil) -> DailyRules {
    var input = DailyInput(day: history.day, log: history.log)
    input.pain = [record ?? history.record]
    input.plannedKm = 8
    return DailyRules(input)
}

private func morning(
    _ history: RandomHistory, hour: Double = 7, during: Int? = nil, _ pain: Int?, signs: [PainSign] = []
) -> PainCheckIn {
    let at = RandomHistory.moment(history.last, hour)
    return PainCheckIn(
        issueID: "issue", day: history.day, moment: .morning, during: during.map { PainLevel($0, at: at) },
        thisMorning: pain.map { PainLevel($0, at: at) }, signsAnswered: true,
        signs: reports(signs, at: at))
}

/// What must hold for any history. Each seed is one invented sore spot.
@Suite struct PainProperties {
    @Test(arguments: PainSign.allCases)
    func everyStopSignStops(_ sign: PainSign) {
        for area in BodyArea.allCases where sign.leads(to: area) == .stop {
            for seed in 0..<60 {
                var history = RandomHistory(seed: seed, area: area)
                // Reported when opening it, in the morning, or after a session.
                switch seed % 3 {
                case 0:
                    history = RandomHistory(seed: seed, area: area, days: 0...0, visits: false)
                    history.issue.signs = reports([sign], at: RandomHistory.start)
                case 1: history.checkIns.append(morning(history, hour: 20, 0, signs: [sign]))
                default:
                    var checkIn = morning(history, hour: 20, nil, signs: [sign])
                    checkIn.moment = .afterSession(id: "new")
                    history.checkIns.append(checkIn)
                }
                if sign.canBeQuiet {
                    history.visits = []
                } else {
                    // Even if someone looked at it yesterday, with more pain than today.
                    history.visits.append(
                        Visit(
                            id: "yesterday", issueID: "issue", date: history.day.adding(days: -1),
                            at: RandomHistory.moment(history.last - 1, 12), seenBy: .doctor, painThatDay: 6,
                            result: .ok, signs: Set(PainSign.allCases)))
                }
                let result = rules(history)
                let status = result.pain[0]
                #expect(status.state == .stop, "\(sign) \(area) seed \(seed)")
                #expect(
                    status.stopSigns.contains(sign) || sign == .severePain, "\(sign) \(area) seed \(seed)")
                #expect(result.limits.areas[area] == .stop, "\(sign) \(area) seed \(seed)")
                if area.affectsRunning {
                    #expect(result.limits.allowsNoRun && result.limits.forbidsRuns, "\(sign) \(area) \(seed)")
                    #expect(result.fired.contains { $0.rule == .stop }, "\(sign) \(area) \(seed)")
                }
            }
        }
    }

    /// Seven or more, as during or morning pain, whatever a visit allowed.
    @Test func severePainStops() {
        for seed in 0..<300 {
            var history = RandomHistory(seed: seed)
            let value = 7 + seed % 4
            history.checkIns.append(
                seed.isMultiple(of: 2)
                    ? morning(history, hour: 20, value) : morning(history, hour: 20, during: value, nil))
            #expect(rules(history).pain[0].state == .stop, "seed \(seed)")
        }
    }

    /// Both numbers of a check-in are looked at, not only the higher one.
    @Test func severePainAfterAVisitCountsBesideOlderPain() {
        for seed in 0..<100 {
            var history = RandomHistory(seed: seed, visits: false)
            history.visits = [
                Visit(
                    id: "ok", issueID: "issue", date: history.day,
                    at: RandomHistory.moment(history.last, 12), seenBy: .doctor, painThatDay: 3, result: .ok,
                    signs: Set(PainSign.allCases))
            ]
            var checkIn = morning(history, during: 9, 0)
            checkIn.thisMorning = PainLevel(7 + seed % 3, at: RandomHistory.moment(history.last, 20))
            history.checkIns = [checkIn]
            #expect(rules(history).pain[0].state == .stop, "seed \(seed)")
        }
    }

    /// Speed comes back after 3 new runs within limits, whatever ended the last ones.
    @Test func aSignStartsTheRunsBeforeSpeedAgain() {
        let before = RunningBefore()
        let issue = PainIssue(
            id: "issue", area: .knee, openedOn: RandomHistory.opened, signs: [:], tissueAnswer: .yes,
            before: before)
        func checkIn(_ number: Int, during: Int?, signs: [PainSign] = []) -> PainCheckIn {
            let at = RandomHistory.moment(number, 7)
            return PainCheckIn(
                issueID: "issue", day: RandomHistory.day(number), moment: .morning,
                session: during.map { _ in PainSession(day: RandomHistory.day(number - 1), kind: .run) },
                during: during.map { PainLevel($0, at: at) }, thisMorning: PainLevel(1, at: at),
                signsAnswered: true, signs: reports(signs, at: at))
        }
        func allowsSpeed(_ checkIns: [PainCheckIn]) -> Bool {
            let day = checkIns.last!.day
            let status = PainRecord(issue: issue, checkIns: checkIns)
                .status(on: day, log: DayLog(from: nil, through: day))
            return status.state == .managed && !status.limits.blockedRuns.contains(.quality)
        }
        let runs = [1, 3, 5, 7].map { checkIn($0, during: 2) }
        #expect(allowsSpeed(runs))
        let calm = (9...16).map { checkIn($0, during: nil) }
        #expect(allowsSpeed(runs + calm))
        #expect(!allowsSpeed(runs + [checkIn(8, during: nil, signs: [.swelling])] + calm))
    }

    @Test func moreTodayNeverLoosensToday() {
        for seed in seeds {
            var random = SeededRandom(seed &+ 1_000_000)
            let history = RandomHistory(seed: seed)
            var before = history
            // Make sure there is something to change today, before or after a visit.
            let hour = random.pick([7.0, 20])
            before.checkIns.removeAll { $0.day == history.day && $0.moment == .morning }
            before.checkIns.append(
                morning(before, hour: hour, during: random.pick([nil, 0, 1, 2, 3, 4]), random.int(0...4)))
            var after = before
            var checkIn = after.checkIns.removeLast()
            var change = ""
            switch random.int(0...2) {
            case 0:
                checkIn.thisMorning!.value = random.int(checkIn.thisMorning!.value...10)
                change = "morning"
            case 1 where checkIn.during != nil:
                checkIn.during!.value = random.int(checkIn.during!.value...10)
                change = "during"
            default:
                let sign = random.pick(PainSign.allCases)
                checkIn.signs[sign] = [
                    Report(at: RandomHistory.moment(history.last, hour), deviceID: "phone")
                ]
                change = "\(sign)"
            }
            after.checkIns.append(checkIn)

            let old = rules(before)
            let new = rules(after)
            #expect(new.pain[0].state >= old.pain[0].state, "seed \(seed) \(change)")
            #expect(
                new.pain[0].limits.isAtLeastAsStrict(as: old.pain[0].limits),
                "seed \(seed) \(change)\n\(old.pain[0])\n\(new.pain[0])")
            #expect(new.limits.isAtLeastAsStrict(as: old.limits), "seed \(seed) \(change)")
            #expect(new.caution.points >= old.caution.points, "seed \(seed) \(change)")
        }
    }

    /// Not answering is never better than the best answer.
    @Test func noCheckInIsNeverLooserThanAGoodOne() {
        for seed in seeds {
            var missing = RandomHistory(seed: seed)
            let day = missing.day
            missing.checkIns.removeAll { $0.day == day }
            var good = missing
            good.checkIns.append(morning(good, 0))
            // Time limits and averages need 3 check-ins in a week, so that nobody is stopped for
            // silence. One more check-in can be the third.
            let needsThree: [PainCause] = [.worseTooLong, .notImproving, .averageUp]
            if needsThree.contains(rules(good).pain[0].cause) { continue }
            #expect(
                rules(missing).limits.isAtLeastAsStrict(as: rules(good).limits),
                "seed \(seed)\n\(rules(missing).pain[0])\n\(rules(good).pain[0])")
        }
    }

    @Test func aCorrectedMistapNeverHappened() {
        for seed in seeds {
            var random = SeededRandom(seed &+ 2_000_000)
            let history = RandomHistory(seed: seed)
            guard !history.checkIns.isEmpty else { continue }
            let index = random.int(0...history.checkIns.count - 1)
            let right = history.checkIns[index]
            var wrong = right
            let tappedAt =
                [right.during?.at, right.thisMorning?.at].compactMap(\.self).max()
                ?? RandomHistory.moment(right.day.days(since: RandomHistory.opened), 7)
            let sign = random.pick(PainSign.allCases.filter { right.signs[$0] == nil })
            wrong.signs[sign] = [Report(at: tappedAt, deviceID: "phone")]
            wrong.signsAnswered = right.signsAnswered
            if wrong.thisMorning != nil { wrong.thisMorning!.value = random.int(0...10) }
            if wrong.during != nil { wrong.during!.value = random.int(0...10) }
            // Put right a few minutes later.
            var fixed = right
            let fixedAt = tappedAt.addingTimeInterval(300)
            fixed.during?.at = fixedAt
            fixed.thisMorning?.at = fixedAt
            fixed.signs[sign] = [
                Report(at: tappedAt, deviceID: "phone", cleared: mistake(at: fixedAt))
            ]

            var corrected = history
            corrected.checkIns[index] = wrong
            corrected.checkIns.append(fixed)
            #expect(rules(corrected) == rules(history), "seed \(seed) \(sign)")
        }
    }

    /// Two devices send what they have in any order, and more than once.
    @Test func orderAndRepeatsDontMatter() {
        for seed in seeds {
            var random = SeededRandom(seed &+ 3_000_000)
            let history = RandomHistory(seed: seed)
            var other = history
            // The other device has only some of the answers of each check-in.
            for checkIn in history.checkIns where random.chance(0.4) {
                var part = checkIn
                if random.chance(0.5) { part.during = nil } else { part.thisMorning = nil }
                part.signs = part.signs.filter { _ in random.chance(0.5) }
                other.checkIns.append(part)
            }
            other.checkIns.shuffle(using: &random)
            other.visits.shuffle(using: &random)
            var record = PainRecord(issue: other.issue)
            for checkIn in other.checkIns { record.add(checkIns: [checkIn, checkIn]) }
            record.add(visits: other.visits + other.visits)
            #expect(rules(history, record) == rules(history), "seed \(seed)")
        }
    }

    /// The watch starts from an old copy and adds what it saw since.
    @Test func aCompactedRecordGivesTheSameAnswer() throws {
        for seed in seeds {
            var random = SeededRandom(seed &+ 4_000_000)
            let history = RandomHistory(seed: seed)
            let madeOn = random.int(0...history.last)
            func isOld(_ day: LocalDate) -> Bool { day <= RandomHistory.day(madeOn) }
            let old = PainRecord(
                issue: history.issue, checkIns: history.checkIns.filter { isOld($0.day) },
                visits: history.visits.filter { isOld($0.date) })
            var copy = old.compacted(on: RandomHistory.day(madeOn), log: history.log)
            copy = try JSONDecoder().decode(PainRecord.self, from: JSONEncoder().encode(copy))
            copy.add(checkIns: history.checkIns, visits: history.visits)
            let (short, full) = (rules(history, copy), rules(history))
            #expect(
                short == full,
                "seed \(seed), made on day \(madeOn) of \(history.last)\n\(short.pain[0])\n\(full.pain[0])")
            #expect(
                old.compacted(on: RandomHistory.day(madeOn), log: history.log).checkIns.allSatisfy {
                    RandomHistory.day(madeOn).days(since: $0.day) < 14
                })
        }
    }

    /// Weeks late, from a device that was off: a stop sign still stops at once.
    @Test func aLateStopSignStopsACompactedRecord() {
        for seed in 0..<300 {
            let history = RandomHistory(seed: seed, days: 20...45, visits: false)
            var copy = history.record.compacted(on: history.day, log: history.log)
            let at = RandomHistory.moment(3, 7)
            copy.add(checkIns: [
                PainCheckIn(
                    issueID: "issue", day: RandomHistory.day(3), moment: .morning, signsAnswered: true,
                    signs: reports([.gaveWay], at: at))
            ])
            #expect(rules(history, copy).pain[0].state == .stop, "seed \(seed)")

            var told = history.record.compacted(on: history.day, log: history.log)
            told.add(visits: [
                Visit(
                    id: "late", issueID: "issue", date: RandomHistory.day(3), at: at, seenBy: .doctor,
                    painThatDay: 1, result: .noRunning(until: nil), signs: [])
            ])
            #expect(rules(history, told).pain[0].state == .stop, "seed \(seed)")
        }
    }

    /// Only a visit that looked at the sign ends a stop. Time doesn't, nor pain-free days, nor a
    /// visit about something else.
    @Test func onlyACoveringVisitEndsAStop() {
        for seed in seeds {
            var random = SeededRandom(seed &+ 5_000_000)
            var history = RandomHistory(seed: seed, signs: false)
            let sign = random.pick(PainSign.allCases.filter { $0.leads(to: history.issue.area) == .stop })
            let reported = random.int(0...history.last)
            if reported == 0 {
                history.issue.signs = reports([sign], at: RandomHistory.start)
            } else {
                let at = RandomHistory.moment(reported, 20)
                history.checkIns.append(
                    PainCheckIn(
                        issueID: "issue", day: RandomHistory.day(reported), moment: .afterSession(id: "x"),
                        signsAnswered: true, signs: reports([sign], at: at)))
            }
            history.visits = history.visits.map {
                var visit = $0
                visit.signs.remove(sign)
                return visit
            }
            #expect(rules(history).pain[0].state == .stop, "seed \(seed) \(sign)")

            // And one that does, ends it.
            history.visits = [
                Visit(
                    id: "ok", issueID: "issue", date: history.day,
                    at: RandomHistory.moment(history.last, 23), seenBy: .doctor, painThatDay: 1, result: .ok,
                    signs: Set(PainSign.allCases))
            ]
            #expect(rules(history).pain[0].state == .watch, "seed \(seed) \(sign)")
        }
    }

    /// The states that matter all come up, or the tests above say little.
    @Test func theHistoriesCoverEveryState() {
        let states = seeds.map { rules(RandomHistory(seed: $0)).pain[0].state }
        for state in PainState.allCases {
            #expect(states.count { $0 == state } >= seeds.count / 50, "\(state)")
        }
    }
}
