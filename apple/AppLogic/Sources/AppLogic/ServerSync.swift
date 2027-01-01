import Core
import Foundation
import Store
import Synchronization

/// Brings the phone and the user's own server together. What still has to go is kept by `Store`, and stays there until
/// the server has confirmed the version that is here now. So a try can be cut off anywhere, also by the end of the app,
/// and the next one sends the same again, which changes nothing that is there already.
///
/// Nothing is sent before the user pasted the phone's key and turned it on, and then only what was on the list that they
/// said yes to. `Store` keeps which one that was. What comes from there isn't sending, so it is taken in either way.
public final class ServerSync: Sendable {
    let store: Store
    private let address: ServerAddress
    private let vault: any KeyVault
    private let session: URLSession
    private let sends: Set<Kind>
    /// Of the app, see `Writer.prepareServer`.
    private let build: String
    private let isRunning = Mutex(false)

    public convenience init(
        _ store: Store, address: ServerAddress, vault: any KeyVault, build: String
    ) {
        self.init(
            store, address: address, vault: vault, build: build, session: ServerCall.session(),
            sends: Set(Kind.allCases.filter(\.goesToServer)))
    }

    /// Another session or other kinds are only for tests.
    init(
        _ store: Store, address: ServerAddress, vault: any KeyVault, build: String, session: URLSession,
        sends: Set<Kind>
    ) {
        (self.store, self.address, self.vault, self.build) = (store, address, vault, build)
        (self.session, self.sends) = (session, sends)
    }

    // MARK: On and off

    /// The user pasted the key and tapped the button that says what goes where.
    ///
    /// It is off while the keys change, so that a try that is going on never takes the new key for the old one.
    public func turnOn(_ key: ServerKey, now: Date) throws {
        try store.write(now: now) { try $0.turnOffServer() }
        try vault.keep(key)
        try store.write(now: now) { try $0.turnOnServer(at: address.host, sending: sends, build: build) }
    }

    /// The user said yes to the list as it is now, while it was on with a shorter one.
    public func agree(now: Date) throws {
        try store.write(now: now) { try $0.agreeToServerList(sending: sends) }
    }

    /// Nothing is sent from here on, and the key is forgotten. What is here stays, and so does what is on the server.
    ///
    /// With a `file` the key stays a little longer, for nothing but turning Claude off there. So call
    /// `ClaudeAccess.finishTurningOff` right after this. It comes second, because nobody should have to wait for an answer
    /// before sending stops, and the app can end before there is one.
    ///
    /// - Parameter file: Keeps that Claude has to go off. Only for an app that does it, or the key would stay.
    public func stop(_ file: LocalStateFile? = nil, now: Date) throws {
        let link = try store.read { try $0.server() }
        try store.write(now: now) { try $0.turnOffServer() }
        // Whatever this phone last knew: another one can have turned it on since. Not before the server has said whose
        // data it has, because then the key can be somebody else's.
        if let file, let link, link.isOn, link.host == address.host, link.storeID != nil,
            link.asksAbout == nil, link.problem != ServerProblem.otherUser.rawValue,
            let key = try? vault.read()
        {
            try? file.update { $0.claudeHasToGoOff(at: link, key) }
        }
        try forgetKey(file)
    }

    private func forgetKey(_ file: LocalStateFile?) throws {
        if let file, let link = try store.read({ try $0.server() }), link.host == address.host,
            let claude = file.state.claude(at: link), claude.mayBeOn, let key = try vault.read(),
            key.mark == claude.key
        {
            return
        }
        try vault.remove()
    }

    /// The user said that the data they were asked about is their own.
    public func isOwn(_ user: RecordID, now: Date) throws {
        try store.write(now: now) { try $0.serverIsOwn(of: user) }
    }

    /// Call it when the app starts. The Keychain outlives a deleted app, and the app can end between the parts of
    /// `turnOn` or `stop`. A key that nobody turned on here goes, so that nothing is ever sent with it. So does one for
    /// another address than this build has: the user hasn't said yes to this one. The one that still has to turn Claude
    /// off stays, see `stop`.
    public func forgetLeftoverKey(_ file: LocalStateFile? = nil, now: Date) throws {
        guard let link = try store.read({ try $0.server() }), link.isOn else { return try forgetKey(file) }
        if link.host != address.host { try stop(now: now) }
    }

    // MARK: Sending and receiving

