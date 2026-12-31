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
            try $0.settleHealthDays(of: [[kind]])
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
        try $0.settleHealthDays(of: [["stepCount"], ["heartRate"]])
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

/// Months of steps before the last day of `readHealth`.
private func months(_ days: Int, kind: String = "stepCount") -> [HealthDay] {
    (0..<days).map {
        HealthDay(
            kind: kind, day: Day(day("2026-03-04").date.adding(days: -$0)), value: Double($0 + 1),
            unit: "count")
    }
}

/// A month of days is what somebody can delete. More at once is a Health that was emptied, and nothing goes for that
/// before the user said so.
@Test(arguments: [true, false]) func aHealthThatWasEmptiedIsAskedAbout(keep: Bool) throws {
    let store = try TestFolder().store()
    try store.readHealth("04T07:00", months(61))
    #expect(try store.readHealth("04T08:00", Array(months(61).dropLast(30))).count == 30)
    #expect(try store.steps().count == 31 && store.read { try $0.missingHealthDays() } == nil)

    #expect(try store.readHealth("04T09:00", []).isEmpty)
    let missing = try #require(try store.read { try $0.missingHealthDays() })
    #expect(missing.days == 31 && missing.kinds.map(\.kind) == ["stepCount"])
    #expect(missing.from == day("2026-02-02") && missing.through == day("2026-03-04"))
    #expect(try store.steps().count == 31)
    // One of them is there again, so it isn't asked about any more.
    #expect(try store.readHealth("04T09:30", [months(1)[0]]).isEmpty)
    #expect(try store.read { try $0.missingHealthDays() }?.days == 30)

    let changes = try store.write(now: at("04T10:00")) { try $0.answerMissingHealthDays(keep: keep) }
    #expect(changes.count == (keep ? 0 : 30) && changes.allSatisfy { $0.body == nil })
    #expect(try store.read { try $0.missingHealthDays() } == nil)
    // What they kept has nothing to do with Health any more, until it is there again.
    #expect(try store.readHealth("04T11:00", [months(1)[0]]).isEmpty)
    #expect(try store.steps().count == (keep ? 31 : 1))
    #expect(try store.readHealth("04T12:00", months(5)).count == (keep ? 0 : 4))
    #expect(try store.readHealth("04T13:00", months(4)).map(\.body) == [nil])
}

/// A few days of several kinds, and nothing is left of any. The weight counts too, wherever it is.
@Test func severalKindsThatAreEmptiedAtOnceAreAskedAbout() throws {
    let store = try TestFolder().store()
    let kinds = ["stepCount", "Headache", "BodyMass"]
    func read(_ time: String, _ days: Int, of kinds: ArraySlice<String>) throws -> [Record] {
        try store.write(now: at(time)) {
            for kind in kinds {
                try $0.replaceHealthDays(
                    of: [kind], from: nil, through: day("2026-03-04"), with: months(days, kind: kind))
            }
            try $0.settleHealthDays(of: kinds.map { [$0] })
        }
    }
    #expect(try read("04T07:00", 3, of: kinds[...]).count == 6)
    #expect(try read("04T08:00", 0, of: kinds[1...]).count == 3)
    #expect(try store.read { try $0.healthDays("BodyMass") }.isEmpty)
    #expect(try read("04T09:00", 3, of: kinds[...]).count == 3)
    #expect(try read("04T10:00", 0, of: kinds[...]).isEmpty)
    #expect(try store.read { try $0.missingHealthDays() }?.days == 9)
    #expect(try kinds.allSatisfy { kind in try store.read { try $0.healthDays(kind) }.count == 3 })
}

/// Another phone, with a Health of its own, deleted it. Health here still has it, and that never brings it back.
@Test func aValueDeletedElsewhereStaysDeleted() throws {
    let folder = try TestFolder()
    let (here, elsewhere, new) = (
        try folder.store("here"), try folder.store("elsewhere"), try folder.store("new")
    )
    let days = [steps("2026-03-01", 1), steps("2026-03-02", 2)]
    try here.merge(try elsewhere.readHealth("04T07:00", days), from: ServerLink.peer)
    #expect(try here.readHealth("04T08:00", days).isEmpty)
    let deleted = try elsewhere.readHealth("04T09:00", [days[0]])
    for store in [here, new] {
        try store.merge(deleted, from: ServerLink.peer)
        for time in ["04T10:00", "04T11:00"] {
            #expect(try store.readHealth(time, [days[1]]).filter { $0.body != nil }.isEmpty)
            #expect(try !store.steps().contains(days[1]))
        }
        // Another value on that day is a new one.
        #expect(try store.readHealth("04T12:00", [steps("2026-03-02", 3)]).count == 1)
    }
    // So is the same one, once Health here had lost it too.
    let last = steps("2026-03-02", 3)
    try elsewhere.readHealth("04T13:00", [last])
    try here.merge(try elsewhere.readHealth("04T13:30", []), from: ServerLink.peer)
    #expect(try here.readHealth("04T14:00", [last]).isEmpty && here.steps().isEmpty)
    try here.readHealth("04T14:30", [])
    #expect(try here.readHealth("04T15:00", [last]).count == 1)
}

