import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel
@testable import ZTronSQLiteUtilities

/// Coverage of the READ models (`Serialized*Model`, their drafts and sets, `AnySerializedVisualMediaModel`), of the small
/// extensions (`String`, `Array`, `Connection`), and of the infrastructure (`DBMS`, `DBMSService`, `DBConnectionCache`,
/// `SchemaMigrator`).
///
/// Every test that needs a database gets its own through `TemporaryDBMSProvider`, filled with one small, hand-built
/// fixture (see `withFixture(_:)`).
final class ModelsInfraCoverageTests: XCTestCase {

    // MARK: - Fixture

    /// A fresh database with one row in every table:
    ///
    /// - `studio` > `game` > `map` > `tab` > `tool` > `gallery`, with the search token `token`;
    /// - in `gallery`: the images `image` (search label `label`) and `variant` (no search label), and the video `video`;
    /// - `variant` is the `night` variant of `image`; `image` has one outline, one bounding circle and one label.
    private static func withFixture(_ body: (_ dbConnection: Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: #function)

            try CRUD.insertIntoStudio(for: db, name: "studio", position: 0)
            try CRUD.insertIntoGame(for: db, name: "game", position: 0, studio: "studio")
            try CRUD.insertIntoMap(for: db, name: "map", position: 1, game: "game")
            try CRUD.insertIntoTab(for: db, name: "tab", position: 2, rating: 3, game: "game", map: "map")
            try CRUD.insertIntoTool(
                for: db, name: "tool", position: 3, assetsImageName: "tool.icon", isSolver: true,
                game: "game", map: "map", tab: "tab"
            )
            try CRUD.insertIntoGallery(
                for: db, name: "gallery", position: 4, assetsImageName: "gallery.icon",
                game: "game", map: "map", tab: "tab", tool: "tool"
            )
            try CRUD.insertIntoGallerySearchToken(
                for: db, title: "token", icon: "star", iconColorHex: "#ABCDEF",
                game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery"
            )
            try CRUD.insertIntoVisualMedia(
                for: db, type: .image, format: nil, name: "image", description: "an image", position: 0, searchLabel: "label",
                game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery"
            )
            try CRUD.insertIntoVisualMedia(
                for: db, type: .image, format: nil, name: "variant", description: "a variant", position: 1, searchLabel: nil,
                game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery"
            )
            try CRUD.insertIntoVisualMedia(
                for: db, type: .video, format: "mp4", name: "video", description: "a video", position: 2,
                searchLabel: "clip", game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery"
            )
            try CRUD.insertIntoImageVariant(
                for: db, master: "image", slave: "variant", variant: "night", bottomBarIcon: "moon",
                goBackBottomBarIcon: "sun", boundingFrame: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery"
            )
            try CRUD.insertIntoOutline(
                for: db, resourceName: "outline", colorHex: "#FF0000", isActive: true, opacity: 0.5,
                boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery", image: "image"
            )
            try CRUD.insertIntoBoundingCircle(
                for: db, colorHex: "#00FF00", isActive: false, opacity: 0.25, idleDiameter: 0.5,
                normalizedCenter: CGPoint(x: 0.5, y: 0.6),
                game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery", image: "image"
            )
            try CRUD.insertIntoLabel(
                for: db, label: "hello", isActive: true, icon: "info", assetsImageName: nil,
                textColorHex: "#FFFFFF", backgroundColorHex: "#000000", opacity: 1,
                maxAABB: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                game: "game", map: "map", tab: "tab", tool: "tool", gallery: "gallery", image: "image"
            )

            try body(db)
        }
    }

    /// The only row `query` returns.
    private static func onlyRow(_ db: Connection, _ query: QueryType, file: StaticString = #filePath, line: UInt = #line) throws -> Row {
        let rows = try db.readAll(query)
        XCTAssertEqual(rows.count, 1, file: file, line: line)
        return try XCTUnwrap(rows.first, file: file, line: line)
    }

    /// `base == same`, and `base != v` (both ways) for every `v` in `different`, which differ from `base` in one field each.
    private static func assertEquality<T: Hashable>(
        _ base: T, equals same: T, differsFrom different: [T],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(base == same, file: file, line: line)
        XCTAssertEqual(base.hashValue, same.hashValue, file: file, line: line)
        for (i, other) in different.enumerated() {
            XCTAssertFalse(base == other, "variant #\(i)", file: file, line: line)
            XCTAssertFalse(other == base, "variant #\(i)", file: file, line: line)
        }
    }


    // MARK: - Model factories

    private static func game(name: String = "game", position: Int = 0, studio: String = "studio") -> SerializedGameModel {
        SerializedGameModel(name: name, position: position, studio: studio)
    }

    private static func map(name: String = "map", position: Int = 1, game: String = "game") -> SerializedMapModel {
        SerializedMapModel(name: name, position: position, game: game)
    }

    private static func gallery(
        name: String = "gallery", position: Int = 4, assetsImageName: String? = "gallery.icon",
        tool: String = "tool", tab: String = "tab", map: String = "map", game: String = "game"
    ) -> SerializedGalleryModel {
        SerializedGalleryModel(
            name: name, position: position, assetsImageName: assetsImageName, tool: tool, tab: tab, map: map, game: game
        )
    }

    private static func token(
        title: String = "token", icon: String = "star", iconColorHex: String = "#ABCDEF", gallery: String = "gallery",
        tool: String = "tool", tab: String = "tab", map: String = "map", game: String = "game"
    ) -> SerializedSearchTokenModel {
        SerializedSearchTokenModel(
            title: title, icon: icon, iconColorHex: iconColorHex, gallery: gallery, tool: tool, tab: tab, map: map, game: game
        )
    }

    private static func tab(
        name: String = "tab", position: Int = 2, rating: Int = 3, map: String = "map", game: String = "game"
    ) -> SerializedTabModel {
        SerializedTabModel(name: name, position: position, rating: rating, map: map, game: game)
    }

    private static func tool(
        name: String = "tool", position: Int = 3, assetsImageName: String = "tool.icon", isSolver: Bool = true,
        tab: String = "tab", map: String = "map", game: String = "game"
    ) -> SerializedToolModel {
        SerializedToolModel(
            name: name, position: position, assetsImageName: assetsImageName, isSolver: isSolver, tab: tab, map: map, game: game
        )
    }

    private static func image(
        name: String = "image", description: String = "an image", position: Int = 0, searchLabel: String? = "label",
        gallery: String = "gallery", tool: String = "tool", tab: String = "tab", map: String = "map", game: String = "game"
    ) -> SerializedImageModel {
        SerializedImageModel(
            name: name, description: description, position: position, searchLabel: searchLabel,
            gallery: gallery, tool: tool, tab: tab, map: map, game: game
        )
    }

    private static func video(
        name: String = "video", extension ext: String = "mp4", description: String = "a video", position: Int = 2,
        searchLabel: String? = "clip", gallery: String = "gallery", tool: String = "tool", tab: String = "tab",
        map: String = "map", game: String = "game"
    ) -> SerializedVideoModel {
        SerializedVideoModel(
            name: name, extension: ext, description: description, position: position, searchLabel: searchLabel,
            gallery: gallery, tool: tool, tab: tab, map: map, game: game
        )
    }

    private static func variant(
        master: String = "image", slave: String = "variant", frame: CGRect? = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
        gallery: String = "gallery", tool: String = "tool", tab: String = "tab", map: String = "map", game: String = "game"
    ) throws -> SerializedImageVariantMetadataModel {
        try SerializedImageVariantMetadataModel(
            master: master, slave: slave, variant: "night", bottomBarIcon: "moon", goBackBottomBarIcon: "sun",
            boundingFrameOriginX: frame.map { Double($0.origin.x) },
            boundingFrameOriginY: frame.map { Double($0.origin.y) },
            boundingFrameWidth: frame.map { Double($0.size.width) },
            boundingFrameHeight: frame.map { Double($0.size.height) },
            gallery: gallery, tool: tool, tab: tab, map: map, game: game
        )
    }

