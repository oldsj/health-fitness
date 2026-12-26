import Foundation
import Testing

@testable import Core

private let day = LocalDate("2026-03-18")!

/// Health was read for 90 days, and the first run in it is this many days back, with one every other day.
private func derived(known: Int, saysNothingOlder: Bool, longestKm: Double? = nil) -> Derived {
    var history = History(from: nil, through: day, timeZone: "UTC")
    history.runs = stride(from: known - 1, through: 1, by: -2).map { ago in
        Run(
            id: "run\(ago)", day: day.adding(days: -ago),
            start: Date(timeIntervalSince1970: Double(-ago) * 86_400), minutes: 36, km: 6, kind: nil)
    }
    history.statedLongestKm = longestKm
    history.know(
        from: day.adding(days: -89),
        PastFacts(
            from: day.adding(days: 1 - known), nothingOlder: saysNothingOlder ? [.workouts] : []))
    return derive(history, config: Config())
}

private func log(known: Int, saysNothingOlder: Bool) -> DayLog {
    derived(known: known, saysNothingOlder: saysNothingOlder).log
}

/// The days before the first run aren't a break until the user says so, and what they ran this month still
/// counts then.
@Test(arguments: [5, 12, 27]) func aShortPastIsNoBreak(known: Int) throws {
    let training = TrainingConfig()
    func daysOff(_ log: DayLog) -> Int { log.runBreak(on: day, config: training)?.daysOff ?? 0 }

    let open = log(known: known, saysNothingOlder: false)
    #expect(open.from == day.adding(days: 1 - known) && open.needsLongestRun(on: day))
    #expect(daysOff(open) == 0)

    let said = log(known: known, saysNothingOlder: true)
    #expect(said.from == day.adding(days: -89) && said.needsLongestRun(on: day))
    #expect((daysOff(said) > 80) == (known == 5))

    for isSaid in [false, true] {
        let answered = derived(known: known, saysNothingOlder: isSaid, longestKm: 10)
        let ran = answered.log
        #expect(!ran.needsLongestRun(on: day) && daysOff(ran) == 0)
        #expect(ran.runCapKm(on: day, config: training) == 11)
        let today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
        let run = DaySnapshot(answered, config: Config()).ownWorkouts(today).run
        #expect(try #require(run).isRunWalk == false)
        // Then the days that nobody recorded aren't days without a run.
        #expect(ran.from == open.from)
    }
    let never = derived(known: known, saysNothingOlder: true, longestKm: 0).log
    #expect(never.from == said.from && !never.needsLongestRun(on: day))
}

/// Only the user's word makes the days before the first run empty, also when there are 28 days to go by.
/// Counted as empty from one day to the next, they would cut the usual week to a quarter overnight.
@Test func theEmptyDaysBeforeNeverComeOvernight() throws {
    let training = TrainingConfig()
    func log(on day: LocalDate) -> DayLog {
        let first = LocalDate("2026-03-01")!
        var history = History(from: nil, through: day, timeZone: "UTC")
        history.runs = stride(from: 14, to: day.days(since: first), by: 2).map { after in
            Run(
                id: "run\(after)", day: first.adding(days: after),
                start: Date(timeIntervalSince1970: Double(after) * 86_400), minutes: 24, km: 4, kind: nil)
        }
        // A lift is the first workout.
        history.lifts = [Lift(id: "lift", day: first, minutes: 45, legs: .none)]
        history.know(from: first.adding(days: -60), PastFacts(from: first))
        return derive(history, config: Config()).log
    }
    let days = (26...30).map { LocalDate("2026-03-01")!.adding(days: $0) }
    for day in days {
        let log = log(on: day)
        #expect(log.from == LocalDate("2026-03-01"))
        #expect(log.runCapKm(on: day, config: training) == 4.4)
        #expect(log.runBreak(on: day, config: training) == nil)
        #expect(try #require(log.baseKm(on: day)) >= 6)
    }
    // The pick opens with the 28th day all the same.
    let isOpen = days.prefix(2).map {
        PastSteps(PastFacts(from: LocalDate("2026-03-01")), usualWeekKm: nil, on: $0, config: Config()).open
            .contains(.plan)
    }
    #expect(isOpen == [false, true])
}

