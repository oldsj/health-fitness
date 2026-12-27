import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

/// How much, what the user likes and what is only needed: saved with the week, in every copy, and on the watch.
@Test func howMuchIsSavedInACopyAndGoesToTheWatch() async throws {
    let phone = try Phone()
    var week = WeekSettings(locale: Locale(identifier: "en_US"))
    week.mix = StartingMix.running.mix()
    try phone.store.write(now: now.addingTimeInterval(-60)) { [week] in try week.save($0) }
    // As a version without levels saved it.
    try phone.store.write(now: now.addingTimeInterval(-50)) { writer in
        var values = try writer.reader.config()?.body.values ?? [:]
        guard case .object(var plan) = values["plan"] else { return }
        for key in ["level", "liked", "onlyNeeded"] { plan[key] = nil }
        values["plan"] = .object(plan)
        try writer.saveConfig(values)
    }
    #expect(try phone.store.read { try WeekSettings($0) } == week)
    #expect(try phone.known().config.plan.level == .normal)

    week.level = .aggressive
    week.marks = [.rides: .liked, .lifts: .onlyNeeded]
    try phone.store.write(now: now) { [week] in try week.save($0) }
    let other = try Phone()
    _ = try other.store.bringIn(phone.store.export())
    #expect(try other.store.read { try WeekSettings($0) } == week)
    let known = try other.known()
    let sent = try JSONDecoder().decode(DaySnapshot.self, from: JSONEncoder().encode(known.snapshot))
    for plan in [known.config.plan, sent.config.plan] {
        #expect(plan.level == .aggressive && plan.liked == [.rides] && plan.onlyNeeded == [.lifts])
    }

    // A level that this version doesn't know is an error, like any other setting that is damaged.
    try other.store.write(now: now + 1) { writer in
        var values = try writer.reader.config()?.body.values ?? [:]
        guard case .object(var plan) = values["plan"] else { return }
        plan["level"] = "extreme".json
        values["plan"] = .object(plan)
        try writer.saveConfig(values)
    }
    #expect(throws: (any Error).self) { try other.store.read { try WeekSettings($0) } }
}

/// The app can put a better guess in the place of an open week. What the user said beside it stays.
@Test func aGuessKeepsTheLevel() async throws {
    let phone = try Phone()
    var open = WeekSettings(locale: Locale(identifier: "en_US"))
    open.level = .relaxed
    try phone.store.write(now: Date(timeIntervalSince1970: 0)) { [open] in try open.save($0) }
    try await phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    #expect(try phone.store.guessWeek(phone.known(), locale: Locale(identifier: "en_US")))
    let week = try #require(try phone.store.read { try WeekSettings($0) })
    #expect(!week.isOpen && week.level == .relaxed)
}
