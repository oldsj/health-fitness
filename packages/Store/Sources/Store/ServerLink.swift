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
    /// Whose data the server has. It stays when sending is stopped, so that a key of someone else can't bring two
    /// people's data together later. `nil` until the server has said it.
    public let userID: RecordID?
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

    /// Something waits that it hasn't refused.
    public var hasNew: Bool { waiting > refused.count }
}

/// A record that the server didn't take. It stays here as it is, and on the list.
public struct RefusedRecord: Hashable, Sendable {
    public let kind: Kind
    public let id: RecordID
    /// `invalid`, `too_large` or `newer_app` from the server, or a name of the app's own.
    public let reason: String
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
            one INTEGER PRIMARY KEY CHECK (one = 1), is_on INTEGER NOT NULL, user_id TEXT, store_id TEXT,
            cursor INTEGER NOT NULL, has_read_all INTEGER NOT NULL, began_at TEXT NOT NULL, sent_all_at TEXT, lifts_sent INTEGER NOT NULL,
            backup_at TEXT, problem TEXT, app_build TEXT NOT NULL, unread_from INTEGER
        ) STRICT;
        CREATE TABLE server_version (
            kind TEXT NOT NULL, id TEXT NOT NULL, version INTEGER NOT NULL, PRIMARY KEY (kind, id)
        ) STRICT, WITHOUT ROWID;
        CREATE TABLE server_refused (
            kind TEXT NOT NULL, id TEXT NOT NULL, hash TEXT NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL,
            PRIMARY KEY (kind, id)
        ) STRICT, WITHOUT ROWID;
        """
}

extension Reader {
    /// `nil` if sending was never turned on.
    public func server() throws -> ServerLink? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM server") else { return nil }
        func date(_ name: String) -> Date? { (row[name] as String?).flatMap(Moment.init)?.date }
        guard let beganAt = date("began_at") else { throw StoreError.damaged("server") }
        let refused = try Row.fetchAll(db, sql: "SELECT * FROM server_refused ORDER BY kind, id")
        return ServerLink(
            isOn: row["is_on"], userID: (row["user_id"] as String?).flatMap(RecordID.init),
            storeID: (row["store_id"] as String?).flatMap(RecordID.init), cursor: row["cursor"],
            hasReadAll: row["has_read_all"], beganAt: beganAt, sentAllAt: date("sent_all_at"),
            liftsSent: row["lifts_sent"],
            backupAt: date("backup_at"), problem: row["problem"], hasUnread: row["unread_from"] != nil,
            waiting: try waiting(),
            refused: try refused.compactMap { row in
                guard let kind = Kind(rawValue: row["kind"]), let id = RecordID(row["id"]),
                    try record(kind, id)?.version == row["hash"]
                else { return nil }
                return RefusedRecord(kind: kind, id: id, reason: row["reason"])
            })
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

    /// The user turned sending on. Everything of these kinds goes on the list, and nothing is known of a store yet.
    ///
    /// - Parameter build: Of the app. Another one may read or send what this one can't.
    public func turnOnServer(sending kinds: Set<Kind>, build: String) throws {
        // The watch has no key, and goes through the phone.
        guard role == .phone else { throw StoreError.refused("server") }
        let user = try reader.server()?.userID
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO server
                (one, is_on, user_id, cursor, has_read_all, began_at, lifts_sent, app_build)
                VALUES (1, 1, ?, 0, 0, ?, 0, ?)
                """, arguments: [user?.text, now.text, build])
        try forgetServerVersions()
        try connect(to: ServerLink.peer, sending: kinds)
    }

    /// The user stopped sending. What is here stays, and so does what is there.
    public func turnOffServer() throws {
        try disconnect(from: ServerLink.peer)
        try forgetServerVersions()
        try db.execute(
            sql: """
                UPDATE server SET is_on = 0, store_id = NULL, cursor = 0, has_read_all = 0, sent_all_at = NULL,
                lifts_sent = 0, backup_at = NULL, problem = NULL, unread_from = NULL
                """)
    }

    private func forgetServerVersions() throws {
        try db.execute(sql: "DELETE FROM server_version; DELETE FROM server_refused")
    }

    /// Call it before each try. After an update of the app, what it sends for the first time goes on the list, and
    /// what the last version couldn't read or send gets another chance.
    public func prepareServer(sending kinds: Set<Kind>, build: String) throws {
        let takes = try String.fetchOne(
            db, sql: "SELECT takes FROM peer WHERE id = ?", arguments: [ServerLink.peer.text])
        if takes.map({ Set($0.split(separator: " ").map(String.init)) }) != Set(kinds.map(\.rawValue)) {
            try connect(to: ServerLink.peer, sending: kinds)
        }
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
        try connect(to: ServerLink.peer, sending: kinds)
    }

    public func setServerProblem(_ problem: String?) throws {
        try db.execute(sql: "UPDATE server SET problem = ?", arguments: [problem])
    }

    // MARK: Sending

    /// The next records for the server, in the order they were saved, so that a stop sign goes before the pick that
    /// knows it. Those that it refused a short while ago are left out, unless they have changed since.
    public func changesForServer(most: Int = 500, mostBytes: Int = 4_000_000) throws -> [ServerChange] {
        let rows = try Row.fetchCursor(
            db,
            sql: """
                SELECT u.kind, u.id, v.version, r.hash, r.at FROM unsent u
                LEFT JOIN server_version v ON v.kind = u.kind AND v.id = u.id
                LEFT JOIN server_refused r ON r.kind = u.kind AND r.id = u.id
                WHERE u.peer_id = ? ORDER BY u.number
                """, arguments: [ServerLink.peer.text])
        var (changes, tooLarge): ([ServerChange], [Record]) = ([], [])
        var bytes = 0
        while changes.count < most, let row = try rows.next() {
            guard let kind = Kind(rawValue: row["kind"]), let id = RecordID(row["id"]),
                let record = try reader.record(kind, id)
            else { continue }
            if let hash = row["hash"] as String?, hash == record.version,
                let at = Moment(row["at"] as String)?.date, at <= now.date,
                now.date.timeIntervalSince(at) < Self.refusedWait
            {
                continue
            }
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
        for record in tooLarge { try serverRefused(record, reason: "too_large") }
        return changes
    }

    /// The server has exactly this version of the record. It is done only if nothing changed here meanwhile.
    public func serverSaved(_ record: Record, as version: Int) throws {
        try serverHas(record, as: version)
        try confirm([Receipt(for: record)], from: ServerLink.peer)
    }

    /// This phone has seen what the server has of the record. Never call it for one that wasn't merged: the next
    /// change would go over something that nobody here has seen.
    public func serverHas(_ record: Record, as version: Int) throws {
        try db.cachedStatement(
            sql: """
                INSERT INTO server_version VALUES (?, ?, ?)
                ON CONFLICT DO UPDATE SET version = MAX(version, excluded.version)
                """
        ).execute(arguments: [record.kind.rawValue, record.id.text, version])
    }

    /// The record stays here and on the list.
    public func serverRefused(_ record: Record, reason: String) throws {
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
