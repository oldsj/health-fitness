import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

extension Phone {
    fileprivate static func runner() async throws -> Phone {
        let phone = try Phone()
        var week = WeekSettings(locale: Locale(identifier: "de_DE"))
        week.mix = StartingMix.running.mix()
        try phone.store.write(now: now.addingTimeInterval(-9 * 86_400)) { try week.save($0) }
        try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
        return phone
    }

    /// What the app does when it opens, and after every change.
    @discardableResult
    fileprivate func open(at time: Date) throws -> (known: Known, pick: Recommendation) {
        let known = try known(at: time)
        let pick = known.decide()
        try store.write(now: time) { try $0.keep(pick, known) }
        return (known, pick)
    }
}

@Test func aRaceShapesTheWeekUntilItIsRemoved() async throws {
    let phone = try await Phone.runner()
    let before = try phone.open(at: now)
    #expect(before.pick.goal == nil)

    // Far too soon. The risk counts only with the text that was shown.
    var race = RaceGoal(km: 42.195, day: today.adding(days: 56), setOn: today)
    let plan = before.known.plan(for: race)
    #expect(plan.verdict == .tooTight)
    race.riskAccepted = true
    #expect(throws: StoreError.self) {
        try phone.store.write(now: now) { [race] in try $0.setRace(race) }
    }
    let text = try #require(before.known.plan(for: race).risk(in: .km))
    try phone.store.write(now: now.addingTimeInterval(1)) { [race] in
        try $0.setRace(race, shownRisk: text)
    }
    let ahead = try phone.open(at: now.addingTimeInterval(2))
    #expect(ahead.pick.goal?.isBestEffort == true && ahead.known.acceptedRisk == text)
    #expect(ahead.known.race == race)

    // Another day takes the risk back, and the old text doesn't hold for it.
    race.day = race.day.adding(days: 7)
    #expect(!race.riskAccepted)
    race.riskAccepted = true
    #expect(throws: StoreError.self) {
        try phone.store.write(now: now.addingTimeInterval(3)) { [race] in try $0.setRace(race) }
    }
    race.riskAccepted = false
    try phone.store.write(now: now.addingTimeInterval(4)) { [race] in try $0.setRace(race) }
    let later = try phone.open(at: now.addingTimeInterval(5))
    #expect(later.pick.goal?.isBestEffort == false && later.known.acceptedRisk == nil)

    try phone.store.write(now: now.addingTimeInterval(6)) { try $0.endGoal() }
    let after = try phone.open(at: now.addingTimeInterval(7))
    #expect(after.pick.goal == nil && after.pick.week == before.pick.week)
}

@Test func theRiskIsSaidOnceMoreInRaceWeek() async throws {
    let phone = try await Phone.runner()
    var race = RaceGoal(km: 42.195, day: today.adding(days: 5), setOn: today)
    race.riskAccepted = true
    try phone.store.write(now: now) { [race] in try $0.setRace(race, shownRisk: "This very text.") }
    let known = try phone.open(at: now.addingTimeInterval(1)).known
    let before = try #require(known.beforeRace)
    #expect(before.risk == "This very text." && !before.advice.isEmpty)
    try phone.store.write(now: now.addingTimeInterval(2)) { try $0.readBeforeRace(before.key, known) }
    #expect(try phone.known(at: now.addingTimeInterval(3)).beforeRace == nil)
}

