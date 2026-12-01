import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel

// BEGIN TEMP DB
/// A `DBMSService` whose database is a fresh temporary file for each test.
internal final class TriggerTestsDB: DBMSService {
    static let DB_NAME: String = "ztron_trigger_tests.sqlite3"
    nonisolated(unsafe) private(set) static var path: String = ""

    private init() { }

    static func openDB(caller: String) throws -> SQLite.Connection {
        return try Self.openDB(path: Self.path, caller: caller)
    }

    /// Points the service at a new, empty database file.
    static func reset() {
        Self.path = NSTemporaryDirectory().appending("ztron-trigger-tests-\(UUID().uuidString).sqlite3")
    }

    /// Closes the shared connection and deletes the database file.
    static func dispose() {
        _ = try? Self.closeDB(path: Self.path)
        for suffix in ["", "-journal", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: Self.path + suffix)
        }
    }
}

/// The message and the primary result code of the error SQLite reported, if `error` is one.
private func sqliteFailure(_ error: Error) -> (message: String, code: Int32)? {
    guard case let SQLite.Result.error(message, code) = error else { return nil }
    return (message, code)
}
// END TEMP DB


/// Behaviour of each trigger created by `DBMSService.make()`: every test performs the operation the trigger guards or
/// cascades on a fresh database and asserts the exact outcome, either the `RAISE` message or the rows left.
///
/// `MigratedDumpTriggerTests` runs every test again on a production database migrated by `SchemaMigrator`.
class TriggerTests: XCTestCase {
    private var db: SQLite.Connection!

    /// Creates the schema the tests run against in the database of `TriggerTestsDB`, whose file does not exist yet, and
    /// leaves it without rows. The default is a database created from nothing by `make()`.
    class func prepareEmptyDatabase() throws {
        try TriggerTestsDB.make()
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        TriggerTestsDB.reset()
        try Self.prepareEmptyDatabase()
        self.db = try TriggerTestsDB.openDB(caller: #function)

        XCTAssertEqual(try self.db.scalar("PRAGMA foreign_keys") as? Int64, 1)
        XCTAssertEqual(try self.db.scalar("PRAGMA recursive_triggers") as? Int64, 1)

        try self.db.execute("""
            INSERT INTO STUDIO (name, position) VALUES ('studio', 0);
            INSERT INTO GAME (name, position, studio) VALUES ('game', 0, 'studio');
            INSERT INTO MAP (name, position, game) VALUES ('map', 0, 'game');
            INSERT INTO TAB (name, position, rating, game, map) VALUES ('tab', 0, 0, 'game', 'map');
            INSERT INTO TOOL (name, position, assetsImageName, isSolver, tab, game, map) VALUES
                ('tool', 0, 'asset', 0, 'tab', 'game', 'map'),
                ('tool2', 1, 'asset', 0, 'tab', 'game', 'map');
        """)
    }

    override func tearDown() {
        self.db = nil
        TriggerTestsDB.dispose()
        super.tearDown()
    }

    // MARK: - VISUAL_MEDIA

    func testForbidEmptyExtensionForVideo() throws {
        let message = "videos must have nonempty extension, image must not provide an extension."

        try self.gallery("gallery")
        self.assertRaises(message) { try self.media("video without extension", in: "gallery", type: "video", extension: nil) }
        self.assertRaises(message) { try self.media("image with extension", in: "gallery", type: "image", extension: "jpg") }

        try self.media("video", in: "gallery", type: "video", extension: "mp4")
        try self.media("image", in: "gallery", type: "image", extension: nil)
        try self.media("other without extension", in: "gallery", type: "other", extension: nil)
        try self.media("other with extension", in: "gallery", type: "other", extension: "bin")

        XCTAssertEqual(
            try self.rows("SELECT name, type, IFNULL(extension, 'NULL') FROM VISUAL_MEDIA ORDER BY name"),
            ["image|image|NULL", "other with extension|other|bin", "other without extension|other|NULL", "video|video|mp4"]
        )
    }

