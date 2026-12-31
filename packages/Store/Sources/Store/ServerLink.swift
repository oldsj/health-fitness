import Foundation
import GRDB

/// What this phone knows of the server: whose data is there, how far this phone has read it, and what is still to
/// send. The key isn't here.
///
/// It is on this phone only: not a record, so it is in no export, no copy and no message to the watch. It is in the
/// same database as the records, so the two can't get out of step, also when an older database comes back.
public struct ServerLink: Hashable, Sendable {
    /// The user turned sending on, and didn't stop it.
    public let isOn: Bool
    /// The server that they said yes to. Another one in a later build counts as off.
    public let host: String
    /// The list of what goes there that they said yes to, see `Kind.serverList`. What only a newer one has isn't sent.
    public let list: Int
    /// Drawn anew each time they turn it on, so that what an older key was asked for never counts for the next one.
    public let turn: RecordID
    /// Whose data the server has. It stays when sending is stopped, so that a key of someone else can't bring two
    /// people's data together later. `nil` until the server has said it.
    public let userID: RecordID?
    /// The user has to say whether the data of this one is their own. Until then nothing goes there, and nothing comes
    /// from there.
    public let asksAbout: RecordID?
    /// `nil` until the server has said it.
    public let storeID: RecordID?
    /// The last version of that store that this phone has seen.
    public let cursor: Int
    /// It has been through all that the server had, once.
    public let hasReadAll: Bool
    /// Since when this phone sends to this store.
    public let beganAt: Date
    /// When the server last had everything, and this phone all that the server has.
    public let sentAllAt: Date?
    /// How many lifts there were when the server last had all of them.
    public let liftsSent: Int
    /// When the server last finished a backup of this data.
    public let backupAt: Date?
    /// What stopped the last try, by a name of the app's own.
    public let problem: String?
    /// The server has something that this version of the app can't read. An update reads it again.
    public let hasUnread: Bool
    /// How many records the server hasn't confirmed, with those it refused.
    public let waiting: Int
    /// Those that it refused, as they are now. One that was changed since is only waiting.
    public let refused: [RefusedRecord]
    /// How many more wait of a kind that the server doesn't know yet. It refused one of them, and the others would only
    /// be refused too.
    public let held: [Kind: Int]

    /// Something waits that it hasn't refused.
    public var hasNew: Bool { waiting > refused.count + held.values.reduce(0, +) }
    /// More goes there now than they said yes to.
    public var asksForMore: Bool { isOn && list < Kind.newestServerList }
}

/// A record that the server didn't take. It stays here as it is, and on the list.
public struct RefusedRecord: Hashable, Sendable {
    public let kind: Kind
    public let id: RecordID
    /// `invalid`, `too_large` or `newer_app` from the server, or a name of the app's own.
    public let reason: String

    /// The server doesn't know the kind yet, or not in this format.
    static let unknownThere = "newer_app"
}

/// A record on its way to the server, with the version of it that this phone last saw there.
public struct ServerChange: Hashable, Sendable {
    public let record: Record
    public let baseVersion: Int
    /// As it goes out.
    public let text: String
}

extension ServerLink {
    /// The server's name on the list of what still has to be sent. It is the same whatever store the data is in.
    public static let peer = RecordID.made(from: "server")

    static let tables = """
        CREATE TABLE server (
            one INTEGER PRIMARY KEY CHECK (one = 1), is_on INTEGER NOT NULL, host TEXT NOT NULL, turn TEXT NOT NULL,
            user_id TEXT, asks_about TEXT, store_id TEXT, cursor INTEGER NOT NULL, has_read_all INTEGER NOT NULL,
            began_at TEXT NOT NULL, sent_all_at TEXT, lifts_sent INTEGER NOT NULL, backup_at TEXT, problem TEXT,
            app_build TEXT NOT NULL, unread_from INTEGER
        ) STRICT;
        CREATE TABLE server_version (
            kind TEXT NOT NULL, id TEXT NOT NULL, version INTEGER NOT NULL, came_from_there INTEGER NOT NULL,
            PRIMARY KEY (kind, id)
        ) STRICT, WITHOUT ROWID;
        CREATE TABLE server_refused (
            kind TEXT NOT NULL, id TEXT NOT NULL, hash TEXT NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL,
            PRIMARY KEY (kind, id)
        ) STRICT, WITHOUT ROWID;
        """