    /// Sends everything that waits and takes in everything that is new there. Returns whether something here changed.
    /// What went wrong is in `ServerLink.problem`. It does nothing while another one is going on, or while the user
    /// hasn't said whose data it is. It ends when nothing is left that may go today, and when the user stops sending, also
    /// if they begin again with another key.
    ///
    /// Everything but the readings comes first, whenever there is more than one answer holds: a new phone must hear of a
    /// sore spot before it gets years of steps.
    ///
    /// - Parameter onNews: Called after each answer that brought something else than readings, so that a stop counts at
    ///   once. What it was called for isn't in the result any more.
    @concurrent public func run(
        now: @Sendable () -> Date = { .now }, in timeZone: TimeZone = .current,
        own: String? = Bundle.main.bundleIdentifier, onNews: (@Sendable () async -> Void)? = nil
    ) async -> Bool {
        let isAlone = isRunning.withLock { isRunning in
            defer { isRunning = true }
            return !isRunning
        }
        guard isAlone else { return false }
        defer { isRunning.withLock { $0 = false } }
        guard let first = try? store.read({ try $0.server() }), first.isOn, first.host == address.host,
            first.asksAbout == nil
        else { return false }
        var hasChanges = false
        do {
            try write(first, now: now()) { try $0.prepareServer(sending: sends, build: build) }
            var storesSeen = 0
            // Whether the rest has to come before more readings.
            var (isLong, hasLookedAhead) = (false, false)
            // Far more than all records take. A server that never comes to an end must not empty the battery.
            for _ in 0..<Self.mostRequests {
                guard let link = try store.read({ try $0.server() }), link.isOn, link.turn == first.turn
                else { return hasChanges }
                // Before the server has said whose data it has, no record goes to it. The same after it turned out to
                // be somebody else's: the next try only asks whether that was put right.
                let isKnown = link.storeID != nil && link.problem != ServerProblem.otherUser.rawValue
                let isWithoutReadings = isLong || !link.hasReadOthers
                let (reply, changes) = try await ask(
                    link, store: link.storeID,
                    cursor: isWithoutReadings ? max(link.cursor, link.othersCursor) : link.cursor,
                    isWithoutReadings: isWithoutReadings, isSending: isKnown, now: now())
                switch reply {
                case .storeChanged(let id, let user):
                    guard let user, link.userID == nil || link.userID == user else {
                        throw ServerProblem.otherUser
                    }
                    // Once for a phone that doesn't know its store, and once if it was switched just now.
                    storesSeen += 1
                    guard storesSeen <= 2 else { throw ServerProblem.oddAnswer }
                    let start = try await look(into: id, from: 0, link, now: now())
                    var isOwn = link.userID == user
                    if !isOwn { isOwn = try await canBeOwn(start, of: id, link, now: now) }
                    let time = now()
                    guard let today = LocalMoment(time, in: timeZone)?.day else {
                        throw ServerProblem.notSaved
                    }
                    try write(link, now: time) { writer in
                        guard isOwn else { return try writer.askAboutServer(of: user) }
                        try writer.startServerOver(
                            store: id, user: user, isEmpty: start.cursor == 0, today: Day(today),
                            serverTime: start.saidAt, sending: sends)
                    }
                    guard isOwn else { return hasChanges }
                    isLong = true
                    // The screens say what is still missing, and on a new phone offer no run before it is here.
                    if try store.read({ try $0.server()?.isGettingRest }) == true { await onNews?() }
                case .synced(let synced):
                    let taken = try take(
                        synced, for: changes, of: link, isWithoutReadings: isWithoutReadings, now: now(),
                        in: timeZone, own: own)
                    if taken.isDone { return hasChanges || taken.hasNews || taken.hasReadings }
                    hasChanges = hasChanges || taken.hasReadings || taken.hasNews && onNews == nil
                    if taken.hasNews { await onNews?() }
                    // Once in a try is enough: what comes in meanwhile isn't much.
                    if !isWithoutReadings {
                        isLong = synced.hasMore && !hasLookedAhead
                    } else if !synced.hasMore {
                        (isLong, hasLookedAhead) = (false, true)
                    }
                }
            }
        } catch is CancellationError {
            // The time in the background is over, or the user stopped sending. The next try goes on from here.
        } catch {
            let problem = error as? ServerProblem ?? .notSaved
            _ = try? store.write(now: now()) { try $0.setServerProblem(problem.rawValue, of: first) }
        }
        return hasChanges
    }