    func testForbidAttachingImageToMaster() throws {
        let message = "Attempting to attach an image to a master gallery, on insert on table VISUAL_MEDIA"

        try self.gallery("master")
        try self.gallery("slave")
        try self.gallery("master", tool: "tool2")
        try self.subgallery(master: "master", slave: "slave")

        self.assertRaises(message) { try self.media("image", in: "master") }

        // The whole key of the gallery is compared: its namesake under another tool is not a master, and takes images.
        try self.media("image", in: "master", tool: "tool2")
        try self.media("image", in: "slave")
        XCTAssertEqual(
            try self.rows("SELECT name, gallery, tool FROM VISUAL_MEDIA ORDER BY tool, gallery"),
            ["image|slave|tool", "image|master|tool2"]
        )
    }

    func testCascadeMasterDeleteFromImage() throws {
        try self.gallery("gallery")
        try self.gallery("other")
        try self.gallery("gallery", tool: "tool2")

        // (gallery, tool): root -> zoom -> zoomZoom, root -> rave
        for name in ["root", "zoom", "zoomZoom", "rave", "unrelated"] {
            try self.media(name, in: "gallery")
        }
        try self.variant(master: "root", slave: "zoom", in: "gallery")
        try self.variant(master: "zoom", slave: "zoomZoom", in: "gallery")
        try self.variant(master: "root", slave: "rave", in: "gallery")

        // (other, tool): zoom -> zoomOfOther, a namesake of 'zoom' in another gallery
        try self.media("zoom", in: "other")
        try self.media("zoomOfOther", in: "other")
        try self.variant(master: "zoom", slave: "zoomOfOther", in: "other")

        // (gallery, tool2): zoom -> zoomOfTool2 -> zoomOfZoomOfTool2, a namesake of 'zoom' under another tool
        for name in ["zoom", "zoomOfTool2", "zoomOfZoomOfTool2"] {
            try self.media(name, in: "gallery", tool: "tool2")
        }
        try self.variant(master: "zoom", slave: "zoomOfTool2", in: "gallery", tool: "tool2")
        try self.variant(master: "zoomOfTool2", slave: "zoomOfZoomOfTool2", in: "gallery", tool: "tool2")

        // Deleting ('zoom', gallery, tool) deletes its own slave zoomZoom and the variant row that ties it to root. The
        // namesakes in the other gallery and under the other tool keep their slaves.
        try self.db.run("DELETE FROM VISUAL_MEDIA WHERE name = 'zoom' AND gallery = 'gallery' AND tool = 'tool'")

        XCTAssertEqual(
            try self.rows("SELECT name, gallery, tool FROM VISUAL_MEDIA ORDER BY tool, gallery, name"),
            [
                "rave|gallery|tool", "root|gallery|tool", "unrelated|gallery|tool",
                "zoom|other|tool", "zoomOfOther|other|tool",
                "zoom|gallery|tool2", "zoomOfTool2|gallery|tool2", "zoomOfZoomOfTool2|gallery|tool2",
            ]
        )
        XCTAssertEqual(
            try self.rows("SELECT master, slave, gallery, tool FROM IMAGE_VARIANT ORDER BY tool, gallery, master, slave"),
            [
                "root|rave|gallery|tool", "zoom|zoomOfOther|other|tool",
                "zoom|zoomOfTool2|gallery|tool2", "zoomOfTool2|zoomOfZoomOfTool2|gallery|tool2",
            ]
        )

        // Deleting the root of a chain removes the whole chain, through the recursive triggers.
        try self.db.run("DELETE FROM VISUAL_MEDIA WHERE name = 'zoom' AND tool = 'tool2'")

        XCTAssertEqual(
            try self.rows("SELECT name, gallery, tool FROM VISUAL_MEDIA ORDER BY tool, gallery, name"),
            ["rave|gallery|tool", "root|gallery|tool", "unrelated|gallery|tool", "zoom|other|tool", "zoomOfOther|other|tool"]
        )
        XCTAssertEqual(
            try self.rows("SELECT master, slave, gallery, tool FROM IMAGE_VARIANT ORDER BY tool, gallery, master, slave"),
            ["root|rave|gallery|tool", "zoom|zoomOfOther|other|tool"]
        )

        try self.db.run("DELETE FROM VISUAL_MEDIA WHERE name = 'root'")

        XCTAssertEqual(
            try self.rows("SELECT name, gallery FROM VISUAL_MEDIA ORDER BY gallery, name"),
            ["unrelated|gallery", "zoom|other", "zoomOfOther|other"]
        )
        XCTAssertEqual(try self.rows("SELECT master, slave FROM IMAGE_VARIANT"), ["zoom|zoomOfOther"])
    }

