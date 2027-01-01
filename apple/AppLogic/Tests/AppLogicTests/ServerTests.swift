import Foundation
import Invented
import Synchronization
import Testing

@testable import AppLogic
@testable import Store

/// A phone that is turned on for a server.
private struct Client {
    let phone: Phone
    let vault = FakeVault()
    let sync: ServerSync

    init(
        _ server: FakeServer, on phone: Phone? = nil, build: String = "1", isOn: Bool = true,
        sends: Set<Kind> = Set(Kind.allCases)
    ) throws {
        self.phone = try phone ?? Phone()
        sync = ServerSync(
            self.phone.store, address: ServerAddress(host: server.host)!, vault: vault, build: build,
            session: FakeNet.session, sends: sends)
        if isOn { try sync.turnOn(FakeServer.invented, now: now) }
    }

    /// The invented file with one of every kind.
    func fill() throws {
        _ = try phone.store.bringIn(invented(), now: now, in: zone, own: "com.example.app")
    }
    @discardableResult
    func run(at time: Date = now) async -> Bool {
        await sync.run(now: { time }, in: zone, own: "com.example.app")
    }
    /// This phone's Health has a value on each of the last `days` days, or whatever `value` says for the days ago.
    func readHealth(
        _ kind: String = "StepCount", days: Int, at time: Date = now,
        _ value: (Int) -> Double? = { Double($0 + 1) }
    ) throws {
        let first = today.adding(days: 1 - days)
        let found = (0..<days).compactMap { ago in
            value(ago).map {
                HealthDay(kind: kind, day: Day(today.adding(days: -ago)), value: $0, unit: "count")
            }
        }
        try phone.store.write(now: time) {
            try $0.replaceHealthDays(of: [kind], from: Day(first), through: Day(today), with: found)
            try $0.settleHealthDays(of: [[kind]])
        }
    }
    func readings(_ kind: String = "StepCount") throws -> [HealthDay] {
        try phone.store.read { try $0.healthDays(kind) }
    }
    var link: ServerLink { get throws { try #require(try phone.store.read { try $0.server() }) } }
    var records: [String] {
        get throws { try phone.store.read { try $0.records().map(\.json.text) }.sorted() }
    }
    var waiting: [Record] { get throws { try phone.store.read { try $0.unsent(to: ServerLink.peer) } } }
    func known(at time: Date = now) throws -> Known {
        try phone.store.read { try Known($0, health: phone.file.state.health, now: time, in: zone) }
    }
}

private func invented() throws -> Data {
    let file = URL(filePath: #filePath).appending(path: "../../../../../vectors/store/export-10.json")
    return try Data(contentsOf: file.standardized)
}

/// The first lift of the invented file, as if it had been logged somewhere else. It is finished with entry 17, taken up
/// again, and finished with the last one.
private func anotherLift() throws -> [Record] {
    let events = try ExportFile.read(invented()).filter { $0.kind == .liftEvent }
        .compactMap { try Saved<LiftEvent>($0) }
    let old = try #require(events.first { $0.body.counter == 25 }?.body.sessionID)
    let lift = RecordID.new()
    return events.filter { $0.body.sessionID == old }.sorted { $0.body.counter < $1.body.counter }.map {
        Record(
            kind: .liftEvent, id: .new(), editedAt: $0.editedAt, deviceID: $0.deviceID,
            body: LiftEvent(sessionID: lift, counter: $0.body.counter, $0.body.what).json)
    }
}

/// A record of another phone.
private func fromElsewhere(_ save: (Writer) throws -> Void) throws -> JSON {
    let phone = try Phone()
    try phone.store.write(now: now, save)
    return try #require(try phone.store.read { try $0.records() }.last).json
}
private func after(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

/// The connection ends at each point of the way, and the app is closed after it.
@Test(arguments: [FakeServer.Cut.beforeTheServer, .beforeTheAnswer], 0..<4)
func aCutConnectionLosesAndDoublesNothing(cut: FakeServer.Cut, after good: Int) async throws {
    let server = FakeServer()
    server.set { $0.cuts = Array(repeating: nil, count: good) + [cut] }
    let first = try Client(server)
    try first.fill()
    for pass in 0..<4 {
        await first.run()
        try first.phone.store.write(now: after(Double(pass))) {
            try $0.save(Answer(day: Day(today), question: "was_race", value: .number(Double(pass))))
        }
    }
    await first.run(at: after(9))
    #expect(try first.waiting.isEmpty && first.link.waiting == 0 && first.link.sentAllAt == after(9))
    #expect(try server.records == first.records)

    // An empty phone gets all of it back, in parts and with a cut too.
    server.set {
        $0.page = 20
        $0.cuts = Array(repeating: nil, count: good) + [cut]
    }
    let second = try Client(server)
    await second.run()
    await second.run()
    #expect(try second.records == first.records && server.records == first.records)
    #expect(try second.waiting.isEmpty)
}

/// Two phones say something about the same day. Each keeps what the other said, and then they are done.
@Test func aStaleAnswerIsMergedAndEnds() async throws {
    let server = FakeServer()
    let (first, second) = (try Client(server), try Client(server))
    for client in [first, second] { await client.run() }
    let day = Day(today)
    try first.phone.store.write(now: now) { try $0.saveFeel(.ill, on: day) }
    await first.run()
    try second.phone.store.write(now: after(1)) { try $0.saveFeel(.tired, on: day) }
    #expect(await second.run(at: after(2)))
    await first.run(at: after(3))
    #expect(try first.records == second.records && server.records == first.records)
    #expect(try first.waiting.isEmpty && second.waiting.isEmpty && second.link.problem == nil)
    let feel = try first.phone.store.read { try $0.all(DayFeel.self) }
    #expect(feel.count == 1 && feel[0].body.feel?.value == .tired && feel[0].body.ill?.isOn == true)

    // An edit while the answer to an older version is on its way is still sent.
    let store = first.phone.store
    try store.write(now: after(4)) { try $0.saveFeel(.fine, on: day) }
    server.set { state in
        state.cuts = [.beforeTheAnswer]
    }
    await first.run(at: after(5))
    try store.write(now: after(6)) { try $0.saveFeel(.tired, on: day) }
    await first.run(at: after(7))
    #expect(try first.waiting.isEmpty && server.records == first.records)
}

/// A server that keeps saying stale to something it has in the same version would be asked forever.
@Test func aServerThatDisagreesIsNotAskedForever() async throws {
    let server = FakeServer()
    let client = try Client(server)
    try client.phone.store.write(now: now) { try $0.saveFeel(.fine, on: Day(today)) }
    await client.run()
    let old = try #require(server.state.withLock { $0.rows.values.first })
    try client.phone.store.write(now: after(1)) { try $0.saveFeel(.tired, on: Day(today)) }
    let store = server.state.withLock { $0.store.text }
    let answer = """
        {"store_id":"\(store)","cursor":\(old.version),"more":false,"last_backup_at":null,"notices":[],"changes":[],
        "results":[{"status":"stale","version":\(old.version),"record":\(old.record.text)}]}
        """
    server.set { $0.says = { (200, ["Content-Type": "application/json"], answer) } }
    let before = server.requests.count
    await client.run(at: after(2))
    #expect(server.requests.count - before <= 2)
    #expect(try client.waiting.count == 1 && client.link.refused.map(\.kind) == [.dayFeel])
}

@Test func aRefusedRecordIsKeptAndNamedAndHoldsUpNothing() async throws {
    let server = FakeServer()
    server.set { $0.refuses = .gym }
    let client = try Client(server)
    try client.fill()
    let all = try client.records
    await client.run()
    #expect(try client.link.refused.map(\.reason) == ["newer_app"])
    #expect(try client.link.refused.map(\.kind) == [.gym] && client.waiting.map(\.kind) == [.gym])
    #expect(try client.records == all && client.link.sentAllAt == nil)
    // All lifts are there, whatever else isn't.
    #expect(try client.link.liftsSent == client.phone.store.read { try $0.liftCount() })

    // It isn't sent again and again, and goes once the server was updated.
    server.set { $0.refuses = nil }
    await client.run(at: after(60))
    #expect(try client.waiting.count == 1)
    await client.run(at: after(25 * 60))
    #expect(try client.waiting.isEmpty && client.link.refused.isEmpty && server.records == all)
}

/// After a restore the store is another one, and may be empty.
@Test func anotherStoreOfTheSameUserIsFilledAgain() async throws {
    let server = FakeServer()
    let client = try Client(server)
    try client.fill()
    await client.run()
    let all = try client.records
    server.set { state in
        (state.store, state.rows, state.last) = (.new(), [:], 0)
    }
    await client.run(at: after(1))
    #expect(try server.records == all && client.records == all && client.waiting.isEmpty)
}

/// A key that was used again for someone else must not bring two people's records together. That is also so after
/// "Stop sending", and if the server doesn't say whose data it has.
@Test(arguments: [true, false]) func theDataOfAnotherUserStaysApart(isNamed: Bool) async throws {
    let server = FakeServer()
    let client = try Client(server)
    try client.phone.store.write(now: now) { try $0.saveFeel(.fine, on: Day(today)) }
    await client.run()
    let user = server.state.withLock { $0.user }
    let (other, store) = (RecordID.new(), RecordID.new())
    server.set { state in
        (state.user, state.store, state.rows, state.last) = (other, store, [:], 0)
        if !isNamed {
            let answer = #"{"error":"store_changed","store_id":"\#(store.text)"}"#
            state.says = { (409, ["Content-Type": "application/json"], answer) }
        }
    }
    try client.phone.store.write(now: after(1)) { try $0.saveFeel(.tired, on: Day(today)) }
    let all = try client.records
    await client.run(at: after(2))
    #expect(try client.link.problem == ServerProblem.otherUser.rawValue && client.link.userID == user)
    let asked = server.requests.count
    try client.sync.stop(now: after(3))
    try client.sync.turnOn(FakeServer.invented, now: after(4))
    await client.run(at: after(5))
    await client.run(at: after(6))
    #expect(try client.link.problem == ServerProblem.otherUser.rawValue && client.link.userID == user)
    #expect(server.requests.dropFirst(asked).allSatisfy { $0.contains(#""changes":[]"#) })
    #expect(server.records.isEmpty)
    #expect(try client.records == all && client.waiting.count == 1)

    // It was put right at the server, so it goes on by itself.
    server.set { state in (state.user, state.says) = (user, nil) }
    await client.run(at: after(7))
    #expect(try client.link.problem == nil && client.waiting.isEmpty && server.records == all)
}

/// The answer to an older key comes after the user stopped, and began again with the right one. All at the same moment,
/// so that only what was drawn for each start can tell them apart.
@Test(arguments: [nil, FakeServer.Cut.beforeTheAnswer], [0, 1])
func anAnswerToAnOlderKeyNeverCountsForTheNextOne(cut: FakeServer.Cut?, after good: Int) async throws {
    let (server, other) = (FakeServer(), FakeServer(phones: [FakeServer.another]))
    server.set { $0.others = [FakeServer.another.clientID: other] }
    other.put(try anotherLift()[0].json)
    let client = try Client(server, isOn: false)
    try client.fill()
    let all = try client.records
    try client.sync.turnOn(FakeServer.another, now: now)
    let sync = client.sync
    let isChanged = Mutex(false)
    @Sendable func changeKey() {
        isChanged.withLock { $0 = true }
        try? sync.stop(now: now)
        try? sync.turnOn(FakeServer.invented, now: now)
    }
    other.set { state in
        state.cuts = Array(repeating: nil, count: good) + [cut]
        state.meanwhile = good == 0 ? changeKey : { other.set { $0.meanwhile = changeKey } }
    }
    #expect(await client.run() == false)
    #expect(isChanged.withLock { $0 } && other.requests.count == good + 1)
    var link = try client.link
    #expect(link.isOn && link.userID == nil && link.asksAbout == nil && link.storeID == nil)
    #expect(try link.problem == nil && client.records == all)

    await client.run()
    link = try client.link
    #expect(link.userID == server.state.withLock { $0.user } && link.waiting == 0)
    #expect(try server.records == all && client.records == all)
    #expect(other.requests.allSatisfy { $0.contains(#""changes":[]"#) } && other.records.count == 1)
}

/// The first key that a phone gets can be somebody else's. Nothing is brought together before the user said that both are
/// theirs, and if not, the next key starts as the first one.
@Test(arguments: [true, false]) func liftsThatShareNothingStayApartUnasked(isOwn: Bool) async throws {
    let server = FakeServer()
    let source = try Client(server)
    try source.fill()
    await source.run()
    server.set { $0.page = 20 }
    let (there, asked) = (server.records, server.requests.count)
    let client = try Client(server)
    let lift = try anotherLift()
    try client.phone.store.write(now: now) { _ = try $0.merge(lift) }
    let here = try client.records

    #expect(await client.run() == false)
    let user = try #require(try client.link.asksAbout)
    #expect(try user == server.state.withLock { $0.user } && client.link.userID == nil)
    let looked = server.requests.count
    #expect(server.requests.dropFirst(asked).allSatisfy { $0.contains(#""changes":[]"#) })
    // Nobody has answered yet.
    await client.run(at: after(1))
    #expect(server.requests.count == looked)
    #expect(try client.records == here && server.records == there && client.waiting.count == lift.count)

    if isOwn {
        try client.sync.isOwn(user, now: after(2))
        #expect(await client.run(at: after(2)))
        #expect(try client.link.userID == user && client.waiting.isEmpty)
        #expect(try client.records == server.records)
        #expect(Set(server.records).isSuperset(of: there + here))
        return
    }
    try client.sync.stop(now: after(2))
    #expect(try client.link.asksAbout == nil && client.link.userID == nil && client.vault.read() == nil)
    let right = RecordID.new()
    server.set { state in (state.user, state.store, state.rows, state.last) = (right, .new(), [:], 0) }
    try client.sync.turnOn(FakeServer.invented, now: after(3))
    await client.run(at: after(3))
    #expect(try client.link.userID == right && server.records == here && client.records == here)
}

/// One lift entry in both places is enough, wherever it is there.
@Test func aPhoneWithALiftThatIsThereIsNotAsked() async throws {
    let server = FakeServer()
    let source = try Client(server)
    try source.fill()
    let lift = try anotherLift()
    try source.phone.store.write(now: now) { _ = try $0.merge(lift) }
    await source.run()
    server.set { $0.page = 20 }
    let client = try Client(server)
    try client.phone.store.write(now: now) { _ = try $0.merge([lift[24]]) }
    await client.run()
    #expect(try client.link.asksAbout == nil && client.link.problem == nil)
    #expect(try client.records == source.records)
}

/// On a new phone, the first part of what the server has ends in the middle of a lift, and the rest takes a while. The
/// phone must not finish it. A lift that nobody finished still ends, and so does one that was here before.
@Test(arguments: [true, false]) func aLiftThatIsStillComingIsNotEnded(isFinished: Bool) async throws {
    let server = FakeServer()
    let lift = try anotherLift().prefix(isFinished ? 25 : 16)
    for record in lift { server.put(record.json) }
    server.put(try fromElsewhere { try $0.saveFeel(.fine, on: Day(today)) })
    server.set { state in
        state.page = 16
        state.cuts = [nil, nil, nil, .beforeTheServer]
    }
    let client = try Client(server)
    let store = client.phone.store
    func ends(_ lift: RecordID) throws -> Int {
        try store.read { try $0.saved(LiftEvent.self) }.count {
            if case .finished = $0.body.what { $0.body.sessionID == lift } else { false }
        }
    }
    func live() throws -> Set<RecordID> {
        try store.read { Set(try $0.lifts().filter { $0.state == .live }.map(\.id)) }
    }
    // The watch would finish it too, so it doesn't get it yet.
    let other = try Phone().store.deviceID.text
    try client.phone.file.update { $0.peer = other }
    let watch = Exchange(store, file: client.phone.file)
    func liftsForTheWatch(_ now: Date) throws -> Set<RecordID> {
        let records = try watch.unsent(now: now).flatMap { try Message($0).records }
        return Set(records.compactMap { Exchange.lift(of: $0) })
    }
    await client.run()
    let id = try #require(try live().first)
    #expect(try !client.link.hasReadAll)
    // Left open on the watch.
    let own = try anotherLift().prefix(16)
    try store.write(now: now) { _ = try $0.merge(Array(own)) }
    #expect(try liftsForTheWatch(after(1)) == live().subtracting([id]))
    try store.endLiftsLeftOpen(now: after(1), in: zone)
    #expect(try live() == [id])

    // The server stays away.
    server.set { $0.cuts = [.beforeTheServer] }
    await client.run(at: after(2))
    try store.endLiftsLeftOpen(now: after(3), in: zone)
    #expect(try live() == [id] && ends(id) == 0)

    await client.run(at: after(4))
    #expect(try client.link.hasReadAll && liftsForTheWatch(after(4)).contains(id))
    try store.endLiftsLeftOpen(now: after(5), in: zone)
    #expect(try live().isEmpty && ends(id) == (isFinished ? 2 : 1))
}

/// More than one request holds, with a week without a connection, and a connection that ends anywhere.
@Test(arguments: [FakeServer.Cut.beforeTheServer, .beforeTheAnswer])
func yearsOfReadingsArriveOnceAndComplete(cut: FakeServer.Cut) async throws {
    let server = FakeServer()
    let client = try Client(server)
    try client.fill()
    try client.readHealth(days: 1_200)
    server.set { $0.cuts = [nil, nil, cut] }
    await client.run()
    // It stopped halfway. What the user says now goes before the rest of the years.
    #expect(try client.link.waiting > 200)
    try client.phone.store.write(now: after(1)) { try $0.saveFeel(.ill, on: Day(today)) }
    let asked = server.requests.count
    server.set { $0.cuts = [nil, cut] }
    await client.run(at: after(2))
    #expect(server.requests[asked].contains(#""kind":"day_feel""#))

    // Every day another value for today, and nothing reaches the server.
    for day in 1...7 {
        let time = after(Double(day) * 1_440)
        server.set { $0.cuts = [.beforeTheServer] }
        try client.readHealth(days: 10, at: time) { $0 == 0 ? Double(day * 1_000) : Double($0 + 1) }
        await client.run(at: time)
    }
    server.set { $0.cuts = [] }
    await client.run(at: after(8 * 1_440))
    #expect(try client.waiting.isEmpty && client.link.sentAllAt == after(8 * 1_440))
    #expect(try client.readings().count == 1_200 && client.readings().last?.value == 7_000)
    #expect(try server.records == client.records)

    // Reading the same again sends nothing, and a day that was deleted is gone there too.
    let before = server.requests.count
    let same = { (ago: Int) -> Double? in ago == 0 ? 7_000 : Double(ago + 1) }
    try client.readHealth(days: 1_200, same)
    #expect(try client.waiting.isEmpty)
    let id = HealthDay(kind: "StepCount", day: Day(today.adding(days: -600)), value: 0, unit: "").fixedID
    let all = try client.phone.store.read { try $0.records() }
    let old = try #require(all.first { $0.id == id })
    try client.readHealth(days: 1_200, at: after(9 * 1_440)) { $0 == 600 ? nil : same($0) }
    #expect(try client.waiting.map(\.body) == [nil])
    await client.run(at: after(9 * 1_440))
    #expect(try server.requests.count == before + 1 && server.records == client.records)

    // An empty phone gets the others back. Its own Health has nothing yet, which deletes none of them.
    let second = try Client(server)
    await second.run(at: after(10 * 1_440))
    try second.readHealth(days: 1_200, at: after(10 * 1_440)) { _ in nil }
    #expect(try second.readings() == client.readings() && second.readings().count == 1_199)
    #expect(try second.waiting.isEmpty && second.records == server.records)
    // An old copy of the deleted one changes nothing, there or here.
    try second.phone.store.merge([old])
    await second.run(at: after(11 * 1_440))
    #expect(try second.records == server.records && second.readings().count == 1_199)
}

/// They turned it on when the page named less. That goes on, and nothing else is sent before they say yes to the new
/// list, whatever happens at the server.
@Test func onlyWhatTheySaidYesToIsSent() async throws {
    let server = FakeServer()
    let client = try Client(server, sends: Set(Kind.allCases).subtracting([.healthDay]))
    try await client.phone.store.database.write { try $0.execute(sql: "UPDATE server SET list = 1") }
    let updated = try Client(server, on: client.phone, build: "2", isOn: false)
    try updated.vault.keep(FakeServer.invented)
    func sentMore() -> Bool {
        server.requests.contains {
            $0.contains(#""kind":"health_day""#) || $0.contains(#""kind":"proposal"#)
        }
    }

    try updated.fill()
    try updated.readHealth(days: 20)
    await updated.run()
    #expect(try updated.link.asksForMore && updated.link.waiting == 0 && !updated.link.hasNew(at: now))
    #expect(server.records.contains { $0.contains(#""kind":"lift_event""#) } && !sentMore())
    // After a restore everything goes again, but no more than that.
    server.set { state in (state.store, state.rows, state.last) = (.new(), [:], 0) }
    try updated.readHealth(days: 20) { Double($0 + 5) }
    await updated.run(at: after(1))
    #expect(try !server.records.isEmpty && updated.link.waiting == 0 && !sentMore())

    try updated.sync.agree(now: after(2))
    // Only what is new there waits.
    let new: Set<Kind> = [.healthDay, .proposal, .proposalAnswer]
    #expect(try Set(updated.waiting.map(\.kind)) == new && !updated.link.asksForMore)
    await updated.run(at: after(2))
    #expect(try updated.waiting.isEmpty && server.records == updated.records && sentMore())
}

/// A server from before the readings. It is sent a few, not all of them, and everything else arrives.
@Test func anOlderServerLosesNothingAndIsNotFlooded() async throws {
    let server = FakeServer()
    server.set { $0.refuses = .healthDay }
    let client = try Client(server)
    try client.fill()
    try client.readHealth(days: 1_600)
    let all = try client.records
    await client.run()
    func isReading(_ record: String) -> Bool { record.contains(#""kind":"health_day""#) }
    #expect(server.records == all.filter { !isReading($0) })
    let link = try client.link
    #expect(link.refused.map(\.kind) == [.healthDay] && link.held[.healthDay] == link.waiting - 1)
    #expect(try link.waiting == all.count(where: isReading) && client.records == all)
    #expect(!link.hasNew(at: now) && link.newReadings == 0)
    #expect(try link.liftsSent == client.phone.store.read { try $0.liftCount() })

    // Not again within a day, also not a new one.
    let asked = server.requests.count
    try client.readHealth(days: 1) { _ in 9_000 }
    await client.run(at: after(60))
    #expect(server.requests.count == asked + 1 && !isReading(server.requests[asked]))
    server.set { $0.refuses = nil }
    await client.run(at: after(25 * 60))
    #expect(try client.waiting.isEmpty && client.link.held.isEmpty && server.records == client.records)
}

/// Every reading that somebody says yes to with list 2, as the page describes it. A kind that is new in Health's list
/// or here fails the test below: it needs a word on the page, and the next `Kind.newestServerList`, so that everyone is
/// asked again. Or it belongs to the weight.
private let readingsOfList2 = """
    AbdominalCramps Acne AppetiteChanges AppleExerciseTime AppleMoveTime AppleSleepingBreathingDisturbances
    AppleSleepingWristTemperature AppleStandHour AppleStandTime AppleWalkingSteadiness
    AppleWalkingSteadinessEvent AtrialFibrillationBurden AudioExposureEvent Audiogram BladderIncontinence
    Bloating BloodAlcoholContent BloodGlucose BloodPressureDiastolic BloodPressureSystolic BodyTemperature
    ChestTightnessOrPain Chills Constipation Coughing CrossCountrySkiingSpeed CyclingCadence
    CyclingFunctionalThresholdPower CyclingPower CyclingSpeed Diarrhea DietaryBiotin DietaryCaffeine
    DietaryCalcium DietaryCarbohydrates DietaryChloride DietaryCholesterol DietaryChromium DietaryCopper
    DietaryEnergyConsumed DietaryFatMonounsaturated DietaryFatPolyunsaturated DietaryFatSaturated
    DietaryFatTotal DietaryFiber DietaryFolate DietaryIodine DietaryIron DietaryMagnesium DietaryManganese
    DietaryMolybdenum DietaryNiacin DietaryPantothenicAcid DietaryPhosphorus DietaryPotassium DietaryProtein
    DietaryRiboflavin DietarySelenium DietarySodium DietarySugar DietaryThiamin DietaryVitaminA
    DietaryVitaminB12 DietaryVitaminB6 DietaryVitaminC DietaryVitaminD DietaryVitaminE DietaryVitaminK
    DietaryWater DietaryZinc DistanceCrossCountrySkiing DistanceCycling DistanceDownhillSnowSports
    DistancePaddleSports DistanceRowing DistanceSkatingSports DistanceSwimming DistanceWalkingRunning
    DistanceWheelchair Dizziness DrySkin Electrocardiogram ElectrodermalActivity EnvironmentalAudioExposure
    EnvironmentalSoundReduction ExerciseGoal Fainting Fatigue Fever FlightsClimbed ForcedExpiratoryVolume1
    ForcedVitalCapacity GeneralizedBodyAche HairLoss HandwashingEvent Headache HeadphoneAudioExposure
    HeadphoneAudioExposureEvent HeartRate HeartRateRecoveryOneMinute HeartRateVariabilityRMSSD
    HeartRateVariabilitySDNN Heartburn Height HighHeartRateEvent HypertensionEvent IrregularHeartRhythmEvent
    LossOfSmell LossOfTaste LowCardioFitnessEvent LowHeartRateEvent LowerBackPain MemoryLapse MindfulSession
    MoveGoal Nausea NightSweats NikeFuel NumberOfAlcoholicBeverages NumberOfTimesFallen OxygenSaturation
    PaddleSportsSpeed PeakExpiratoryFlowRate PeripheralPerfusionIndex PushCount
    RapidPoundingOrFlutteringHeartbeat RespiratoryRate RestingHeartRate RowingSpeed RunningGroundContactTime
    RunningSpeed RunningStrideLength RunningVerticalOscillation RunnyNose ShortnessOfBreath SinusCongestion
    SixMinuteWalkTestDistance SkippedHeartbeat SleepAnalysis SleepApneaEvent SleepAwake SleepChanges SleepCore
    SleepDeep SleepInBed SleepNap SleepREM SoreThroat StairAscentSpeed StairDescentSpeed StandGoal StepCount
    SwimmingStrokeCount TimeInDaylight ToothbrushingEvent UVExposure UnderwaterDepth VO2Max Vomiting
    WalkingAsymmetryPercentage WalkingDoubleSupportPercentage WalkingHeartRateAverage WalkingSpeed
    WalkingStepLength WaterTemperature Wheezing WorkoutRoute
    """
private let weight: Set = [
    "BodyMass", "BodyMassIndex", "LeanBodyMass", "BodyFatPercentage", "WaistCircumference",
    "HipCircumference",
    "BasalEnergyBurned", "ActiveEnergyBurned", "PhysicalEffort", "RunningPower",
]

@Test func nothingIsSentThatThePageDoesNotName() {
    let names = HealthKind.all.flatMap(\.names)
    let readings = Set(readingsOfList2.split(whereSeparator: \.isWhitespace).map(String.init))
    // List 3 has what Claude suggested, and no other reading.
    let lists = [2: readings, 3: readings]
    #expect(Set(names.filter { !HealthDay.isWeight($0) }) == lists[Kind.newestServerList])
    #expect(Set(names.filter(HealthDay.isWeight)) == weight)
    // One of these would stop every read.
    #expect(HealthKind.all.filter { $0.unit == "kg" }.flatMap(\.names).allSatisfy(weight.contains))
}

/// The weight and what gives it away are read like the rest, and never leave the phone.
@Test func bodyWeightIsInNothingThatIsSent() async throws {
    let names = HealthKind.all.flatMap(\.names)
    let server = FakeServer()
    let client = try Client(server)
    for name in names { try client.readHealth(name, days: 2) { _ in 98_765.25 } }
    #expect(try names.allSatisfy { try client.readings($0).count == 2 })
    await client.run()
    #expect(try client.waiting.isEmpty && server.records.count == (names.count - weight.count) * 2)
    for name in weight {
        #expect(!server.requests.contains { $0.lowercased().contains("\"\(name.lowercased())\"") }, "\(name)")
    }
    // One that a server had all the same isn't taken in, and isn't sent back.
    let one = HealthDay(kind: "BodyMass", day: Day(today), value: 70, unit: "kg")
    let there = Record(
        kind: .healthDay, id: one.fixedID!, editedAt: Moment(now), deviceID: .new(), body: one.json)
    server.put(there.json)
    let before = try client.records
    await client.run(at: after(1))
    #expect(try client.records == before && client.link.hasUnread && client.waiting.isEmpty)
}

/// A new phone gets what decides about a run before years of readings, and offers none while it doesn't have it. Also if
/// the app is closed on the way. The same after the app was installed again: Health was read by then and offers a run, and
/// the watch has sent its lifts, or a saved copy was brought in. It is from before the sore spot.
@Test(arguments: Before.allCases)
private func aNewPhoneHearsOfASoreSpotFirst(_ before: Before) async throws {
    let isInstalledAgain = before != .nothing
    let server = FakeServer()
    let old = try Client(server, on: Phone(installed: after(-30 * 24 * 60)))
    let phone = try await isInstalledAgain ? Pair().phone : Phone()
    if isInstalledAgain {
        let lift = try anotherLift()
        try old.phone.store.merge(lift)
        try old.phone.store.write(now: after(-9 * 24 * 60)) {
            try $0.answer("was_race", .bool(false), on: today)
        }
        if before == .itsWatch {
            try phone.store.merge(lift, from: .new())
        } else {
            _ = try phone.store.bringIn(old.phone.store.export(), now: now, in: zone, own: "com.example.app")
        }
        #expect(try phone.store.read { try $0.liftCount() } == 1)
        #expect(try phone.known().hasPlan && !phone.known().decide().limits.allowsNoRun)
    }
    try old.readHealth(days: 2_000)
    await old.run()
    let knee = try old.phone.openKnee()
    try old.phone.checkIn(knee, during: 8, at: after(1))
    await old.run(at: after(2))
    server.set { $0.page = 1 }

    let new = try Client(server, on: phone)
    // Whose data it is, whether there is any, and then only a part of what isn't a reading.
    server.set { $0.cuts = [nil, nil, nil, .beforeTheServer] }
    await new.run(at: after(3))
    #expect(try new.known().waitsForServer && !new.known().hasPlan && new.readings().isEmpty)
    // The watch gets a day all the same, or it could record nothing.
    #expect(try new.known().isPastRead == isInstalledAgain)
    #expect(try Exchange(new.phone.store, file: new.phone.file).isDay(new.known()))
    // One that was in use before sends its own too, and hears of that again.
    server.set {
        $0.cuts = Array(repeating: nil, count: isInstalledAgain ? 1 : 4) + [.beforeTheServer]
        if isInstalledAgain { $0.page = 500 }
    }
    let heard = Mutex(0)
    let store = new.phone.store
    _ = await new.sync.run(
        now: { after(4) }, in: zone, own: "com.example.app",
        onNews: {
            // The screens hear of it before the first reading.
            let isEarly = try? store.read { try $0.healthDays("StepCount").isEmpty }
            heard.withLock { $0 += isEarly == true ? 1 : 100 }
        })
    let known = try new.known()
    #expect(known.spots.count == 1 && !known.waitsForServer && (1...3).contains(heard.withLock { $0 }))
    #expect(try !new.link.hasReadAll && new.readings().count < 10)
    #expect(known.hasPlan == isInstalledAgain && known.decide().limits.allowsNoRun)

    server.set { ($0.page, $0.cuts) = (500, []) }
    await new.run(at: after(5))
    #expect(try new.link.hasReadAll && new.records == server.records)
    // After weeks without a connection the same holds for what is new.
    try old.readHealth(days: 600, at: after(6)) { Double($0 + 2) }
    await old.run(at: after(6))
    try old.phone.checkIn(knee, during: 2, at: after(7))
    await old.run(at: after(7))
    server.set { $0.cuts = [nil, nil, .beforeTheServer] }
    await new.run(at: after(8))
    #expect(try new.known().spots[0].checks.count == old.phone.known().spots[0].checks.count)
    #expect(try new.readings() != old.readings())
}

/// What is on the phone when it meets the server.
private enum Before: CaseIterable { case nothing, itsWatch, aCopy }

extension Client {
    /// What a server has of whoever uses `phone`: a workout that both know, and a sore spot that only the server does.
    fileprivate static func owner(of phone: Phone, at server: FakeServer) async throws -> Client {
        let owner = try Client(server)
        let workout = try phone.store.read { try $0.records(of: [.workout]) }.prefix(1)
        try owner.phone.store.merge(Array(workout))
        _ = try owner.phone.openKnee()
        await owner.run()
        server.set { $0.page = 1 }
        return owner
    }
}

/// A phone that has had the app for a day keeps its pick, whatever the server has and however often the connection ends.
/// Today is made again when the sore spot is here.
@Test func aPhoneInUseNeverWaits() async throws {
    let server = FakeServer()
    let phone = try await Pair(installed: after(-24 * 60)).phone
    _ = try await Client.owner(of: phone, at: server)
    let client = try Client(server, on: phone)
    server.set { $0.cuts = [nil, nil, nil, .beforeTheServer] }
    await client.run()
    #expect(try client.link.isGettingRest && client.known().hasPlan && client.known().spots.isEmpty)
    let hadPlan = Mutex([Bool]())
    _ = await client.sync.run(
        now: { after(1) }, in: zone, own: "com.example.app",
        onNews: {
            let has = (try? phone.known())?.hasPlan
            hadPlan.withLock { $0.append(has == true) }
        })
    #expect(!hadPlan.withLock { $0.isEmpty || $0.contains(false) })
    #expect(try !client.link.isGettingRest && client.known().hasPlan && client.known().spots.count == 1)

    // It had everything of this user, so a new start with the key says nothing about waiting either.
    try client.sync.stop(now: after(2))
    try client.sync.turnOn(FakeServer.invented, now: after(3))
    server.set { $0.cuts = [nil, nil, .beforeTheServer] }
    await client.run(at: after(3))
    #expect(try client.known().hasPlan && client.link.storeID != nil && !client.link.isGettingRest)

    // Nothing is there, so nobody waits, also on a new phone.
    let (empty, new) = (FakeServer(), try Phone())
    empty.set { $0.cuts = [nil, nil, .beforeTheServer] }
    let first = try Client(empty, on: new)
    await first.run()
    #expect(try first.link.storeID != nil && !new.known().waitsForServer)
}

/// The app was installed an hour ago, and the phone's clock says three days. The server's knows better.
@Test func aClockThatIsAheadMakesNoPhoneOld() async throws {
    let server = FakeServer()
    let phone = try await Pair(installed: after(-60)).phone
    _ = try await Client.owner(of: phone, at: server)
    let client = try Client(server, on: phone)
    server.set { ($0.cuts, $0.date) = ([nil, nil, .beforeTheServer], "Wed, 18 Mar 2026 17:00:00 GMT") }
    await client.run(at: after(3 * 24 * 60))
    #expect(try client.link.isGettingRest && client.known().waitsForServer)
}

/// Only the suggestion waits. A run and a lift can be recorded on both, and the watch doesn't pick by itself.
@Test func aNewPhoneAndItsWatchRecordWhileItWaits() async throws {
    let server = FakeServer()
    let used = try await Pair().phone
    _ = try await Client.owner(of: used, at: server)
    let pair = try await Pair(.nothing)
    let client = try Client(server, on: pair.phone)
    server.set { $0.cuts = [nil, nil, .beforeTheServer] }
    await client.run()
    #expect(try pair.phoneSide.isDay(client.known()))
    // Now its Health would be enough for a pick.
    try await pair.phone.read(InventedHealth(.runner, now: now, calendar: calendar))
    try pair.sendDay()
    let onWatch = try #require(try pair.today())
    #expect(try client.known().waitsForServer && !client.known().hasPlan)
    #expect(onWatch.pick == nil && onWatch.own?.run != nil && onWatch.own?.lift != nil)
    #expect(try client.known().ownWorkouts().run != nil)

    await client.run(at: after(1))
    try pair.send(pair.phoneSide, to: pair.watchSide, at: after(1))
    try pair.sendDay(at: after(1))
    let known = try client.known()
    #expect(known.hasPlan && known.spots.count == 1)
    #expect(try pair.today(at: after(1))?.pick != nil)
}

/// A new phone whose Health has only a part of the years. The server's values stay, whichever of the two it hears of
/// first, and then nobody writes any more, though the two Healths go on saying something else.
@Test(arguments: [true, false]) func twoPhonesThatDifferComeToRest(isHealthFirst: Bool) async throws {
    let server = FakeServer()
    let old = try Client(server)
    let all = { (ago: Int) in Double(ago + 1_000) }
    let half = { (ago: Int) in ago < 40 ? Double(ago + 1) : nil }
    try old.readHealth(days: 100, all)
    await old.run()

    let new = try Client(server, isOn: false)
    if isHealthFirst { try new.readHealth(days: 100, at: after(1), half) }
    try new.sync.turnOn(FakeServer.invented, now: after(2))
    await new.run(at: after(2))
    if let user = try new.link.asksAbout {
        try new.sync.isOwn(user, now: after(3))
        await new.run(at: after(3))
    }
    var last: [Int] = []
    for round in 0..<4 {
        for client in [new, old] {
            let time = after(Double(10 + round))
            try client.readHealth(days: 100, at: time, client.vault === new.vault ? half : all)
            await client.run(at: time)
        }
        last.append(server.state.withLock { $0.last })
    }
    #expect(last[1...].allSatisfy { $0 == last[0] }, "\(last)")
    for client in [new, old] {
        let values = try client.readings().map(\.value)
        // Only today is newer on the new phone.
        #expect(try values == (1..<100).reversed().map(all) + [1] && client.waiting.isEmpty)
    }

    // Its Health fills up, and from then on what changes in it counts.
    try new.readHealth(days: 100, at: after(20), all)
    try new.readHealth(days: 100, at: after(21)) { $0 == 50 ? 7 : all($0) }
    await new.run(at: after(21))
    await old.run(at: after(22))
    #expect(try old.readings()[49].value == 7 && old.records == server.records)
}

/// The app was deleted, and Health is read again before the key is there. Nothing goes up a second time, and what was
/// deleted from another phone stays deleted, though Health here has it.
@Test func aNewInstallSendsNoneOfItsYearsAgain() async throws {
    let server = FakeServer()
    let old = try Client(server)
    try old.readHealth(days: 1_200)
    await old.run()
    try old.readHealth(days: 1_200, at: after(1)) { $0 == 50 ? nil : Double($0 + 1) }
    await old.run(at: after(1))
    let (all, last) = (server.records, server.state.withLock { $0.last })

    let new = try Client(server, isOn: false)
    try new.readHealth(days: 1_200, at: after(60))
    try new.sync.turnOn(FakeServer.invented, now: after(61))
    await new.run(at: after(62))
    let user = try #require(try new.link.asksAbout, "It has nothing that says whose it is")
    try new.sync.isOwn(user, now: after(63))
    await new.run(at: after(63))
    #expect(try new.records == all && server.records == all && new.waiting.isEmpty)
    #expect(server.state.withLock { $0.last } == last)
    try new.readHealth(days: 1_200, at: after(64))
    #expect(try new.waiting.isEmpty && new.readings().count == 1_199)
}

/// Past Cloudflare's free limit nothing at all is saved until midnight in UTC. So the readings stop before it, also after
/// "Stop sending" and in a new try, and nothing else does.
@Test func onlySoManyReadingsGoInADay() async throws {
    let server = FakeServer()
    let client = try Client(server)
    await client.run()
    let most = Writer.mostReadingsADay
    func sendAlmostAll() async throws {
        try await client.phone.store.database.write {
            try $0.execute(sql: "UPDATE server SET readings_sent = ?", arguments: [most - 700])
        }
    }
    try client.readHealth(days: 1_000)
    await client.run()
    #expect(try client.link.readingsSent == 1_000 && client.waiting.isEmpty)
    try await sendAlmostAll()
    try client.readHealth("FlightsClimbed", days: 1_000)
    let asked = server.requests.count
    await client.run(at: after(1))
    #expect(try client.link.readingsSent == most && client.link.waiting == 300)
    #expect(try !client.link.hasNew(at: after(1)) && server.requests.count == asked + 2)

    try client.sync.stop(now: after(2))
    try client.sync.turnOn(FakeServer.invented, now: after(2))
    try client.phone.store.write(now: after(3)) { try $0.saveFeel(.ill, on: Day(today)) }
    #expect(try client.link.hasNew(at: after(3)))
    await client.run(at: after(3))
    #expect(try client.link.waiting == client.link.newReadings && client.link.readingsSent == most)
    #expect(server.records.contains { $0.contains(#""kind":"day_feel""#) })
    // Nothing is wrong, and only the readings aren't there yet.
    #expect(try client.link.isSendingInParts(at: after(24 * 60)))
    #expect(try !client.link.warnings(now: after(50 * 60)).isEmpty)

    let next = after(24 * 60)
    #expect(try client.link.hasNew(at: next))
    await client.run(at: next)
    #expect(try client.waiting.isEmpty && client.link.sentAllAt == next && server.records == client.records)
}

/// Years of readings can wait for some days. What was deleted doesn't wait behind them, and counts for the same limit.
@Test func aDeletionGoesBeforeTheReadings() async throws {
    let server = FakeServer()
    let client = try Client(server)
    try client.readHealth(days: 3)
    await client.run()
    let id = try #require(try client.phone.store.read { try $0.records() }.last).id
    try await client.phone.store.database.write {
        try $0.execute(sql: "UPDATE server SET readings_sent = ?", arguments: [Writer.mostReadingsADay - 10])
    }
    try client.readHealth("FlightsClimbed", days: 1_200)
    let gone = try client.phone.store.write(now: after(1)) { try $0.remove(.healthDay, id) }
    await client.run(at: after(1))
    #expect(try server.records.contains(#require(gone.first).json.text))
    #expect(try client.link.waiting == 1_191 && client.link.isFullForToday(at: after(1)))
}

/// A key of somebody else, on a phone that has no lifts, and what its Health says is another person's.
@Test func theReadingsOfTwoPeopleAreNotMixedUnasked() async throws {
    let server = FakeServer()
    let owner = try Client(server)
    try owner.readHealth(days: 30)
    await owner.run()
    let there = server.records

    let other = try Client(server)
    try other.readHealth(days: 30) { Double($0 + 90_001) }
    let here = try other.records
    #expect(await other.run(at: after(1)) == false)
    #expect(try other.link.asksAbout != nil && other.records == here && server.records == there)
    // The same workout is on both, so it is the same person.
    let workout = try #require(ExportFile.read(invented()).first { $0.kind == .workout })
    for client in [owner, other] { try client.phone.store.merge([workout]) }
    await owner.run(at: after(2))
    try other.sync.stop(now: after(3))
    try other.sync.turnOn(FakeServer.invented, now: after(3))
    await other.run(at: after(4))
    #expect(try other.link.asksAbout == nil && other.waiting.isEmpty && other.records == server.records)
}

/// The same for a phone that only knows what somebody said.
@Test(arguments: ["sore spot", "answer", "goal", "feeling"])
func whatSomebodySaidIsNotMixedUnasked(_ what: String) async throws {
    let server = FakeServer()
    let owner = try Client(server)
    try owner.fill()
    await owner.run()
    let there = server.records
    let other = try Client(server)
    if what == "sore spot" { _ = try other.phone.openKnee() }
    try other.phone.store.write(now: now) {
        switch what {
        case "answer": try $0.save(Answer(day: Day(today), question: "was_race", value: .bool(true)))
        case "goal": _ = try $0.merge(ExportFile.read(invented()).filter { $0.kind == .goal })
        case "feeling": try $0.saveFeel(.ill, on: Day(today))
        default: break
        }
    }
    let here = try other.records
    await other.run(at: after(1))
    #expect(try other.link.asksAbout != nil && other.records == here && server.records == there)
}

/// Weight goals, food answers and the daily log will be such kinds.
@Test func aKindThatStaysOnThePhoneNeitherGoesNorComes() async throws {
    let server = FakeServer()
    let client = try Client(server, sends: Set(Kind.allCases).subtracting([.goal, .answer]))
    try client.fill()
    let all = try client.records
    await client.run()
    server.put(
        try fromElsewhere { try $0.save(Answer(day: Day(today), question: "was_race", value: .bool(true))) })
    await client.run()
    let sent = server.requests.joined()
    #expect(sent.contains(#""kind":"lift_event""#))
    #expect(!sent.contains(#""kind":"goal""#) && !sent.contains(#""kind":"answer""#))
    #expect(try client.records == all && client.waiting.isEmpty && client.link.sentAllAt == now)
    #expect(Set(Kind.allCases.filter(\.goesToServer)) == Set(Kind.allCases), "say here which one stays")
}

/// Something from a newer version of the app waits for an update of this one, and holds up nothing.
@Test func whatThisVersionCannotReadComesAgainAfterAnUpdate() async throws {
    let server = FakeServer()
    let source = try Client(server)
    try source.phone.store.write(now: now) { try $0.saveFeel(.fine, on: Day(today)) }
    let feel = try #require(try source.waiting.first)
    guard case .object(var fields) = feel.json else { return }
    fields["schema"] = 99.json
    server.put(.object(fields))
    let other = try fromElsewhere {
        try $0.save(Availability(date: Day(today), minutes: 30, twoSessionsOK: false))
    }
    server.put(other)

    let client = try Client(server)
    await client.run()
    #expect(try client.records == [other.text] && client.link.hasUnread)
    server.set { state in
        for (key, row) in state.rows where row.version == 1 { state.rows[key] = (1, feel.json) }
    }
    await client.run(at: after(1))
    #expect(try client.records.count == 1)
    let updated = ServerSync(
        client.phone.store, address: ServerAddress(host: server.host)!, vault: client.vault, build: "2",
        session: FakeNet.session, sends: Set(Kind.allCases))
    _ = await updated.run(now: { after(2) }, in: zone, own: nil)
    #expect(try client.records.count == 2 && !client.link.hasUnread)
}

private struct Odd: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var status = 200
    var headers = ["Content-Type": "application/json"]
    var body = ""
    var problem = ServerProblem.oddAnswer
}

private let odd = [
    Odd(testDescription: "login page", headers: ["Content-Type": "text/html"], body: "<html>Sign in</html>"),
    Odd(testDescription: "redirect", status: 302, headers: ["Location": "https://login.example.com/"]),
    Odd(testDescription: "empty"),
    Odd(testDescription: "empty object", body: "{}"),
    Odd(testDescription: "another store", body: answer(store: "0c0c0c0c-0000-4000-8000-0000000000aa")),
    Odd(testDescription: "cursor goes back", body: answer(cursor: 0)),
    Odd(testDescription: "no result for the change", body: answer(results: "")),
    Odd(testDescription: "more without an end", body: answer(more: true)),
    Odd(testDescription: "not JSON", headers: ["Content-Type": "text/html"], body: answer()),
    Odd(
        testDescription: "blocked", status: 403, headers: ["Content-Type": "text/html"], body: "<html></html>"
    ),
    Odd(testDescription: "not found", status: 404, body: #"{"error":"not_found"}"#, problem: .notUnderstood),
    Odd(
        testDescription: "bad request", status: 400, body: #"{"error":"bad_request"}"#,
        problem: .notUnderstood),
    Odd(testDescription: "bare 409", status: 409, body: #"{"error":"store_changed"}"#),
    Odd(testDescription: "try again", status: 503, body: #"{"error":"try_again"}"#, problem: .notNow),
    Odd(testDescription: "server error", status: 500, body: #"{"error":"internal"}"#, problem: .notNow),
    Odd(
        testDescription: "unknown phone", status: 401, body: #"{"error":"unauthorized"}"#,
        problem: .unknownPhone),
]
private let knownStore = "0c0c0c0c-0000-4000-8000-0000000000bb"

private func answer(
    store: String = knownStore, cursor: Int = 1, more: Bool = false,
    results: String = #"{"status":"saved","version":2}"#
) -> String {
    #"{"store_id":"\#(store)","cursor":\#(cursor),"more":\#(more),"last_backup_at":null,"notices":[],"changes":[],"#
        + #""results":[\#(results)]}"#
}

/// Whatever comes back, nothing here changes, and all of it goes once the server answers again.
@Test(arguments: odd) private func anOddAnswerChangesNothing(_ odd: Odd) async throws {
    let server = FakeServer()
    server.set { $0.store = RecordID(knownStore)! }
    let client = try Client(server)
    try client.phone.store.write(now: now) { try $0.saveFeel(.fine, on: Day(today)) }
    await client.run()
    try client.phone.store.write(now: after(1)) { try $0.saveFeel(.tired, on: Day(today)) }
    let (all, waiting, link) = try (client.records, client.waiting, client.link)
    server.set { $0.says = { (odd.status, odd.headers, odd.body) } }
    let asked = server.requests.count
    #expect(await client.run(at: after(2)) == false)
    #expect(try client.link.problem == odd.problem.rawValue)
    #expect(try client.records == all && client.waiting == waiting)
    #expect(try client.link.cursor == link.cursor && client.link.sentAllAt == link.sentAllAt)
    #expect(try client.vault.read() == FakeServer.invented)
    #expect(server.requests.count == asked + 1)

    server.set { $0.says = nil }
    await client.run(at: after(3))
    #expect(try client.waiting.isEmpty && client.link.problem == nil && server.records == all)
}

/// The key goes to one route of one server over HTTPS, and is in nothing that leaves the phone another way.
@Test func theKeyIsOnlyInItsHeaders() async throws {
    let server = FakeServer()
    let client = try Client(server, isOn: false)
    try client.fill()
    await client.run()
    #expect(server.requests.isEmpty, "not turned on")
    try client.sync.turnOn(FakeServer.invented, now: now)
    await client.run()
    let key = FakeServer.invented
    server.set { state in
        for (request, body) in state.requests {
            #expect(request.url?.scheme == "https" && request.url?.path() == "/v1/sync")
            #expect(request.value(forHTTPHeaderField: "CF-Access-Client-Secret") == key.clientSecret)
            #expect(!body.contains(key.clientSecret) && !body.contains(key.clientID))
        }
    }
    try client.phone.file.update { $0.isSetUp = true }
    let folder = client.phone.url.deletingLastPathComponent()
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
        let data = try Data(contentsOf: folder.appending(path: name))
        #expect(
            data.range(of: Data(key.clientSecret.utf8)) == nil
                && data.range(of: Data(key.clientID.utf8)) == nil)
    }
    let export = String(decoding: try client.phone.store.export(), as: UTF8.self)
    #expect(!export.contains(key.clientSecret) && !export.contains(server.host))
    #expect("\(key) \(String(reflecting: key))" == "ServerKey ServerKey")
    var dumped = ""
    dump(key, to: &dumped)
    #expect(!dumped.contains(key.clientSecret) && !dumped.contains(key.clientID))

    // "Stop sending" forgets it, and keeps the records on both sides. So does a key that was left over.
    let all = try client.records
    try client.sync.stop(now: after(1))
    let asked = server.requests.count
    await client.run(at: after(2))
    #expect(try client.vault.read() == nil && server.requests.count == asked && client.link.waiting == 0)
    #expect(try client.records == all && server.records == all)
    try client.vault.keep(key)
    try client.sync.forgetLeftoverKey(now: after(3))
    #expect(try client.vault.read() == nil)

    #expect(ServerAddress(host: "") == nil && ServerAddress(host: nil) == nil)
    #expect(
        ServerAddress(host: "http://a.example.com") == nil && ServerAddress(host: "a.example.com/x") == nil)
}

@Test func readsWhatCloudflaresPageGives() {
    let key = FakeServer.invented
    let (id, secret) = (key.clientID, key.clientSecret)
    for text in [
        "CF-Access-Client-Id: \(id)\nCF-Access-Client-Secret: \(secret)", "\(id) \(secret)",
        "\(secret)\n\(id)\n",
        "CF-Access-Client-Id: \(id)CF-Access-Client-Secret: \(secret)",
        #"{"cf-access-client-id": "\#(id)", "cf-access-client-secret": "\#(secret)"}"#,
        "curl -H \"CF-Access-Client-Id: \(id)\" -H \"CF-Access-Client-Secret: \(secret)\" https://a.example.com",
    ] { #expect(ServerKey(pasted: text) == key, "\(text.prefix(30))") }
    for text in ["", id, secret, "\(id) \(id)", "\(id) \(secret) \(String(secret.reversed()))"] {
        #expect(ServerKey(pasted: text) == nil)
    }
}

/// Lifts that the server confirmed have a second copy. Not before that, and not after "Stop sending".
@Test func liftsOnTheServerHaveASecondCopy() async throws {
    let server = FakeServer()
    let client = try Client(server)
    try client.fill()
    let state = client.phone.file.state
    let lifts = try client.phone.store.read { try $0.liftCount() }
    #expect(try lifts > 0 && state.needsCopy(now: now, lifts: lifts, server: client.link) == .liftsHaveNone)
    // After whose data it is, and whether it has other lifts.
    server.set { $0.cuts = [nil, nil, .beforeTheAnswer] }
    await client.run()
    #expect(try state.needsCopy(now: now, lifts: lifts, server: client.link) == .liftsHaveNone)
    await client.run()
    #expect(try state.needsCopy(now: now, lifts: lifts, server: client.link) == nil)
    let twoWeeks = after(14 * 24 * 60)
    #expect(try state.needsCopy(now: twoWeeks, lifts: lifts, server: client.link) == .fileIsOld)
    try client.phone.store.write(now: twoWeeks) { try $0.saveFeel(.tired, on: Day(today)) }
    #expect(try state.needsCopy(now: twoWeeks, lifts: lifts, server: client.link) == .fileIsOld, "one waits")
    // The server can be away for long. What came in since is only here.
    #expect(try state.needsCopy(now: twoWeeks, lifts: lifts + 1, server: client.link) == .newLifts)
    #expect(try client.link.warnings(now: after(47 * 60)).isEmpty)
    #expect(try client.link.warnings(now: after(49 * 60)) == [.notAllSent, .noBackup])
    try client.sync.stop(now: now)
    #expect(try state.needsCopy(now: now, lifts: lifts, server: client.link) == .liftsHaveNone)
    // Nor does it say that the server has a copy, though this phone had all of it once.
    var copied = state
    copied.copyWasSaved(in: "/Server/Copies", at: now, lifts: lifts)
    #expect(try client.link.hasReadOthers)
    #expect(try copied.needsCopy(now: twoWeeks, lifts: lifts, server: client.link) == .other)
}
