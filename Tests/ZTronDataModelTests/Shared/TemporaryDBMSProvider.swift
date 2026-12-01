import Foundation
import SQLite
@testable import ZTronDataModel

/// A `DBMSService` whose database is a file that exists only for the duration of one test.
///
/// `DBMSService` is a set of static requirements, so the database a call reaches is chosen by a task-local value:
/// every `openDB(caller:)` made (synchronously, or from a child task) inside `withFreshDatabase(_:)` or
/// `withDatabase(at:_:)` reaches that call's database, and tests that run at the same time in different tasks never
/// share a file. Outside of those scopes `openDB(caller:)` throws.
///
///     func testSomething() throws {
///         try TemporaryDBMSProvider.withFreshDatabase { url in
///             try TemporaryDBMSProvider.make()
///             try TemporaryDBMSProvider.transaction { dbConnection in
///                 // ...
///                 return .commit
///             }
///         }
///     }
///
/// The shared connection to the file is dropped when the scope ends, and a database made by `withFreshDatabase(_:)`
/// is deleted together with its folder.
internal enum TemporaryDBMSProvider: DBMSService {
    internal static let DB_NAME: String = "ztron_temporary.sqlite3"

    /// The database file of the innermost `withFreshDatabase(_:)` / `withDatabase(at:_:)` scope, if any.
    @TaskLocal internal static var databaseURL: URL?

    internal static func openDB(caller: String) throws -> SQLite.Connection {
        guard let url = Self.databaseURL else {
            throw SQLQueryError.ioException(
                reason: "TemporaryDBMSProvider.openDB(caller: \(caller)) called outside withFreshDatabase/withDatabase"
            )
        }

        return try Self.openDB(path: url.path, caller: caller)
    }


    /// Runs `body` with a new, empty database file in a new temporary folder, then closes the connection to it and
    /// deletes the folder.
    ///
    /// - Parameter body: Receives the URL of the database file. The file does not exist yet: the first
    ///   `openDB(caller:)` creates it.
    @discardableResult internal static func withFreshDatabase<T>(_ body: (_ databaseURL: URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZTronDataModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        defer {
            try? FileManager.default.removeItem(at: folder)
        }

        return try Self.withDatabase(at: folder.appendingPathComponent(Self.DB_NAME), body)
    }


    /// Runs `body` with `url` as this provider's database, then drops the shared connection to it. The file is
    /// left in place, so a caller can inspect it afterwards.
    @discardableResult internal static func withDatabase<T>(at url: URL, _ body: (_ databaseURL: URL) throws -> T) throws -> T {
        defer {
            _ = try? Self.closeDB(path: url.path)
        }

        return try Self.$databaseURL.withValue(url) {
            try body(url)
        }
    }
}