    private static let mostRequests = 1_000

    /// Changes something here, but only while sending is on as it was when `link` was read. An answer can come long
    /// after the user stopped sending, and after they began again with another key.
    private func write(_ link: ServerLink, now: Date, _ change: (Writer) throws -> Void) throws {
        try store.write(now: now) { writer in
            guard try writer.reader.isCurrent(link) else { throw CancellationError() }
            try change(writer)
        }
    }

    /// One request, with what waits if `isSending`. The key is read after `link`, and `link` is looked at once more after
    /// that, so the key is always the one that `link` was turned on with.
    private func ask(
        _ link: ServerLink, store id: RecordID?, cursor: Int, isWithoutReadings: Bool, isSending: Bool,
        now: Date
    ) async throws -> (reply: ServerCall.Reply, sent: [ServerChange]) {
        try Task.checkCancellation()
        let kept: ServerKey?
        // Before the first unlock after a restart it can't be read, which is no reason to say that it is gone.
        do { kept = try vault.read() } catch { throw CancellationError() }
        var changes: [ServerChange] = []
        try write(link, now: now) { if isSending { changes = try $0.changesForServer() } }
        guard let kept else { throw ServerProblem.noKey }
        let call = ServerCall(address: address, session: session)
        let reply = try await call.sync(
            changes, store: id, cursor: cursor, isWithoutReadings: isWithoutReadings, key: kept)
        return (reply, changes)
    }

    /// A part of a store that nothing is taken from or sent to yet, without the readings.
    private func look(into id: RecordID, from cursor: Int, _ link: ServerLink, now: Date) async throws
        -> ServerCall.Synced
    {
        let reply = try await ask(
            link, store: id, cursor: cursor, isWithoutReadings: true, isSending: false, now: now
        ).reply
        // It was switched just now. The next try begins again.
        guard case .synced(let page) = reply else { throw ServerProblem.notNow }
        return page
    }

    /// Looks through a store before anything is taken from it or sent there. A phone that knows no user yet can have the
    /// key of somebody else, and what was brought together once can't be taken apart.
    ///
    /// Each entry of a lift has an ID that was drawn on one device, and each workout one from Apple Health. So one that is
    /// here and there says that it is the same person. If this phone has anything of a person (`Reader.hasOwnData`), the
    /// server has anything at all, and they share none, only the user can tell.
    private func canBeOwn(
        _ start: ServerCall.Synced, of id: RecordID, _ link: ServerLink, now: @Sendable () -> Date
    ) async throws -> Bool {
        guard try store.read({ try $0.hasOwnData() }) else { return true }
        var page = start
        for _ in 0..<Self.mostRequests {
            for kind in [Kind.liftEvent, .workout] {
                let ids = page.changes.compactMap { Self.id(of: kind, $0.record) }
                if try store.read({ try $0.hasAny(of: kind, among: ids) }) { return true }
            }
            // Also if all that it has are readings.
            guard page.hasMore else { return page.cursor == 0 }
            page = try await look(into: id, from: page.cursor, link, now: now())
        }
        throw ServerProblem.oddAnswer
    }

    /// The ID of a record of this kind, also of one that only a newer version of the app can read.
    private static func id(of kind: Kind, _ json: JSON) -> RecordID? {
        guard case .object(let fields) = json, fields["kind"] == .string(kind.rawValue) else { return nil }
        return fields["id"].flatMap(RecordID.init(json:))
    }

    /// One record with the version that it has on the server.
    private typealias Copy = (record: Record, version: Int)

    /// What an answer changed here.
    private struct Taken {
        /// Something that isn't a reading.
        var hasNews = false
        var hasReadings = false
        /// Nothing is left, there or here, that may go today.
        var isDone = false
    }

