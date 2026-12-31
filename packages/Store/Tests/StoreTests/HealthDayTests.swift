import Foundation
import Testing

@testable import Store

private let server = RecordID("0c0c0c0c-0000-4000-8000-0000000000ff")!
private func steps(_ text: String, _ value: Double, kind: String = "stepCount") -> HealthDay {
    HealthDay(kind: kind, day: day(text), value: value, min: value - 1, max: value + 1, unit: "count")
}

extension Store {
    /// What Health has of one kind, all of it.
    @discardableResult
    func readHealth(_ time: String, _ days: [HealthDay], kind: String = "stepCount") throws -> [Record] {
        try write(now: at(time)) {
            try $0.replaceHealthDays(of: [kind], from: nil, through: day("2026-03-04"), with: days)
        }
    }
    fileprivate func steps() throws -> [HealthDay] { try read { try $0.healthDays("stepCount") } }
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

/// Health is read again all the time. Only a day that changed is an edit, and one that was deleted stays deleted,
/// whoever still has it.
@Test func aReadingIsSentOnceForEachChange() throws {
    let store = try TestFolder().store()
    try store.write(now: at("04T06:00")) { try $0.connect(to: server, sending: [.healthDay]) }
    let days = [steps("2026-03-01", 0.1 + 0.2), steps("2026-03-02", 2), steps("2026-03-04", 4)]
    let first = try store.readHealth("04T07:00", days)
    #expect(first.count == 3 && Set(first.map(\.id)).count == 3)
    // The same samples in another order, which add up to another last digit.
    #expect(try store.readHealth("04T08:00", [steps("2026-03-01", 0.3)] + days.dropFirst()).isEmpty)

    let changes = try store.readHealth("04T09:00", [days[0], steps("2026-03-04", 5)])
    #expect(changes.map(\.id).sorted() == [first[1].id, first[2].id].sorted())
    #expect(changes.filter { $0.body == nil }.map(\.id) == [first[1].id])
    #expect(try store.read { try $0.unsent(to: server) }.count == 3)

    try store.merge([first[1]], from: server)
    #expect(try store.steps().map(\.value) == [days[0].value, 5])
    // It is there again in Health, so it counts again.
    #expect(try store.readHealth("04T10:00", days).count == 2)
    #expect(try store.steps() == days)
}

/// The Health of a new phone can lack what the server has. Only what it once had can be deleted there.
@Test func aNewPhoneKeepsWhatItsHealthLacks() throws {
    let folder = try TestFolder()
    let (old, new) = (try folder.store("old"), try folder.store("new"))
    let days = [steps("2026-03-01", 1), steps("2026-03-02", 2)]
    let records = try old.readHealth("04T07:00", days)
    try new.write(now: at("04T08:00")) { try $0.connect(to: server, sending: [.healthDay]) }
    try new.merge(records, from: server)
    #expect(try new.readHealth("04T08:01", []).isEmpty)
    #expect(try new.steps() == days)

    // Its Health gets one of them too, which changes nothing. An edit from elsewhere doesn't take that back.
    #expect(try new.readHealth("04T08:02", [days[0]]).isEmpty)
    try new.merge(try old.readHealth("04T09:00", [steps("2026-03-01", 7), days[1]]), from: server)
    #expect(try new.steps() == [steps("2026-03-01", 7), days[1]])
    #expect(try new.read { try $0.unsent(to: server) }.isEmpty)
    #expect(try new.readHealth("04T10:00", []).map(\.body) == [nil])
    #expect(try new.steps() == [days[1]])
}

/// A copy, the watch and whoever doesn't take them get none.
@Test func readingsAreInNoCopyAndNotOnTheWatch() throws {
    let folder = try TestFolder()
    let (store, watch) = (try folder.store(), try folder.store("watch", as: .watch))
    try store.write(now: at("04T12:00")) {
        try $0.connect(to: server, sending: Set(Kind.allCases).subtracting([.healthDay]))
    }
    try Samples.fill(store)
    let before = (try store.export(), try store.read { try $0.unsent(to: server) })
    let changes = try store.readHealth("04T12:00", [steps("2026-03-04", 98_765.25)])
    #expect(changes.map(\.kind) == [.healthDay])
    #expect(try store.export() == before.0 && store.read { try $0.unsent(to: server) } == before.1)
    #expect(!String(decoding: before.0, as: UTF8.self).contains("health_day"))

    #expect(throws: StoreError.self) { try watch.readHealth("04T12:00", []) }
    #expect(throws: StoreError.self) { try watch.merge(changes) }
}

/// Body weight is on this phone only, with all that it can be worked out from. No record can hold it.
@Test(arguments: ["BodyMass", "bodyMass", "BodyMassIndex", "LeanBodyMass", "BodyFatPercentage"])
func bodyWeightIsInNoRecord(kind: String) throws {
    let folder = try TestFolder()
    let store = try folder.store()
    try store.write(now: at("04T12:00")) { try $0.connect(to: server, sending: Set(Kind.allCases)) }
    let before = (try store.export(withReadings: true), try store.read { try $0.unsent(to: server) })
    let weight = HealthDay(kind: kind, day: day("2026-03-04"), value: 98_765.25, unit: "kg")
    #expect(try store.readHealth("04T12:00", [weight], kind: kind).isEmpty)
    #expect(try store.read { try $0.healthDays(kind) } == [weight])
    #expect(try store.export(withReadings: true) == before.0)
    #expect(try store.read { try $0.unsent(to: server) } == before.1)

    let record = Record(
        kind: .healthDay, id: weight.fixedID!, editedAt: moment("04T12:00"), deviceID: Samples.device,
        body: weight.json)
    #expect(throws: StoreError.damaged("health_day: kind")) { try Record(json: record.json) }
    #expect(throws: StoreError.self) { try folder.store("other").importFile(ExportFile.write([record])) }
}
