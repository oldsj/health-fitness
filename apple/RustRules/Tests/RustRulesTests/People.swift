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
    /// What came in after the first time that Health was read.
    var new: [HealthWorkout] = []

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

    init(new: [HealthWorkout]) { self.new = new }

    /// 3 easy km every Monday for six weeks, and maybe this Monday too.
    init(mondaysWithThisOne isThisOne: Bool) {
        all = stride(from: 37, through: isThisOne ? 2 : 9, by: -7).map { ago in
            HealthWorkout(.run, daysAgo: ago, minutes: 20, km: 3, effort: 3)
        }
    }

    func workouts(from: Date, to: Date) -> [HealthWorkout] {
        all.filter { from <= $0.start && $0.start < to }
    }
    func bookmark() -> Data { Data() }
    func changes(since bookmark: Data) -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data) {
        (new, [], bookmark)
    }
    func effortChanges(since bookmark: Data?) -> (hasChanged: Bool, bookmark: Data) {
        (bookmark == nil, Data())
    }
    func averageHeartRate(from: Date, to: Date) -> Double? { nil }
    func sharedFrom() -> Date? { nil }
    func oldest() -> Date? { all.map(\.start).min() }
    func stillThere(of ids: Set<UUID>) -> Set<UUID> { ids.intersection(all.map(\.id)) }
}

extension HealthWorkout {
    init(_ kind: Kind, daysAgo: Int, minutes: Double, km: Double? = nil, effort: Double) {
        let start = now.addingTimeInterval(-Double(daysAgo) * 86_400 - 4 * 3_600)
        self.init(
            id: UUID(), kind: kind, start: start, end: start.addingTimeInterval(minutes * 60), timeZone: zone,
            source: "com.example.app.watchkitapp", km: km, activeMinutes: minutes, effort: effort)
    }
}

func later(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }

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
        try await read(source)
    }

    func read(_ source: any HealthSource, at time: Date = now) async throws {
        try await HealthImport(into: store, from: source, file: file, own: "com.example.app").run(
            now: time, in: zone)
    }

    /// Somebody who said "I haven't run" when they began, and wants one run a week.
    static func oneRunAWeek(withThisMonday isThisOne: Bool = true) async throws -> Phone {
        let phone = try await Phone(SomeHealth(mondaysWithThisOne: isThisOne)) { week in
            (week.mix.long, week.mix.quality, week.mix.easy) = (0, 0, 1)
            week.minutes = .init(repeating: 120, count: 7)
        }
        try phone.store.write(now: phone.before(38)) {
            try $0.answer(Question.longestRunKm, .number(0), on: today.adding(days: -38))
        }
        try phone.say(.fine)
        return phone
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

    /// A suggestion for this week, with one workout for each of these days ahead.
    func suggest(_ workouts: [Int: String]) throws {
        let days = workouts.sorted { $0.key < $1.key }.map { ahead, workout in
            #"{"day": "\#(Day(today.adding(days: ahead)).text)", "workouts": [\#(workout)]}"#
        }
        let monday = Day(today.weekStart).text
        let proposal = try Proposal.read(
            JSON(
                parsing: Data(
                    """
                    {"proposal_id": "\(RecordID.new().text)", "made_at": "\(Moment(now).text)", "made_on": "\(Day(today).text)",
                    "from": "claude", "made_from": {"week_start": "\(monday)", "version": "invented", "days": []},
                    "weeks": [{"start": "\(monday)", "days": [\(days.joined(separator: ","))]}]}
                    """.utf8)))
        try store.write(now: later(1)) { _ = try $0.put(proposal, id: Proposal.id) }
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

    func before(_ daysAgo: Int) -> Date { now.addingTimeInterval(Double(daysAgo) * -86_400) }
}
