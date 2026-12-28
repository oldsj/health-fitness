import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

extension Phone {
    fileprivate func text(_ allowed: ClaudePermission) throws -> String {
        let known = try known()
        return try store.read { try known.textForClaude(allowed, known.decide(), $0) }
    }
}

/// Without a `ClaudePermission` nothing can be written for Claude, and only a yes to the list as it is makes one.
@Test func claudeIsOffUntilAYesToThisList() throws {
    let phone = try Phone()
    func again() -> LocalState { LocalStateFile(beside: phone.url, of: phone.store, now: now).state }
    #expect(phone.file.state.claude == nil && !phone.file.state.hasAnsweredClaude)

    try phone.file.update { $0.turnOffClaude() }
    #expect(again().claude == nil && again().hasAnsweredClaude && !again().needsNewYesForClaude)

    try phone.file.update { $0.turnOnClaude() }
    #expect(again().claude?.groups == [])
    try phone.file.update { $0.turnOnClaude([.painAndIllness]) }
    #expect(again().claude?.groups == [.painAndIllness])

    // One more thing on the list, or somebody else who gets it.
    #expect(again().claude(list: ClaudeItem.list + ["shoe_size"]) == nil)
    #expect(again().claude(list: ["to_somebody_else"] + ClaudeItem.list.dropFirst()) == nil)
    var old = again()
    old.claudeChoice = ClaudeChoice(isOn: true, list: ["to_anthropic", "distance"], groups: [.sleepAndHeart])
    #expect(old.claude == nil && old.needsNewYesForClaude && old.hasAnsweredClaude)

    // It stays on this phone: a copy doesn't have it, and another database starts without it.
    let copy = try #require(String(data: phone.store.export(), encoding: .utf8))
    #expect(!copy.localizedCaseInsensitiveContains("claude") && !copy.contains("to_anthropic"))
    #expect(try LocalStateFile(beside: phone.url, of: Phone().store, now: now).state.claude == nil)

    try phone.file.update { $0.turnOffClaude() }
    try phone.file.update { $0.turnOnClaude() }
    #expect(again().claude?.groups == [])
}

@Test func theTextForClaudeHasOnlyWhatIsSwitchedOn() async throws {
    let phone = try Phone()
    try phone.store.write(now: now.addingTimeInterval(-9 * 86_400)) {
        var week = WeekSettings(locale: Locale(identifier: "de_DE"))
        (week.mix, week.minutes[0]) = (StartingMix.running.mix(), 0)
        try week.save($0)
    }
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    try await phone.read(InventedNights(.runner, days: 90, now: now, calendar: calendar))
    let spot = try phone.openKnee()
    try phone.checkIn(spot, during: 3, at: now)

    // A lift with an exercise that the user renamed and a note.
    _ = try phone.start()
    let next = try #require(try phone.next(phone.liftDay()))
    let first = try #require(next.plan.exercises.first)
    try phone.store.write(now: now) { writer in
        let id = try #require(RecordID(first.exerciseID))
        var saved = try #require(try writer.reader.find(SavedExercise.self, id)).body
        saved.name = "Invented nickname"
        try writer.save(saved, id: id)
        var lift = try writer.startLift(
            next.plan, from: next.book, gym: next.gymID, day: Day(today), tz: zone.identifier)
        for set in lift.exercises.flatMap(\.sets) {
            lift = try writer.logSet(set.id, in: lift.id, reps: set.plan.reps, weight: .kg(47.5))
        }
        try writer.saveNote("Invented note", in: lift.id)
        _ = try writer.finishLift(lift.id)
    }

    func text(_ groups: Set<ClaudeGroup>) throws -> String {
        try phone.file.update { $0.turnOnClaude(groups) }
        return try phone.text(#require(phone.file.state.claude))
    }
    let sleep = ["asleep", "HRV", "heart rate", "Recovery score"]
    let pain = ["knee", "My sore spots", "in the morning", "during training", "Illness:"]
    let closed = try text([])
    for word in sleep + pain { #expect(!closed.contains(word), "\(word)") }
    #expect(closed.contains("Not shared here: sleep and heart, sore spots and illness, weight and food."))
    #expect(closed.contains("Days that aren't free: Monday."))
    #expect(closed.contains(" at 47.5 kg") && closed.contains("run easy"))
    #expect(closed.contains("A limit that isn't shared here is on"))

    let nights = try text([.sleepAndHeart])
    for word in sleep { #expect(nights.contains(word), "\(word)") }
    for word in pain { #expect(!nights.contains(word), "\(word)") }
    let spots = try text([.painAndIllness])
    for word in sleep { #expect(!spots.contains(word), "\(word)") }
    #expect(spots.contains("left knee") && spots.contains("3 of 10 during training"))

    // Nothing typed, no ID, no app and no clock time, whatever is on.
    let all = try text(Set(ClaudeGroup.allCases))
    #expect(!all.contains("Invented") && !all.contains("com.example") && !all.contains(zone.identifier))
    #expect(all.firstMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-/.ignoresCase()) == nil)
    #expect(all.firstMatch(of: /\d\d:\d\d/) == nil)
}
