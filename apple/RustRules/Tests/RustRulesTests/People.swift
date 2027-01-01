import AppLogic
import Core
import Foundation
import Invented
import Testing

@testable import Store

// Invented people on a real database, from Health to `Known`.

let zone = TimeZone(identifier: "America/Chicago")!
let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}()
/// Noon on a Wednesday.
let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 18, hour: 12))!
let today = LocalDate("2026-03-18")!

/// The same numbers on every machine (SplitMix64).
struct Random {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var it = state
        it = (it ^ (it >> 30)) &* 0xbf58_476d_1ce4_e5b9
        it = (it ^ (it >> 27)) &* 0x94d0_49bb_1331_11eb
        return it ^ (it >> 31)
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
    mutating func chance(_ percent: Int) -> Bool { int(1...100) <= percent }
    mutating func pick<Value>(_ all: [Value]) -> Value { all[int(0...all.count - 1)] }
}

/// Runs, lifts, rides and walks on usual weekdays, now and then not, with a length of the day.
struct SomeHealth: HealthSource {
    var all: [HealthWorkout] = []

    init(_ random: inout Random, days: Int, daysOff: Int, km: Double) {
        let usual = (0..<7).map { _ in
            random.pick([.run, .run, .run, .lift, .lift, .ride, .walk, nil, nil] as [HealthWorkout.Kind?])
        }
        for ago in stride(from: days, to: daysOff, by: -1) {
            guard let kind = usual[ago % 7], !random.chance(15) else { continue }
            let start = now.addingTimeInterval(-Double(ago) * 86_400 - 4 * 3_600)
            let length = kind == .run ? km * Double(random.int(7...13)) / 10 : 0
            let minutes = kind == .run ? length * 6 : Double(random.int(25...70))
            all.append(
                HealthWorkout(
                    id: UUID(), kind: kind, start: start, end: start.addingTimeInterval(minutes * 60),
                    timeZone: zone, source: "com.example.app.watchkitapp", km: kind == .run ? length : nil,
                    activeMinutes: minutes, effort: random.chance(80) ? Double(random.int(2...8)) : nil))
        }
    }

    func workouts(from: Date, to: Date) -> [HealthWorkout] {
        all.filter { from <= $0.start && $0.start < to }
    }
    func bookmark() -> Data { Data() }
    func changes(since bookmark: Data) -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data) {
        ([], [], bookmark)
    }
    func effortChanges(since bookmark: Data?) -> (hasChanged: Bool, bookmark: Data) {
        (bookmark == nil, Data())
    }
    func averageHeartRate(from: Date, to: Date) -> Double? { nil }
    func sharedFrom() -> Date? { nil }
    func oldest() -> Date? { all.map(\.start).min() }
    func stillThere(of ids: Set<UUID>) -> Set<UUID> { ids.intersection(all.map(\.id)) }
}

struct Phone {
    let store: Store
    let file: LocalStateFile

    init(_ source: any HealthSource, _ change: (inout WeekSettings) -> Void = { _ in }) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "rules-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "app.sqlite")
        store = try Store(url: url, as: .phone, now: now)
        file = LocalStateFile(beside: url, of: store, now: now)
        var week = WeekSettings(locale: Locale(identifier: "de_DE"))
        week.mix = StartingMix.running.mix()
        change(&week)
        try store.write(now: now.addingTimeInterval(-60 * 86_400)) { [week] in try week.save($0) }
        try await HealthImport(into: store, from: source, file: file, own: "com.example.app").run(
            now: now, in: zone)
    }

    static func runner(_ change: (inout WeekSettings) -> Void = { _ in }) async throws -> Phone {
        let phone = try await Phone(InventedHealth(.runner, now: now, calendar: calendar), change)
        try phone.say(.fine)
        return phone
    }

    func known(at time: Date = now) throws -> Known {
        try store.refresh(health: file.state.health, now: time, in: zone)
    }

    func say(_ feel: DayFeel.Feel, daysAgo: Int = 0) throws {
        try store.write(now: before(daysAgo)) { try $0.saveFeel(feel, on: Day(today.adding(days: -daysAgo))) }
    }

    @discardableResult
    func openSpot(_ area: BodyArea, daysAgo: Int = 0, signs: Set<PainSign> = []) throws -> RecordID {
        var draft = SpotDraft(area: area)
        (draft.side, draft.isNew, draft.signs, draft.tissueAnswer) = (.left, true, signs, .yes)
        let known = try known(at: before(daysAgo))
        var id: RecordID?
        try store.write(now: before(daysAgo)) { [draft] in id = try $0.openSpot(draft, known) }
        return try #require(id)
    }

    func morning(_ spot: RecordID, pain: Int, daysAgo: Int) throws {
        let day = Day(today.adding(days: -daysAgo))
        try store.write(now: before(daysAgo)) {
            _ = try $0.savePainCheck(
                issue: spot, day: day, moment: .morning, thisMorning: pain, signs: [], today: day)
        }
    }

    private func before(_ daysAgo: Int) -> Date { now.addingTimeInterval(Double(daysAgo) * -86_400) }
}