/// Health agrees with the other phone again. So what it said before that hides nothing: not the next correction, and not
/// which value the other phone deletes.
@Test(arguments: [true, false]) func aHealthThatAgreesAgainStartsAnew(isCorrected: Bool) throws {
    let folder = try TestFolder()
    let (here, elsewhere) = (try folder.store("here"), try folder.store("elsewhere"))
    let (old, new) = (steps("2026-03-01", 1), steps("2026-03-01", 2))
    try elsewhere.merge(try here.readHealth("04T07:00", [old]), from: ServerLink.peer)
    try here.merge(try elsewhere.readHealth("04T08:00", [new]), from: ServerLink.peer)
    #expect(try here.readHealth("04T09:00", [old]).isEmpty && here.readHealth("04T10:00", [new]).isEmpty)
    if isCorrected {
        #expect(try here.readHealth("04T11:00", [old]).count == 1 && here.steps() == [old])
    } else {
        try here.merge(try elsewhere.readHealth("04T11:00", []), from: ServerLink.peer)
        #expect(try here.readHealth("04T12:00", [new]).isEmpty && here.steps().isEmpty)
    }
}

/// It was deleted in both Healths. So when Health here has it again, the user put it there.
@Test func aValueDeletedOnBothPhonesCanComeAgain() throws {
    let folder = try TestFolder()
    let (here, elsewhere) = (try folder.store("here"), try folder.store("elsewhere"))
    let day = steps("2026-03-01", 1)
    try elsewhere.merge(try here.readHealth("04T07:00", [day]), from: ServerLink.peer)
    #expect(try elsewhere.readHealth("04T08:00", [day]).isEmpty)
    try here.readHealth("04T09:00", [])
    try here.merge(try elsewhere.readHealth("04T10:00", []), from: ServerLink.peer)
    #expect(try here.steps().isEmpty && here.readHealth("04T11:00", [day]).count == 1)
}

/// Nobody knows which value was deleted, so the one in Health here is held back, and may be a corrected one. The user can
/// have all of it read again. What they deleted in this Health isn't in it, so that never comes back.
@Test func readingAgainTakesWhatHealthHas() throws {
    let folder = try TestFolder()
    let (new, elsewhere) = (try folder.store("new"), try folder.store("elsewhere"))
    let days = [steps("2026-03-01", 1), steps("2026-03-02", 2), steps("2026-03-03", 3)]
    try elsewhere.readHealth("04T07:00", days)
    try new.merge(try elsewhere.readHealth("04T08:00", [days[2]]), from: ServerLink.peer)
    let corrected = [steps("2026-03-01", 10), days[2]]
    #expect(try new.readHealth("04T09:00", corrected).count == 1 && new.steps() == [days[2]])
    #expect(try new.readHealth("04T10:00", [corrected[0]]).map(\.body) == [nil])

    try new.write(now: at("04T11:00")) { try $0.takeWhatHealthHas() }
    #expect(try new.readHealth("04T11:00", [corrected[0]]).count == 1 && new.steps() == [corrected[0]])
    #expect(try new.readHealth("04T12:00", [corrected[0]]).isEmpty)
}

/// Nothing else would bring them back, so a saved copy has them, and says so. The rest is in Health.
@Test func whatTheUserKeptIsInTheCopy() throws {
    let folder = try TestFolder()
    let (store, new) = (try folder.store(), try folder.store("new"))
    try store.readHealth("04T07:00", months(61))
    try store.readHealth("04T08:00", months(20))
    try store.write(now: at("04T09:00")) { try $0.answerMissingHealthDays(keep: true) }
    let copy = try store.export()
    #expect(try ExportFile.read(copy).count == 41)
    #expect(try SchemaChecker().accepts(JSON(parsing: copy), "export.json"))

    try new.importFile(copy)
    #expect(try new.steps() == Array(store.steps().prefix(41)) && new.export() == copy)
    // They have said it, so nobody asks again.
    try new.write(now: at("04T10:00")) {
        try $0.askAboutHealthDaysOnServer(from: ["stepCount": day("2025-01-01")])
    }
    #expect(try new.read { try $0.missingHealthDays() } == nil)
    #expect(try JSON(parsing: copy).text.contains("\"kept\":["))
    #expect(try !JSON(parsing: new.exportAll()).text.contains("kept"))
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

/// Body weight is on this phone only, with all that gives it away. No record can hold it.
@Test(arguments: [
    "BodyMass", "bodyMass", "BodyMassIndex", "LeanBodyMass", "BodyFatPercentage", "WaistCircumference",
    "HipCircumference", "BasalEnergyBurned", "ActiveEnergyBurned", "PhysicalEffort", "RunningPower",
])
func bodyWeightIsInNoRecord(kind: String) throws {
    let folder = try TestFolder()
    let store = try folder.store()
    try store.write(now: at("04T12:00")) { try $0.connect(to: server, sending: Set(Kind.allCases)) }
    let before = (try store.exportAll(), try store.read { try $0.unsent(to: server) })
    let weight = HealthDay(kind: kind, day: day("2026-03-04"), value: 98_765.25, unit: "count")
    #expect(try store.readHealth("04T12:00", [weight], kind: kind).isEmpty)
    #expect(try store.read { try $0.healthDays(kind) } == [weight])
    #expect(try store.exportAll() == before.0)
    #expect(try store.read { try $0.unsent(to: server) } == before.1)

    let record = Record(
        kind: .healthDay, id: weight.fixedID!, editedAt: moment("04T12:00"), deviceID: Samples.device,
        body: weight.json)
    #expect(throws: StoreError.damaged("health_day: kind")) { try Record(json: record.json) }
    #expect(throws: StoreError.self) { try folder.store("other").importFile(ExportFile.write([record])) }
    // Nor anything else in kilograms, whatever its name is.
    let other = HealthDay(kind: "StepCount", day: day("2026-03-04"), value: 70, unit: "kg")
    let odd = Record(
        kind: .healthDay, id: other.fixedID!, editedAt: moment("04T12:00"), deviceID: Samples.device,
        body: other.json)
    #expect(throws: StoreError.damaged("health_day: unit")) { try Record(json: odd.json) }
}
