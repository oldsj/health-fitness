import Core
import Foundation
import Invented
import Store
import Testing

@testable import AppLogic

// Apple Health, a StrongLifts file and a copy, in any order. Everything in them is invented.

/// 200 days with a lift on two days of each week, some of them saved by two apps.
private let everything = InventedHealth(.runner, days: 200, now: now, calendar: calendar).all
private let lifted = everything.filter { $0.kind == .lift }.sorted { $0.start < $1.start }
private let nights = InventedNights(.nothing, now: now, calendar: calendar)

/// The same lifts as in Health: most at their time, some without one, and some at another time of the day. And two that
/// Health doesn't have, one of them from before everything else.
private let strongLifts: Data = {
    func words(_ date: Date, _ format: String) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return format == "day"
            ? String(format: "%04d/%02d/%02d", parts.year!, parts.month!, parts.day!)
            : String(format: "%02d:%02d", parts.hour!, parts.minute!)
    }
    var rows = lifted.enumerated().map { index, lift in
        let time =
            switch index % 10 {
            case 3: ","
            case 7: "09:00,09:40"
            default: "\(words(lift.start, "time")),\(words(lift.end, "time"))"
            }
        return "\(words(lift.start, "day")),\(index + 1),A,Squat,\(time),5,60"
    }
    let alone = [400, 1].map { ago in
        words(calendar.date(byAdding: .day, value: -ago, to: now)!, "day")
            + ",\(1_000 + ago),A,Squat,07:00,07:30,5,60"
    }
    rows += alone
    let head = "Date,Workout,Workout Name,Exercise,Start Time,End Time,Set 1 (Reps),Set 1 (KG)"
    return Data(([head] + rows).joined(separator: "\n").utf8)
}()

extension Phone {
    fileprivate enum Source: Hashable {
        /// Up to 90 days, a part of what is older, and all of it.
        case recent, someOlder, older
        case lifts, copy
    }

    fileprivate func bring(_ source: Source, copy: Data, at time: Date) async throws {
        let health = FakeHealth(everything)
        switch source {
        case .recent: try await read(health, at: now)
        case .someOlder:
            await health.fail(after: 1)
            await #expect(throws: CocoaError.self) { try await readOlder(health, nights, at: now) }
        case .older: try await readOlder(health, nights, at: now)
        case .copy: _ = try store.bringIn(copy, now: time, in: zone, own: "com.example.app")
        case .lifts:
            let draft = try draft(strongLifts, at: time)
            #expect(draft.isReady)
            try add(draft, at: time)
        }
    }

    /// What there is, without what depends on the order: the times at which something was saved.
    fileprivate func result() throws -> Result {
        try store.read { reader in
            let workouts = try reader.all(Store::Workout.self)
            let all = try reader.lifts().compactMap { try reader.lift($0.id) }.filter {
                $0.state == .finished
            }
            // The one that is logged in both apps is in the file too. If that came first, both are here.
            let ours = all.filter { $0.imported == nil }.map(\.startedAt)
            let lifts = all.filter { $0.imported == nil || !ours.contains($0.startedAt) }
            let ids = Set(lifts.map(\.id))
            return Result(
                all: workouts.count,
                counted: workouts.filter(\.body.counts).map { "\($0.body.type) \($0.body.startedAt.text)" }
                    .sorted(),
                lifts: lifts.map { "\($0.id.text) \($0.doneSets)" }.sorted(),
                links: Dictionary(
                    uniqueKeysWithValues: workouts.filter(\.body.counts).compactMap { workout in
                        workout.body.liftSessionID.flatMap {
                            ids.contains($0) ? ($0, workout.body.startedAt) : nil
                        }
                    }))
        }
    }
    fileprivate struct Result: Equatable {
        var all: Int
        var counted: [String]
        var lifts: [String]
        var links: [RecordID: Moment]
    }
}

@Test func anyOrderOfSourcesGivesTheSame() async throws {
    // A copy from another iPhone, whose Health has the same workouts under other names and a few more of them.
    let other = try Phone()
    let there = everything.map { workout in
        var workout = workout
        workout.id = UUID()
        return workout
    }
    try await other.read(FakeHealth(there))
    try await other.readOlder(FakeHealth(there), nights)
    // One of the lifts was logged in this app too.
    let both = lifted.enumerated().last { ![3, 7].contains($0.offset % 10) }!.element
    try other.logHere(at: both.start)
    try await other.bring(.lifts, copy: Data(), at: now)
    let copy = try other.store.export()

    let orders: [[Phone.Source]] = [
        [.recent, .older, .lifts, .copy], [.recent, .older, .copy, .lifts],
        [.recent, .lifts, .older, .copy], [.recent, .copy, .older, .lifts],
        [.recent, .lifts, .copy, .older], [.recent, .copy, .lifts, .older],
        [.lifts, .recent, .older, .copy], [.lifts, .copy, .recent, .older], [.lifts, .recent, .copy, .older],
        [.copy, .recent, .older, .lifts], [.copy, .lifts, .recent, .older],
        [.copy, .recent, .lifts, .older],
        // The file and the copy come while older months are still being read, and then each of them once more.
        [.recent, .someOlder, .lifts, .copy, .older, .lifts, .copy],
        [.recent, .someOlder, .copy, .older, .lifts, .copy, .lifts, .recent, .older],
    ]
    let unique = Set(everything.filter { $0.source != "com.example.runs" }.map(\.id)).count
    var first: (result: Phone.Result, history: History, pick: Recommendation)?
    for order in orders {
        let phone = try Phone()
        for (index, source) in order.enumerated() {
            try await phone.bring(source, copy: copy, at: now.addingTimeInterval(Double(index)))
        }
        let result = try phone.result()
        // Each workout is here from both phones and counts once.
        #expect(result.all == 2 * everything.count && result.counted.count == unique, "\(order)")
        // Every lift of the file is here once, and each that Health has too has its workout. The one that was
        // logged here finds it by its time.
        #expect(result.lifts.count == lifted.count + 2 && result.links.count == lifted.count - 1, "\(order)")
        let known = try phone.known()
        #expect(known.history.lifts.count > 20)
        #expect(known.history.lifts.count == Set(known.history.lifts.map(\.day)).count, "\(order)")
        guard let first else {
            first = (result, known.history, known.decide())
            continue
        }
        #expect(result == first.result && known.history == first.history, "\(order)")
        #expect(known.decide() == first.pick, "\(order)")
    }
}
