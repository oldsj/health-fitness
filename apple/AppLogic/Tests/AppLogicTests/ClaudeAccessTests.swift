import Foundation
import Store
import Testing

@testable import AppLogic

/// A phone that sends to a server, and what its page about Claude shows.
private struct Asker {
    let server = FakeServer()
    let phone: Phone
    let sync: ServerSync
    let access: ClaudeAccess

    init(isOn: Bool = true) throws {
        phone = try Phone()
        let (vault, address) = (FakeVault(), ServerAddress(host: server.host)!)
        sync = ServerSync(
            phone.store, address: address, vault: vault, build: "1", session: FakeNet.session, sends: [])
        if isOn { try sync.turnOn(FakeServer.invented, now: now) }
        access = ClaudeAccess(
            phone.store, phone.file, address: address, vault: vault, session: FakeNet.session)
    }

    var isOnAtServer: Bool { server.state.withLock { $0.claude.yes != nil } }
}

extension ClaudeAccessState {
    fileprivate var groups: Set<ClaudeGroup>? {
        if case .on(let yes) = status { yes.groups } else { nil }
    }
}

@Test func thereIsNoYesWithoutAServerOrBeforeThePageWasSeen() async throws {
    let alone = try Asker(isOn: false)
    let nobody = await alone.access.look()
    #expect(nobody.status == .noServer && nobody.question == nil && alone.server.requests.isEmpty)

    let asker = try Asker()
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
    let asker = try Asker()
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
    let asker = try Asker()
    let question = try #require(await asker.access.look().question)
    // The yes arrives, and its answer doesn't.
    asker.server.set { $0.cuts = [.beforeTheAnswer] }
    let lost = await asker.access.turnOn([], question)
    #expect(lost.status == .notKnown(wasOff: nil) && lost.problem == .noConnection && asker.isOnAtServer)
    // Also after the app was closed.
    let again = LocalStateFile(beside: asker.phone.url, of: asker.phone.store, now: now)
    #expect(again.state.claudeAtServer?.sent == [])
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