    func testCascadeMasterRenameFromImage() throws {
        try self.gallery("gallery")
        try self.gallery("other")

        // (gallery, tool): root -> zoom -> zoom_zoom
        for name in ["root", "zoom", "zoom_zoom"] {
            try self.media(name, in: "gallery")
        }
        try self.variant(master: "root", slave: "zoom", in: "gallery")
        try self.variant(master: "zoom", slave: "zoom_zoom", in: "gallery")

        // (other, tool): root -> root_variant, a namesake of 'root' in another gallery
        try self.media("root", in: "other")
        try self.media("root_variant", in: "other")
        try self.variant(master: "root", slave: "root_variant", in: "other")

        // Renaming a master, through the CRUD call the app uses, takes its variants along; the namesake keeps its own.
        try CRUD.updateVisualMediaName(
            for: self.db, newName: "root2", currentName: "root", gallery: "gallery", tool: "tool", tab: "tab", map: "map", game: "game"
        )
        XCTAssertEqual(
            try self.rows("SELECT master, slave, gallery FROM IMAGE_VARIANT ORDER BY gallery, master"),
            ["root2|zoom|gallery", "zoom|zoom_zoom|gallery", "root|root_variant|other"]
        )

        // Renaming a media that is both a slave and a master updates both sides: the foreign key the slave side, the
        // trigger the master side.
        try CRUD.updateVisualMediaName(
            for: self.db, newName: "zoom2", currentName: "zoom", gallery: "gallery", tool: "tool", tab: "tab", map: "map", game: "game"
        )
        XCTAssertEqual(
            try self.rows("SELECT master, slave, gallery FROM IMAGE_VARIANT ORDER BY gallery, master"),
            ["root2|zoom2|gallery", "zoom2|zoom_zoom|gallery", "root|root_variant|other"]
        )

        // The links are live: deleting the renamed root deletes its whole subtree.
        try self.db.run("DELETE FROM VISUAL_MEDIA WHERE name = 'root2'")
        XCTAssertEqual(try self.rows("SELECT name, gallery FROM VISUAL_MEDIA ORDER BY name"), ["root|other", "root_variant|other"])
        XCTAssertEqual(try self.rows("SELECT master, slave FROM IMAGE_VARIANT"), ["root|root_variant"])
    }

    // MARK: - IMAGE_VARIANT

    func testMasterReferentialIntegrityImageVariant() throws {
        let message = "Attempted to add a new image variant before inserting master into VISUAL_MEDIA"

        try self.gallery("gallery")
        try self.gallery("other")
        try self.media("master", in: "gallery")
        try self.media("slave", in: "gallery")
        try self.media("master of other", in: "other")

        self.assertRaises(message) { try self.variant(master: "missing", slave: "slave", in: "gallery") }
        self.assertRaises(message) { try self.variant(master: "master of other", slave: "slave", in: "gallery") }

        try self.variant(master: "master", slave: "slave", in: "gallery")
        XCTAssertEqual(try self.rows("SELECT master, slave FROM IMAGE_VARIANT"), ["master|slave"])
    }

