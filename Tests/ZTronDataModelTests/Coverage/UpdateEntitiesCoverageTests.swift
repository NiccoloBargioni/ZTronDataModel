import XCTest
import SQLite
@testable import ZTronDataModel

/// Covers the VISUAL MEDIA, GALLERIES, TOOLS, TAB, MAP and GAME sections of `DBMS.CRUD + UPDATE.swift`.
///
/// Every test runs on its own fresh database with a small hand-built fixture:
///
///     studio "s" > game "g" > map "m" > tabs "a" (0), "b" (1) > tools, galleries and medias added per test.
final class UpdateEntitiesCoverageTests: XCTestCase {

    // MARK: - Fixture helpers

    private static let game = "g"
    private static let map = "m"

    /// Runs `body` on a new, migrated, empty database that already holds studio "s", game "g", map "m" and tabs "a", "b".
    private static func withFixture(_ body: (Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: "UpdateEntitiesCoverageTests")

            try CRUD.insertIntoStudio(for: db, name: "s", position: 0)
            try CRUD.insertIntoGame(for: db, name: game, position: 0, studio: "s")
            try CRUD.insertIntoMap(for: db, name: map, position: 0, game: game)
            try CRUD.insertIntoTab(for: db, name: "a", position: 0, rating: 0, game: game, map: map)
            try CRUD.insertIntoTab(for: db, name: "b", position: 1, rating: 1, game: game, map: map)

            try body(db)
        }
    }

    private static func insertTool(
        _ db: Connection, _ name: String, _ position: Int, tab: String, isSolver: Bool = false, asset: String = "icon"
    ) throws {
        try CRUD.insertIntoTool(
            for: db, name: name, position: position, assetsImageName: asset, isSolver: isSolver,
            game: game, map: map, tab: tab
        )
    }

    private static func insertGallery(
        _ db: Connection, _ name: String, _ position: Int, tool: String, tab: String, asset: String? = nil
    ) throws {
        try CRUD.insertIntoGallery(
            for: db, name: name, position: position, assetsImageName: asset,
            game: game, map: map, tab: tab, tool: tool
        )
    }

    private static func insertSubgallery(_ db: Connection, master: String, slave: String, tool: String, tab: String) throws {
        try CRUD.insertIntoHasSubgallery(for: db, master: master, slave: slave, game: game, map: map, tab: tab, tool: tool)
    }

    private static func insertMedia(
        _ db: Connection, _ name: String, _ position: Int, gallery: String, tool: String, tab: String,
        type: VisualMediaType = .image, description: String? = nil, searchLabel: String? = nil
    ) throws {
        try CRUD.insertIntoVisualMedia(
            for: db, type: type, format: type == .video ? "mp4" : nil, name: name,
            description: description ?? "\(name) desc", position: position, searchLabel: searchLabel,
            game: game, map: map, tab: tab, tool: tool, gallery: gallery
        )
    }

    private static func insertVariant(
        _ db: Connection, master: String, slave: String, gallery: String, tool: String, tab: String
    ) throws {
        try CRUD.insertIntoImageVariant(
            for: db, master: master, slave: slave, variant: "\(slave) variant", bottomBarIcon: "icon",
            goBackBottomBarIcon: nil, boundingFrame: nil,
            game: game, map: map, tab: tab, tool: tool, gallery: gallery
        )
    }

    /// Each row of `query`, its values joined by `|` (`NULL` for nil).
    private static func rows(_ query: String, _ db: Connection, _ bindings: Binding?...) throws -> [String] {
        try db.prepare(query, bindings).map { row in
            row.map { value in value.map { "\($0)" } ?? "NULL" }.joined(separator: "|")
        }
    }

    /// `name|position` of every media of `gallery`, ordered by name.
    private static func mediaPositions(_ db: Connection, gallery: String) throws -> [String] {
        try rows("SELECT name, position FROM VISUAL_MEDIA WHERE gallery = ? ORDER BY name", db, gallery)
    }


    // MARK: - VISUAL MEDIA: single-column updates

    func testVisualMediaSingleColumnUpdates() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "two", 1, gallery: "gal", tool: "t", tab: "a")

            // Caption: every key is lowercased, and so is the new caption.
            XCTAssertEqual(try CRUD.updateVisualMediaCaption(
                for: db, caption: "New Caption", image: "ONE", gallery: "GAL", tool: "T", tab: "A", map: "M", game: "G"
            ), 1)
            XCTAssertEqual(try CRUD.updateVisualMediaCaption(
                for: db, caption: "x", image: "missing", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 0)

            // Search label: set, then cleared.
            XCTAssertEqual(try CRUD.updateVisualMediaSearchLabel(
                for: db, searchLabel: "Find Me", image: "two", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 1)
            XCTAssertEqual(
                try Self.rows("SELECT searchLabel FROM VISUAL_MEDIA WHERE name = 'two'", db), ["find me"]
            )
            XCTAssertEqual(try CRUD.updateVisualMediaSearchLabel(
                for: db, searchLabel: nil, image: "two", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 1)
            XCTAssertEqual(try Self.rows("SELECT searchLabel FROM VISUAL_MEDIA WHERE name = 'two'", db), ["NULL"])

            // Position.
            XCTAssertEqual(try CRUD.updateVisualMediaPosition(
                for: db, position: 5, image: "two", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 1)
            XCTAssertEqual(try CRUD.updateVisualMediaPosition(
                for: db, position: 1, image: "two", gallery: "other", tool: "t", tab: "a", map: "m", game: "g"
            ), 0)

            // Name.
            XCTAssertEqual(try CRUD.updateVisualMediaName(
                for: db, newName: "Uno", currentName: "One", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 1)
            XCTAssertEqual(try CRUD.updateVisualMediaName(
                for: db, newName: "x", currentName: "one", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 0)

            XCTAssertEqual(
                try Self.rows("SELECT name, description, position FROM VISUAL_MEDIA ORDER BY name", db),
                ["two|two desc|5", "uno|new caption|0"]
            )
        }
    }


    func testUpdateVisualMediaTabMovesTheMediaToTheNewTab() throws {
        try Self.withFixture { db in
            // The same tool and gallery exist in both tabs, so the media can legally move from "a" to "b".
            for tab in ["a", "b"] {
                try Self.insertTool(db, "t", 0, tab: tab)
                try Self.insertGallery(db, "gal", 0, tool: "t", tab: tab)
            }
            try Self.insertMedia(db, "one", 0, gallery: "gal", tool: "t", tab: "a")

            let changes = try CRUD.updateVisualMediaTab(
                for: db, newTab: "B", image: "one", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            )
            XCTAssertEqual(changes, 1)

            let row = try Self.rows("SELECT tab, description FROM VISUAL_MEDIA WHERE name = 'one'", db)
            XCTAssertEqual(row, ["b|one desc"])
        }
    }


    // MARK: - VISUAL MEDIA: updateVisualMediaPositions

    func testUpdateVisualMediaPositionsOnEmptyGalleryChangesNothing() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")

            let changes = try CRUD.updateVisualMediaPositions(
                for: db, image: "none", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ) { _ in
                XCTFail("produce must not run for a gallery without medias")
            }
            XCTAssertEqual(changes, 0)
        }
    }


    func testUpdateVisualMediaPositionsSwapsTwoMedias() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "two", 1, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "three", 2, gallery: "gal", tool: "t", tab: "a")

            var didProduce = false
            let changes = try CRUD.updateVisualMediaPositions(
                for: db, image: "One", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ) { drafts in
                didProduce = true
                XCTAssertEqual(drafts.map { $0.getName() }, ["one", "two", "three"])
                drafts[0].withPosition(1)
                drafts[1].withPosition(0)
            }

            // Two medias changed position, so two updates ran.
            XCTAssertTrue(didProduce)
            XCTAssertEqual(changes, 2)

            let positions = try Self.mediaPositions(db, gallery: "gal")
            XCTAssertEqual(positions, ["one|1", "three|2", "two|0"])
        }
    }


    // MARK: - VISUAL MEDIA: decrement positions

    func testDecrementPositionsForFirstLevelImagesInGallerySkipsVariants() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "m0", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "m1", 1, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "m2", 2, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "v", 3, gallery: "gal", tool: "t", tab: "a")
            try Self.insertVariant(db, master: "m1", slave: "v", gallery: "gal", tool: "t", tab: "a")

            // Masters above position 1 move down; the variant is untouched.
            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelImagesInGallery(
                for: db, gallery: "gal", tool: "t", tab: "a", map: "m", game: "g", threshold: 1
            ), 1)
            XCTAssertEqual(try Self.mediaPositions(db, gallery: "gal"), ["m0|0", "m1|1", "m2|1", "v|3"])

            // Default threshold 0.
            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelImagesInGallery(
                for: db, gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 2)
            XCTAssertEqual(try Self.mediaPositions(db, gallery: "gal"), ["m0|0", "m1|0", "m2|0", "v|3"])

            // Another gallery: nothing to do.
            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelImagesInGallery(
                for: db, gallery: "other", tool: "t", tab: "a", map: "m", game: "g"
            ), 0)
        }
    }


    func testDecrementPositionsForVariantsOfMedia() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "m", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "n", 1, gallery: "gal", tool: "t", tab: "a")
            for (i, slave) in ["v0", "v1", "v2"].enumerated() {
                try Self.insertMedia(db, slave, i, gallery: "gal", tool: "t", tab: "a")
                try Self.insertVariant(db, master: "m", slave: slave, gallery: "gal", tool: "t", tab: "a")
            }
            try Self.insertMedia(db, "w", 1, gallery: "gal", tool: "t", tab: "a")
            try Self.insertVariant(db, master: "n", slave: "w", gallery: "gal", tool: "t", tab: "a")

            XCTAssertEqual(try CRUD.decrementPositionsForVariantsOfMedia(
                for: db, parent: "m", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ), 2)
            XCTAssertEqual(
                try Self.mediaPositions(db, gallery: "gal"),
                ["m|0", "n|1", "v0|0", "v1|0", "v2|1", "w|1"]
            )

            XCTAssertEqual(try CRUD.decrementPositionsForVariantsOfMedia(
                for: db, parent: "m", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g", threshold: 5
            ), 0)
        }
    }


    // MARK: - VISUAL MEDIA: tab of every media in a tool

    func testUpdateTabForAllVisualMediasInTool() throws {
        try Self.withFixture { db in
            for tab in ["a", "b"] {
                try Self.insertTool(db, "t", 0, tab: tab)
                try Self.insertGallery(db, "gal", 0, tool: "t", tab: tab)
            }
            try Self.insertGallery(db, "kept", 1, tool: "t", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "two", 1, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "other", 0, gallery: "kept", tool: "t", tab: "a")

            try CRUD.updateTabForAllVisualMediasInTool(
                for: db, targetTab: "B", gallery: "gal", tool: "t", map: "m", game: "g"
            )

            XCTAssertEqual(
                try Self.rows("SELECT name, tab FROM VISUAL_MEDIA ORDER BY name", db),
                ["one|b", "other|a", "two|b"]
            )
        }
    }


    // MARK: - VISUAL MEDIA: draft-based updates

    func testUpdateFirstLevelVariantsOfImageForGallery() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "m", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "v1", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "v2", 1, gallery: "gal", tool: "t", tab: "a", type: .video)
            try Self.insertMedia(db, "v3", 2, gallery: "gal", tool: "t", tab: "a")
            for slave in ["v1", "v2", "v3"] {
                try Self.insertVariant(db, master: "m", slave: slave, gallery: "gal", tool: "t", tab: "a")
            }

            var produced: [String] = []
            try CRUD.updateFirstLevelVariantsOfImageForGallery(
                for: db, master: "m", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ) { draft in
                produced.append(draft.getName())
                switch draft.getName() {
                case "v1":
                    draft.withPosition(1)
                    draft.withDescription("New Desc")
                    draft.withSearchLabel("Find")
                    draft.withName("V1 Renamed")
                case "v2":
                    draft.withPosition(0)
                default:
                    break
                }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["v1 renamed", "v2", "v3"])
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                XCTAssertEqual(models[0].getDescription(), "new desc")
                XCTAssertEqual(models[0].getSearchLabel(), "find")
                XCTAssertEqual(models[1].getType(), .video)
                return true
            }

            XCTAssertEqual(produced, ["v1", "v2", "v3"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position, description, searchLabel FROM VISUAL_MEDIA ORDER BY name", db),
                ["m|0|m desc|NULL", "v1 renamed|1|new desc|find", "v2|0|v2 desc|NULL", "v3|2|v3 desc|NULL"]
            )
            // The rename cascades to IMAGE_VARIANT.
            XCTAssertEqual(
                try CRUD.readAllVariants(for: db, master: "m", game: "g", map: "m", tab: "a", tool: "t", gallery: "gal")
                    .map { $0.getName() },
                ["v2", "v1 renamed", "v3"]
            )
        }
    }


    func testUpdateFirstLevelVariantsOfImageWithoutVariantsDoesNothing() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "m", 0, gallery: "gal", tool: "t", tab: "a")

            var validated = false
            try CRUD.updateFirstLevelVariantsOfImageForGallery(
                for: db, master: "m", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ) { _ in
                XCTFail("produce must not run for a media without variants")
            } validate: { models in
                validated = true
                XCTAssertTrue(models.isEmpty)
                return true
            }

            XCTAssertTrue(validated)
            XCTAssertEqual(try Self.mediaPositions(db, gallery: "gal"), ["m|0"])
        }
    }


    func testUpdateMasterVisualMediasForGallery() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "two", 1, gallery: "gal", tool: "t", tab: "a", type: .video, searchLabel: "old")
            try Self.insertMedia(db, "three", 2, gallery: "gal", tool: "t", tab: "a")
            try Self.insertMedia(db, "slave", 0, gallery: "gal", tool: "t", tab: "a")
            try Self.insertVariant(db, master: "one", slave: "slave", gallery: "gal", tool: "t", tab: "a")

            var produced: [String] = []
            try CRUD.updateMasterVisualMediasForGallery(
                for: db, gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            ) { draft in
                produced.append(draft.getName())
                switch draft.getName() {
                case "one":
                    draft.withPosition(1)
                case "two":
                    draft.withPosition(0)
                    draft.withDescription("Video Caption")
                    draft.withSearchLabel(nil)
                    draft.withName("Clip")
                default:
                    break
                }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["one", "clip", "three"])
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                return true
            }

            XCTAssertEqual(produced, ["one", "two", "three"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position, description, searchLabel, type FROM VISUAL_MEDIA ORDER BY name", db),
                [
                    "clip|0|video caption|NULL|video",
                    "one|1|one desc|NULL|image",
                    "slave|0|slave desc|NULL|image",
                    "three|2|three desc|NULL|image",
                ]
            )
        }
    }


    // MARK: - GALLERIES: decrement positions

    func testDecrementPositionsForFirstLevelGalleriesInTool() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "g0", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "g1", 1, tool: "t", tab: "a")
            try Self.insertGallery(db, "g2", 2, tool: "t", tab: "a")
            try Self.insertGallery(db, "s", 1, tool: "t", tab: "a")
            try Self.insertSubgallery(db, master: "g1", slave: "s", tool: "t", tab: "a")

            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelGalleriesInTool(
                for: db, tool: "t", tab: "a", map: "m", game: "g"
            ), 2)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", db),
                ["g0|0", "g1|0", "g2|1", "s|1"]
            )

            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelGalleriesInTool(
                for: db, tool: "t", tab: "a", map: "m", game: "g", threshold: 1
            ), 0)
        }
    }


    func testDecrementPositionsForImmediateSubgalleriesOfMaster() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "g0", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "g1", 1, tool: "t", tab: "a")
            for (i, slave) in ["s0", "s1", "s2"].enumerated() {
                try Self.insertGallery(db, slave, i, tool: "t", tab: "a")
                try Self.insertSubgallery(db, master: "g0", slave: slave, tool: "t", tab: "a")
            }
            try Self.insertGallery(db, "x", 1, tool: "t", tab: "a")
            try Self.insertSubgallery(db, master: "g1", slave: "x", tool: "t", tab: "a")

            XCTAssertEqual(try CRUD.decrementPositionsForImmediateSubgalleriesOfMaster(
                for: db, parent: "g0", tool: "t", tab: "a", map: "m", game: "g"
            ), 2)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", db),
                ["g0|0", "g1|1", "s0|0", "s1|0", "s2|1", "x|1"]
            )

            XCTAssertEqual(try CRUD.decrementPositionsForImmediateSubgalleriesOfMaster(
                for: db, parent: "g0", tool: "t", tab: "a", map: "m", game: "g", threshold: 3
            ), 0)
        }
    }


    // MARK: - GALLERIES: single-column updates

    func testGallerySingleColumnUpdates() throws {
        try Self.withFixture { db in
            for tab in ["a", "b"] {
                try Self.insertTool(db, "t", 0, tab: tab)
            }
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "other", 1, tool: "t", tab: "a", asset: "keep")
            try Self.insertMedia(db, "one", 0, gallery: "gal", tool: "t", tab: "a")

            try CRUD.updateGalleryName(
                for: db, newGalleryName: "Renamed", gallery: "gal", tool: "t", tab: "a", map: "m", game: "g"
            )
            try CRUD.updateGalleryPosition(
                for: db, position: 4, gallery: "renamed", tool: "t", tab: "a", map: "m", game: "g"
            )
            try CRUD.updateGalleryAssetsImageName(
                for: db, assetsImageName: "Cover", gallery: "renamed", tool: "t", tab: "a", map: "m", game: "g"
            )
            XCTAssertEqual(
                try Self.rows("SELECT name, position, assetsImageName, tab FROM GALLERY ORDER BY name", db),
                ["other|1|keep|a", "renamed|4|Cover|a"]
            )
            // The rename cascades to the gallery's medias.
            XCTAssertEqual(try Self.rows("SELECT gallery FROM VISUAL_MEDIA", db), ["renamed"])

            try CRUD.updateGalleryAssetsImageName(
                for: db, assetsImageName: nil, gallery: "renamed", tool: "t", tab: "a", map: "m", game: "g"
            )
            try CRUD.updateGalleryTab(
                for: db, newTab: "B", gallery: "renamed", tool: "t", tab: "a", map: "m", game: "g"
            )
            XCTAssertEqual(
                try Self.rows("SELECT name, position, assetsImageName, tab FROM GALLERY ORDER BY name", db),
                ["other|1|keep|a", "renamed|4|NULL|b"]
            )
            XCTAssertEqual(try Self.rows("SELECT gallery, tab FROM VISUAL_MEDIA", db), ["renamed|b"])
        }
    }


    func testUpdateTabForAllGalleriesInTool() throws {
        try Self.withFixture { db in
            for tab in ["a", "b"] {
                try Self.insertTool(db, "t", 0, tab: tab)
            }
            try Self.insertTool(db, "u", 1, tab: "a")
            try Self.insertGallery(db, "g0", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "g1", 1, tool: "t", tab: "a")
            try Self.insertGallery(db, "kept", 0, tool: "u", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "g0", tool: "t", tab: "a")

            try CRUD.updateTabForAllGalleriesInTool(for: db, targetTab: "B", tool: "t", map: "m", game: "g")

            XCTAssertEqual(
                try Self.rows("SELECT name, tool, tab FROM GALLERY ORDER BY name", db),
                ["g0|t|b", "g1|t|b", "kept|u|a"]
            )
            XCTAssertEqual(try Self.rows("SELECT name, tab FROM VISUAL_MEDIA", db), ["one|b"])
        }
    }


    // MARK: - GALLERIES: batch and draft-based updates

    func testBatchUpdateFirstLevelGalleryPositionsWithoutGalleriesDoesNothing() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")

            try CRUD.batchUpdateFirstLevelGalleryPositions(
                for: db, assetsImageName: "unused", tool: "t", tab: "a", map: "m", game: "g"
            ) { _ in
                XCTFail("produce must not run for a tool without galleries")
            }

            XCTAssertEqual(try Self.rows("SELECT COUNT(*) FROM GALLERY", db), ["0"])
        }
    }


    func testBatchUpdateFirstLevelGalleryPositions() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "g0", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "g1", 1, tool: "t", tab: "a")
            try Self.insertGallery(db, "g2", 2, tool: "t", tab: "a")
            try Self.insertGallery(db, "s", 0, tool: "t", tab: "a")
            try Self.insertSubgallery(db, master: "g1", slave: "s", tool: "t", tab: "a")

            try CRUD.batchUpdateFirstLevelGalleryPositions(
                for: db, assetsImageName: "unused", tool: "t", tab: "a", map: "m", game: "g"
            ) { drafts in
                XCTAssertEqual(drafts.map { $0.getName() }, ["g0", "g1", "g2"])
                drafts[0].withPosition(2)
                drafts[2].withPosition(0)
            }

            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", db),
                ["g0|2", "g1|1", "g2|0", "s|0"]
            )
        }
    }


    func testBatchUpdatePositionsForImmediateSubgalleriesOfMaster() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "m", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "other", 1, tool: "t", tab: "a")
            for (name, position) in [("s0", 0), ("s1", 1), ("s2", 2)] {
                try Self.insertGallery(db, name, position, tool: "t", tab: "a")
                try Self.insertSubgallery(db, master: "m", slave: name, tool: "t", tab: "a")
            }

            // Mixed-case keys; a draft renamed in produce is still updated by its original name.
            try CRUD.batchUpdatePositionsForImmediateSubgalleriesOfMaster(
                for: db, assetsImageName: "unused", master: "M", tool: "T", tab: "A", map: "M", game: "G"
            ) { drafts in
                XCTAssertEqual(drafts.map { $0.getName() }, ["s0", "s1", "s2"])
                drafts[0].withPosition(1).withName("renamed")
                drafts[1].withPosition(0)
            }

            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", db),
                ["m|0", "other|1", "s0|1", "s1|0", "s2|2"]
            )

            XCTAssertThrowsError(
                try CRUD.batchUpdatePositionsForImmediateSubgalleriesOfMaster(
                    for: db, assetsImageName: "unused", master: "m", tool: "t", tab: "a", map: "m", game: "g"
                ) { drafts in drafts[0].withPosition(5) }
            )

            try CRUD.batchUpdatePositionsForImmediateSubgalleriesOfMaster(
                for: db, assetsImageName: "unused", master: "s2", tool: "t", tab: "a", map: "m", game: "g"
            ) { _ in
                XCTFail("produce must not run for a gallery without subgalleries")
            }
        }
    }


    func testBatchUpdatePositionsForTools() throws {
        try Self.withFixture { db in
            for (name, position) in [("t0", 0), ("t1", 1), ("t2", 2)] {
                try Self.insertTool(db, name, position, tab: "a")
            }
            try Self.insertTool(db, "x", 0, tab: "b")

            try CRUD.batchUpdatePositionsForTools(for: db, tab: "A", map: "M", game: "G") { drafts in
                XCTAssertEqual(drafts.map { $0.getName() }, ["t0", "t1", "t2"])
                drafts[0].withUpdatedPosition(2).withName("renamed")
                drafts[2].withUpdatedPosition(0)
            }

            XCTAssertEqual(
                try Self.rows("SELECT name, position, tab FROM TOOL ORDER BY name", db),
                ["t0|2|a", "t1|1|a", "t2|0|a", "x|0|b"]
            )

            // Duplicate positions are refused before anything is written.
            XCTAssertThrowsError(
                try CRUD.batchUpdatePositionsForTools(for: db, tab: "a", map: "m", game: "g") { drafts in
                    drafts[0].withUpdatedPosition(1)
                }
            ) { error in
                guard case SQLQueryError.unsatisfiedConvention = error else {
                    return XCTFail("expected unsatisfiedConvention, got \(error)")
                }
            }
            XCTAssertEqual(try Self.rows("SELECT name, position FROM TOOL WHERE tab = 'a' ORDER BY name", db), ["t0|2", "t1|1", "t2|0"])

            try CRUD.batchUpdatePositionsForTools(for: db, tab: "missing", map: "m", game: "g") { _ in
                XCTFail("produce must not run for a tab without tools")
            }
        }
    }


    func testBatchPositionUpdatersThrowOnPositionsThatDoNotSpanTheRange() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "g0", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "g1", 1, tool: "t", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "g0", tool: "t", tab: "a")
            try Self.insertMedia(db, "two", 1, gallery: "g0", tool: "t", tab: "a")

            XCTAssertThrowsError(
                try CRUD.batchUpdateFirstLevelGalleryPositions(
                    for: db, assetsImageName: "unused", tool: "t", tab: "a", map: "m", game: "g"
                ) { drafts in drafts[1].withPosition(Int.max) }
            )
            XCTAssertThrowsError(
                try CRUD.updateVisualMediaPositions(
                    for: db, image: "unused", gallery: "g0", tool: "t", tab: "a", map: "m", game: "g"
                ) { drafts in drafts[0].withPosition(-1) }
            )

            XCTAssertEqual(try Self.rows("SELECT name, position FROM GALLERY ORDER BY name", db), ["g0|0", "g1|1"])
            XCTAssertEqual(try Self.mediaPositions(db, gallery: "g0"), ["one|0", "two|1"])
        }
    }


    func testUpdateFirstLevelGalleriesForTab() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "g0", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "g1", 1, tool: "t", tab: "a", asset: "x")
            try Self.insertGallery(db, "g2", 2, tool: "t", tab: "a")
            try Self.insertGallery(db, "s", 0, tool: "t", tab: "a")
            try Self.insertSubgallery(db, master: "g1", slave: "s", tool: "t", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "g0", tool: "t", tab: "a")

            var produced: [String] = []
            try CRUD.updateFirstLevelGalleriesForTab(
                for: db, tool: "t", tab: "a", map: "m", game: "g"
            ) { draft in
                produced.append(draft.getName())
                switch draft.getName() {
                case "g0":
                    draft.withPosition(1).withAssetsImageName("Img").withName("G0 New")
                case "g1":
                    draft.withPosition(0)
                default:
                    break
                }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["g0 new", "g1", "g2"])
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                XCTAssertEqual(models.map { $0.getAssetsImageName() }, ["Img", "x", nil])
                return true
            }

            XCTAssertEqual(produced, ["g0", "g1", "g2"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position, assetsImageName FROM GALLERY ORDER BY name", db),
                ["g0 new|1|Img", "g1|0|x", "g2|2|NULL", "s|0|NULL"]
            )
            XCTAssertEqual(try Self.rows("SELECT gallery FROM VISUAL_MEDIA", db), ["g0 new"])
        }
    }


    func testUpdateFirstLevelSlaveGalleriesForMaster() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertGallery(db, "master", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "s0", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "s1", 1, tool: "t", tab: "a", asset: "a")
            try Self.insertGallery(db, "s2", 2, tool: "t", tab: "a")
            for slave in ["s0", "s1", "s2"] {
                try Self.insertSubgallery(db, master: "master", slave: slave, tool: "t", tab: "a")
            }

            var produced: [String] = []
            try CRUD.updateFirstLevelSlaveGalleriesForMaster(
                for: db, master: "master", tool: "t", tab: "a", map: "m", game: "g"
            ) { draft in
                produced.append(draft.getName())
                switch draft.getName() {
                case "s0":
                    draft.withPosition(1).withAssetsImageName("Img").withName("S0 New")
                case "s1":
                    draft.withPosition(0)
                default:
                    break
                }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["s0 new", "s1", "s2"])
                return true
            }

            XCTAssertEqual(produced, ["s0", "s1", "s2"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position, assetsImageName FROM GALLERY ORDER BY name", db),
                ["master|0|NULL", "s0 new|1|Img", "s1|0|a", "s2|2|NULL"]
            )
            // The rename cascades to HAS_SUBGALLERY.
            XCTAssertEqual(
                try Self.rows("SELECT master, slave FROM HAS_SUBGALLERY ORDER BY slave", db),
                ["master|s0 new", "master|s1", "master|s2"]
            )
        }
    }


    // MARK: - TOOLS

    func testUpdateToolsForTab() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t0", 0, tab: "a", isSolver: false, asset: "i0")
            try Self.insertTool(db, "t1", 1, tab: "a", isSolver: true, asset: "i1")
            try Self.insertTool(db, "t2", 2, tab: "a")
            try Self.insertTool(db, "x", 0, tab: "b")
            try Self.insertGallery(db, "gal", 0, tool: "t0", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "gal", tool: "t0", tab: "a")

            var produced: [String] = []
            try CRUD.updateToolsForTab(for: db, game: "g", map: "m", tab: "a") { draft in
                produced.append(draft.getName())
                switch draft.getName() {
                case "t0":
                    draft.withUpdatedPosition(1)
                    draft.withAssetsImageName("New Icon")
                    draft.withIsSolver(true)
                    draft.withTab("B")
                    draft.withName("T0 New")
                case "t1":
                    draft.withUpdatedPosition(0)
                default:
                    break
                }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["t0 new", "t1", "t2"])
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                XCTAssertEqual(models.map { $0.getTab() }, ["b", "a", "a"])
                XCTAssertEqual(models[0].getAssetsImageName(), "New Icon")
                XCTAssertTrue(models[0].isSolver())
                return true
            }

            XCTAssertEqual(produced, ["t0", "t1", "t2"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position, assetsImageName, isSolver, tab FROM TOOL ORDER BY name", db),
                ["t0 new|1|New Icon|1|b", "t1|0|i1|1|a", "t2|2|icon|0|a", "x|0|icon|0|b"]
            )
            // Moving and renaming the tool cascades to its galleries and their medias.
            XCTAssertEqual(try Self.rows("SELECT name, tool, tab FROM GALLERY", db), ["gal|t0 new|b"])
            XCTAssertEqual(try Self.rows("SELECT name, tool, tab FROM VISUAL_MEDIA", db), ["one|t0 new|b"])
        }
    }


    func testDecrementAndIncrementPositionsForToolsOfTab() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t0", 0, tab: "a")
            try Self.insertTool(db, "t1", 1, tab: "a")
            try Self.insertTool(db, "t2", 2, tab: "a")
            try Self.insertTool(db, "x", 1, tab: "b")

            let positions = { try Self.rows("SELECT name, position FROM TOOL ORDER BY name", db) }

            XCTAssertEqual(try CRUD.decrementPositionsForToolsOfTab(for: db, tab: "a", map: "m", game: "g"), 2)
            XCTAssertEqual(try positions(), ["t0|0", "t1|0", "t2|1", "x|1"])

            XCTAssertEqual(
                try CRUD.decrementPositionsForToolsOfTab(for: db, tab: "a", map: "m", game: "g", threshold: 1), 0
            )

            try CRUD.incrementPositionsForToolsOfTab(for: db, tab: "a", map: "m", game: "g", threshold: 1)
            XCTAssertEqual(try positions(), ["t0|0", "t1|0", "t2|2", "x|1"])

            try CRUD.incrementPositionsForToolsOfTab(for: db, tab: "a", map: "m", game: "g")
            XCTAssertEqual(try positions(), ["t0|1", "t1|1", "t2|3", "x|1"])
        }
    }


    func testMigrateToolToNewTabSkipsAToolThatDoesNotExist() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")

            try CRUD.migrateToolToNewTab(
                for: db, updatedPosition: 0, tool: "missing", map: "m", game: "g",
                sourceIndicesStrategy: .updateSourceIndices, targetIndicesStrategy: .placeAtEnd
            ) { _ in
                XCTFail("produce must not run when the tool does not exist")
                return .keepCurrent
            }

            XCTAssertEqual(try Self.rows("SELECT name, position, tab FROM TOOL", db), ["t|0|a"])
        }
    }


    func testReadTabForToolAndToolExistsInDifferentTab() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "b")

            let tab = try XCTUnwrap(CRUD.readTabForTool(for: db, tool: "T", game: "G", map: "M"))
            XCTAssertEqual(tab.getName(), "b")
            XCTAssertEqual(tab.getPosition(), 1)
            XCTAssertNil(try CRUD.readTabForTool(for: db, tool: "missing", game: "g", map: "m"))

            XCTAssertFalse(try CRUD.toolExistsInDifferentTab(for: db, tool: "t", tab: "b", map: "m", game: "g"))
            XCTAssertTrue(try CRUD.toolExistsInDifferentTab(for: db, tool: "t", tab: "a", map: "m", game: "g"))
        }
    }


    /// A tool named in two tabs of the map is ambiguous: nothing changes and `produce` never runs.
    func testMigrateToolToNewTabSkipsAToolInTwoTabs() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertTool(db, "t", 0, tab: "b")
            XCTAssertThrowsError(try CRUD.readTabForTool(for: db, tool: "t", game: "g", map: "m"))

            try CRUD.migrateToolToNewTab(for: db, tool: "t", map: "m", game: "g") { _ in
                XCTFail("produce must not run when the tool is in two tabs")
                return .keepCurrent
            }

            XCTAssertEqual(try Self.rows("SELECT name, position, tab FROM TOOL ORDER BY tab", db), ["t|0|a", "t|0|b"])
        }
    }


    /// Tab a: t0, t, t2; tab b: u0, u1. `t` has a gallery with a media.
    private static func withMigrationFixture(_ body: (Connection) throws -> Void) throws {
        try Self.withFixture { db in
            for (name, position) in [("t0", 0), ("t", 1), ("t2", 2)] {
                try Self.insertTool(db, name, position, tab: "a")
            }
            for (name, position) in [("u0", 0), ("u1", 1)] {
                try Self.insertTool(db, name, position, tab: "b")
            }
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertMedia(db, "img", 0, gallery: "gal", tool: "t", tab: "a")

            try body(db)
        }
    }


    private static func tools(_ db: Connection) throws -> [String] {
        try Self.rows("SELECT tab, name, position FROM TOOL ORDER BY tab, position, name", db)
    }


    func testMigrateToolToNewTabMovesTheToolWithItsGalleriesToTheEnd() throws {
        try Self.withMigrationFixture { db in
            var offered: [String] = []
            try CRUD.migrateToolToNewTab(
                for: db, tool: "T", map: "M", game: "G",
                sourceIndicesStrategy: .updateSourceIndices, targetIndicesStrategy: .placeAtEnd
            ) { tab in
                offered.append(tab.getName())
                return tab.getName() == "b" ? .keepCurrent : .removeCurrent
            }

            // The tabs are offered in position order until one is kept.
            XCTAssertEqual(offered, ["a", "b"])
            XCTAssertEqual(try Self.tools(db), ["a|t0|0", "a|t2|1", "b|u0|0", "b|u1|1", "b|t|2"])
            XCTAssertEqual(try Self.rows("SELECT tab FROM GALLERY WHERE name = 'gal'", db), ["b"])
            XCTAssertEqual(try Self.rows("SELECT tab FROM VISUAL_MEDIA WHERE name = 'img'", db), ["b"])
        }
    }


    func testMigrateToolToNewTabInsertsTheToolAtTheUpdatedPosition() throws {
        try Self.withMigrationFixture { db in
            try CRUD.migrateToolToNewTab(
                for: db, updatedPosition: 1, tool: "t", map: "m", game: "g", targetIndicesStrategy: .updateTargetIndices
            ) { $0.getName() == "b" ? .keepCurrent : .removeCurrent }

            // The source tab keeps its positions (gap at 1); in the target, u1 makes room and t takes 1.
            XCTAssertEqual(try Self.tools(db), ["a|t0|0", "a|t2|2", "b|u0|0", "b|t|1", "b|u1|2"])
        }

        try Self.withMigrationFixture { db in
            // Without an updated position, the tool keeps its source position (1); past the end, it is clamped.
            try CRUD.migrateToolToNewTab(
                for: db, tool: "t", map: "m", game: "g",
                sourceIndicesStrategy: .updateSourceIndices, targetIndicesStrategy: .updateTargetIndices
            ) { $0.getName() == "b" ? .keepCurrent : .removeCurrent }
            XCTAssertEqual(try Self.tools(db), ["a|t0|0", "a|t2|1", "b|u0|0", "b|t|1", "b|u1|2"])

            try CRUD.migrateToolToNewTab(
                for: db, updatedPosition: 99, tool: "t0", map: "m", game: "g", targetIndicesStrategy: .updateTargetIndices
            ) { $0.getName() == "b" ? .keepCurrent : .removeCurrent }
            XCTAssertEqual(try Self.tools(db), ["a|t2|1", "b|u0|0", "b|t|1", "b|u1|2", "b|t0|3"])
        }
    }


    func testMigrateToolToNewTabPreservingTheTargetIndices() throws {
        try Self.withMigrationFixture { db in
            try CRUD.migrateToolToNewTab(for: db, updatedPosition: 0, tool: "t", map: "m", game: "g") {
                $0.getName() == "b" ? .keepCurrent : .removeCurrent
            }

            // The position is left as it was, and updatedPosition ignored.
            XCTAssertEqual(try Self.tools(db), ["a|t0|0", "a|t2|2", "b|u0|0", "b|t|1", "b|u1|1"])
        }
    }


    func testMigrateToolToNewTabWhoseTargetIsItsOwnTab() throws {
        try Self.withMigrationFixture { db in
            var offered: [String] = []
            try CRUD.migrateToolToNewTab(
                for: db, tool: "t", map: "m", game: "g",
                sourceIndicesStrategy: .updateSourceIndices, targetIndicesStrategy: .placeAtEnd
            ) { tab in
                offered.append(tab.getName())
                return .keepCurrent
            }

            XCTAssertEqual(offered, ["a"])
            XCTAssertEqual(try Self.tools(db), ["a|t0|0", "a|t|1", "a|t2|2", "b|u0|0", "b|u1|1"])
        }
    }


    func testMigrateToolToNewTabThrowsWhenNoTabIsAccepted() throws {
        try Self.withMigrationFixture { db in
            XCTAssertThrowsError(
                try CRUD.migrateToolToNewTab(
                    for: db, tool: "t", map: "m", game: "g", sourceIndicesStrategy: .updateSourceIndices
                ) { _ in .removeCurrent }
            ) { error in
                guard case SQLQueryError.unsatisfiedConvention = error else {
                    return XCTFail("expected unsatisfiedConvention, got \(error)")
                }
            }

            XCTAssertEqual(try Self.tools(db), ["a|t0|0", "a|t|1", "a|t2|2", "b|u0|0", "b|u1|1"])
        }
    }


    // MARK: - TAB

    func testDecrementPositionsForTabsInMap() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoTab(for: db, name: "c", position: 2, rating: 0, game: "g", map: "m")

            XCTAssertEqual(try CRUD.decrementPositionsForTabsInMap(for: db, map: "m", game: "g"), 2)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM TAB ORDER BY name", db), ["a|0", "b|0", "c|1"]
            )
            XCTAssertEqual(try CRUD.decrementPositionsForTabsInMap(for: db, map: "m", game: "g", threshold: 1), 0)
            XCTAssertEqual(try CRUD.decrementPositionsForTabsInMap(for: db, map: "other", game: "g"), 0)
        }
    }


    func testUpdateTabsForMap() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoTab(for: db, name: "c", position: 2, rating: 2, game: "g", map: "m")
            try Self.insertTool(db, "t", 0, tab: "a")

            var produced: [String] = []
            try CRUD.updateTabsForMap(for: db, game: "g", map: "m") { draft in
                produced.append(draft.getName())
                switch draft.getName() {
                case "a":
                    draft.withUpdatedPosition(1).withRating(3).withName("A New")
                case "b":
                    draft.withUpdatedPosition(0)
                default:
                    break
                }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["a new", "b", "c"])
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                XCTAssertEqual(models.map { $0.getRating() }, [3, 1, 2])
                return true
            }

            XCTAssertEqual(produced, ["a", "b", "c"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position, rating FROM TAB ORDER BY name", db),
                ["a new|1|3", "b|0|1", "c|2|2"]
            )
            // The rename cascades to the tab's tools.
            XCTAssertEqual(try Self.rows("SELECT name, tab FROM TOOL", db), ["t|a new"])
        }
    }


    func testUpdateTabsForMapWithoutTabs() throws {
        try Self.withFixture { db in
            var validated = false
            try CRUD.updateTabsForMap(for: db, game: "g", map: "nowhere") { _ in
                XCTFail("produce must not run for a map without tabs")
            } validate: { models in
                validated = true
                XCTAssertTrue(models.isEmpty)
                return true
            }
            XCTAssertTrue(validated)
        }
    }


    // MARK: - MAP

    func testUpdateFirstLevelMapsForGame() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoMap(for: db, name: "m1", position: 1, game: "g")
            try CRUD.insertIntoMap(for: db, name: "m2", position: 2, game: "g")
            try CRUD.insertIntoMap(for: db, name: "sub", position: 0, game: "g")
            try CRUD.insertIntoHasSubmap(for: db, master: "m", slave: "sub", game: "g")

            var produced: [String] = []
            try CRUD.updateFirstLevelMapsForGame(for: db, game: "g") { draft in
                produced.append(draft.getName())
                switch draft.getName() {
                case "m":
                    draft.withUpdatedPosition(1)
                case "m1":
                    draft.withUpdatedPosition(0)
                default:
                    break
                }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                return true
            }

            XCTAssertEqual(produced, ["m", "m1", "m2"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM MAP ORDER BY name", db),
                ["m|1", "m1|0", "m2|2", "sub|0"]
            )
        }
    }


    func testUpdateFirstLevelSubmapsOfMap() throws {
        try Self.withFixture { db in
            for (i, slave) in ["s0", "s1", "s2"].enumerated() {
                try CRUD.insertIntoMap(for: db, name: slave, position: i, game: "g")
                try CRUD.insertIntoHasSubmap(for: db, master: "m", slave: slave, game: "g")
            }

            var produced: [String] = []
            try CRUD.updateFirstLevelSubmapsOfMap(for: db, master: "m", game: "g") { draft in
                produced.append(draft.getName())
                if draft.getName() == "s0" { draft.withUpdatedPosition(1) }
                if draft.getName() == "s1" { draft.withUpdatedPosition(0) }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["s0", "s1", "s2"])
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                return true
            }

            XCTAssertEqual(produced, ["s0", "s1", "s2"])
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM MAP ORDER BY name", db),
                ["m|0", "s0|1", "s1|0", "s2|2"]
            )
        }
    }


    func testDecrementPositionsForFirstLevelMapsInGameWithoutSubmaps() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoMap(for: db, name: "m1", position: 1, game: "g")
            try CRUD.insertIntoMap(for: db, name: "m2", position: 2, game: "g")

            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelMapsInGame(for: db, game: "g"), 2)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM MAP ORDER BY name", db), ["m|0", "m1|0", "m2|1"]
            )
            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelMapsInGame(for: db, game: "g", threshold: 1), 0)
        }
    }


    func testDecrementPositionsForSubmapsOfMasterWithoutSubmaps() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoMap(for: db, name: "m1", position: 1, game: "g")

            XCTAssertEqual(try CRUD.decrementPositionsForSubmapsOfMaster(for: db, master: "m", game: "g"), 0)
            XCTAssertEqual(
                try CRUD.decrementPositionsForSubmapsOfMaster(for: db, master: "m", game: "g", threshold: 0), 0
            )
            XCTAssertEqual(try Self.rows("SELECT name, position FROM MAP ORDER BY name", db), ["m|0", "m1|1"])
        }
    }


    /// Submaps keep their own positions: the first-level decrement skips them, the submap decrement only moves them.
    func testMapDecrementsWithSubmaps() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoMap(for: db, name: "m1", position: 1, game: "g")
            for (i, slave) in ["s0", "s1", "s2"].enumerated() {
                try CRUD.insertIntoMap(for: db, name: slave, position: i + 1, game: "g")
                try CRUD.insertIntoHasSubmap(for: db, master: "m", slave: slave, game: "g")
            }

            XCTAssertEqual(try CRUD.decrementPositionsForFirstLevelMapsInGame(for: db, game: "g"), 1)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM MAP ORDER BY name", db),
                ["m|0", "m1|0", "s0|1", "s1|2", "s2|3"]
            )

            XCTAssertEqual(try CRUD.decrementPositionsForSubmapsOfMaster(for: db, master: "m", game: "g", threshold: 1), 2)
            XCTAssertEqual(
                try Self.rows("SELECT name, position FROM MAP ORDER BY name", db),
                ["m|0", "m1|0", "s0|1", "s1|1", "s2|2"]
            )
        }
    }


    // MARK: - GAME

    func testDecrementPositionsForGamesAndUpdateGamePosition() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoGame(for: db, name: "h", position: 1, studio: "s")
            try CRUD.insertIntoGame(for: db, name: "i", position: 2, studio: "s")
            try CRUD.insertIntoStudio(for: db, name: "t", position: 1)
            try CRUD.insertIntoGame(for: db, name: "j", position: 5, studio: "t")

            // Only the games of the given studio shift.
            XCTAssertEqual(try CRUD.decrementPositionsForGames(for: db, studio: "S"), 2)
            XCTAssertEqual(try Self.rows("SELECT name, position FROM GAME ORDER BY name", db), ["g|0", "h|0", "i|1", "j|5"])
            XCTAssertEqual(try CRUD.decrementPositionsForGames(for: db, studio: "s", threshold: 1), 0)
            try CRUD.deleteGame(for: db, game: "j", studio: "T")

            XCTAssertEqual(try CRUD.updateGamePosition(for: db, newPosition: 7, game: "H"), 1)
            XCTAssertEqual(try CRUD.updateGamePosition(for: db, newPosition: 7, game: "missing", threshold: 3), 0)
            XCTAssertEqual(try Self.rows("SELECT name, position FROM GAME ORDER BY name", db), ["g|0", "h|7", "i|1"])
        }
    }


    func testUpdateGames() throws {
        try Self.withFixture { db in
            try CRUD.insertIntoGame(for: db, name: "h", position: 1, studio: "s")
            try CRUD.insertIntoGame(for: db, name: "i", position: 2, studio: "s")

            var produced: [String] = []
            let changes = try CRUD.updateGames(for: db) { draft in
                produced.append(draft.getName())
                if draft.getName() == "g" { draft.withUpdatedPosition(1) }
                if draft.getName() == "h" { draft.withUpdatedPosition(0) }
            } validate: { models in
                XCTAssertEqual(models.map { $0.getName() }, ["g", "h", "i"])
                XCTAssertEqual(models.map { $0.getPosition() }, [1, 0, 2])
                return true
            }

            XCTAssertEqual(changes, 2)
            XCTAssertEqual(produced, ["g", "h", "i"])
            XCTAssertEqual(try Self.rows("SELECT name, position FROM GAME ORDER BY name", db), ["g|1", "h|0", "i|2"])
        }
    }


    // MARK: - validate rejecting the drafts (used to crash, now throws before writing)

    private static func assertRejected(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            guard case SQLQueryError.unsatisfiedConvention = error else {
                return XCTFail("Expected SQLQueryError.unsatisfiedConvention, got \(error)", file: file, line: line)
            }
        }
    }

    func testBatchUpdatesThrowWhenValidateRejects() throws {
        try Self.withFixture { db in
            try Self.insertTool(db, "t", 0, tab: "a")
            try Self.insertTool(db, "t1", 1, tab: "a")
            try Self.insertGallery(db, "gal", 0, tool: "t", tab: "a")
            try Self.insertGallery(db, "sub", 0, tool: "t", tab: "a")
            try Self.insertSubgallery(db, master: "gal", slave: "sub", tool: "t", tab: "a")
            try Self.insertGallery(db, "gal2", 1, tool: "t", tab: "a")
            try Self.insertMedia(db, "one", 0, gallery: "gal2", tool: "t", tab: "a")
            try Self.insertMedia(db, "v", 0, gallery: "gal2", tool: "t", tab: "a")
            try Self.insertVariant(db, master: "one", slave: "v", gallery: "gal2", tool: "t", tab: "a")
            try CRUD.insertIntoMap(for: db, name: "sm", position: 0, game: "g")
            try CRUD.insertIntoHasSubmap(for: db, master: "m", slave: "sm", game: "g")
            let before = try Self.rows(
                "SELECT 'T', name, position FROM TOOL UNION ALL SELECT 'G', name, position FROM GALLERY " +
                "UNION ALL SELECT 'V', name, position FROM VISUAL_MEDIA UNION ALL SELECT 'B', name, position FROM TAB " +
                "UNION ALL SELECT 'M', name, position FROM MAP UNION ALL SELECT 'X', name, position FROM GAME ORDER BY 1, 2", db
            )

            Self.assertRejected {
                try CRUD.updateFirstLevelVariantsOfImageForGallery(
                    for: db, master: "one", gallery: "gal2", tool: "t", tab: "a", map: "m", game: "g"
                ) { draft in draft.withPosition(5) } validate: { _ in false }
            }
            Self.assertRejected {
                try CRUD.updateMasterVisualMediasForGallery(
                    for: db, gallery: "gal2", tool: "t", tab: "a", map: "m", game: "g"
                ) { draft in draft.withPosition(5) } validate: { _ in false }
            }
            Self.assertRejected {
                try CRUD.updateFirstLevelGalleriesForTab(
                    for: db, tool: "t", tab: "a", map: "m", game: "g"
                ) { draft in draft.withPosition(5) } validate: { _ in false }
            }
            Self.assertRejected {
                try CRUD.updateFirstLevelSlaveGalleriesForMaster(
                    for: db, master: "gal", tool: "t", tab: "a", map: "m", game: "g"
                ) { draft in draft.withPosition(5) } validate: { _ in false }
            }
            Self.assertRejected {
                try CRUD.updateToolsForTab(for: db, game: "g", map: "m", tab: "a") { draft in
                    draft.withUpdatedPosition(5)
                } validate: { _ in false }
            }
            Self.assertRejected {
                try CRUD.updateTabsForMap(for: db, game: "g", map: "m") { draft in
                    draft.withUpdatedPosition(5)
                } validate: { _ in false }
            }
            Self.assertRejected {
                try CRUD.updateFirstLevelMapsForGame(for: db, game: "g") { draft in
                    draft.withUpdatedPosition(5)
                } validate: { _ in false }
            }
            Self.assertRejected {
                try CRUD.updateFirstLevelSubmapsOfMap(for: db, master: "m", game: "g") { draft in
                    draft.withUpdatedPosition(5)
                } validate: { _ in false }
            }
            Self.assertRejected {
                _ = try CRUD.updateGames(for: db) { draft in draft.withUpdatedPosition(5) } validate: { _ in false }
            }

            XCTAssertEqual(try Self.rows(
                "SELECT 'T', name, position FROM TOOL UNION ALL SELECT 'G', name, position FROM GALLERY " +
                "UNION ALL SELECT 'V', name, position FROM VISUAL_MEDIA UNION ALL SELECT 'B', name, position FROM TAB " +
                "UNION ALL SELECT 'M', name, position FROM MAP UNION ALL SELECT 'X', name, position FROM GAME ORDER BY 1, 2", db
            ), before)
        }
    }
}
