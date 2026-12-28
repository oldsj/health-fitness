import Core
import Foundation
import Testing
import Vectors

/// The day examples 1 to 24 of `docs/recommendation.md`, from `vectors/days.json`.
@Test(arguments: try dayStories())
func dayStory(_ story: DayStory) throws {
    let inputs = try story.inputs()
    let pick = inputs.decide()
    let expect = story.expect
    #expect(pick.pick.kind == expect.pick)
    #expect(pick.isByHand == (story.choice != nil))
    if let km = expect.km { #expect(pick.pick.run?.km == km) }
    if let minutes = expect.minutes { #expect(pick.pick.minutes == minutes) }
    if let light = expect.light { #expect(pick.pick.isLight == light) }
    if let reason = expect.reason { #expect(pick.reason.text == reason) }
    if let rule = expect.rule { #expect(pick.reason.rule.name == rule) }
    if let safety = expect.safety { #expect(pick.safety ?? [] == safety) }
    #expect(pick.goal?.verdict == expect.verdict)
    if let score = expect.score { #expect(pick.facts.recovery?.score?.value == score) }

    let week = pick.week.days.map { day in
        let kinds = day.done + [day.main, day.second?.workout].compactMap { $0?.kind }.filter { $0 != .rest }
        return kinds.isEmpty ? "rest" : kinds.map(\.rawValue).joined(separator: "+")
    }
    #expect(week == expect.week)
    for (weekday, minutes) in expect.weekMinutes ?? [:] {
        #expect(pick.week.days[Int(weekday)! - 1].main.minutes == minutes)
    }

    if let offered = expect.changeToday {
        #expect(
            (pick.alternatives + (pick.yourOwn ?? []) + pick.somethingElse).map(DayStory.Offered.init)
                == offered)
        #expect((pick.leftOut ?? []).map(DayStory.LeftOut.init) == expect.leftOut ?? [])
    }

    // For a mix without runs nothing is about running, unless the user picks a run.
    if story.settings?.mix != nil, inputs.snapshot.config.plan.mix.runs == 0, story.choice == nil,
        story.race == nil
    {
        #expect(pick.facts.running == nil && !pick.missing.contains(.longestRun))
        #expect(!([pick.reason.text] + pick.wouldChange).joined().contains("run"))
        #expect(!(pick.alternatives + pick.somethingElse).contains { $0.choice.kind.isRun })
    }
}

func dayStories() throws -> [DayStory] {
    let folder = URL(filePath: #filePath).deletingLastPathComponent()
    return try DayStory.read(Data(contentsOf: folder.appending(path: "../../../../../vectors/days.json")))
}

extension DayStory.Offered {
    init(_ option: Option) {
        let workout = option.workout
        let most = workout.isFree ? workout.run?.mostKm : nil
        self.init(
            kind: option.choice.kind, own: option.choice.own.map { _ in true },
            km: workout.isFree ? nil : workout.run?.km, mostKm: most.map { ($0 * 100).rounded() / 100 },
            light: workout.isLight ? true : nil, rule: option.note?.rule.name)
    }
}

extension DayStory.LeftOut {
    init(_ leftOut: LeftOut) { self.init(kinds: leftOut.kinds, rule: leftOut.reason.rule.name) }
}

extension DayStory: CustomTestStringConvertible {
    public var testDescription: String { id }
}
