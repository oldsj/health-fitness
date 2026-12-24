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

/// The run by hand on `day` of someone who runs the same `km` on the same weekdays each week, at 6
/// minutes a km. The last few Thursdays were the hard sessions in `done`, the newest last.
private func chosen(
    _ kind: WorkoutKind, on day: String, done: [HardSession] = [], km: [Int: Double] = [2: 6, 4: 6, 6: 12],
    best5K: Double? = nil, feel: Feel = .fine, afterRace: Bool = false, targets: WeekTargets? = nil
) throws -> Workout {
    let day = LocalDate(day)!
    var history = History(from: day.adding(days: -89), through: day, timeZone: "UTC")
    for back in 1...84 {
        let date = day.adding(days: -back)
        guard let km = km[date.weekday] else { continue }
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
    if afterRace {
        history.runs.append(
            Run(id: "race", day: day.adding(days: -1), start: evening(1), minutes: 50, km: 10, kind: .race))
    }
    history.results = best5K.map { [BestResult(day: day.adding(days: -20), km: 5, seconds: $0)] } ?? []
    history.targets = targets
    var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
    today.choice = Choice(kind)
    today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(feel, at: RandomHistory.start))]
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

/// Someone who chooses a quality run on a day that rules one out gets the light one, never a full one.
@Test func byHandOnABadDayItIsTheLightOne() throws {
    let done: [HardSession] = [.threshold, .long, .short, .pyramid, .steady, .quick]
    let usual = [1: 12.0, 2: 12, 4: 12, 6: 12]
    func kind(
        _ feel: Feel = .fine, afterRace: Bool = false, km: [Int: Double]? = nil, _ targets: WeekTargets? = nil
    ) throws -> HardSession? {
        try chosen(
            .quality, on: "2026-03-12", done: done, km: km ?? usual, feel: feel, afterRace: afterRace,
            targets: targets
        ).run?.session
    }
    #expect(try kind() == .threshold)
    #expect(try kind(.tired) == .quick)
    #expect(try kind(.ill) == .quick)
    #expect(try kind(afterRace: true) == .quick)
    // One run a week, so no quality run is due yet.
    #expect(try kind(km: [4: 20]) == .quick)
    // A race sets its own session, but not on such a day.
    let race = WeekTargets(.target, raceDay: LocalDate("2026-04-12"), raceKm: 10)
    #expect(try kind(.fine, race) == .short)
    #expect(try kind(.tired, race) == .quick)
    var racePace = race
    racePace.quality = .racePace2K(.km)
    #expect(try kind(.fine, racePace) == .racePace)
    #expect(try kind(.tired, racePace) == .quick)
}

/// At 4:10 a km for 2 × 20 minutes, whether the pace is shown or, after a sore spot, goes by feel.
@Test func racePaceStaysUnderTheCap() {
    var seen: Set<Bool> = []
    for seed in 1...30 {
        var person = RandomRunner(seed: seed)
        var targets = WeekTargets(.target, raceDay: person.day.adding(days: 40), raceKm: 42.195)
        (targets.quality, targets.racePace) = (.racePace20Minutes, 250)
        person.history.targets = targets
        let usual = Decision(derive(person.history, config: person.config), person.today, person.config)
            .planner
        for feelBefore in [nil, person.day.adding(days: 1)] {
            var bounds = usual.bounds
            bounds.feelBefore = feelBefore
            let planner = WeekPlanner(
                day: usual.day, log: usual.log, bounds: bounds, startWeek: usual.startWeek, saved: nil,
                targets: usual.targets, daysOff: [], config: usual.config)
            let limits = planner.limits(on: usual.day, usual.log)
            let workout = planner.workout(.quality, on: usual.day, limits, minutes: nil, usual.log)
            guard let run = workout?.run, run.session == .racePace else { continue }
            let steps = run.blocks.flatMap { block in (0..<block.repeats).flatMap { _ in block.steps } }
            let km = steps.reduce(0.0) { sum, step in
                guard case .seconds(let seconds) = step.length else { return sum }
                return sum + Double(seconds) / (step.kind == .hard ? 250 : planner.lengths.pace * 60)
            }
            #expect(km <= run.mostKm ?? 0, "seed \(seed)")
            seen.insert(steps.contains { $0.kind == .hard && $0.target != .feel })
        }
    }
    #expect(seen == [true, false])
}

/// Easy at 6:00 a km and a 5K in 20:00: a hard part goes further than at 80% of the easy pace. The
/// distance cap holds at the pace that a session by feel is likely to be run at.
@Test func aSessionByFeelStaysUnderTheCap() throws {
    let run = try #require(
        chosen(
            .quality, on: "2026-03-12", done: [.quick, .steady, .short, .pyramid, .threshold],
            km: [1: 8.5, 2: 8.5, 4: 8.5, 6: 8.5], best5K: 1200
        ).run)
    let steps = run.blocks.flatMap { block in (0..<block.repeats).flatMap { _ in block.steps } }
    let km = steps.reduce(0.0) { sum, step in
        guard case .seconds(let seconds) = step.length else { return sum }
        return sum + Double(seconds) / (step.kind == .hard ? 240 : 360)
    }
    #expect(run.session == .long && steps.first { $0.kind == .hard }?.target == .feel)
    let most = try #require(run.mostKm)
    #expect(km <= most && most < 9.4)

    // A fast finish: 2 minutes at 4:00 a km, then 11 easy ones.
    let long = try #require(chosen(.long, on: "2026-03-14", best5K: 1200).run)
    guard long.blocks.count == 3, case .km(let steady) = long.blocks[0].steps[0].length else {
        Issue.record("no fast finish")
        return
    }
    #expect(steady + 2.0 / 4 + 11.0 / 6 <= long.km + 1e-9)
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

    @Test func aResultThatNobodyCanRunIsRefused() {
        let wrong = BestResult(day: day.adding(days: -5), km: 5, seconds: 60)
        let right = BestResult(day: day.adding(days: -30), km: 5, seconds: 1800)
        #expect(BestResult.best(of: [wrong, right], on: day) == right)
        var log = log([(40, .short, nil), (35, .short, nil)])
        log.best = wrong
        #expect(target(.short, log) == .feel)
        // A half marathon says nothing about these paces, but a race may be predicted from it.
        let half = BestResult(day: day.adding(days: -5), km: 21.1, seconds: 7200)
        #expect(half.isPossible && !half.counts(on: day))
    }

    @Test func aSessionThatWasTooHardMakesTheNextNoLonger() {
        let failed = log([(14, .threshold, .tooHard), (7, .threshold, .tooHard)])
        #expect(failed.session(.threshold, on: day) == .threshold(minutes: 8))
        let went = log([(14, .threshold, nil), (7, .threshold, .between)])
        #expect(went.session(.threshold, on: day) == .threshold(minutes: 12))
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
        #expect(judge([0.33, 0.33], effort: 6, target: .feel) == .tooHard, "cut short by feel")
        #expect(judge([0.33, 0.33, 0.33], effort: 10, target: .feel) == .tooHard)
        #expect(judge([], effort: 10) == nil, "nobody recorded its parts")
    }
}
