import Foundation
import SQLite

/// Every reader picks one row uniformly at random among the rows that qualify (`ORDER BY random() LIMIT 1`), and throws
/// `SQLQueryError.readError` if none does. The unspecified variants pick among all the rows of the database: they never
/// guess a container first, so they neither retry nor loop.
internal extension CRUD {

    /// The first row of `query` in random order, or a thrown `readError(reason: emptyReason)` if `query` has no rows.
    private static func pickRandomRow(
        of query: SQLite.Table,
        for connection: Connection,
        emptyReason: @autoclosure () -> String
    ) throws -> Row {
        guard let row = try connection.pluck(query.order(SQLite.Expression<Int>.random()).limit(1)) else {
            throw SQLQueryError.readError(reason: emptyReason())
        }

        return row
    }


    // MARK: - RANDOM GAME
    static func randomGame(for connection: Connection) throws -> SerializedGameModel {
        let randomGameRow = try Self.pickRandomRow(
            of: DBMS.game.table,
            for: connection,
            emptyReason: "There are no games to pick from. Aborting."
        )

        return SerializedGameModel(randomGameRow)
    }


    // MARK: - RANDOM MAP
    /// A random map (first-level or submap) of `game`, or of any game if `game` is `nil`.
    static func randomMap(
        for connection: Connection,
        game: String? = nil
    ) throws -> SerializedMapModel {
        let map = DBMS.map

        if let game = game {
            let randomMapRow = try Self.pickRandomRow(
                of: map.table.filter(map.foreignKeys.gameColumn == game.lowercased()),
                for: connection,
                emptyReason: "The specified game does not have any maps. Aborting."
            )

            return SerializedMapModel(randomMapRow)
        } else {
            let randomMapRow = try Self.pickRandomRow(
                of: map.table,
                for: connection,
                emptyReason: "There are no maps to pick from. Aborting."
            )

            return SerializedMapModel(randomMapRow)
        }
    }

    // MARK: RANDOM TAB
    /// A random tab of `game`/`map`, or of any map if both are `nil`.
    static func randomTab(
        for connection: Connection,
        map: String? = nil,
        game: String? = nil
    ) throws -> SerializedTabModel {
        assert(game == nil && map == nil || game != nil && map != nil, "At the moment, you either specify both game and map, or none.")

        let tab = DBMS.tab

        if let game = game, let map = map {
            let tabRow = try Self.pickRandomRow(
                of: tab.table.filter(
                    tab.foreignKeys.mapColumn == map.lowercased() &&
                    tab.foreignKeys.gameColumn == game.lowercased()
                ),
                for: connection,
                emptyReason: "\(game)/\(map) has 0 tabs associated with it. Aborting."
            )

            return SerializedTabModel(tabRow)
        } else {
            let tabRow = try Self.pickRandomRow(
                of: tab.table,
                for: connection,
                emptyReason: "There are no tabs to pick from. Aborting."
            )

            return SerializedTabModel(tabRow)
        }
    }

    // MARK: - RANDOM TOOL
    /// A random tool of `game`/`map`/`tab`, or of any tab if all three are `nil`.
    static func randomTool(
        for connection: Connection,
        tab: String? = nil,
        map: String? = nil,
        game: String? = nil
    ) throws -> SerializedToolModel {
        assert(
            tab == nil && game == nil && map == nil ||
            tab != nil && game != nil && map != nil, "At the moment, you either completely specify (tab, game, map), or none."
        )

        let tool = DBMS.tool

        if let tab = tab, let map = map, let game = game {
            let toolRow = try Self.pickRandomRow(
                of: tool.table.filter(
                    tool.foreignKeys.tabColumn == tab.lowercased() &&
                    tool.foreignKeys.mapColumn == map.lowercased() &&
                    tool.foreignKeys.gameColumn == game.lowercased()
                ),
                for: connection,
                emptyReason: "\(game)/\(map)/\(tab) has 0 tools associated with it. Aborting."
            )

            return SerializedToolModel(toolRow)
        } else {
            let toolRow = try Self.pickRandomRow(
                of: tool.table,
                for: connection,
                emptyReason: "There are no tools to pick from. Aborting."
            )

            return SerializedToolModel(toolRow)
        }
    }