    /// Takes in an answer at once: what was saved there, what is new, and how far the phone has read. If the app ends
    /// before that, all of it comes again.
    private func take(
        _ synced: ServerCall.Synced, for sent: [ServerChange], of link: ServerLink, isWithoutReadings: Bool,
        now: Date, in timeZone: TimeZone, own: String?
    ) throws -> Taken {
        var (saved, refused): ([Copy], [(record: Record, reason: String)]) = ([], [])
        var stale: [(sent: ServerChange, copy: Copy)] = []
        for (change, result) in zip(sent, synced.results) {
            switch result {
            case .saved(let version): saved.append(Copy(record: change.record, version: version))
            case .refused(let reason): refused.append((change.record, reason))
            // It goes again, as if it hadn't been sent. The phone hasn't seen what is there.
            case .staleWithoutCopy: break
            case .stale(let version, let json):
                // A newer version of the app wrote it, so this one can't tell what is in it.
                guard let copy = read(json) else {
                    refused.append((change.record, Self.cannotRead))
                    continue
                }
                guard copy.kind == change.record.kind, copy.id == change.record.id else {
                    throw ServerProblem.oddAnswer
                }
                stale.append((change, Copy(record: copy, version: version)))
            }
        }
        var new: [Copy] = []
        var unread: [Int] = []
        for (version, json) in synced.changes {
            if let record = read(json) {
                new.append(Copy(record: record, version: version))
            } else {
                unread.append(version)
            }
        }

        // Settings of the user's own come before what the server has, but only the first time: on a new phone.
        let isFirst = !link.hasReadOthers
        var taken = Taken()
        func merge(_ copies: [Copy], _ writer: Writer) throws -> Taken {
            let records = copies.map(\.record)
            let hasSettings = records.contains { $0.kind == .profile || $0.kind == .config }
            let here = isFirst && hasSettings ? try SaidHere(writer.reader) : nil
            let result = try writer.mergeFromServer(copies)
            guard result.added + result.updated > 0 else { return Taken() }
            try writer.settle(after: records, here, now: now, in: timeZone, own: own)
            let isNews = records.contains { $0.kind != .healthDay }
            return Taken(hasNews: isNews, hasReadings: !isNews)
        }
        func add(_ more: Taken) {
            taken.hasNews = taken.hasNews || more.hasNews
            taken.hasReadings = taken.hasReadings || more.hasReadings
        }
        func save(_ stale: [(sent: ServerChange, copy: Copy)], _ new: [Copy]) throws -> Taken {
            var (news, isDone) = (Taken(), false)
            try write(link, now: now) { writer in
                for one in saved { try writer.serverSaved(one.record, as: one.version) }
                for one in refused { try writer.serverRefused(one.record, reason: one.reason) }
                news = try merge(stale.map(\.copy) + new, writer)
                for (sent, copy) in stale where sent.baseVersion == copy.version {
                    // It had seen this version, merged it, and the server still wants something else. Sending it again
                    // would never end.
                    if try writer.isWaitingForServer(sent.record) {
                        try writer.serverRefused(sent.record, reason: Self.disagrees)
                    }
                }
                try writer.serverWasRead(
                    to: synced.cursor, isWithoutReadings: isWithoutReadings, unreadFrom: unread.min(),
                    backupAt: synced.backupAt, hasMore: synced.hasMore)
                isDone = try !isWithoutReadings && !synced.hasMore && writer.changesForServer(most: 1).isEmpty
            }
            add(news)
            // The screens said that something is missing.
            if isWithoutReadings, !link.hasReadOthers, !synced.hasMore { taken.hasNews = true }
            taken.isDone = isDone
            return taken
        }
        do {
            return try save(stale, new)
        } catch is StoreError {
            // One that can't be merged must not hold up the others, or be lost: it comes again after an update.
            func isGood(_ copy: Copy) throws -> Bool {
                do {
                    var news = Taken()
                    try write(link, now: now) { news = try merge([copy], $0) }
                    add(news)
                    return true
                } catch is StoreError {
                    return false
                }
            }
            let (goodStale, badStale) = try stale.split { try isGood($0.copy) }
            let (goodNew, badNew) = try new.split(by: isGood)
            refused += badStale.map { ($0.sent.record, Self.cannotRead) }
            unread += badNew.map(\.version)
            return try save(goodStale, goodNew)
        }
    }

    /// The server has a version that this app can't read or bring together with its own.
    public static let cannotRead = "app_too_old"
    /// The two merge it in different ways, which is a mistake in one of them.
    static let disagrees = "disagrees"

    /// `nil` for one that this version of the app can't read, and for one that has no business on a server.
    private func read(_ json: JSON) -> Record? {
        (try? Record(json: json)).flatMap { sends.contains($0.kind) ? $0 : nil }
    }
}

extension Array {
    fileprivate func split(by isGood: (Element) throws -> Bool) rethrows -> (good: [Element], bad: [Element])
    {
        var (good, bad): ([Element], [Element]) = ([], [])
        for one in self { if try isGood(one) { good.append(one) } else { bad.append(one) } }
        return (good, bad)
    }
}
