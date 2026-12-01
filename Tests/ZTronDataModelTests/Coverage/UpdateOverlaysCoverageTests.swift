import XCTest
import Foundation
import SQLite
@testable import ZTronDataModel

/// Covers the OUTLINE, BOUNDING CIRCLE and IMAGE VARIANT sections of `DBMS.CRUD + UPDATE.swift`.
///
/// Every test runs on its own empty temporary database, filled with a small hand-built fixture:
/// `studio / game / map / tab / tool / gallery` with the images named by each test.
final class UpdateOverlaysCoverageTests: XCTestCase {

    // MARK: - Fixture

    private static let game = "game"
    private static let map = "map"
    private static let tab = "tab"
    private static let otherTab = "other tab"
    private static let tool = "tool"
    private static let gallery = "gallery"

    /// Opens a fresh, migrated database and runs `body` on its connection.
    private func withDB(_ body: (Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: #function)
            try body(db)
        }
    }

    /// Inserts the hierarchy down to the gallery for `tab`, and one image for each name in `images`.
    private static func insertHierarchy(_ db: Connection, tab: String = UpdateOverlaysCoverageTests.tab, images: [String]) throws {
        try CRUD.insertIntoStudio(or: .ignore, for: db, name: "studio", position: 0)
        try CRUD.insertIntoGame(or: .ignore, for: db, name: game, position: 0, studio: "studio")
        try CRUD.insertIntoMap(or: .ignore, for: db, name: map, position: 0, game: game)
        try CRUD.insertIntoTab(for: db, name: tab, position: tab == Self.tab ? 0 : 1, rating: 0, game: game, map: map)
        try CRUD.insertIntoTool(
            for: db, name: tool, position: 0, assetsImageName: "tool.icon", isSolver: false,
            game: game, map: map, tab: tab
        )
        try CRUD.insertIntoGallery(
            for: db, name: gallery, position: 0, assetsImageName: nil,
            game: game, map: map, tab: tab, tool: tool
        )
        for (i, image) in images.enumerated() {
            try CRUD.insertIntoVisualMedia(
                for: db, type: .image, format: nil, name: image, description: "\(image) description",
                position: i, searchLabel: nil, game: game, map: map, tab: tab, tool: tool, gallery: gallery
            )
        }
    }

    private static func insertOutline(
        _ db: Connection,
        image: String,
        tab: String = UpdateOverlaysCoverageTests.tab,
        resourceName: String = "outline.resource",
        colorHex: String = "#123456",
        isActive: Bool = true,
        opacity: Double = 0.5,
        boundingBox: CGRect = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
    ) throws {
        try CRUD.insertIntoOutline(
            for: db, resourceName: resourceName, colorHex: colorHex, isActive: isActive, opacity: opacity,
            boundingBox: boundingBox, game: game, map: map, tab: tab, tool: tool, gallery: gallery, image: image
        )
    }

    private static func insertBoundingCircle(
        _ db: Connection,
        image: String,
        tab: String = UpdateOverlaysCoverageTests.tab,
        colorHex: String = "#123456",
        isActive: Bool = true,
        opacity: Double = 0.5,
        idleDiameter: Double? = 0.25,
        normalizedCenter: CGPoint? = CGPoint(x: 0.5, y: 0.5)
    ) throws {
        try CRUD.insertIntoBoundingCircle(
            for: db, colorHex: colorHex, isActive: isActive, opacity: opacity, idleDiameter: idleDiameter,
            normalizedCenter: normalizedCenter, game: game, map: map, tab: tab, tool: tool, gallery: gallery, image: image
        )
    }

    private static func insertVariant(
        _ db: Connection,
        master: String,
        slave: String,
        bottomBarIcon: String = "icon",
        goBackBottomBarIcon: String? = nil,
        boundingFrame: CGRect? = nil
    ) throws {
        try CRUD.insertIntoImageVariant(
            for: db, master: master, slave: slave, variant: "\(slave).variant", bottomBarIcon: bottomBarIcon,
            goBackBottomBarIcon: goBackBottomBarIcon, boundingFrame: boundingFrame,
            game: game, map: map, tab: tab, tool: tool, gallery: gallery
        )
    }

    private static func readOutline(_ db: Connection, image: String, tab: String = UpdateOverlaysCoverageTests.tab) throws -> SerializedOutlineModel? {
        let outline = DBMS.outline
        let rows = try db.readAll(outline.table.filter(
            outline.foreignKeys.imageColumn == image && outline.foreignKeys.tabColumn == tab
        ))
        XCTAssertLessThanOrEqual(rows.count, 1)
        return rows.first.map { SerializedOutlineModel($0) }
    }