    // MARK: - RANDOM GALLERY
    /// A random gallery (first-level or subgallery) of `game`/`map`/`tab`/`tool`, or of any tool if all four are `nil`.
    static func randomGallery(
        for connection: Connection,
        tool: String? = nil,
        tab: String? = nil,
        map: String? = nil,
        game: String? = nil
    ) throws -> SerializedGalleryModel {
        assert(
            tool == nil && tab == nil && game == nil && map == nil ||
            tool != nil && tab != nil && game != nil && map != nil, "At the moment, you either completely specify (tool, tab, game, map), or none."
        )

        let gallery = DBMS.gallery

        if let tool = tool, let tab = tab, let map = map, let game = game {
            let galleryRow = try Self.pickRandomRow(
                of: gallery.table.filter(
                    gallery.foreignKeys.toolColumn == tool.lowercased() &&
                    gallery.foreignKeys.tabColumn == tab.lowercased() &&
                    gallery.foreignKeys.mapColumn == map.lowercased() &&
                    gallery.foreignKeys.gameColumn == game.lowercased()
                ),
                for: connection,
                emptyReason: "\(game)/\(map)/\(tab)/\(tool) has 0 galleries associated with it. Aborting."
            )

            return SerializedGalleryModel(galleryRow)
        } else {
            let galleryRow = try Self.pickRandomRow(
                of: gallery.table,
                for: connection,
                emptyReason: "There are no galleries to pick from. Aborting."
            )

            return SerializedGalleryModel(galleryRow)
        }
    }


    // MARK: RANDOM IMAGE
    /// A random first-level image (not a variant, not a video) of `game`/`map`/`tab`/`tool`/`gallery`, or of any gallery if all five are `nil`.
    static func randomImage(
        for connection: Connection,
        gallery: String? = nil,
        tool: String? = nil,
        tab: String? = nil,
        map: String? = nil,
        game: String? = nil
    ) throws -> SerializedImageModel {
        assert(
            gallery == nil && tool == nil && tab == nil && game == nil && map == nil ||
            gallery != nil && tool != nil && tab != nil && game != nil && map != nil, "At the moment, you either completely specify (gallery, tool, tab, game, map), or none."
        )

        let image = DBMS.visualMedia
        let imageVariant = DBMS.imageVariant

        let isNotAVariant = SQLite.Expression<Bool>(
            literal: """
            NOT EXISTS (SELECT 1 FROM "\(imageVariant.tableName)" AS "IV" WHERE \
            "IV"."slave" = "\(image.tableName)"."name" AND \
            "IV"."gallery" = "\(image.tableName)"."gallery" AND \
            "IV"."tool" = "\(image.tableName)"."tool" AND \
            "IV"."tab" = "\(image.tableName)"."tab" AND \
            "IV"."map" = "\(image.tableName)"."map" AND \
            "IV"."game" = "\(image.tableName)"."game")
            """
        )

        let firstLevelImages = image.table.filter(image.typeColumn == "image" && isNotAVariant)

        if let gallery = gallery, let tool = tool, let tab = tab, let map = map, let game = game {
            let imageRow = try Self.pickRandomRow(
                of: firstLevelImages.filter(
                    image.foreignKeys.galleryColumn == gallery.lowercased() &&
                    image.foreignKeys.toolColumn == tool.lowercased() &&
                    image.foreignKeys.tabColumn == tab.lowercased() &&
                    image.foreignKeys.mapColumn == map.lowercased() &&
                    image.foreignKeys.gameColumn == game.lowercased()
                ),
                for: connection,
                emptyReason: "\(game)/\(map)/\(tab)/\(tool)/\(gallery) has 0 images associated with it. Aborting."
            )

            return SerializedImageModel(imageRow)
        } else {
            let imageRow = try Self.pickRandomRow(
                of: firstLevelImages,
                for: connection,
                emptyReason: "There are no images to pick from. Aborting."
            )

            return SerializedImageModel(imageRow)
        }
    }
}
