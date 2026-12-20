import XCTest
import SQLite
@testable import ZTronSQLiteUtilities

/// `openSecondaryDB(dbName:caller:)` and `closeSecondaryDB(dbName:)`: connections are shared by database file, one per
/// file, from every thread and through every service, and they are closed one database at a time.
final class SecondaryDatabaseTests: XCTestCase {

    // MARK: - One connection per file

    func testOpenSecondaryDBReturnsTheSameConnectionEveryTime() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("secondary.sqlite3")

            let first = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
            let second = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)

            XCTAssertTrue(first === second, "Expected the second openSecondaryDB to reuse the first connection")
        }
    }


    func testOpenSecondaryDBResolvesTheNameAgainstTheDocumentsFolderAndCreatesTheFile() throws {
        try ScratchDatabases.withFolder { folder in
            let name = try ScratchDatabases.name("created.sqlite3")
            let expected = folder.appendingPathComponent("created.sqlite3")

            XCTAssertEqual(
                URL(fileURLWithPath: try ScratchDatabases.databasePath(dbName: name)).standardizedFileURL.path,
                expected.standardizedFileURL.path
            )
            XCTAssertFalse(FileManager.default.fileExists(atPath: expected.path))

            let connection = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)

            XCTAssertTrue(FileManager.default.fileExists(atPath: expected.path))
            XCTAssertTrue(DBConnectionCache.shared.hasConnection(at: expected.path))
            XCTAssertTrue(connection.foreignKeys)
            XCTAssertTrue(connection.recursiveTriggers)
            XCTAssertEqual(connection.busyTimeout, DBConnectionCache.busyTimeout)
        }
    }


    func testDifferentDatabasesGetDifferentConnections() throws {
        try ScratchDatabases.withFolder { _ in
            let first = try ScratchDatabases.openSecondaryDB(dbName: ScratchDatabases.name("a.sqlite3"), caller: #function)
            let second = try ScratchDatabases.openSecondaryDB(dbName: ScratchDatabases.name("b.sqlite3"), caller: #function)
            let primary = try ScratchDatabases.openDB(caller: #function)

            XCTAssertFalse(first === second)
            XCTAssertFalse(first === primary)
            XCTAssertFalse(second === primary)

            try first.run("CREATE TABLE only_in_a(x)")
            XCTAssertEqual(try second.scalar("SELECT COUNT(*) FROM sqlite_master WHERE name = 'only_in_a'") as? Int64, 0)
        }
    }


    func testEveryThreadGetsTheSameConnectionForEachDatabase() throws {
        try ScratchDatabases.withFolder { _ in
            let names = try (0..<4).map { try ScratchDatabases.name("concurrent-\($0).sqlite3") }
            let opened = LockedBox<[String: Set<ObjectIdentifier>]>()
            let failures = LockedCounter()

            DispatchQueue.concurrentPerform(iterations: 64) { iteration in
                let name = names[iteration % names.count]

                do {
                    let connection = try ScratchDatabases.openSecondaryDB(dbName: name, caller: "concurrent")
                    opened.update { seen in
                        seen = seen ?? [:]
                        seen?[name, default: []].insert(ObjectIdentifier(connection))
                    }
                } catch {
                    failures.increment()
                }
            }

            XCTAssertEqual(failures.value, 0)

            let identifiers = names.map { opened.value?[$0] ?? [] }
            XCTAssertEqual(identifiers.map(\.count), [1, 1, 1, 1], "Each database should have exactly one connection")
            XCTAssertEqual(Set(identifiers.flatMap { $0 }).count, names.count, "Each database should have its own connection")
        }
    }


    func testNamesAndPathsThatReachTheSameFileShareTheConnection() throws {
        try ScratchDatabases.withFolder { folder in
            let link = folder.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)

            let byName = try ScratchDatabases.openSecondaryDB(dbName: ScratchDatabases.name("shared.sqlite3"), caller: #function)
            let throughLink = try ScratchDatabases.openSecondaryDB(dbName: ScratchDatabases.name("link/shared.sqlite3"), caller: #function)
            let withDotSegment = try ScratchDatabases.openSecondaryDB(dbName: ScratchDatabases.name("./shared.sqlite3"), caller: #function)
            let byPath = try ScratchDatabases.openDB(path: ScratchDatabases.path("shared.sqlite3"), caller: #function)

            XCTAssertTrue(byName === throughLink)
            XCTAssertTrue(byName === withDotSegment)
            XCTAssertTrue(byName === byPath)
        }
    }


    func testTheServicesOwnDatabaseOpenedByNameIsItsPrimaryConnection() throws {
        try ScratchDatabases.withFolder { _ in
            let primary = try ScratchDatabases.openDB(caller: #function)
            let byName = try ScratchDatabases.openSecondaryDB(dbName: ScratchDatabases.name(ScratchDatabases.DB_NAME), caller: #function)

            XCTAssertTrue(primary === byName)
        }
    }


    func testServicesShareTheConnectionToTheSameFile() throws {
        try ScratchDatabases.withFolder { _ in
            let fromOtherService = try OtherScratchService.openDB(caller: #function)
            let fromThisService = try ScratchDatabases.openSecondaryDB(
                dbName: ScratchDatabases.name(OtherScratchService.DB_NAME),
                caller: #function
            )

            XCTAssertTrue(fromOtherService === fromThisService)
        }
    }


    // MARK: - Closing one database at a time

    func testCloseSecondaryDBClosesThatDatabaseOnly() throws {
        try ScratchDatabases.withFolder { _ in
            let closedName = try ScratchDatabases.name("closed.sqlite3")
            let keptName = try ScratchDatabases.name("kept.sqlite3")

            weak var closed: Connection?
            closed = try ScratchDatabases.openSecondaryDB(dbName: closedName, caller: #function)
            let kept = try ScratchDatabases.openSecondaryDB(dbName: keptName, caller: #function)
            let primary = try ScratchDatabases.openDB(caller: #function)
            XCTAssertNotNil(closed)

            XCTAssertTrue(try ScratchDatabases.closeSecondaryDB(dbName: closedName), "Nobody else holds it: closed now")
            XCTAssertNil(closed)
            XCTAssertFalse(DBConnectionCache.shared.hasConnection(at: try ScratchDatabases.path("closed.sqlite3")))

            XCTAssertTrue(kept === (try ScratchDatabases.openSecondaryDB(dbName: keptName, caller: #function)))
            XCTAssertTrue(primary === (try ScratchDatabases.openDB(caller: #function)))
            XCTAssertNoThrow(try kept.scalar("SELECT 1"))
        }
    }


    func testCloseSecondaryDBNeverClosesAConnectionFromUnderItsHolder() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("held.sqlite3")
            let held = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)

            XCTAssertFalse(try ScratchDatabases.closeSecondaryDB(dbName: name), "Still held: closes when released")
            XCTAssertNoThrow(try held.scalar("SELECT 1"))

            let reopened = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
            XCTAssertFalse(held === reopened, "The next open should get a new connection")
        }
    }


    func testCloseSecondaryDBWithoutAConnectionDoesNothing() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("never-opened.sqlite3")

            XCTAssertFalse(try ScratchDatabases.closeSecondaryDB(dbName: name))
            XCTAssertFalse(FileManager.default.fileExists(atPath: try ScratchDatabases.path("never-opened.sqlite3")))
        }
    }


    func testReplacingASecondaryDatabaseFileOpensANewConnection() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("replaced.sqlite3")
            let path = try ScratchDatabases.path("replaced.sqlite3")

            let first = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
            try first.run("CREATE TABLE old_file(x)")

            try FileManager.default.removeItem(atPath: path)
            let replacement = try Connection(path)
            try replacement.run("CREATE TABLE new_file(x)")

            let second = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)

            XCTAssertFalse(first === second, "Expected a new connection to the replacement file")
            XCTAssertNoThrow(try second.scalar("SELECT COUNT(*) FROM new_file"))
        }
    }


    // MARK: - Reads

    func testReadAllReturnsEveryRowOfTheQuery() throws {
        try ScratchDatabases.withFolder { _ in
            let connection = try ScratchDatabases.openSecondaryDB(dbName: ScratchDatabases.name("rows.sqlite3"), caller: #function)
            let items = Table("items")
            let value = SQLite.Expression<Int>("value")

            try connection.run(items.create { $0.column(value) })
            for number in 0..<5 {
                try connection.run(items.insert(value <- number))
            }

            let values = try connection.readAll(items.order(value)).map { try $0.get(value) }
            XCTAssertEqual(values, [0, 1, 2, 3, 4])

            XCTAssertThrowsError(try connection.readAll(Table("missing")), "A failed step should throw, not trap")
            XCTAssertFalse(connection.isInTransaction)
        }
    }
}