    /// Version 9. Whoever turned it on before that said yes to the first list.
    static let listColumn = "ALTER TABLE server ADD COLUMN list INTEGER NOT NULL DEFAULT 1"
}

extension Reader {
    /// `nil` if sending was never turned on.
    public func server() throws -> ServerLink? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM server") else { return nil }
        func date(_ name: String) -> Date? { (row[name] as String?).flatMap(Moment.init)?.date }
        guard let beganAt = date("began_at"), let turn = RecordID(row["turn"]) else {
            throw StoreError.damaged("server")
        }
        let rows = try Row.fetchAll(db, sql: "SELECT * FROM server_refused ORDER BY kind, id")
        let refused = try rows.compactMap { row -> RefusedRecord? in
            guard let kind = Kind(rawValue: row["kind"]), let id = RecordID(row["id"]),
                try record(kind, id)?.version == row["hash"]
            else { return nil }
            return RefusedRecord(kind: kind, id: id, reason: row["reason"])
        }
        let unknown = Set(
            rows.filter { $0["reason"] == RefusedRecord.unknownThere }.map { $0["kind"] as String })
        let held = try unknown.compactMap(Kind.init).map { kind in
            (kind, try waiting(kind) - refused.count { $0.kind == kind })
        }
        return ServerLink(
            isOn: row["is_on"], host: row["host"], list: row["list"], turn: turn,
            userID: (row["user_id"] as String?).flatMap(RecordID.init),
            asksAbout: (row["asks_about"] as String?).flatMap(RecordID.init),
            storeID: (row["store_id"] as String?).flatMap(RecordID.init), cursor: row["cursor"],
            hasReadAll: row["has_read_all"], beganAt: beganAt, sentAllAt: date("sent_all_at"),
            liftsSent: row["lifts_sent"],
            backupAt: date("backup_at"), problem: row["problem"], hasUnread: row["unread_from"] != nil,
            waiting: try waiting(), refused: refused,
            held: Dictionary(uniqueKeysWithValues: held).filter { $0.value > 0 })
    }

    /// Whether sending is still on as it was when `link` was read. The user can have stopped it since, and begun again
    /// with the key of somebody else.
    public func isCurrent(_ link: ServerLink) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM server WHERE is_on AND turn = ? AND store_id IS ?)",
            arguments: [link.turn.text, link.storeID?.text])!
    }

    /// Whether anything was ever logged in a lift here.
    public func hasLiftEvents() throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM lift_event)")!
    }

    public func hasLiftEvent(among ids: [RecordID]) throws -> Bool {
        try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS (SELECT 1 FROM json_each(?) t JOIN lift_event e ON e.id = t.value)",
            arguments: [ids.map(\.text).json.text])!
    }

    /// The lifts that came from the server while this phone hasn't been through all that it has, so the rest of their
    /// sets can still come. One with something that was here before isn't among them, whoever logged it.
    ///
    /// For a day at most, because the server can stay away for longer.
    public func liftsStillComing(now: Date) throws -> Set<RecordID> {
        let ids = try String.fetchAll(
            db,
            sql: """
                SELECT e.session_id FROM server s JOIN lift_event e
                LEFT JOIN server_version v ON v.kind = 'lift_event' AND v.id = e.id
                WHERE s.is_on AND NOT s.has_read_all AND s.began_at BETWEEN ? AND ?
                GROUP BY e.session_id HAVING MIN(COALESCE(v.came_from_there, 0))
                """, arguments: [Moment(now.addingTimeInterval(-86_400)).text, Moment(now).text])
        return Set(ids.compactMap(RecordID.init))
    }

    fileprivate func waiting(_ kind: Kind? = nil) throws -> Int {
        try Int.fetchOne(
            db, sql: "SELECT COUNT(*) FROM unsent WHERE peer_id = ? AND kind = COALESCE(?, kind)",
            arguments: [ServerLink.peer.text, kind?.rawValue])!
    }
}

