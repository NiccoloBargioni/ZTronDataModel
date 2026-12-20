import XCTest
import SQLite
@testable import ZTronSQLiteUtilities

/// `transaction(dbName:_:_:_:_:)` and the per-database locking of transactions: every database file has its own shared
/// connection, so a transaction locks the database it runs on and no other.
final class PerDatabaseTransactionTests: XCTestCase {

    private struct ExpectedFailure: Error { }


    // MARK: - Transactions by name

    func testTransactionByNameCommitsToThatDatabaseOnly() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("ledger.sqlite3")
            let primary = try ScratchDatabases.openDB(caller: #function)
            let secondary = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
            try primary.run("CREATE TABLE items(x)")
            try secondary.run("CREATE TABLE items(x)")

            var didCommit = false
            var didRollback = false
            var bodyConnection: Connection?

            try ScratchDatabases.transaction(dbName: name, #function, { db in
                bodyConnection = db
                try db.run("INSERT INTO items VALUES (1)")
                return .commit
            }, { didCommit = true }, { didRollback = true })

            XCTAssertTrue(bodyConnection === secondary, "The body should get the shared connection to that database")
            XCTAssertTrue(didCommit)
            XCTAssertFalse(didRollback)
            XCTAssertEqual(try secondary.scalar("SELECT COUNT(*) FROM items") as? Int64, 1)
            XCTAssertEqual(try primary.scalar("SELECT COUNT(*) FROM items") as? Int64, 0)
            XCTAssertTrue(try ScratchDatabases.isUnlocked(ScratchDatabases.path("ledger.sqlite3")))
        }
    }


    func testRollbackResultByNameCallsDidRollbackAndLeavesNoLock() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("rolled-back.sqlite3")
            let secondary = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
            try secondary.run("CREATE TABLE items(x)")

            var didCommit = false
            var didRollback = false

            try ScratchDatabases.transaction(dbName: name, #function, { db in
                try db.run("INSERT INTO items VALUES (1)")
                return .rollback
            }, { didCommit = true }, { didRollback = true })

            XCTAssertFalse(didCommit)
            XCTAssertTrue(didRollback)
            XCTAssertEqual(try secondary.scalar("SELECT COUNT(*) FROM items") as? Int64, 0)
            XCTAssertTrue(try ScratchDatabases.isUnlocked(ScratchDatabases.path("rolled-back.sqlite3")))
        }
    }


    func testThrowingBodyByNameRollsBackAndRethrows() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("failing.sqlite3")
            var didRollback = false

            XCTAssertThrowsError(
                try ScratchDatabases.transaction(dbName: name, #function, { db in
                    try db.run("CREATE TABLE created_then_rolled_back(x)")
                    throw ExpectedFailure()
                }, nil, { didRollback = true })
            ) { error in
                XCTAssertTrue(error is ExpectedFailure, "Expected the body's own error, got \(error)")
            }

            let secondary = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
            XCTAssertTrue(didRollback)
            XCTAssertFalse(secondary.isInTransaction)
            XCTAssertEqual(
                try secondary.scalar("SELECT COUNT(*) FROM sqlite_master WHERE name = 'created_then_rolled_back'") as? Int64,
                0
            )
            XCTAssertTrue(try ScratchDatabases.isUnlocked(ScratchDatabases.path("failing.sqlite3")))
        }
    }


    func testTransactionOnADatabaseThatCannotBeOpenedThrowsWithoutRunningTheBody() throws {
        try ScratchDatabases.withFolder { _ in
            try FileManager.default.createDirectory(atPath: ScratchDatabases.path("a-folder"), withIntermediateDirectories: true)
            var ran = false

            XCTAssertThrowsError(
                try ScratchDatabases.transaction(dbName: ScratchDatabases.name("a-folder")) { _ in
                    ran = true
                    return .commit
                }
            ) { error in
                guard case SQLQueryError.ioException = error else { return XCTFail("Expected ioException, got \(error)") }
            }

            XCTAssertFalse(ran)
        }
    }


    // MARK: - A transaction locks its own database only

    func testATransactionLetsOtherDatabasesWorkAndMakesItsOwnWait() throws {
        try ScratchDatabases.withFolder { _ in
            let otherName = try ScratchDatabases.name("other.sqlite3")
            let primaryName = try ScratchDatabases.name(ScratchDatabases.DB_NAME)
            let otherFinished = DispatchSemaphore(value: 0)
            let sameFinished = DispatchSemaphore(value: 0)
            let failures = LockedBox<[String]>()

            try ScratchDatabases.transaction { primary in
                try primary.run("CREATE TABLE items(x)")

                Thread {
                    do {
                        try ScratchDatabases.transaction(dbName: otherName) { db in
                            try db.run("CREATE TABLE items(x)")
                            try db.run("INSERT INTO items VALUES (1)")
                            return .commit
                        }
                    } catch {
                        failures.update { $0 = ($0 ?? []) + ["other: \(error)"] }
                    }
                    otherFinished.signal()
                }.start()

                Thread {
                    do {
                        try ScratchDatabases.transaction(dbName: primaryName) { db in
                            try db.run("INSERT INTO items VALUES (2)")
                            return .commit
                        }
                    } catch {
                        failures.update { $0 = ($0 ?? []) + ["same: \(error)"] }
                    }
                    sameFinished.signal()
                }.start()

                XCTAssertEqual(
                    otherFinished.wait(timeout: .now() + 10), .success,
                    "A transaction on another database should run to the end while this one is open"
                )
                XCTAssertEqual(
                    sameFinished.wait(timeout: .now() + 0.3), .timedOut,
                    "A transaction on this database should wait for this one to end"
                )

                try primary.run("INSERT INTO items VALUES (1)")
                return .commit
            }

            XCTAssertEqual(sameFinished.wait(timeout: .now() + 10), .success)
            XCTAssertNil(failures.value)

            let primary = try ScratchDatabases.openDB(caller: #function)
            let other = try ScratchDatabases.openSecondaryDB(dbName: otherName, caller: #function)
            XCTAssertEqual(try primary.scalar("SELECT group_concat(x) FROM (SELECT x FROM items ORDER BY rowid)") as? String, "1,2")
            XCTAssertEqual(try other.scalar("SELECT COUNT(*) FROM items") as? Int64, 1)
        }
    }


    func testManyConcurrentTransactionsOnSeveralDatabasesAllCommit() throws {
        try ScratchDatabases.withFolder { _ in
            let names = try (0..<4).map { try ScratchDatabases.name("many-\($0).sqlite3") }
            let failures = LockedCounter()

            for name in names {
                try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function).run("CREATE TABLE items(x)")
            }

            DispatchQueue.concurrentPerform(iterations: 64) { iteration in
                do {
                    try ScratchDatabases.transaction(dbName: names[iteration % names.count]) { db in
                        try db.run("INSERT INTO items VALUES (?)", iteration)
                        return .commit
                    }
                } catch {
                    failures.increment()
                }
            }

            XCTAssertEqual(failures.value, 0)

            for name in names {
                let db = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
                XCTAssertEqual(try db.scalar("SELECT COUNT(*) FROM items") as? Int64, 16)
            }
        }
    }


    // MARK: - Nesting

    func testATransactionOnAnotherDatabaseCanRunInsideATransaction() throws {
        try ScratchDatabases.withFolder { _ in
            let otherName = try ScratchDatabases.name("nested.sqlite3")

            try ScratchDatabases.transaction { outer in
                try outer.run("CREATE TABLE items(x)")

                try ScratchDatabases.transaction(dbName: otherName) { inner in
                    try inner.run("CREATE TABLE items(x)")
                    try inner.run("INSERT INTO items VALUES (1)")
                    return .commit
                }

                try outer.run("INSERT INTO items VALUES (1)")
                return .commit
            }

            let outer = try ScratchDatabases.openDB(caller: #function)
            let inner = try ScratchDatabases.openSecondaryDB(dbName: otherName, caller: #function)
            XCTAssertEqual(try outer.scalar("SELECT COUNT(*) FROM items") as? Int64, 1)
            XCTAssertEqual(try inner.scalar("SELECT COUNT(*) FROM items") as? Int64, 1)
            XCTAssertTrue(try ScratchDatabases.isUnlocked(ScratchDatabases.path(ScratchDatabases.DB_NAME)))
            XCTAssertTrue(try ScratchDatabases.isUnlocked(ScratchDatabases.path("nested.sqlite3")))
        }
    }


    /// Databases are independent: rolling back the outer transaction does not undo an inner one on another database
    /// that has already committed, and rolling back the inner one does not undo the outer one.
    func testNestedTransactionsOnTwoDatabasesCommitOrRollBackIndependently() throws {
        try ScratchDatabases.withFolder { _ in
            let otherName = try ScratchDatabases.name("independent.sqlite3")
            let outer = try ScratchDatabases.openDB(caller: #function)
            let inner = try ScratchDatabases.openSecondaryDB(dbName: otherName, caller: #function)
            try outer.run("CREATE TABLE items(x)")
            try inner.run("CREATE TABLE items(x)")

            try ScratchDatabases.transaction { outer in
                try outer.run("INSERT INTO items VALUES ('outer rolled back')")

                try ScratchDatabases.transaction(dbName: otherName) { inner in
                    try inner.run("INSERT INTO items VALUES ('inner committed')")
                    return .commit
                }

                return .rollback
            }

            try ScratchDatabases.transaction { outer in
                try outer.run("INSERT INTO items VALUES ('outer committed')")

                try ScratchDatabases.transaction(dbName: otherName) { inner in
                    try inner.run("INSERT INTO items VALUES ('inner rolled back')")
                    return .rollback
                }

                return .commit
            }

            XCTAssertEqual(try outer.scalar("SELECT group_concat(x) FROM items") as? String, "outer committed")
            XCTAssertEqual(try inner.scalar("SELECT group_concat(x) FROM items") as? String, "inner committed")
        }
    }


    func testANestedTransactionOnTheSameDatabaseByNameThrowsAndKeepsTheConnection() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("same.sqlite3")
            let connection = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)

            XCTAssertThrowsError(
                try ScratchDatabases.transaction(dbName: name) { _ in
                    try ScratchDatabases.transaction(dbName: name) { _ in .rollback }
                    return .commit
                }
            )

            XCTAssertTrue(connection === (try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)))
            XCTAssertFalse(connection.isInTransaction)
        }
    }


    /// Inside a transaction on B nested in one on A, the thread runs on B's connection queue. SQLite.swift would stop the
    /// process dispatching back to A's queue, which the thread already holds, so starting a transaction on A there throws.
    func testATransactionOnTheOuterDatabaseFromANestedOneThrowsInsteadOfStoppingTheProcess() throws {
        try ScratchDatabases.withFolder { _ in
            let otherName = try ScratchDatabases.name("between.sqlite3")
            let outer = try ScratchDatabases.openDB(caller: #function)
            let between = try ScratchDatabases.openSecondaryDB(dbName: otherName, caller: #function)
            var reachedTheInnermostBody = false

            XCTAssertThrowsError(
                try ScratchDatabases.transaction { _ in
                    try ScratchDatabases.transaction(dbName: otherName) { _ in
                        try ScratchDatabases.transaction { _ in
                            reachedTheInnermostBody = true
                            return .commit
                        }
                        return .commit
                    }
                    return .commit
                }
            ) { error in
                guard case SQLQueryError.genericError(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("within a transaction on it"), reason)
            }

            XCTAssertFalse(reachedTheInnermostBody)
            XCTAssertTrue(outer === (try ScratchDatabases.openDB(caller: #function)), "A nested call is not a broken connection")
            XCTAssertTrue(between === (try ScratchDatabases.openSecondaryDB(dbName: otherName, caller: #function)))
            XCTAssertFalse(outer.isInTransaction)
            XCTAssertFalse(between.isInTransaction)
        }
    }


    // MARK: - Failures stay on their database

    /// A transaction begun outside `transaction` (a raw `BEGIN`) and never ended keeps its database locked. The next
    /// `transaction` on that database drops its connection, and leaves the connections to other databases alone.
    func testALeakedTransactionOnOneDatabaseDropsThatConnectionOnly() throws {
        try ScratchDatabases.withFolder { _ in
            let name = try ScratchDatabases.name("leaked.sqlite3")
            let primary = try ScratchDatabases.openDB(caller: #function)
            weak var leakedConnection: Connection?

            do {
                let leaked = try ScratchDatabases.openSecondaryDB(dbName: name, caller: #function)
                leakedConnection = leaked
                try leaked.run("BEGIN EXCLUSIVE TRANSACTION")
            }

            XCTAssertThrowsError(try ScratchDatabases.transaction(dbName: name) { _ in .commit })

            XCTAssertNil(leakedConnection, "The leaked connection should have been dropped and closed")
            XCTAssertTrue(try ScratchDatabases.isUnlocked(ScratchDatabases.path("leaked.sqlite3")))
            XCTAssertTrue(primary === (try ScratchDatabases.openDB(caller: #function)))

            var ran = false
            try ScratchDatabases.transaction(dbName: name) { _ in
                ran = true
                return .rollback
            }
            XCTAssertTrue(ran)
        }
    }
}
