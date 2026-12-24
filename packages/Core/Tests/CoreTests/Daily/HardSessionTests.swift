import Foundation
import Testing

@testable import Core

/// Some days ago. Runs that start at the same time are taken for parts of one run.
private func evening(_ back: Int) -> Date { RandomHistory.start.addingTimeInterval(-Double(back) * 86_400) }

/// An invented person who has run for long enough to have quality runs, some with a sore spot.
struct RandomRunner {
    var config = Config()
    var history: History
    var day: LocalDate
    var feel: Feel

    init(seed: Int) {
        var random = SeededRandom(seed)
        let spot = RandomHistory(seed: seed, days: 8...30)
        day = spot.day
        config.plan.mix = Mix(
            long: 1, quality: random.int(0...2), easy: random.int(1...3), lift: random.int(0...2))
        config.plan.freeDays = (1...7).map {
            PlanConfig.FreeDay(weekday: $0, minutes: random.pick([nil, nil, 45, 60]))
        }
        history = History(from: day.adding(days: -89), through: day, timeZone: "UTC")
        let longKm = Double(random.int(4...18))
        // Half of them have done a hard session every week, each kind in turn. Only then do the later
        // kinds and the paces come up.
        let isRegular = random.chance(0.5)
        let first = random.int(0...5)
        for back in 1...84 {
            let date = day.adding(days: -back)
            let kind: RunKind? =
                switch date.weekday {
                case 2: .easy
                case 4: isRegular ? .quality : random.pick([.easy, .quality])
                case 6: .long
                default: nil
                }
            guard let kind, isRegular || random.chance(0.9) else { continue }
            let km = kind == .long ? longKm : max(3, longKm / 2)
            history.runs.append(
                Run(
                    id: "run\(back)", day: date, start: evening(back), minutes: km * 6.5, km: km,
                    kind: kind))
        }
        for (index, run) in history.runs.filter({ $0.kind == .quality }).enumerated()
        where isRegular || random.chance(0.7) {
            let kinds = HardSession.allCases
            history.hardRuns.append(
                HardRun(
                    id: run.id, day: run.day,
                    kind: isRegular ? kinds[(first + index) % kinds.count] : random.pick(kinds),
                    result: random.pick([nil, .onTarget, .tooHard, .between])))
        }
        if random.chance(0.6) {
            history.results = [BestResult(day: day.adding(days: -random.int(1...100)), km: 5, seconds: 1800)]
        }
        if random.chance(0.4) { history.pain = [spot.record] }
        feel = random.pick([.fine, .fine, .fine, .tired])
    }

    var today: Today {
        var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
        today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(feel, at: RandomHistory.start))]
        return today
    }
}

@Suite struct HardSessions {
    /// Saved as part of a day before there were sets.
    @Test func aSessionFromBeforeThereWereSetsStillOpens() throws {
        func open(_ hard: Int, _ easy: Int) throws -> QualitySession {
            let saved = #"{"repeats": 6, "hardSeconds": \#(hard), "easySeconds": \#(easy), "effort": 8}"#
            return try JSONDecoder().decode(QualitySession.self, from: Data(saved.utf8))
        }
        #expect(try open(120, 120) == .short)
        #expect(try open(60, 120) == QualitySession(repeats: 6, hardSeconds: 60, easySeconds: 120, effort: 8))
        let new = QualitySession.light
        #expect(try JSONDecoder().decode(QualitySession.self, from: JSONEncoder().encode(new)) == new)
    }
}

extension RunDetails {
    fileprivate var hasFastFinish: Bool { blocks.contains { $0.steps.contains { $0.role == .quick } } }
}

/// A fast finish never makes the long run longer, never comes on a day that rules out a quality run,
/// and comes at most once a week. Also for a long run chosen by hand.
@Test(arguments: 1...40)
func fastFinishStaysInsideTheLongRun(seed: Int) throws {
    let person = RandomRunner(seed: seed)
    let derived = derive(person.history, config: person.config)
    var without = person.config
    without.plan.fastFinish = false
    for choice in [nil, Choice(.long)] {
        var today = person.today
        today.choice = choice
        let decision = Decision(derived, today, person.config)
        let pick = decision.recommendation()
        let plain = decide(derived, today, config: without)
        var finishes = 0
        for (day, plainDay) in zip(pick.week.days, plain.week.days) {
            #expect(day.main.kind == plainDay.main.kind && day.main.minutes == plainDay.main.minutes)
            #expect(day.main.run?.km == plainDay.main.run?.km)
            #expect(plainDay.main.run?.hasFastFinish != true || plainDay.main.kind == .quality)
            guard day.main.kind == .long, let run = day.main.run, run.hasFastFinish else { continue }
            finishes += 1
            let limits = day.day == person.day ? decision.normalRules.limits : decision.planner.bounds.later
            #expect(limits.allows(.quality) && limits.qualityPerWeek == nil, "\(day.day)")
            // 6 × 20 seconds at 80% of the easy pace, then 6 + 5 easy minutes.
            guard case .km(let steady) = run.blocks[0].steps[0].length else {
                Issue.record("no steady part")
                continue
            }
            #expect(steady + 13.5 / decision.planner.lengths.pace <= run.km + 1e-9)
        }
        let done = derived.log.days.contains {
            $0.day >= person.day.weekStart && $0.day < person.day && $0.kinds[.long] ?? 0 > 0
        }
        #expect(finishes <= (done ? 0 : 1))
    }
}

