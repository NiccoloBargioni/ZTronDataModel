import Foundation
@preconcurrency import SQLite

public protocol DBMSService {
    static var DB_NAME: String { get }

    /// Returns the connection to this service's database.
    ///
    /// The connection is opened the first time and reused by every later call, so all the callers in the process
    /// share one connection. Do not close it yourself; call `closeDB()` instead.
    static func openDB(caller: String) throws -> Connection
}

public enum TransactionResult {
    case commit
    case rollback
}

/// Thrown from inside `Connection.transaction` to make SQLite.swift roll back when the body asks for it.
private struct RollbackRequested: Error { }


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


    /// Runs `body` in an exclusive transaction on the shared connection.
    ///
    /// The whole transaction runs on the connection's serial queue, so concurrent transactions (and statements
    /// from other threads) wait for it to finish rather than failing with `database is locked`.
    ///
    /// - Important: If an exception happens during a transaction, the transaction rolls back and rethrows.
    /// Every exit leaves the shared connection out of its transaction, so no lock outlives the call.
    /// - Important: `body` must not start another transaction (that throws), and must not wait for another
    /// thread that uses the database: that thread waits for this transaction to end.
    static func transaction(
        _ caller: String = #function,
        _ body: @escaping (_ dbConnection: Connection) throws -> TransactionResult,
        _ didCommit: (() -> Void)? = nil,
        _ didRollback: (() -> Void)? = nil
    ) throws {
        let dbConnection = try Self.openDB(caller: caller)
        var transactionBegun: Bool = false

        do {
            try Self.exclusiveTransaction(on: dbConnection) {
                transactionBegun = true

                if try body(dbConnection) == .rollback {
                    throw RollbackRequested()
                }
            }
        } catch is RollbackRequested {
            didRollback?()
            return
        } catch {
            if transactionBegun {
                didRollback?()
            }

            throw error
        }

        didCommit?()
    }


    /// `Connection.transaction(.exclusive)`, plus the guarantee that the shared connection is not left in a
    /// transaction, which would keep the database locked for the rest of the process.
    ///
    /// SQLite.swift rolls back when the block or the commit fails, and stays in the transaction only if that
    /// rollback fails too. A `BEGIN` can also fail because the connection is already in a transaction that was
    /// started outside this method (a raw `BEGIN`) and never ended. In both cases the connection is dropped from
    /// the cache: the next caller gets a new connection, and this one closes, which rolls its transaction back and
    /// releases its locks, as soon as its last holder releases it.
    ///
    /// A `BEGIN` that fails because this thread is already inside `exclusiveTransaction` on the same connection is
    /// a nested call, not a broken connection, and the connection is kept.
    private static func exclusiveTransaction(on dbConnection: Connection, _ block: () throws -> Void) throws {
        let isNested = TransactionNesting.isInside(dbConnection)
        var transactionBegun = false

        do {
            try dbConnection.transaction(.exclusive) {
                transactionBegun = true
                TransactionNesting.enter(dbConnection)
                defer { TransactionNesting.leave(dbConnection) }

                try block()
            }
        } catch {
            if (transactionBegun || !isNested) && dbConnection.isInTransaction {
                // If another thread began its own transaction in the meantime, this drops a healthy connection,
                // which costs a reopen and nothing else.
                DBConnectionCache.shared.discard(dbConnection)
            }

            throw error
        }
    }
}


/// Which connections the current thread is inside an `exclusiveTransaction` on.
private enum TransactionNesting {
    private static func key(_ connection: Connection) -> String {
        "ZTronDataModel.TransactionNesting.\(UInt(bitPattern: ObjectIdentifier(connection).hashValue))"
    }

    static func isInside(_ connection: Connection) -> Bool {
        (Thread.current.threadDictionary[Self.key(connection)] as? Int ?? 0) > 0
    }

    static func enter(_ connection: Connection) {
        let key = Self.key(connection)
        Thread.current.threadDictionary[key] = (Thread.current.threadDictionary[key] as? Int ?? 0) + 1
    }

    static func leave(_ connection: Connection) {
        let key = Self.key(connection)
        let depth = (Thread.current.threadDictionary[key] as? Int ?? 1) - 1
        Thread.current.threadDictionary[key] = depth > 0 ? depth : nil
    }
}