    func testImageVariantBoundingFrameNullityValidation() throws {
        let message = "bounding frame attributes must be either all NULL or all NOT NULL when inserting on table IMAGE_VARIANT"

        try self.gallery("gallery")
        for name in ["master", "partial", "wide", "tall", "farOrigin", "null", "full"] {
            try self.media(name, in: "gallery")
        }

        self.assertRaises(message) { try self.variant(master: "master", slave: "partial", in: "gallery", frame: (0.1, nil, 0.5, 0.5)) }
        self.assertRaises(message) { try self.variant(master: "master", slave: "wide", in: "gallery", frame: (0.1, 0.1, 1.5, 0.5)) }
        self.assertRaises(message) { try self.variant(master: "master", slave: "tall", in: "gallery", frame: (0.1, 0.1, 0.5, -0.1)) }

        // Only the width and the height are range-checked, not the origin.
        try self.variant(master: "master", slave: "farOrigin", in: "gallery", frame: (5, -3, 1, 0))
        try self.variant(master: "master", slave: "null", in: "gallery", frame: (nil, nil, nil, nil))
        try self.variant(master: "master", slave: "full", in: "gallery", frame: (0.1, 0.2, 0.3, 0.4))

        XCTAssertEqual(
            try self.rows("SELECT slave FROM IMAGE_VARIANT ORDER BY slave"),
            ["farOrigin", "full", "null"]
        )
    }

    // MARK: - HAS_SUBGALLERY

    func testMasterReferentialIntegritySubgallery() throws {
        let message = "Attempted to add a new Subgallery before inserting master into Gallery"

        try self.gallery("master")
        try self.gallery("slave")
        try self.gallery("master of tool2", tool: "tool2")

        self.assertRaises(message) { try self.subgallery(master: "missing", slave: "slave") }
        self.assertRaises(message) { try self.subgallery(master: "master of tool2", slave: "slave") }

        try self.subgallery(master: "master", slave: "slave")
        XCTAssertEqual(try self.rows("SELECT master, slave FROM HAS_SUBGALLERY"), ["master|slave"])
    }

    func testForbidMasterContainingImages() throws {
        let message = "Attempting to create a relationship between two galleries where the master has at least one associated image, on insert on table HAS_SUBGALLERY"

        try self.gallery("with image")
        try self.gallery("empty")
        try self.gallery("slave")
        try self.gallery("empty", tool: "tool2")
        try self.gallery("slave", tool: "tool2")
        try self.media("image", in: "with image")
        try self.media("image", in: "empty", tool: "tool2")

        self.assertRaises(message) { try self.subgallery(master: "with image", slave: "slave") }
        self.assertRaises(message) { try self.subgallery(master: "empty", slave: "slave", tool: "tool2") }

        // The whole key of the master is compared: the image in its namesake under tool2 does not count.
        try self.subgallery(master: "empty", slave: "slave")
        XCTAssertEqual(try self.rows("SELECT master, slave, tool FROM HAS_SUBGALLERY"), ["empty|slave|tool"])
    }

    // MARK: - GALLERY

