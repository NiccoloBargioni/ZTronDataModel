import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel

/// `DBMS.CRUD + INSERT.swift` and `DBMS.CRUD + DELETE.swift`, on small hand-built fixtures in a fresh database per test.
///
/// The main fixture (`withHierarchy`), built with the CRUD insert functions:
///
///     studio s
///       game g
///         maps m (0), m1 (1), m2 (2)             (no submaps in g)
///           m: tabs t0 (0), t1 (1), t2 (2)
///             t0: tools tl (0), tl1 (1), tl2 (2)
///               tl: galleries
///                 a (0)
///                   a1 (0)
///                     a11 (0)
///                   a2 (1)                        image x (0)
///                   a3 (2)
///                 b (1)                           images b0 (0), b1 (1), b2 (2); v0 (0), v1 (1), v2 (2) are variants of b0
///                                                 b1 has an outline, a bounding circle and two labels
///                 c (2)                           a search token, no images
///                 d (3)
///                   d0 (0)
///                   d1 (1)
final class DeleteInsertCoverageTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func withDatabase(_ body: (Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: #function)
            try body(db)
        }
    }


    private func withHierarchy(_ body: (Connection) throws -> Void) throws {
        try self.withDatabase { db in
            try CRUD.insertIntoStudio(for: db, name: "s", position: 0)
            try CRUD.insertIntoGame(for: db, name: "g", position: 0, studio: "s")

            for (name, position) in [("m", 0), ("m1", 1), ("m2", 2)] {
                try CRUD.insertIntoMap(for: db, name: name, position: position, game: "g")
            }
            for (name, position) in [("t0", 0), ("t1", 1), ("t2", 2)] {
                try CRUD.insertIntoTab(for: db, name: name, position: position, rating: 1, game: "g", map: "m")
            }
            for (name, position) in [("tl", 0), ("tl1", 1), ("tl2", 2)] {
                try CRUD.insertIntoTool(
                    for: db, name: name, position: position, assetsImageName: "\(name).asset", isSolver: false,
                    game: "g", map: "m", tab: "t0"
                )
            }

            for (name, position, asset) in [
                ("a", 0, nil), ("b", 1, "b.asset"), ("c", 2, "c.asset"), ("d", 3, nil),
                ("a1", 0, nil), ("a2", 1, "a2.asset"), ("a3", 2, "a3.asset"), ("a11", 0, "a11.asset"),
                ("d0", 0, "d0.asset"), ("d1", 1, "d1.asset"),
            ] as [(String, Int, String?)] {
                try CRUD.insertIntoGallery(
                    for: db, name: name, position: position, assetsImageName: asset,
                    game: "g", map: "m", tab: "t0", tool: "tl"
                )
            }
            for (master, slave) in [("a", "a1"), ("a", "a2"), ("a", "a3"), ("a1", "a11"), ("d", "d0"), ("d", "d1")] {
                try CRUD.insertIntoHasSubgallery(
                    for: db, master: master, slave: slave, game: "g", map: "m", tab: "t0", tool: "tl"
                )
            }
            try CRUD.insertIntoGallerySearchToken(
                for: db, title: "C", icon: "star", iconColorHex: "#fff", game: "g", map: "m", tab: "t0", tool: "tl", gallery: "c"
            )

            for (name, position, gallery) in [
                ("b0", 0, "b"), ("b1", 1, "b"), ("b2", 2, "b"), ("v0", 0, "b"), ("v1", 1, "b"), ("v2", 2, "b"), ("x", 0, "a2"),
            ] {
                try Self.insertImage(name, position: position, gallery: gallery, in: db)
            }
            for slave in ["v0", "v1", "v2"] {
                try Self.insertVariant(master: "b0", slave: slave, in: db)
            }

            try CRUD.insertIntoOutline(
                for: db, resourceName: "outline", colorHex: "#ff0000", isActive: true, opacity: 1,
                boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5),
                game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b", image: "b1"
            )
            try CRUD.insertIntoBoundingCircle(
                for: db, colorHex: "#00ff00", isActive: true, opacity: 0.5, idleDiameter: nil, normalizedCenter: nil,
                game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b", image: "b1"
            )
            for label in ["l1", "l2"] {
                try CRUD.insertIntoLabel(
                    for: db, label: label, isActive: true, icon: nil, assetsImageName: nil, textColorHex: "#000",
                    backgroundColorHex: "#fff", opacity: 1, maxAABB: nil,
                    game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b", image: "b1"
                )
            }

            try body(db)
        }
    }


    /// Game `sg` of studio `s`, with a tree of submaps:
    ///
    ///     p (0)
    ///       p0 (0)
    ///         p00 (0)        tab tp00
    ///       p1 (1)           tab tp1
    ///     q (1)
    private func withSubmaps(_ body: (Connection) throws -> Void) throws {
        try self.withDatabase { db in
            try CRUD.insertIntoStudio(for: db, name: "s", position: 0)
            try CRUD.insertIntoGame(for: db, name: "sg", position: 0, studio: "s")
            for (name, position) in [("p", 0), ("q", 1), ("p0", 0), ("p1", 1), ("p00", 0)] {
                try CRUD.insertIntoMap(for: db, name: name, position: position, game: "sg")
            }
            for (master, slave) in [("p", "p0"), ("p", "p1"), ("p0", "p00")] {
                try CRUD.insertIntoHasSubmap(for: db, master: master, slave: slave, game: "sg")
            }
            try CRUD.insertIntoTab(for: db, name: "tp00", position: 0, rating: 0, game: "sg", map: "p00")
            try CRUD.insertIntoTab(for: db, name: "tp1", position: 0, rating: 0, game: "sg", map: "p1")

            try body(db)
        }
    }


    /// Studios s (0) and s2 (1); games g (0), g1 (1), g2 (2) of s; h0 (0), h1 (1) of s2.
    private func withGames(_ body: (Connection) throws -> Void) throws {
        try self.withDatabase { db in
            try CRUD.insertIntoStudio(for: db, name: "s", position: 0)
            try CRUD.insertIntoStudio(for: db, name: "s2", position: 1)
            for (name, position, studio) in [("g", 0, "s"), ("g1", 1, "s"), ("g2", 2, "s"), ("h0", 0, "s2"), ("h1", 1, "s2")] {
                try CRUD.insertIntoGame(for: db, name: name, position: position, studio: studio)
            }
            try CRUD.insertIntoMap(for: db, name: "m", position: 0, game: "g1")

            try body(db)
        }
    }


    private static func insertImage(
        _ name: String,
        position: Int,
        gallery: String,
        tool: String = "tl",
        in db: Connection
    ) throws {
        try CRUD.insertIntoVisualMedia(
            for: db, type: .image, format: nil, name: name, description: "\(name) description", position: position,
            searchLabel: nil, game: "g", map: "m", tab: "t0", tool: tool, gallery: gallery
        )
    }


    private static func insertVariant(master: String, slave: String, in db: Connection) throws {
        try CRUD.insertIntoImageVariant(
            for: db, master: master, slave: slave, variant: "zoom", bottomBarIcon: "icon", goBackBottomBarIcon: nil,
            boundingFrame: nil, game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b"
        )
    }


    /// The `position` of the (only) row named `name` in `table`, or `nil` if there's none.
    private static func position(_ table: String, _ name: String, in db: Connection) throws -> Int? {
        let value = try db.scalar("SELECT position FROM \"\(table)\" WHERE name = ?", name)
        return (value as? Int64).map(Int.init)
    }


    private static func positions(_ table: String, _ names: [String], in db: Connection) throws -> [Int?] {
        try names.map { try Self.position(table, $0, in: db) }
    }


    private static func count(_ table: String, where condition: String = "1", in db: Connection) throws -> Int {
        Int(try db.scalar("SELECT COUNT(*) FROM \"\(table)\" WHERE \(condition)") as! Int64)
    }


    private static func rows(_ query: String, in db: Connection) throws -> [String] {
        try db.prepare(query).map { row in
            row.map { value in value.map { "\($0)" } ?? "NULL" }.joined(separator: "|")
        }
    }


    // MARK: - INSERT

    func testHexValidatingRegexAcceptsOnlyShortAndLongHexColors() {
        let regex = CRUD.hexValidatingRegex
        func matches(_ string: String) -> Bool {
            regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil
        }

        XCTAssertTrue(matches("#fff"))
        XCTAssertTrue(matches("#A0b1C2"))
        XCTAssertFalse(matches("fff"))
        XCTAssertFalse(matches("#ffff"))
        XCTAssertFalse(matches("#ggg"))
    }


    func testInsertsStoreTheGivenValues() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(try Self.rows("SELECT name, position FROM STUDIO", in: db), ["s|0"])
            XCTAssertEqual(try Self.rows("SELECT name, position, studio FROM GAME", in: db), ["g|0|s"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position, game FROM MAP ORDER BY position", in: db),
                ["m|0|g", "m1|1|g", "m2|2|g"]
            )
            XCTAssertEqual(
                try Self.rows("SELECT name, position, rating, map, game FROM TAB WHERE name = 't1'", in: db),
                ["t1|1|1|m|g"]
            )
            XCTAssertEqual(
                try Self.rows("SELECT name, position, assetsImageName, isSolver, tab, map, game FROM TOOL WHERE name = 'tl1'", in: db),
                ["tl1|1|tl1.asset|0|t0|m|g"]
            )
            XCTAssertEqual(
                try Self.rows("SELECT name, position, assetsImageName, tool, tab, map, game FROM GALLERY WHERE name IN ('a', 'b') ORDER BY name", in: db),
                ["a|0|NULL|tl|t0|m|g", "b|1|b.asset|tl|t0|m|g"]
            )
            XCTAssertEqual(
                try Self.rows("SELECT master, slave, tool, tab, map, game FROM HAS_SUBGALLERY WHERE slave = 'a11'", in: db),
                ["a1|a11|tl|t0|m|g"]
            )
            XCTAssertEqual(
                try Self.rows("SELECT title, icon, iconColorHex, gallery, tool, tab, map, game FROM GALLERY_SEARCH_TOKEN", in: db),
                ["C|star|#fff|c|tl|t0|m|g"]
            )
            XCTAssertEqual(
                try Self.rows("SELECT type, extension, name, description, position, searchLabel, gallery FROM VISUAL_MEDIA WHERE name = 'b1'", in: db),
                ["image|NULL|b1|b1 description|1|NULL|b"]
            )
            XCTAssertEqual(
                try Self.rows(
                    """
                    SELECT master, slave, variant, bottomBarIcon, goBackBottombarIcon, boundingFrameOriginX, boundingFrameoriginY,
                        boundingFrameWidth, boundingFrameHeight, gallery
                    FROM IMAGE_VARIANT WHERE slave = 'v0'
                    """,
                    in: db
                ),
                ["b0|v0|zoom|icon|NULL|NULL|NULL|NULL|NULL|b"]
            )
            XCTAssertEqual(
                try Self.rows(
                    """
                    SELECT resourceName, colorHex, isActive, opacity, boundingBoxOriginX, boundingBoxOriginY, boundingBoxWidth,
                        boundingBoxHeight, image, gallery
                    FROM OUTLINE
                    """,
                    in: db
                ),
                ["outline|#ff0000|1|1.0|0.1|0.1|0.5|0.5|b1|b"]
            )
            XCTAssertEqual(
                try Self.rows("SELECT colorHex, isActive, opacity, idleDiameter, normalizedCenterX, normalizedCenterY, image FROM BOUNDING_CIRCLE", in: db),
                ["#00ff00|1|0.5|NULL|NULL|NULL|b1"]
            )
            XCTAssertEqual(
                try Self.rows(
                    """
                    SELECT label, isActive, icon, assetsImageName, textColorHex, backgroundColorHex, opacity, maxAABBOriginX,
                        maxAABBOriginY, maxAABBWidth, maxAABBHeight, image
                    FROM LABEL ORDER BY label
                    """,
                    in: db
                ),
                ["l1|1|NULL|NULL|#000|#fff|1.0|NULL|NULL|NULL|NULL|b1", "l2|1|NULL|NULL|#000|#fff|1.0|NULL|NULL|NULL|NULL|b1"]
            )
        }
    }


    func testInsertsStoreTheOptionalValuesWhenGiven() throws {
        try self.withHierarchy { db in
            // A video: type and extension.
            try CRUD.insertIntoVisualMedia(
                for: db, type: .video, format: "mp4", name: "clip", description: "a clip", position: 3, searchLabel: "label",
                game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b"
            )
            XCTAssertEqual(
                try Self.rows("SELECT type, extension, name, description, position, searchLabel FROM VISUAL_MEDIA WHERE name = 'clip'", in: db),
                ["video|mp4|clip|a clip|3|label"]
            )

            // A variant with a bounding frame and a go-back icon.
            try Self.insertImage("v3", position: 3, gallery: "b", in: db)
            try CRUD.insertIntoImageVariant(
                for: db, master: "b0", slave: "v3", variant: "zoom", bottomBarIcon: "icon", goBackBottomBarIcon: "back",
                boundingFrame: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25),
                game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b"
            )
            XCTAssertEqual(
                try Self.rows(
                    """
                    SELECT goBackBottombarIcon, boundingFrameOriginX, boundingFrameoriginY, boundingFrameWidth, boundingFrameHeight
                    FROM IMAGE_VARIANT WHERE slave = 'v3'
                    """,
                    in: db
                ),
                ["back|0.25|0.5|0.5|0.25"]
            )

            // A bounding circle with a diameter and a center, on an image without an outline.
            try CRUD.insertIntoBoundingCircle(
                for: db, colorHex: "#123456", isActive: false, opacity: 0.75, idleDiameter: 0.2,
                normalizedCenter: CGPoint(x: 0.25, y: 0.75),
                game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b", image: "b2"
            )
            XCTAssertEqual(
                try Self.rows("SELECT colorHex, isActive, opacity, idleDiameter, normalizedCenterX, normalizedCenterY FROM BOUNDING_CIRCLE WHERE image = 'b2'", in: db),
                ["#123456|0|0.75|0.2|0.25|0.75"]
            )

            // A label with an icon, an asset and a max AABB.
            try CRUD.insertIntoLabel(
                for: db, label: "l3", isActive: false, icon: "flame", assetsImageName: "asset", textColorHex: "#111",
                backgroundColorHex: "#222", opacity: 0.5, maxAABB: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b", image: "b2"
            )
            XCTAssertEqual(
                try Self.rows(
                    """
                    SELECT isActive, icon, assetsImageName, textColorHex, backgroundColorHex, opacity, maxAABBOriginX,
                        maxAABBOriginY, maxAABBWidth, maxAABBHeight
                    FROM LABEL WHERE label = 'l3'
                    """,
                    in: db
                ),
                ["0|flame|asset|#111|#222|0.5|0.1|0.2|0.3|0.4"]
            )

            // A solver tool.
            try CRUD.insertIntoTool(
                for: db, name: "solver", position: 3, assetsImageName: "solver.asset", isSolver: true,
                game: "g", map: "m", tab: "t0"
            )
            XCTAssertEqual(try Self.rows("SELECT isSolver FROM TOOL WHERE name = 'solver'", in: db), ["1"])
        }
    }


    func testInsertIntoTabLowercasesTheName() throws {
        try self.withHierarchy { db in
            try CRUD.insertIntoTab(for: db, name: "Side Quests", position: 3, rating: 3, game: "g", map: "m")

            XCTAssertEqual(try Self.rows("SELECT name, rating FROM TAB WHERE position = 3", in: db), ["side quests|3"])
        }
    }


    func testInsertConflictPolicies() throws {
        try self.withDatabase { db in
            try CRUD.insertIntoStudio(for: db, name: "lonely", position: 0)

            // The default is .fail.
            XCTAssertThrowsError(try CRUD.insertIntoStudio(for: db, name: "lonely", position: 1))
            XCTAssertEqual(try Self.position("STUDIO", "lonely", in: db), 0)

            try CRUD.insertIntoStudio(or: .ignore, for: db, name: "lonely", position: 2)
            XCTAssertEqual(try Self.position("STUDIO", "lonely", in: db), 0)

            try CRUD.insertIntoStudio(or: .replace, for: db, name: "lonely", position: 3)
            XCTAssertEqual(try Self.position("STUDIO", "lonely", in: db), 3)
            XCTAssertEqual(try Self.count("STUDIO", in: db), 1)
        }
    }


    func testInsertsFailOnAMissingParent() throws {
        try self.withHierarchy { db in
            XCTAssertThrowsError(try CRUD.insertIntoGame(for: db, name: "orphan", position: 1, studio: "missing"))
            XCTAssertThrowsError(try CRUD.insertIntoMap(for: db, name: "orphan", position: 3, game: "missing"))
            XCTAssertThrowsError(try CRUD.insertIntoHasSubmap(for: db, master: "m", slave: "missing", game: "g"))
            XCTAssertThrowsError(
                try CRUD.insertIntoHasSubgallery(for: db, master: "missing", slave: "c", game: "g", map: "m", tab: "t0", tool: "tl")
            )
            XCTAssertThrowsError(try Self.insertImage("orphan", position: 0, gallery: "missing", in: db))
            // Images only go in leaf galleries.
            XCTAssertThrowsError(try Self.insertImage("orphan", position: 0, gallery: "a", in: db))
            // Outlines only go on images.
            try CRUD.insertIntoVisualMedia(
                for: db, type: .video, format: "mp4", name: "clip", description: "", position: 3, searchLabel: nil,
                game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b"
            )
            XCTAssertThrowsError(
                try CRUD.insertIntoOutline(
                    for: db, resourceName: "o", colorHex: "#fff", isActive: true, opacity: 1,
                    boundingBox: CGRect(x: 0, y: 0, width: 0.5, height: 0.5),
                    game: "g", map: "m", tab: "t0", tool: "tl", gallery: "b", image: "clip"
                )
            )

            XCTAssertEqual(try Self.count("GAME", in: db), 1)
            XCTAssertEqual(try Self.count("MAP", in: db), 3)
            XCTAssertEqual(try Self.count("OUTLINE", in: db), 1)
            XCTAssertEqual(try Self.count("VISUAL_MEDIA", where: "name = 'orphan'", in: db), 0)
        }
    }


    // MARK: - STUDIO, GAME (by studio)

    func testDeleteStudioCascadesToItsGames() throws {
        try self.withGames { db in
            XCTAssertEqual(try CRUD.deleteStudio(for: db, studio: "missing"), 0)
            XCTAssertEqual(try CRUD.deleteStudio(for: db, studio: "s2"), 1)

            XCTAssertEqual(try Self.rows("SELECT name FROM STUDIO", in: db), ["s"])
            XCTAssertEqual(try Self.rows("SELECT name FROM GAME WHERE studio = 's2'", in: db), [])
            XCTAssertEqual(try Self.count("GAME", in: db), 3)
        }
    }


    func testDeleteGameOfStudioMatchesBothNameAndStudio() throws {
        try self.withGames { db in
            XCTAssertEqual(try CRUD.deleteGame(for: db, game: "g1", studio: "s2"), 0)
            XCTAssertNotNil(try Self.position("GAME", "g1", in: db))

            XCTAssertEqual(try CRUD.deleteGame(for: db, game: "g1", studio: "s"), 1)
            XCTAssertNil(try Self.position("GAME", "g1", in: db))
            // Its map went with it, and the other games kept their positions.
            XCTAssertEqual(try Self.count("MAP", in: db), 0)
            XCTAssertEqual(try Self.positions("GAME", ["g", "g2", "h0", "h1"], in: db), [0, 2, 0, 1])
        }
    }


    // MARK: - OUTLINE, BOUNDING CIRCLE

    func testDeleteOutlineForImageLeavesTheOtherOverlays() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteOutlineForImage(for: db, image: "B1", gallery: "B", tool: "TL", tab: "T0", map: "M", game: "G"),
                1
            )
            XCTAssertEqual(try Self.count("OUTLINE", in: db), 0)
            XCTAssertEqual(try Self.count("BOUNDING_CIRCLE", in: db), 1)
            XCTAssertEqual(try Self.count("LABEL", in: db), 2)

            XCTAssertEqual(
                try CRUD.deleteOutlineForImage(for: db, image: "b1", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g"),
                0
            )
        }
    }


    func testDeleteBoundingCircleForImageLeavesTheOtherOverlays() throws {
        try self.withHierarchy { db in
            // Another image's key matches nothing.
            XCTAssertEqual(
                try CRUD.deleteBoundingCircleForImage(for: db, image: "b2", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g"),
                0
            )
            XCTAssertEqual(
                try CRUD.deleteBoundingCircleForImage(for: db, image: "B1", gallery: "B", tool: "TL", tab: "T0", map: "M", game: "G"),
                1
            )
            XCTAssertEqual(try Self.count("BOUNDING_CIRCLE", in: db), 0)
            XCTAssertEqual(try Self.count("OUTLINE", in: db), 1)
            XCTAssertEqual(try Self.count("LABEL", in: db), 2)
        }
    }


    // MARK: - IMAGES

    func testDeleteFirstLevelImageWithoutDecrementCascadesToOverlays() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteFirstLevelImageForGallery(
                    for: db, image: "B1", gallery: "B", tool: "TL", tab: "T0", map: "M", game: "G"
                ),
                1
            )

            XCTAssertNil(try Self.position("VISUAL_MEDIA", "b1", in: db))
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b0", "b2", "v0", "v1", "v2"], in: db), [0, 2, 0, 1, 2])
            XCTAssertEqual(try Self.count("OUTLINE", in: db), 0)
            XCTAssertEqual(try Self.count("BOUNDING_CIRCLE", in: db), 0)
            XCTAssertEqual(try Self.count("LABEL", in: db), 0)
        }
    }


    func testDeleteFirstLevelImageWithDecrementShiftsTheFollowingMastersOnly() throws {
        try self.withHierarchy { db in
            // 1 deletion + b2's decrement; the variants of b0 keep their positions.
            XCTAssertEqual(
                try CRUD.deleteFirstLevelImageForGallery(
                    for: db, image: "b1", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ),
                2
            )
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b0", "b1", "b2", "v0", "v1", "v2"], in: db), [0, nil, 1, 0, 1, 2])
        }
    }


    func testDeleteMasterImageWithDecrementCascadesToItsVariants() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteFirstLevelImageForGallery(
                    for: db, image: "b0", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ),
                3
            )
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b0", "b1", "b2", "v0", "v1", "v2"], in: db), [nil, 0, 1, nil, nil, nil])
            XCTAssertEqual(try Self.count("IMAGE_VARIANT", in: db), 0)
            // b1's overlays are still there.
            XCTAssertEqual(try Self.count("OUTLINE", in: db), 1)
        }
    }


    func testDeleteFirstLevelImageThatDoesNotExist() throws {
        try self.withHierarchy { db in
            for shouldDecreasePositions in [false, true] {
                XCTAssertEqual(
                    try CRUD.deleteFirstLevelImageForGallery(
                        for: db, image: "missing", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g",
                        shouldDecreasePositions: shouldDecreasePositions
                    ),
                    0
                )
            }
            XCTAssertEqual(try Self.count("VISUAL_MEDIA", in: db), 7)
        }
    }


    func testDeleteFirstLevelImageWithDecrementAndUppercasedArguments() throws {
        try self.withHierarchy { db in
            let changes = try CRUD.deleteFirstLevelImageForGallery(
                for: db, image: "B1", gallery: "B", tool: "TL", tab: "T0", map: "M", game: "G", shouldDecreasePositions: true
            )

            // The DELETE lowercases its arguments, so b1 is gone.
            XCTAssertNil(try Self.position("VISUAL_MEDIA", "b1", in: db))

            // So does the decrement: b2 moves down.
            XCTAssertEqual(changes, 2)
            XCTAssertEqual(try Self.position("VISUAL_MEDIA", "b2", in: db), 1)
        }
    }


    func testDeleteImageVariantWithoutDecrement() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteImageVariant(for: db, variant: "V1", gallery: "B", tool: "TL", tab: "T0", map: "M", game: "G"),
                1
            )
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["v0", "v1", "v2", "b1", "b2"], in: db), [0, nil, 2, 1, 2])
            XCTAssertEqual(try Self.rows("SELECT slave FROM IMAGE_VARIANT ORDER BY slave", in: db), ["v0", "v2"])

            XCTAssertEqual(
                try CRUD.deleteImageVariant(for: db, variant: "missing", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g"),
                0
            )
        }
    }


    func testDeleteImageVariantWithDecrementShiftsItsSiblingVariantsOnly() throws {
        try self.withHierarchy { db in
            // v1 and v2 are decremented, v0 deleted.
            XCTAssertEqual(
                try CRUD.deleteImageVariant(
                    for: db, variant: "V0", gallery: "B", tool: "TL", tab: "T0", map: "M", game: "G", shouldDecreasePositions: true
                ),
                3
            )
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["v0", "v1", "v2", "b0", "b1", "b2"], in: db), [nil, 0, 1, 0, 1, 2])
            XCTAssertEqual(try Self.rows("SELECT slave FROM IMAGE_VARIANT ORDER BY slave", in: db), ["v1", "v2"])
        }
    }


    func testDeleteImageVariantWithDecrementOfAMissingMedia() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteImageVariant(
                    for: db, variant: "missing", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ),
                0
            )
            XCTAssertEqual(try Self.count("VISUAL_MEDIA", in: db), 7)
        }
    }


    func testDeleteImageVariantWithDecrementOfAMediaWithoutMaster() throws {
        try self.withHierarchy { db in
            // b1 has no master: it is deleted, and nothing is decremented.
            XCTAssertEqual(
                try CRUD.deleteImageVariant(
                    for: db, variant: "b1", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ),
                1
            )
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b0", "b1", "b2", "v1", "v2"], in: db), [0, nil, 2, 1, 2])
        }
    }


    func testBatchDeleteFirstLevelImagesWithoutDecrement() throws {
        try self.withHierarchy { db in
            var seen: [String] = []
            let deleted = try CRUD.batchDeleteFirstLevelImagesForGallery(
                for: db, gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g"
            ) { media in
                seen.append(media.getName())
                return media.getName() == "b1"
            }

            // Only the master medias are offered, in position order.
            XCTAssertEqual(seen, ["b0", "b1", "b2"])
            XCTAssertEqual(deleted, 1)
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b0", "b1", "b2"], in: db), [0, nil, 2])
        }
    }


    func testBatchDeleteFirstLevelImagesWithDecrement() throws {
        try self.withHierarchy { db in
            // b0 (with its variants): b1, b2 move down; a batch counts the deleted images only.
            XCTAssertEqual(
                try CRUD.batchDeleteFirstLevelImagesForGallery(
                    for: db, gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ) { $0.getName() == "b0" },
                1
            )
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b0", "b1", "b2"], in: db), [nil, 0, 1])
            XCTAssertEqual(try Self.count("IMAGE_VARIANT", in: db), 0)

            // The last image: nothing to decrement.
            XCTAssertEqual(
                try CRUD.batchDeleteFirstLevelImagesForGallery(
                    for: db, gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ) { $0.getName() == "b2" },
                1
            )
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b1", "b2"], in: db), [0, nil])
        }
    }


    func testBatchDeleteFirstLevelImagesOfAGalleryWithoutImages() throws {
        try self.withHierarchy { db in
            var calls = 0
            XCTAssertEqual(
                try CRUD.batchDeleteFirstLevelImagesForGallery(
                    for: db, gallery: "c", tool: "tl", tab: "t0", map: "m", game: "g"
                ) { _ in
                    calls += 1
                    return true
                },
                0
            )
            XCTAssertEqual(calls, 0)
        }
    }


    func testBatchDeleteSlaveImagesWithoutDecrement() throws {
        try self.withHierarchy { db in
            var seen: [String] = []
            let deleted = try CRUD.batchDeleteFirstSlaveImagesForImage(
                for: db, master: "B0", gallery: "B", tool: "TL", tab: "T0", map: "M", game: "G"
            ) { media in
                seen.append(media.getName())
                return media.getName() == "v1"
            }

            XCTAssertEqual(seen, ["v0", "v1", "v2"])
            XCTAssertEqual(deleted, 1)
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["v0", "v1", "v2"], in: db), [0, nil, 2])
            XCTAssertEqual(try Self.rows("SELECT slave FROM IMAGE_VARIANT ORDER BY slave", in: db), ["v0", "v2"])
        }
    }


    func testBatchDeleteSlaveImagesWithDecrement() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.batchDeleteFirstSlaveImagesForImage(
                    for: db, master: "b0", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ) { $0.getName() == "v0" },
                1
            )

            // The sibling variants close the gap; the gallery's first-level images stay.
            XCTAssertNil(try Self.position("VISUAL_MEDIA", "v0", in: db))
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["v1", "v2"], in: db), [0, 1])
            XCTAssertEqual(try Self.positions("VISUAL_MEDIA", ["b0", "b1", "b2"], in: db), [0, 1, 2])
            XCTAssertEqual(try Self.rows("SELECT slave FROM IMAGE_VARIANT ORDER BY slave", in: db), ["v1", "v2"])
        }
    }


    func testBatchDeletesOfMediasWhoseNamesAreNotLowercase() throws {
        try self.withHierarchy { db in
            // The insert functions store names as given, while the deletes lowercase them.
            try Self.insertImage("Mixed", position: 0, gallery: "c", in: db)

            let deletedImages = try CRUD.batchDeleteFirstLevelImagesForGallery(
                for: db, gallery: "c", tool: "tl", tab: "t0", map: "m", game: "g"
            ) { _ in true }
            XCTAssertNotNil(try Self.position("VISUAL_MEDIA", "Mixed", in: db))

            try Self.insertImage("MixedV", position: 3, gallery: "b", in: db)
            try Self.insertVariant(master: "b0", slave: "MixedV", in: db)

            let deletedVariants = try CRUD.batchDeleteFirstSlaveImagesForImage(
                for: db, master: "b0", gallery: "b", tool: "tl", tab: "t0", map: "m", game: "g"
            ) { $0.getName() == "MixedV" }
            XCTAssertNotNil(try Self.position("VISUAL_MEDIA", "MixedV", in: db))

            // Nothing was deleted, and the counts say so.
            XCTAssertEqual(deletedImages, 0)
            XCTAssertEqual(deletedVariants, 0)
        }
    }


    // MARK: - GALLERIES

    func testDeleteFirstLevelGalleryWithoutDecrementDeletesItsSubtree() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteFirstLevelGalleryForTool(for: db, gallery: "a", tool: "tl", tab: "t0", map: "m", game: "g"),
                5   // a, a1, a2, a3, a11
            )

            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", in: db),
                ["b|1", "c|2", "d|3", "d0|0", "d1|1"]
            )
            XCTAssertEqual(try Self.rows("SELECT master, slave FROM HAS_SUBGALLERY ORDER BY slave", in: db), ["d|d0", "d|d1"])
            XCTAssertNil(try Self.position("VISUAL_MEDIA", "x", in: db))
        }
    }


    func testDeleteFirstLevelGalleryWithDecrementShiftsTheFollowingFirstLevelGalleriesOnly() throws {
        try self.withHierarchy { db in
            // b, c, d decremented + a and its 4 subgalleries deleted.
            XCTAssertEqual(
                try CRUD.deleteFirstLevelGalleryForTool(
                    for: db, gallery: "a", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ),
                8
            )

            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", in: db),
                ["b|0", "c|1", "d|2", "d0|0", "d1|1"]
            )
        }
    }


    func testDeleteFirstLevelGalleryThatDoesNotExist() throws {
        try self.withHierarchy { db in
            for shouldDecreasePositions in [false, true] {
                XCTAssertEqual(
                    try CRUD.deleteFirstLevelGalleryForTool(
                        for: db, gallery: "missing", tool: "tl", tab: "t0", map: "m", game: "g",
                        shouldDecreasePositions: shouldDecreasePositions
                    ),
                    0
                )
            }
            XCTAssertEqual(try Self.count("GALLERY", in: db), 10)
        }
    }


    /// The subtree is deleted leaves first, one gallery per DELETE, and every gallery counts.
    func testDeleteGallerySubtreeOfThreeLevels() throws {
        try self.withHierarchy { db in
            try CRUD.insertIntoGallery(
                for: db, name: "a111", position: 0, assetsImageName: "a111.asset", game: "g", map: "m", tab: "t0", tool: "tl"
            )
            try db.run("UPDATE GALLERY SET assetsImageName = NULL WHERE name = 'a11'")
            try CRUD.insertIntoHasSubgallery(for: db, master: "a11", slave: "a111", game: "g", map: "m", tab: "t0", tool: "tl")

            XCTAssertEqual(
                try CRUD.deleteSubgalleryFromTool(
                    for: db, master: "a", gallery: "a1", tool: "tl", tab: "t0", map: "m", game: "g"
                ),
                3
            )
            XCTAssertEqual(try Self.positions("GALLERY", ["a1", "a11", "a111", "a2", "a3"], in: db), [nil, nil, nil, 1, 2])
            XCTAssertEqual(try Self.count("HAS_SUBGALLERY", where: "master IN ('a1', 'a11')", in: db), 0)
        }
    }


    func testDeleteFirstLevelGalleryOnASubgallery() throws {
        try self.withHierarchy { db in
            var thrown: Error?
            do {
                try CRUD.deleteFirstLevelGalleryForTool(for: db, gallery: "a1", tool: "tl", tab: "t0", map: "m", game: "g")
            } catch {
                thrown = error
            }

            XCTAssertNil(thrown)
            XCTAssertNil(try Self.position("GALLERY", "a1", in: db))
        }
    }


    func testDeleteSubgalleryWithoutMasterArgument() throws {
        try self.withHierarchy { db in
            for gallery in ["a2", "b"] {
                var thrown: Error?
                do {
                    try CRUD.deleteSubgalleryFromTool(for: db, gallery: gallery, tool: "tl", tab: "t0", map: "m", game: "g")
                } catch {
                    thrown = error
                }

                XCTAssertNil(thrown)
                XCTAssertNil(try Self.position("GALLERY", gallery, in: db))
            }
        }
    }


    func testDeleteSubgalleryWithoutDecrement() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteSubgalleryFromTool(
                    for: db, master: "a", gallery: "a1", tool: "tl", tab: "t0", map: "m", game: "g"
                ),
                2   // a1, a11
            )
            XCTAssertEqual(try Self.positions("GALLERY", ["a", "a1", "a11", "a2", "a3"], in: db), [0, nil, nil, 1, 2])
            XCTAssertEqual(
                try Self.rows("SELECT master, slave FROM HAS_SUBGALLERY ORDER BY slave", in: db),
                ["a|a2", "a|a3", "d|d0", "d|d1"]
            )
        }
    }


    func testDeleteSubgalleryWithDecrementShiftsItsSiblingsOnly() throws {
        try self.withHierarchy { db in
            // a2, a3 decremented + a1, a11 deleted.
            XCTAssertEqual(
                try CRUD.deleteSubgalleryFromTool(
                    for: db, master: "a", gallery: "a1", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ),
                4
            )
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", in: db),
                ["a|0", "a2|0", "a3|1", "b|1", "c|2", "d|3", "d0|0", "d1|1"]
            )
        }
    }


    func testDeleteSubgalleryWithDecrementThatDoesNotExist() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteSubgalleryFromTool(
                    for: db, master: "a", gallery: "missing", tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true
                ),
                0
            )
            XCTAssertEqual(try Self.count("GALLERY", in: db), 10)
        }
    }


    func testBatchDeleteFirstLevelGalleries() throws {
        try self.withHierarchy { db in
            var seen: [String] = []
            XCTAssertEqual(
                try CRUD.batchDeleteFirstLevelGalleryForTool(
                    for: db, tool: "tl", tab: "t0", map: "m", game: "g",
                    shouldRemove: { gallery in
                        seen.append(gallery.getName())
                        return gallery.getName() == "c"
                    },
                    shouldDecreasePositions: true
                ),
                1
            )
            XCTAssertEqual(seen, ["a", "b", "c", "d"])
            XCTAssertEqual(try Self.positions("GALLERY", ["a", "b", "c", "d"], in: db), [0, 1, nil, 2])
            XCTAssertEqual(try Self.count("GALLERY_SEARCH_TOKEN", in: db), 0)

            // a and d have subgalleries.
            let deleted = try CRUD.batchDeleteFirstLevelGalleryForTool(
                for: db, tool: "tl", tab: "t0", map: "m", game: "g",
                shouldRemove: { ["a", "d"].contains($0.getName()) }
            )
            XCTAssertEqual(try Self.rows("SELECT name, position FROM GALLERY", in: db), ["b|1"])

            // a, a1, a2, a3, a11 + d, d0, d1.
            XCTAssertEqual(deleted, 8)
        }
    }


    func testBatchDeleteSubgalleriesOfMaster() throws {
        try self.withHierarchy { db in
            var seen: [String] = []
            XCTAssertEqual(
                try CRUD.batchDeleteSubgalleriesOfMasterForTool(
                    for: db, master: "a", tool: "tl", tab: "t0", map: "m", game: "g",
                    shouldRemove: { gallery in
                        seen.append(gallery.getName())
                        return gallery.getName() == "a2"
                    },
                    shouldDecreasePositions: true
                ),
                1
            )
            XCTAssertEqual(seen, ["a1", "a2", "a3"])
            XCTAssertEqual(try Self.positions("GALLERY", ["a1", "a2", "a3", "b"], in: db), [0, nil, 1, 1])
            XCTAssertNil(try Self.position("VISUAL_MEDIA", "x", in: db))

            // a1 has a subgallery.
            let deleted = try CRUD.batchDeleteSubgalleriesOfMasterForTool(
                for: db, master: "a", tool: "tl", tab: "t0", map: "m", game: "g",
                shouldRemove: { $0.getName() == "a1" }
            )
            XCTAssertEqual(try Self.positions("GALLERY", ["a1", "a11", "a3"], in: db), [nil, nil, 1])

            // a1, a11.
            XCTAssertEqual(deleted, 2)
        }
    }


    func testBatchDeletesOfGalleriesWhoseNamesAreNotLowercase() throws {
        try self.withHierarchy { db in
            try CRUD.insertIntoGallery(
                for: db, name: "Mixed", position: 4, assetsImageName: "asset", game: "g", map: "m", tab: "t0", tool: "tl"
            )
            let deletedGalleries = try CRUD.batchDeleteFirstLevelGalleryForTool(
                for: db, tool: "tl", tab: "t0", map: "m", game: "g", shouldRemove: { $0.getName() == "Mixed" }
            )
            XCTAssertNotNil(try Self.position("GALLERY", "Mixed", in: db))

            try CRUD.insertIntoGallery(
                for: db, name: "MixedSub", position: 2, assetsImageName: "asset", game: "g", map: "m", tab: "t0", tool: "tl"
            )
            try CRUD.insertIntoHasSubgallery(for: db, master: "d", slave: "MixedSub", game: "g", map: "m", tab: "t0", tool: "tl")
            let deletedSubgalleries = try CRUD.batchDeleteSubgalleriesOfMasterForTool(
                for: db, master: "d", tool: "tl", tab: "t0", map: "m", game: "g", shouldRemove: { $0.getName() == "MixedSub" }
            )
            XCTAssertNotNil(try Self.position("GALLERY", "MixedSub", in: db))

            XCTAssertEqual(deletedGalleries, 0)
            XCTAssertEqual(deletedSubgalleries, 0)
        }
    }


    // MARK: - TOOLS

    func testDeleteToolWithoutDecrementCascadesToItsGalleries() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(try CRUD.deleteTool(for: db, tool: "TL", tab: "T0", map: "M", game: "G"), 1)
            XCTAssertEqual(try Self.positions("TOOL", ["tl", "tl1", "tl2"], in: db), [nil, 1, 2])
            XCTAssertEqual(try Self.count("GALLERY", in: db), 0)
            XCTAssertEqual(try Self.count("VISUAL_MEDIA", in: db), 0)

            XCTAssertEqual(try CRUD.deleteTool(for: db, tool: "missing", tab: "t0", map: "m", game: "g"), 0)
        }
    }


    func testDeleteToolWithDecrement() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(
                try CRUD.deleteTool(for: db, tool: "tl", tab: "t0", map: "m", game: "g", shouldDecreasePositions: true),
                3
            )
            XCTAssertEqual(try Self.positions("TOOL", ["tl", "tl1", "tl2"], in: db), [nil, 0, 1])
        }
    }


    func testBatchDeleteToolsForTab() throws {
        try self.withHierarchy { db in
            var seen: [String] = []
            XCTAssertEqual(
                try CRUD.batchDeleteToolsForTab(
                    for: db, tab: "t0", map: "m", game: "g",
                    shouldRemove: { tool in
                        seen.append(tool.getName())
                        return tool.getName() != "tl1"
                    },
                    shouldDecreasePositions: true
                ),
                2
            )
            XCTAssertEqual(seen, ["tl", "tl1", "tl2"])
            XCTAssertEqual(try Self.rows("SELECT name, position FROM TOOL", in: db), ["tl1|0"])

            XCTAssertEqual(
                try CRUD.batchDeleteToolsForTab(for: db, tab: "t0", map: "m", game: "g", shouldRemove: { _ in true }),
                1
            )
            XCTAssertEqual(try Self.count("TOOL", in: db), 0)
        }
    }


    // MARK: - TABS

    func testDeleteTabWithoutDecrement() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(try CRUD.deleteTab(for: db, tab: "T1", map: "M", game: "G"), 1)
            XCTAssertEqual(try Self.positions("TAB", ["t0", "t1", "t2"], in: db), [0, nil, 2])
            XCTAssertEqual(try CRUD.deleteTab(for: db, tab: "missing", map: "m", game: "g"), 0)
        }
    }


    func testDeleteTabWithDecrementCascadesToItsTools() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(try CRUD.deleteTab(for: db, tab: "T0", map: "m", game: "g", shouldDecreasePositions: true), 3)
            XCTAssertEqual(try Self.positions("TAB", ["t0", "t1", "t2"], in: db), [nil, 0, 1])
            XCTAssertEqual(try Self.count("TOOL", in: db), 0)
            XCTAssertEqual(try Self.count("GALLERY", in: db), 0)
        }
    }


    func testBatchDeleteTabsForMap() throws {
        try self.withHierarchy { db in
            var seen: [String] = []
            // A batch counts the deleted tabs only: t0 and t2.
            XCTAssertEqual(
                try CRUD.batchDeleteTabsForMap(
                    for: db, map: "m", game: "g",
                    shouldRemove: { tab in
                        seen.append(tab.getName())
                        return tab.getName() != "t1"
                    },
                    shouldDecreasePositions: true
                ),
                2
            )
            XCTAssertEqual(seen, ["t0", "t1", "t2"])
            XCTAssertEqual(try Self.rows("SELECT name, position FROM TAB", in: db), ["t1|0"])

            XCTAssertEqual(try CRUD.batchDeleteTabsForMap(for: db, map: "m", game: "g", shouldRemove: { _ in false }), 0)
            XCTAssertEqual(try CRUD.batchDeleteTabsForMap(for: db, map: "m", game: "g", shouldRemove: { _ in true }), 1)
            XCTAssertEqual(try Self.count("TAB", in: db), 0)
        }
    }


    // MARK: - MAPS

    func testDeleteFirstLevelMapWithoutDecrementCascadesToItsTabs() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(try CRUD.deleteFirstLevelMap(for: db, map: "M", game: "G"), 1)
            XCTAssertEqual(try Self.positions("MAP", ["m", "m1", "m2"], in: db), [nil, 1, 2])
            XCTAssertEqual(try Self.count("TAB", in: db), 0)
            XCTAssertEqual(try Self.count("TOOL", in: db), 0)
        }
    }


    func testDeleteFirstLevelMapWithDecrement() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(try CRUD.deleteFirstLevelMap(for: db, map: "m", game: "g", shouldDecreasePositions: true), 3)
            XCTAssertEqual(try Self.positions("MAP", ["m", "m1", "m2"], in: db), [nil, 0, 1])
        }
    }


    func testDeleteMapThatDoesNotExist() throws {
        try self.withHierarchy { db in
            XCTAssertEqual(try CRUD.deleteMap(for: db, map: "missing", game: "g"), 0)

            XCTAssertEqual(try CRUD.deleteFirstLevelMap(for: db, map: "missing", game: "g"), 0)
            XCTAssertEqual(try Self.count("MAP", in: db), 3)
        }
    }


    func testDeleteMapWithSubmaps() throws {
        try self.withSubmaps { db in
            // p, p0, p1, p00: the whole subtree goes, leaves first.
            XCTAssertEqual(try CRUD.deleteMap(for: db, map: "P", game: "SG"), 4)
            XCTAssertEqual(try Self.rows("SELECT name FROM MAP", in: db), ["q"])
            XCTAssertEqual(try Self.count("HAS_SUBMAP", in: db), 0)
            XCTAssertEqual(try Self.count("TAB", in: db), 0)
        }
    }


    func testDeleteSubmapOfAMapWithoutMaster() throws {
        try self.withSubmaps { db in
            for shouldDecreasePositions in [false, true] {
                XCTAssertEqual(
                    try CRUD.deleteSubmapOfMap(for: db, map: "q", game: "sg", shouldDecreasePositions: shouldDecreasePositions),
                    0
                )
            }
            XCTAssertEqual(try Self.position("MAP", "q", in: db), 1)
        }
    }


    func testBatchDeleteFirstLevelMapsForGame() throws {
        try self.withHierarchy { db in
            var seen: [String] = []
            try CRUD.batchDeleteFirstLevelMapsForGame(
                for: db, game: "g",
                shouldRemove: { map in
                    seen.append(map.getName())
                    return map.getName() == "m1"
                },
                shouldDecreasePositions: true
            )
            XCTAssertEqual(seen, ["m", "m1", "m2"])
            XCTAssertEqual(try Self.positions("MAP", ["m", "m1", "m2"], in: db), [0, nil, 1])
        }
    }


    func testBatchDeleteFirstLevelMapsForGameWithSubmaps() throws {
        try self.withSubmaps { db in
            var seen: [String] = []
            try CRUD.batchDeleteFirstLevelMapsForGame(
                for: db, game: "sg",
                shouldRemove: { map in
                    seen.append(map.getName())
                    return map.getName() == "q"
                }
            )
            // Only the first-level maps are offered.
            XCTAssertEqual(seen, ["p", "q"])
            XCTAssertNil(try Self.position("MAP", "q", in: db))
            XCTAssertEqual(try Self.count("MAP", in: db), 4)
        }
    }


    func testBatchDeleteFirstLevelSubmapsForMap() throws {
        try self.withSubmaps { db in
            var seen: [String] = []
            try CRUD.batchDeleteFirstLevelSubmapsForMap(
                for: db, master: "p", game: "sg",
                shouldRemove: { map in
                    seen.append(map.getName())
                    return map.getName() == "p1"
                }
            )
            XCTAssertEqual(seen, ["p0", "p1"])
            XCTAssertNil(try Self.position("MAP", "p1", in: db))
            XCTAssertEqual(try Self.rows("SELECT master, slave FROM HAS_SUBMAP ORDER BY slave", in: db), ["p|p0", "p0|p00"])
            XCTAssertEqual(try Self.rows("SELECT name FROM TAB", in: db), ["tp00"])
        }
    }


    // MARK: - GAMES

    func testDeleteGameWithoutDecrement() throws {
        try self.withGames { db in
            XCTAssertEqual(try CRUD.deleteGame(for: db, game: "G1", shouldDecreasePositions: false), 1)
            XCTAssertEqual(try Self.positions("GAME", ["g", "g1", "g2", "h0", "h1"], in: db), [0, nil, 2, 0, 1])
            XCTAssertEqual(try Self.count("MAP", in: db), 0)

            XCTAssertEqual(try CRUD.deleteGame(for: db, game: "missing", shouldDecreasePositions: false), 0)
        }
    }


    func testDeleteGameWithDecrement() throws {
        try self.withGames { db in
            // g deleted + g1, g2 decremented; the other studio's games stay.
            XCTAssertEqual(try CRUD.deleteGame(for: db, game: "G", shouldDecreasePositions: true), 3)
            XCTAssertEqual(try Self.positions("GAME", ["g", "g1", "g2"], in: db), [nil, 0, 1])
            XCTAssertEqual(try Self.positions("GAME", ["h0", "h1"], in: db), [0, 1])

            XCTAssertThrowsError(try CRUD.deleteGame(for: db, game: "missing", shouldDecreasePositions: true))
        }
    }


    func testBatchDeleteGames() throws {
        try self.withGames { db in
            var seen: [String] = []
            // g1 deleted (g2 decremented, not counted).
            XCTAssertEqual(
                try CRUD.batchDeleteGames(
                    for: db,
                    shouldRemove: { game in
                        seen.append(game.getName())
                        return game.getName() == "g1"
                    },
                    shouldDecreasePositions: true
                ),
                1
            )
            XCTAssertEqual(Set(seen), ["g", "g1", "g2", "h0", "h1"])
            XCTAssertEqual(try Self.positions("GAME", ["g", "g1", "g2", "h0", "h1"], in: db), [0, nil, 1, 0, 1])

            XCTAssertEqual(try CRUD.batchDeleteGames(for: db, shouldRemove: { $0.getName().hasPrefix("h") }), 2)
            XCTAssertEqual(try Self.rows("SELECT name, position FROM GAME ORDER BY name", in: db), ["g|0", "g2|1"])
        }
    }
}
