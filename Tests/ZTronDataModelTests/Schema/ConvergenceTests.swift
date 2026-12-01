import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel

/// Proves that a production database migrated by `SchemaMigrator` and a database created from nothing by `make()` (a user
/// who installs the app after the release) end up the same.
///
/// The production database is `Tests/Dump/ztron_dump.sqlite3`, a real slice of a production database at schema version 0.
/// The two schemas are compared three ways:
///
/// 1. Structure: tables, columns, declared affinities, `NOT NULL`, defaults, primary and foreign keys with their actions,
///    indexes, `CHECK` constraints, and triggers with their table, timing and event.
/// 2. Data: the fresh schema accepts every production row, and holds it unchanged.
/// 3. Behaviour: the same sequence of operations, chosen from the production data, gives the same outcome (rows changed or
///    exact error) and leaves the same rows in both databases, after every step. `MigratedDumpTriggerTests` adds every
///    `TriggerTests` case, run on the migrated schema.
///
/// The SQL text of the objects the migration did not touch differs between the two databases: the dump has the original
/// hand-written statements, a fresh database the builders' output. That is why the comparison is structural and
/// behavioural rather than textual. The objects the migration writes have the same text in both (`MigrationTests`).
final class ConvergenceTests: XCTestCase {

    func testMigratedAndFreshSchemasAreStructurallyIdentical() throws {
        try Self.withMigratedAndFreshDatabases { migrated, fresh in
            let migratedSchema = try Self.structure(of: migrated)
            let freshSchema = try Self.structure(of: fresh)

            XCTAssertGreaterThan(migratedSchema.count, 100)
            XCTAssertEqual(migratedSchema.filter { $0.hasPrefix("trigger ") }.count, 15)
            XCTAssertEqual(migratedSchema.filter { $0.contains(" check ") }.count, 14)

            // Line by line, so that a failure names the line that differs.
            for line in Set(migratedSchema).symmetricDifference(freshSchema).sorted() {
                XCTFail("\(migratedSchema.contains(line) ? "Only in migrated" : "Only in fresh"): \(line)")
            }
            XCTAssertEqual(migratedSchema, freshSchema)
        }
    }


    func testFreshDatabaseHoldsEveryProductionRowUnchanged() throws {
        try Self.withMigratedAndFreshDatabases { migrated, fresh in
            try Self.copyRows(from: migrated, into: fresh)

            for table in Self.tables {
                XCTAssertEqual(
                    try Self.contents(of: table, in: fresh),
                    try Self.contents(of: table, in: migrated),
                    "Rows of \(table) differ"
                )
            }
            XCTAssertGreaterThan(try Self.contents(of: "VISUAL_MEDIA", in: fresh).count, 2000)
            XCTAssertEqual(try Self.rows("PRAGMA foreign_key_check", in: fresh), [])
        }
    }