/// They had it for two weeks and it is steady, so it opens as managed, and held at what they ran. A week that
/// began before the first known day has what is known of it, or the spot would get no hold at all.
@Test(arguments: 9...13) func aSpotTheyAlreadyHadIsHeldAfterAFewKnownDays(known: Int) {
    let runs = [1, 3, 7, 8].map { ago in
        Run(
            id: "run\(ago)", day: day.adding(days: -ago),
            start: Date(timeIntervalSince1970: Double(-ago) * 86_400), minutes: 36, km: 6, kind: nil)
    }
    let first = day.adding(days: 1 - known)
    func status(_ change: (inout History) -> Void) -> PainStatus {
        var history = History(from: day.adding(days: -89), through: day, timeZone: "UTC")
        history.runs = runs
        history.lifts = [Lift(id: "lift", day: first, minutes: 45, legs: .none)]
        change(&history)
        let log = derive(history, config: Config()).log
        let issue = PainIssue(
            id: "spot", area: .calf, side: .left, openedOn: day, signs: [:], tissueAnswer: .no,
            alreadyHad: .init(since: day.adding(days: -20), trend: .steady, usualDuring: 1, usualMorning: 1),
            before: log.runningBefore(day, config: TrainingConfig()))
        return PainRecord(issue: issue, checkIns: [], visits: []).status(on: day, log: log, config: Config())
    }
    let held = status { $0.know(from: day.adding(days: -89), PastFacts(from: first)) }
    #expect(held.state == .managed && held.limits.noHills)
    // The same as with the days before counted as empty.
    #expect(held.limits.maxRunKm == status { _ in }.limits.maxRunKm && held.limits.maxRunKm != nil)
    #expect(held.limits.maxWeekKm == status { _ in }.limits.maxWeekKm && held.limits.maxWeekKm != nil)
}

/// Lifts of ours from before the first workout that Health has are still days of training.
@Test func restIsDueAfterLiftsFromBeforeTheKnownDays() {
    var log = DayLog(from: day.adding(days: -2), through: day, config: TrainingConfig())
    for from in [day.adding(days: -2), nil] {
        log.from = from
        log.add(
            lifts: (1...6).map { Lift(id: "\($0)", day: day.adding(days: -$0), minutes: 45, legs: .none) },
            config: TrainingConfig())
        #expect(log.daysInRow(before: day, config: TrainingConfig()) == 6)
    }
}

/// Neither the wait for more of the past nor the answer about the longest run gives a sore spot more room than
/// it has with those days unknown.
@Test(arguments: [5, 12, 27]) func aShortPastLoosensNoLimitOfASoreSpot(known: Int) {
    for seed in 0..<40 {
        let spot = RandomHistory(seed: seed, days: 0...20)
        let first = spot.day.adding(days: 1 - known)
        func limits(_ change: (inout History) -> Void) -> Limits {
            var history = History(from: first, through: spot.day, timeZone: "UTC")
            history.runs = spot.runs.filter { $0.day >= first }
            history.lifts = spot.lifts.filter { $0.day >= first }
            history.rides = spot.rides.filter { $0.day >= first }
            change(&history)
            let log = derive(history, config: Config()).log
            var issue = spot.issue
            issue.before = log.runningBefore(issue.openedOn, config: TrainingConfig())
            return PainRecord(issue: issue, checkIns: spot.checkIns, visits: spot.visits)
                .status(on: spot.day, log: log, config: Config()).limits
        }
        let read = spot.day.adding(days: -89)
        let waiting = limits { $0.know(from: read, PastFacts(from: first)) }
        #expect(waiting.isAtLeastAsStrict(as: limits { _ in }), "seed \(seed)")
        let answered = limits {
            $0.statedLongestKm = 10
            $0.know(from: read, PastFacts(from: first, nothingOlder: [.workouts]))
        }
        #expect(answered.isAtLeastAsStrict(as: limits { $0.statedLongestKm = 10 }), "seed \(seed)")
    }
}