    func testCascadeMasterDeleteFromGallery() throws {
        // tool: root -> a -> (b -> d, c), plus an unrelated gallery
        for name in ["root", "a", "b", "c", "d", "unrelated"] {
            try self.gallery(name)
        }
        try self.subgallery(master: "root", slave: "a")
        try self.subgallery(master: "a", slave: "b")
        try self.subgallery(master: "a", slave: "c")
        try self.subgallery(master: "b", slave: "d")
        try self.media("image of c", in: "c")
        try self.media("image of d", in: "d")

        // tool2: a -> x -> y, a namesake of 'a' under another tool
        for name in ["a", "x", "y"] {
            try self.gallery(name, tool: "tool2")
        }
        try self.subgallery(master: "a", slave: "x", tool: "tool2")
        try self.subgallery(master: "x", slave: "y", tool: "tool2")
        try self.media("image of y", in: "y", tool: "tool2")

        // Deleting ('a', tool) deletes its whole subtree: b and c, then d through the recursive triggers. The foreign keys
        // of HAS_SUBGALLERY and VISUAL_MEDIA cascade their rows. The subtree of ('a', tool2) stays.
        try self.db.run("DELETE FROM GALLERY WHERE name = 'a' AND tool = 'tool'")

        XCTAssertEqual(
            try self.rows("SELECT name, tool FROM GALLERY ORDER BY tool, name"),
            ["root|tool", "unrelated|tool", "a|tool2", "x|tool2", "y|tool2"]
        )
        XCTAssertEqual(
            try self.rows("SELECT master, slave, tool FROM HAS_SUBGALLERY ORDER BY tool, master, slave"),
            ["a|x|tool2", "x|y|tool2"]
        )
        XCTAssertEqual(try self.rows("SELECT name FROM VISUAL_MEDIA ORDER BY name"), ["image of y"])

        // Deleting a slave deletes its own subtree and its relationship with its master, and leaves the master.
        try self.db.run("DELETE FROM GALLERY WHERE name = 'x' AND tool = 'tool2'")

        XCTAssertEqual(
            try self.rows("SELECT name, tool FROM GALLERY ORDER BY tool, name"),
            ["root|tool", "unrelated|tool", "a|tool2"]
        )
        XCTAssertEqual(try self.rows("SELECT master, slave, tool FROM HAS_SUBGALLERY"), [])
        XCTAssertEqual(try self.rows("SELECT name FROM VISUAL_MEDIA"), [])
    }

    func testCascadeMasterRenameFromGallery() throws {
        // tool: root -> a -> b, with an image in b
        for name in ["root", "a", "b"] {
            try self.gallery(name)
        }
        try self.subgallery(master: "root", slave: "a")
        try self.subgallery(master: "a", slave: "b")
        try self.media("image of b", in: "b")

        // tool2: root -> x, a namesake of 'root' under another tool
        try self.gallery("root", tool: "tool2")
        try self.gallery("x", tool: "tool2")
        try self.subgallery(master: "root", slave: "x", tool: "tool2")

        // Renaming a master, through the CRUD call the app uses, takes its subgalleries along; the namesake keeps its own.
        try CRUD.updateGalleryName(for: self.db, newGalleryName: "root2", gallery: "root", tool: "tool", tab: "tab", map: "map", game: "game")
        XCTAssertEqual(
            try self.rows("SELECT master, slave, tool FROM HAS_SUBGALLERY ORDER BY tool, master"),
            ["a|b|tool", "root2|a|tool", "root|x|tool2"]
        )

        // Renaming a gallery that is both a slave and a master updates both sides: the foreign key the slave side, the
        // trigger the master side.
        try CRUD.updateGalleryName(for: self.db, newGalleryName: "a2", gallery: "a", tool: "tool", tab: "tab", map: "map", game: "game")
        XCTAssertEqual(
            try self.rows("SELECT master, slave, tool FROM HAS_SUBGALLERY ORDER BY tool, master"),
            ["a2|b|tool", "root2|a2|tool", "root|x|tool2"]
        )

        // The links are live: deleting the renamed root deletes its whole subtree, image included.
        try self.db.run("DELETE FROM GALLERY WHERE name = 'root2'")
        XCTAssertEqual(try self.rows("SELECT name, tool FROM GALLERY ORDER BY tool, name"), ["root|tool2", "x|tool2"])
        XCTAssertEqual(try self.rows("SELECT master, slave, tool FROM HAS_SUBGALLERY"), ["root|x|tool2"])
        XCTAssertEqual(try self.rows("SELECT name FROM VISUAL_MEDIA"), [])
    }

    // MARK: - OUTLINE

    func testForbidOutlineOnVideo() throws {
        let message = "cannot attach an outline to a video"

        try self.gallery("gallery")
        try self.gallery("other")
        try self.media("video", in: "gallery", type: "video", extension: "mp4")
        try self.media("image", in: "gallery")
        try self.media("second image", in: "gallery")
        // A video named like an image, in another gallery.
        try self.media("image", in: "other", type: "video", extension: "mp4")

        // The trigger looks at the visual media the new row references, by its whole key.
        self.assertRaises(message) { try self.outline(on: "video", in: "gallery") }
        self.assertRaises(message) { try self.outline(on: "image", in: "other") }

        try self.outline(on: "image", in: "gallery")
        try self.outline(on: "second image", in: "gallery")
        self.assertRaises(message) { try self.outline(on: "video", in: "gallery") }

        XCTAssertEqual(try self.rows("SELECT image, gallery FROM OUTLINE ORDER BY image"), ["image|gallery", "second image|gallery"])
    }

