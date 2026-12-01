import Foundation
@preconcurrency import SQLite

public class DBMS: DBMSService {
    public static let DB_NAME: String = "ztron.sqlite3"

    private init() { }


    /// Returns the connection to the app database, opening it only the first time. Every later call, from any
    /// thread, returns the same connection.
    public static func openDB(caller: String) throws -> Connection {
        return try Self.openDB(dbName: Self.DB_NAME, caller: caller)
    }


    /// Drops the shared connection to the app database; the next `openDB` opens a new one.
    ///
    /// Call it before deleting or replacing the database file, or when the app is about to terminate (the
    /// library already does so on `UIApplication.willTerminateNotification`). The connection closes now if no one
    /// else holds it, otherwise as soon as its last holder releases it.
    ///
    /// - Returns: `true` if the connection was closed now.
    @discardableResult public static func closeDB() throws -> Bool {
        return try Self.closeDB(path: Self.databasePath(dbName: Self.DB_NAME))
    }
}