    private static func outline(
        image: String = "image", gallery: String = "gallery", tool: String = "tool", tab: String = "tab",
        map: String = "map", game: String = "game"
    ) -> SerializedOutlineModel {
        SerializedOutlineModel(
            resourceName: "outline", colorHex: "#FF0000", isActive: true, opacity: 0.5,
            boundingBoxOriginXColumn: 0.1, boundingBoxOriginYColumn: 0.2, boundingBoxWidthColumn: 0.3, boundingBoxHeightColumn: 0.4,
            image: image, gallery: gallery, tool: tool, tab: tab, map: map, game: game
        )
    }

    private static func boundingCircle(
        idleDiameter: Double? = 0.5, center: CGPoint? = CGPoint(x: 0.5, y: 0.6),
        image: String = "image", gallery: String = "gallery", tool: String = "tool", tab: String = "tab",
        map: String = "map", game: String = "game"
    ) throws -> SerializedBoundingCircleModel {
        try SerializedBoundingCircleModel(
            colorHex: "#00FF00", isActive: false, opacity: 0.25, idleDiameter: idleDiameter,
            normalizedCenterX: center.map { Double($0.x) }, normalizedCenterY: center.map { Double($0.y) },
            image: image, gallery: gallery, tool: tool, tab: tab, map: map, game: game
        )
    }

    private static func label(
        maxAABB: CGRect? = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
        image: String = "image", gallery: String = "gallery", tool: String = "tool", tab: String = "tab",
        map: String = "map", game: String = "game"
    ) throws -> SerializedLabelModel {
        try SerializedLabelModel(
            label: "hello", isActive: true, icon: "info", assetsImageName: nil, textColorHex: "#FFFFFF",
            backgroundColorHex: "#000000", opacity: 1,
            maxAABBOriginX: maxAABB.map { Double($0.origin.x) }, maxAABBOriginY: maxAABB.map { Double($0.origin.y) },
            maxAABBWidth: maxAABB.map { Double($0.size.width) }, maxAABBHeight: maxAABB.map { Double($0.size.height) },
            image: image, gallery: gallery, tool: tool, tab: tab, map: map, game: game
        )
    }


    // MARK: - Models from rows