extension Writer {
    /// How long a record that the server refused waits. This phone can't see that the server was updated, so it
    /// asks once a day. An update of the app doesn't wait.
    static let refusedWait = 86_400.0
    /// The most that the server takes in one body.
    static let mostBodyBytes = 1_048_576

    // MARK: On and off

    /// The user turned sending on, on the page with the newest list. Everything of these kinds waits to be sent now, and
    /// nothing is known of a store yet.
    ///
    /// - Parameters:
    ///   - host: Of the server. Another one has other users, so what was known of the last one's says nothing.
    ///   - build: Of the app. Another one may read or send what this one can't.
    public func turnOnServer(at host: String, sending kinds: Set<Kind>, build: String) throws {
        // The watch has no key, and goes through the phone.
        guard role == .phone else { throw StoreError.refused("server") }
        let last = try reader.server()
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO server
                (one, is_on, host, turn, user_id, cursor, has_read_all, began_at, lifts_sent, app_build, list)
                VALUES (1, 1, ?, ?, ?, 0, 0, ?, 0, ?, ?)
                """,
            arguments: [
                host, RecordID.new().text, last?.host == host ? last?.userID?.text : nil, now.text, build,
                Kind.newestServerList,
            ])
        try forgetServerVersions()
        try connect(to: ServerLink.peer, sending: agreed(kinds))
    }

    /// The user said yes to the newest list, while it was on with a shorter one.
    public func agreeToServerList(sending kinds: Set<Kind>) throws {
        try db.execute(sql: "UPDATE server SET list = ? WHERE is_on", arguments: [Kind.newestServerList])
        try listNewKinds(kinds)
    }

    /// Of these kinds, those that the user said yes to.
    private func agreed(_ kinds: Set<Kind>) throws -> Set<Kind> {
        let list = try Int.fetchOne(db, sql: "SELECT list FROM server WHERE is_on") ?? 0
        return kinds.filter { $0.serverList.map { $0 <= list } ?? false }
    }

    /// What goes there for the first time waits to be sent now. The rest is on its way already.
    private func listNewKinds(_ kinds: Set<Kind>) throws {
        let takes = try String.fetchOne(
            db, sql: "SELECT takes FROM peer WHERE id = ?", arguments: [ServerLink.peer.text])
        let old = Set((takes ?? "").split(separator: " ").compactMap { Kind(rawValue: String($0)) })
        let kinds = try agreed(kinds)
        if takes == nil || old != kinds {
            try connect(to: ServerLink.peer, sending: kinds, listing: kinds.subtracting(old))
        }
    }

    /// The user stopped sending. What is here stays, and so does what is there.
    public func turnOffServer() throws {
        try disconnect(from: ServerLink.peer)
        try forgetServerVersions()
        try db.execute(
            sql: """
                UPDATE server SET is_on = 0, asks_about = NULL, store_id = NULL, cursor = 0, has_read_all = 0,
                sent_all_at = NULL, lifts_sent = 0, backup_at = NULL, problem = NULL, unread_from = NULL
                """)
    }

    private func forgetServerVersions() throws {
        try db.execute(sql: "DELETE FROM server_version; DELETE FROM server_refused")
    }

    /// Call it before each try. After an update of the app, what it sends for the first time goes on the list, and
    /// what the last version couldn't read or send gets another chance.
    public func prepareServer(sending kinds: Set<Kind>, build: String) throws {
        try listNewKinds(kinds)
        guard try String.fetchOne(db, sql: "SELECT app_build FROM server") != build else { return }
        try db.execute(sql: "DELETE FROM server_refused")
        try db.execute(
            sql: """
                UPDATE server SET app_build = ?, cursor = MIN(cursor, COALESCE(unread_from - 1, cursor)),
                unread_from = NULL
                """, arguments: [build])
    }

    /// The server has this data in a store that the phone doesn't know, such as after a restore. Everything goes on
    /// the list again, because that store may lack any of it, and what it has comes from its start.
    public func startServerOver(store: RecordID, user: RecordID, sending kinds: Set<Kind>) throws {
        try forgetServerVersions()
        try db.execute(
            sql: """
                UPDATE server SET user_id = ?, store_id = ?, cursor = 0, has_read_all = 0, began_at = ?,
                sent_all_at = NULL, lifts_sent = 0, backup_at = NULL, problem = NULL, unread_from = NULL
                """, arguments: [user.text, store.text, now.text])
        try connect(to: ServerLink.peer, sending: agreed(kinds))
    }

    /// The data there can be somebody else's, so the user is asked before anything else happens.
    public func askAboutServer(of user: RecordID) throws {
        try db.execute(sql: "UPDATE server SET asks_about = ?, problem = NULL", arguments: [user.text])
    }

    /// The user said that the data of `user`, whom they were asked about, is their own.
    public func serverIsOwn(of user: RecordID) throws {
        try db.execute(
            sql: "UPDATE server SET user_id = asks_about, asks_about = NULL WHERE is_on AND asks_about = ?",
            arguments: [user.text])
    }

    /// Not once the user has stopped the sending that it went wrong with.
    public func setServerProblem(_ problem: String, of link: ServerLink) throws {
        try db.execute(
            sql: "UPDATE server SET problem = ? WHERE is_on AND turn = ?",
            arguments: [problem, link.turn.text])
    }

    // MARK: Sending

    /// The next records for the server, in the order they were saved, so that a stop sign goes before the pick that
    /// knows it. The readings come last: years of them must not hold up what somebody just said or lifted. Those that
    /// it refused a short while ago are left out, unless they have changed since.
    public func changesForServer(most: Int = 500, mostBytes: Int = 4_000_000) throws -> [ServerChange] {
        var (changes, tooLarge): ([ServerChange], [Record]) = ([], [])
        var bytes = 0
        let held = try kindsHeld()
        for isReading in [false, true] {
            // By number and not by the index, so that only as many rows are read as go out.
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT u.kind, u.id, v.version, r.hash, r.at FROM unsent u NOT INDEXED
                    LEFT JOIN server_version v ON v.kind = u.kind AND v.id = u.id
                    LEFT JOIN server_refused r ON r.kind = u.kind AND r.id = u.id
                    WHERE u.peer_id = ? AND (u.kind = ?) = ? ORDER BY u.number
                    """, arguments: [ServerLink.peer.text, Kind.healthDay.rawValue, isReading])
            while changes.count < most, let row = try rows.next() {
                guard let kind = Kind(rawValue: row["kind"]), !held.contains(kind),
                    let id = RecordID(row["id"]), let record = try reader.record(kind, id)
                else { continue }
                if let hash = row["hash"] as String?, hash == record.version, isFresh(row["at"]) { continue }
                // The server would say the same, but only to a request that it takes at all.
                if let body = record.body?.text, body.utf8.count > Self.mostBodyBytes {
                    tooLarge.append(record)
                    continue
                }
                let text = record.json.text
                // What is around it takes some too.
                bytes += text.utf8.count + 64
                guard bytes <= mostBytes || changes.isEmpty else { break }
                changes.append(ServerChange(record: record, baseVersion: row["version"] ?? 0, text: text))
            }
            if bytes > mostBytes { break }
        }
        for record in tooLarge { try serverRefused(record, reason: "too_large") }
        return changes
    }

    /// Whether the server refused it so short a while ago that it would only do so again.
    private func isFresh(_ time: String) -> Bool {
        guard let at = Moment(time)?.date, at <= now.date else { return false }
        return now.date.timeIntervalSince(at) < Self.refusedWait
    }

    /// The kinds that the server didn't know a short while ago. Nothing of them is sent meanwhile.
    private func kindsHeld() throws -> Set<Kind> {
        let rows = try Row.fetchAll(
            db, sql: "SELECT kind, at FROM server_refused WHERE reason = ?",
            arguments: [RefusedRecord.unknownThere])
        return Set(rows.filter { isFresh($0["at"]) }.compactMap { Kind(rawValue: $0["kind"]) })
    }

    /// The server has exactly this version of the record. It is done only if nothing changed here meanwhile.
    public func serverSaved(_ record: Record, as version: Int) throws {
        try serverHas(record, as: version, cameFromThere: false)
        try confirm([Receipt(for: record)], from: ServerLink.peer)
    }

    /// This phone has seen what the server has of the record. Never for one that wasn't merged: the next change would go
    /// over something that nobody here has seen.
    ///
    /// - Parameter cameFromThere: This phone didn't have it in any version. That stays, whatever is seen of it later.
    private func serverHas(_ record: Record, as version: Int, cameFromThere: Bool) throws {
        try db.cachedStatement(
            sql: """
                INSERT INTO server_version VALUES (?, ?, ?, ?)
                ON CONFLICT DO UPDATE SET version = MAX(version, excluded.version)
                """
        ).execute(arguments: [record.kind.rawValue, record.id.text, version, cameFromThere])
    }

    /// The record stays here and on the list.
    ///
    /// Of a kind that the server doesn't know, one stands for all. An older server would otherwise be sent years of
    /// readings, only to refuse each.
    public func serverRefused(_ record: Record, reason: String) throws {
        if reason == RefusedRecord.unknownThere {
            if try kindsHeld().contains(record.kind) { return }
            try db.execute(
                sql: "DELETE FROM server_refused WHERE kind = ? AND reason = ?",
                arguments: [record.kind.rawValue, reason])
        }
        try db.execute(
            sql: "INSERT OR REPLACE INTO server_refused VALUES (?, ?, ?, ?, ?)",
            arguments: [record.kind.rawValue, record.id.text, record.version, reason, now.text])
    }

    /// Whether this version of the record is still on the list.
    public func isWaitingForServer(_ record: Record) throws -> Bool {
        let isListed = try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM unsent WHERE peer_id = ? AND kind = ? AND id = ?)",
            arguments: [ServerLink.peer.text, record.kind.rawValue, record.id.text])!
        return try isListed && reader.record(record.kind, record.id)?.version == record.version
    }

    // MARK: Receiving

    /// Takes in what the server has, each with its version there.
    public func mergeFromServer(_ copies: [(record: Record, version: Int)]) throws -> MergeResult {
        let isHere = try copies.map { try reader.record($0.record.kind, $0.record.id) != nil }
        let result = try merge(copies.map(\.record), from: ServerLink.peer)
        for (one, isHere) in zip(copies, isHere) {
            try serverHas(one.record, as: one.version, cameFromThere: !isHere)
        }
        return result
    }

    /// Everything up to `cursor` is here now, but for what this version of the app can't read. The oldest version of
    /// that is kept, so that an update goes back to it.
    ///
    /// - Parameter hasMore: The server has more than what it gave.
    public func serverWasRead(to cursor: Int, unreadFrom: Int?, backupAt: Moment?, hasMore: Bool) throws {
        try db.execute(
            sql: """
                UPDATE server SET cursor = :cursor, backup_at = :backup, problem = NULL,
                unread_from = MIN(COALESCE(unread_from, :unread), COALESCE(:unread, unread_from))
                """, arguments: ["cursor": cursor, "backup": backupAt?.text, "unread": unreadFrom])
        // One that was merged, or that the server has after all.
        try db.execute(
            sql: """
                DELETE FROM server_refused WHERE NOT EXISTS (SELECT 1 FROM unsent u
                WHERE u.peer_id = ? AND u.kind = server_refused.kind AND u.id = server_refused.id)
                """, arguments: [ServerLink.peer.text])
        guard !hasMore else { return }
        try db.execute(sql: "UPDATE server SET has_read_all = 1")
        if try reader.waiting(.liftEvent) == 0 {
            try db.execute(sql: "UPDATE server SET lifts_sent = ?", arguments: [try reader.liftCount()])
        }
        if try reader.waiting() == 0 {
            try db.execute(sql: "UPDATE server SET sent_all_at = ?", arguments: [now.text])
        }
    }
}
