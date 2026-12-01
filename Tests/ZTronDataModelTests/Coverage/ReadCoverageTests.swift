import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel

/// Coverage of the read side of `CRUD`: `DBMS.CRUD + READ.swift`, `DBMC.CRUD + RANDOM.swift`, `DBMS.CRUD + COUNT.swift`,
/// `DBMS.CRUD + EXISTS.swift` and `SerializedGalleryCompletionModel`.
///
/// Most tests run on a small hand-built world (`withWorld`), whose every count and position is known; a few run on a
/// migrated copy of `Tests/Dump/ztron_dump.sqlite3` (`withDump`) and check the readers against raw SQL.
final class ReadCoverageTests: XCTestCase {

    // MARK: - Fixtures

    /// The hand-built world:
    ///
    ///     STUDIO s0 (0), s1 (1)
    ///     GAME   g0 (0, s0), g1 (1, s1), g2 (2, s0)               g1 and g2 have no maps
    ///     MAP    g0: m0 (0), m1 (1), sub (2), subsub (3)           m0 -> sub -> subsub (HAS_SUBMAP)
    ///     TAB    m0: t0 (0, rating 1), t1 (1, rating 2)            m1, sub, subsub: t0 (0)
    ///     TOOL   m0/t0: tool0 (0), tool1 (1), cyc (2), empty (3)   no other tab has tools
    ///     GALLERY tool0: ga (0), gb (1), gs (2), gss (3), gss2 (4)  ga -> gs -> {gss, gss2}
    ///             tool1: solo (0)
    ///             cyc:   cx (0), cy (1)                            cx -> cy -> cx (a cycle of master links)
    ///     SEARCH TOKEN on ga ("Alpha") and gss ("Deep")
    ///     MEDIA  gb: b0 (0, image), b1 (1, image), bvid (2, video mp4),
    ///                b0v (3, image, variant of b0), b0v2 (4, video mov, variant of b0), vidv (5, image, variant of bvid)
    ///            gss: s0img (0, image)
    ///     OVERLAYS b0: outline, bounding circle, labels L1 and L2.  b0v: outline.
    private func withWorld(_ body: (Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()

            try TemporaryDBMSProvider.transaction { db in
                try Self.buildWorld(db)
                return .commit
            }

            try body(try TemporaryDBMSProvider.openDB(caller: #function))
        }
    }


    private static func buildWorld(_ db: Connection) throws {
        try CRUD.insertIntoStudio(for: db, name: "s0", position: 0)
        try CRUD.insertIntoStudio(for: db, name: "s1", position: 1)

        try CRUD.insertIntoGame(for: db, name: "g0", position: 0, studio: "s0")
        try CRUD.insertIntoGame(for: db, name: "g1", position: 1, studio: "s1")
        try CRUD.insertIntoGame(for: db, name: "g2", position: 2, studio: "s0")

        for (name, position) in [("m0", 0), ("m1", 1), ("sub", 2), ("subsub", 3)] {
            try CRUD.insertIntoMap(for: db, name: name, position: position, game: "g0")
        }
        try CRUD.insertIntoHasSubmap(for: db, master: "m0", slave: "sub", game: "g0")
        try CRUD.insertIntoHasSubmap(for: db, master: "sub", slave: "subsub", game: "g0")

        try CRUD.insertIntoTab(for: db, name: "t0", position: 0, rating: 1, game: "g0", map: "m0")
        try CRUD.insertIntoTab(for: db, name: "t1", position: 1, rating: 2, game: "g0", map: "m0")
        for map in ["m1", "sub", "subsub"] {
            try CRUD.insertIntoTab(for: db, name: "t0", position: 0, rating: 0, game: "g0", map: map)
        }

        for (name, position) in [("tool0", 0), ("tool1", 1), ("cyc", 2), ("empty", 3)] {
            try CRUD.insertIntoTool(
                for: db, name: name, position: position, assetsImageName: "\(name).png", isSolver: false,
                game: "g0", map: "m0", tab: "t0"
            )
        }

        for (name, position, tool) in [
            ("ga", 0, "tool0"), ("gb", 1, "tool0"), ("gs", 2, "tool0"), ("gss", 3, "tool0"), ("gss2", 4, "tool0"),
            ("solo", 0, "tool1"), ("cx", 0, "cyc"), ("cy", 1, "cyc"),
        ] {
            try CRUD.insertIntoGallery(
                for: db, name: name, position: position, assetsImageName: name == "ga" ? "ga.png" : nil,
                game: "g0", map: "m0", tab: "t0", tool: tool
            )
        }

        for (master, slave, tool) in [
            ("ga", "gs", "tool0"), ("gs", "gss", "tool0"), ("gs", "gss2", "tool0"), ("cx", "cy", "cyc"), ("cy", "cx", "cyc"),
        ] {
            try CRUD.insertIntoHasSubgallery(for: db, master: master, slave: slave, game: "g0", map: "m0", tab: "t0", tool: tool)
        }

        try CRUD.insertIntoGallerySearchToken(
            for: db, title: "Alpha", icon: "a.circle", iconColorHex: "#FF0000",
            game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "ga"
        )
        try CRUD.insertIntoGallerySearchToken(
            for: db, title: "Deep", icon: "d.circle", iconColorHex: "#00FF00",
            game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gss"
        )

        for (name, position, type, format, gallery) in [
            ("b0", 0, VisualMediaType.image, nil, "gb"),
            ("b1", 1, .image, nil, "gb"),
            ("bvid", 2, .video, "mp4", "gb"),
            ("b0v", 3, .image, nil, "gb"),
            ("b0v2", 4, .video, "mov", "gb"),
            ("vidv", 5, .image, nil, "gb"),
            ("s0img", 0, .image, nil, "gss"),
        ] as [(String, Int, VisualMediaType, String?, String)] {
            try CRUD.insertIntoVisualMedia(
                for: db, type: type, format: format, name: name, description: "\(name) description", position: position,
                searchLabel: name == "b0" ? "first" : nil,
                game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: gallery
            )
        }

        for (master, slave, variant, frame) in [
            ("b0", "b0v", "zoom", CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)),
            ("b0", "b0v2", "clip", nil),
            ("bvid", "vidv", "still", nil),
        ] as [(String, String, String, CGRect?)] {
            try CRUD.insertIntoImageVariant(
                for: db, master: master, slave: slave, variant: variant, bottomBarIcon: "\(variant).icon",
                goBackBottomBarIcon: variant == "zoom" ? "back.icon" : nil, boundingFrame: frame,
                game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"
            )
        }

        for image in ["b0", "b0v"] {
            try CRUD.insertIntoOutline(
                for: db, resourceName: "\(image).outline", colorHex: "#FFFFFF", isActive: true, opacity: 0.5,
                boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5),
                game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", image: image
            )
        }

        try CRUD.insertIntoBoundingCircle(
            for: db, colorHex: "#123456", isActive: true, opacity: 0.75, idleDiameter: 0.2,
            normalizedCenter: CGPoint(x: 0.5, y: 0.5),
            game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", image: "b0"
        )

        for label in ["L1", "L2"] {
            try CRUD.insertIntoLabel(
                for: db, label: label, isActive: label == "L1", icon: nil, assetsImageName: nil,
                textColorHex: "#000000", backgroundColorHex: "#FFFFFF", opacity: 1.0,
                maxAABB: label == "L1" ? CGRect(x: 0, y: 0, width: 0.5, height: 0.5) : nil,
                game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", image: "b0"
            )
        }
    }


