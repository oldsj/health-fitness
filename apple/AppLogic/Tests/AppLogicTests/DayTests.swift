import Core
import Foundation
import HealthKit
import Invented
import Store
import Testing

@testable import AppLogic

// A value for each day and kind of what Health has.

/// Health with one sample a day of some kinds, which can be locked and change.
actor FakeDays: DaySource {
    private var samples: [String: [LocalDate: Double]]
    /// What came, with its day, and what went, without one.
    private var changed: [(kind: String, day: LocalDate?)] = []
    private var readsUntilLock = Int.max
    private var broken: Set<String> = []
    /// The user shares only so many days before today.
    private var limit: Int?
    private(set) var reads = 0

    /// - Parameter days: How many days there are of each kind, with today.
    init(_ days: [String: Int]) {
        samples = days.mapValues { count in
            Dictionary(uniqueKeysWithValues: (0..<count).map { (today.adding(days: -$0), Double($0 + 1)) })
        }
    }
    func lock(after reads: Int) { readsUntilLock = reads }
    func share(_ days: Int?) { limit = days }
    func breakKind(_ kind: String?) { broken = Set([kind].compactMap(\.self)) }
    func add(_ kind: String, _ ago: Int, _ value: Double) {
        samples[kind, default: [:]][today.adding(days: -ago)] = value
        changed.append((kind, today.adding(days: -ago)))
    }
    func delete(_ kind: String, _ ago: ClosedRange<Int>) {
        for ago in ago { samples[kind]?[today.adding(days: -ago)] = nil }
        changed.append((kind, nil))
    }

    func days(of kind: HealthKind, _ days: ClosedRange<LocalDate>, in timeZone: TimeZone) throws
        -> [HealthDay]
    {
        guard readsUntilLock > 0 else { throw HealthIsLocked() }
        if broken.contains(kind.name) { throw CocoaError(.fileReadUnknown) }
        (readsUntilLock, reads) = (readsUntilLock - 1, reads + 1)
        return shared(kind).filter { days.contains($0.key) }.map {
            HealthDay(kind: kind.name, day: Day($0), value: $1, unit: kind.unit)
        }
    }
    func oldest(of kind: HealthKind, in timeZone: TimeZone) throws -> LocalDate? {
        if broken.contains(kind.name) { throw CocoaError(.fileReadUnknown) }
        return shared(kind).keys.min()
    }
    func sharedFrom(of kind: HealthKind, in timeZone: TimeZone) -> LocalDate? {
        limit.map { today.adding(days: -$0) }
    }
    private func shared(_ kind: HealthKind) -> [LocalDate: Double] {
        (samples[kind.name] ?? [:]).filter { $0.key >= limit.map { today.adding(days: -$0) } ?? $0.key }
    }
    func bookmark(of kind: HealthKind, now: Date) -> Data? { Data(String(changed.count).utf8) }
    func changes(of kind: HealthKind, since bookmark: Data, in timeZone: TimeZone) -> DayChanges {
        let new = changed.dropFirst(Int(String(decoding: bookmark, as: UTF8.self))!).filter {
            $0.kind == kind.name
        }
        return DayChanges(
            days: Set(new.compactMap(\.day)), hasDeleted: new.contains { $0.day == nil },
            bookmark: Data(String(changed.count).utf8))
    }
}

private let person = InventedHealth(.runner, days: 200, now: now, calendar: calendar)
private let sleeper = InventedNights(.runner, days: 120, now: now, calendar: calendar)

extension Phone {
    /// Everything that a version without these values had read, or some of it.
    fileprivate static func installed(older: Bool = true) async throws -> Phone {
        let phone = try Phone()
        try await phone.read(person)
        try await phone.read(sleeper)
        if older { try await phone.readOlder(person, sleeper) }
        return phone
    }

    /// Goes on from the file, as after the app was closed.
    fileprivate func readValues(_ days: any DaySource, at time: Date = now) async throws {
        try await PastImport(
            into: store, workouts: person, nights: sleeper, days: days,
            file: LocalStateFile(beside: url, of: store, now: now), own: "com.example.app"
        ).readOlder(now: time, in: zone)
    }

