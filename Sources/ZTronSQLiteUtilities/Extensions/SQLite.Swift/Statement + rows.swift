import Foundation
@preconcurrency import SQLite

public extension Connection {
    /// Runs the typed `query` to the end and returns every row, as one atomic read.
    ///
    /// The connection is shared by every thread of the process. SQLite.swift serializes it one step at a time, so a
    /// statement iterated lazily (`prepare(query).map`) lets another thread's whole transaction run, and commit,
    /// between two of its rows: the read would mix rows from before and after that commit. Here all the steps run
    /// inside one savepoint, which keeps the connection's queue for the whole read, so no other thread's statements
    /// can interleave. Inside a caller's transaction the savepoint nests; outside one, it is a read transaction of
    /// its own.
    ///
    /// Unlike the lazy sequence, whose iterator traps on a failed step, this throws the error.
    func readAll(_ query: QueryType) throws -> [Row] {
        var rows: [Row] = []

        try self.savepoint {
            let iterator = try self.prepareRowIterator(query)

            while let row = try iterator.failableNext() {
                rows.append(row)
            }
        }

        return rows
    }
}


package extension Connection {
    /// `readAll(_:)` followed by `decode` on every row; any error is reported as `SQLQueryError.genericError`, as
    /// the hand-written readers this replaced did.
    func readRows<T>(
        _ query: QueryType,
        decode: (Row) throws -> T
    ) throws -> [T] {
        do {
            return try self.readAll(query).map(decode)
        } catch let error as SQLQueryError {
            throw error
        } catch {
            throw SQLQueryError.genericError(reason: "\(error)")
        }
    }
}
