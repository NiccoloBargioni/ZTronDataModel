import Foundation
@preconcurrency import SQLite

/// Process-wide registry that keeps exactly one `Connection` per database file.
///
/// The first request for a database opens and configures a connection; every later request for the same file gets
/// that same instance back. One connection per process means two parts of the app can no longer contend for the
/// file lock through two different connections (the cause of the `database is locked` failures that
/// `busyTimeout` used to paper over). Concurrent use of the shared connection is serialized by the connection
/// itself: SQLite.swift runs every statement on the connection's serial queue, and
/// `Connection.transaction(_:block:)` keeps that queue for the whole transaction, so another thread waits for the
/// transaction to end instead of interleaving its statements with it.
///
/// ## Locks
///
/// SQLite takes a file lock only while a statement or a transaction is running; an idle connection in autocommit
/// mode holds none. So keeping the connection open for the life of the process does not keep the database locked.
/// What does keep it locked is a transaction that never ends, so `DBMSService.transaction` makes sure every exit
/// path (commit, rollback, thrown error, failed rollback) leaves the shared connection out of its transaction, and
/// discards the connection when it cannot.
///
/// When the process ends, for any reason (a normal exit, a crash, `SIGKILL`, a jetsam kill), the kernel releases
/// the POSIX advisory locks SQLite holds on the file together with the file descriptors. A write transaction that
/// was interrupted leaves a hot journal that the next connection to open the file rolls back. No lock survives the
/// process. When the app is about to terminate normally, the cache also drops its connections, so they close as
/// soon as nothing else uses them.
internal final class DBConnectionCache: @unchecked Sendable {
    internal static let shared = DBConnectionCache()

    /// Seconds a statement waits for a lock held by another connection (another process, or a connection opened
    /// outside this cache) before it fails with `SQLITE_BUSY`.
    internal static let busyTimeout: Double = 5

    private struct Entry {
        let connection: Connection
        /// Identity of the file the connection was opened on, used to notice the file being deleted or replaced.
        let fileIdentity: FileIdentity?
    }

    private struct FileIdentity: Equatable {
        let device: UInt64
        let inode: UInt64
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var terminationObservers: [NSObjectProtocol] = []

    private init() { }

    /// Returns the connection to the database at `path`, opening and configuring it only the first time.
    ///
    /// If the file at `path` was deleted or replaced since the connection was opened (for example by copying a
    /// prepopulated database over it), the stale connection is dropped and a new one is opened on the current file.
    internal func connection(at path: String, caller: String) throws -> Connection {
        let key = Self.key(for: path)

        self.lock.lock()
        defer { self.lock.unlock() }

        if let entry = self.entries[key] {
            if entry.fileIdentity == nil || entry.fileIdentity == Self.fileIdentity(at: path) {
                return entry.connection
            }

            self.entries[key] = nil
        }

        let connection = try Self.makeConnection(at: path, caller: caller)
        self.entries[key] = Entry(connection: connection, fileIdentity: Self.fileIdentity(at: path))
        self.registerTerminationObserversIfNeeded()

        return connection
    }

    /// Whether the cache currently holds a connection to the database at `path`.
    internal func hasConnection(at path: String) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }

        return self.entries[Self.key(for: path)] != nil
    }

    /// Drops the cached connection to the database at `path`, if any.
    ///
    /// When nothing else holds the connection it is closed immediately, and an error closing it is thrown.
    /// Otherwise it closes as soon as the last holder releases it; it is never closed from under a holder, since
    /// using a closed `Connection` traps. The next request for `path` opens a new connection.
    ///
    /// - Returns: `true` if the connection was closed now, `false` if there was none or it is still in use.
    @discardableResult internal func close(at path: String) throws -> Bool {
        self.lock.lock()
        var connection = self.entries.removeValue(forKey: Self.key(for: path))?.connection
        self.lock.unlock()

        return try Self.closeIfUnused(&connection)
    }

    /// Drops every cached connection. See `close(at:)`.
    internal func closeAll() {
        self.lock.lock()
        var connections = self.entries.values.map(\.connection)
        self.entries.removeAll()
        self.lock.unlock()

        while !connections.isEmpty {
            var connection: Connection? = connections.removeLast()
            _ = try? Self.closeIfUnused(&connection)
        }
    }

    /// Drops `connection` from the cache if it is the cached one, so that the next request opens a new
    /// connection. Used when a connection is left in a state it cannot recover from, such as a transaction that
    /// could not be rolled back. Releasing the last reference closes it, and closing rolls back any open
    /// transaction and releases its locks.
    internal func discard(_ connection: Connection) {
        self.lock.lock()
        defer { self.lock.unlock() }

        if let key = self.entries.first(where: { $0.value.connection === connection })?.key {
            self.entries[key] = nil
        }
    }

    // MARK: - Private

    /// Closes `connection` if the caller's reference is the only one, and drops the reference either way.
    private static func closeIfUnused(_ connection: inout Connection?) throws -> Bool {
        defer { connection = nil }

        // A `Statement` keeps a strong reference to its connection, so a uniquely referenced connection has no
        // live statements either, and `close()` cannot fail with SQLITE_BUSY because of them.
        guard isKnownUniquelyReferenced(&connection), let unique = connection else { return false }
        try unique.close()
        return true
    }

    private static func makeConnection(at path: String, caller: String) throws -> Connection {
        do {
            print("dbConnection URL: \(path) opened by \(caller)")

            let connection = try Connection(path)
            connection.busyTimeout = Self.busyTimeout
            connection.foreignKeys = true
            connection.recursiveTriggers = true

            // The pragma setters do not throw, so check that both settings took effect.
            guard connection.foreignKeys, connection.recursiveTriggers else {
                throw SQLQueryError.ioException(reason: "Could not enable foreign_keys and recursive_triggers on \(path)")
            }

            return connection
        } catch {
            throw SQLQueryError.ioException(reason: "Could not open db at \(path): \(error)")
        }
    }

    private static func key(for path: String) -> String {
        guard !path.isEmpty, path != ":memory:", !path.hasPrefix("file:") else { return path }
        return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func fileIdentity(at path: String) -> FileIdentity? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let device = (attributes[.systemNumber] as? NSNumber)?.uint64Value,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value else {
            return nil
        }

        return FileIdentity(device: device, inode: inode)
    }

    /// Must be called with `lock` held.
    private func registerTerminationObserversIfNeeded() {
        guard self.terminationObservers.isEmpty else { return }

        // The raw names of `UIApplication.willTerminateNotification` and `NSApplication.willTerminateNotification`,
        // so that this module needs neither UIKit nor AppKit, nor main-actor isolation to read them.
        let names = [
            Notification.Name("UIApplicationWillTerminateNotification"),
            Notification.Name("NSApplicationWillTerminateNotification"),
        ]

        self.terminationObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                DBConnectionCache.shared.closeAll()
            }
        }
    }
}