/// The run by hand on `day` of someone who runs 6, 6 and 12 km a week. The last few Thursdays were the
/// hard sessions in `done`, the newest last.
private func chosen(_ kind: WorkoutKind, on day: String, done: [HardSession] = []) throws -> Workout {
    let day = LocalDate(day)!
    var history = History(from: day.adding(days: -89), through: day, timeZone: "UTC")
    for back in 1...84 {
        let date = day.adding(days: -back)
        guard [2, 4, 6].contains(date.weekday) else { continue }
        let km = date.weekday == 6 ? 12.0 : 6
        var run = Run(
            id: "\(back)", day: date, start: evening(back), minutes: km * 6, km: km,
            kind: date.weekday == 6 ? .long : .easy)
        let week = (back - 1) / 7
        if date.weekday == 4, week < done.count {
            run.kind = .quality
            history.hardRuns.append(HardRun(id: run.id, day: date, kind: done.reversed()[week]))
        }
        history.runs.append(run)
    }
    var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
    today.choice = Choice(kind)
    today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(.fine, at: RandomHistory.start))]
    let pick = decide(derive(history, config: Config()), today, config: Config())
    #expect(pick.isByHand)
    return pick.pick
}

@Test func aLongRunEndsFast() throws {
    // Not one of the random ones, so that this fails if the finish never comes.
    let run = try #require(chosen(.long, on: "2026-03-14").run)
    #expect(run.effort == 4 && run.blocks.map(\.repeats) == [1, 6, 1])
    #expect(run.blocks.last?.steps.first?.role == .coolDown)
}

@Test func theKindDoneLongestAgoComesNext() throws {
    func next(_ done: HardSession...) throws -> HardSession? {
        try chosen(.quality, on: "2026-03-12", done: done).run?.session
    }
    #expect(try next(.quick) == .quick, "one quality run so far")
    #expect(try next(.quick, .quick) == .steady)
    #expect(try next(.quick, .steady, .short) == .pyramid)
    #expect(try next(.quick, .steady, .short, .pyramid) == .threshold)
    #expect(try next(.pyramid, .threshold, .long, .steady, .quick, .short) == .pyramid)
}

/// Whatever kind comes up holds to every limit that a quality run has, none comes before its row in the
/// table of docs/running.md, and without a result there is no pace.
@Test(arguments: 1...40)
func everyKindStaysInsideTheLimits(seed: Int) throws {
    let person = RandomRunner(seed: seed)
    let derived = derive(person.history, config: person.config)
    let fewest: [HardSession: Int] = [
        .quick: 0, .steady: 2, .short: 2, .pyramid: 2, .threshold: 4, .long: 4,
    ]
    for choice in [nil, Choice(.quality)] {
        var today = person.today
        today.choice = choice
        let decision = Decision(derived, today, person.config)
        let pick = decision.recommendation()
        var runs = person.history.runs.filter { $0.kind == .quality }.map(\.day)
        for day in pick.week.days where day.main.kind == .quality && day.day >= person.day {
            let run = try #require(day.main.run)
            let kind = try #require(run.session)
            let before = runs.count { (0..<42).contains(day.day.days(since: $0)) }
            #expect(before >= fewest[kind]!, "\(kind) on \(day.day)")
            runs.append(day.day)

            let limits = day.day == person.day ? pick.limits : decision.planner.bounds.later
            #expect(limits.allows(day.main))
            #expect(limits.qualityPerWeek == nil || kind == .quick)
            let most = try #require(run.mostKm)
            #expect(run.km <= most)
            #expect(day.main.minutes ?? 0 <= person.config.plan.freeDay(day.day)?.minutes ?? .max)
            #expect(kind == .quick || run.km <= 0.4 * decision.planner.lengths.weekKm + 1e-9)

            let hard = run.blocks.flatMap(\.steps).filter { $0.kind == .hard }
            #expect(!hard.isEmpty)
            for case .pace(let fastest, let slowest)? in hard.map(\.target) {
                #expect(!person.history.results.isEmpty && fastest < slowest)
                #expect(kind != .quick && kind != .steady)
            }
        }
    }
}

