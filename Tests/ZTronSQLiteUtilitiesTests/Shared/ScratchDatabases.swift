import Foundation
import SQLite
@testable import ZTronSQLiteUtilities

/// A `DBMSService` whose database, and every database a test opens by name, live in a temporary folder.
///
/// `openSecondaryDB(dbName:caller:)` and `transaction(dbName:...)` resolve names against the documents folder. The names
/// `name(_:)` returns climb back out of it into the folder of the current `withFolder(_:)` scope, so the tests never
/// create a file in the user's real documents folder.
///
/// The folder is a task-local value, as in `TemporaryDBMSProvider` of ZTronDataModelTests, so tests that run at the same
/// time never share a file. Threads started by a test do not see it: compute names before starting them.
///
///     func testSomething() throws {
///         try ScratchDatabases.withFolder { _ in
///             let other = try ScratchDatabases.name("other.sqlite3")
///             try ScratchDatabases.transaction(dbName: other) { db in
///                 // ...
///                 return .commit
///             }
///         }
///     }
internal enum ScratchDatabases: DBMSService {
    internal static let DB_NAME: String = "primary.sqlite3"

    /// The folder of the innermost `withFolder(_:)` scope, if any.
    @TaskLocal internal static var folder: URL?

    internal static func openDB(caller: String) throws -> Connection {
        return try Self.openSecondaryDB(dbName: Self.name(Self.DB_NAME), caller: caller)
    }


    /// The name, relative to the documents folder, of the file `fileName` in the current folder.
    internal static func name(_ fileName: String) throws -> String {
        let documents = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )

        let climb = String(repeating: "../", count: documents.standardizedFileURL.pathComponents.count - 1)
        return climb + URL(fileURLWithPath: try Self.path(fileName)).standardizedFileURL.path.dropFirst()
    }


    /// The absolute path of the file `fileName` in the current folder.
    internal static func path(_ fileName: String) throws -> String {
        guard let folder = Self.folder else {
            throw SQLQueryError.ioException(reason: "ScratchDatabases used outside withFolder (\(fileName))")
        }

        return folder.appendingPathComponent(fileName).path
    }


    /// Runs `body` with a new, empty temporary folder, then drops the shared connections to the databases in it and
    /// deletes it.
    @discardableResult internal static func withFolder<T>(_ body: (_ folder: URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZTronSQLiteUtilitiesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        defer {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []

            for file in files where file.hasSuffix(".sqlite3") {
                _ = try? Self.closeDB(path: folder.appendingPathComponent(file).path)
            }

            try? FileManager.default.removeItem(at: folder)
        }

        return try Self.$folder.withValue(folder) {
            try body(folder)
        }
    }


    /// Checks, from a connection outside the cache that does not wait for locks, that nobody holds the lock of the
    /// database at `path`.
    internal static func isUnlocked(_ path: String) throws -> Bool {
        let probe = try Connection(path)
        probe.busyTimeout = 0

        do {
            try probe.run("BEGIN EXCLUSIVE")
        } catch {
            return false
        }

        try probe.run("ROLLBACK")
        return true
    }
}


/// Another service, to check that connections are shared by file and not by service.
internal enum OtherScratchService: DBMSService {
    internal static let DB_NAME: String = "other-service.sqlite3"

    internal static func openDB(caller: String) throws -> Connection {
        return try Self.openSecondaryDB(dbName: ScratchDatabases.name(Self.DB_NAME), caller: caller)
    }
}


internal final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.count
    }

    func increment() {
        self.lock.lock()
        self.count += 1
        self.lock.unlock()
    }
}


internal final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?

    var value: T? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.stored
    }

    func set(_ newValue: T) {
        self.lock.lock()
        self.stored = newValue
        self.lock.unlock()
    }

    /// Changes the value in one step, so that concurrent updates are not lost.
    func update(_ change: (inout T?) -> Void) {
        self.lock.lock()
        change(&self.stored)
        self.lock.unlock()
    }
}