    func testModelsDecodeRowsWithAndWithoutNamespacedColumns() throws {
        try Self.withFixture { db in
            let game = DBMS.game, map = DBMS.map, tab = DBMS.tab, tool = DBMS.tool, gallery = DBMS.gallery
            let media = DBMS.visualMedia

            for namespaced in [false, true] {
                let gameRow = try Self.onlyRow(db, namespaced ? game.table.select(game.table[*]) : game.table)
                let gameModel = SerializedGameModel(gameRow, namespaceColumns: namespaced)
                XCTAssertTrue(gameModel == Self.game())

                let mapRow = try Self.onlyRow(db, namespaced ? map.table.select(map.table[*]) : map.table)
                XCTAssertTrue(SerializedMapModel(mapRow, namespaceColumns: namespaced) == Self.map())

                let tabRow = try Self.onlyRow(db, namespaced ? tab.table.select(tab.table[*]) : tab.table)
                XCTAssertTrue(SerializedTabModel(tabRow, namespaceColumns: namespaced) == Self.tab())

                let toolRow = try Self.onlyRow(db, namespaced ? tool.table.select(tool.table[*]) : tool.table)
                let toolModel = SerializedToolModel(toolRow, namespaceColumns: namespaced)
                XCTAssertTrue(toolModel == Self.tool())
                XCTAssertTrue(toolModel.isSolver())

                let galleryRow = try Self.onlyRow(db, namespaced ? gallery.table.select(gallery.table[*]) : gallery.table)
                XCTAssertTrue(SerializedGalleryModel(galleryRow, namespaceColumns: namespaced) == Self.gallery())

                let mediaTable = namespaced ? media.table.select(media.table[*]) : media.table
                let imageRow = try Self.onlyRow(db, mediaTable.filter(media.table[media.nameColumn] == "image"))
                let imageModel = SerializedImageModel(imageRow, namespaceColumns: namespaced)
                XCTAssertTrue(imageModel == Self.image())
                XCTAssertEqual(imageModel.getDescription(), "an image")
                XCTAssertEqual(imageModel.getSearchLabel(), "label")

                let videoRow = try Self.onlyRow(db, mediaTable.filter(media.table[media.nameColumn] == "video"))
                let videoModel = try SerializedVideoModel(videoRow, namespaceColumns: namespaced)
                XCTAssertTrue(videoModel == Self.video())
                XCTAssertEqual(videoModel.getExtension(), "mp4")
                XCTAssertEqual(videoModel.getSearchLabel(), "clip")
            }

            let tokenModel = SerializedSearchTokenModel(try Self.onlyRow(db, DBMS.gallerySearchToken.table))
            XCTAssertTrue(tokenModel == Self.token())

            let variantModel = try SerializedImageVariantMetadataModel(try Self.onlyRow(db, DBMS.imageVariant.table))
            XCTAssertTrue(try variantModel == Self.variant())
            XCTAssertEqual(variantModel.getBoundingFrame(), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
            XCTAssertEqual(variantModel.getGoBackBottomBarIcon(), "sun")

            let outlineModel = SerializedOutlineModel(try Self.onlyRow(db, DBMS.outline.table))
            XCTAssertTrue(outlineModel == Self.outline())
            XCTAssertEqual(outlineModel.getResourceName(), "outline")
            XCTAssertEqual(outlineModel.getBoundingBox(), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))

            let circleModel = try SerializedBoundingCircleModel(try Self.onlyRow(db, DBMS.boundingCircle.table))
            XCTAssertTrue(try circleModel == Self.boundingCircle())
            XCTAssertEqual(circleModel.getNormalizedCenter(), CGPoint(x: 0.5, y: 0.6))
            XCTAssertEqual(circleModel.getIdleDiameter(), 0.5)

            let labelModel = try SerializedLabelModel(try Self.onlyRow(db, DBMS.label.table))
            XCTAssertTrue(try labelModel == Self.label())
            XCTAssertEqual(labelModel.getMaxAABB(), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
            XCTAssertNil(labelModel.getAssetsImageName())
        }
    }


    // MARK: - Game

    func testGameModel() throws {
        let model = Self.game()
        XCTAssertEqual(model.getName(), "game")
        XCTAssertEqual(model.getPosition(), 0)
        XCTAssertEqual(model.getStudio(), "studio")
        XCTAssertEqual(model.toString(), "GAME(\n    name: game,\n    position: 0,\n    studio: studio\n)")

        Self.assertEquality(model, equals: Self.game(), differsFrom: [
            Self.game(name: "other"), Self.game(position: 9), Self.game(studio: "other"),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getName(), "game")
        XCTAssertEqual(draft.getStudio(), "studio")

        draft.withUpdatedPosition(0)
        XCTAssertFalse(draft.didPositionChange())

        draft.withUpdatedPosition(7)
        XCTAssertTrue(draft.didPositionChange())
        XCTAssertEqual(draft.getPosition(), 7)
        XCTAssertEqual(draft.getPreviousPosition(), 0)

        let copy = draft.getImmutableCopy()
        XCTAssertEqual(copy.getPosition(), 7)
        XCTAssertEqual(copy.getName(), "game")
        XCTAssertEqual(copy.getStudio(), "studio")
        XCTAssertEqual(model.getPosition(), 0)
    }


    // MARK: - Map

    func testMapModel() throws {
        let model = Self.map()
        XCTAssertEqual(model.getName(), "map")
        XCTAssertEqual(model.getPosition(), 1)
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertEqual(model.toString(), "MAP(\n    name: map,\n    position: 1,\n    game: game\n)")

        Self.assertEquality(model, equals: Self.map(), differsFrom: [
            Self.map(name: "other"), Self.map(game: "other"), Self.map(position: 9),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getName(), "map")

        draft.withUpdatedPosition(1)
        XCTAssertFalse(draft.didPositionChange())

        draft.withUpdatedPosition(5)
        XCTAssertTrue(draft.didPositionChange())
        XCTAssertEqual(draft.getPosition(), 5)
        XCTAssertEqual(draft.getPreviousPosition(), 1)

        let copy = draft.getImmutableCopy()
        XCTAssertTrue(copy == Self.map(position: 5))
    }


    // MARK: - Gallery

    func testGalleryModel() throws {
        let model = Self.gallery()
        XCTAssertEqual(model.getName(), "gallery")
        XCTAssertEqual(model.getPosition(), 4)
        XCTAssertEqual(model.getAssetsImageName(), "gallery.icon")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")

        Self.assertEquality(model, equals: Self.gallery(), differsFrom: [
            Self.gallery(name: "other"), Self.gallery(tool: "other"), Self.gallery(tab: "other"),
            Self.gallery(map: "other"), Self.gallery(game: "other"), Self.gallery(position: 9),
            Self.gallery(assetsImageName: nil),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getTool(), "tool")
        XCTAssertEqual(draft.getTab(), "tab")
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")

        // Unchanged values do not count as updates; names are compared lowercased.
        draft.withName("Gallery").withPosition(4).withAssetsImageName("gallery.icon")
        XCTAssertFalse(draft.didNameUpdate())
        XCTAssertFalse(draft.didPositionUpdate())
        XCTAssertFalse(draft.didAssetsImageNameUpdate())

        draft.withName("Renamed").withPosition(8).withAssetsImageName(nil)
        XCTAssertTrue(draft.didNameUpdate())
        XCTAssertTrue(draft.didPositionUpdate())
        XCTAssertTrue(draft.didAssetsImageNameUpdate())
        XCTAssertEqual(draft.getName(), "renamed")
        XCTAssertEqual(draft.getPreviousName(), "gallery")
        XCTAssertEqual(draft.getPosition(), 8)
        XCTAssertEqual(draft.getPreviousPosition(), 4)
        XCTAssertNil(draft.getAssetsImageName())
        XCTAssertEqual(draft.getPreviousAssetsImageName(), "gallery.icon")

        let copy = draft.getImmutableCopy()
        XCTAssertTrue(copy == Self.gallery(name: "renamed", position: 8, assetsImageName: nil))
        XCTAssertTrue(model == Self.gallery())
    }


    // MARK: - Search token

    func testSearchTokenModel() throws {
        let model = Self.token()
        XCTAssertEqual(model.getTitle(), "token")
        XCTAssertEqual(model.getIcon(), "star")
        XCTAssertEqual(model.getIconColorHex(), "#ABCDEF")
        XCTAssertEqual(model.getGallery(), "gallery")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")

        Self.assertEquality(model, equals: Self.token(), differsFrom: [
            Self.token(gallery: "other"), Self.token(tool: "other"), Self.token(tab: "other"), Self.token(map: "other"),
            Self.token(game: "other"), Self.token(title: "other"), Self.token(icon: "other"),
            Self.token(iconColorHex: "#000"),
        ])
    }


    // MARK: - Tab

    func testTabModel() throws {
        let model = Self.tab()
        XCTAssertEqual(model.getName(), "tab")
        XCTAssertEqual(model.getPosition(), 2)
        XCTAssertEqual(model.getRating(), 3)
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertEqual(model.toString(), "TAB(\n    name: tab,\n    position: 2,\n    rating: 3,\n    map: map,\n    game: game\n)")

        Self.assertEquality(model, equals: Self.tab(), differsFrom: [
            Self.tab(name: "other"), Self.tab(position: 9), Self.tab(rating: 0), Self.tab(map: "other"),
            Self.tab(game: "other"),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getGame(), "game")
        XCTAssertEqual(draft.getMap(), "map")

        draft.withUpdatedPosition(2).withName("TAB").withRating(3)
        XCTAssertFalse(draft.didPositionChange())
        XCTAssertFalse(draft.didNameChange())
        XCTAssertFalse(draft.didRatingChange())

        draft.withUpdatedPosition(6).withName("NEW TAB").withRating(1)
        XCTAssertTrue(draft.didPositionChange())
        XCTAssertTrue(draft.didNameChange())
        XCTAssertTrue(draft.didRatingChange())
        XCTAssertEqual(draft.getPosition(), 6)
        XCTAssertEqual(draft.getPreviousPosition(), 2)
        XCTAssertEqual(draft.getName(), "new tab")
        XCTAssertEqual(draft.getPreviousName(), "tab")
        XCTAssertEqual(draft.getRating(), 1)

        XCTAssertTrue(draft.getImmutableCopy() == Self.tab(name: "new tab", position: 6, rating: 1))
    }


    // MARK: - Tab with tools

    func testTabModelWithTools() throws {
        let tools = [Self.tool(), Self.tool(name: "second", position: 4)]
        let model = SerializedTabModelWithTools(tabModel: Self.tab(), tools: tools)

        XCTAssertEqual(model.getName(), "tab")
        XCTAssertEqual(model.getPosition(), 2)
        XCTAssertEqual(model.getRating(), 3)
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertEqual(model.getTools(), tools)
        XCTAssertEqual(
            model.toString(),
            "TAB(\n    name: tab,\n    position: 2,\n    map: map,\n    game: game,\n    tools: \(tools[0].toString())\n\n\(tools[1].toString())\n\n\n)"
        )

        func with(_ tab: SerializedTabModel) -> SerializedTabModelWithTools {
            SerializedTabModelWithTools(tabModel: tab, tools: [])
        }

        // `tools` takes no part in equality.
        Self.assertEquality(model, equals: with(Self.tab()), differsFrom: [
            with(Self.tab(name: "other")), with(Self.tab(position: 9)), with(Self.tab(rating: 0)),
            with(Self.tab(map: "other")), with(Self.tab(game: "other")),
        ])

        let draft = model.getMutableCopy()
        draft.withUpdatedPosition(2)
        XCTAssertFalse(draft.didPositionChange())

        draft.withUpdatedPosition(0)
        XCTAssertTrue(draft.didPositionChange())
        XCTAssertEqual(draft.getPosition(), 0)
        XCTAssertEqual(draft.getPreviousPosition(), 2)

        let copy = draft.getImmutableCopy()
        XCTAssertEqual(copy.getPosition(), 0)
        XCTAssertEqual(copy.getName(), "tab")
        XCTAssertEqual(copy.getRating(), 3)
        XCTAssertEqual(copy.getTools(), tools)
    }


    // MARK: - Tool

    func testToolModel() throws {
        let model = Self.tool()
        XCTAssertEqual(model.getName(), "tool")
        XCTAssertEqual(model.getPosition(), 3)
        XCTAssertEqual(model.getAssetsImageName(), "tool.icon")
        XCTAssertTrue(model.isSolver())
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertEqual(
            model.toString(),
            "TOOL(\n    name: tool,\n    position: 3,\n    assetsImageName: tool.icon,\n    isSolver: true,\n    tab: tab,\n    map: map,\n    game: game\n)"
        )

        Self.assertEquality(model, equals: Self.tool(), differsFrom: [
            Self.tool(name: "other"), Self.tool(position: 9), Self.tool(assetsImageName: "other"),
            Self.tool(map: "other"), Self.tool(tab: "other"), Self.tool(game: "other"),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")

        draft.withUpdatedPosition(3).withName("Tool").withAssetsImageName("tool.icon").withTab("Tab").withIsSolver(true)
        XCTAssertFalse(draft.didPositionChange())
        XCTAssertFalse(draft.didNameChange())
        XCTAssertFalse(draft.didAssetsImageNameChange())
        XCTAssertFalse(draft.didTabChange())
        XCTAssertFalse(draft.didIsSolverChange())

        draft.withUpdatedPosition(1).withName("New Tool").withAssetsImageName("new.icon").withTab("Other Tab").withIsSolver(false)
        XCTAssertTrue(draft.didPositionChange())
        XCTAssertTrue(draft.didNameChange())
        XCTAssertTrue(draft.didAssetsImageNameChange())
        XCTAssertTrue(draft.didTabChange())
        XCTAssertTrue(draft.didIsSolverChange())

        XCTAssertEqual(draft.getPosition(), 1)
        XCTAssertEqual(draft.getPreviousPosition(), 3)
        XCTAssertEqual(draft.getName(), "new tool")
        XCTAssertEqual(draft.getPreviousName(), "tool")
        XCTAssertEqual(draft.getAssetsImageName(), "new.icon")
        XCTAssertEqual(draft.getPreviousAssetsImageName(), "tool.icon")
        XCTAssertEqual(draft.getTab(), "other tab")
        XCTAssertEqual(draft.getPreviousTab(), "tab")
        XCTAssertFalse(draft.isSolver())
        XCTAssertTrue(draft.wasSolver())

        let copy = draft.getImmutableCopy()
        XCTAssertTrue(copy == Self.tool(name: "new tool", position: 1, assetsImageName: "new.icon", tab: "other tab"))
        // `updateToolsForTab` hands these copies to `validate`, which so sees the old `isSolver`.
        XCTAssertFalse(copy.isSolver())
    }


    // MARK: - Image

    func testImageModel() throws {
        let model = Self.image()
        XCTAssertEqual(model.getName(), "image")
        XCTAssertEqual(model.getDescription(), "an image")
        XCTAssertEqual(model.getPosition(), 0)
        XCTAssertEqual(model.getSearchLabel(), "label")
        XCTAssertEqual(model.getGallery(), "gallery")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertEqual(model.getType(), .image)
        XCTAssertEqual(
            model.toString(),
            "VISUAL_MEDIA(\n    type: image,\n    extension: N.A,\n    name: image,\n    description: an image,\n    position: 0,\n    searchLabel: Optional(\"label\"),\n    gallery: gallery,\n    tool: tool,\n    tab: tab,\n    map: map,\n    game: game\n)"
        )

        // Description, position and search label take no part in equality.
        Self.assertEquality(model, equals: Self.image(description: "x", position: 5, searchLabel: nil), differsFrom: [
            Self.image(name: "other"), Self.image(gallery: "other"), Self.image(tool: "other"), Self.image(tab: "other"),
            Self.image(map: "other"), Self.image(game: "other"),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getGallery(), "gallery")
        XCTAssertEqual(draft.getTool(), "tool")
        XCTAssertEqual(draft.getTab(), "tab")
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")
        XCTAssertFalse(draft.didNameUpdate())

        // Re-setting the stored name is not a change.
        draft.withName("image").withDescription("an image").withPosition(0).withSearchLabel("label")
        XCTAssertFalse(draft.didNameUpdate())
        XCTAssertFalse(draft.didDescriptionUpdate())
        XCTAssertFalse(draft.didPositionUpdate())
        XCTAssertFalse(draft.didSearchLabelUpdate())

        draft.withName("New Name").withDescription("New Description").withPosition(3).withSearchLabel("New Label")
        XCTAssertTrue(draft.didNameUpdate())
        XCTAssertTrue(draft.didDescriptionUpdate())
        XCTAssertTrue(draft.didPositionUpdate())
        XCTAssertTrue(draft.didSearchLabelUpdate())
        XCTAssertEqual(draft.getName(), "new name")
        XCTAssertEqual(draft.getPreviousName(), "image")
        XCTAssertEqual(draft.getDescription(), "new description")
        XCTAssertEqual(draft.getPreviousDescription(), "an image")
        XCTAssertEqual(draft.getPosition(), 3)
        XCTAssertEqual(draft.getPreviousPosition(), 0)
        XCTAssertEqual(draft.getSearchLabel(), "new label")
        XCTAssertEqual(draft.getPreviousSearchLabel(), "label")

        let copy = draft.getImmutableCopy()
        XCTAssertTrue(copy == Self.image(name: "new name"))
        XCTAssertEqual(copy.getDescription(), "new description")
        XCTAssertEqual(copy.getPosition(), 3)
        XCTAssertEqual(copy.getSearchLabel(), "new label")
    }


    // MARK: - Video

    func testVideoModel() throws {
        let model = Self.video()
        XCTAssertEqual(model.getName(), "video")
        XCTAssertEqual(model.getExtension(), "mp4")
        XCTAssertEqual(model.getDescription(), "a video")
        XCTAssertEqual(model.getPosition(), 2)
        XCTAssertEqual(model.getSearchLabel(), "clip")
        XCTAssertEqual(model.getGallery(), "gallery")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertEqual(model.getType(), .video)
        XCTAssertEqual(
            model.toString(),
            "VISUAL_MEDIA(\n    type: video,\n    extension: mp4,\n    name: video,\n    description: a video,\n    position: 2,\n    searchLabel: Optional(\"clip\"),\n    gallery: gallery,\n    tool: tool,\n    tab: tab,\n    map: map,\n    game: game\n)"
        )

        Self.assertEquality(model, equals: Self.video(description: "x", position: 0, searchLabel: nil), differsFrom: [
            Self.video(name: "other"), Self.video(gallery: "other"), Self.video(tool: "other"), Self.video(tab: "other"),
            Self.video(map: "other"), Self.video(game: "other"), Self.video(extension: "mov"),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getGallery(), "gallery")
        XCTAssertEqual(draft.getTool(), "tool")
        XCTAssertEqual(draft.getTab(), "tab")
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")

        draft.withName("video").withDescription("a video").withPosition(2).withSearchLabel("clip")
        XCTAssertFalse(draft.didNameUpdate())
        XCTAssertFalse(draft.didDescriptionUpdate())
        XCTAssertFalse(draft.didPositionUpdate())
        XCTAssertFalse(draft.didSearchLabelUpdate())

        draft.withName("Clip").withDescription("Another").withPosition(9).withSearchLabel(nil)
        XCTAssertTrue(draft.didNameUpdate())
        XCTAssertTrue(draft.didDescriptionUpdate())
        XCTAssertTrue(draft.didPositionUpdate())
        XCTAssertTrue(draft.didSearchLabelUpdate())
        XCTAssertEqual(draft.getName(), "clip")
        XCTAssertEqual(draft.getPreviousName(), "video")
        XCTAssertEqual(draft.getDescription(), "another")
        XCTAssertEqual(draft.getPreviousDescription(), "a video")
        XCTAssertEqual(draft.getPosition(), 9)
        XCTAssertEqual(draft.getPreviousPosition(), 2)
        XCTAssertNil(draft.getSearchLabel())
        XCTAssertEqual(draft.getPreviousSearchLabel(), "clip")

        let copy = draft.getImmutableCopy()
        XCTAssertTrue(copy == Self.video(name: "clip"))
        XCTAssertEqual(copy.getExtension(), "mp4")
        XCTAssertEqual(copy.getPosition(), 9)
        XCTAssertNil(copy.getSearchLabel())
    }


    // MARK: - AnySerializedVisualMediaModel

    func testAnySerializedVisualMediaModelForwardsToItsBase() throws {
        let video = Self.video()
        let erased = video.erasedToAnySerializedVisualMediaModel()

        XCTAssertEqual(erased.getName(), "video")
        XCTAssertEqual(erased.getDescription(), "a video")
        XCTAssertEqual(erased.getPosition(), 2)
        XCTAssertEqual(erased.getSearchLabel(), "clip")
        XCTAssertEqual(erased.getGallery(), "gallery")
        XCTAssertEqual(erased.getTool(), "tool")
        XCTAssertEqual(erased.getTab(), "tab")
        XCTAssertEqual(erased.getMap(), "map")
        XCTAssertEqual(erased.getGame(), "game")
        XCTAssertEqual(erased.getType(), .video)
        XCTAssertEqual(erased.toString(), video.toString())

        func eraseImage(_ image: SerializedImageModel) -> AnySerializedVisualMediaModel {
            image.erasedToAnySerializedVisualMediaModel()
        }

        Self.assertEquality(eraseImage(Self.image()), equals: eraseImage(Self.image(gallery: "other")), differsFrom: [
            eraseImage(Self.image(name: "other")), eraseImage(Self.image(game: "other")), eraseImage(Self.image(map: "other")),
            eraseImage(Self.image(tab: "other")), eraseImage(Self.image(tool: "other")),
        ])
    }


    func testAnySerializedVisualMediaModelDrafts() throws {
        let image = Self.image()
        let erased = image.erasedToAnySerializedVisualMediaModel()

        let draft = erased.getMutableCopy()
        XCTAssertEqual(draft.getName(), "image")
        XCTAssertEqual(draft.getDescription(), "an image")
        XCTAssertEqual(draft.getPosition(), 0)
        XCTAssertEqual(draft.getPreviousName(), "image")
        XCTAssertEqual(draft.getGallery(), "gallery")
        XCTAssertEqual(draft.getTool(), "tool")
        XCTAssertEqual(draft.getTab(), "tab")
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")
        XCTAssertEqual(draft.getSearchLabel(), "label")

        draft.withName("Renamed").withDescription("Changed").withPosition(4).withSearchLabel("Found")
        XCTAssertEqual(draft.getName(), "renamed")
        XCTAssertEqual(draft.getDescription(), "changed")
        XCTAssertEqual(draft.getPosition(), 4)
        XCTAssertEqual(draft.getSearchLabel(), "found")

        let copy = draft.getImmutableCopy()
        XCTAssertEqual(copy.getName(), "renamed")
        XCTAssertEqual(copy.getDescription(), "changed")
        XCTAssertEqual(copy.getPosition(), 4)
        XCTAssertEqual(copy.getSearchLabel(), "found")
        XCTAssertEqual(copy.getGallery(), "gallery")
        XCTAssertEqual(erased.getName(), "image")

        // The previous values are readable only on a draft of a copy: its owner stores every overridden value.
        let secondDraft = copy.getMutableCopy()
        XCTAssertEqual(secondDraft.getPreviousName(), "renamed")
        XCTAssertEqual(secondDraft.getPreviousDescription(), "changed")
        XCTAssertEqual(secondDraft.getPreviousPosition(), 4)
        XCTAssertEqual(secondDraft.getPreviousSearchLabel(), "found")

        // Equality and hashing both use the overridden name.
        let renamed = Self.image(name: "renamed").erasedToAnySerializedVisualMediaModel()
        XCTAssertTrue(copy == renamed)
        XCTAssertEqual(copy.hashValue, renamed.hashValue)
        XCTAssertEqual(Set([copy, renamed]).count, 1)

        // A draft can clear the search label; an untouched one keeps the base's.
        let cleared = renamed.getMutableCopy().withSearchLabel(nil).getImmutableCopy()
        XCTAssertNil(cleared.getSearchLabel())
        XCTAssertEqual(renamed.getMutableCopy().getImmutableCopy().getSearchLabel(), "label")
    }


    // MARK: - Image variants

    func testImageVariantModel() throws {
        let model = try Self.variant()
        XCTAssertEqual(model.getMaster(), "image")
        XCTAssertEqual(model.getSlave(), "variant")
        XCTAssertEqual(model.getVariant(), "night")
        XCTAssertEqual(model.getBottomBarIcon(), "moon")
        XCTAssertEqual(model.getGoBackBottomBarIcon(), "sun")
        XCTAssertEqual(model.getBoundingFrame(), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertEqual(model.getGallery(), "gallery")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertNil(try Self.variant(frame: nil).getBoundingFrame())

        Self.assertEquality(model, equals: try Self.variant(frame: nil), differsFrom: [
            try Self.variant(master: "other"), try Self.variant(slave: "other"), try Self.variant(gallery: "other"),
            try Self.variant(tool: "other"), try Self.variant(tab: "other"), try Self.variant(map: "other"), try Self.variant(game: "other"),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getSlave(), "variant")
        XCTAssertEqual(draft.getMaster(), "image")
        XCTAssertEqual(draft.getGallery(), "gallery")
        XCTAssertEqual(draft.getTool(), "tool")
        XCTAssertEqual(draft.getTab(), "tab")
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")
        XCTAssertFalse(draft.didBottomBarIconUpdate())
        XCTAssertFalse(draft.didGoBackBottomBarIconUpdate())
        XCTAssertFalse(draft.didOriginUpdate())
        XCTAssertFalse(draft.didSizeUpdate())

        draft.withBottomBarIcon("STAR").withGoBackBottomBarIcon(nil).withOriginX(0.5).withOriginY(0.6).withWidth(0.2).withHeight(0.1)
        XCTAssertTrue(draft.didBottomBarIconUpdate())
        XCTAssertTrue(draft.didGoBackBottomBarIconUpdate())
        XCTAssertTrue(draft.didOriginXUpdate())
        XCTAssertTrue(draft.didOriginYUpdate())
        XCTAssertTrue(draft.didOriginUpdate())
        XCTAssertTrue(draft.didWidthUpdate())
        XCTAssertTrue(draft.didHeightUpdate())
        XCTAssertTrue(draft.didSizeUpdate())

        XCTAssertEqual(draft.getBottomBarIcon(), "star")
        XCTAssertEqual(draft.getPreviousBottomBarIcon(), "moon")
        XCTAssertNil(draft.getGoBackBottomBarIcon())
        XCTAssertEqual(draft.getPreviousGoBackBottomBarIcon(), "sun")
        XCTAssertEqual(draft.getOriginX(), 0.5)
        XCTAssertEqual(draft.getPreviousOriginX(), 0.1)
        XCTAssertEqual(draft.getOriginY(), 0.6)
        XCTAssertEqual(draft.getPreviousOriginY(), 0.2)
        XCTAssertEqual(draft.getOrigin(), CGPoint(x: 0.5, y: 0.6))
        XCTAssertEqual(draft.getPreviousOrigin(), CGPoint(x: 0.1, y: 0.2))
        XCTAssertEqual(draft.getWidth(), 0.2)
        XCTAssertEqual(draft.getPreviousWidth(), 0.3)
        XCTAssertEqual(draft.getHeight(), 0.1)
        XCTAssertEqual(draft.getPreviousHeight(), 0.4)
        XCTAssertEqual(draft.getSize(), CGSize(width: 0.2, height: 0.1))
        XCTAssertEqual(draft.getPreviousSize(), CGSize(width: 0.3, height: 0.4))

        let copy = try draft.getImmutableCopy()
        XCTAssertTrue(copy == model)
        XCTAssertEqual(copy.getBottomBarIcon(), "star")
        XCTAssertNil(copy.getGoBackBottomBarIcon())
        XCTAssertEqual(copy.getBoundingFrame(), CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.1))

        // Clearing the whole frame.
        let clearing = model.getMutableCopy().withOrigin(nil).withSize(nil)
        XCTAssertNil(clearing.getOrigin())
        XCTAssertNil(clearing.getSize())
        XCTAssertTrue(clearing.didOriginUpdate())
        XCTAssertTrue(clearing.didSizeUpdate())
        XCTAssertNil(try clearing.getImmutableCopy().getBoundingFrame())

        // Setting a frame on a variant that had none, one coordinate at a time.
        let frameless = try Self.variant(frame: nil)
        let adding = frameless.getMutableCopy()
        XCTAssertNil(adding.getPreviousOrigin())
        XCTAssertNil(adding.getPreviousSize())
        adding.withOriginX(0.3)
        XCTAssertNil(adding.getOrigin(), "origin needs both coordinates")
        adding.withWidth(0.3)
        XCTAssertNil(adding.getSize(), "size needs both dimensions")
        adding.withOrigin(CGPoint(x: 0.1, y: 0.1)).withSize(CGSize(width: 0.5, height: 0.5))
        XCTAssertEqual(try adding.getImmutableCopy().getBoundingFrame(), CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
    }


    func testImageVariantsMetadataSet() throws {
        let first = try Self.variant(), second = try Self.variant(slave: "second")
        let set = SerializedImageVariantsMetadataSet(variants: [first, second])
        XCTAssertEqual(set.getVariants(), [first, second])

        XCTAssertTrue(set == SerializedImageVariantsMetadataSet(variants: [try Self.variant(), try Self.variant(slave: "second")]))
        XCTAssertEqual(set.hashValue, SerializedImageVariantsMetadataSet(variants: [first, second]).hashValue)
        XCTAssertFalse(set == SerializedImageVariantsMetadataSet(variants: [first]))
        XCTAssertFalse(set == SerializedImageVariantsMetadataSet(variants: [first, try Self.variant(slave: "third")]))
        XCTAssertTrue(SerializedImageVariantsMetadataSet(variants: []) == SerializedImageVariantsMetadataSet(variants: []))
    }


    // MARK: - Outline

    func testOutlineModel() throws {
        let model = Self.outline()
        XCTAssertEqual(model.getResourceName(), "outline")
        XCTAssertEqual(model.getColorHex(), "#FF0000")
        XCTAssertTrue(model.isActive())
        XCTAssertEqual(model.getOpacity(), 0.5)
        XCTAssertEqual(model.getBoundingBox(), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertEqual(model.getImage(), "image")
        XCTAssertEqual(model.getGallery(), "gallery")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")

        Self.assertEquality(model, equals: Self.outline(), differsFrom: [
            Self.outline(image: "other"), Self.outline(gallery: "other"), Self.outline(tool: "other"),
            Self.outline(tab: "other"), Self.outline(map: "other"), Self.outline(game: "other"),
        ])

        let box = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getImage(), "image")
        XCTAssertEqual(draft.getGallery(), "gallery")
        XCTAssertEqual(draft.getTool(), "tool")
        XCTAssertEqual(draft.getTab(), "tab")
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")

        draft.withResourceName("outline").withColorHex("#FF0000").withIsActive(true).withOpacity(0.5).withBoundingBox(box)
        XCTAssertFalse(draft.didResourceNameChange())
        XCTAssertFalse(draft.didColorHexChange())
        XCTAssertFalse(draft.didIsActiveChange())
        XCTAssertFalse(draft.didOpacityChange())
        XCTAssertFalse(draft.didBoundingBoxChange())

        // Every single coordinate counts as a change of the box.
        for changed in [
            CGRect(x: 0.9, y: 0.2, width: 0.3, height: 0.4), CGRect(x: 0.1, y: 0.9, width: 0.3, height: 0.4),
            CGRect(x: 0.1, y: 0.2, width: 0.9, height: 0.4), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.9),
        ] {
            let boxDraft = model.getMutableCopy().withBoundingBox(changed)
            XCTAssertTrue(boxDraft.didBoundingBoxChange(), "\(changed)")
            XCTAssertEqual(boxDraft.getBoundingBox(), changed)
        }

        draft.withResourceName("Shape").withColorHex("#ABC").withIsActive(false).withOpacity(0.75)
            .withBoundingBox(CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertTrue(draft.didResourceNameChange())
        XCTAssertTrue(draft.didColorHexChange())
        XCTAssertTrue(draft.didIsActiveChange())
        XCTAssertTrue(draft.didOpacityChange())
        XCTAssertTrue(draft.didBoundingBoxChange())
        XCTAssertEqual(draft.getResourceName(), "shape")
        XCTAssertEqual(draft.getColorHex(), "#ABC")
        XCTAssertEqual(draft.getPreviousColorHex(), "#FF0000")
        XCTAssertFalse(draft.isActive())
        XCTAssertTrue(draft.getPreviousIsActive())
        XCTAssertEqual(draft.getOpacity(), 0.75)
        XCTAssertEqual(draft.getPreviousOpacity(), 0.5)
        XCTAssertEqual(draft.getBoundingBox(), CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(draft.getPreviousBoundingBox(), box)

        let copy = draft.getImmutableCopy()
        XCTAssertTrue(copy == model)
        XCTAssertEqual(copy.getResourceName(), "shape")
        XCTAssertEqual(copy.getColorHex(), "#ABC")
        XCTAssertFalse(copy.isActive())
        XCTAssertEqual(copy.getOpacity(), 0.75)
        XCTAssertEqual(copy.getBoundingBox(), CGRect(x: 0, y: 0, width: 1, height: 1))
    }


    // MARK: - Bounding circle

    func testBoundingCircleModel() throws {
        let model = try Self.boundingCircle()
        XCTAssertEqual(model.getColorHex(), "#00FF00")
        XCTAssertFalse(model.isActive())
        XCTAssertEqual(model.getOpacity(), 0.25)
        XCTAssertEqual(model.getIdleDiameter(), 0.5)
        XCTAssertEqual(model.getNormalizedCenter(), CGPoint(x: 0.5, y: 0.6))
        XCTAssertEqual(model.getImage(), "image")
        XCTAssertEqual(model.getGallery(), "gallery")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertNil(try Self.boundingCircle(center: nil).getNormalizedCenter())

        Self.assertEquality(model, equals: try Self.boundingCircle(idleDiameter: nil, center: nil), differsFrom: [
            try Self.boundingCircle(image: "other"), try Self.boundingCircle(gallery: "other"), try Self.boundingCircle(tool: "other"),
            try Self.boundingCircle(tab: "other"), try Self.boundingCircle(map: "other"), try Self.boundingCircle(game: "other"),
        ])

        let draft = model.getMutableCopy()
        XCTAssertEqual(draft.getImage(), "image")
        XCTAssertEqual(draft.getGallery(), "gallery")
        XCTAssertEqual(draft.getTool(), "tool")
        XCTAssertEqual(draft.getTab(), "tab")
        XCTAssertEqual(draft.getMap(), "map")
        XCTAssertEqual(draft.getGame(), "game")

        draft.withColorHex("#00FF00").withIsActive(false).withOpacity(0.25).withIdleDiameter(0.5)
            .withNormalizedCenter(CGPoint(x: 0.5, y: 0.6))
        XCTAssertFalse(draft.didColorHexChange())
        XCTAssertFalse(draft.didIsActiveChange())
        XCTAssertFalse(draft.didOpacityChange())
        XCTAssertFalse(draft.didIdleDiameterChange())
        XCTAssertFalse(draft.didNormalizedCenterChange())

        // Only y changes.
        draft.withNormalizedCenter(CGPoint(x: 0.5, y: 0.1))
        XCTAssertTrue(draft.didNormalizedCenterChange())
        XCTAssertEqual(draft.getNormalizedCenter(), CGPoint(x: 0.5, y: 0.1))

        draft.withColorHex("#123456").withIsActive(true).withOpacity(1).withIdleDiameter(nil).withNormalizedCenter(nil)
        XCTAssertTrue(draft.didColorHexChange())
        XCTAssertTrue(draft.didIsActiveChange())
        XCTAssertTrue(draft.didOpacityChange())
        XCTAssertTrue(draft.didIdleDiameterChange())
        XCTAssertEqual(draft.getColorHex(), "#123456")
        XCTAssertEqual(draft.getPreviousColorHex(), "#00FF00")
        XCTAssertTrue(draft.isActive())
        XCTAssertFalse(draft.getPreviousIsActive())
        XCTAssertEqual(draft.getOpacity(), 1)
        XCTAssertEqual(draft.getPreviousOpacity(), 0.25)
        XCTAssertNil(draft.getIdleDiameter())
        XCTAssertEqual(draft.getPreviousIdleDiameter(), 0.5)
        XCTAssertNil(draft.getNormalizedCenter())
        XCTAssertEqual(draft.getPreviousNormalizedCenter(), CGPoint(x: 0.5, y: 0.6))

        let copy = draft.getImmutableCopy()
        XCTAssertTrue(copy == model)
        XCTAssertEqual(copy.getColorHex(), "#123456")
        XCTAssertTrue(copy.isActive())
        XCTAssertNil(copy.getIdleDiameter())
        XCTAssertNil(copy.getNormalizedCenter())

        // From no diameter and no center to both, x changing first.
        let empty = try Self.boundingCircle(idleDiameter: nil, center: nil)
        let filling = empty.getMutableCopy().withIdleDiameter(0.2).withNormalizedCenter(CGPoint(x: 0.3, y: 0.4))
        XCTAssertTrue(filling.didIdleDiameterChange())
        XCTAssertTrue(filling.didNormalizedCenterChange())
        XCTAssertEqual(filling.getImmutableCopy().getNormalizedCenter(), CGPoint(x: 0.3, y: 0.4))
        XCTAssertEqual(filling.getImmutableCopy().getIdleDiameter(), 0.2)
    }


    func testIsValidHexColor() throws {
        XCTAssertTrue(isValidHexColor("#abc"))
        XCTAssertTrue(isValidHexColor("#A1B2C3"))
        XCTAssertFalse(isValidHexColor("abc"))
        XCTAssertFalse(isValidHexColor(""))
        XCTAssertFalse(isValidHexColor("#abcd"))
        XCTAssertFalse(isValidHexColor("#"))
        XCTAssertFalse(isValidHexColor("#abg"))
        XCTAssertFalse(isValidHexColor("#12345z"))
    }


    // MARK: - Label

    func testLabelModelAndSet() throws {
        let model = try Self.label()
        XCTAssertEqual(model.getLabel(), "hello")
        XCTAssertTrue(model.isActive())
        XCTAssertEqual(model.getIcon(), "info")
        XCTAssertNil(model.getAssetsImageName())
        XCTAssertEqual(model.getTextColorHex(), "#FFFFFF")
        XCTAssertEqual(model.getBackgroundColorHex(), "#000000")
        XCTAssertEqual(model.getOpacity(), 1)
        XCTAssertEqual(model.getMaxAABB(), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertEqual(model.getImage(), "image")
        XCTAssertEqual(model.getGallery(), "gallery")
        XCTAssertEqual(model.getTool(), "tool")
        XCTAssertEqual(model.getTab(), "tab")
        XCTAssertEqual(model.getMap(), "map")
        XCTAssertEqual(model.getGame(), "game")
        XCTAssertNil(try Self.label(maxAABB: nil).getMaxAABB())

        Self.assertEquality(model, equals: try Self.label(maxAABB: nil), differsFrom: [
            try Self.label(image: "other"), try Self.label(gallery: "other"), try Self.label(tool: "other"),
            try Self.label(tab: "other"), try Self.label(map: "other"), try Self.label(game: "other"),
        ])

        let set = SerializedLabelsSet(labels: [model, try Self.label(image: "second")])
        XCTAssertEqual(set.getLabels(), [model, try Self.label(image: "second")])
        XCTAssertTrue(set == SerializedLabelsSet(labels: [try Self.label(), try Self.label(image: "second")]))
        XCTAssertEqual(set.hashValue, SerializedLabelsSet(labels: [try Self.label(), try Self.label(image: "second")]).hashValue)
        XCTAssertFalse(set == SerializedLabelsSet(labels: [model]))
        XCTAssertFalse(set == SerializedLabelsSet(labels: [model, try Self.label(image: "third")]))
        XCTAssertTrue(SerializedLabelsSet(labels: []) == SerializedLabelsSet(labels: []))
    }


    // MARK: - String, Array and expression extensions

    func testStringExtensions() throws {
        XCTAssertEqual("name".withQuotes(), "\"name\"")
        XCTAssertEqual("".withQuotes(), "\"\"")

        XCTAssertEqual("\"name\"".droppingQuotes(), "name")
        XCTAssertEqual("\"name".droppingQuotes(), "name")
        XCTAssertEqual("name\"".droppingQuotes(), "name")
        XCTAssertEqual("name".droppingQuotes(), "name")
        XCTAssertEqual("\"name\"".droppingQuotes(leading: false), "\"name")
        XCTAssertEqual("\"name\"".droppingQuotes(trailing: false), "name\"")
        XCTAssertEqual("\"name\"".droppingQuotes(leading: false, trailing: false), "\"name\"")
        XCTAssertEqual("".droppingQuotes(), "")

        let joined = ", ".join([
            SQLite.Expression<Int>(value: 1), SQLite.Expression<String>("name"), SQLite.Expression<String>(value: "x"),
        ]).expression
        XCTAssertEqual(joined.template, "?, \"name\", ?")
        XCTAssertEqual(joined.bindings.count, 2)
        XCTAssertEqual(joined.bindings[0] as? Int64, 1)
        XCTAssertEqual(joined.bindings[1] as? String, "x")

        let empty = " ".join([]).expression
        XCTAssertEqual(empty.template, "")
        XCTAssertTrue(empty.bindings.isEmpty)

        let aliased = SQLite.Expression<Int>("position").alias(name: "p").expression
        XCTAssertEqual(aliased.template, "\"position\" AS \"p\"")
        XCTAssertTrue(aliased.bindings.isEmpty)
    }


    func testAliasWorksInAQuery() throws {
        try Self.withFixture { db in
            let game = DBMS.game
            let statement = try db.prepare("SELECT \(game.nameColumn.alias(name: "theName").expression.template) FROM \(game.tableName)")
            XCTAssertEqual(statement.columnNames, ["theName"])
            XCTAssertEqual(try statement.failableNext()?.first as? String, "game")
        }
    }


    func testCountingSorted() throws {
        XCTAssertEqual([Int]().countingSorted(), [])
        XCTAssertEqual([7].countingSorted(), [7])
        XCTAssertEqual([3, 1, 2, 3, 0, 1].countingSorted(), [0, 1, 1, 2, 3, 3])
        XCTAssertEqual([2, -3, 0, -3, 5].countingSorted(), [-3, -3, 0, 2, 5])
        XCTAssertEqual([-1, -5, -2].countingSorted(), [-5, -2, -1])
    }


    // MARK: - Connection.readRows

    private struct DecodeFailure: Error { }

    func testReadRowsDecodesEveryRowAndWrapsErrors() throws {
        try Self.withFixture { db in
            let media = DBMS.visualMedia
            let query = media.table.order(media.positionColumn)

            XCTAssertEqual(try db.readRows(query) { $0[media.nameColumn] }, ["image", "variant", "video"])
            XCTAssertEqual(try db.readRows(media.table.filter(media.nameColumn == "missing")) { $0[media.nameColumn] }, [])

            // An SQLQueryError from `decode` passes through unchanged.
            XCTAssertThrowsError(try db.readRows(query) { _ -> String in throw SQLQueryError.readError(reason: "decode") }) { error in
                guard case SQLQueryError.readError(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(reason, "decode")
            }

            // Any other error, from `decode` or from SQLite, becomes a genericError.
            XCTAssertThrowsError(try db.readRows(query) { _ -> String in throw DecodeFailure() }) { error in
                guard case SQLQueryError.genericError(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("DecodeFailure"), reason)
            }

            XCTAssertThrowsError(try db.readRows(Table("NO_SUCH_TABLE")) { _ in 0 }) { error in
                guard case SQLQueryError.genericError(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("NO_SUCH_TABLE"), reason)
            }

            XCTAssertFalse(db.isInTransaction)
        }
    }


    // MARK: - DBConnectionCache

    func testConnectionCacheTracksConnections() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            let cache = DBConnectionCache.shared
            XCTAssertFalse(cache.hasConnection(at: url.path))

            _ = try TemporaryDBMSProvider.openDB(caller: #function)
            XCTAssertTrue(cache.hasConnection(at: url.path))
            // The same file through a non-standardized path.
            XCTAssertTrue(cache.hasConnection(at: url.deletingLastPathComponent().path + "/./" + url.lastPathComponent))

            XCTAssertTrue(try TemporaryDBMSProvider.closeDB(path: url.path))
            XCTAssertFalse(cache.hasConnection(at: url.path))
        }
    }


    func testConnectionCacheKeepsOneConnectionToAnInMemoryDatabase() throws {
        let cache = DBConnectionCache.shared
        let path = ":memory:"

        do {
            let first = try cache.connection(at: path, caller: #function)
            let second = try cache.connection(at: path, caller: #function)
            // An in-memory database has no file to watch, so the cached connection is always reused.
            XCTAssertTrue(first === second)
            XCTAssertTrue(first.foreignKeys)
            XCTAssertTrue(cache.hasConnection(at: path))

            try first.run("CREATE TABLE t(a)")
            XCTAssertEqual(try second.scalar("SELECT COUNT(*) FROM sqlite_master WHERE name = 't'") as? Int64, 1)
        }

        XCTAssertTrue(try cache.close(at: path))
        XCTAssertFalse(cache.hasConnection(at: path))
        XCTAssertFalse(try cache.close(at: path), "nothing left to close")
    }


    func testConnectionCacheReportsDatabasesItCannotOpen() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            let unreachable = url.deletingLastPathComponent()
                .appendingPathComponent("missing-folder", isDirectory: true)
                .appendingPathComponent("db.sqlite3")

            XCTAssertThrowsError(try DBConnectionCache.shared.connection(at: unreachable.path, caller: #function)) { error in
                guard case SQLQueryError.ioException(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("Could not open db"), reason)
            }
            XCTAssertFalse(DBConnectionCache.shared.hasConnection(at: unreachable.path))
        }
    }


    /// SQLite reads the file lazily: a file that is not a database opens, and the first statement that reads it fails.
    func testMakeFailsOnAFileThatIsNotADatabase() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            let garbage = Data(repeating: 0x5A, count: 4096)
            try garbage.write(to: url)

            let db = try TemporaryDBMSProvider.openDB(caller: #function)
            XCTAssertThrowsError(try TemporaryDBMSProvider.make()) { error in
                guard case SQLQueryError.tableCreationError(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("not a database"), reason)
            }
            XCTAssertFalse(db.isInTransaction)
            XCTAssertEqual(try Data(contentsOf: url), garbage)
        }
    }


    func testTerminationNotificationDropsEveryConnection() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            try TemporaryDBMSProvider.make()
            XCTAssertTrue(DBConnectionCache.shared.hasConnection(at: url.path))

            NotificationCenter.default.post(name: Notification.Name("UIApplicationWillTerminateNotification"), object: nil)
            XCTAssertFalse(DBConnectionCache.shared.hasConnection(at: url.path))

            // The next request opens a new connection to the same, intact, database.
            let reopened = try TemporaryDBMSProvider.openDB(caller: #function)
            XCTAssertEqual(try SchemaMigrator.version(of: reopened), SchemaMigrator.latestVersion)
        }
    }


    func testCloseAllClosesUnusedConnectionsAndKeepsUsedOnesUsable() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            let other = url.deletingLastPathComponent().appendingPathComponent("other.sqlite3")
            defer { _ = try? TemporaryDBMSProvider.closeDB(path: other.path) }

            let held = try TemporaryDBMSProvider.openDB(caller: #function)
            _ = try TemporaryDBMSProvider.openDB(path: other.path, caller: #function)
            XCTAssertTrue(DBConnectionCache.shared.hasConnection(at: other.path))

            DBConnectionCache.shared.closeAll()

            XCTAssertFalse(DBConnectionCache.shared.hasConnection(at: url.path))
            XCTAssertFalse(DBConnectionCache.shared.hasConnection(at: other.path))
            // A connection still held is not closed under its holder.
            XCTAssertEqual(try held.scalar("SELECT 1") as? Int64, 1)
            XCTAssertFalse(try TemporaryDBMSProvider.openDB(caller: #function) === held)
        }
    }


    // MARK: - DBMS / DBMSService

    /// `DBMS.closeDB()` on the app database. Nothing in this process has opened it, so this only resolves the path and finds
    /// no connection: the file is neither created nor touched. `DBMS.openDB(caller:)` is not called, since it would create
    /// `ztron.sqlite3` in the user's real documents folder.
    func testDBMSCloseDBWithoutAnOpenConnectionDoesNothing() throws {
        let path = try DBMS.databasePath(dbName: DBMS.DB_NAME)
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        XCTAssertEqual(path, documents.appendingPathComponent("ztron.sqlite3").path)
        XCTAssertFalse(DBConnectionCache.shared.hasConnection(at: path))

        let existedBefore = FileManager.default.fileExists(atPath: path)
        XCTAssertFalse(try DBMS.closeDB())
        XCTAssertEqual(FileManager.default.fileExists(atPath: path), existedBefore)
    }


    /// `openDB(dbName:caller:)` resolves `dbName` against the documents folder; a relative name that climbs back out of it
    /// reaches a temporary file, so nothing is created in the documents folder.
    func testOpenDBByNameResolvesAgainstTheDocumentsFolder() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            let relative = String(repeating: "../", count: documents.standardizedFileURL.pathComponents.count - 1)
                + url.standardizedFileURL.path.dropFirst()

            XCTAssertEqual(
                URL(fileURLWithPath: try TemporaryDBMSProvider.databasePath(dbName: relative)).standardizedFileURL.path,
                url.standardizedFileURL.path
            )

            let byName = try TemporaryDBMSProvider.openDB(dbName: relative, caller: #function)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            XCTAssertTrue(byName === (try TemporaryDBMSProvider.openDB(caller: #function)))
        }
    }


    func testMakeReportsAFailureAndRollsBackEverything() throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            let db = try TemporaryDBMSProvider.openDB(caller: #function)
            // An index named like a table make() creates: CREATE TABLE IF NOT EXISTS skips tables and views, not indexes.
            try db.run("CREATE TABLE DUMMY(a)")
            try db.run("CREATE INDEX GAME ON DUMMY(a)")

            XCTAssertThrowsError(try TemporaryDBMSProvider.make()) { error in
                guard case SQLQueryError.tableCreationError(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("Could not create tables"), reason)
            }

            XCTAssertFalse(db.isInTransaction)
            XCTAssertEqual(try db.scalar("SELECT COUNT(*) FROM sqlite_master WHERE name = 'STUDIO'") as? Int64, 0)
            XCTAssertEqual(try SchemaMigrator.version(of: db), 0)
        }
    }


    // MARK: - SchemaMigrator

    /// A database with no tables whose version is above the latest: `make()` creates the tables (there is nothing to
    /// judge) but `migrate` keeps the newer version number.
    func testEmptyDatabaseFromANewerVersionGetsTablesButKeepsItsVersion() throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            let db = try TemporaryDBMSProvider.openDB(caller: #function)
            let newer = SchemaMigrator.latestVersion + 5
            try db.run("PRAGMA user_version = \(newer)")

            try TemporaryDBMSProvider.make()

            XCTAssertTrue(try SchemaMigrator.containsDomainTables(db))
            XCTAssertEqual(try SchemaMigrator.version(of: db), newer)
            XCTAssertTrue(try SchemaMigrator.isFromNewerVersion(db))

            // Called directly, migrate leaves it alone too.
            try db.transaction {
                try SchemaMigrator.migrate(db, isNewDatabase: false)
            }
            XCTAssertEqual(try SchemaMigrator.version(of: db), newer)
        }
    }


    func testMigrationRefusesToRunWithoutRecursiveTriggers() throws {
        try TemporaryDBMSProvider.withFreshDatabase { url in
            try FileManager.default.copyItem(atPath: try XCTUnwrap(DBMSMockProvider.getDBPath()), toPath: url.path)
            let db = try TemporaryDBMSProvider.openDB(caller: #function)
            let outlineBefore = try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'OUTLINE'") as? String
            let galleriesBefore = try db.scalar("SELECT COUNT(*) FROM GALLERY") as? Int64
            XCTAssertEqual(try SchemaMigrator.version(of: db), 0)

            db.recursiveTriggers = false
            defer { db.recursiveTriggers = true }

            XCTAssertThrowsError(try TemporaryDBMSProvider.make()) { error in
                guard case SQLQueryError.tableCreationError(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("recursive_triggers"), reason)
            }

            // Rolled back as a whole: version, rebuilt OUTLINE and deletions alike.
            XCTAssertFalse(db.isInTransaction)
            XCTAssertEqual(try SchemaMigrator.version(of: db), 0)
            XCTAssertEqual(try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'OUTLINE'") as? String, outlineBefore)
            XCTAssertEqual(try db.scalar("SELECT COUNT(*) FROM GALLERY") as? Int64, galleriesBefore)

            db.recursiveTriggers = true
            try TemporaryDBMSProvider.make()
            XCTAssertEqual(try SchemaMigrator.version(of: db), SchemaMigrator.latestVersion)
        }
    }
}
