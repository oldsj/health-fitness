import Core
import Foundation
import Store
import Synchronization

/// Brings the phone and the user's own server together. What still has to go is kept by `Store`, and stays there until
/// the server has confirmed the version that is here now. So a try can be cut off anywhere, also by the end of the app,
/// and the next one sends the same again, which changes nothing that is there already.
///
/// Nothing is sent before the user pasted the phone's key and turned it on.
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
    public func turnOn(_ key: ServerKey, now: Date) throws {
        try vault.keep(key)
        try store.write(now: now) { try $0.turnOnServer(sending: sends, build: build) }
    }

    /// Forgets the key. What is here stays, and so does what is on the server.
    public func stop(now: Date) throws {
        try store.write(now: now) { try $0.turnOffServer() }
        try vault.remove()
    }

    /// Call it when the app starts. The Keychain outlives a deleted app, and the app can end between the two parts of
    /// `turnOn` or `stop`. A key that nobody turned on here goes, so that nothing is ever sent with it.
    public func forgetLeftoverKey() throws {
        if try store.read({ try $0.server() })?.isOn != true { try vault.remove() }
    }

    // MARK: Sending and receiving

    /// Sends everything that waits and takes in everything that is new there. Returns whether something here changed.
    /// What went wrong is in `ServerLink.problem`. It does nothing while another one is going on, which ends only when
    /// nothing is left.
    @concurrent public func run(
        now: @Sendable () -> Date = { .now }, in timeZone: TimeZone = .current,
        own: String? = Bundle.main.bundleIdentifier
    ) async -> Bool {
        let isAlone = isRunning.withLock { isRunning in
            defer { isRunning = true }
            return !isRunning
        }
        guard isAlone else { return false }
        defer { isRunning.withLock { $0 = false } }
        var hasChanges = false
        do {
            guard try store.read({ try $0.server() })?.isOn == true else { return false }
            let key: ServerKey
            // Before the first unlock after a restart it can't be read, which is no reason to say that it is gone.
            do {
                guard let kept = try vault.read() else { throw ServerProblem.noKey }
                key = kept
            } catch let problem as ServerProblem {
                throw problem
            } catch {
                return false
            }
            try store.write(now: now()) { try $0.prepareServer(sending: sends, build: build) }
            var storesSeen = 0
            // Far more than all records take. A server that never comes to an end must not empty the battery.
            for _ in 0..<1_000 {
                try Task.checkCancellation()
                guard let link = try store.read({ try $0.server() }), link.isOn else { return hasChanges }
                // Before the server has said whose data it has, no record goes to it. The same after it turned out to
                // be somebody else's: the next try only asks whether that was put right.
                let isKnown = link.storeID != nil && link.problem != ServerProblem.otherUser.rawValue
                var changes: [ServerChange] = []
                if isKnown {
                    try store.write(now: now()) { changes = try $0.changesForServer() }
                }
                let call = ServerCall(address: address, session: session)
                let reply = try await call.sync(changes, store: link.storeID, cursor: link.cursor, key: key)
                switch reply {
                case .storeChanged(let id, let user):
                    guard let user, link.userID == nil || link.userID == user else {
                        throw ServerProblem.otherUser
                    }
                    // Once for a phone that doesn't know its store, and once if it was switched just now.
                    storesSeen += 1
                    guard storesSeen <= 2 else { throw ServerProblem.oddAnswer }
                    try store.write(now: now()) { writer in
                        guard try writer.reader.server()?.isOn == true else { return }
                        try writer.startServerOver(store: id, user: user, sending: sends)
                    }
                case .synced(let synced):
                    let taken = try take(synced, for: changes, of: link, now: now(), in: timeZone, own: own)
                    hasChanges = hasChanges || taken.hasChanges
                    if taken.isDone { return hasChanges }
                }
            }
        } catch is CancellationError {
            // The time in the background is over. The next try goes on from here.
        } catch {
            let problem = error as? ServerProblem ?? .notSaved
            _ = try? store.write(now: now()) { try $0.setServerProblem(problem.rawValue) }
        }
        return hasChanges
    }

    /// One record with the version that it has on the server.
    private struct Copy {
        let record: Record
        let version: Int
    }

    /// Takes in an answer at once: what was saved there, what is new, and how far the phone has read. If the app ends
    /// before that, all of it comes again.
    private func take(
        _ synced: ServerCall.Synced, for sent: [ServerChange], of link: ServerLink, now: Date,
        in timeZone: TimeZone, own: String?
    ) throws -> (hasChanges: Bool, isDone: Bool) {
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
        let isFirst = !link.hasReadAll
        func merge(_ records: [Record], _ writer: Writer) throws -> Bool {
            let hasSettings = records.contains { $0.kind == .profile || $0.kind == .config }
            let here = isFirst && hasSettings ? try SaidHere(writer.reader) : nil
            let result = try writer.merge(records, from: ServerLink.peer)
            guard result.added + result.updated > 0 else { return false }
            try writer.settle(after: records, here, now: now, in: timeZone, own: own)
            return true
        }
        func save(_ stale: [(sent: ServerChange, copy: Copy)], _ new: [Copy]) throws -> (Bool, Bool) {
            var (hasChanges, isDone) = (false, true)
            try store.write(now: now) { writer in
                // The user stopped sending meanwhile, or did and began again.
                guard let server = try writer.reader.server(), server.isOn, server.storeID == link.storeID,
                    server.beganAt == link.beganAt
                else { return }
                for one in saved { try writer.serverSaved(one.record, as: one.version) }
                for one in refused { try writer.serverRefused(one.record, reason: one.reason) }
                let copies = stale.map(\.copy) + new
                hasChanges = try merge(copies.map(\.record), writer)
                for one in copies { try writer.serverHas(one.record, as: one.version) }
                for (sent, copy) in stale where sent.baseVersion == copy.version {
                    // It had seen this version, merged it, and the server still wants something else. Sending it again
                    // would never end.
                    if try writer.isWaitingForServer(sent.record) {
                        try writer.serverRefused(sent.record, reason: Self.disagrees)
                    }
                }
                try writer.serverWasRead(
                    to: synced.cursor, unreadFrom: unread.min(), backupAt: synced.backupAt,
                    hasMore: synced.hasMore)
                isDone = try !synced.hasMore && writer.changesForServer(most: 1).isEmpty
            }
            return (hasChanges, isDone)
        }
        do {
            return try save(stale, new)
        } catch is StoreError {
            // One that can't be merged must not hold up the others, or be lost: it comes again after an update.
            var hasChanges = false
            func isGood(_ copy: Copy) throws -> Bool {
                do {
                    try store.write(now: now) { hasChanges = try merge([copy.record], $0) || hasChanges }
                    return true
                } catch is StoreError {
                    return false
                }
            }
            let (goodStale, badStale) = try stale.split { try isGood($0.copy) }
            let (goodNew, badNew) = try new.split(by: isGood)
            refused += badStale.map { ($0.sent.record, Self.cannotRead) }
            unread += badNew.map(\.version)
            let done = try save(goodStale, goodNew)
            return (hasChanges || done.0, done.1)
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