    fileprivate func values(_ kind: String) throws -> [LocalDate: Double] {
        try store.read { reader in
            Dictionary(uniqueKeysWithValues: try reader.healthDays(kind).map { ($0.day.date, $0.value) })
        }
    }
}

private let usual = ["StepCount": 1_500, "BodyMass": 1_100, "RestingHeartRate": 40, "Headache": 3]
/// Later than the app looks for news again.
private func later(_ days: Int) -> Date { now.addingTimeInterval(Double(days) * 86_400 + 1_200) }

@Test func valuesThatAreCutOffAnywhereEndTheSame() async throws {
    let whole = try await Phone.installed(older: false)
    let days = FakeDays(usual)
    try await whole.readValues(days)
    #expect(try usual.allSatisfy { try whole.values($0.key).count == $0.value })
    #expect(try whole.values("StepCount")[today.adding(days: -1_499)] == 1_500)

    // The phone is locked after every other part, and the app is closed each time.
    let phone = try await Phone.installed(older: false)
    var (starts, isDone) = (0, false)
    while !isDone {
        await days.lock(after: 2)
        starts += 1
        do {
            try await phone.readValues(days)
            isDone = true
        } catch is HealthIsLocked {
            #expect(try !phone.values("StepCount").isEmpty, "The newest come first")
        }
        try #require(starts < 50)
    }
    #expect(starts > 8)
    for kind in usual.keys { #expect(try phone.values(kind) == whole.values(kind)) }
    let read = await days.reads
    await days.lock(after: .max)
    try await phone.readValues(days)
    #expect(await days.reads == read, "Nothing is left to read")
}

@Test func whatChangesInHealthChangesHere() async throws {
    let phone = try await Phone.installed()
    let days = FakeDays(usual)
    try await phone.readValues(days)

    // Late values, also from before the oldest one, and some that go, on days that Health doesn't tell.
    await days.add("BodyMass", 700, 5)
    await days.add("BodyMass", 2_000, 6)
    await days.delete("BodyMass", 900...902)
    await days.delete("BodyMass", 1_099...1_099)
    await days.delete("Headache", 0...2)
    await days.delete("StepCount", 50...50)
    await days.delete("StepCount", 1_200...1_200)
    try await phone.readValues(days, at: later(0))
    let weight = try phone.values("BodyMass")
    func ago(_ days: Int) -> LocalDate { today.adding(days: -days) }
    #expect(weight[ago(700)] == 5 && weight[ago(2_000)] == 6 && weight.count == 1_100 + 1 - 4)
    #expect(weight[ago(901)] == nil && weight[ago(1_099)] == nil && weight[ago(1_098)] == 1_099)
    #expect(try phone.values("Headache").isEmpty)
    #expect(try phone.values("StepCount").count == 1_498)

    // Health joins old samples of a kind with thousands a day all the time. So the old ones wait for a week, and
    // the last 90 days don't.
    await days.delete("StepCount", 60...60)
    await days.delete("StepCount", 1_300...1_300)
    try await phone.readValues(days, at: later(1))
    #expect(try phone.values("StepCount").count == 1_497)
    try await phone.readValues(days, at: later(8))
    #expect(try phone.values("StepCount").count == 1_496)
}

/// What the user deletes in Health by hand stays deleted here, however old it is and also when nothing else is left.
@Test func aDeletedValueNeverComesBack() async throws {
    let phone = try await Phone.installed()
    let days = FakeDays([:])
    func ago(_ days: Int) -> LocalDate { today.adding(days: -days) }
    for ago in [5, 120, 300, 700] { await days.add("VO2Max", ago, 44) }
    // The only one of its kind, from before the 90 days that are read again at once.
    await days.add("LeanBodyMass", 400, 60)
    try await phone.readValues(days)
    #expect(try phone.values("VO2Max").count == 4 && phone.values("LeanBodyMass").count == 1)

    // One in the middle, and the oldest one.
    await days.delete("VO2Max", 300...300)
    await days.delete("VO2Max", 700...700)
    await days.delete("LeanBodyMass", 400...400)
    try await phone.readValues(days, at: later(0))
    #expect(try Set(phone.values("VO2Max").keys) == [ago(5), ago(120)])
    #expect(try phone.values("LeanBodyMass").isEmpty)

    // The newest one, and then the last one that is left, which is an old one.
    await days.delete("VO2Max", 5...5)
    try await phone.readValues(days, at: later(1))
    #expect(try Set(phone.values("VO2Max").keys) == [ago(120)])
    await days.delete("VO2Max", 120...120)
    try await phone.readValues(days, at: later(2))
    #expect(try phone.values("VO2Max").isEmpty)
    // And a new one counts again.
    await days.add("VO2Max", 1, 45)
    try await phone.readValues(days, at: later(3))
    #expect(try phone.values("VO2Max") == [ago(1): 45])
}

@Test func aKindThatCannotBeReadStopsNoOther() async throws {
    let phone = try await Phone.installed()
    let days = FakeDays(usual)
    // The first one of all.
    #expect(HealthKind.all.first?.name == "StepCount")
    await days.breakKind("StepCount")
    try await phone.readValues(days)
    #expect(try phone.values("StepCount").isEmpty && phone.values("BodyMass").count == 1_100)
    await days.breakKind(nil)
    // That was only a moment ago. After Apple's question nothing waits, or the answer would show only later.
    try await phone.readValues(days)
    #expect(try phone.values("StepCount").isEmpty)
    try LocalStateFile(beside: phone.url, of: phone.store, now: now).update { $0.healthWasAsked() }
    try await phone.readValues(days)
    #expect(try phone.values("StepCount").count == 1_500)
}

/// "Past 30 days" first, all of it later, and less again.
@Test func whatTheUserSharesIsReadAndTheRestStays() async throws {
    let phone = try await Phone.installed()
    let days = FakeDays(usual)
    func ago(_ days: Int) -> LocalDate { today.adding(days: -days) }
    await days.share(30)
    try await phone.readValues(days)
    // The day that the sharing begins on may be there only in part.
    #expect(try phone.values("BodyMass").keys.min() == ago(29) && phone.values("BodyMass").count == 30)

    await days.share(nil)
    try await phone.readValues(days, at: later(0))
    #expect(try phone.values("BodyMass").count == 1_100 && phone.values("StepCount").count == 1_500)

    await days.share(30)
    await days.delete("BodyMass", 10...10)
    await days.delete("Headache", 0...2)
    try await phone.readValues(days, at: later(1))
    #expect(try phone.values("BodyMass").count == 1_099 && phone.values("BodyMass")[ago(10)] == nil)
    #expect(try phone.values("StepCount").count == 1_500 && phone.values("Headache").isEmpty)
}

/// "Read Apple Health again", for someone who sees that something is missing.
@Test func readingAgainBeginsWithToday() async throws {
    let phone = try await Phone.installed()
    let days = FakeDays(usual)
    try await phone.readValues(days)
    try phone.store.write(now: now) {
        try $0.replaceHealthDays(of: ["BodyMass"], from: nil, through: Day(today), with: [])
    }
    try LocalStateFile(beside: phone.url, of: phone.store, now: now).update {
        $0.days?.readAgain(today: today)
    }
    try await phone.readValues(days)
    #expect(try phone.values("BodyMass").count == 1_100)
}

/// The installed version has read everything it knows. After the update only these values come in: nothing it had
/// changes, no pick and no plan either, and nothing of them leaves the phone.
@Test func anUpdateKeepsEverythingAndTheValuesStayHere() async throws {
    let phone = try await Phone.installed()
    let watch = try Phone(as: .watch)
    let (sender, receiver) = (
        Exchange(phone.store, file: phone.file), Exchange(watch.store, file: watch.file)
    )
    _ = try sender.receive(receiver.hello(asksForDay: false), now: now)

    struct Out: Equatable {
        var copy: Data
        var toWatch: [Data]
        var day: DaySnapshot
        var pick: Recommendation
        var sheets: [Data]
        var state: HealthImport.Progress
        var older: OlderImport.Progress?
    }
    func out() throws -> Out {
        let known = try phone.known()
        return Out(
            copy: try phone.store.export(), toWatch: try sender.unsent(), day: known.snapshot,
            pick: known.decide(),
            sheets: try Spreadsheet.allCases.map { sheet in
                try phone.store.read { try sheet.file($0, today: today) }
            }, state: phone.file.state.health,
            older: LocalStateFile(beside: phone.url, of: phone.store, now: now).state.older)
    }
    let before = try out()
    try await phone.readValues(InventedDays(days: 800, now: now, calendar: calendar))
    let here = try phone.store.read { try $0.healthDaysHere() }
    #expect(here.count > 20 && here.contains { $0.kind == "HeartRate" && $0.days == 800 })
    #expect(try out() == before)

    // And a copy doesn't bring them to another phone.
    let other = try Phone()
    _ = try other.store.bringIn(before.copy, now: now, in: zone, own: "com.example.app")
    #expect(try other.store.read { try $0.healthDaysHere() }.isEmpty)
}

// MARK: The list

/// Health stops the app for a unit or a sum that a kind doesn't have, and for some kinds when it asks for them.
@Test func healthKnowsEveryKindInTheList() throws {
    let kinds = HealthKind.all
    #expect(Set(kinds.flatMap(\.names)).count == kinds.flatMap(\.names).count && kinds.count > 150)
    for kind in kinds {
        #expect(!kind.name.hasPrefix("HK"))
        // This Mac can be older than the newest iPhone.
        guard let type = kind.type else {
            #expect(kind.name == "HipCircumference")
            continue
        }
        #expect(!type.requiresPerObjectAuthorization(), "\(kind.name)")
        guard let type = type as? HKQuantityType else { continue }
        #expect(type.is(compatibleWith: HKUnit(from: kind.unit)), "\(kind.name)")
        #expect((type.aggregationStyle == .cumulative) == (kind.sum == .total), "\(kind.name)")
    }
}

/// Each of these gets a switch of its own, so none may slip into the one question.
@Test func whatIsLeftOutIsNeverAskedFor() {
    let words = [
        "Clinical", "CDA", "Medication", "Insulin", "Inhaler", "StateOfMind", "GAD7", "PHQ9", "MoodChanges",
        "Menstrual", "Menopaus", "Bleeding", "Ovulation", "Cervical", "Contraceptive", "Lactation", "Pregnan",
        "Progesterone", "SexualActivity", "BasalBodyTemperature", "VaginalDryness", "PelvicPain",
        "BreastPain",
        "HotFlashes", "VisionPrescription",
    ]
    let asked = HealthKind.toRead.map(\.identifier)
    #expect(asked.count > 160)
    for word in words { #expect(!asked.contains { $0.contains(word) }, "\(word)") }
}

@Test func samplesOfADayBecomeOneValue() throws {
    func kind(_ name: String) throws -> HealthKind { try #require(HealthKind.all.first { $0.name == name }) }
    func piece(_ minute: Double, _ minutes: Double = 0, _ value: Int = 0) -> HealthKind.Piece {
        let start = now.addingTimeInterval(minute * 60)
        return .init(start: start, end: start.addingTimeInterval(minutes * 60), value: value)
    }
    // Two devices at the same time, and a day later.
    let mindful = try kind("MindfulSession").days(
        of: [piece(0, 10), piece(5, 10), piece(1_440, 3)], in: zone)
    #expect(
        Dictionary(uniqueKeysWithValues: mindful.map { ($0.day.date, $0.value) })
            == [today: 15, today.adding(days: 1): 3])
    // Not there, moderate and mild. And "present" is Apple's 0.
    #expect(
        try kind("Headache").days(of: [piece(0, 0, 1), piece(1, 0, 3), piece(2, 0, 2)], in: zone)[0].value
            == 3)
    #expect(try kind("Headache").days(of: [piece(0, 0, 1)], in: zone)[0].value == 0)
    #expect(try kind("SleepChanges").days(of: [piece(0, 0, 0)], in: zone)[0].value == 1)
    #expect(
        try kind("AppleStandHour").days(of: [piece(0), piece(60, 0, 1), piece(120)], in: zone)[0].value == 2)

    let sleep = try kind("SleepAnalysis").nights(in: (0..<3).flatMap { sleeper.night($0).sleep })
    #expect(sleep.filter { $0.kind == "SleepAnalysis" }.count == 3)
    let last = sleep.filter { $0.day.date == today }
    func minutes(_ name: String) -> Double { last.first { $0.kind == name }?.value ?? 0 }
    #expect(
        abs(minutes("SleepAnalysis") - minutes("SleepCore") - minutes("SleepDeep") - minutes("SleepREM"))
            < 0.01)
}