    func testOutlineBoundingBoxChecks() throws {
        try self.gallery("gallery")
        for name in ["wide", "tall", "negative height", "full", "edges"] {
            try self.media(name, in: "gallery")
        }

        self.assertCheckFails(column: "boundingBoxWidth") { try self.outline(on: "wide", in: "gallery", box: (0, 0, 1.5, 1)) }
        // The height has a CHECK of its own, on the height.
        self.assertCheckFails(column: "boundingBoxHeight") { try self.outline(on: "tall", in: "gallery", box: (0, 0, 1, 1.5)) }
        self.assertCheckFails(column: "boundingBoxHeight") { try self.outline(on: "negative height", in: "gallery", box: (0, 0, 0.5, -0.1)) }

        try self.outline(on: "full", in: "gallery", box: (0.1, 0.2, 0.3, 0.4))
        try self.outline(on: "edges", in: "gallery", box: (0, 1, 1, 0))
        XCTAssertEqual(try self.rows("SELECT image FROM OUTLINE ORDER BY image"), ["edges", "full"])
    }

    // MARK: - BOUNDING_CIRCLE

    func testBoundingCircleNotNullConstraint() throws {
        let message = "\"normalizedCenterX\" and \"normalizedCenterY\" must either be all NULL or all NOT NULL when inserting on table BOUNDING_CIRCLE"

        try self.gallery("gallery")
        for name in ["partial", "out of range", "negative", "null", "full", "edges"] {
            try self.media(name, in: "gallery")
        }

        self.assertRaises(message) { try self.boundingCircle(on: "partial", in: "gallery", center: (0.5, nil)) }
        self.assertRaises(message) { try self.boundingCircle(on: "out of range", in: "gallery", center: (1.5, 0.5)) }
        self.assertRaises(message) { try self.boundingCircle(on: "negative", in: "gallery", center: (0.5, -0.5)) }

        try self.boundingCircle(on: "null", in: "gallery", center: (nil, nil))
        try self.boundingCircle(on: "full", in: "gallery", center: (0.25, 0.75))
        try self.boundingCircle(on: "edges", in: "gallery", center: (0, 1))

        XCTAssertEqual(try self.rows("SELECT image FROM BOUNDING_CIRCLE ORDER BY image"), ["edges", "full", "null"])
    }

    func testForbidBoundingCircleOnVideo() throws {
        let message = "cannot attach a bounding circle to a video"

        try self.gallery("gallery")
        try self.gallery("other")
        try self.media("video", in: "gallery", type: "video", extension: "mp4")
        try self.media("image", in: "gallery")
        try self.media("second image", in: "gallery")
        // A video named like an image, in another gallery.
        try self.media("image", in: "other", type: "video", extension: "mp4")

        // The trigger looks at the visual media the new row references, by its whole key.
        self.assertRaises(message) { try self.boundingCircle(on: "video", in: "gallery", center: (0.5, 0.5)) }
        self.assertRaises(message) { try self.boundingCircle(on: "image", in: "other", center: (0.5, 0.5)) }

        try self.boundingCircle(on: "image", in: "gallery", center: (0.5, 0.5))
        try self.boundingCircle(on: "second image", in: "gallery", center: (0.5, 0.5))
        self.assertRaises(message) { try self.boundingCircle(on: "video", in: "gallery", center: (0.5, 0.5)) }

        XCTAssertEqual(
            try self.rows("SELECT image, gallery FROM BOUNDING_CIRCLE ORDER BY image"),
            ["image|gallery", "second image|gallery"]
        )
    }

    // MARK: - LABEL

