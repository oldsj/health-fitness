import Foundation
import GRDB
import Testing

@testable import Store

@Test func keepsDataWhenReopenedAndEnforcesForeignKeys() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "store.sqlite")

    try Store(url: url, as: .phone).database.write { db in
        try db.execute(
            sql: """
                CREATE TABLE parent (id INTEGER PRIMARY KEY);
                CREATE TABLE child (parent_id INTEGER NOT NULL REFERENCES parent(id));
                INSERT INTO parent VALUES (1);
                """)
    }

    let reopened = try Store(url: url, as: .phone)
    #expect(try reopened.database.read { try Int.fetchOne($0, sql: "SELECT id FROM parent") } == 1)
    #expect(throws: DatabaseError.self) {
        try reopened.database.write { try $0.execute(sql: "INSERT INTO child VALUES (2)") }
    }
}

@Test func savedDataSurvivesAPowerCut() throws {
    let store = try TestFolder().store()
    #expect(try store.database.read { try Int.fetchOne($0, sql: "PRAGMA synchronous") } == 2)
    #expect(try store.database.read { try Int.fetchOne($0, sql: "PRAGMA fullfsync") } == 1)
}