/// Nobody said that the run was the race, and the next one is set the day after.
@Test func anOldRaceIsNotTheLongestTrainingRun() async throws {
    /// - Parameter answer: To "Was it a race?", which the app asks about a run this long.
    func longestKm(
        removedAfter days: Int, answer: Bool? = nil, to question: String = Question.wasRace
    ) async throws -> Double {
        let phone = try await Phone.runner()
        let race = RaceGoal(km: 21.1, day: today, setOn: today.adding(days: -70))
        try phone.store.write(now: now.addingTimeInterval(-10 * 86_400)) { try $0.setRace(race) }
        let run = HealthWorkout(
            id: UUID(), kind: .run, start: now, end: now.addingTimeInterval(7_800), timeZone: zone,
            source: "com.example.runs", km: 21.3)
        let next = RaceGoal(km: 10, day: today.adding(days: 60), setOn: today.adding(days: 1))
        try phone.store.write(now: now.addingTimeInterval(Double(days) * 86_400)) { try $0.setRace(next) }
        try await phone.read(FakeHealth([run]), at: run.end)
        let later = now.addingTimeInterval(20 * 86_400)
        var known = try phone.known(at: later)
        #expect((known.possibleRace?.km == 21.3) == (days < 0))
        if let answer {
            let race = try #require(known.possibleRace)
            #expect(
                try known.openQuestions(phone.store.read { try WeekSettings($0)! }).first
                    == .wasRace(race))
            try phone.store.write(now: later) {
                try $0.answer(question, .bool(answer), on: today.adding(days: 20), about: race.id)
            }
            known = try phone.known(at: later)
            #expect(known.possibleRace == nil)
        }
        return try #require(known.log.longestKm(on: known.today))
    }
    #expect(try await longestKm(removedAfter: 1) < 12)
    // The race was off before its day, so only the user can say what this was.
    #expect(try await longestKm(removedAfter: -2) < 12)
    #expect(try await longestKm(removedAfter: -2, answer: true) < 12)
    #expect(try await longestKm(removedAfter: -2, answer: false) == 21.3)
    // A distance that isn't right is no training run of that length either.
    #expect(try await longestKm(removedAfter: -2, answer: true, to: Question.wrongDistance) < 12)
}

@Test func aMoveByHandStays() async throws {
    let phone = try await Phone.runner()
    let (known, pick) = try phone.open(at: now)
    // The first move of a day ahead that fits.
    let ahead = pick.week.days.filter { $0.day > today }
    let options = ahead.filter { $0.main.kind != .rest }.flatMap { from in
        ahead.filter { $0.day != from.day && $0.main.kind == .rest }
            .map { WeekMove(from.main.kind, from: from.day, to: $0.day) }
    }
    var found: (move: WeekMove, week: WeekPlan)?
    for move in options where found == nil {
        if case .fits(let week, _, _) = known.check(move) { found = (move, week) }
    }
    let (move, week) = try #require(found)
    func kinds(_ week: WeekPlan) -> [WorkoutKind] {
        week.days.filter { $0.day > today }.map(\.main.kind)
    }
    try phone.store.write(now: now.addingTimeInterval(1)) { try $0.move(move, to: week, known) }
    let moved = try phone.open(at: now.addingTimeInterval(2))
    #expect(kinds(moved.pick.week) == kinds(week) && kinds(week) != kinds(pick.week))
    #expect(moved.known.hasMoves)

    // Feeling tired changes today, and the move stays. So it does the day after. (A workout that was
    // missed comes before a move, so today's is done.)
    try phone.store.write(now: now.addingTimeInterval(3)) { try $0.saveFeel(.tired, on: Day(today)) }
    let tired = try phone.open(at: now.addingTimeInterval(4)).pick
    #expect(tired.week[move.to]?.main.kind == move.kind)
    if tired.pick.kind != .rest {
        try phone.store.write(now: now.addingTimeInterval(3_600)) {
            try $0.save(
                Store::Workout(
                    type: tired.pick.kind.isRun ? "run" : tired.pick.kind.rawValue,
                    startedAt: Moment(now.addingTimeInterval(1_800)),
                    endedAt: Moment(now.addingTimeInterval(3_600)), day: Day(today), tz: zone.identifier,
                    sourceBundle: "com.example.test", km: tired.pick.run?.km))
        }
        try phone.open(at: now.addingTimeInterval(3_601))
    }
    let next = try phone.open(at: now.addingTimeInterval(86_400))
    #expect(next.known.hasMoves && next.pick.week[move.to]?.main.kind == move.kind)

    try phone.store.write(now: now.addingTimeInterval(86_401)) { try $0.putBackMoves(next.known) }
    #expect(try !phone.known(at: now.addingTimeInterval(86_402)).hasMoves)
}