@Suite struct Paces {
    private let day = LocalDate("2026-03-14")!

    /// Runs three times a week, and has done each of `done` some days ago.
    private func log(_ done: [(back: Int, kind: HardSession, result: HardRun.Result?)]) -> DayLog {
        let runs = stride(from: 1, through: 80, by: 2).map {
            Run(
                id: "\($0)", day: day.adding(days: -$0), start: evening($0), minutes: 36, km: 6, kind: .easy)
        }
        var log = DayLog(runs: runs, from: day.adding(days: -89), through: day, config: TrainingConfig())
        log.add(
            hardRuns: done.enumerated().map {
                HardRun(
                    id: "\($0.offset)", day: day.adding(days: -$0.element.back), kind: $0.element.kind,
                    result: $0.element.result)
            })
        log.best = BestResult(day: day.adding(days: -60), km: 5, seconds: 1800)
        return log
    }

    private func target(
        _ kind: HardSession, _ log: DayLog, feelBefore: LocalDate? = nil
    ) -> RunDetails.Step.Target {
        log.target(for: kind, on: day, feelBefore: feelBefore, config: Config())
    }

    /// The example in docs/running.md: the best 5K is 30:00.
    @Test func aResultGivesTwoRanges() {
        let log = log([(40, .short, nil), (35, .short, nil), (30, .threshold, nil), (25, .threshold, nil)])
        #expect(target(.short, log) == .pace(fastest: 360, slowest: 375))
        #expect(target(.threshold, log) == .pace(fastest: 375, slowest: 390))
    }

    @Test func byFeelUntilThereIsSomethingToGoBy() {
        var log = log([(40, .short, nil), (35, .short, nil), (30, .long, nil)])
        #expect(target(.long, log) == .feel, "only one of these so far")
        #expect(target(.short, log, feelBefore: day.adding(days: 1)) == .feel, "a sore spot")
        log.best?.day = day.adding(days: -84)
        #expect(target(.short, log) == .feel, "an old result")
        log.best = nil
        #expect(target(.short, log) == .feel, "no result")
    }

    @Test func pacesFollowHowItWent() {
        // 1% off 360 is 356, and 2% on top is 367.
        let faster = log([(20, .short, .onTarget), (16, .short, .onTarget)])
        #expect(target(.short, faster) == .pace(fastest: 355, slowest: 370))
        let slower = log([(20, .short, .between), (16, .short, .tooHard)])
        #expect(target(.short, slower) == .pace(fastest: 365, slowest: 380))
        // Four in one week are still one step.
        let often = log((13...16).map { ($0, .short, .onTarget) })
        #expect(target(.short, often) == .pace(fastest: 355, slowest: 370))
    }

    @Test func aSessionIsJudgedByItsPlan() throws {
        let pace = RunDetails.Step.Target.pace(fastest: 360, slowest: 375)
        let run = RunDetails(
            km: 6, blocks: [.init(repeats: 3, steps: [.init(kind: .hard, length: .seconds(120))])],
            effort: 8, session: .short)
        func judge(
            _ km: [Double?], effort: Double?, target: RunDetails.Step.Target = pace
        ) -> HardRun.Result? {
            let parts = km.map { HardRun.Part(seconds: 120, km: $0, target: target, isWhole: true) }
            return HardRun(id: "run", day: day, run: run, parts: parts, effort: effort)?.result
        }
        #expect(judge([0.33, 0.33, 0.33], effort: 8) == .onTarget)
        #expect(judge([0.33, 0.33, 0.33], effort: nil) == .between, "nobody said how hard it was")
        #expect(judge([0.33, 0.3, 0.33], effort: 8) == .between, "one was slow")
        #expect(judge([0.33, nil, 0.33], effort: 8) == .between, "one wasn't measured")
        #expect(judge([0.33, 0.33, 0.33], effort: 10) == .tooHard)
        #expect(judge([0.33, 0.33], effort: 6) == .tooHard, "cut short")
        #expect(judge([0.33, 0.33, 0.33], effort: 8, target: .feel) == nil)
    }
}
