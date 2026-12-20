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
    /// Runs `body` in an exclusive transaction on the shared connection.
    ///
    /// The whole transaction runs on the connection's serial queue, so concurrent transactions (and statements
    /// from other threads) wait for it to finish rather than failing with `database is locked`.
    ///
    /// The transaction locks this service's database only. Every database file has a shared connection of its own,
    /// with its own queue, so other databases (those opened with `openSecondaryDB(dbName:caller:)`, say) stay
    /// available to other threads while it runs.
    ///
    /// - Important: If an exception happens during a transaction, the transaction rolls back and rethrows.
    /// Every exit leaves the shared connection out of its transaction, so no lock outlives the call.
    /// - Important: `body` must not start another transaction on the same database (that throws), and must not wait
    /// for another thread that uses the database: that thread waits for this transaction to end. See
    /// `transaction(dbName:_:_:_:_:)` before nesting a transaction on another database.
    static func transaction(
        _ caller: String = #function,
        _ body: @escaping (_ dbConnection: Connection) throws -> TransactionResult,
        _ didCommit: (() -> Void)? = nil,
        _ didRollback: (() -> Void)? = nil
    ) throws {
        try Self.runTransaction(on: Self.openDB(caller: caller), body, didCommit, didRollback)
    }


    /// Runs `body` in an exclusive transaction on the shared connection to the database named `dbName` in the
    /// documents directory: the connection `openSecondaryDB(dbName:caller:)` returns.
    ///
    /// The transaction locks that database only. Transactions and statements on any other database, this service's
    /// own included, go on in other threads while it runs; on the same database they wait for it, as with
    /// `transaction(_:_:_:_:)`.
    ///
    /// - Important: The same rules as `transaction(_:_:_:_:)` apply. A transaction on another database may run inside
    /// `body`, with two limits. Inside that inner transaction, do not use the outer database's connection: the thread
    /// is on the inner connection's queue, and SQLite.swift stops the process when it is asked to go back to a queue the
    /// thread already holds (starting a transaction on the outer database throws instead). And nest databases in the
    /// same order everywhere: a thread inside A waiting for B while another is inside B waiting for A deadlocks.
    /// - Important: Open other databases this way, not with `ATTACH`: an exclusive transaction locks every database
    /// attached to its connection.
    static func transaction(
        dbName: String,
        _ caller: String = #function,
        _ body: @escaping (_ dbConnection: Connection) throws -> TransactionResult,
        _ didCommit: (() -> Void)? = nil,
        _ didRollback: (() -> Void)? = nil
    ) throws {
        try Self.runTransaction(on: Self.openDB(dbName: dbName, caller: caller), body, didCommit, didRollback)
    }
}


extension DBMSService {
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
    /// a nested call, not a broken connection, and the connection is kept. When a transaction on another connection
    /// sits between the two, the thread runs on that other connection's queue, and SQLite.swift would stop the
    /// process dispatching back to this connection's queue, which the thread already holds; that nested call throws
    /// before it reaches the connection.
    package static func exclusiveTransaction(on dbConnection: Connection, _ block: () throws -> Void) throws {
        let isNested = TransactionNesting.isInside(dbConnection)

        if isNested && !TransactionNesting.isInnermost(dbConnection) {
            throw SQLQueryError.genericError(
                reason: "Cannot start a transaction on \(dbConnection) within a transaction on it: this thread is "
                    + "inside a transaction on another database, itself inside a transaction on \(dbConnection)"
            )
        }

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


    /// What `transaction(_:_:_:_:)` and `transaction(dbName:_:_:_:_:)` do once they have their connection.
    private static func runTransaction(
        on dbConnection: Connection,
        _ body: (_ dbConnection: Connection) throws -> TransactionResult,
        _ didCommit: (() -> Void)?,
        _ didRollback: (() -> Void)?
    ) throws {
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
}


/// The connections the current thread is inside an `exclusiveTransaction` on, innermost last.
///
/// Transactions on different databases can nest, so this is a stack rather than a flag per connection: the innermost
/// entry is the connection whose queue the thread is running on.
private enum TransactionNesting {
    private static let key = "ZTronSQLiteUtilities.TransactionNesting"

    /// The stack of one thread. A class, so that the thread dictionary holds the stack that `enter` and `leave` change.
    private final class Stack {
        var connections: [ObjectIdentifier] = []
    }

    /// The current thread's stack, if it is inside any `exclusiveTransaction`.
    private static var current: Stack? {
        Thread.current.threadDictionary[Self.key] as? Stack
    }

    static func isInside(_ connection: Connection) -> Bool {
        Self.current?.connections.contains(ObjectIdentifier(connection)) ?? false
    }

    static func isInnermost(_ connection: Connection) -> Bool {
        Self.current?.connections.last == ObjectIdentifier(connection)
    }

    static func enter(_ connection: Connection) {
        let stack = Self.current ?? Stack()
        stack.connections.append(ObjectIdentifier(connection))
        Thread.current.threadDictionary[Self.key] = stack
    }

    static func leave(_ connection: Connection) {
        guard let stack = Self.current,
              let index = stack.connections.lastIndex(of: ObjectIdentifier(connection)) else {
            return
        }

        stack.connections.remove(at: index)

        if stack.connections.isEmpty {
            Thread.current.threadDictionary[Self.key] = nil
        }
    }
}
