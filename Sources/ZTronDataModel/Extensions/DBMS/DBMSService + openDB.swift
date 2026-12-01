import Foundation
@preconcurrency import SQLite

extension DBMSService {
    internal static func databasePath(dbName: String) throws -> String {
        let documentsDirPath = try? FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )

        guard let documentsDirPath = documentsDirPath else {
            throw SQLQueryError.documentsPathNotFoundException(reason: "documentDirectory not found in userDomainMask")
        }

        return documentsDirPath.appendingPathComponent(dbName).path
    }


    /// Returns the shared connection to the database named `dbName` in the documents directory, opening it the
    /// first time.
    internal static func openDB(dbName: String, caller: String) throws -> Connection {
        return try Self.openDB(path: Self.databasePath(dbName: dbName), caller: caller)
    }


    /// Returns the shared connection to the database at `path`, opening it the first time.
    internal static func openDB(path: String, caller: String) throws -> Connection {
        return try DBConnectionCache.shared.connection(at: path, caller: caller)
    }


    /// Drops the shared connection to the database at `path`. See `DBConnectionCache.close(at:)`.
    @discardableResult internal static func closeDB(path: String) throws -> Bool {
        return try DBConnectionCache.shared.close(at: path)
    }
}
