import Foundation
import Testing

@testable import Store

private let marker = 98_765.25
private func steps(_ text: String, _ value: Double, kind: String = "stepCount") -> HealthDay {
    HealthDay(kind: kind, day: day(text), value: value, min: value - 1, max: value + 1, unit: "count")
}

/// What was deleted in Health is gone, another kind and other days stay, and a day without a value isn't zero.
@Test func healthDaysTakeThePlaceOfWhatWasThere() throws {
    let store = try TestFolder().store()
    let all = [steps("2026-03-01", 1), steps("2026-03-02", 2), steps("2026-03-04", 4)]
    let other = steps("2026-03-02", 9, kind: "heartRate")
    try store.write(now: at("04T12:00")) {
        try $0.replaceHealthDays(of: ["stepCount"], from: nil, through: day("2026-03-04"), with: all)
        try $0.replaceHealthDays(of: ["heartRate"], from: nil, through: day("2026-03-04"), with: [other])
        try $0.replaceHealthDays(
            of: ["stepCount"], from: day("2026-03-02"), through: day("2026-03-03"),
            with: [steps("2026-03-03", 3)])
    }
    #expect(try store.read { try $0.healthDays("stepCount") } == [all[0], steps("2026-03-03", 3), all[2]])
    #expect(try store.read { try $0.healthDays("heartRate") } == [other])
    #expect(
        try store.read { try $0.healthDaysHere() } == [
            .init(kind: "heartRate", days: 1, from: day("2026-03-02")),
            .init(kind: "stepCount", days: 3, from: day("2026-03-01")),
        ])
    #expect(throws: StoreError.self) {
        try store.write(now: at("04T12:00")) {
            try $0.replaceHealthDays(
                of: ["stepCount"], from: day("2026-03-02"), through: day("2026-03-03"), with: [all[0]])
        }
    }
    #expect(try store.read { try $0.healthDays("stepCount") }.count == 3)
}

/// They stay on this phone: no kind of record holds them, so nothing that is made of records can.
@Test func healthDaysAreNeverSyncedOrExported() throws {
    let store = try TestFolder().store()
    let peer = RecordID.new()
    try store.write(now: at("04T12:00")) { try $0.connect(to: peer, sending: Set(Kind.allCases)) }
    try Samples.fill(store)
    let before = (try store.export(), try store.read { try $0.unsent(to: peer) })
    #expect(!before.1.isEmpty)
    let changes = try store.write(now: at("04T12:00")) {
        try $0.replaceHealthDays(
            of: ["stepCount"], from: nil, through: day("2026-03-04"), with: [steps("2026-03-04", marker)])
    }
    #expect(changes.isEmpty)
    #expect(try store.export() == before.0)
    #expect(try store.read { try $0.unsent(to: peer) } == before.1)
    #expect(!Kind.allCases.map(\.rawValue).contains { $0.contains("health") })

    let watch = try TestFolder().store(as: .watch)
    #expect(throws: StoreError.self) {
        try watch.write(now: at("04T12:00")) {
            try $0.replaceHealthDays(of: ["stepCount"], from: nil, through: day("2026-03-04"), with: [])
        }
    }
}
