import XCTest
import SQLite
@testable import ZTronDataModel
@testable import ZTronSQLiteUtilities

/// Production saw "database is locked" crashes when ZTronHomePageModel.loadGames, ZTronMapSelection and
/// ZTronMapToolsPicker each opened their own connection and began an exclusive transaction at the same time.
/// The package now keeps one connection per database file for the whole process, so these tests check that:
/// - every `openDB` returns the same connection;
/// - concurrent transactions wait for each other instead of failing;
/// - no exit path of a transaction, and no idle period, leaves the database locked for anyone else;
/// - a process that dies while holding the lock (a crash) leaves no lock behind.
final class TransactionTests: XCTestCase {

    private struct ExpectedFailure: Error { }

    /// The cache is process wide; start each test from a fresh connection so they do not depend on each other.
    override func setUpWithError() throws {
        try DBMSMockProvider.closeDB()
    }


    // MARK: - Reuse

    public final func testOpenDBReturnsTheSameConnectionEveryTime() throws {
        let first = try DBMSMockProvider.openDB(caller: #function)
        let second = try DBMSMockProvider.openDB(caller: #function)

        XCTAssertTrue(first === second, "Expected the second openDB to reuse the first connection")
    }


    public final func testOpenDBReturnsTheSameConnectionFromEveryThread() throws {
        let expected = ObjectIdentifier(try DBMSMockProvider.openDB(caller: #function))
        let mismatches = LockedCounter()

        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            let connection = try? DBMSMockProvider.openDB(caller: #function)
            if connection.map(ObjectIdentifier.init) != expected {
                mismatches.increment()
            }
        }

        XCTAssertEqual(mismatches.value, 0)
    }


    public final func testSharedConnectionIsConfigured() throws {
        let connection = try DBMSMockProvider.openDB(caller: #function)

        XCTAssertTrue(connection.foreignKeys)
        XCTAssertTrue(connection.recursiveTriggers)
        XCTAssertEqual(connection.busyTimeout, DBConnectionCache.busyTimeout)
    }


    public final func testCloseDBMakesTheNextOpenDBOpenANewConnection() throws {
        let first = try DBMSMockProvider.openDB(caller: #function)
        let firstIdentifier = ObjectIdentifier(first)

        // `first` is still referenced here, so the connection cannot be closed from under it.
        XCTAssertFalse(try DBMSMockProvider.closeDB())
        XCTAssertNoThrow(try first.scalar("SELECT 1"))

        let second = try DBMSMockProvider.openDB(caller: #function)
        XCTAssertNotEqual(ObjectIdentifier(second), firstIdentifier)
    }


    public final func testCloseDBClosesAnUnusedConnectionImmediately() throws {
        _ = try DBMSMockProvider.openDB(caller: #function)
        XCTAssertTrue(try DBMSMockProvider.closeDB())
        XCTAssertFalse(try DBMSMockProvider.closeDB(), "Nothing left to close")
    }


    public final func testReplacingTheDatabaseFileOpensANewConnection() throws {
        let path = try Self.makeTemporaryDatabase(named: #function)
        defer { _ = try? DBMSMockProvider.closeDB(path: path) }

        let first = try DBMSMockProvider.openDB(path: path, caller: #function)
        try first.run("CREATE TABLE old_file(x)")

        try FileManager.default.removeItem(atPath: path)
        let replacement = try Connection(path)
        try replacement.run("CREATE TABLE new_file(x)")

        let second = try DBMSMockProvider.openDB(path: path, caller: #function)

        XCTAssertFalse(first === second, "Expected a new connection to the replacement file")
        XCTAssertNoThrow(try second.scalar("SELECT COUNT(*) FROM new_file"))
    }


    // MARK: - Serialization

    public final func testConcurrentTransactionsWaitForEachOther() throws {
        let holderIsInside = DispatchSemaphore(value: 0)
        let holderError = LockedBox<Error>()

        let holder = Thread {
            do {
                try DBMSMockProvider.transaction { _ in
                    holderIsInside.signal()
                    // Keep the transaction open long enough to prove the contender waited for it.
                    Thread.sleep(forTimeInterval: 0.3)
                    return .rollback
                }
            } catch {
                holderError.set(error)
            }
        }
        holder.start()
        holderIsInside.wait()

        let start = Date()
        var contenderRan = false
        try DBMSMockProvider.transaction { _ in
            contenderRan = true
            return .rollback
        }
        let waited = Date().timeIntervalSince(start)

        while !holder.isFinished {
            Thread.sleep(forTimeInterval: 0.01)
        }

        XCTAssertNil(holderError.value, "Holder transaction should complete normally")
        XCTAssertTrue(contenderRan)
        XCTAssertGreaterThan(waited, 0.2, "Expected the contender to wait for the holder's transaction to end")
    }


    public final func testManyConcurrentTransactionsAllSucceed() throws {
        let failures = LockedCounter()
        let completed = LockedCounter()

        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            do {
                try DBMSMockProvider.transaction { connection in
                    _ = try connection.scalar("SELECT COUNT(*) FROM sqlite_master")
                    return .rollback
                }
                completed.increment()
            } catch {
                failures.increment()
            }
        }

        XCTAssertEqual(failures.value, 0)
        XCTAssertEqual(completed.value, 16)
    }


    public final func testNestedTransactionFailsInsteadOfDeadlocking() throws {
        let outer = try DBMSMockProvider.openDB(caller: #function)

        XCTAssertThrowsError(
            try DBMSMockProvider.transaction { _ in
                try DBMSMockProvider.transaction { _ in .rollback }
                return .commit
            }
        )

        let connection = try DBMSMockProvider.openDB(caller: #function)
        XCTAssertTrue(connection === outer, "A nested call is a programming error, not a broken connection: keep it")
        XCTAssertFalse(connection.isInTransaction)
    }


    /// On the shared connection SQLite.swift serializes one step at a time, so a lazily iterated SELECT would let
    /// another thread's transaction commit between two of its rows. `readAll`, which every multi-row read in the
    /// package goes through, keeps the connection for the whole read, so each read sees all of one commit or none.
    public final func testReadsNeverSeeHalfOfAConcurrentCommit() throws {
        let path = try Self.makeTemporaryDatabase(named: #function)
        defer { _ = try? DBMSMockProvider.closeDB(path: path) }

        let rowsPerGeneration = 200
        let items = Table("items")
        let generationColumn = SQLite.Expression<Int>("generation")

        let connection = try DBMSMockProvider.openDB(path: path, caller: #function)
        try connection.run(items.create { $0.column(generationColumn) })

        func rewrite(to generation: Int) throws {
            try connection.transaction(.exclusive) {
                try connection.run(items.delete())
                for _ in 0..<rowsPerGeneration {
                    try connection.run(items.insert(generationColumn <- generation))
                }
            }
        }

        try rewrite(to: 0)

        let writerDone = DispatchSemaphore(value: 0)
        let writerError = LockedBox<Error>()
        let writer = Thread {
            do {
                for generation in 1...150 {
                    try rewrite(to: generation)
                }
            } catch {
                writerError.set(error)
            }
            writerDone.signal()
        }
        writer.start()

        var reads = 0
        var tornReads: [String] = []

        repeat {
            let rows = try connection.readAll(items)
            let generations = Set(try rows.map { try $0.get(generationColumn) })
            reads += 1

            if rows.count != rowsPerGeneration || generations.count != 1 {
                tornReads.append("\(rows.count) rows from generations \(generations.sorted())")
            }
        } while writerDone.wait(timeout: .now()) == .timedOut

        XCTAssertNil(writerError.value)
        XCTAssertGreaterThan(reads, 1)
        XCTAssertEqual(tornReads, [], "Every read should see exactly one committed generation")
    }


    // MARK: - No lingering locks

    public final func testCommitCallsDidCommitAndLeavesNoLock() throws {
        var didCommit = false
        var didRollback = false

        try DBMSMockProvider.transaction(#function, { _ in .commit }, { didCommit = true }, { didRollback = true })

        XCTAssertTrue(didCommit)
        XCTAssertFalse(didRollback)
        try self.assertNobodyHoldsTheLock()
    }


    public final func testRollbackResultCallsDidRollbackAndLeavesNoLock() throws {
        var didCommit = false
        var didRollback = false

        try DBMSMockProvider.transaction(#function, { _ in .rollback }, { didCommit = true }, { didRollback = true })

        XCTAssertFalse(didCommit)
        XCTAssertTrue(didRollback)
        try self.assertNobodyHoldsTheLock()
    }


    public final func testThrowingBodyRollsBackRethrowsAndLeavesNoLock() throws {
        var didRollback = false
        let tableName = "transaction_tests_scratch"

        XCTAssertThrowsError(
            try DBMSMockProvider.transaction(#function, { connection in
                try connection.run("CREATE TABLE \(tableName)(x)")
                throw ExpectedFailure()
            }, nil, { didRollback = true })
        ) { error in
            XCTAssertTrue(error is ExpectedFailure, "Expected the body's own error, got \(error)")
        }

        XCTAssertTrue(didRollback)

        let connection = try DBMSMockProvider.openDB(caller: #function)
        XCTAssertFalse(connection.isInTransaction)
        XCTAssertEqual(
            try connection.scalar("SELECT COUNT(*) FROM sqlite_master WHERE name = ?", tableName) as? Int64, 0,
            "The table created in the failed transaction should have been rolled back"
        )
        try self.assertNobodyHoldsTheLock()
    }


    public final func testFailingStatementInBodyLeavesNoLock() throws {
        XCTAssertThrowsError(
            try DBMSMockProvider.transaction { connection in
                try connection.run("INSERT INTO a_table_that_does_not_exist VALUES (1)")
                return .commit
            }
        )

        XCTAssertFalse(try DBMSMockProvider.openDB(caller: #function).isInTransaction)
        try self.assertNobodyHoldsTheLock()
    }


    /// A transaction begun outside `transaction` (a raw `BEGIN`) and never ended would keep the shared connection,
    /// and the database, locked for the rest of the process. The next `transaction` drops that connection.
    public final func testLeakedRawTransactionIsDroppedAndItsLockReleased() throws {
        weak var leakedConnection: Connection?

        do {
            let leaked = try DBMSMockProvider.openDB(caller: #function)
            leakedConnection = leaked
            try leaked.run("BEGIN EXCLUSIVE TRANSACTION")
        }

        XCTAssertThrowsError(try DBMSMockProvider.transaction { _ in .commit })

        // Dropped from the cache and, with nobody else holding it, closed: closing rolled back its transaction.
        XCTAssertNil(leakedConnection, "The leaked connection should have been dropped and closed")

        let fresh = try DBMSMockProvider.openDB(caller: #function)
        XCTAssertFalse(fresh.isInTransaction)

        var ran = false
        try DBMSMockProvider.transaction { _ in
            ran = true
            return .rollback
        }

        XCTAssertTrue(ran)
        try self.assertNobodyHoldsTheLock()
    }


    public final func testIdleSharedConnectionHoldsNoLock() throws {
        let connection = try DBMSMockProvider.openDB(caller: #function)
        _ = try connection.scalar("SELECT COUNT(*) FROM sqlite_master")

        // Start a read and abandon it half way. While the statement lives it holds a read lock, as in any SQLite
        // connection; once released, the lock goes with it.
        do {
            let statement = try connection.prepare("SELECT name FROM sqlite_master")
            _ = try statement.failableNext()
        }

        try self.assertNobodyHoldsTheLock()
    }


    // MARK: - Process death

    #if os(macOS)
    /// A process that dies in the middle of a write transaction, as on a crash, loses its file locks with its file
    /// descriptors, and its half-written changes are rolled back from the hot journal by the next connection.
    public final func testAProcessKilledWhileHoldingTheLockLeavesNoLockBehind() throws {
        let path = try Self.makeTemporaryDatabase(named: #function)
        defer { _ = try? DBMSMockProvider.closeDB(path: path) }

        do {
            let setup = try Connection(path)
            try setup.run("CREATE TABLE items(x)")
        }

        let sqlite = Process()
        sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        sqlite.arguments = [path]
        let input = Pipe()
        let output = Pipe()
        sqlite.standardInput = input
        sqlite.standardOutput = output
        try sqlite.run()

        defer {
            if sqlite.isRunning { sqlite.terminate() }
        }

        input.fileHandleForWriting.write(Data("BEGIN EXCLUSIVE;\nINSERT INTO items VALUES (1);\nSELECT 'holding';\n".utf8))
        try Self.waitForLine("holding", in: output, timeout: 5)

        // While the other process is alive, its exclusive lock keeps everybody else out.
        let bystander = try Connection(path)
        XCTAssertThrowsError(try bystander.run("BEGIN EXCLUSIVE"), "The other process should hold the lock") { error in
            XCTAssertTrue("\(error)".lowercased().contains("locked"), "Expected SQLITE_BUSY, got \(error)")
        }

        // Crash it: no COMMIT, no ROLLBACK, no close.
        kill(sqlite.processIdentifier, SIGKILL)
        sqlite.waitUntilExit()
        XCTAssertEqual(sqlite.terminationReason, .uncaughtSignal)

        // The shared connection to the same file gets the lock at once, and the killed insert is gone.
        let shared = try DBMSMockProvider.openDB(path: path, caller: #function)
        shared.busyTimeout = 0
        var rowsAfterCrash: Int64?

        try shared.transaction(.exclusive) {
            rowsAfterCrash = try shared.scalar("SELECT COUNT(*) FROM items") as? Int64
        }

        XCTAssertEqual(rowsAfterCrash, 0, "The insert of the killed process should have been rolled back")
        XCTAssertFalse(shared.isInTransaction)
    }
    #endif


    // MARK: - Helpers

    /// Checks from a separate connection, which does not wait for locks, that the database is not locked.
    private func assertNobodyHoldsTheLock(file: StaticString = #filePath, line: UInt = #line) throws {
        guard let path = DBMSMockProvider.getDBPath() else { return XCTFail("No database", file: file, line: line) }

        let probe = try Connection(path)
        probe.busyTimeout = 0

        XCTAssertNoThrow(try probe.run("BEGIN EXCLUSIVE"), "Another connection should get the lock at once", file: file, line: line)
        _ = try? probe.run("ROLLBACK")
    }


    private static func makeTemporaryDatabase(named name: String) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ZTronTransactionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = name.filter { $0.isLetter || $0.isNumber }
        return directory.appendingPathComponent("\(fileName).sqlite3").path
    }


    private static func waitForLine(_ expected: String, in pipe: Pipe, timeout: TimeInterval) throws {
        let received = LockedBox<String>()
        let found = DispatchSemaphore(value: 0)

        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = String(decoding: handle.availableData, as: UTF8.self)
            let text = (received.value ?? "") + chunk
            received.set(text)

            if text.contains(expected) {
                found.signal()
            }
        }

        defer { pipe.fileHandleForReading.readabilityHandler = nil }

        if found.wait(timeout: .now() + timeout) == .timedOut {
            throw SQLQueryError.genericError(reason: "Timed out waiting for \"\(expected)\", got: \(received.value ?? "")")
        }
    }
}


private final class LockedCounter: @unchecked Sendable {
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


private final class LockedBox<T>: @unchecked Sendable {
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
}