/// "I haven't run" means that the first run is new, whatever was run since, and with or without "there is
/// nothing older". The start is over after its weeks, and not on the day that 30 days are known.
@Test(arguments: [false, true]) func whoSaysTheyHaventRunStartsWithWalkingBreaks(nothingOlder: Bool) throws {
    let first = LocalDate("2026-03-02")!
    func start(on number: Int, km: Double, runs: [Int]) throws -> DailyRules {
        let today = first.adding(days: number - 1)
        var history = History(from: nil, through: today, timeZone: "UTC")
        history.runs = runs.map { number in
            Run(
                id: "run\(number)", day: first.adding(days: number - 1),
                start: Date(timeIntervalSince1970: Double(number) * 86_400), minutes: km * 6, km: km,
                kind: nil)
        }
        history.statedLongestKm = 0
        history.know(
            from: today.adding(days: -89),
            PastFacts(from: first.adding(days: 1), nothingOlder: nothingOlder ? [.workouts] : []))
        let snapshot = DaySnapshot(derive(history, config: Config()), config: Config())
        let now = Today(at: LocalMoment(day: today, hour: 7), trainingThrough: today)
        for run in snapshot.decide(now).week.days.compactMap(\.main.run) {
            #expect(run.blocks.flatMap(\.steps).contains { $0.kind == .walk }, "day \(number)")
        }
        return DailyRules(
            DailyInput(day: today, log: snapshot.derived.log, pain: []),
            config: Config())
    }
    for number in [9, 18] {
        let rules = try start(on: number, km: 4, runs: [2, 4, 7, 9])
        #expect(rules.limits.isRunWalk && rules.limits.blockedRuns.isSuperset(of: .hard), "day \(number)")
        #expect(rules.startWeek != nil)
    }
    // One run a week is too little for a week of the start to count.
    for number in 29...33 {
        #expect(try start(on: number, km: 1, runs: [2, 9, 16, 23]).startWeek == 1, "day \(number)")
    }
}

/// Without the answer nobody knows how far someone ran before the first known day.
@Test func hardRunsWaitForTheAnswer() throws {
    func pick(known: Int, _ longestKm: Double? = nil) -> (hard: Bool, reasons: [RuleReason]) {
        let derived = derived(known: known, saysNothingOlder: false, longestKm: longestKm)
        let rules = DailyRules(
            DailyInput(
                day: day, log: derived.log), config: Config())
        return (
            rules.later.blockedRuns.isDisjoint(with: .hard), rules.fired.flatMap(\.reasons)
        )
    }
    #expect(!pick(known: 9).hard && pick(known: 9).reasons.contains(.longestRunNotSaid))
    #expect(pick(known: 9, 10).hard && !pick(known: 9, 10).reasons.contains(.longestRunNotSaid))
    #expect(!pick(known: 29).hard && pick(known: 30).hard)
}

/// The median of the one or two weeks that are known can be far more than they ran in the days that are.
@Test func aBoneStartsFromTheKnownDaysIfThatIsLess() throws {
    // 6 km on each of the last 7 days, and nothing on the 6 known days before.
    let runs = (0...6).map { ago in
        Run(
            id: "run\(ago)", day: day.adding(days: -ago),
            start: Date(timeIntervalSince1970: Double(-ago) * 86_400), minutes: 36, km: 6, kind: nil)
    }
    let log = DayLog(runs: runs, from: day.adding(days: -12), through: day, config: TrainingConfig())
    func most(_ change: (inout RunningBefore) -> Void) throws -> Double {
        var before = log.runningBefore(day, config: TrainingConfig())
        change(&before)
        let issue = PainIssue(
            id: "spot", area: .shin, side: .left, openedOn: day, signs: [:], tissueAnswer: .yes,
            before: before)
        let status = PainRecord(issue: issue, checkIns: [], visits: [])
            .status(on: day, log: log, config: Config())
        #expect(status.tissue == .boneEdge)
        return try #require(status.laterLimits.maxWeekKm)
    }
    // Half of 42 km, the week, and half of 42 km in 13 days.
    #expect(try most { $0.knownDaysWeekKm = nil } == 21)
    #expect(try abs(most { _ in } - 42 / 13 * 7 / 2) < 0.01)
}