    func testLabelNotNullConstraints() throws {
        let message = "\"maxAABBOriginX\",\"maxAABBOriginY\", \"maxAABBWidth\" and \"maxAABBHeight\" must either be all NULL or all NOT NULL when inserting on table LABEL"

        try self.gallery("gallery")
        try self.media("image", in: "gallery")

        self.assertRaises(message) { try self.label("partial", on: "image", in: "gallery", maxAABB: (0.1, 0.1, nil, 0.1)) }
        self.assertRaises(message) { try self.label("origin out of range", on: "image", in: "gallery", maxAABB: (1.1, 0.1, 0.1, 0.1)) }
        self.assertRaises(message) { try self.label("origin y out of range", on: "image", in: "gallery", maxAABB: (0.1, -0.1, 0.1, 0.1)) }
        self.assertRaises(message) { try self.label("width out of range", on: "image", in: "gallery", maxAABB: (0.1, 0.1, 1.5, 0.1)) }
        self.assertRaises(message) { try self.label("height out of range", on: "image", in: "gallery", maxAABB: (0.1, 0.1, 0.1, 2)) }

        try self.label("null", on: "image", in: "gallery", maxAABB: (nil, nil, nil, nil))
        try self.label("full", on: "image", in: "gallery", maxAABB: (0, 0.25, 0.5, 1))

        XCTAssertEqual(try self.rows("SELECT label FROM LABEL ORDER BY label"), ["full", "null"])
    }

    func testForbidLabelOnVideo() throws {
        let message = "cannot attach a label to a video"

        XCTAssertEqual(try self.rows("SELECT tbl_name FROM sqlite_master WHERE name = 'forbid_label_on_video'"), ["LABEL"])

        try self.gallery("gallery")
        try self.gallery("other")
        try self.media("video", in: "gallery", type: "video", extension: "mp4")
        try self.media("image", in: "gallery")
        // A video named like an image, in another gallery.
        try self.media("image", in: "other", type: "video", extension: "mp4")

        // The trigger is on LABEL and looks at the visual media the new row references, by its whole key.
        self.assertRaises(message) { try self.label("label", on: "video", in: "gallery", maxAABB: (nil, nil, nil, nil)) }
        self.assertRaises(message) { try self.label("label", on: "image", in: "other", maxAABB: (nil, nil, nil, nil)) }

        try self.label("label", on: "image", in: "gallery", maxAABB: (nil, nil, nil, nil))
        XCTAssertEqual(try self.rows("SELECT label, image, gallery FROM LABEL"), ["label|image|gallery"])

        // Labels have no say on OUTLINE.
        try self.outline(on: "image", in: "gallery")
        XCTAssertEqual(try self.rows("SELECT image FROM OUTLINE"), ["image"])
    }

    // MARK: - Helpers

    private func assertRaises(
        _ expectedMessage: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () throws -> Void
    ) {
        do {
            try operation()
            XCTFail("Expected the statement to fail with \"\(expectedMessage)\"", file: file, line: line)
        } catch {
            guard let failure = sqliteFailure(error) else {
                XCTFail("Expected an SQLite error, got \(error)", file: file, line: line)
                return
            }
            XCTAssertEqual(failure.message, expectedMessage, file: file, line: line)
            XCTAssertEqual(failure.code, 19, "SQLITE_CONSTRAINT", file: file, line: line)
        }
    }

    private func assertCheckFails(
        column: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () throws -> Void
    ) {
        do {
            try operation()
            XCTFail("Expected the CHECK on \(column) to fail", file: file, line: line)
        } catch {
            guard let failure = sqliteFailure(error) else {
                XCTFail("Expected an SQLite error, got \(error)", file: file, line: line)
                return
            }
            XCTAssertEqual(failure.message, "CHECK constraint failed: \(column)", file: file, line: line)
            XCTAssertEqual(failure.code, 19, "SQLITE_CONSTRAINT", file: file, line: line)
        }
    }

