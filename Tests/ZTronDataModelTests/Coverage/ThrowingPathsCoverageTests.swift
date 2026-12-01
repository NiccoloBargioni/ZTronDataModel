import XCTest
import Foundation
import SQLite
@testable import ZTronDataModel

/// Covers the paths that used to stop the process (`fatalError`, a trapping `try!` row subscript, `Int.random` over an
/// empty range) and now throw `SQLQueryError` instead.
///
/// Every test runs on its own fresh database holding studio "s" > game "g" > map "m" > tab "a" > tool "t" >
/// gallery "gal" > image "img", all at position 0.
final class ThrowingPathsCoverageTests: XCTestCase {

    // MARK: - Fixture

    private static func withFixture(_ body: (Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: "ThrowingPathsCoverageTests")

            try CRUD.insertIntoStudio(for: db, name: "s", position: 0)
            try CRUD.insertIntoGame(for: db, name: "g", position: 0, studio: "s")
            try CRUD.insertIntoMap(for: db, name: "m", position: 0, game: "g")
            try CRUD.insertIntoTab(for: db, name: "a", position: 0, rating: 0, game: "g", map: "m")
            try CRUD.insertIntoTool(
                for: db, name: "t", position: 0, assetsImageName: "icon", isSolver: false, game: "g", map: "m", tab: "a"
            )
            try CRUD.insertIntoGallery(
                for: db, name: "gal", position: 0, assetsImageName: nil, game: "g", map: "m", tab: "a", tool: "t"
            )
            try Self.insertMedia(db, "img", position: 0)

            try body(db)
        }
    }

    private static func insertMedia(_ db: Connection, _ name: String, position: Int, gallery: String = "gal") throws {
        try CRUD.insertIntoVisualMedia(
            for: db, type: .image, format: nil, name: name, description: "\(name) desc", position: position,
            searchLabel: nil, game: "g", map: "m", tab: "a", tool: "t", gallery: gallery
        )
    }

    /// Inserts, with raw SQL, a media of a type the readers don't know.
    private static func insertAudio(_ db: Connection, _ name: String, position: Int) throws {
        try db.run(
            """
            INSERT INTO VISUAL_MEDIA (type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)
            VALUES ('audio', 'mp3', ?, 'sound', ?, NULL, 'gal', 't', 'a', 'm', 'g')
            """,
            name, position
        )
    }

    private static func insertVariant(_ db: Connection, master: String, slave: String) throws {
        try CRUD.insertIntoImageVariant(
            for: db, master: master, slave: slave, variant: "night", bottomBarIcon: "icon", goBackBottomBarIcon: nil,
            boundingFrame: nil, game: "g", map: "m", tab: "a", tool: "t", gallery: "gal"
        )
    }

    private static func assertReadError(
        _ expression: @autoclosure () throws -> Any, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard case SQLQueryError.readError = error else {
                return XCTFail("Expected SQLQueryError.readError, got \(error)", file: file, line: line)
            }
        }
    }

    private static func rows(_ query: String, _ db: Connection) throws -> [String] {
        try db.prepare(query).map { row in
            row.map { value in value.map { "\($0)" } ?? "NULL" }.joined(separator: "|")
        }
    }


    // MARK: - Model initialisers

    func testModelInitialisersRejectHalfSpecifiedGeometry() throws {
        Self.assertReadError(try SerializedBoundingCircleModel(
            colorHex: "#fff", isActive: true, opacity: 1, idleDiameter: nil,
            normalizedCenterX: 0.5, normalizedCenterY: nil,
            image: "img", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
        ))
        Self.assertReadError(try SerializedBoundingCircleModel(
            colorHex: "#fff", isActive: true, opacity: 1, idleDiameter: nil,
            normalizedCenterX: nil, normalizedCenterY: 0.5,
            image: "img", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
        ))
        Self.assertReadError(try SerializedLabelModel(
            label: "x", isActive: true, icon: nil, assetsImageName: nil, textColorHex: "#fff",
            backgroundColorHex: "#000", opacity: 1,
            maxAABBOriginX: 0.1, maxAABBOriginY: 0.1, maxAABBWidth: nil, maxAABBHeight: 0.2,
            image: "img", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
        ))
        Self.assertReadError(try SerializedImageVariantMetadataModel(
            master: "img", slave: "v", variant: "night", bottomBarIcon: "icon", goBackBottomBarIcon: nil,
            boundingFrameOriginX: 0.1, boundingFrameOriginY: nil, boundingFrameWidth: nil, boundingFrameHeight: nil,
            gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
        ))
    }


    /// The schema forbids a video without an extension through a trigger; a row written before that trigger existed
    /// (here: with the trigger dropped) is reported, not trapped on.
    func testVideoWithoutExtensionIsAReadError() throws {
        try Self.withFixture { db in
            try db.run("DROP TRIGGER IF EXISTS forbid_empty_extension_for_video")
            try db.run(
                """
                INSERT INTO VISUAL_MEDIA (type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)
                VALUES ('video', NULL, 'clip', 'clip', 1, NULL, 'gal', 't', 'a', 'm', 'g')
                """
            )

            let media = DBMS.visualMedia
            let row = try XCTUnwrap(try db.pluck(media.table.filter(media.nameColumn == "clip")))
            Self.assertReadError(try SerializedVideoModel(row))
            Self.assertReadError(try SerializedVideoModel(
                try XCTUnwrap(try db.pluck(media.table.select(media.table[*]).filter(media.table[media.nameColumn] == "clip"))),
                namespaceColumns: true
            ))
            Self.assertReadError(try CRUD.readMediaByID(
                for: db, name: "clip", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ))
        }
    }


    // MARK: - Unknown media types

    func testReadersRejectAnUnknownMediaType() throws {
        try Self.withFixture { db in
            try Self.insertAudio(db, "sound", position: 1)
            try Self.insertMedia(db, "slave", position: 2)
            try Self.insertVariant(db, master: "img", slave: "sound")
            try Self.insertVariant(db, master: "sound", slave: "slave")

            Self.assertReadError(try CRUD.readMediaByID(
                for: db, name: "sound", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ))
            // "sound" is a variant of "img", so reading the variants of "img" meets it.
            Self.assertReadError(try CRUD.readAllVariants(
                for: db, master: "img", game: "g", map: "m", tab: "a", tool: "t", gallery: "gal"
            ))
            // "sound" is the master of "slave".
            Self.assertReadError(try CRUD.readImageMaster(
                for: db, slave: "slave", game: "g", map: "m", tab: "a", tool: "t", gallery: "gal"
            ))
        }
    }


    // MARK: - RANDOM

    func testRandomReadersThrowWhenThereIsNothingToPick() throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: #function)

            // No studio, so no game, and no map at all.
            Self.assertReadError(try CRUD.randomGame(for: db))
            Self.assertReadError(try CRUD.randomMap(for: db))

            try CRUD.insertIntoStudio(for: db, name: "s", position: 0)
            try CRUD.insertIntoGame(for: db, name: "g", position: 0, studio: "s")
            Self.assertReadError(try CRUD.randomMap(for: db, game: "g"))

            try CRUD.insertIntoMap(for: db, name: "m", position: 0, game: "g")
            Self.assertReadError(try CRUD.randomTab(for: db, map: "m", game: "g"))
            Self.assertReadError(try CRUD.randomTab(for: db))

            try CRUD.insertIntoTab(for: db, name: "a", position: 0, rating: 0, game: "g", map: "m")
            Self.assertReadError(try CRUD.randomTool(for: db, tab: "a", map: "m", game: "g"))

            try CRUD.insertIntoTool(
                for: db, name: "t", position: 0, assetsImageName: "icon", isSolver: false, game: "g", map: "m", tab: "a"
            )
            Self.assertReadError(try CRUD.randomGallery(for: db, tool: "t", tab: "a", map: "m", game: "g"))

            try CRUD.insertIntoGallery(
                for: db, name: "gal", position: 0, assetsImageName: nil, game: "g", map: "m", tab: "a", tool: "t"
            )
            Self.assertReadError(try CRUD.randomImage(for: db, gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"))
        }
    }


    /// The random readers pick among the rows that exist, so positions with gaps (or duplicates, as in production data) don't matter.
    func testRandomReadersPickRowsWhateverTheirPositions() throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: #function)

            try CRUD.insertIntoStudio(for: db, name: "s", position: 0)
            try CRUD.insertIntoGame(for: db, name: "g", position: 5, studio: "s")
            XCTAssertEqual(try CRUD.randomGame(for: db).getName(), "g")

            try CRUD.insertIntoMap(for: db, name: "m", position: 5, game: "g")
            XCTAssertEqual(try CRUD.randomMap(for: db, game: "G").getName(), "m")
            XCTAssertEqual(try CRUD.randomMap(for: db).getName(), "m")

            try CRUD.insertIntoTab(for: db, name: "a", position: 5, rating: 0, game: "g", map: "m")
            XCTAssertEqual(try CRUD.randomTab(for: db, map: "M", game: "G").getName(), "a")
            XCTAssertEqual(try CRUD.randomTab(for: db).getName(), "a")

            Self.assertReadError(try CRUD.randomTool(for: db))
            try CRUD.insertIntoTool(
                for: db, name: "t", position: 5, assetsImageName: "icon", isSolver: false, game: "g", map: "m", tab: "a"
            )
            XCTAssertEqual(try CRUD.randomTool(for: db, tab: "A", map: "m", game: "g").getName(), "t")
            XCTAssertEqual(try CRUD.randomTool(for: db).getName(), "t")

            Self.assertReadError(try CRUD.randomGallery(for: db))
            try CRUD.insertIntoGallery(
                for: db, name: "gal", position: 5, assetsImageName: nil, game: "g", map: "m", tab: "a", tool: "t"
            )
            XCTAssertEqual(try CRUD.randomGallery(for: db, tool: "T", tab: "a", map: "m", game: "g").getName(), "gal")
            XCTAssertEqual(try CRUD.randomGallery(for: db).getName(), "gal")

            Self.assertReadError(try CRUD.randomImage(for: db))
            try Self.insertMedia(db, "img", position: 5)
            XCTAssertEqual(try CRUD.randomImage(for: db, gallery: "GAL", tool: "t", tab: "a", map: "m", game: "g").getName(), "img")
            XCTAssertEqual(try CRUD.randomImage(for: db).getName(), "img")
        }
    }


    // MARK: - DELETE with position decrements

    func testDeletesThatDecrementPositionsThrowForMissingRows() throws {
        try Self.withFixture { db in
            Self.assertReadError(try CRUD.deleteTool(
                for: db, tool: "missing", tab: "a", map: "m", game: "g", shouldDecreasePositions: true
            ))
            Self.assertReadError(try CRUD.deleteTab(for: db, tab: "missing", map: "m", game: "g", shouldDecreasePositions: true))
            Self.assertReadError(try CRUD.deleteFirstLevelMap(for: db, map: "missing", game: "g", shouldDecreasePositions: true))
            Self.assertReadError(try CRUD.deleteGame(for: db, game: "missing", shouldDecreasePositions: true))

            XCTAssertEqual(try Self.rows("SELECT name FROM TOOL UNION ALL SELECT name FROM TAB", db), ["t", "a"])
        }
    }


    func testDeleteSubmapOfMap() throws {
        try Self.withFixture { db in
            for (i, slave) in ["s0", "s1", "s2"].enumerated() {
                try CRUD.insertIntoMap(for: db, name: slave, position: i, game: "g")
                try CRUD.insertIntoHasSubmap(for: db, master: "m", slave: slave, game: "g")
            }

            // With the decrement: "s2" moves into the hole "s1" leaves.
            XCTAssertGreaterThan(try CRUD.deleteSubmapOfMap(for: db, map: "s1", game: "g", shouldDecreasePositions: true), 0)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM MAP ORDER BY name", db), ["m|0", "s0|0", "s2|1"]
            )
            XCTAssertEqual(try Self.rows("SELECT slave FROM HAS_SUBMAP ORDER BY slave", db), ["s0", "s2"])

            // Without: positions stay as they are.
            XCTAssertEqual(try CRUD.deleteSubmapOfMap(for: db, map: "s0", game: "g"), 1)
            XCTAssertEqual(try Self.rows("SELECT name, position FROM MAP ORDER BY name", db), ["m|0", "s2|1"])

            // A first-level map has no master: nothing to delete.
            XCTAssertEqual(try CRUD.deleteSubmapOfMap(for: db, map: "m", game: "g"), 0)
        }
    }


    // MARK: - DELETE subgalleries without naming the master

    /// Without `master`, the master is read from HAS_SUBGALLERY (this used to throw "ambiguous column name").
    func testDeleteSubgalleryFindsItsMasterToDecrementSiblings() throws {
        try Self.withFixture { db in
            // "gal" holds an image, so it can't be a master: use a new first-level gallery.
            try CRUD.insertIntoGallery(
                for: db, name: "parent", position: 1, assetsImageName: nil, game: "g", map: "m", tab: "a", tool: "t"
            )
            for (i, slave) in ["s0", "s1", "s2"].enumerated() {
                try CRUD.insertIntoGallery(
                    for: db, name: slave, position: i, assetsImageName: nil, game: "g", map: "m", tab: "a", tool: "t"
                )
                try CRUD.insertIntoHasSubgallery(for: db, master: "parent", slave: slave, game: "g", map: "m", tab: "a", tool: "t")
            }

            XCTAssertGreaterThan(try CRUD.deleteSubgalleryFromTool(
                for: db, gallery: "s1", tool: "t", tab: "a", map: "m", game: "g", shouldDecreasePositions: true
            ), 0)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", db), ["gal|0", "parent|1", "s0|0", "s2|1"]
            )
            XCTAssertEqual(try Self.rows("SELECT slave FROM HAS_SUBGALLERY ORDER BY slave", db), ["s0", "s2"])
        }
    }


    /// A gallery that doesn't exist has no master either: the call falls back to the first-level delete, which finds
    /// nothing to delete.
    func testDeleteSubgalleryThatDoesNotExistDeletesNothing() throws {
        try Self.withFixture { db in
            _ = try CRUD.deleteSubgalleryFromTool(for: db, gallery: "missing", tool: "t", tab: "a", map: "m", game: "g")
            XCTAssertEqual(try Self.rows("SELECT name FROM GALLERY", db), ["gal"])
        }
    }
}
