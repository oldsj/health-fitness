import Foundation
import Testing

@testable import AppLogic
@testable import Store

/// A phone that sends to a server, and what its page about Claude shows.
private struct Asker {
    let server = FakeServer()
    let vault = FakeVault()
    let phone: Phone
    let sync: ServerSync
    let access: ClaudeAccess

    init(isOn: Bool = true) async throws {
        phone = try Phone()
        let address = ServerAddress(host: server.host)!
        sync = ServerSync(
            phone.store, address: address, vault: vault, build: "1", session: FakeNet.session, sends: [])
        access = ClaudeAccess(
            phone.store, phone.file, address: address, vault: vault, session: FakeNet.session)
        if isOn { try await startSending() }
    }

    func startSending() async throws {
        try sync.turnOn(FakeServer.invented, now: now)
        await sendAll()
    }
    func sendAll() async { _ = await sync.run(now: { now }, in: zone, own: "com.example.app") }

    /// With none of the groups.
    func sayYes() async throws {
        let on = await access.turnOn([], try #require(await access.look().question))
        #expect(on.groups == [] && on.stillOn == nil && isOnAtServer)
    }

    var isOnAtServer: Bool { server.state.withLock { $0.claude.yes != nil } }
}

extension ClaudeAccessState {
    fileprivate var groups: Set<ClaudeGroup>? {
        if case .on(let yes) = status { yes.groups } else { nil }
    }
}

@Test func thereIsNoYesWithoutAServerOrBeforeThePageWasSeen() async throws {
    let alone = try await Asker(isOn: false)
    let nobody = await alone.access.look()
    #expect(nobody.status == .noServer && nobody.question == nil && alone.server.requests.isEmpty)
    // The server hasn't said whose data it has, so the key can be somebody else's.
    try alone.sync.turnOn(FakeServer.invented, now: now)
    let first = await alone.access.look()
    #expect(first.status == .notKnown(wasOff: nil) && first.question == nil && alone.server.requests.isEmpty)
    await alone.sendAll()
    #expect(await alone.access.look().question != nil)
    // More is sent by now than they said yes to, and the answers to Claude are among it.
    try await alone.phone.store.database.write { try $0.execute(sql: "UPDATE server SET list = 1") }
    let older = await alone.access.look()
    #expect(older.needsNewList && older.question == nil)

    let asker = try await Asker()
    #expect(asker.access.last.status == .notKnown(wasOff: nil) && asker.access.last.question == nil)
    asker.server.set { $0.claude.isLinked = false }
    let early = await asker.access.look()
    #expect(early.status == .off(.notLinked) && early.question == nil)

    asker.server.set {
        $0.claude.isLinked = true
        // Linking counts as a change, also if nobody ever said yes.
        $0.claude.change(nil)
    }
    let page = await asker.access.look()
    #expect(page.status != .off(.notLinked) && page.groups == nil && !asker.isOnAtServer)
    let on = await asker.access.turnOn([.painAndIllness, .weightAndFood], try #require(page.question))
    // Nothing that has no switch goes out with it.
    #expect(on.groups == [.painAndIllness] && on.isFresh && asker.isOnAtServer)
    let off = await asker.access.turnOff()
    guard case .off(.noYes(changedAt: .some)) = off.status else {
        Issue.record("\(off.status)")
        return
    }
    #expect(!asker.isOnAtServer)
}

@Test func aYesCountsOnlyForWhatThePageShowed() async throws {
    let asker = try await Asker()
    let question = try #require(await asker.access.look().question)
    // Another phone turned it on and off meanwhile.
    asker.server.set {
        $0.claude.change((1, .array([])))
        $0.claude.change(nil)
    }
    let changed = await asker.access.turnOn([], question)
    guard case .off(.noYes) = changed.status else {
        Issue.record("\(changed.status)")
        return
    }
    #expect(changed.problem == nil && !asker.isOnAtServer)
    #expect(await asker.access.turnOn([], try #require(changed.question)).groups == [])

    // The list grew. The old yes doesn't count, and this app can't show the new page.
    asker.server.set { $0.claude.list = 2 }
    let older = await asker.access.look()
    #expect(older.status == .off(.olderList) && older.needsUpdate && older.question == nil)
}

@Test func itIsNeverShownAsOffWhileTheServerMaySayYes() async throws {
    let asker = try await Asker()
    let question = try #require(await asker.access.look().question)
    // The yes arrives, and its answer doesn't.
    asker.server.set { $0.cuts = [.beforeTheAnswer] }
    let lost = await asker.access.turnOn([], question)
    #expect(lost.status == .notKnown(wasOff: nil) && lost.problem == .noConnection && asker.isOnAtServer)
    // Also after the app was closed.
    let again = LocalStateFile(beside: asker.phone.url, of: asker.phone.store, now: now)
    #expect(again.state.claudeAtServers?.map(\.sent) == [[]])
    // The same tap once more finds that it is on, which is no error.
    let found = await asker.access.turnOn([], question)
    #expect(found.groups == [] && found.problem == nil)

    // Off counts only once the server has it.
    asker.server.set { $0.cuts = [.beforeTheServer] }
    let still = await asker.access.turnOff()
    #expect(still.groups == [] && !still.isFresh && still.problem == .noConnection)
    #expect(asker.access.last.groups == [])
    // So does one group less. Until then all that may go out is shown.
    asker.server.set { $0.claude.change((1, .array([.string("sleep_and_heart")]))) }
    let more = await asker.access.look()
    asker.server.set { $0.cuts = [.beforeTheServer] }
    let less = await asker.access.turnOn([.painAndIllness], try #require(more.question))
    #expect(less.groups == [.sleepAndHeart, .painAndIllness])

    // Nothing is sent any more, and the server still has its yes.
    try asker.sync.stop(now: now)
    #expect(await asker.access.look().groups != nil)
}

/// "Stop sending" forgets the key, and without it nothing here could turn Claude off.
@Test func stoppingTurnsClaudeOffOrSaysThatItMayStillBeOn() async throws {
    let asker = try await Asker()
    let (access, sync, file) = (asker.access, asker.sync, asker.phone.file)
    try await asker.sayYes()
    try sync.stop(file, now: now)
    let off = await access.turnOff()
    #expect(off.status == .noServer && off.stillOn == nil && off.problem == nil && !asker.isOnAtServer)
    #expect(try asker.vault.read() == nil)

    // No answer. Nothing else goes out from the tap on, and it isn't shown as off.
    try await asker.startSending()
    try await asker.sayYes()
    asker.server.set { $0.cuts = [.beforeTheServer] }
    try sync.stop(file, now: now)
    let still = await access.turnOff()
    #expect(still.stillOn == .canTryAgain && still.groups == [] && still.problem == .noConnection)
    let asked = asker.server.requests.count
    await asker.sendAll()
    #expect(await access.look().stillOn == .canTryAgain && asker.server.requests.count == asked)

    // Also after the app was closed. The key is there only for this, and another one never does it.
    let (store, address) = (asker.phone.store, ServerAddress(host: asker.server.host)!)
    let later = LocalStateFile(beside: asker.phone.url, of: store, now: now)
    try sync.forgetLeftoverKey(later, now: now)
    let again = ClaudeAccess(store, later, address: address, vault: asker.vault, session: FakeNet.session)
    #expect(again.last.stillOn == .canTryAgain)
    let key = try #require(try asker.vault.read())
    try asker.vault.keep(FakeServer.another)
    let wrong = await again.turnOff()
    #expect(wrong.stillOn == .needsKey && asker.server.requests.count == asked && asker.isOnAtServer)
    try asker.vault.keep(key)
    let done = await again.turnOff()
    #expect(done.stillOn == nil && done.problem == nil && !asker.isOnAtServer)
    #expect(try asker.vault.read() == nil)
}

/// This phone looked while it was off, and another one turned it on since.
@Test func stoppingTurnsOffWhatAnotherPhoneTurnedOn() async throws {
    let asker = try await Asker()
    let (access, file) = (asker.access, asker.phone.file)
    #expect(await access.look().question != nil)
    asker.server.set { $0.claude.change((1, .array([]))) }
    asker.server.set { $0.cuts = [.beforeTheServer] }
    try asker.sync.stop(file, now: now)
    // No answer, so nobody knows.
    let still = await access.finishTurningOff()
    #expect(still.stillOn == .canTryAgain && still.status == .notKnown(wasOff: nil))
    #expect(still.problemWords != nil && asker.isOnAtServer)
    // At the next start of the app.
    let off = await access.finishTurningOff()
    #expect(off.stillOn == nil && off.status == .noServer && !asker.isOnAtServer)
    #expect(try asker.vault.read() == nil)

    // Once the user sends again, nothing is left of it, and a yes from then on stays.
    try await asker.startSending()
    try await asker.sayYes()
    #expect(await access.finishTurningOff().groups == [] && asker.isOnAtServer)

    // A key that the server doesn't take any more will never do it, so it goes, and the page says what helps.
    asker.server.set { $0.phones = [] }
    try asker.sync.stop(file, now: now)
    let stuck = await access.finishTurningOff()
    #expect(stuck.stillOn == .needsKey && stuck.problem == .unknownPhone && asker.isOnAtServer)
    #expect(try asker.vault.read() == nil)
    #expect(await access.connectorIsRemoved(.needsKey).stillOn == nil)
}

/// A yes on one server says nothing about another, and neither does its end.
@Test func aYesOnAnotherServerIsNotForgotten() async throws {
    let asker = try await Asker()
    try await asker.sayYes()
    // A build with another address, and a key for that.
    let (store, file, new) = (asker.phone.store, asker.phone.file, FakeServer(phones: [FakeServer.another]))
    let address = ServerAddress(host: new.host)!
    let sync = ServerSync(
        store, address: address, vault: asker.vault, build: "2", session: FakeNet.session, sends: [])
    let access = ClaudeAccess(store, file, address: address, vault: asker.vault, session: FakeNet.session)
    try sync.forgetLeftoverKey(file, now: now)
    #expect(access.last.stillOn == .elsewhere)
    try sync.turnOn(FakeServer.another, now: now)
    _ = await sync.run(now: { now }, in: zone, own: "com.example.app")
    let page = await access.look()
    #expect(page.alsoOn == .elsewhere && page.stillOn == nil && page.groups == nil)
    #expect(await access.turnOff().alsoOn == .elsewhere && asker.isOnAtServer)

    // Back with the first one, it says itself how it is.
    try await asker.startSending()
    let back = await asker.access.look()
    #expect(back.groups == [] && back.alsoOn == nil)
    _ = await asker.access.turnOff()
    try sync.turnOn(FakeServer.another, now: now)
    _ = await sync.run(now: { now }, in: zone, own: "com.example.app")
    #expect(await access.look().alsoOn == nil)
}

@Test func aYesOnItsWayWhileSendingStopsIsTakenBack() async throws {
    let asker = try await Asker()
    let question = try #require(await asker.access.look().question)
    let (sync, file) = (asker.sync, asker.phone.file)
    asker.server.set { $0.meanwhile = { try? sync.stop(file, now: now) } }
    let late = await asker.access.turnOn([], question)
    #expect(late.status == .notKnown(wasOff: nil) && late.stillOn == .canTryAgain && asker.isOnAtServer)
    #expect(await asker.access.turnOff().stillOn == nil && !asker.isOnAtServer)
}
