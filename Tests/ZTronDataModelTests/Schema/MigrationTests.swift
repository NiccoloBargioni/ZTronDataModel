import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel

/// `SchemaMigrator` on databases written by older versions of the package.
///
/// `Tests/Dump/ztron_dump.sqlite3` is such a database: schema version 0, with the original triggers and the original
/// `OUTLINE` CHECK, and real content. Every test works on a copy of it and never touches the bundled file.
final class MigrationTests: XCTestCase {
    /// Triggers that version 1 drops and recreates, or adds (`cascade_master_rename_from_*`).
    private static let replacedTriggers: Set<String> = [
        "cascade_master_delete_from_gallery",
        "cascade_master_delete_from_image",
        "cascade_master_rename_from_gallery",
        "cascade_master_rename_from_image",
        "forbid_attaching_image_to_master",
        "forbid_bounding_circle_on_video",
        "forbid_label_on_video",
        "forbid_master_containing_images",
        "forbid_outline_on_video",
    ]


    func testFreshDatabaseIsCreatedAtTheLatestVersion() throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let dbConnection = try TemporaryDBMSProvider.openDB(caller: #function)

            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), SchemaMigrator.latestVersion)
        }
    }


    func testMigratesDumpToTheSchemaOfAFreshDatabase() throws {
        let expected = try Self.freshSchema()

        try Self.withCopyOfDump { dbConnection in
            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), 0)
            let before = try Self.schema(of: dbConnection)
            let legacyAlterTableBefore = dbConnection.legacyAlterTable

            try TemporaryDBMSProvider.make()
            let after = try Self.schema(of: dbConnection)

            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), SchemaMigrator.latestVersion)
            XCTAssertEqual(dbConnection.legacyAlterTable, legacyAlterTableBefore)
            XCTAssertFalse(dbConnection.isInTransaction)

            // The replaced triggers, and OUTLINE, are now what a fresh database has. The other triggers keep the text of the
            // original hand-written statements, which differs from the builders' text but not in behaviour.
            for name in Self.replacedTriggers.map({ "trigger \($0)" }) + ["table OUTLINE"] {
                XCTAssertNotNil(expected[name])
                XCTAssertEqual(after[name], expected[name], "\(name) differs from a fresh database")
            }
            XCTAssertEqual(after.keys.sorted(), expected.keys.sorted())
            XCTAssertEqual(
                try Self.rows("SELECT tbl_name FROM sqlite_master WHERE name = 'forbid_label_on_video'", in: dbConnection),
                ["LABEL"]
            )

            // The other objects are untouched.
            let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
            XCTAssertEqual(changed, Set(Self.replacedTriggers.map { "trigger \($0)" } + ["table OUTLINE"]))
        }
    }


    /// Apple's SQLite switches legacy_alter_table on, a stock build leaves it off; the rename of OUTLINE works under both,
    /// and the connection's setting is put back.
    func testMigrationWorksWithLegacyAlterTableOff() throws {
        let expected = try Self.freshSchema()

        try Self.withCopyOfDump { dbConnection in
            dbConnection.legacyAlterTable = false
            XCTAssertFalse(dbConnection.legacyAlterTable)

            try TemporaryDBMSProvider.make()

            XCTAssertFalse(dbConnection.legacyAlterTable)
            XCTAssertEqual(try Self.schema(of: dbConnection)["table OUTLINE"], expected["table OUTLINE"])
            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), SchemaMigrator.latestVersion)
        }
    }


    func testMigrationKeepsEveryRow() throws {
        try Self.withCopyOfDump { dbConnection in
            let tables = DomainModel.allTablesCreators.map(\.tableName)
            let contentsBefore = try tables.map { try Self.contents(of: $0, in: dbConnection) }
            XCTAssertGreaterThan(Int(try Self.rows("SELECT COUNT(*) FROM OUTLINE", in: dbConnection)[0]) ?? 0, 0)

            try TemporaryDBMSProvider.make()

            for (table, before) in zip(tables, contentsBefore) {
                XCTAssertEqual(try Self.contents(of: table, in: dbConnection), before, "Rows of \(table) changed")
            }
            XCTAssertEqual(try Self.rows("PRAGMA foreign_key_check", in: dbConnection), [])
            XCTAssertEqual(try Self.rows("PRAGMA integrity_check", in: dbConnection), ["ok"])
        }
    }


    func testMigrationClampsHeightsTheOldCheckAccepted() throws {
        try Self.withCopyOfDump { dbConnection in
            let keys = try Self.rows("SELECT rowid FROM OUTLINE ORDER BY rowid LIMIT 2", in: dbConnection)
            XCTAssertEqual(keys.count, 2)

            // The old CHECK on boundingBoxHeight tests the width, so these heights are accepted.
            try dbConnection.run("UPDATE OUTLINE SET boundingBoxWidth = 0.5, boundingBoxHeight = 3 WHERE rowid = ?", keys[0])
            try dbConnection.run("UPDATE OUTLINE SET boundingBoxWidth = 0.5, boundingBoxHeight = -2 WHERE rowid = ?", keys[1])
            let count = try Self.rows("SELECT COUNT(*) FROM OUTLINE", in: dbConnection)
            let identities = try Self.rows(
                "SELECT image, gallery, tool FROM OUTLINE WHERE rowid IN (?, ?) ORDER BY rowid", in: dbConnection, keys[0], keys[1]
            )

            try TemporaryDBMSProvider.make()

            XCTAssertEqual(try Self.rows("SELECT COUNT(*) FROM OUTLINE", in: dbConnection), count)
            XCTAssertEqual(
                try Self.rows(
                    "SELECT boundingBoxHeight FROM OUTLINE WHERE image || '|' || gallery || '|' || tool = ?",
                    in: dbConnection, identities[0]
                ),
                ["1.0"]
            )
            XCTAssertEqual(
                try Self.rows(
                    "SELECT boundingBoxHeight FROM OUTLINE WHERE image || '|' || gallery || '|' || tool = ?",
                    in: dbConnection, identities[1]
                ),
                ["0.0"]
            )
        }
    }


    func testMigrationLeavesOutOutlinesWhoseImageDoesNotExist() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            try FileManager.default.copyItem(atPath: try Self.dumpPath(), toPath: url.path)

            // A file written with foreign keys off, through a connection of its own.
            do {
                let raw = try Connection(url.path)
                raw.foreignKeys = false
                try raw.run(
                    """
                    INSERT INTO OUTLINE (
                        resourceName, colorHex, isActive, opacity,
                        boundingBoxOriginX, boundingBoxOriginY, boundingBoxWidth, boundingBoxHeight,
                        image, gallery, tab, tool, map, game
                    ) VALUES ('outline', '#FFFFFF', 1, 1, 0, 0, 1, 1, 'missing', 'missing', 'missing', 'missing', 'missing', 'missing')
                    """
                )
            }

            let dbConnection = try TemporaryDBMSProvider.openDB(caller: #function)
            let count = Int(try Self.rows("SELECT COUNT(*) FROM OUTLINE", in: dbConnection)[0])!

            try TemporaryDBMSProvider.make()

            XCTAssertEqual(try Self.rows("SELECT COUNT(*) FROM OUTLINE", in: dbConnection), ["\(count - 1)"])
            XCTAssertEqual(try Self.rows("SELECT COUNT(*) FROM OUTLINE WHERE image = 'missing'", in: dbConnection), ["0"])
            XCTAssertEqual(try Self.rows("PRAGMA foreign_key_check", in: dbConnection), [])
        }
    }


    /// The app deletes a gallery by deleting the root of its subtree. Under version 0 the cascade missed the subtree, which
    /// stayed behind, unreachable; the migration deletes it, and nothing else.
    func testMigrationDeletesGallerySubtreesTheOldCascadeLeftBehind() throws {
        try Self.withCopyOfDump { dbConnection in
            // A gallery with a two-level subtree, named like no other gallery, so the old trigger cascades nowhere.
            guard let root = try Self.rows(
                """
                SELECT S.master, S.tool, S.tab, S.map, S.game
                FROM HAS_SUBGALLERY S JOIN HAS_SUBGALLERY C
                    ON C.master = S.slave AND C.tool = S.tool AND C.tab = S.tab AND C.map = S.map AND C.game = S.game
                WHERE (SELECT COUNT(*) FROM GALLERY WHERE name = S.master) = 1
                ORDER BY 1 LIMIT 1
                """,
                in: dbConnection
            ).first?.split(separator: "|").map(String.init) else {
                return XCTFail("The dump has no uniquely named gallery with a two-level subtree")
            }

            let subtree = Set(try Self.rows(
                """
                WITH RECURSIVE subtree(name) AS (
                    SELECT ?
                    UNION
                    SELECT S.slave FROM HAS_SUBGALLERY S JOIN subtree ON S.master = subtree.name
                    WHERE S.tool = ? AND S.tab = ? AND S.map = ? AND S.game = ?
                )
                SELECT name || '|' || ? || '|' || ? || '|' || ? || '|' || ? FROM subtree
                """,
                in: dbConnection, root[0], root[1], root[2], root[3], root[4], root[1], root[2], root[3], root[4]
            ))
            XCTAssertGreaterThan(subtree.count, 2)

            let galleriesBefore = Set(try Self.rows("SELECT name, tool, tab, map, game FROM GALLERY", in: dbConnection))
            let mediaBefore = try Self.rows("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA", in: dbConnection)
            let mediaOutsideSubtree = Set(mediaBefore.filter { key in
                let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                return !subtree.contains(([parts[1]] + parts[2...5]).joined(separator: "|"))
            })
            XCTAssertLessThan(mediaOutsideSubtree.count, mediaBefore.count, "The subtree should have visual media")

            // Delete the root as DBMS.deleteFirstLevelGalleryForTool does, with the version 0 triggers.
            try dbConnection.run(
                "DELETE FROM GALLERY WHERE name = ? AND tool = ? AND tab = ? AND map = ? AND game = ?",
                root[0], root[1], root[2], root[3], root[4]
            )
            XCTAssertEqual(
                Set(try Self.rows("SELECT name, tool, tab, map, game FROM GALLERY", in: dbConnection)),
                galleriesBefore.subtracting(["\(root.joined(separator: "|"))"]),
                "The version 0 cascade was expected to leave the subtree behind"
            )

            try TemporaryDBMSProvider.make()

            XCTAssertEqual(
                Set(try Self.rows("SELECT name, tool, tab, map, game FROM GALLERY", in: dbConnection)),
                galleriesBefore.subtracting(subtree)
            )
            XCTAssertEqual(
                Set(try Self.rows("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA", in: dbConnection)),
                mediaOutsideSubtree
            )
            XCTAssertEqual(try Self.rows(Self.orphanedSubgalleriesQuery, in: dbConnection), ["0"])
            XCTAssertEqual(try Self.rows("PRAGMA foreign_key_check", in: dbConnection), [])
        }
    }


    /// Same as for galleries, for an image and its variants.
    func testMigrationDeletesImageVariantsTheOldCascadeLeftBehind() throws {
        try Self.withCopyOfDump { dbConnection in
            // An image with variants, named like no other visual media, so the old trigger cascades nowhere.
            guard let root = try Self.rows(
                """
                SELECT V.master, V.gallery, V.tool, V.tab, V.map, V.game
                FROM IMAGE_VARIANT V
                WHERE (SELECT COUNT(*) FROM VISUAL_MEDIA WHERE name = V.master) = 1
                ORDER BY 1 LIMIT 1
                """,
                in: dbConnection
            ).first?.split(separator: "|").map(String.init) else {
                return XCTFail("The dump has no uniquely named image with variants")
            }
            let scope = root[1...5].joined(separator: "|")

            let subtree = Set(try Self.rows(
                """
                WITH RECURSIVE subtree(name) AS (
                    SELECT ?
                    UNION
                    SELECT V.slave FROM IMAGE_VARIANT V JOIN subtree ON V.master = subtree.name
                    WHERE V.gallery = ? AND V.tool = ? AND V.tab = ? AND V.map = ? AND V.game = ?
                )
                SELECT name || '|' || ? FROM subtree
                """,
                in: dbConnection, root[0], root[1], root[2], root[3], root[4], root[5], scope
            ))
            XCTAssertGreaterThan(subtree.count, 1)

            let mediaBefore = Set(try Self.rows("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA", in: dbConnection))

            try dbConnection.run(
                "DELETE FROM VISUAL_MEDIA WHERE name = ? AND gallery = ? AND tool = ? AND tab = ? AND map = ? AND game = ?",
                root[0], root[1], root[2], root[3], root[4], root[5]
            )
            XCTAssertEqual(
                Set(try Self.rows("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA", in: dbConnection)),
                mediaBefore.subtracting(["\(root.joined(separator: "|"))"]),
                "The version 0 cascade was expected to leave the variants behind"
            )

            try TemporaryDBMSProvider.make()

            XCTAssertEqual(
                Set(try Self.rows("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA", in: dbConnection)),
                mediaBefore.subtracting(subtree)
            )
            XCTAssertEqual(
                try Self.rows(
                    """
                    SELECT COUNT(*) FROM IMAGE_VARIANT V WHERE NOT EXISTS (
                        SELECT 1 FROM VISUAL_MEDIA M
                        WHERE M.name = V.master AND M.gallery = V.gallery AND M.tool = V.tool
                            AND M.tab = V.tab AND M.map = V.map AND M.game = V.game
                    )
                    """,
                    in: dbConnection
                ),
                ["0"]
            )
            XCTAssertEqual(try Self.rows("PRAGMA foreign_key_check", in: dbConnection), [])
        }
    }


    /// The app calls `make()` on every app version change so that tables added by later versions get created on existing
    /// databases. A table missing from a database stands for one that a later version added.
    func testMakeCreatesTablesAddedByALaterVersion() throws {
        let expected = try Self.freshSchema()

        // A database at version 0 that predates the table: the table is created, and the migration runs as well.
        try Self.withCopyOfDump { dbConnection in
            try dbConnection.run("DROP TABLE HAS_SUBMAP")
            XCTAssertNil(try Self.schema(of: dbConnection)["table HAS_SUBMAP"])

            try TemporaryDBMSProvider.make()

            XCTAssertEqual(try Self.schema(of: dbConnection)["table HAS_SUBMAP"], expected["table HAS_SUBMAP"])
            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), SchemaMigrator.latestVersion)
            XCTAssertEqual(
                try Self.schema(of: dbConnection)["trigger cascade_master_delete_from_gallery"],
                expected["trigger cascade_master_delete_from_gallery"]
            )
        }

        // A database already at the latest version, as after this release: a later version that only adds tables does
        // not need a migration, `make()` creates them and leaves everything else alone.
        try Self.withCopyOfDump { dbConnection in
            try TemporaryDBMSProvider.make()
            try dbConnection.run("DROP TABLE HAS_SUBMAP")
            try dbConnection.run("DROP TABLE GALLERY_SEARCH_TOKEN")
            let contentsBefore = try Self.contents(of: "GALLERY", in: dbConnection)

            try TemporaryDBMSProvider.make()

            let after = try Self.schema(of: dbConnection)
            XCTAssertEqual(after["table HAS_SUBMAP"], expected["table HAS_SUBMAP"])
            XCTAssertEqual(after["table GALLERY_SEARCH_TOKEN"], expected["table GALLERY_SEARCH_TOKEN"])
            XCTAssertEqual(try Self.contents(of: "GALLERY", in: dbConnection), contentsBefore)
            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), SchemaMigrator.latestVersion)
        }
    }


    func testMigrationRunsOnce() throws {
        try Self.withCopyOfDump { dbConnection in
            try TemporaryDBMSProvider.make()
            let schemaAfterMigration = try Self.schema(of: dbConnection)

            try TemporaryDBMSProvider.make()

            XCTAssertEqual(try Self.schema(of: dbConnection), schemaAfterMigration)
            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), SchemaMigrator.latestVersion)
        }
    }


    func testDatabaseFromANewerVersionIsLeftAlone() throws {
        try Self.withCopyOfDump { dbConnection in
            let newerVersion = SchemaMigrator.latestVersion + 1
            try dbConnection.run("PRAGMA user_version = \(newerVersion)")
            let schemaBefore = try Self.schema(of: dbConnection)

            XCTAssertNoThrow(try TemporaryDBMSProvider.make())

            XCTAssertEqual(try Self.schema(of: dbConnection), schemaBefore)
            XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), newerVersion)
        }
    }


    func testMigratedDumpEnforcesTheFixedTriggers() throws {
        try Self.withCopyOfDump { dbConnection in
            try TemporaryDBMSProvider.make()

            // A gallery with a two-level subtree, and the size of that subtree.
            guard let root = try Self.rows(
                """
                SELECT S.master || '|' || S.tool || '|' || S.tab || '|' || S.map || '|' || S.game
                FROM HAS_SUBGALLERY S JOIN HAS_SUBGALLERY C
                    ON C.master = S.slave AND C.tool = S.tool AND C.tab = S.tab AND C.map = S.map AND C.game = S.game
                ORDER BY 1 LIMIT 1
                """,
                in: dbConnection
            ).first else {
                return XCTFail("The dump has no gallery with a two-level subtree")
            }
            let key = root.split(separator: "|").map(String.init)
            let subtreeCount = try Self.rows(
                """
                WITH RECURSIVE subtree(name) AS (
                    SELECT ?
                    UNION
                    SELECT S.slave FROM HAS_SUBGALLERY S JOIN subtree ON S.master = subtree.name
                    WHERE S.tool = ? AND S.tab = ? AND S.map = ? AND S.game = ?
                )
                SELECT COUNT(*) FROM subtree
                """,
                in: dbConnection, key[0], key[1], key[2], key[3], key[4]
            )
            let galleryCount = Int(try Self.rows("SELECT COUNT(*) FROM GALLERY", in: dbConnection)[0])!

            try dbConnection.run(
                "DELETE FROM GALLERY WHERE name = ? AND tool = ? AND tab = ? AND map = ? AND game = ?",
                key[0], key[1], key[2], key[3], key[4]
            )

            XCTAssertEqual(
                try Self.rows("SELECT COUNT(*) FROM GALLERY", in: dbConnection),
                ["\(galleryCount - Int(subtreeCount[0])!)"]
            )
            XCTAssertEqual(
                try Self.rows(Self.orphanedSubgalleriesQuery, in: dbConnection),
                ["0"]
            )
        }
    }


    // MARK: - Helpers

    /// The number of `HAS_SUBGALLERY` rows whose master is not in `GALLERY`.
    private static let orphanedSubgalleriesQuery = """
        SELECT COUNT(*) FROM HAS_SUBGALLERY S WHERE NOT EXISTS (
            SELECT 1 FROM GALLERY G
            WHERE G.name = S.master AND G.tool = S.tool AND G.tab = S.tab AND G.map = S.map AND G.game = S.game
        )
        """

    private static func dumpPath() throws -> String {
        guard let path = DBMSMockProvider.getDBPath() else {
            throw XCTSkip("Could not find ztron_dump.sqlite3 in the test bundle.")
        }
        return path
    }


    /// Runs `body` on the shared connection to a temporary copy of the dump.
    private static func withCopyOfDump(_ body: (_ dbConnection: Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            try FileManager.default.copyItem(atPath: try Self.dumpPath(), toPath: url.path)
            try body(try TemporaryDBMSProvider.openDB(caller: #function))
        }
    }


    /// `"type name" -> sql` of every table, index and trigger of a database `make()` creates from nothing.
    private static func freshSchema() throws -> [String: String] {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            return try Self.schema(of: try TemporaryDBMSProvider.openDB(caller: #function))
        }
    }


    /// `"type name" -> sql` of every table, index and trigger.
    private static func schema(of dbConnection: Connection) throws -> [String: String] {
        let rows = try dbConnection.prepare("SELECT type || ' ' || name, IFNULL(sql, '') FROM sqlite_master")
        var schema: [String: String] = [:]
        for row in rows {
            schema[row[0] as! String] = row[1] as? String
        }
        return schema
    }


    /// Every row of `table`, one string per row, sorted (a rebuilt table can return its rows in another order).
    private static func contents(of table: String, in dbConnection: Connection) throws -> [String] {
        try Self.rows("SELECT * FROM \"\(table)\"", in: dbConnection).sorted()
    }


    private static func rows(_ query: String, in dbConnection: Connection, _ bindings: Binding?...) throws -> [String] {
        try dbConnection.prepare(query, bindings).map { row in
            row.map { value in value.map { "\($0)" } ?? "NULL" }.joined(separator: "|")
        }
    }
}
