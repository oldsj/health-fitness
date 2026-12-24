import Foundation
import Testing

@testable import Core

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
        for back in 1...84 {
            let date = day.adding(days: -back)
            let kind: RunKind? =
                switch date.weekday {
                case 2: .easy
                case 4: random.pick([.easy, .quality])
                case 6: .long
                default: nil
                }
            guard let kind, random.chance(0.9) else { continue }
            let km = kind == .long ? longKm : max(3, longKm / 2)
            history.runs.append(
                Run(
                    id: "run\(back)", day: date, start: RandomHistory.start, minutes: km * 6.5, km: km,
                    kind: kind))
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
        #expect(try JSONDecoder().decode(QualitySession.self, from: JSONEncoder().encode(.light)) == .light)
    }
}

extension RunDetails {
    fileprivate var hasFastFinish: Bool { blocks.contains { $0.steps.contains { $0.role == .quick } } }
}

/// A fast finish never makes the long run longer, never comes on a day that rules out a quality run,
/// and comes at most once a week. Also for a long run chosen by hand.
@Test(arguments: 1...60)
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

@Test func aLongRunEndsFast() throws {
    // Not one of the random ones, so that this fails if the finish never comes.
    var history = History(from: LocalDate("2026-01-05")!, through: LocalDate("2026-03-14")!, timeZone: "UTC")
    for back in 1...60 {
        let day = history.through.adding(days: -back)
        guard [2, 4, 6].contains(day.weekday) else { continue }
        let km = day.weekday == 6 ? 12.0 : 6
        history.runs.append(
            Run(
                id: "\(back)", day: day, start: RandomHistory.start, minutes: km * 6, km: km,
                kind: day.weekday == 6 ? .long : .easy))
    }
    var today = Today(at: LocalMoment(day: history.through, hour: 7), trainingThrough: history.through)
    today.choice = Choice(.long)
    today.wellbeing = [WellbeingDay(day: today.day, feel: FeelAnswer(.fine, at: RandomHistory.start))]
    let pick = decide(derive(history, config: Config()), today, config: Config()).pick
    let run = try #require(pick.run)
    #expect(pick.kind == .long && run.effort == 4 && run.blocks.map(\.repeats) == [1, 6, 1])
    #expect(run.blocks.last?.steps.first?.role == .coolDown)
}