    private static func readBoundingCircle(_ db: Connection, image: String, tab: String = UpdateOverlaysCoverageTests.tab) throws -> SerializedBoundingCircleModel? {
        let boundingCircle = DBMS.boundingCircle
        let rows = try db.readAll(boundingCircle.table.filter(
            boundingCircle.foreignKeys.imageColumn == image && boundingCircle.foreignKeys.tabColumn == tab
        ))
        XCTAssertLessThanOrEqual(rows.count, 1)
        return try rows.first.map { try SerializedBoundingCircleModel($0) }
    }

    private static func readVariant(_ db: Connection, slave: String) throws -> SerializedImageVariantMetadataModel? {
        let imageVariant = DBMS.imageVariant
        let rows = try db.readAll(imageVariant.table.filter(imageVariant.slaveColumn == slave))
        XCTAssertLessThanOrEqual(rows.count, 1)
        return try rows.first.map { try SerializedImageVariantMetadataModel($0) }
    }

    private static func assertValidationError(_ expression: @autoclosure () throws -> Any, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard case UpdateError.validationError = error else {
                return XCTFail("Expected UpdateError.validationError, got \(error)", file: file, line: line)
            }
        }
    }


    // MARK: - OUTLINE: updateOutlineColor

    func testUpdateOutlineColorWithOpacityUpdatesBothAndLowercasesKeys() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img", "other"])
            try Self.insertOutline(db, image: "img")
            try Self.insertOutline(db, image: "other")

            // The parent keys are matched case-insensitively (lowercased); the image name is not.
            let changes = try CRUD.updateOutlineColor(
                for: db, colorHex: "#abcdef", opacity: 0.75,
                image: "img", gallery: "GALLERY", tool: "Tool", tab: "TAB", map: "Map", game: "GAME"
            )

            XCTAssertEqual(changes, 1)
            let outline = try XCTUnwrap(Self.readOutline(db, image: "img"))
            XCTAssertEqual(outline.getColorHex(), "#abcdef")
            XCTAssertEqual(outline.getOpacity(), 0.75)

            let untouched = try XCTUnwrap(Self.readOutline(db, image: "other"))
            XCTAssertEqual(untouched.getColorHex(), "#123456")
            XCTAssertEqual(untouched.getOpacity(), 0.5)
        }
    }

    func testUpdateOutlineColorWithoutOpacityKeepsOpacity() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img", opacity: 0.3)

            let changes = try CRUD.updateOutlineColor(
                for: db, colorHex: "#fff", opacity: nil,
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            )

            XCTAssertEqual(changes, 1)
            let outline = try XCTUnwrap(Self.readOutline(db, image: "img"))
            XCTAssertEqual(outline.getColorHex(), "#fff")
            XCTAssertEqual(outline.getOpacity(), 0.3)
        }
    }

    func testUpdateOutlineColorRejectsOpacityOutOfRange() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            for opacity in [-0.01, 1.01] {
                Self.assertValidationError(try CRUD.updateOutlineColor(
                    for: db, colorHex: "#abcdef", opacity: opacity,
                    image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ))
            }

            let outline = try XCTUnwrap(Self.readOutline(db, image: "img"))
            XCTAssertEqual(outline.getColorHex(), "#123456")
            XCTAssertEqual(outline.getOpacity(), 0.5)
        }
    }

    func testUpdateOutlineColorOnMissingOutlineChangesNothing() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])

            for opacity in [nil, 0.2] as [Double?] {
                XCTAssertEqual(try CRUD.updateOutlineColor(
                    for: db, colorHex: "#abcdef", opacity: opacity,
                    image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ), 0)
            }
            XCTAssertNil(try Self.readOutline(db, image: "img"))
        }
    }


    // MARK: - OUTLINE: updateOutlineOpacity

    func testUpdateOutlineOpacity() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            XCTAssertEqual(try CRUD.updateOutlineOpacity(
                for: db, opacity: 1, image: "img", gallery: "Gallery", tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.getOpacity(), 1)

            XCTAssertEqual(try CRUD.updateOutlineOpacity(
                for: db, opacity: 0, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.getOpacity(), 0)

            // Unknown image.
            XCTAssertEqual(try CRUD.updateOutlineOpacity(
                for: db, opacity: 0.4, image: "missing", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
        }
    }

    func testUpdateOutlineOpacityRejectsOutOfRange() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            for opacity in [-0.5, 1.5] {
                Self.assertValidationError(try CRUD.updateOutlineOpacity(
                    for: db, opacity: opacity, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ))
            }
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.getOpacity(), 0.5)
        }
    }


    // MARK: - OUTLINE: updateIsOutlineActive, toggleOutlineActive

    func testUpdateIsOutlineActive() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img", isActive: true)

            XCTAssertEqual(try CRUD.updateIsOutlineActive(
                for: db, isActive: false, image: "img", gallery: Self.gallery, tool: "TOOL", tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.isActive(), false)

            XCTAssertEqual(try CRUD.updateIsOutlineActive(
                for: db, isActive: true, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.isActive(), true)

            XCTAssertEqual(try CRUD.updateIsOutlineActive(
                for: db, isActive: false, image: "missing", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
        }
    }

    func testToggleOutlineActive() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img", "other"])
            try Self.insertOutline(db, image: "img", isActive: true)
            try Self.insertOutline(db, image: "other", isActive: true)

            try CRUD.toggleOutlineActive(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            )
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.isActive(), false)
            XCTAssertEqual(try Self.readOutline(db, image: "other")?.isActive(), true)

            try CRUD.toggleOutlineActive(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            )
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.isActive(), true)

            // A missing outline is a no-op, not an error.
            XCTAssertNoThrow(try CRUD.toggleOutlineActive(
                for: db, image: "missing", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ))
        }
    }


    // MARK: - OUTLINE: updateOutlineBoundingBox, updateOutlineResourceName

    func testUpdateOutlineBoundingBox() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            XCTAssertEqual(try CRUD.updateOutlineBoundingBox(
                for: db, newOrigin: CGPoint(x: 0.0, y: 1.0), newSize: CGSize(width: 0.625, height: 0.125),
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: "Tab", map: Self.map, game: Self.game
            ), 1)

            XCTAssertEqual(
                try Self.readOutline(db, image: "img")?.getBoundingBox(),
                CGRect(x: 0.0, y: 1.0, width: 0.625, height: 0.125)
            )

            XCTAssertEqual(try CRUD.updateOutlineBoundingBox(
                for: db, newOrigin: .zero, newSize: .zero,
                image: "missing", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
        }
    }

    func testUpdateOutlineResourceNameLowercases() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            XCTAssertEqual(try CRUD.updateOutlineResourceName(
                for: db, newResourceName: "New.Outline.RESOURCE",
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: "MAP", game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.getResourceName(), "new.outline.resource")

            XCTAssertEqual(try CRUD.updateOutlineResourceName(
                for: db, newResourceName: "x",
                image: "missing", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
        }
    }


    // MARK: - OUTLINE: updateOutlineTab

    func testUpdateOutlineTabMovesOutlineToTheSameImageInAnotherTab() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertHierarchy(db, tab: Self.otherTab, images: ["img"])
            try Self.insertOutline(db, image: "img", resourceName: "moving")

            try CRUD.updateOutlineTab(
                for: db, newTab: "OTHER TAB",
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: "Game"
            )

            XCTAssertNil(try Self.readOutline(db, image: "img", tab: Self.tab))
            XCTAssertEqual(try Self.readOutline(db, image: "img", tab: Self.otherTab)?.getResourceName(), "moving")
        }
    }

    func testUpdateOutlineTabToATabWithoutTheImageViolatesForeignKey() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            XCTAssertThrowsError(try CRUD.updateOutlineTab(
                for: db, newTab: "nowhere",
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ))
            XCTAssertNotNil(try Self.readOutline(db, image: "img", tab: Self.tab))
        }
    }


    // MARK: - OUTLINE: updateOutlinesForImage

    func testUpdateOutlinesForImageWritesEveryChangedField() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img", "other"])
            try Self.insertOutline(db, image: "img")
            try Self.insertOutline(db, image: "other")

            var producedCount = 0
            var validated: [SerializedOutlineModel] = []

            let changes = try CRUD.updateOutlinesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in
                    producedCount += 1
                    draft
                        .withOpacity(0.9)
                        .withColorHex("#00ff00")
                        .withIsActive(false)
                        .withBoundingBox(CGRect(x: 0.5, y: 0.25, width: 0.125, height: 0.75))
                        .withResourceName("Renamed.Outline")
                },
                validate: { models in
                    validated = models
                    return true
                }
            )

            // Opacity, color (with opacity), isActive, bounding box and resource name: one UPDATE each.
            XCTAssertEqual(changes, 5)
            XCTAssertEqual(producedCount, 1)
            XCTAssertEqual(validated.count, 1)
            XCTAssertEqual(validated.first?.getColorHex(), "#00ff00")
            XCTAssertEqual(validated.first?.getOpacity(), 0.9)

            let outline = try XCTUnwrap(Self.readOutline(db, image: "img"))
            XCTAssertEqual(outline.getOpacity(), 0.9)
            XCTAssertEqual(outline.getColorHex(), "#00ff00")
            XCTAssertFalse(outline.isActive())
            XCTAssertEqual(outline.getBoundingBox(), CGRect(x: 0.5, y: 0.25, width: 0.125, height: 0.75))
            XCTAssertEqual(outline.getResourceName(), "renamed.outline")

            let other = try XCTUnwrap(Self.readOutline(db, image: "other"))
            XCTAssertEqual(other.getColorHex(), "#123456")
            XCTAssertTrue(other.isActive())
            XCTAssertEqual(other.getResourceName(), "outline.resource")
        }
    }

    func testUpdateOutlinesForImageWithoutChangesWritesNothing() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            var producedCount = 0
            let changes = try CRUD.updateOutlinesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in
                    producedCount += 1
                    // Setting the current values is not a change.
                    draft.withOpacity(0.5).withColorHex("#123456").withIsActive(true)
                },
                validate: { models in
                    XCTAssertEqual(models.count, 1)
                    return true
                }
            )

            XCTAssertEqual(changes, 0)
            XCTAssertEqual(producedCount, 1)
            let outline = try XCTUnwrap(Self.readOutline(db, image: "img"))
            XCTAssertEqual(outline.getColorHex(), "#123456")
            XCTAssertEqual(outline.getOpacity(), 0.5)
        }
    }

    func testUpdateOutlinesForImageWithoutOutlinesValidatesAnEmptySet() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])

            var producedCount = 0
            var validatedCount: Int?
            let changes = try CRUD.updateOutlinesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { _ in producedCount += 1 },
                validate: { models in
                    validatedCount = models.count
                    return true
                }
            )

            XCTAssertEqual(changes, 0)
            XCTAssertEqual(producedCount, 0)
            XCTAssertEqual(validatedCount, 0)
        }
    }


    // MARK: - BOUNDING CIRCLE: updateBoundingCircleColor

    func testUpdateBoundingCircleColorWithOpacity() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img", "other"])
            try Self.insertBoundingCircle(db, image: "img")
            try Self.insertBoundingCircle(db, image: "other")

            XCTAssertEqual(try CRUD.updateBoundingCircleColor(
                for: db, colorHex: "#ABCDEF", opacity: 0.1,
                image: "img", gallery: "GALLERY", tool: "TOOL", tab: "TAB", map: "MAP", game: "GAME"
            ), 1)

            let circle = try XCTUnwrap(Self.readBoundingCircle(db, image: "img"))
            XCTAssertEqual(circle.getColorHex(), "#ABCDEF")
            XCTAssertEqual(circle.getOpacity(), 0.1)

            let other = try XCTUnwrap(Self.readBoundingCircle(db, image: "other"))
            XCTAssertEqual(other.getColorHex(), "#123456")
            XCTAssertEqual(other.getOpacity(), 0.5)
        }
    }

    func testUpdateBoundingCircleColorWithoutOpacityKeepsOpacity() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img", opacity: 0.8)

            XCTAssertEqual(try CRUD.updateBoundingCircleColor(
                for: db, colorHex: "#0f0", opacity: nil,
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)

            let circle = try XCTUnwrap(Self.readBoundingCircle(db, image: "img"))
            XCTAssertEqual(circle.getColorHex(), "#0f0")
            XCTAssertEqual(circle.getOpacity(), 0.8)
        }
    }

    func testUpdateBoundingCircleColorRejectsOpacityOutOfRange() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img")

            for opacity in [-1.0, 2.0] {
                Self.assertValidationError(try CRUD.updateBoundingCircleColor(
                    for: db, colorHex: "#000000", opacity: opacity,
                    image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ))
            }

            let circle = try XCTUnwrap(Self.readBoundingCircle(db, image: "img"))
            XCTAssertEqual(circle.getColorHex(), "#123456")
            XCTAssertEqual(circle.getOpacity(), 0.5)
        }
    }

    func testUpdateBoundingCircleColorOnMissingCircleChangesNothing() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])

            for opacity in [nil, 0.2] as [Double?] {
                XCTAssertEqual(try CRUD.updateBoundingCircleColor(
                    for: db, colorHex: "#000000", opacity: opacity,
                    image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ), 0)
            }
        }
    }


    // MARK: - BOUNDING CIRCLE: updateBoundingCircleOpacity

    func testUpdateBoundingCircleOpacity() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img")

            XCTAssertEqual(try CRUD.updateBoundingCircleOpacity(
                for: db, opacity: 0.0, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: "Map", game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.getOpacity(), 0.0)

            XCTAssertEqual(try CRUD.updateBoundingCircleOpacity(
                for: db, opacity: 0.3, image: "missing", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)

            for opacity in [-0.1, 1.1] {
                Self.assertValidationError(try CRUD.updateBoundingCircleOpacity(
                    for: db, opacity: opacity, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ))
            }
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.getOpacity(), 0.0)
        }
    }


    // MARK: - BOUNDING CIRCLE: isActive, toggle

    func testUpdateIsBoundingCircleActive() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img", isActive: true)

            try CRUD.updateIsBoundingCircleActive(
                for: db, isActive: false, image: "img", gallery: Self.gallery, tool: Self.tool, tab: "Tab", map: Self.map, game: Self.game
            )
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.isActive(), false)

            try CRUD.updateIsBoundingCircleActive(
                for: db, isActive: true, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            )
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.isActive(), true)
        }
    }

    func testToggleBoundingCircleActive() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img", "other"])
            try Self.insertBoundingCircle(db, image: "img", isActive: false)
            try Self.insertBoundingCircle(db, image: "other", isActive: false)

            XCTAssertEqual(try CRUD.toggleBoundingCircleActive(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.isActive(), true)
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "other")?.isActive(), false)

            XCTAssertEqual(try CRUD.toggleBoundingCircleActive(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.isActive(), false)

            XCTAssertEqual(try CRUD.toggleBoundingCircleActive(
                for: db, image: "missing", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
        }
    }


    // MARK: - BOUNDING CIRCLE: center, idle diameter

    func testUpdateBoundingCircleCenterOptionalOverload() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img", normalizedCenter: CGPoint(x: 0.5, y: 0.5))

            let newCenter: CGPoint? = CGPoint(x: 0.125, y: 0.875)
            try CRUD.updateBoundingCircleCenter(
                for: db, newCenter: newCenter,
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: "Game"
            )
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.getNormalizedCenter(), CGPoint(x: 0.125, y: 0.875))

            // The not-null trigger only guards inserts, so the center can be cleared.
            try CRUD.updateBoundingCircleCenter(
                for: db, newCenter: nil,
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            )
            let circle = try XCTUnwrap(Self.readBoundingCircle(db, image: "img"))
            XCTAssertNil(circle.getNormalizedCenter())
        }
    }

    func testUpdateBoundingCircleCenterNonOptionalOverload() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img", normalizedCenter: nil)

            let newCenter = CGPoint(x: 0.25, y: 0.75)
            try CRUD.updateBoundingCircleCenter(
                for: db, newCenter: newCenter,
                image: "img", gallery: "Gallery", tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            )
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.getNormalizedCenter(), CGPoint(x: 0.25, y: 0.75))
        }
    }

    func testUpdateBoundingCircleIdleDiameter() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img", idleDiameter: 0.25)

            try CRUD.updateBoundingCircleIdleDiameter(
                for: db, newDiameter: 0.625,
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            )
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.getIdleDiameter(), 0.625)

            try CRUD.updateBoundingCircleIdleDiameter(
                for: db, newDiameter: nil,
                image: "img", gallery: Self.gallery, tool: "Tool", tab: Self.tab, map: Self.map, game: Self.game
            )
            let circle = try XCTUnwrap(Self.readBoundingCircle(db, image: "img"))
            XCTAssertNil(circle.getIdleDiameter())
        }
    }


    // MARK: - BOUNDING CIRCLE: updateBoundingCircleTab

    func testUpdateBoundingCircleTab() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertHierarchy(db, tab: Self.otherTab, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img", colorHex: "#abc")

            XCTAssertEqual(try CRUD.updateBoundingCircleTab(
                for: db, newTab: "Other Tab",
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: "TAB", map: Self.map, game: Self.game
            ), 1)
            XCTAssertNil(try Self.readBoundingCircle(db, image: "img", tab: Self.tab))
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img", tab: Self.otherTab)?.getColorHex(), "#abc")

            // Nothing left to move in the original tab.
            XCTAssertEqual(try CRUD.updateBoundingCircleTab(
                for: db, newTab: Self.otherTab,
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)

            // Moving to a tab without the image breaks the foreign key.
            XCTAssertThrowsError(try CRUD.updateBoundingCircleTab(
                for: db, newTab: "nowhere",
                image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.otherTab, map: Self.map, game: Self.game
            ))
            XCTAssertNotNil(try Self.readBoundingCircle(db, image: "img", tab: Self.otherTab))
        }
    }


    // MARK: - BOUNDING CIRCLE: updateBoundingCirclesForImage

    func testUpdateBoundingCirclesForImageWritesEveryChangedField() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img", "other"])
            try Self.insertBoundingCircle(db, image: "img")
            try Self.insertBoundingCircle(db, image: "other")

            var producedCount = 0
            var validated: [SerializedBoundingCircleModel] = []

            let changes = try CRUD.updateBoundingCirclesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in
                    producedCount += 1
                    draft
                        .withOpacity(0.2)
                        .withColorHex("#ff0000")
                        .withIsActive(false)
                        .withIdleDiameter(0.75)
                        .withNormalizedCenter(CGPoint(x: 0.125, y: 0.25))
                },
                validate: { models in
                    validated = models
                    return true
                }
            )

            XCTAssertEqual(changes, 5)
            XCTAssertEqual(producedCount, 1)
            XCTAssertEqual(validated.count, 1)
            XCTAssertEqual(validated.first?.getIdleDiameter(), 0.75)

            let circle = try XCTUnwrap(Self.readBoundingCircle(db, image: "img"))
            XCTAssertEqual(circle.getOpacity(), 0.2)
            XCTAssertEqual(circle.getColorHex(), "#ff0000")
            XCTAssertFalse(circle.isActive())
            XCTAssertEqual(circle.getIdleDiameter(), 0.75)
            XCTAssertEqual(circle.getNormalizedCenter(), CGPoint(x: 0.125, y: 0.25))

            let other = try XCTUnwrap(Self.readBoundingCircle(db, image: "other"))
            XCTAssertEqual(other.getColorHex(), "#123456")
            XCTAssertEqual(other.getIdleDiameter(), 0.25)
            XCTAssertTrue(other.isActive())
        }
    }

    func testUpdateBoundingCirclesForImageWithoutChangesWritesNothing() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img")

            var producedCount = 0
            let changes = try CRUD.updateBoundingCirclesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in
                    producedCount += 1
                    draft.withIdleDiameter(0.25).withNormalizedCenter(CGPoint(x: 0.5, y: 0.5))
                },
                validate: { $0.count == 1 }
            )

            XCTAssertEqual(changes, 0)
            XCTAssertEqual(producedCount, 1)
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.getIdleDiameter(), 0.25)
        }
    }

    func testUpdateBoundingCirclesForImageWithoutCirclesValidatesAnEmptySet() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])

            var producedCount = 0
            var validatedCount: Int?
            let changes = try CRUD.updateBoundingCirclesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { _ in producedCount += 1 },
                validate: { models in
                    validatedCount = models.count
                    return true
                }
            )

            XCTAssertEqual(changes, 0)
            XCTAssertEqual(producedCount, 0)
            XCTAssertEqual(validatedCount, 0)
        }
    }


    // MARK: - IMAGE VARIANT: single-field updates

    func testUpdateImageVariantBottomBarIconLowercases() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["master", "slave", "slave2"])
            try Self.insertVariant(db, master: "master", slave: "slave", bottomBarIcon: "old")
            try Self.insertVariant(db, master: "master", slave: "slave2", bottomBarIcon: "old")

            XCTAssertEqual(try CRUD.updateImageVariantBottomBarIcon(
                for: db, bottomBarIcon: "New.ICON", master: "master", slave: "slave",
                gallery: "GALLERY", tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readVariant(db, slave: "slave")?.getBottomBarIcon(), "new.icon")
            XCTAssertEqual(try Self.readVariant(db, slave: "slave2")?.getBottomBarIcon(), "old")

            // Wrong master for this slave.
            XCTAssertEqual(try CRUD.updateImageVariantBottomBarIcon(
                for: db, bottomBarIcon: "x", master: "slave2", slave: "slave",
                gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
            XCTAssertEqual(try Self.readVariant(db, slave: "slave")?.getBottomBarIcon(), "new.icon")
        }
    }

    func testUpdateImageVariantGoBackBottomBarIcon() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["master", "slave"])
            try Self.insertVariant(db, master: "master", slave: "slave", goBackBottomBarIcon: nil)

            XCTAssertEqual(try CRUD.updateImageVariantGoBackBottomBarIcon(
                for: db, goBackBottomBarIcon: "Go.Back", master: "master", slave: "slave",
                gallery: Self.gallery, tool: Self.tool, tab: "Tab", map: Self.map, game: Self.game
            ), 1)
            XCTAssertEqual(try Self.readVariant(db, slave: "slave")?.getGoBackBottomBarIcon(), "go.back")

            XCTAssertEqual(try CRUD.updateImageVariantGoBackBottomBarIcon(
                for: db, goBackBottomBarIcon: nil, master: "master", slave: "slave",
                gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            let variant = try XCTUnwrap(Self.readVariant(db, slave: "slave"))
            XCTAssertNil(variant.getGoBackBottomBarIcon())

            XCTAssertEqual(try CRUD.updateImageVariantGoBackBottomBarIcon(
                for: db, goBackBottomBarIcon: "x", master: "master", slave: "missing",
                gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
        }
    }

    func testUpdateImageVariantBoundingFrame() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["master", "slave"])
            try Self.insertVariant(db, master: "master", slave: "slave", boundingFrame: nil)

            XCTAssertEqual(try CRUD.updateImageVariantBoundingFrame(
                for: db, origin: CGPoint(x: 0.125, y: 0.25), size: CGSize(width: 0.5, height: 0.375),
                master: "master", slave: "slave",
                gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: "Game"
            ), 1)
            XCTAssertEqual(
                try Self.readVariant(db, slave: "slave")?.getBoundingFrame(),
                CGRect(x: 0.125, y: 0.25, width: 0.5, height: 0.375)
            )

            XCTAssertEqual(try CRUD.updateImageVariantBoundingFrame(
                for: db, origin: nil, size: nil, master: "master", slave: "slave",
                gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 1)
            let variant = try XCTUnwrap(Self.readVariant(db, slave: "slave"))
            XCTAssertNil(variant.getBoundingFrame())

            XCTAssertEqual(try CRUD.updateImageVariantBoundingFrame(
                for: db, origin: nil, size: nil, master: "nobody", slave: "slave",
                gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
            ), 0)
        }
    }


    // MARK: - IMAGE VARIANT: updateVisualMediaMasterSlaveRelationshipsForMaster

    func testUpdateMasterSlaveRelationshipsWritesEveryChangedVariant() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["master", "a", "b", "c", "e", "otherMaster", "d"])
            let frame = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
            try Self.insertVariant(db, master: "master", slave: "a", bottomBarIcon: "a.icon", boundingFrame: frame)
            try Self.insertVariant(db, master: "master", slave: "b", bottomBarIcon: "b.icon", boundingFrame: frame)
            try Self.insertVariant(db, master: "master", slave: "c", bottomBarIcon: "c.icon", boundingFrame: frame)
            try Self.insertVariant(db, master: "master", slave: "e", bottomBarIcon: "e.icon", boundingFrame: nil)
            try Self.insertVariant(db, master: "otherMaster", slave: "d", bottomBarIcon: "d.icon", boundingFrame: frame)

            var produced: [String] = []
            var validatedSlaves: [String] = []

            let changes = try CRUD.updateVisualMediaMasterSlaveRelationshipsForMaster(
                for: db, master: "master", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in
                    produced.append(draft.getSlave())
                    switch draft.getSlave() {
                    case "a":
                        // Icon, go-back icon and origin: three UPDATEs.
                        draft
                            .withBottomBarIcon("A.New")
                            .withGoBackBottomBarIcon("back")
                            .withOrigin(CGPoint(x: 0.5, y: 0.625))
                    case "b":
                        // Only the size: reaches the right side of `didOriginUpdate() || didSizeUpdate()`.
                        draft.withSize(CGSize(width: 0.75, height: 0.875))
                    case "e":
                        // Writing a nil frame over a nil frame still counts as an update (both nil passes the assert).
                        draft.withOrigin(nil).withSize(nil)
                    default:
                        // "c" is left untouched.
                        break
                    }
                },
                validate: { models in
                    validatedSlaves = models.map { $0.getSlave() }
                    return true
                }
            )

            XCTAssertEqual(changes, 5)
            XCTAssertEqual(produced.sorted(), ["a", "b", "c", "e"])
            XCTAssertEqual(validatedSlaves.sorted(), ["a", "b", "c", "e"])

            let a = try XCTUnwrap(Self.readVariant(db, slave: "a"))
            XCTAssertEqual(a.getBottomBarIcon(), "a.new")
            XCTAssertEqual(a.getGoBackBottomBarIcon(), "back")
            XCTAssertEqual(a.getBoundingFrame(), CGRect(x: 0.5, y: 0.625, width: 0.3, height: 0.4))

            let b = try XCTUnwrap(Self.readVariant(db, slave: "b"))
            XCTAssertEqual(b.getBottomBarIcon(), "b.icon")
            XCTAssertNil(b.getGoBackBottomBarIcon())
            XCTAssertEqual(b.getBoundingFrame(), CGRect(x: 0.1, y: 0.2, width: 0.75, height: 0.875))

            let c = try XCTUnwrap(Self.readVariant(db, slave: "c"))
            XCTAssertEqual(c.getBottomBarIcon(), "c.icon")
            XCTAssertEqual(c.getBoundingFrame(), frame)

            let e = try XCTUnwrap(Self.readVariant(db, slave: "e"))
            XCTAssertNil(e.getBoundingFrame())
            XCTAssertEqual(e.getBottomBarIcon(), "e.icon")

            let d = try XCTUnwrap(Self.readVariant(db, slave: "d"))
            XCTAssertEqual(d.getBottomBarIcon(), "d.icon")
            XCTAssertEqual(d.getBoundingFrame(), frame)
        }
    }

    func testUpdateMasterSlaveRelationshipsForMasterWithoutVariantsReturnsZero() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["lonely"])

            var producedCount = 0
            var validateCalled = false
            let changes = try CRUD.updateVisualMediaMasterSlaveRelationshipsForMaster(
                for: db, master: "lonely", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { _ in producedCount += 1 },
                validate: { _ in
                    validateCalled = true
                    return true
                }
            )

            XCTAssertEqual(changes, 0)
            XCTAssertEqual(producedCount, 0)
            XCTAssertFalse(validateCalled)
        }
    }


    // MARK: - Rejected inputs (these used to crash instead of throwing)

    private static func assertUnsatisfiedConvention(_ expression: @autoclosure () throws -> Any, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard case SQLQueryError.unsatisfiedConvention = error else {
                return XCTFail("Expected SQLQueryError.unsatisfiedConvention, got \(error)", file: file, line: line)
            }
        }
    }

    func testUpdateColorRejectsInvalidHexWithoutChangingTheRow() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")
            try Self.insertBoundingCircle(db, image: "img")

            for invalid in ["zzz", "#12345", "123456", "#abcdefg", ""] {
                Self.assertValidationError(try CRUD.updateOutlineColor(
                    for: db, colorHex: invalid, opacity: nil,
                    image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ))
                Self.assertValidationError(try CRUD.updateBoundingCircleColor(
                    for: db, colorHex: invalid, opacity: nil,
                    image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game
                ))
            }

            XCTAssertEqual(try Self.readOutline(db, image: "img")?.getColorHex(), "#123456")
            XCTAssertEqual(try Self.readBoundingCircle(db, image: "img")?.getColorHex(), "#123456")
        }
    }

    func testUpdateOutlinesForImageThrowsWhenValidateRejects() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertOutline(db, image: "img")

            Self.assertUnsatisfiedConvention(try CRUD.updateOutlinesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in draft.withOpacity(0.25) },
                validate: { _ in false }
            ))
            XCTAssertEqual(try Self.readOutline(db, image: "img")?.getOpacity(), 0.5)
        }
    }

    func testUpdateBoundingCirclesForImageThrowsWhenValidateRejects() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["img"])
            try Self.insertBoundingCircle(db, image: "img")

            Self.assertUnsatisfiedConvention(try CRUD.updateBoundingCirclesForImage(
                for: db, image: "img", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in draft.withOpacity(0.25) },
                validate: { _ in false }
            ))
            XCTAssertNotEqual(try Self.readBoundingCircle(db, image: "img")?.getOpacity(), 0.25)
        }
    }

    func testUpdateMasterSlaveRelationshipsThrowsWhenValidateRejects() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["master", "a"])
            try Self.insertVariant(db, master: "master", slave: "a", bottomBarIcon: "a.icon", boundingFrame: nil)

            Self.assertUnsatisfiedConvention(try CRUD.updateVisualMediaMasterSlaveRelationshipsForMaster(
                for: db, master: "master", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in draft.withBottomBarIcon("changed") },
                validate: { _ in false }
            ))
            XCTAssertEqual(try Self.readVariant(db, slave: "a")?.getBottomBarIcon(), "a.icon")
        }
    }

    /// A draft that sets only part of a nil bounding frame can't become a model: the update throws before writing.
    func testUpdateMasterSlaveRelationshipsThrowsOnAPartialBoundingFrame() throws {
        try withDB { db in
            try Self.insertHierarchy(db, images: ["master", "a"])
            try Self.insertVariant(db, master: "master", slave: "a", bottomBarIcon: "a.icon", boundingFrame: nil)

            var validateCalled = false
            XCTAssertThrowsError(try CRUD.updateVisualMediaMasterSlaveRelationshipsForMaster(
                for: db, master: "master", gallery: Self.gallery, tool: Self.tool, tab: Self.tab, map: Self.map, game: Self.game,
                produce: { draft in draft.withOriginX(0.5) },
                validate: { _ in
                    validateCalled = true
                    return true
                }
            )) { error in
                guard case SQLQueryError.readError = error else {
                    return XCTFail("Expected SQLQueryError.readError, got \(error)")
                }
            }
            XCTAssertFalse(validateCalled)
            XCTAssertNil(try Self.readVariant(db, slave: "a")?.getBoundingFrame())
        }
    }
}