    /// A migrated copy of the production dump.
    private func withDump(_ body: (Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            guard let dumpPath = DBMSMockProvider.getDBPath() else {
                XCTFail("The dump is missing from the test bundle")
                return
            }

            try FileManager.default.copyItem(atPath: dumpPath, toPath: url.path)
            try TemporaryDBMSProvider.make()
            try body(try TemporaryDBMSProvider.openDB(caller: #function))
        }
    }


    /// `readImageByIDWithOptions` and `readAllGalleriesForTool` create a temporary view `parentView` and never drop it
    /// (see `testParentViewLeaksIntoLaterCalls`). Tests that are not about that leak drop it between calls.
    private static func dropParentView(_ db: Connection) throws {
        try db.run("DROP VIEW IF EXISTS temp.parentView")
    }


    private static func strings(_ sql: String, in db: Connection) throws -> [String] {
        try db.prepare(sql).map { row in row[0].map { "\($0)" } ?? "NULL" }
    }


    private static func int(_ sql: String, _ bindings: Binding?..., in db: Connection) throws -> Int {
        Int(try db.scalar(sql, bindings) as! Int64)
    }


    private static func names(_ values: [(any ReadGalleryOptional)?]?) -> [String] {
        (values ?? []).map { ($0 as? SerializedGalleryModel)?.getName() ?? "nil" }
    }


    private static func mediaNames(_ values: [(any ReadImageOptional)?]?) -> [String] {
        (values ?? []).map { ($0 as? any SerializedVisualMediaModel)?.getName() ?? "nil" }
    }


    // MARK: - Games and maps

    func testReadAllGamesAndGamePosition() throws {
        try self.withWorld { db in
            let defaultResult = try CRUD.readAllGames(for: db)
            XCTAssertEqual(Set(defaultResult.keys), [.games])
            XCTAssertEqual(defaultResult[.games]?.compactMap { ($0 as? SerializedGameModel)?.getName() }, ["g0", "g1", "g2"])

            let all = try CRUD.readAllGames(for: db, options: .all)
            let games = all[.games]?.compactMap { $0 as? SerializedGameModel } ?? []
            XCTAssertEqual(games.map { $0.getName() }, ["g0", "g1", "g2"])
            XCTAssertEqual(games.map { $0.getStudio() }, ["s0", "s1", "s0"])
            XCTAssertEqual(all[.numberOfMaps]?.compactMap { $0 as? Int }, [4, 0, 0])

            XCTAssertEqual(try CRUD.readGamePosition(for: db, game: "g2"), 2)
            XCTAssertEqual(try CRUD.readGamePosition(for: db, game: "G1"), 1)
            XCTAssertNil(try CRUD.readGamePosition(for: db, game: "nope"))
        }
    }


    func testReadAllMapsWithAndWithoutSubmaps() throws {
        try self.withWorld { db in
            let every = try CRUD.readAllMaps(for: db, game: "g0")
            XCTAssertEqual(Set(every.keys), [.maps])
            XCTAssertEqual(every[.maps]?.compactMap { ($0 as? SerializedMapModel)?.getName() }, ["m0", "m1", "sub", "subsub"])

            let masters = try CRUD.readAllMaps(for: db, game: "g0", options: .all, limitToFirstLevelMasters: true)
            let maps = masters[.maps]?.compactMap { $0 as? SerializedMapModel } ?? []
            XCTAssertEqual(maps.map { $0.getName() }, ["m0", "m1"])
            XCTAssertEqual(maps.map { $0.getPosition() }, [0, 1])
            XCTAssertEqual(maps.map { $0.getGame() }, ["g0", "g0"])
            XCTAssertEqual(masters[.numberOfSlaves]?.compactMap { $0 as? Int }, [1, 0])
            XCTAssertEqual(masters[.numberOfTabs]?.compactMap { $0 as? Int }, [2, 1])
            XCTAssertEqual(masters[.numberOfTools]?.compactMap { $0 as? Int }, [4, 0])

            // A game with no maps, and a game that does not exist.
            XCTAssertEqual(try CRUD.readAllMaps(for: db, game: "g1", options: .all)[.maps]?.count, 0)
            XCTAssertEqual(try CRUD.readAllMaps(for: db, game: "nope", limitToFirstLevelMasters: true)[.maps]?.count, 0)
        }
    }


    func testReadAllSubmapsAndSubmapsTree() throws {
        try self.withWorld { db in
            let ofM0 = try CRUD.readAllSubmaps(for: db, master: "m0", game: "g0", options: .all)
            XCTAssertEqual(ofM0[.maps]?.compactMap { ($0 as? SerializedMapModel)?.getName() }, ["sub"])
            XCTAssertEqual(ofM0[.numberOfSlaves]?.compactMap { $0 as? Int }, [1])
            XCTAssertEqual(ofM0[.numberOfTabs]?.compactMap { $0 as? Int }, [1])
            XCTAssertEqual(ofM0[.numberOfTools]?.compactMap { $0 as? Int }, [0])

            let ofSub = try CRUD.readAllSubmaps(for: db, master: "sub", game: "g0")
            XCTAssertEqual(Set(ofSub.keys), [.maps])
            XCTAssertEqual(ofSub[.maps]?.compactMap { ($0 as? SerializedMapModel)?.getName() }, ["subsub"])

            XCTAssertEqual(try CRUD.readAllSubmaps(for: db, master: "m1", game: "g0", options: .all)[.maps]?.count, 0)

            let tree = try CRUD.readSubmapsTree(for: db, master: "M0", game: "G0")
            XCTAssertEqual(Set(tree.map { $0.getName() }), ["m0", "sub", "subsub"])
            XCTAssertEqual(tree.first { $0.getName() == "subsub" }?.getPosition(), 3)
            XCTAssertEqual(Set(try CRUD.readSubmapsTree(for: db, master: "m1", game: "g0").map { $0.getName() }), ["m1"])
            XCTAssertEqual(try CRUD.readSubmapsTree(for: db, master: "nope", game: "g0").count, 0)
        }
    }


    func testReadMapPositionAndMapMasterOfAMapWithoutMaster() throws {
        try self.withWorld { db in
            XCTAssertEqual(try CRUD.readMapPosition(for: db, game: "G0", map: "SubSub"), 3)
            XCTAssertNil(try CRUD.readMapPosition(for: db, game: "g0", map: "nope"))
            XCTAssertNil(try CRUD.readMapPosition(for: db, game: "g1", map: "m0"))

            // A map that is nobody's submap. (For a submap, `readMapMaster` decodes a HAS_SUBMAP row as a MAP row and
            // traps: see the report.)
            XCTAssertNil(try CRUD.readMapMaster(for: db, map: "m0", game: "g0"))
            XCTAssertNil(try CRUD.readMapMaster(for: db, map: "nope", game: "g0"))
        }
    }


    func testMapsOfTheDump() throws {
        try self.withDump { db in
            let allBO3 = try CRUD.readAllMaps(for: db, game: "black ops 3")[.maps]?.compactMap { $0 as? SerializedMapModel } ?? []
            XCTAssertEqual(allBO3.count, try Self.int("SELECT COUNT(*) FROM MAP WHERE game = 'black ops 3'", in: db))
            XCTAssertEqual(allBO3.map { $0.getPosition() }, allBO3.map { $0.getPosition() }.sorted())

            let mastersBO3 = try CRUD.readAllMaps(for: db, game: "black ops 3", options: .all, limitToFirstLevelMasters: true)
            let masterNames = mastersBO3[.maps]?.compactMap { ($0 as? SerializedMapModel)?.getName() } ?? []
            XCTAssertEqual(
                Set(masterNames),
                Set(try Self.strings(
                    "SELECT name FROM MAP WHERE game = 'black ops 3' AND name NOT IN (SELECT slave FROM HAS_SUBMAP WHERE game = 'black ops 3')",
                    in: db
                ))
            )
            XCTAssertFalse(masterNames.contains("moon"))
            let zcIndex = try XCTUnwrap(masterNames.firstIndex(of: "zombies chronicles"))
            XCTAssertEqual(mastersBO3[.numberOfSlaves]?[zcIndex] as? Int, 5)

            let chronicles = try CRUD.readAllSubmaps(for: db, master: "zombies chronicles", game: "black ops 3")
            XCTAssertEqual(
                Set(chronicles[.maps]?.compactMap { ($0 as? SerializedMapModel)?.getName() } ?? []),
                ["moon", "kino der toten", "ascension", "origins", "shangri-la"]
            )

            XCTAssertEqual(try CRUD.readSubmapsTree(for: db, master: "the tortured path", game: "wwii").count, 4)
            XCTAssertEqual(try CRUD.countSubmapsForMap(for: db, map: "the tortured path", game: "wwii"), 3)
            XCTAssertNil(try CRUD.readMapMaster(for: db, map: "zombies chronicles", game: "black ops 3"))

            let games = try CRUD.readAllGames(for: db, options: .all)
            XCTAssertEqual(games[.games]?.count, try Self.int("SELECT COUNT(*) FROM GAME", in: db))
            let bo3Index = try XCTUnwrap(
                games[.games]?.firstIndex { ($0 as? SerializedGameModel)?.getName() == "black ops 3" }
            )
            XCTAssertEqual(games[.numberOfMaps]?[bo3Index] as? Int, 12)
        }
    }


    // MARK: - Tabs and tools

    func testTabsAndToolsReaders() throws {
        try self.withWorld { db in
            let tabs = try CRUD.readTabsForMap(for: db, game: "g0", map: "m0")
            XCTAssertEqual(tabs.map { $0.getName() }, ["t0", "t1"])
            XCTAssertEqual(tabs.map { $0.getRating() }, [1, 2])
            XCTAssertEqual(try CRUD.readTabsForMap(for: db, game: "g0", map: "nope").count, 0)

            let withTools = try CRUD.readTabsWithToolsForMap(for: db, game: "g0", map: "m0")
            XCTAssertEqual(withTools.map { $0.getName() }, ["t0", "t1"])
            XCTAssertEqual(withTools[0].getTools().map { $0.getName() }, ["tool0", "tool1", "cyc", "empty"])
            XCTAssertEqual(withTools[1].getTools().count, 0)
            XCTAssertEqual(try CRUD.readTabsWithToolsForMap(for: db, game: "g1", map: "m0").count, 0)

            let tools = try CRUD.readToolsForTab(for: db, game: "g0", map: "m0", tab: "t0")
            XCTAssertEqual(tools.map { $0.getPosition() }, [0, 1, 2, 3])
            XCTAssertEqual(tools.first?.getAssetsImageName(), "tool0.png")
            XCTAssertEqual(try CRUD.readToolsForTab(for: db, game: "g0", map: "m0", tab: "t1").count, 0)

            XCTAssertEqual(try CRUD.readTabPosition(for: db, game: "G0", map: "M0", tab: "T1"), 1)
            XCTAssertNil(try CRUD.readTabPosition(for: db, game: "g0", map: "m0", tab: "nope"))

            XCTAssertEqual(try CRUD.readToolPosition(for: db, tool: "Empty", game: "g0", map: "m0", tab: "t0"), 3)
            XCTAssertNil(try CRUD.readToolPosition(for: db, tool: "tool0", game: "g0", map: "m0", tab: "t1"))

            // A tool that does not exist. (For one that does, `readTabForTool` decodes a TOOL row as a TAB row and traps:
            // see the report.)
            XCTAssertNil(try CRUD.readTabForTool(for: db, tool: "nope", game: "g0", map: "m0"))
        }
    }


    // MARK: - Visual medias

    func testMediaByID() throws {
        try self.withWorld { db in
            let b0 = try CRUD.readImageByID(for: db, image: "b0", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual(b0.getName(), "b0")
            XCTAssertEqual(b0.getSearchLabel(), "first")
            XCTAssertEqual(b0.getType(), .image)

            let video = try CRUD.readVideoByID(for: db, video: "bvid", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual(video.getExtension(), "mp4")
            XCTAssertEqual(video.getPosition(), 2)

            let asImage = try CRUD.readMediaByID(for: db, name: "s0img", gallery: "gss", tool: "tool0", tab: "t0", map: "m0", game: "g0")
            XCTAssertTrue(asImage is SerializedImageModel)
            XCTAssertEqual(asImage.getGallery(), "gss")

            let asVideo = try CRUD.readMediaByID(for: db, name: "b0v2", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual((asVideo as? SerializedVideoModel)?.getExtension(), "mov")

            XCTAssertEqual(
                try CRUD.readImagePosition(for: db, image: "VIDV", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"), 5
            )
            XCTAssertNil(try CRUD.readImagePosition(for: db, image: "vidv", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gss"))
        }
    }


    func testImageMasterAndVariants() throws {
        try self.withWorld { db in
            let imageMaster = try CRUD.readImageMaster(for: db, slave: "b0v", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb")
            XCTAssertEqual(imageMaster?.getName(), "b0")
            XCTAssertTrue(imageMaster is SerializedImageModel)

            let videoMaster = try CRUD.readImageMaster(for: db, slave: "vidv", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb")
            XCTAssertEqual((videoMaster as? SerializedVideoModel)?.getName(), "bvid")

            XCTAssertNil(try CRUD.readImageMaster(for: db, slave: "b0", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))

            let variantsOfB0 = try CRUD.readAllVariants(for: db, master: "B0", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb")
            XCTAssertEqual(variantsOfB0.map { $0.getName() }, ["b0v", "b0v2"])
            XCTAssertEqual(variantsOfB0.map { $0.getType() }, [.image, .video])

            let variantsOfVideo = try CRUD.readAllVariants(for: db, master: "bvid", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb")
            XCTAssertEqual(variantsOfVideo.map { $0.getName() }, ["vidv"])

            XCTAssertEqual(try CRUD.readAllVariants(for: db, master: "b1", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb").count, 0)
        }
    }


    func testFirstLevelMasterImagesWithEveryOption() throws {
        try self.withWorld { db in
            let options: Set<ReadImageOption> = Set<ReadImageOption>.all.union([.masters])
            let result = try CRUD.readFirstLevelMasterImagesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", options: options
            )

            // Variants are left out; masters by position, the video included.
            XCTAssertEqual(Self.mediaNames(result[.medias]), ["b0", "b1", "bvid"])

            let outlines = result[.outlines]?.map { $0 as? SerializedOutlineModel }
            XCTAssertEqual(outlines?.map { $0?.getResourceName() }, ["b0.outline", nil, nil])
            XCTAssertEqual(outlines?.first??.getBoundingBox(), CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))

            let circles = result[.boundingCircles]?.map { $0 as? SerializedBoundingCircleModel }
            XCTAssertEqual(circles?.map { $0?.getColorHex() }, ["#123456", nil, nil])
            XCTAssertEqual(circles?.first??.getNormalizedCenter(), CGPoint(x: 0.5, y: 0.5))

            let labels = result[.labels]?.map { $0 as? SerializedLabelsSet }
            XCTAssertEqual(labels?.count, 3)
            XCTAssertEqual(Set(labels?.first??.getLabels().map { $0.getLabel() } ?? []), ["L1", "L2"])
            XCTAssertNil(labels?[1] ?? nil)
            XCTAssertNil(labels?[2] ?? nil)

            let variants = result[.variantsMetadatas]?.map { $0 as? SerializedImageVariantsMetadataSet }
            XCTAssertEqual(variants?.count, 3)
            XCTAssertEqual(Set(variants?.first??.getVariants().map { $0.getSlave() } ?? []), ["b0v", "b0v2"])
            let zoom = variants?.first??.getVariants().first { $0.getSlave() == "b0v" }
            XCTAssertEqual(zoom?.getGoBackBottomBarIcon(), "back.icon")
            XCTAssertEqual(zoom?.getBoundingFrame(), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
            XCTAssertNil(variants?[1] ?? nil)
            XCTAssertNil(variants?[2] ?? nil, "A video's variants are not read")

            XCTAssertEqual(result[.masters]?.count, 3)
            XCTAssertTrue(result[.masters]?.allSatisfy { $0 == nil } ?? false)
        }
    }


    func testFirstLevelMasterImagesOfTheWholeToolAndWithoutOptions() throws {
        try self.withWorld { db in
            let wholeTool = try CRUD.readFirstLevelMasterImagesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: nil
            )
            XCTAssertEqual(Set(wholeTool.keys), [.medias])
            XCTAssertEqual(Set(Self.mediaNames(wholeTool[.medias])), ["b0", "b1", "bvid", "s0img"])

            let emptyGallery = try CRUD.readFirstLevelMasterImagesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gss2", options: .all
            )
            XCTAssertEqual(emptyGallery[.medias]?.count, 0)
            XCTAssertEqual(emptyGallery[.outlines]?.count, 0)
            XCTAssertEqual(emptyGallery[.labels]?.count, 0)
        }
    }


    func testMediasSetReadersOnTheDump() throws {
        try self.withDump { db in
            let (game, map, tab, tool, gallery) = try {
                let row = try XCTUnwrap(
                    try db.prepare(
                        "SELECT game, map, tab, tool, gallery FROM OUTLINE GROUP BY game, map, tab, tool, gallery ORDER BY COUNT(*) DESC LIMIT 1"
                    ).makeIterator().next()
                )
                return (row[0] as! String, row[1] as! String, row[2] as! String, row[3] as! String, row[4] as! String)
            }()

            let result = try CRUD.readFirstLevelMasterImagesForGallery(
                for: db, game: game, map: map, tab: tab, tool: tool, gallery: gallery, options: .all
            )
            let medias = result[.medias]?.compactMap { $0 as? any SerializedVisualMediaModel } ?? []
            XCTAssertEqual(
                medias.count,
                try CRUD.countImagesForGallery(includeVariants: false, for: db, game: game, map: map, tab: tab, tool: tool, gallery: gallery)
            )
            XCTAssertEqual(result[.outlines]?.count, medias.count)
            XCTAssertEqual(result[.boundingCircles]?.count, medias.count)

            for (media, outline) in zip(medias, result[.outlines] ?? []) {
                let expected = try CRUD.countOutlinesForImage(
                    for: db, game: game, map: map, tab: tab, tool: tool, gallery: gallery, image: media.getName()
                )
                XCTAssertEqual(outline == nil ? 0 : 1, expected, media.getName())
                XCTAssertEqual((outline as? SerializedOutlineModel)?.getImage() ?? media.getName(), media.getName())
            }
        }
    }


    func testImageByIDWithEveryOption() throws {
        try self.withWorld { db in
            let options: Set<ReadImageOption> = Set<ReadImageOption>.all.union([.masters])

            // b0: 2 variants x 2 labels, so its row comes back four times.
            let b0 = try CRUD.readImageByIDWithOptions(
                for: db, image: "b0", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0", options: options
            )
            XCTAssertEqual(Self.mediaNames(b0[.medias]), ["b0"])
            XCTAssertEqual((b0[.outlines]?.first as? SerializedOutlineModel)?.getResourceName(), "b0.outline")
            XCTAssertEqual((b0[.outlines]?.first as? SerializedOutlineModel)?.getOpacity(), 0.5)
            let circle = b0[.boundingCircles]?.first as? SerializedBoundingCircleModel
            XCTAssertEqual(circle?.getIdleDiameter(), 0.2)
            XCTAssertEqual(circle?.getOpacity(), 0.75)
            let labels = (b0[.labels]?.first as? SerializedLabelsSet)?.getLabels() ?? []
            XCTAssertFalse(labels.isEmpty)
            for label in labels {
                XCTAssertTrue(["L1", "L2"].contains(label.getLabel()))
                XCTAssertEqual(label.getMaxAABB(), label.getLabel() == "L1" ? CGRect(x: 0, y: 0, width: 0.5, height: 0.5) : nil)
            }
            // The labels are collected in a Set<SerializedLabelModel>, whose == ignores the label's name.
            XCTAssertEqual(Set(labels.map { $0.getLabel() }), ["L1", "L2"])
            let variants = (b0[.variantsMetadatas]?.first as? SerializedImageVariantsMetadataSet)?.getVariants() ?? []
            XCTAssertEqual(Set(variants.map { $0.getSlave() }), ["b0v", "b0v2"])
            XCTAssertEqual(Set(variants.map { $0.getMaster() }), ["b0"])
            XCTAssertEqual(b0[.masters]?.count, 1)
            XCTAssertNil(b0[.masters]?.first ?? nil)

            try Self.dropParentView(db)

            // b0v: a variant with an outline only.
            let b0v = try CRUD.readImageByIDWithOptions(
                for: db, image: "b0v", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0", options: options
            )
            XCTAssertEqual(Self.mediaNames(b0v[.medias]), ["b0v"])
            XCTAssertEqual((b0v[.outlines]?.first as? SerializedOutlineModel)?.getResourceName(), "b0v.outline")
            XCTAssertNil(b0v[.boundingCircles])
            XCTAssertNil(b0v[.labels])
            XCTAssertNil(b0v[.variantsMetadatas])
            XCTAssertEqual(b0v[.masters]?.first as? String, "b0")

            try Self.dropParentView(db)

            // b1: nothing attached.
            let b1 = try CRUD.readImageByIDWithOptions(
                for: db, image: "b1", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0", options: .all
            )
            XCTAssertEqual(Set(b1.keys), [.medias])
        }
    }


    func testImageByIDWithDefaultOptionsLeavesOutTheOverlays() throws {
        try self.withWorld { db in
            let b0 = try CRUD.readImageByIDWithOptions(for: db, image: "b0", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual(Set(b0.keys), [.medias])
            XCTAssertEqual((b0[.medias]?.first as? SerializedImageModel)?.getDescription(), "b0 description")
        }
    }


    /// `readImageByIDWithOptions` and `readAllGalleriesForTool` create temporary views filtered on their arguments. They
    /// drop them on the way out (and drop any leftover before creating them), so a later call never reads an earlier view.
    func testTemporaryViewsDoNotLeakIntoLaterCalls() throws {
        try self.withWorld { db in
            _ = try CRUD.readImageByIDWithOptions(for: db, image: "b0", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual(try Self.int("SELECT COUNT(*) FROM sqlite_temp_master WHERE type = 'view'", in: db), 0)

            let b0v = try CRUD.readImageByIDWithOptions(
                for: db, image: "b0v", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0", options: [.masters]
            )
            XCTAssertEqual(b0v[.masters]?.first as? String, "b0")
        }

        try self.withWorld { db in
            _ = try CRUD.readAllGalleriesForTool(for: db, tool: "tool0", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual(try Self.int("SELECT COUNT(*) FROM sqlite_temp_master WHERE type = 'view'", in: db), 0)

            let tool1 = try CRUD.readAllGalleriesForTool(for: db, tool: "tool1", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual(Self.names(tool1[.galleries]), ["solo"])
        }

        // A view left behind (say, by a process killed mid-read) is replaced, not reused.
        try self.withWorld { db in
            try db.run("CREATE TEMP VIEW parentView AS SELECT 1 AS stale")
            let b0v = try CRUD.readImageByIDWithOptions(
                for: db, image: "b0v", gallery: "gb", tool: "tool0", tab: "t0", map: "m0", game: "g0", options: [.masters]
            )
            XCTAssertEqual(b0v[.masters]?.first as? String, "b0")
        }
    }


    // MARK: - Galleries

    func testReadAllGalleriesForToolWithEveryOption() throws {
        try self.withWorld { db in
            let result = try CRUD.readAllGalleriesForTool(
                for: db, tool: "tool0", tab: "t0", map: "m0", game: "g0",
                options: [.galleries, .master, .searchToken, .completionRange]
            )

            XCTAssertEqual(Self.names(result[.galleries]), ["ga", "gb", "gs", "gss", "gss2"])
            XCTAssertEqual((result[.galleries]?.first as? SerializedGalleryModel)?.getAssetsImageName(), "ga.png")
            XCTAssertEqual(result[.master]?.map { $0 as? String }, [nil, nil, "ga", "gs", "gs"])

            let tokens = result[.searchToken]?.map { $0 as? SerializedSearchTokenModel }
            XCTAssertEqual(tokens?.map { $0?.getTitle() }, ["Alpha", nil, nil, "Deep", nil])
            XCTAssertEqual(tokens?.first??.getIcon(), "a.circle")
            XCTAssertEqual(tokens?.first??.getIconColorHex(), "#FF0000")
            XCTAssertEqual(tokens?[3]?.getGallery(), "gss")
            XCTAssertEqual(tokens?[3]?.getTool(), "tool0")

            // Media order: s0img (in gss, under ga), then b0, b1, bvid (gb): N = 4.
            let ranges = result[.completionRange]?.map { $0 as? SerializedGalleryCompletionModel }
            XCTAssertEqual(ranges?.map { $0?.getName() }, ["ga", "gb", "gs", "gss", "gss2"])
            XCTAssertEqual(ranges?.map { $0?.getCompletionMin() }, [0.25, 0.5, 0.25, 0.25, nil])
            XCTAssertEqual(ranges?.map { $0?.getCompletionMax() }, [0.25, 1.0, 0.25, 0.25, nil])
        }
    }


    func testReadAllGalleriesForToolWithDefaultOptions() throws {
        try self.withWorld { db in
            let result = try CRUD.readAllGalleriesForTool(for: db, tool: "tool1", tab: "t0", map: "m0", game: "g0")
            XCTAssertEqual(Self.names(result[.galleries]), ["solo"])
            XCTAssertEqual(result[.master]?.count, 0)
            XCTAssertEqual(result[.searchToken]?.count, 0)
            XCTAssertEqual(result[.completionRange]?.count, 0)

            try Self.dropParentView(db)
            XCTAssertEqual(try CRUD.readAllGalleriesForTool(for: db, tool: "empty", tab: "t0", map: "m0", game: "g0")[.galleries]?.count, 0)
        }
    }


    func testCompletionRangeOptionWhenRangesAreMissingOrUnreadable() throws {
        try self.withWorld { db in
            // A cycle of master links has no root: its galleries get no range.
            let cycle = try CRUD.readAllGalleriesForTool(
                for: db, tool: "cyc", tab: "t0", map: "m0", game: "g0", options: [.galleries, .completionRange]
            )
            XCTAssertEqual(Self.names(cycle[.galleries]), ["cx", "cy"])
            XCTAssertEqual(cycle[.completionRange]?.count, 0)

            let cycleSubgalleries = try CRUD.readFirstLevelOfSubgalleriesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "cyc", gallery: "cx", options: [.completionRange]
            )
            XCTAssertEqual(Self.names(cycleSubgalleries[.galleries]), ["cy"])
            XCTAssertEqual(cycleSubgalleries[.completionRange]?.count, 0)

            // A temporary view that shadows VISUAL_MEDIA makes `readGalleryCompletionRanges` throw; both readers swallow
            // the error (`try?`) and leave the ranges out.
            try Self.dropParentView(db)
            try db.run("CREATE TEMP VIEW VISUAL_MEDIA AS SELECT 1 AS unrelated")
            XCTAssertThrowsError(try CRUD.readGalleryCompletionRanges(for: db, tool: "tool0", tab: "t0", map: "m0", game: "g0"))

            let allGalleries = try CRUD.readAllGalleriesForTool(
                for: db, tool: "tool0", tab: "t0", map: "m0", game: "g0", options: [.galleries, .completionRange]
            )
            XCTAssertEqual(allGalleries[.galleries]?.count, 5)
            XCTAssertEqual(allGalleries[.completionRange]?.count, 0)

            let subgalleries = try CRUD.readFirstLevelOfSubgalleriesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gs", options: [.completionRange]
            )
            XCTAssertEqual(Self.names(subgalleries[.galleries]), ["gss", "gss2"])
            XCTAssertEqual(subgalleries[.completionRange]?.count, 0)
            try db.run("DROP VIEW temp.VISUAL_MEDIA")
        }
    }


    func testSearchToken() throws {
        try self.withWorld { db in
            let token = try XCTUnwrap(try CRUD.readSearchToken(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gss"))
            XCTAssertEqual(token.getTitle(), "Deep")
            XCTAssertEqual(token.getTab(), "t0")
            XCTAssertEqual(token.getMap(), "m0")
            XCTAssertEqual(token.getGame(), "g0")
            XCTAssertNil(try CRUD.readSearchToken(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
        }
    }


    func testFirstLevelOfGalleriesForTool() throws {
        try self.withWorld { db in
            let all: Set<ReadGalleryOption> = [
                .galleries, .searchToken, .master, .imagesCount, .subgalleriesCount, .nestingLevel, .maxDepth, .completionRange,
            ]
            let result = try CRUD.readFirstLevelOfGalleriesForTool(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", options: all
            )
            XCTAssertEqual(Self.names(result[.galleries]), ["ga", "gb"])
            XCTAssertEqual(result[.searchToken]?.compactMap { ($0 as? SerializedSearchTokenModel)?.getTitle() }, ["Alpha"])
            XCTAssertEqual(result[.master]?.count, 2)
            XCTAssertTrue(result[.master]?.allSatisfy { $0 == nil } ?? false)
            XCTAssertEqual(result[.imagesCount]?.compactMap { $0 as? Int }, [0, 3])
            XCTAssertEqual(result[.subgalleriesCount]?.compactMap { $0 as? Int }, [1, 0])
            XCTAssertEqual(result[.nestingLevel]?.compactMap { $0 as? Int }, [0, 0])
            XCTAssertEqual(result[.maxDepth]?.compactMap { $0 as? Int }, [3])
            XCTAssertNil(result[.completionRange], "completionRange is not supported by this reader")

            let defaults = try CRUD.readFirstLevelOfGalleriesForTool(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool1")
            XCTAssertEqual(Set(defaults.keys), [.galleries, .searchToken])
            XCTAssertEqual(Self.names(defaults[.galleries]), ["solo"])
            XCTAssertEqual(defaults[.searchToken]?.count, 0)

            let none = try CRUD.readFirstLevelOfGalleriesForTool(for: db, game: "g0", map: "m0", tab: "t0", tool: "empty", options: [])
            XCTAssertEqual(Set(none.keys), [.galleries])
            XCTAssertEqual(none[.galleries]?.count, 0)
        }
    }


    func testFirstLevelOfSubgalleriesForGallery() throws {
        try self.withWorld { db in
            let options: Set<ReadGalleryOption> = [
                .galleries, .searchToken, .master, .imagesCount, .subgalleriesCount, .nestingLevel, .completionRange,
            ]
            let ofGs = try CRUD.readFirstLevelOfSubgalleriesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gs", options: options
            )
            XCTAssertEqual(Self.names(ofGs[.galleries]), ["gss", "gss2"])
            XCTAssertEqual(ofGs[.searchToken]?.compactMap { ($0 as? SerializedSearchTokenModel)?.getTitle() }, ["Deep"])
            XCTAssertEqual(Self.names(ofGs[.master]), ["gs", "gs"])
            XCTAssertEqual(ofGs[.imagesCount]?.compactMap { $0 as? Int }, [1, 0])
            XCTAssertEqual(ofGs[.subgalleriesCount]?.compactMap { $0 as? Int }, [0, 0])
            XCTAssertEqual(ofGs[.nestingLevel]?.compactMap { $0 as? Int }, [2, 2])
            let ranges = ofGs[.completionRange]?.compactMap { $0 as? SerializedGalleryCompletionModel }
            XCTAssertEqual(ranges?.map { $0.getName() }, ["gss", "gss2"])
            XCTAssertEqual(ranges?.map { $0.getDepth() }, [2, 2])

            let defaults = try CRUD.readFirstLevelOfSubgalleriesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "ga"
            )
            XCTAssertEqual(Set(defaults.keys), [.galleries, .searchToken])
            XCTAssertEqual(Self.names(defaults[.galleries]), ["gs"])
            XCTAssertEqual(defaults[.searchToken]?.count, 0)

            let leaf = try CRUD.readFirstLevelOfSubgalleriesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", options: []
            )
            XCTAssertEqual(Set(leaf.keys), [.galleries])
            XCTAssertEqual(leaf[.galleries]?.count, 0)
        }
    }


    /// ga's only subgallery is gs, which has two subgalleries of depth 1: its subgallery count is 2 and its max depth 1.
    func testFirstLevelOfSubgalleriesStoresCountAndMaxDepthSeparately() throws {
        try self.withWorld { db in
            let ofGa = try CRUD.readFirstLevelOfSubgalleriesForGallery(
                for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "ga", options: [.subgalleriesCount, .maxDepth]
            )
            XCTAssertEqual(Self.names(ofGa[.galleries]), ["gs"])
            XCTAssertEqual(try CRUD.countSubgalleriesForGallery(for: db, master: "gs", game: "g0", map: "m0", tab: "t0", tool: "tool0"), 2)
            XCTAssertEqual(try CRUD.readMaxDepthOfSubgalleryRootedInGallery(for: db, master: "gs", game: "g0", map: "m0", tab: "t0", tool: "tool0"), 1)

            XCTAssertEqual(ofGa[.subgalleriesCount]?.compactMap { $0 as? Int }, [2])
            XCTAssertEqual(ofGa[.maxDepth]?.compactMap { $0 as? Int }, [1])
        }
    }


    func testGalleryDepthReaders() throws {
        try self.withWorld { db in
            func nesting(_ gallery: String, tool: String = "tool0") throws -> Int? {
                try CRUD.readGalleryNestingDepth(for: db, game: "g0", map: "m0", tab: "t0", tool: tool, gallery: gallery)
            }
            XCTAssertEqual(try nesting("ga"), 0)
            XCTAssertEqual(try nesting("gs"), 1)
            XCTAssertEqual(try nesting("gss2"), 2)
            XCTAssertNil(try nesting("nope"))
            XCTAssertNil(try nesting("ga", tool: "tool1"))

            func maxDepthOfTool(_ tool: String) throws -> Int? {
                try CRUD.readMaxDepthOfGalleryForTool(for: db, game: "g0", map: "m0", tab: "t0", tool: tool)
            }
            XCTAssertEqual(try maxDepthOfTool("tool0"), 3)
            XCTAssertEqual(try maxDepthOfTool("tool1"), 0, "A tool's only gallery is at depth 0")
            XCTAssertNil(try maxDepthOfTool("empty"))

            func maxDepthRootedIn(_ gallery: String) throws -> Int? {
                try CRUD.readMaxDepthOfSubgalleryRootedInGallery(for: db, master: gallery, game: "g0", map: "m0", tab: "t0", tool: "tool0")
            }
            XCTAssertEqual(try maxDepthRootedIn("ga"), 2)
            XCTAssertEqual(try maxDepthRootedIn("gb"), 0)
            XCTAssertNil(try maxDepthRootedIn("nope"))
        }
    }


    func testSubgalleryTreeAndGalleryPosition() throws {
        try self.withWorld { db in
            let tree = try CRUD.readSubgalleryTree(for: db, master: "GA", game: "g0", map: "m0", tab: "t0", tool: "tool0")
            XCTAssertEqual(Set(tree.map { $0.getName() }), ["ga", "gs", "gss", "gss2"])
            let root = try XCTUnwrap(tree.first { $0.getName() == "ga" })
            XCTAssertEqual(root.getAssetsImageName(), "ga.png")
            XCTAssertEqual(root.getPosition(), 0)
            XCTAssertEqual(root.getTool(), "tool0")
            XCTAssertEqual(root.getTab(), "t0")
            XCTAssertEqual(root.getMap(), "m0")
            XCTAssertEqual(root.getGame(), "g0")
            XCTAssertEqual(try CRUD.readSubgalleryTree(for: db, master: "gb", game: "g0", map: "m0", tab: "t0", tool: "tool0").map { $0.getName() }, ["gb"])
            XCTAssertEqual(try CRUD.readSubgalleryTree(for: db, master: "nope", game: "g0", map: "m0", tab: "t0", tool: "tool0").count, 0)

            XCTAssertEqual(try CRUD.readGalleryPosition(for: db, gallery: "GSS2", game: "g0", map: "m0", tab: "t0", tool: "tool0"), 4)
            XCTAssertNil(try CRUD.readGalleryPosition(for: db, gallery: "gss2", game: "g0", map: "m0", tab: "t0", tool: "tool1"))
        }
    }


    /// The select names `name`, `game`, ... unqualified, and both GALLERY and HAS_SUBGALLERY have those columns.
    func testMasterForGallery() throws {
        try self.withWorld { db in
            XCTAssertNil(try CRUD.readMasterForGallery(for: db, gallery: "ga", game: "g0", map: "m0", tab: "t0", tool: "tool0"))

            let master = try XCTUnwrap(
                CRUD.readMasterForGallery(for: db, gallery: "GSS", game: "G0", map: "M0", tab: "T0", tool: "TOOL0")
            )
            XCTAssertEqual(master.getName(), "gs")
            XCTAssertEqual(master.getTool(), "tool0")

            // The slave's full key matters: no gallery "gss" in another tool.
            XCTAssertNil(try CRUD.readMasterForGallery(for: db, gallery: "gss", game: "g0", map: "m0", tab: "t0", tool: "cyc"))
        }
    }


    func testReadMapMasterReturnsTheMasterMap() throws {
        try self.withWorld { db in
            XCTAssertEqual(try CRUD.readMapMaster(for: db, map: "SUB", game: "G0")?.getName(), "m0")
            XCTAssertEqual(try CRUD.readMapMaster(for: db, map: "subsub", game: "g0")?.getName(), "sub")
            XCTAssertNil(try CRUD.readMapMaster(for: db, map: "m0", game: "g0"))
        }
    }


    /// `readMapMaster` (on a submap), `readTabForTool` and `toolExistsInDifferentTab` (on an existing tool) can't be called:
    /// they decode a HAS_SUBMAP row as a MAP and a TOOL row as a TAB with `Row`'s subscript, which is `try! get(...)`, and the
    /// columns they read are missing, so the process traps. This pins the missing columns without trapping.
    func testRowsDecodedAsAnotherModelLackItsColumns() throws {
        try self.withWorld { db in
            let submapRow = try XCTUnwrap(
                try db.pluck(DBMS.hasSubmap.table.filter(DBMS.hasSubmap.slaveColumn == "sub" && DBMS.hasSubmap.foreignKeys.gameColumn == "g0"))
            )
            XCTAssertThrowsError(try submapRow.get(DBMS.map.nameColumn), "readMapMaster: SerializedMapModel(HAS_SUBMAP row) traps")
            XCTAssertThrowsError(try submapRow.get(DBMS.map.positionColumn))

            let toolRow = try XCTUnwrap(try db.pluck(DBMS.tool.table.filter(DBMS.tool.nameColumn == "tool0")))
            XCTAssertThrowsError(
                try toolRow.get(DBMS.tab.ratingColumn),
                "readTabForTool / toolExistsInDifferentTab: SerializedTabModel(TOOL row) traps"
            )

            // The tool does exist, in tab t0, so for tab t1 `toolExistsInDifferentTab` would have to answer true.
            XCTAssertTrue(try CRUD.toolExists(for: db, tool: "tool0", tab: "t0", map: "m0", game: "g0"))
        }
    }


    // MARK: - COUNT

    func testCounts() throws {
        try self.withWorld { db in
            XCTAssertEqual(try CRUD.countStudios(for: db), 2)
            XCTAssertEqual(try CRUD.countGamesForStudio(for: db, studio: "nope"), 0)
            XCTAssertEqual(try CRUD.countGamesForStudio(for: db, studio: "s1"), 1)

            XCTAssertEqual(try CRUD.countMapsForGame(for: db, game: "g0"), 4)
            XCTAssertEqual(try CRUD.countMapsForGame(for: db, game: "g2"), 0)
            XCTAssertEqual(try CRUD.countSubmapsForMap(for: db, map: "m0", game: "g0"), 1)
            XCTAssertEqual(try CRUD.countSubmapsForMap(for: db, map: "subsub", game: "g0"), 0)
            XCTAssertEqual(try CRUD.countToolsForMap(for: db, map: "m0", game: "g0"), 4)
            XCTAssertEqual(try CRUD.countToolsForMap(for: db, map: "m1", game: "g0"), 0)
            XCTAssertEqual(try CRUD.countTabsForMap(for: db, map: "m0", game: "g0"), 2)
            XCTAssertEqual(try CRUD.countTabsForMap(for: db, map: "m0", game: "g1"), 0)
            XCTAssertEqual(try CRUD.countToolsForTab(for: db, game: "g0", map: "m0", tab: "t0"), 4)
            XCTAssertEqual(try CRUD.countToolsForTab(for: db, game: "g0", map: "m0", tab: "t1"), 0)

            XCTAssertEqual(try CRUD.countGalleriesForTool(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0"), 5)
            XCTAssertEqual(try CRUD.countGalleriesForTool(for: db, game: "g0", map: "m0", tab: "t0", tool: "empty"), 0)
            XCTAssertEqual(try CRUD.countSubgalleriesForTool(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0"), 3)
            XCTAssertEqual(try CRUD.countSubgalleriesForTool(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool1"), 0)
            XCTAssertEqual(try CRUD.countSubgalleriesForGallery(for: db, master: "ga", game: "g0", map: "m0", tab: "t0", tool: "tool0"), 1)
            XCTAssertEqual(try CRUD.countSubgalleriesForGallery(for: db, master: "gb", game: "g0", map: "m0", tab: "t0", tool: "tool0"), 0)

            func images(_ gallery: String, includeVariants: Bool) throws -> Int {
                try CRUD.countImagesForGallery(
                    includeVariants: includeVariants, for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: gallery
                )
            }
            XCTAssertEqual(try images("gb", includeVariants: true), 6)
            XCTAssertEqual(try images("gb", includeVariants: false), 3)
            XCTAssertEqual(try images("gss", includeVariants: false), 1)
            XCTAssertEqual(try images("ga", includeVariants: false), 0)

            typealias PerImageCount = (Connection, String, String, String, String, String, String) throws -> Int
            func perImage(_ count: PerImageCount, _ image: String) throws -> Int {
                try count(db, "g0", "m0", "t0", "tool0", "gb", image)
            }
            let variants: PerImageCount = { try CRUD.countVariantsForImage(for: $0, game: $1, map: $2, tab: $3, tool: $4, gallery: $5, image: $6) }
            let outlines: PerImageCount = { try CRUD.countOutlinesForImage(for: $0, game: $1, map: $2, tab: $3, tool: $4, gallery: $5, image: $6) }
            let circles: PerImageCount = { try CRUD.countBoundingCirclesForImage(for: $0, game: $1, map: $2, tab: $3, tool: $4, gallery: $5, image: $6) }
            let labels: PerImageCount = { try CRUD.countLabelsForImage(for: $0, game: $1, map: $2, tab: $3, tool: $4, gallery: $5, image: $6) }
            let overlays: PerImageCount = { try CRUD.countOverlaysForImage(for: $0, game: $1, map: $2, tab: $3, tool: $4, gallery: $5, image: $6) }

            XCTAssertEqual(try perImage(variants, "b0"), 2)
            XCTAssertEqual(try perImage(variants, "bvid"), 1)
            XCTAssertEqual(try perImage(variants, "b1"), 0)
            XCTAssertEqual(try perImage(outlines, "b0"), 1)
            XCTAssertEqual(try perImage(outlines, "b0v"), 1)
            XCTAssertEqual(try perImage(outlines, "b1"), 0)
            XCTAssertEqual(try perImage(circles, "b0"), 1)
            XCTAssertEqual(try perImage(circles, "b0v"), 0)
            XCTAssertEqual(try perImage(labels, "b0"), 2)
            XCTAssertEqual(try perImage(labels, "b1"), 0)
            XCTAssertEqual(try perImage(overlays, "b0"), 4)
            XCTAssertEqual(try perImage(overlays, "b0v"), 1)
            XCTAssertEqual(try perImage(overlays, "b1"), 0)
        }
    }


    func testCountOverlaysInsideATransaction() throws {
        try self.withWorld { _ in
            var total = -1
            try TemporaryDBMSProvider.transaction { db in
                total = try CRUD.countOverlaysForImage(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", image: "b0")
                return .rollback
            }
            XCTAssertEqual(total, 4)
        }
    }


    /// GAME(name, position, studio): there are 3 games, two of them by s0.
    func testCountGames() throws {
        try self.withWorld { db in
            XCTAssertEqual(try Self.int("SELECT COUNT(*) FROM GAME", in: db), 3)
            XCTAssertEqual(try CRUD.countGames(for: db), 3)
            XCTAssertEqual(try CRUD.countGamesForStudio(for: db, studio: "S0"), 2)
            XCTAssertEqual(try CRUD.countGamesForStudio(for: db, studio: "missing"), 0)
        }
    }


    func testCountsOnTheDumpMatchRawSQL() throws {
        try self.withDump { db in
            XCTAssertEqual(try CRUD.countStudios(for: db), try Self.int("SELECT COUNT(*) FROM STUDIO", in: db))

            let galleries = try db.prepare("SELECT name, tool, tab, map, game FROM GALLERY ORDER BY RANDOM() LIMIT 40").map {
                ($0[0] as! String, $0[1] as! String, $0[2] as! String, $0[3] as! String, $0[4] as! String)
            }
            XCTAssertEqual(galleries.count, 40)

            for (gallery, tool, tab, map, game) in galleries {
                let all = try Self.int(
                    "SELECT COUNT(*) FROM VISUAL_MEDIA WHERE gallery = ? AND tool = ? AND tab = ? AND map = ? AND game = ?",
                    gallery, tool, tab, map, game, in: db
                )
                let variants = try Self.int(
                    "SELECT COUNT(*) FROM IMAGE_VARIANT WHERE gallery = ? AND tool = ? AND tab = ? AND map = ? AND game = ?",
                    gallery, tool, tab, map, game, in: db
                )
                XCTAssertEqual(try CRUD.countImagesForGallery(includeVariants: true, for: db, game: game, map: map, tab: tab, tool: tool, gallery: gallery), all)
                XCTAssertEqual(try CRUD.countImagesForGallery(includeVariants: false, for: db, game: game, map: map, tab: tab, tool: tool, gallery: gallery), all - variants)
                XCTAssertTrue(try CRUD.galleryExists(for: db, gallery: gallery, game: game, map: map, tab: tab, tool: tool))
                XCTAssertEqual(
                    try CRUD.countSubgalleriesForGallery(for: db, master: gallery, game: game, map: map, tab: tab, tool: tool),
                    try Self.int(
                        "SELECT COUNT(*) FROM HAS_SUBGALLERY WHERE master = ? AND tool = ? AND tab = ? AND map = ? AND game = ?",
                        gallery, tool, tab, map, game, in: db
                    )
                )
            }
        }
    }


    // MARK: - EXISTS

    func testExists() throws {
        try self.withWorld { db in
            XCTAssertTrue(try CRUD.galleryExists(for: db, gallery: "gss", game: "g0", map: "m0", tab: "t0", tool: "tool0"))
            XCTAssertFalse(try CRUD.galleryExists(for: db, gallery: "gss", game: "g0", map: "m0", tab: "t0", tool: "tool1"))

            XCTAssertTrue(try CRUD.galleryMasterExists(for: db, gallery: "gs", game: "g0", map: "m0", tab: "t0", tool: "tool0"))
            XCTAssertFalse(try CRUD.galleryMasterExists(for: db, gallery: "ga", game: "g0", map: "m0", tab: "t0", tool: "tool0"))

            XCTAssertTrue(try CRUD.subgalleryRelationshipExists(for: db, master: "gs", slave: "gss2", game: "g0", map: "m0", tab: "t0", tool: "tool0"))
            XCTAssertFalse(try CRUD.subgalleryRelationshipExists(for: db, master: "ga", slave: "gss2", game: "g0", map: "m0", tab: "t0", tool: "tool0"))

            XCTAssertTrue(try CRUD.submapRelationshipExists(for: db, master: "sub", slave: "subsub", game: "g0"))
            XCTAssertFalse(try CRUD.submapRelationshipExists(for: db, master: "m0", slave: "subsub", game: "g0"))

            XCTAssertTrue(try CRUD.gallerySearchTokenExists(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "ga"))
            XCTAssertFalse(try CRUD.gallerySearchTokenExists(for: db, game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))

            XCTAssertTrue(try CRUD.imageExists(for: db, image: "b0", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
            XCTAssertFalse(try CRUD.imageExists(for: db, image: "bvid", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
            XCTAssertTrue(try CRUD.videoExists(for: db, image: "bvid", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
            XCTAssertFalse(try CRUD.videoExists(for: db, image: "b0", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
            XCTAssertTrue(try CRUD.mediaExists(for: db, image: "b0", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
            XCTAssertTrue(try CRUD.mediaExists(for: db, image: "bvid", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
            XCTAssertFalse(try CRUD.mediaExists(for: db, image: "b0", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gss"))

            XCTAssertTrue(try CRUD.imageVariantRelationshipExists(for: db, master: "b0", slave: "b0v2", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))
            XCTAssertFalse(try CRUD.imageVariantRelationshipExists(for: db, master: "b1", slave: "b0v2", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb"))

            XCTAssertTrue(try CRUD.labelExists(for: db, label: "L2", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", image: "b0"))
            XCTAssertFalse(try CRUD.labelExists(for: db, label: "L3", game: "g0", map: "m0", tab: "t0", tool: "tool0", gallery: "gb", image: "b0"))

            XCTAssertTrue(try CRUD.toolExists(for: db, tool: "cyc", tab: "t0", map: "m0", game: "g0"))
            XCTAssertFalse(try CRUD.toolExists(for: db, tool: "cyc", tab: "t1", map: "m0", game: "g0"))

            // Only the "no" answer: when the tool is in another tab, the TOOL row is decoded as a TAB row and traps.
            XCTAssertFalse(try CRUD.toolExistsInDifferentTab(for: db, tool: "tool0", tab: "t0", map: "m0", game: "g0"))
            XCTAssertFalse(try CRUD.toolExistsInDifferentTab(for: db, tool: "nope", tab: "t1", map: "m0", game: "g0"))

            XCTAssertTrue(try CRUD.tabExists(for: db, tab: "t1", map: "m0", game: "g0"))
            XCTAssertFalse(try CRUD.tabExists(for: db, tab: "t1", map: "m1", game: "g0"))

            XCTAssertTrue(try CRUD.mapExists(for: db, map: "subsub", game: "g0"))
            XCTAssertFalse(try CRUD.mapExists(for: db, map: "subsub", game: "g1"))

            XCTAssertTrue(try CRUD.gameExists(for: db, game: "g2"))
            XCTAssertFalse(try CRUD.gameExists(for: db, game: "g3"))

            XCTAssertTrue(try CRUD.studioExists(for: db, studio: "s1"))
            XCTAssertFalse(try CRUD.studioExists(for: db, studio: "s2"))
        }
    }


    // MARK: - RANDOM

    private static let randomRuns = 80

    func testRandomGameAndMap() throws {
        try self.withWorld { db in
            var games = Set<String>()
            var maps = Set<String>()
            for _ in 0..<Self.randomRuns {
                let game = try CRUD.randomGame(for: db)
                XCTAssertTrue(["g0", "g1", "g2"].contains(game.getName()))
                games.insert(game.getName())

                let map = try CRUD.randomMap(for: db)
                XCTAssertEqual(map.getGame(), "g0", "the only game with maps")
                maps.insert(map.getName())

                let inGame = try CRUD.randomMap(for: db, game: "g0")
                XCTAssertTrue(["m0", "m1", "sub", "subsub"].contains(inGame.getName()))
            }
            // Game positions are per studio (g0 and g2 of s0, g1 of s1), but every game can come out.
            XCTAssertEqual(games, ["g0", "g1", "g2"])
            XCTAssertTrue(maps.isSubset(of: ["m0", "m1", "sub", "subsub"]))
            XCTAssertGreaterThan(maps.count, 1)
        }
    }


    func testRandomTabAndTool() throws {
        try self.withWorld { db in
            var tabs = Set<String>()
            for _ in 0..<Self.randomRuns {
                let tab = try CRUD.randomTab(for: db)
                XCTAssertTrue(
                    try CRUD.tabExists(for: db, tab: tab.getName(), map: tab.getMap(), game: tab.getGame()),
                    "\(tab.getGame())/\(tab.getMap())/\(tab.getName())"
                )
                tabs.insert("\(tab.getMap())/\(tab.getName())")

                let inMap = try CRUD.randomTab(for: db, map: "m0", game: "g0")
                XCTAssertEqual(inMap.getMap(), "m0")
                XCTAssertTrue(["t0", "t1"].contains(inMap.getName()))

                let tool = try CRUD.randomTool(for: db)
                XCTAssertEqual("\(tool.getMap())/\(tool.getTab())", "m0/t0", "the only tab with tools")
                XCTAssertTrue(["tool0", "tool1", "cyc", "empty"].contains(tool.getName()))

                let inTab = try CRUD.randomTool(for: db, tab: "t0", map: "m0", game: "g0")
                XCTAssertTrue(["tool0", "tool1", "cyc", "empty"].contains(inTab.getName()))
            }
            XCTAssertGreaterThan(tabs.count, 1)
        }
    }


    func testRandomGalleryAndImage() throws {
        try self.withWorld { db in
            var galleries = Set<String>()
            var images = Set<String>()
            for _ in 0..<Self.randomRuns {
                let gallery = try CRUD.randomGallery(for: db)
                XCTAssertNotEqual(gallery.getTool(), "empty")
                XCTAssertTrue(
                    try CRUD.galleryExists(
                        for: db, gallery: gallery.getName(), game: gallery.getGame(), map: gallery.getMap(),
                        tab: gallery.getTab(), tool: gallery.getTool()
                    )
                )
                galleries.insert("\(gallery.getTool())/\(gallery.getName())")

                let inTool = try CRUD.randomGallery(for: db, tool: "tool0", tab: "t0", map: "m0", game: "g0")
                XCTAssertTrue(["ga", "gb", "gs", "gss", "gss2"].contains(inTool.getName()))

                // Only gb and gss have medias; the first-level images are picked, never a variant or a video.
                let image = try CRUD.randomImage(for: db)
                XCTAssertTrue(["gb/b0", "gb/b1", "gss/s0img"].contains("\(image.getGallery())/\(image.getName())"))
                images.insert(image.getName())

                let inGallery = try CRUD.randomImage(for: db, gallery: "GB", tool: "tool0", tab: "t0", map: "m0", game: "g0")
                XCTAssertTrue(["b0", "b1"].contains(inGallery.getName()))
            }
            XCTAssertGreaterThan(galleries.count, 1)
            XCTAssertGreaterThan(images.count, 1)
        }
    }


    // MARK: - SerializedGalleryCompletionModel

    func testGalleryCompletionModel() {
        let model = SerializedGalleryCompletionModel(name: "a", depth: 1, completionMin: 0.25, completionMax: 0.5)
        XCTAssertEqual(model.getName(), "a")
        XCTAssertEqual(model.getDepth(), 1)
        XCTAssertEqual(model.getCompletionMin(), 0.25)
        XCTAssertEqual(model.getCompletionMax(), 0.5)

        XCTAssertEqual(model, SerializedGalleryCompletionModel(name: "a", depth: 1, completionMin: 0.25, completionMax: 0.5))
        XCTAssertNotEqual(model, SerializedGalleryCompletionModel(name: "b", depth: 1, completionMin: 0.25, completionMax: 0.5))
        XCTAssertNotEqual(model, SerializedGalleryCompletionModel(name: "a", depth: 2, completionMin: 0.25, completionMax: 0.5))
        XCTAssertNotEqual(model, SerializedGalleryCompletionModel(name: "a", depth: 1, completionMin: nil, completionMax: 0.5))
        XCTAssertNotEqual(model, SerializedGalleryCompletionModel(name: "a", depth: 1, completionMin: 0.25, completionMax: nil))

        let empty = SerializedGalleryCompletionModel(name: "c", depth: 0, completionMin: nil, completionMax: nil)
        XCTAssertNil(empty.getCompletionMin())
        XCTAssertNil(empty.getCompletionMax())

        // The hash is the name's: equal models collapse in a set, and a model with the same name but another range does not.
        let set: Set<SerializedGalleryCompletionModel> = [
            model, SerializedGalleryCompletionModel(name: "a", depth: 1, completionMin: 0.25, completionMax: 0.5), empty,
            SerializedGalleryCompletionModel(name: "a", depth: 3, completionMin: nil, completionMax: nil),
        ]
        XCTAssertEqual(set.count, 3)
        XCTAssertEqual(model.hashValue, SerializedGalleryCompletionModel(name: "a", depth: 9, completionMin: nil, completionMax: nil).hashValue)
    }
}
