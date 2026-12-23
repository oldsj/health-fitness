import Foundation
import GRDB

/// The app's SQLite database.
public struct Store: Sendable {
    let database: DatabaseQueue

    /// Opens the database at `url`, creates it if needed, and runs any migrations it lacks.
    public init(url: URL) throws {
        database = try DatabaseQueue(path: url.path)
        try Self.migrator.migrate(database)
    }

    /// Tables arrive in step 4. A migration that has shipped is never edited: add a new one.
    private static var migrator: DatabaseMigrator {
        DatabaseMigrator()
    }
}
