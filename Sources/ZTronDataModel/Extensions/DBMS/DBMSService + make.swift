import Foundation
@preconcurrency import SQLite
import ZTronSQLiteUtilities

public extension DBMSService {
    /// Creates the tables and triggers that are missing, then brings a database written by an older version of this
    /// package to the current schema (see `SchemaMigrator`), all in one exclusive transaction.
    ///
    /// Call it at launch, and again after replacing the database file (with a prepopulated copy, say), before any other
    /// use: a database that was not passed through `make()` keeps the schema of the version that wrote it.
    ///
    /// A database written by a newer version of this package is left exactly as it is: recreating "missing" objects could
    /// bring back something that version removed on purpose.
    static func make() throws {
        let dbConnection = try Self.openDB(caller: #function)

        do {
            try Self.exclusiveTransaction(on: dbConnection) {
                let isNewDatabase = try !SchemaMigrator.containsDomainTables(dbConnection)

                if !isNewDatabase, try SchemaMigrator.isFromNewerVersion(dbConnection) {
                    return
                }

                try DomainModel.allTablesCreators.forEach { creator in
                    try creator.makeTable(for: dbConnection)
                }

                // Same transaction: a database is either fully migrated, version number included, or left as it was.
                try SchemaMigrator.migrate(dbConnection, isNewDatabase: isNewDatabase)
            }
        } catch {
            throw SQLQueryError.tableCreationError(reason: "Could not create tables: \(error)")
        }
    }
}