    func testMigratedAndFreshDatabasesBehaveIdenticallyOnProductionData() throws {
        try Self.withMigratedAndFreshDatabases { migrated, fresh in
            try Self.copyRows(from: migrated, into: fresh)

            var refusals = 0

            /// Runs `operation` on both databases and checks that it has the same outcome and leaves the same rows.
            /// `choose` picks the operation's arguments from the current rows; both databases hold the same rows, so it
            /// reads the migrated one.
            func step(
                _ name: String,
                expectRefusal: Bool = false,
                choose: (Connection) throws -> [String]?,
                _ operation: (Connection, [String]) throws -> Void
            ) throws {
                guard let arguments = try choose(migrated) else {
                    return XCTFail("\(name): the production data offers no candidate")
                }

                // Rows changed, triggers and foreign key actions included.
                func outcome(_ dbConnection: Connection) -> String {
                    let changesBefore = dbConnection.totalChanges
                    do {
                        try operation(dbConnection, arguments)
                        return "ok, \(dbConnection.totalChanges - changesBefore) changes"
                    } catch {
                        return "error: \(error), after \(dbConnection.totalChanges - changesBefore) changes"
                    }
                }

                let migratedOutcome = outcome(migrated)
                let freshOutcome = outcome(fresh)

                XCTAssertEqual(migratedOutcome, freshOutcome, "\(name): outcomes differ")
                XCTAssertEqual(migratedOutcome.hasPrefix("error: "), expectRefusal, "\(name): \(migratedOutcome)")
                if expectRefusal { refusals += 1 }

                for table in Self.tables {
                    XCTAssertEqual(
                        try Self.contents(of: table, in: migrated),
                        try Self.contents(of: table, in: fresh),
                        "\(name): rows of \(table) differ afterwards"
                    )
                }
            }

            // MARK: Renames, through the CRUD calls the app uses

            try step("rename a master gallery", choose: { db in
                try Self.firstRow("SELECT master, tool, tab, map, game FROM HAS_SUBGALLERY ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try CRUD.updateGalleryName(
                    for: db, newGalleryName: key[0] + ".renamed", gallery: key[0], tool: key[1], tab: key[2], map: key[3], game: key[4]
                )
            }

            try step("rename a gallery that has a namesake under another tool", choose: { db in
                try Self.firstRow(
                    """
                    SELECT name, tool, tab, map, game FROM GALLERY
                    WHERE name IN (SELECT name FROM GALLERY GROUP BY name HAVING COUNT(*) > 1)
                    ORDER BY 1, 2 LIMIT 1
                    """,
                    in: db
                )
            }) { db, key in
                try CRUD.updateGalleryName(
                    for: db, newGalleryName: key[0] + ".renamed", gallery: key[0], tool: key[1], tab: key[2], map: key[3], game: key[4]
                )
            }

            try step("rename a master image", choose: { db in
                try Self.firstRow("SELECT master, gallery, tool, tab, map, game FROM IMAGE_VARIANT ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try CRUD.updateVisualMediaName(
                    for: db, newName: key[0] + ".renamed", currentName: key[0],
                    gallery: key[1], tool: key[2], tab: key[3], map: key[4], game: key[5]
                )
            }

            // MARK: Deletes

            try step("delete the renamed master gallery", choose: { db in
                try Self.firstRow("SELECT name, tool, tab, map, game FROM GALLERY WHERE name LIKE '%.renamed' ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try db.run("DELETE FROM GALLERY WHERE name = ? AND tool = ? AND tab = ? AND map = ? AND game = ?", key[0], key[1], key[2], key[3], key[4])
            }

            try step("delete a first-level master gallery through CRUD", choose: { db in
                try Self.firstRow(
                    """
                    SELECT G.name, G.tool, G.tab, G.map, G.game FROM GALLERY G
                    WHERE EXISTS (
                        SELECT 1 FROM HAS_SUBGALLERY S
                        WHERE S.master = G.name AND S.tool = G.tool AND S.tab = G.tab AND S.map = G.map AND S.game = G.game
                    ) AND NOT EXISTS (
                        SELECT 1 FROM HAS_SUBGALLERY S
                        WHERE S.slave = G.name AND S.tool = G.tool AND S.tab = G.tab AND S.map = G.map AND S.game = G.game
                    )
                    ORDER BY 1, 2 LIMIT 1
                    """,
                    in: db
                )
            }) { db, key in
                try CRUD.deleteFirstLevelGalleryForTool(
                    for: db, gallery: key[0], tool: key[1], tab: key[2], map: key[3], game: key[4], shouldDecreasePositions: true
                )
            }

            try step("delete the renamed master image", choose: { db in
                try Self.firstRow("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA WHERE name LIKE '%.renamed' LIMIT 1", in: db)
            }) { db, key in
                try CRUD.deleteFirstLevelImageForGallery(
                    for: db, image: key[0], gallery: key[1], tool: key[2], tab: key[3], map: key[4], game: key[5], shouldDecreasePositions: true
                )
            }

            try step("delete five images that have variants", choose: { _ in [] }) { db, _ in
                try db.run(
                    """
                    DELETE FROM VISUAL_MEDIA WHERE (name, gallery, tool, tab, map, game) IN (
                        SELECT master, gallery, tool, tab, map, game FROM IMAGE_VARIANT ORDER BY 1, 2, 3 LIMIT 5
                    )
                    """
                )
            }

            try step("delete a slave image", choose: { db in
                try Self.firstRow("SELECT slave, gallery, tool, tab, map, game FROM IMAGE_VARIANT ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try db.run(
                    "DELETE FROM VISUAL_MEDIA WHERE name = ? AND gallery = ? AND tool = ? AND tab = ? AND map = ? AND game = ?",
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            // MARK: Inserts the schema accepts

            try step("add an outline to an image without one", choose: { db in
                try Self.imageWithout("OUTLINE", in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO OUTLINE (resourceName, colorHex, isActive, opacity, boundingBoxOriginX, boundingBoxOriginY,
                        boundingBoxWidth, boundingBoxHeight, image, gallery, tool, tab, map, game)
                    VALUES ('outline', '#FFFFFF', 1, 1, 0.1, 0.1, 0.5, 0.5, ?, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            try step("add a label to an image", choose: { db in
                try Self.firstRow("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA WHERE type = 'image' ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO LABEL (label, isActive, icon, assetsImageName, textColorHex, backgroundColorHex, opacity,
                        maxAABBOriginX, maxAABBOriginY, maxAABBWidth, maxAABBHeight, image, gallery, tool, tab, map, game)
                    VALUES ('label', 1, NULL, NULL, '#000000', '#FFFFFF', 1, NULL, NULL, NULL, NULL, ?, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            // MARK: Inserts the schema refuses

            try step("outline taller than the image", expectRefusal: true, choose: { db in
                try Self.imageWithout("OUTLINE", in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO OUTLINE (resourceName, colorHex, isActive, opacity, boundingBoxOriginX, boundingBoxOriginY,
                        boundingBoxWidth, boundingBoxHeight, image, gallery, tool, tab, map, game)
                    VALUES ('outline', '#FFFFFF', 1, 1, 0, 0, 0.5, 2, ?, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            try step("outline on a video", expectRefusal: true, choose: { db in
                try Self.videoKey(in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO OUTLINE (resourceName, colorHex, isActive, opacity, boundingBoxOriginX, boundingBoxOriginY,
                        boundingBoxWidth, boundingBoxHeight, image, gallery, tool, tab, map, game)
                    VALUES ('outline', '#FFFFFF', 1, 1, 0, 0, 1, 1, ?, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            try step("bounding circle on a video", expectRefusal: true, choose: { db in
                try Self.videoKey(in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO BOUNDING_CIRCLE (colorHex, isActive, opacity, idleDiameter, normalizedCenterX, normalizedCenterY,
                        image, gallery, tool, tab, map, game)
                    VALUES ('#FFFFFF', 1, 1, 0.1, 0.5, 0.5, ?, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            try step("label on a video", expectRefusal: true, choose: { db in
                try Self.videoKey(in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO LABEL (label, isActive, icon, assetsImageName, textColorHex, backgroundColorHex, opacity,
                        maxAABBOriginX, maxAABBOriginY, maxAABBWidth, maxAABBHeight, image, gallery, tool, tab, map, game)
                    VALUES ('label', 1, NULL, NULL, '#000000', '#FFFFFF', 1, NULL, NULL, NULL, NULL, ?, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            try step("bounding circle with half a center", expectRefusal: true, choose: { db in
                try Self.imageWithout("BOUNDING_CIRCLE", in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO BOUNDING_CIRCLE (colorHex, isActive, opacity, idleDiameter, normalizedCenterX, normalizedCenterY,
                        image, gallery, tool, tab, map, game)
                    VALUES ('#FFFFFF', 1, 1, 0.1, 0.5, NULL, ?, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            try step("image in a master gallery", expectRefusal: true, choose: { db in
                try Self.firstRow("SELECT master, tool, tab, map, game FROM HAS_SUBGALLERY ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO VISUAL_MEDIA (type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)
                    VALUES ('image', NULL, 'convergence.image', 'description', 0, NULL, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4]
                )
            }

            try step("video without an extension", expectRefusal: true, choose: { db in
                try Self.firstRow("SELECT gallery, tool, tab, map, game FROM VISUAL_MEDIA ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO VISUAL_MEDIA (type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)
                    VALUES ('video', NULL, 'convergence.video', 'description', 0, NULL, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4]
                )
            }

            try step("subgallery under a gallery that has images", expectRefusal: true, choose: { db in
                try Self.firstRow("SELECT gallery, tool, tab, map, game FROM VISUAL_MEDIA ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try db.run(
                    "INSERT INTO GALLERY (name, position, assetsImageName, tool, tab, map, game) VALUES ('convergence.slave', 0, NULL, ?, ?, ?, ?)",
                    key[1], key[2], key[3], key[4]
                )
                try db.run(
                    "INSERT INTO HAS_SUBGALLERY (master, slave, tool, tab, map, game) VALUES (?, 'convergence.slave', ?, ?, ?, ?)",
                    key[0], key[1], key[2], key[3], key[4]
                )
            }

            try step("variant of a master that does not exist", expectRefusal: true, choose: { db in
                try Self.firstRow("SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA ORDER BY 1, 2 LIMIT 1", in: db)
            }) { db, key in
                try db.run(
                    """
                    INSERT INTO IMAGE_VARIANT (master, slave, variant, bottomBarIcon, goBackBottombarIcon, boundingFrameOriginX,
                        boundingFrameoriginY, boundingFrameWidth, boundingFrameHeight, gallery, tool, tab, map, game)
                    VALUES ('convergence.missing', ?, 'zoom', 'icon', NULL, NULL, NULL, NULL, NULL, ?, ?, ?, ?, ?)
                    """,
                    key[0], key[1], key[2], key[3], key[4], key[5]
                )
            }

            // MARK: Wholesale deletes

            try step("delete a tool through CRUD", choose: { db in
                try Self.firstRow("SELECT tool, tab, map, game FROM GALLERY GROUP BY 1, 2, 3, 4 ORDER BY COUNT(*) DESC, 1 LIMIT 1", in: db)
            }) { db, key in
                try CRUD.deleteTool(for: db, tool: key[0], tab: key[1], map: key[2], game: key[3], shouldDecreasePositions: true)
            }

            try step("delete every game", choose: { _ in [] }) { db, _ in
                try db.run("DELETE FROM GAME")
            }

            XCTAssertEqual(refusals, 9)
            for table in Self.tables where table != "STUDIO" {
                XCTAssertEqual(try Self.contents(of: table, in: migrated), [], "\(table) should be empty once every game is gone")
            }
        }
    }


    // MARK: - Databases

    /// Every table, in an order in which each table comes after the tables it references.
    private static let tables: [String] = DomainModel.allTablesCreators.map(\.tableName)


    /// Runs `body` with the shared connections to a migrated copy of the dump and to a database `make()` created from nothing.
    static func withMigratedAndFreshDatabases(_ body: (_ migrated: Connection, _ fresh: Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { migratedURL in
            try FileManager.default.copyItem(atPath: try Self.dumpPath(), toPath: migratedURL.path)
            try TemporaryDBMSProvider.make()
            let migrated = try TemporaryDBMSProvider.openDB(caller: #function)
            XCTAssertEqual(try SchemaMigrator.version(of: migrated), SchemaMigrator.latestVersion)

            try TemporaryDBMSProvider.withFreshDatabase { _ in
                try TemporaryDBMSProvider.make()
                let fresh = try TemporaryDBMSProvider.openDB(caller: #function)
                XCTAssertEqual(try SchemaMigrator.version(of: fresh), SchemaMigrator.latestVersion)

                try body(migrated, fresh)
            }
        }
    }


    static func dumpPath() throws -> String {
        guard let path = DBMSMockProvider.getDBPath() else {
            throw XCTSkip("Could not find ztron_dump.sqlite3 in the test bundle.")
        }
        return path
    }


    /// Copies every row of `source` into the empty tables of `destination`, table by table, with foreign keys and triggers
    /// active: each row has to satisfy the schema of `destination`.
    private static func copyRows(from source: Connection, into destination: Connection) throws {
        // database_list: seq | name | file; the first row is `main`.
        guard let sourcePath = try Self.firstRow("PRAGMA database_list", in: source)?[2], !sourcePath.isEmpty else {
            return XCTFail("Could not find the file of the source database")
        }

        try destination.run("ATTACH DATABASE ? AS source", sourcePath)
        defer { _ = try? destination.run("DETACH DATABASE source") }

        try destination.transaction {
            for table in Self.tables {
                let columns = try Self.rows("SELECT name FROM pragma_table_info(?) ORDER BY cid", in: destination, table)
                    .map { "\"\($0)\"" }
                    .joined(separator: ", ")
                try destination.run("INSERT INTO main.\"\(table)\" (\(columns)) SELECT \(columns) FROM source.\"\(table)\"")
            }
        }
    }


    // MARK: - Structure

    /// One line per structural fact of the schema, sorted.
    private static func structure(of dbConnection: Connection) throws -> [String] {
        var lines: [String] = []

        for object in try Self.rows("SELECT type, name, tbl_name FROM sqlite_master WHERE name NOT LIKE 'sqlite_stat%'", in: dbConnection) {
            lines.append("object \(object)")
        }

        for table in try Self.rows("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'", in: dbConnection) {
            for column in try Self.rawRows("SELECT cid, name, type, \"notnull\", dflt_value, pk, hidden FROM pragma_table_xinfo(?)", in: dbConnection, table) {
                lines.append(
                    "table \(table) column cid=\(column[0]) name=\(column[1]) affinity=\(Self.affinity(of: column[2])) " +
                    "notnull=\(column[3]) default=\(column[4]) pk=\(column[5]) hidden=\(column[6])"
                )
            }

            for foreignKey in try Self.rows("SELECT * FROM pragma_foreign_key_list(?)", in: dbConnection, table) {
                lines.append("table \(table) foreign_key \(foreignKey)")
            }

            for index in try Self.rawRows("SELECT name, \"unique\", origin, partial FROM pragma_index_list(?)", in: dbConnection, table) {
                lines.append("table \(table) index \(index.joined(separator: "|"))")
                for column in try Self.rows("SELECT * FROM pragma_index_xinfo(?)", in: dbConnection, index[0]) {
                    lines.append("table \(table) index \(index[0]) column \(column)")
                }
            }

            let sql = try Self.firstRow("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?", in: dbConnection, table)?[0] ?? ""
            for check in Self.checkConstraints(in: sql) {
                lines.append("table \(table) check \(check)")
            }
        }

        for trigger in try Self.rawRows("SELECT name, tbl_name, sql FROM sqlite_master WHERE type = 'trigger'", in: dbConnection) {
            lines.append("trigger \(trigger[0]) on \(trigger[1]) fires \(Self.timingAndEvent(of: trigger[2]))")
        }

        return lines.sorted()
    }


    /// The type affinity SQLite gives a column declared with `declaredType`
    /// (https://www.sqlite.org/datatype3.html#determination_of_column_affinity).
    private static func affinity(of declaredType: String) -> String {
        let type = declaredType.uppercased()

        if type.contains("INT") { return "INTEGER" }
        if type.contains("CHAR") || type.contains("CLOB") || type.contains("TEXT") { return "TEXT" }
        if type.isEmpty || type.contains("BLOB") || type == "NULL" { return "BLOB" }
        if type.contains("REAL") || type.contains("FLOA") || type.contains("DOUB") { return "REAL" }
        return "NUMERIC"
    }


    /// The expressions of the `CHECK` constraints in a `CREATE TABLE` statement, normalized: identifier quotes and white
    /// space removed, and numeric literals written as reals (`0` and `0.0` are the same bound for a `REAL` column, and the
    /// original statements write integers where the builders write reals).
    private static func checkConstraints(in sql: String) -> [String] {
        var checks: [String] = []
        var searchStart = sql.startIndex

        while let keyword = sql.range(of: "CHECK", options: .caseInsensitive, range: searchStart..<sql.endIndex),
              let open = sql[keyword.upperBound...].firstIndex(where: { !$0.isWhitespace }), sql[open] == "(" {
            var depth = 0
            var close = open
            for index in sql[open...].indices {
                if sql[index] == "(" { depth += 1 }
                if sql[index] == ")" { depth -= 1 }
                if depth == 0 { close = index; break }
            }

            // Literals first, while white space still separates them from keywords.
            let expression = String(sql[sql.index(after: open)..<close])
                .replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: #"(?<![\w.])(\d+)(?![\w.])"#, with: "$1.0", options: .regularExpression)
                .filter { !$0.isWhitespace }
            checks.append(expression)
            searchStart = close
        }

        return checks.sorted()
    }


    /// `BEFORE INSERT`, `AFTER UPDATE OF name` and so on, from a `CREATE TRIGGER` statement, normalized.
    private static func timingAndEvent(of sql: String) -> String {
        let words = sql.replacingOccurrences(of: "\"", with: "")
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.uppercased() }

        guard let on = words.firstIndex(of: "ON"), on > 3 else { return "unparsed: \(sql)" }
        return words[3..<on].joined(separator: " ")
    }


    // MARK: - Rows

    /// Every row of `table`, one string per row, sorted.
    private static func contents(of table: String, in dbConnection: Connection) throws -> [String] {
        try Self.rows("SELECT * FROM main.\"\(table)\"", in: dbConnection).sorted()
    }


    private static func imageWithout(_ overlay: String, in dbConnection: Connection) throws -> [String]? {
        try Self.firstRow(
            """
            SELECT M.name, M.gallery, M.tool, M.tab, M.map, M.game FROM VISUAL_MEDIA M
            WHERE M.type = 'image' AND NOT EXISTS (
                SELECT 1 FROM "\(overlay)" O
                WHERE O.image = M.name AND O.gallery = M.gallery AND O.tool = M.tool AND O.tab = M.tab AND O.map = M.map AND O.game = M.game
            )
            ORDER BY 1, 2 LIMIT 1
            """,
            in: dbConnection
        )
    }


    private static func videoKey(in dbConnection: Connection) throws -> [String]? {
        try Self.firstRow(
            "SELECT name, gallery, tool, tab, map, game FROM VISUAL_MEDIA WHERE type = 'video' ORDER BY 1, 2 LIMIT 1", in: dbConnection
        )
    }


    private static func firstRow(_ query: String, in dbConnection: Connection, _ bindings: Binding?...) throws -> [String]? {
        try Self.rawRows(query, in: dbConnection, bindings).first
    }


    private static func rows(_ query: String, in dbConnection: Connection, _ bindings: Binding?...) throws -> [String] {
        try Self.rawRows(query, in: dbConnection, bindings).map { $0.joined(separator: "|") }
    }


    private static func rawRows(_ query: String, in dbConnection: Connection, _ bindings: Binding?...) throws -> [[String]] {
        try Self.rawRows(query, in: dbConnection, bindings)
    }


    private static func rawRows(_ query: String, in dbConnection: Connection, _ bindings: [Binding?]) throws -> [[String]] {
        try dbConnection.prepare(query, bindings).map { row in
            row.map { value in value.map { "\($0)" } ?? "NULL" }
        }
    }
}


/// Every `TriggerTests` case, run on the schema of a production database migrated by `SchemaMigrator` instead of one
/// created from nothing.
final class MigratedDumpTriggerTests: TriggerTests {
    override class func prepareEmptyDatabase() throws {
        try FileManager.default.copyItem(atPath: try ConvergenceTests.dumpPath(), toPath: TriggerTestsDB.path)
        try TriggerTestsDB.make()

        let dbConnection = try TriggerTestsDB.openDB(caller: #function)
        XCTAssertEqual(try SchemaMigrator.version(of: dbConnection), SchemaMigrator.latestVersion)

        try dbConnection.transaction {
            for table in DomainModel.allTablesCreators.map(\.tableName).reversed() {
                try dbConnection.run("DELETE FROM \"\(table)\"")
            }
        }

        for table in DomainModel.allTablesCreators.map(\.tableName) {
            XCTAssertEqual(try dbConnection.scalar("SELECT COUNT(*) FROM \"\(table)\"") as? Int64, 0, table)
        }
    }
}