    private func rows(_ query: String) throws -> [String] {
        return try self.db.prepare(query).map { row in
            row.map { value in value.map { "\($0)" } ?? "NULL" }.joined(separator: "|")
        }
    }

    private func gallery(_ name: String, tool: String = "tool") throws {
        try self.db.run(
            "INSERT INTO GALLERY (name, position, assetsImageName, game, map, tab, tool) VALUES (?, 0, NULL, 'game', 'map', 'tab', ?)",
            name, tool
        )
    }

    private func subgallery(master: String, slave: String, tool: String = "tool") throws {
        try self.db.run(
            "INSERT INTO HAS_SUBGALLERY (master, slave, game, map, tab, tool) VALUES (?, ?, 'game', 'map', 'tab', ?)",
            master, slave, tool
        )
    }

    private func media(
        _ name: String,
        in gallery: String,
        type: String = "image",
        extension fileExtension: String? = nil,
        tool: String = "tool"
    ) throws {
        try self.db.run(
            """
            INSERT INTO VISUAL_MEDIA (type, extension, name, description, position, searchLabel, gallery, tab, tool, map, game)
            VALUES (?, ?, ?, 'description', 0, NULL, ?, 'tab', ?, 'map', 'game')
            """,
            type, fileExtension, name, gallery, tool
        )
    }

    private func variant(
        master: String,
        slave: String,
        in gallery: String,
        frame: (Double?, Double?, Double?, Double?) = (nil, nil, nil, nil),
        tool: String = "tool"
    ) throws {
        try self.db.run(
            """
            INSERT INTO IMAGE_VARIANT (
                master, slave, variant, bottomBarIcon, goBackBottombarIcon,
                boundingFrameOriginX, boundingFrameoriginY, boundingFrameWidth, boundingFrameHeight,
                gallery, tab, tool, map, game
            ) VALUES (?, ?, 'zoom', 'icon', NULL, ?, ?, ?, ?, ?, 'tab', ?, 'map', 'game')
            """,
            master, slave, frame.0, frame.1, frame.2, frame.3, gallery, tool
        )
    }

    private func outline(
        on image: String,
        in gallery: String,
        box: (Double, Double, Double, Double) = (0, 0, 1, 1)
    ) throws {
        try self.db.run(
            """
            INSERT INTO OUTLINE (
                resourceName, colorHex, isActive, opacity,
                boundingBoxOriginX, boundingBoxOriginY, boundingBoxWidth, boundingBoxHeight,
                image, gallery, tab, tool, map, game
            ) VALUES ('outline', '#FFFFFF', 1, 1, ?, ?, ?, ?, ?, ?, 'tab', 'tool', 'map', 'game')
            """,
            box.0, box.1, box.2, box.3, image, gallery
        )
    }

    private func boundingCircle(on image: String, in gallery: String, center: (Double?, Double?)) throws {
        try self.db.run(
            """
            INSERT INTO BOUNDING_CIRCLE (
                colorHex, isActive, opacity, idleDiameter, normalizedCenterX, normalizedCenterY,
                image, gallery, tab, tool, map, game
            ) VALUES ('#FFFFFF', 1, 1, 0.1, ?, ?, ?, ?, 'tab', 'tool', 'map', 'game')
            """,
            center.0, center.1, image, gallery
        )
    }

    private func label(
        _ label: String,
        on image: String,
        in gallery: String,
        maxAABB: (Double?, Double?, Double?, Double?)
    ) throws {
        try self.db.run(
            """
            INSERT INTO LABEL (
                label, isActive, icon, assetsImageName, textColorHex, backgroundColorHex, opacity,
                maxAABBOriginX, maxAABBOriginY, maxAABBWidth, maxAABBHeight,
                image, gallery, tab, tool, map, game
            ) VALUES (?, 1, NULL, NULL, '#000000', '#FFFFFF', 1, ?, ?, ?, ?, ?, ?, 'tab', 'tool', 'map', 'game')
            """,
            label, maxAABB.0, maxAABB.1, maxAABB.2, maxAABB.3, image, gallery
        )
    }
}
