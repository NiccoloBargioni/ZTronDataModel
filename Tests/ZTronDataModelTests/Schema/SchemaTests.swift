import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel

/// Checks the schema that `DBMSService.make()` writes to an empty database.
///
/// The reference is `Tests/Dump/ztron_dump.sqlite3`, whose schema is the one the original `CREATE TABLE` statements
/// (before the schema builder rewrite) produce on an empty database, column by column, key by key and index by index.
/// Declared column types are compared by their SQLite type affinity: the builder declares `INTEGER` where the
/// original statements declared `INT`, which is the same affinity.
final class SchemaTests: XCTestCase {
    private static let expectedTables: [String] = [
        "BOUNDING_CIRCLE",
        "GALLERY",
        "GALLERY_SEARCH_TOKEN",
        "GAME",
        "HAS_SUBGALLERY",
        "HAS_SUBMAP",
        "IMAGE_VARIANT",
        "LABEL",
        "MAP",
        "OUTLINE",
        "STUDIO",
        "TAB",
        "TOOL",
        "VISUAL_MEDIA",
    ]


    func testMakeSucceedsOnFreshDatabase() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

            XCTAssertNoThrow(try TemporaryDBMSProvider.make())
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }


    func testMakeIsIdempotent() throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let dbConnection = try TemporaryDBMSProvider.openDB(caller: #function)
            let schemaAfterFirstMake = try Self.schemaObjects(of: dbConnection)

            XCTAssertNoThrow(try TemporaryDBMSProvider.make())

            XCTAssertEqual(try Self.schemaObjects(of: dbConnection), schemaAfterFirstMake)
            XCTAssertFalse(dbConnection.isInTransaction)
        }
    }


    func testFreshSchemaHasExactlyTheExpectedTables() throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let dbConnection = try TemporaryDBMSProvider.openDB(caller: #function)

            XCTAssertEqual(try Self.tableNames(of: dbConnection), Self.expectedTables)
            XCTAssertEqual(DomainModel.allTablesCreators.count, Self.expectedTables.count)
        }
    }


    func testFreshSchemaMatchesDumpSchema() throws {
        guard let dumpPath = DBMSMockProvider.getDBPath() else {
            return XCTFail("Could not find ztron_dump.sqlite3 in the test bundle.")
        }

        // A connection of its own, read only, so that this test never writes to the shared dump.
        let dump = try Connection(dumpPath, readonly: true)
        let expected = try Self.tableSchemas(of: dump)
        XCTAssertEqual(expected.keys.sorted(), Self.expectedTables)

        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let actual = try Self.tableSchemas(of: try TemporaryDBMSProvider.openDB(caller: #function))

            XCTAssertEqual(actual.keys.sorted(), expected.keys.sorted())

            for table in Self.expectedTables {
                XCTAssertEqual(actual[table], expected[table], "Schema of \(table) differs from the dump")
            }
        }
    }


    // MARK: - Schema description

    /// `type|name|tbl_name` of every table, index and trigger in the database.
    private static func schemaObjects(of dbConnection: Connection) throws -> [String] {
        return try dbConnection.prepare(
            "SELECT type, name, tbl_name FROM sqlite_master ORDER BY type, name"
        ).map { row in
            row.map { Self.describe($0) }.joined(separator: "|")
        }
    }


    private static func tableNames(of dbConnection: Connection) throws -> [String] {
        return try dbConnection.prepare(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        ).compactMap { row in
            row[0] as? String
        }
    }


    /// For each table, the rows of `PRAGMA table_info`, `PRAGMA foreign_key_list`, `PRAGMA index_list` and
    /// `PRAGMA index_info` of each index, one string per row. Declared types are reduced to their affinity.
    private static func tableSchemas(of dbConnection: Connection) throws -> [String: [String]] {
        var schemas: [String: [String]] = [:]

        for table in try Self.tableNames(of: dbConnection) {
            var lines: [String] = []

            for row in try dbConnection.prepare("PRAGMA table_info(\(table.quoted))") {
                // cid, name, type, notnull, dflt_value, pk
                lines.append(
                    "column cid=\(describe(row[0])) name=\(describe(row[1])) affinity=\(Self.affinity(of: row[2] as? String)) " +
                    "notnull=\(describe(row[3])) default=\(describe(row[4])) pk=\(describe(row[5]))"
                )
            }

            for row in try dbConnection.prepare("PRAGMA foreign_key_list(\(table.quoted))") {
                // id, seq, table, from, to, on_update, on_delete, match
                lines.append("foreign_key " + row.map { Self.describe($0) }.joined(separator: " "))
            }

            for row in try dbConnection.prepare("PRAGMA index_list(\(table.quoted))") {
                // seq, name, unique, origin, partial
                let indexName = describe(row[1])
                lines.append("index name=\(indexName) unique=\(describe(row[2])) origin=\(describe(row[3])) partial=\(describe(row[4]))")

                for column in try dbConnection.prepare("PRAGMA index_info(\(indexName.quoted))") {
                    // seqno, cid, name
                    lines.append("  index_info " + column.map { Self.describe($0) }.joined(separator: " "))
                }
            }

            schemas[table] = lines
        }

        return schemas
    }


    /// The type affinity SQLite gives a column declared with `declaredType`
    /// (https://www.sqlite.org/datatype3.html#determination_of_column_affinity).
    private static func affinity(of declaredType: String?) -> String {
        let type = (declaredType ?? "").uppercased()

        if type.contains("INT") { return "INTEGER" }
        if type.contains("CHAR") || type.contains("CLOB") || type.contains("TEXT") { return "TEXT" }
        if type.isEmpty || type.contains("BLOB") { return "BLOB" }
        if type.contains("REAL") || type.contains("FLOA") || type.contains("DOUB") { return "REAL" }
        return "NUMERIC"
    }


    private static func describe(_ value: Binding?) -> String {
        guard let value else { return "NULL" }
        return "\(value)"
    }
}


private extension String {
    /// The string as an SQL identifier in double quotes.
    var quoted: String {
        "\"" + self.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
