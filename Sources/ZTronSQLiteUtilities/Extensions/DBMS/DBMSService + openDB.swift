import Foundation
@preconcurrency import SQLite

extension DBMSService {
    package static func databasePath(dbName: String) throws -> String {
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
    package static func openDB(dbName: String, caller: String) throws -> Connection {
        return try Self.openDB(path: Self.databasePath(dbName: dbName), caller: caller)
    }


    /// Returns the shared connection to the database at `path`, opening it the first time.
    package static func openDB(path: String, caller: String) throws -> Connection {
        return try DBConnectionCache.shared.connection(at: path, caller: caller)
    }


    /// Drops the shared connection to the database at `path`. See `DBConnectionCache.close(at:)`.
    @discardableResult package static func closeDB(path: String) throws -> Bool {
        return try DBConnectionCache.shared.close(at: path)
    }


    /// Returns the shared connection to the database named `dbName` in the documents directory, opening it (and
    /// creating the file) the first time.
    ///
    /// Connections are shared by file, not by service: every call that reaches the same file, from any thread and
    /// through any `DBMSService`, gets the same connection, and a different file always gets a different one. A
    /// name that reaches this service's own database (`DB_NAME`, for the services that keep it in the documents
    /// directory) returns the connection `openDB(caller:)` returns.
    ///
    /// Each database has its own connection, with its own serial queue and its own file lock: a transaction on it
    /// (see `transaction(dbName:_:_:_:_:)`) locks that database only, and opening it never waits for another one.
    ///
    /// Do not close the connection yourself; call `closeSecondaryDB(dbName:)` instead. Read several rows with
    /// `Connection.readAll(_:)`, so that another thread's commit cannot land in the middle of the read.
    ///
    /// - Parameters:
    ///   - dbName: The name of the database file, relative to the documents directory.
    ///   - caller: A description of the caller, logged when the connection is opened.
    /// - Returns: The shared connection to the database.
    /// - Throws: `SQLQueryError.documentsPathNotFoundException` if the documents directory cannot be found, and
    ///   `SQLQueryError.ioException` if the database cannot be opened.
    @discardableResult public static func openSecondaryDB(dbName: String, caller: String) throws -> Connection {
        return try Self.openDB(dbName: dbName, caller: caller)
    }


    /// Drops the shared connection to the database named `dbName` in the documents directory; the next
    /// `openSecondaryDB(dbName:caller:)` opens a new one. Connections to other databases are not affected.
    ///
    /// Call it before deleting or replacing the database file. The connection closes now if no one else holds it,
    /// otherwise as soon as its last holder releases it.
    ///
    /// - Parameter dbName: The name of the database file, relative to the documents directory.
    /// - Returns: `true` if the connection was closed now, `false` if there was none or it is still in use.
    @discardableResult public static func closeSecondaryDB(dbName: String) throws -> Bool {
        return try Self.closeDB(path: Self.databasePath(dbName: dbName))
    }
}
