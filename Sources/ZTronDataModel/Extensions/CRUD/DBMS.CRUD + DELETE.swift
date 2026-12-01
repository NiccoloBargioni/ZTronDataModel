import Foundation
import SQLite

public extension CRUD {
    
    @discardableResult static func deleteStudio(for dbConnection: Connection, studio: String) throws -> Int {
        let studioModel = DomainModel.studio
        
        return try dbConnection.run(
            studioModel.table.filter(studioModel.nameColumn == studio.lowercased()).delete()
        )
    }
    
    
    @discardableResult static func deleteGame(for dbConnection: Connection, game: String, studio: String) throws -> Int {
        let gameModel = DomainModel.game
        
        return try dbConnection.run(
            gameModel.table.filter(gameModel.nameColumn == game.lowercased() && gameModel.foreignKeys.studioColumn == studio.lowercased()).delete()
        )
    }
    
    // MARK: - OUTLINE
    @discardableResult static func deleteOutlineForImage(
        for dbConnection: Connection,
        image: String,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String
    ) throws -> Int {
        let outlineTable = DBMS.outline
        
        return try dbConnection.run(
            outlineTable.table.filter(
                outlineTable.foreignKeys.imageColumn == image.lowercased() &&
                outlineTable.foreignKeys.gameColumn == game.lowercased() &&
                outlineTable.foreignKeys.mapColumn == map.lowercased() &&
                outlineTable.foreignKeys.tabColumn == tab.lowercased() &&
                outlineTable.foreignKeys.toolColumn == tool.lowercased() &&
                outlineTable.foreignKeys.galleryColumn == gallery.lowercased()
            ).delete()
        )
    }
    
    
    // MARK: - BOUNDING CIRCLE
    @discardableResult static func deleteBoundingCircleForImage(
        for dbConnection: Connection,
        image: String,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String
    ) throws -> Int {
        let boundingCircleTable = DBMS.boundingCircle
        
        return try dbConnection.run(
            boundingCircleTable.table.filter(
                boundingCircleTable.foreignKeys.imageColumn == image.lowercased() &&
                boundingCircleTable.foreignKeys.gameColumn == game.lowercased() &&
                boundingCircleTable.foreignKeys.mapColumn == map.lowercased() &&
                boundingCircleTable.foreignKeys.tabColumn == tab.lowercased() &&
                boundingCircleTable.foreignKeys.toolColumn == tool.lowercased() &&
                boundingCircleTable.foreignKeys.galleryColumn == gallery.lowercased()
            ).delete()
        )
    }
    
    
    // MARK: - IMAGE
    /// Use this method only if you know what you're doing. This deletes the specified image from the first-level images of the specified gallery.
    ///
    /// - Parameter shouldDecreasePositions: If set to `true`, the positions of the images after the specified one are decreased by one, otherwise they're left untouched.
    ///
    /// - Note: Deleting an image cascading deletes all the associated overlays and variants
    /// - Note: Deleting an image could or not cascading decreasee by one all the other first level images' positions in the same gallery whose position is greater than that of the deleted image. If the reference was dangling then the updated model already had the new positions corrected, otherwise specify that decreasing is needed.
    /// - Returns: The number of deleted images if `shouldDecreasePositions` is `false`, the number of deleted images + the number of updated positions otherwise.
    ///
    /// - `VisualMedia(type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)`
    /// - `PK(name, gallery, tool, tab, map, game)`
    /// - `FK(gallery, tool, tab, map, game) REFERENCES GALLERY(name, tool, tab, map, game)`
    @discardableResult static func deleteFirstLevelImageForGallery(
        for dbConnection: Connection,
        image: String,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteFirstLevelImageForGalleryCounting(
            for: dbConnection,
            image: image,
            gallery: gallery,
            tool: tool,
            tab: tab,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    /// `deleted` is the number of entities the call deleted (a gallery or map counts with its whole subtree), `decremented`
    /// the number of peers whose position it decreased. A single-delete function returns `deleted + decremented`; a batch
    /// function returns the sum of `deleted`.
    private struct DeletionOutcome {
        let deleted: Int
        let decremented: Int

        static let none = DeletionOutcome(deleted: 0, decremented: 0)

        var total: Int {
            return deleted + decremented
        }
    }


    private static func deleteFirstLevelImageForGalleryCounting(
        for dbConnection: Connection,
        image: String,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        guard let positionOfImageToDelete = try Self.readImagePosition(
            for: dbConnection,
            image: image,
            game: game,
            map: map,
            tab: tab,
            tool: tool,
            gallery: gallery
        ) else {
            self.logger.warning("Attempted to read position of image to delete but no such image found.")
            return .none
        }

        let visualMediaTable = DBMS.visualMedia

        let findImageQuery = visualMediaTable.table.filter(
            visualMediaTable.nameColumn == image.lowercased() &&
            visualMediaTable.foreignKeys.gameColumn == game.lowercased() &&
            visualMediaTable.foreignKeys.mapColumn == map.lowercased() &&
            visualMediaTable.foreignKeys.tabColumn == tab.lowercased() &&
            visualMediaTable.foreignKeys.toolColumn == tool.lowercased() &&
            visualMediaTable.foreignKeys.galleryColumn == gallery.lowercased()
        )

        let deletedImagesCount = try dbConnection.run(findImageQuery.delete())

        guard shouldDecreasePositions else {
            return DeletionOutcome(deleted: deletedImagesCount, decremented: 0)
        }

        let numberOfDecrements = try Self.decrementPositionsForFirstLevelImagesInGallery(
            for: dbConnection,
            gallery: gallery,
            tool: tool,
            tab: tab,
            map: map,
            game: game,
            threshold: positionOfImageToDelete
        )

        return DeletionOutcome(deleted: deletedImagesCount, decremented: numberOfDecrements)
    }


    /// Use this method only if you know what you're doing. This deletes the specified variant from the variants of its master image.
    ///
    /// - Parameter shouldDecreasePositions: If set to `true`, the positions of the variants of the same master after the specified one are decreased by one, otherwise they're left untouched.
    ///
    /// - Note: Deleting an image cascading deletes all the associated overlays and variants
    /// - Returns: The number of deleted variants if `shouldDecreasePositions` is `false`, the number of deleted variants + the number of updated positions otherwise.
    ///
    /// - `VisualMedia(type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)`
    /// - `PK(name, gallery, tool, tab, map, game)`
    /// - `FK(gallery, tool, tab, map, game) REFERENCES GALLERY(name, tool, tab, map, game)`
    @discardableResult static func deleteImageVariant(
        for dbConnection: Connection,
        variant: String,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteImageVariantCounting(
            for: dbConnection,
            variant: variant,
            gallery: gallery,
            tool: tool,
            tab: tab,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteImageVariantCounting(
        for dbConnection: Connection,
        variant: String,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        func delete() throws -> Int {
            let visualMediaTable = DBMS.visualMedia

            return try dbConnection.run(
                visualMediaTable.table.filter(
                    visualMediaTable.nameColumn == variant.lowercased() &&
                    visualMediaTable.foreignKeys.gameColumn == game.lowercased() &&
                    visualMediaTable.foreignKeys.mapColumn == map.lowercased() &&
                    visualMediaTable.foreignKeys.tabColumn == tab.lowercased() &&
                    visualMediaTable.foreignKeys.toolColumn == tool.lowercased() &&
                    visualMediaTable.foreignKeys.galleryColumn == gallery.lowercased()
                ).delete()
            )
        }

        guard shouldDecreasePositions else {
            return DeletionOutcome(deleted: try delete(), decremented: 0)
        }

        guard let positionOfImageToDelete = try Self.readImagePosition(
            for: dbConnection,
            image: variant.lowercased(),
            game: game.lowercased(),
            map: map.lowercased(),
            tab: tab.lowercased(),
            tool: tool.lowercased(),
            gallery: gallery.lowercased()
        ) else {
            self.logger.warning("Attempted to read position of image to delete but no such image found.")
            return .none
        }

        var updatedPositionsCount: Int = 0
        if let masterImage = try Self.readImageMaster(
            for: dbConnection,
            slave: variant.lowercased(),
            game: game.lowercased(),
            map: map.lowercased(),
            tab: tab.lowercased(),
            tool: tool.lowercased(),
            gallery: gallery.lowercased()
        ) {
            updatedPositionsCount = try Self.decrementPositionsForVariantsOfMedia(
                for: dbConnection,
                parent: masterImage.getName(),
                gallery: gallery,
                tool: tool,
                tab: tab,
                map: map,
                game: game,
                threshold: positionOfImageToDelete
            )
        } else {
            Self.logger.error("Attempted to delete \(variant) as an image variant but no master was found. Deleting it without shifting any position.")
        }

        return DeletionOutcome(deleted: try delete(), decremented: updatedPositionsCount)
    }


    /// Allows the user to iterate through all the serialized first-level images for the specified gallery. This method deletes from the database all the entries for which the `shouldRemove` parametrer returns true
    ///
    /// - Returns: The number of deleted images.
    ///
    /// - `VisualMedia(type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)`
    /// - `PK(name, gallery, tool, tab, map, game)`
    /// - `FK(gallery, tool, tab, map, game) REFERENCES GALLERY(name, tool, tab, map, game)`
    @discardableResult static func batchDeleteFirstLevelImagesForGallery(
        for dbConnection: Connection,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false,
        shouldRemove: @escaping (any SerializedVisualMediaModel) -> Bool
    ) throws -> Int {
        if let firstLevelImages = try Self.readFirstLevelMasterImagesForGallery(
            for: dbConnection,
            game: game,
            map: map,
            tab: tab,
            tool: tool,
            gallery: gallery,
            options: [.medias]
        )[.medias] as? [any SerializedVisualMediaModel] {
            var deletedMediasCount: Int = 0

            for firstLevelMedia in firstLevelImages where shouldRemove(firstLevelMedia) {
                deletedMediasCount += try Self.deleteFirstLevelImageForGalleryCounting(
                    for: dbConnection,
                    image: firstLevelMedia.getName(),
                    gallery: gallery,
                    tool: tool,
                    tab: tab,
                    map: map,
                    game: game,
                    shouldDecreasePositions: shouldDecreasePositions
                ).deleted
            }

            return deletedMediasCount
        } else {
            Self.logger.warning("Attempted to process first-level images of \(gallery) in an attempt to delete some, but such gallery has no associated image. Aborting.")
            return 0
        }
    }


    /// Allows the user to iterate through all the serialized slave medias for the specified master. This method deletes from the database all the entries for which the `shouldRemove` parametrer returns true
    ///
    /// - Parameter shouldDecreasePositions: If set to `true`, the positions of the remaining variants of `master` are shifted to close the gaps.
    /// - Returns: The number of deleted variants.
    ///
    /// - `VisualMedia(type, extension, name, description, position, searchLabel, gallery, tool, tab, map, game)`
    /// - `PK(name, gallery, tool, tab, map, game)`
    /// - `FK(gallery, tool, tab, map, game) REFERENCES GALLERY(name, tool, tab, map, game)`
    @discardableResult static func batchDeleteFirstSlaveImagesForImage(
        for dbConnection: Connection,
        master: String,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false,
        shouldRemove: @escaping (any SerializedVisualMediaModel) -> Bool
    ) throws -> Int {
        let slaveImages = try Self.readAllVariants(
            for: dbConnection,
            master: master.lowercased(),
            game: game.lowercased(),
            map: map.lowercased(),
            tab: tab.lowercased(),
            tool: tool.lowercased(),
            gallery: gallery.lowercased()
        )

        var deletedMediasCount: Int = 0

        for slaveMedia in slaveImages where shouldRemove(slaveMedia) {
            deletedMediasCount += try Self.deleteImageVariantCounting(
                for: dbConnection,
                variant: slaveMedia.getName(),
                gallery: gallery,
                tool: tool,
                tab: tab,
                map: map,
                game: game,
                shouldDecreasePositions: shouldDecreasePositions
            ).deleted
        }

        return deletedMediasCount
    }


    // MARK: - GALLERIES

    /// Deletes the subtree rooted in `gallery`, root included, leaves first, so that every DELETE removes exactly one gallery
    /// (the `cascade_master_delete_from_gallery` trigger finds nothing left to cascade).
    ///
    /// - Returns: The number of deleted galleries.
    private static func deleteGalleryTree(
        for dbConnection: Connection,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String
    ) throws -> Int {
        let galleryTable = DBMS.gallery

        // Breadth-first, root first: reversed, every gallery is deleted before its master.
        let subtreeOfGallery = try Self.readSubgalleryTree(
            for: dbConnection,
            master: gallery.lowercased(),
            game: game.lowercased(),
            map: map.lowercased(),
            tab: tab.lowercased(),
            tool: tool.lowercased()
        )

        var deletedGalleriesCount: Int = 0

        for galleryToDelete in subtreeOfGallery.reversed() {
            deletedGalleriesCount += try dbConnection.run(
                galleryTable.table.filter(
                    galleryTable.nameColumn == galleryToDelete.getName() &&
                    galleryTable.foreignKeys.toolColumn == tool.lowercased() &&
                    galleryTable.foreignKeys.tabColumn == tab.lowercased() &&
                    galleryTable.foreignKeys.mapColumn == map.lowercased() &&
                    galleryTable.foreignKeys.gameColumn == game.lowercased()
                ).delete()
            )
        }

        return deletedGalleriesCount
    }


    /// Deletes the specified gallery from the tool, along with all the subtree rooted in it. If `shouldDecreasePositions` is set to `true`, all the peer galleries whose position is greater than that of the deleted gallery are shifted back by one.
    ///
    /// - Note: If `gallery` turns out to be a subgallery, it's deleted as such (see `deleteSubgalleryFromTool`), without shifting its peers.
    /// - Returns: The number of deleted galleries (the whole subtree) + the number of updated positions.
    ///
    /// - `GALLERY(name, position, assetsImageName, tool, tab, map, game)`
    /// - `PK(name, tool, tab, map, game)`
    /// - `FK(tool, tab, map, game) REFERENCES TOOL(name, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult static func deleteFirstLevelGalleryForTool(
        for dbConnection: Connection,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteFirstLevelGalleryForToolCounting(
            for: dbConnection,
            gallery: gallery,
            tool: tool,
            tab: tab,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteFirstLevelGalleryForToolCounting(
        for dbConnection: Connection,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        if let master = try Self.readMasterForGallery(
            for: dbConnection,
            gallery: gallery,
            game: game,
            map: map,
            tab: tab,
            tool: tool
        ) {
            return try Self.deleteSubgalleryFromToolCounting(
                for: dbConnection,
                master: master.getName(),
                gallery: gallery,
                tool: tool,
                tab: tab,
                map: map,
                game: game,
                shouldDecreasePositions: false
            )
        }

        var decreasedPositionsCount: Int = 0

        if shouldDecreasePositions {
            guard let posOfGalleryToDelete = try Self.readGalleryPosition(
                for: dbConnection,
                gallery: gallery,
                game: game,
                map: map,
                tab: tab,
                tool: tool
            ) else {
                Self.logger.warning("Attempted to delete gallery named \(gallery) but no such gallery was found. Aborting")
                return .none
            }

            decreasedPositionsCount = try Self.decrementPositionsForFirstLevelGalleriesInTool(
                for: dbConnection,
                tool: tool,
                tab: tab,
                map: map,
                game: game,
                threshold: posOfGalleryToDelete
            )
        }

        let deletedGalleriesCount = try Self.deleteGalleryTree(
            for: dbConnection,
            gallery: gallery,
            tool: tool,
            tab: tab,
            map: map,
            game: game
        )

        return DeletionOutcome(deleted: deletedGalleriesCount, decremented: decreasedPositionsCount)
    }


    /// Deletes the specified gallery from the subtree rooted in its master, along with all the subtree rooted in it. If `shouldDecreasePositions` is set to `true`, all the peer galleries whose position is greater than that of the deleted gallery are shifted back by one.
    ///
    /// - Parameter master: If the master is known you can provide it to save time complexity otherwise it is fetched from db.
    /// - Note: If `master` is `nil` and `gallery` has no master, it's deleted as a first-level gallery.
    /// - Returns: The number of deleted galleries (the whole subtree) + the number of updated positions.
    ///
    /// - `GALLERY(name, position, assetsImageName, tool, tab, map, game)`
    /// - `PK(name, tool, tab, map, game)`
    /// - `FK(tool, tab, map, game) REFERENCES TOOL(name, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult static func deleteSubgalleryFromTool(
        for dbConnection: Connection,
        master: String? = nil,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteSubgalleryFromToolCounting(
            for: dbConnection,
            master: master,
            gallery: gallery,
            tool: tool,
            tab: tab,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteSubgalleryFromToolCounting(
        for dbConnection: Connection,
        master: String?,
        gallery: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        let masterName: String

        if let master = master {
            masterName = master
        } else if let fetchedMasterModel = try Self.readMasterForGallery(
            for: dbConnection,
            gallery: gallery,
            game: game,
            map: map,
            tab: tab,
            tool: tool
        ) {
            masterName = fetchedMasterModel.getName()
        } else {
            return try Self.deleteFirstLevelGalleryForToolCounting(
                for: dbConnection,
                gallery: gallery,
                tool: tool,
                tab: tab,
                map: map,
                game: game,
                shouldDecreasePositions: shouldDecreasePositions
            )
        }

        var decreasedPositionsCount: Int = 0

        if shouldDecreasePositions {
            guard let posOfGalleryToDelete = try Self.readGalleryPosition(
                for: dbConnection,
                gallery: gallery,
                game: game,
                map: map,
                tab: tab,
                tool: tool
            ) else {
                Self.logger.warning("Attempted to delete gallery named \(gallery) but no such gallery was found. Aborting")
                return .none
            }

            decreasedPositionsCount = try Self.decrementPositionsForImmediateSubgalleriesOfMaster(
                for: dbConnection,
                parent: masterName,
                tool: tool,
                tab: tab,
                map: map,
                game: game,
                threshold: posOfGalleryToDelete
            )
        }

        let deletedGalleriesCount = try Self.deleteGalleryTree(
            for: dbConnection,
            gallery: gallery,
            tool: tool,
            tab: tab,
            map: map,
            game: game
        )

        return DeletionOutcome(deleted: deletedGalleriesCount, decremented: decreasedPositionsCount)
    }


    /// Deletes the first-level galleries of the tool for which `shouldRemove` returns `true`, each along with all the subtree rooted in it. If `shouldDecreasePositions` is set to `true`, the remaining first-level galleries are shifted to close the gaps.
    ///
    /// - Returns: The number of deleted galleries, subtrees included.
    ///
    /// - `GALLERY(name, position, assetsImageName, tool, tab, map, game)`
    /// - `PK(name, tool, tab, map, game)`
    /// - `FK(tool, tab, map, game) REFERENCES TOOL(name, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult static func batchDeleteFirstLevelGalleryForTool(
        for dbConnection: Connection,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldRemove: (SerializedGalleryModel) -> Bool,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        if let firstLevelOfGalleries = try Self.readFirstLevelOfGalleriesForTool(
            for: dbConnection,
            game: game,
            map: map,
            tab: tab,
            tool: tool,
            options: [.galleries]
        )[.galleries] as? [SerializedGalleryModel] {
            var deletedGalleriesCount: Int = 0

            for gallery in firstLevelOfGalleries where shouldRemove(gallery) {
                deletedGalleriesCount += try Self.deleteFirstLevelGalleryForToolCounting(
                    for: dbConnection,
                    gallery: gallery.getName(),
                    tool: tool,
                    tab: tab,
                    map: map,
                    game: game,
                    shouldDecreasePositions: shouldDecreasePositions
                ).deleted
            }

            return deletedGalleriesCount
        } else {
            throw SQLQueryError.readError(reason: "Attempted to read first level of galleries for \(tool) but failed")
        }
    }



    /// Deletes the immediate subgalleries of `master` for which `shouldRemove` returns `true`, each along with all the subtree rooted in it. If `shouldDecreasePositions` is set to `true`, the remaining subgalleries of `master` are shifted to close the gaps.
    ///
    /// - Returns: The number of deleted galleries, subtrees included.
    ///
    /// - `GALLERY(name, position, assetsImageName, tool, tab, map, game)`
    /// - `PK(name, tool, tab, map, game)`
    /// - `FK(tool, tab, map, game) REFERENCES TOOL(name, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult static func batchDeleteSubgalleriesOfMasterForTool(
        for dbConnection: Connection,
        master: String,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldRemove: (SerializedGalleryModel) -> Bool,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        if let immediateSubgalleriesOfMaster = try Self.readFirstLevelOfSubgalleriesForGallery(
            for: dbConnection,
            game: game,
            map: map,
            tab: tab,
            tool: tool,
            gallery: master,
            options: [.galleries]
        )[.galleries] as? [SerializedGalleryModel] {
            var deletedGalleriesCount: Int = 0

            for gallery in immediateSubgalleriesOfMaster where shouldRemove(gallery) {
                deletedGalleriesCount += try Self.deleteSubgalleryFromToolCounting(
                    for: dbConnection,
                    master: master,
                    gallery: gallery.getName(),
                    tool: tool,
                    tab: tab,
                    map: map,
                    game: game,
                    shouldDecreasePositions: shouldDecreasePositions
                ).deleted
            }

            return deletedGalleriesCount
        } else {
            throw SQLQueryError.readError(reason: "Attempted to read first level of subgalleries for \(master) in \(tool) but failed")
        }
    }

    // MARK: - TOOL
    /// - Returns: The number of deleted tools if `shouldDecreasePositions` is `false`, the number of deleted tools + the number of updated positions otherwise.
    ///
    /// - `TOOL(name, position, assetsImageName, tab, map, game)`
    /// - `PK(name, tab, map, game)`
    /// - `FK(tab, map, game) REFERENCES TAB(name, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult internal static func deleteTool(
        for dbConnection: Connection,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteToolCounting(
            for: dbConnection,
            tool: tool,
            tab: tab,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteToolCounting(
        for dbConnection: Connection,
        tool: String,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        let toolTable = DBMS.tool

        func delete() throws -> Int {
            let findToolQuery = toolTable.table.filter(
                toolTable.nameColumn == tool.lowercased() &&
                toolTable.foreignKeys.tabColumn == tab.lowercased() &&
                toolTable.foreignKeys.mapColumn == map.lowercased() &&
                toolTable.foreignKeys.gameColumn == game.lowercased()
            )

            return try dbConnection.run(findToolQuery.delete())
        }

        guard shouldDecreasePositions else {
            return DeletionOutcome(deleted: try delete(), decremented: 0)
        }

        guard let position = try Self.readToolPosition(
            for: dbConnection,
            tool: tool,
            game: game,
            map: map,
            tab: tab
        ) else {
            throw SQLQueryError.readError(reason: "Attempted to delete a tool but could not find its position.")
        }

        let decreasedToolsPositionsCount = try Self.decrementPositionsForToolsOfTab(
            for: dbConnection,
            tab: tab,
            map: map,
            game: game,
            threshold: position
        )

        return DeletionOutcome(deleted: try delete(), decremented: decreasedToolsPositionsCount)
    }


    /// - Returns: The number of deleted tools.
    ///
    /// - `TOOL(name, position, assetsImageName, tab, map, game)`
    /// - `PK(name, tab, map, game)`
    /// - `FK(tab, map, game) REFERENCES TAB(name, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult static func batchDeleteToolsForTab(
        for dbConnection: Connection,
        tab: String,
        map: String,
        game: String,
        shouldRemove: (SerializedToolModel) -> Bool,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        let toolsForThisTab = try Self.readToolsForTab(
            for: dbConnection,
            game: game,
            map: map,
            tab: tab
        )

        var deletedToolsCount: Int = 0

        for toolModel in toolsForThisTab where shouldRemove(toolModel) {
            deletedToolsCount += try Self.deleteToolCounting(
                for: dbConnection,
                tool: toolModel.getName(),
                tab: tab,
                map: map,
                game: game,
                shouldDecreasePositions: shouldDecreasePositions
            ).deleted
        }

        return deletedToolsCount
    }


    // MARK: - TABS
    /// - Returns: The number of deleted tabs if `shouldDecreasePositions` is `false`, the number of deleted tabs + the number of updated positions otherwise.
    ///
    /// - `TAB(name, position, iconName, map, game)`
    /// - `PK(name, map, game)`
    /// - `FK(map, game) REFERENCES MAP(name, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult internal static func deleteTab(
        for dbConnection: Connection,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteTabCounting(
            for: dbConnection,
            tab: tab,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteTabCounting(
        for dbConnection: Connection,
        tab: String,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        let tabTable = DBMS.tab

        func delete() throws -> Int {
            let findTabQuery = tabTable.table.filter(
                tabTable.nameColumn == tab.lowercased() &&
                tabTable.foreignKeys.mapColumn == map.lowercased() &&
                tabTable.foreignKeys.gameColumn == game.lowercased()
            )

            return try dbConnection.run(findTabQuery.delete())
        }

        guard shouldDecreasePositions else {
            return DeletionOutcome(deleted: try delete(), decremented: 0)
        }

        guard let position = try Self.readTabPosition(
            for: dbConnection,
            game: game,
            map: map,
            tab: tab
        ) else {
            throw SQLQueryError.readError(reason: "Attempted to delete a tab but could not find its position.")
        }

        let decreasedPositionsCount = try Self.decrementPositionsForTabsInMap(
            for: dbConnection,
            map: map,
            game: game,
            threshold: position
        )

        return DeletionOutcome(deleted: try delete(), decremented: decreasedPositionsCount)
    }


    /// - Returns: The number of deleted tabs.
    ///
    /// - `TAB(name, position, iconName, map, game)`
    /// - `PK(name, map, game)`
    /// - `FK(map, game) REFERENCES MAP(name, game) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult static func batchDeleteTabsForMap(
        for dbConnection: Connection,
        map: String,
        game: String,
        shouldRemove: (SerializedTabModel) -> Bool,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        let tabsForThisMap = try Self.readTabsForMap(
            for: dbConnection,
            game: game,
            map: map
        )

        var deletedTabsCount: Int = 0

        for tabModel in tabsForThisMap where shouldRemove(tabModel) {
            deletedTabsCount += try Self.deleteTabCounting(
                for: dbConnection,
                tab: tabModel.getName(),
                map: map,
                game: game,
                shouldDecreasePositions: shouldDecreasePositions
            ).deleted
        }

        return deletedTabsCount
    }

    // MARK: - MAPS
    /// Deletes the specified map along with all the submaps rooted in it, without shifting any position.
    ///
    /// - Returns: The number of deleted maps.
    ///
    /// - `MAP(name, position, assetsImageName, game)`
    /// - `PK(name, game)`
    /// - `FK(game) REFERENCES GAME(name) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult internal static func deleteMap(
        for dbConnection: Connection,
        map: String,
        game: String
    ) throws -> Int {
        return try Self.deleteMapTree(for: dbConnection, map: map, game: game)
    }


    /// Deletes the subtree of maps rooted in `map`, root included, leaves first.
    ///
    /// - Returns: The number of deleted maps.
    private static func deleteMapTree(
        for dbConnection: Connection,
        map: String,
        game: String
    ) throws -> Int {
        let mapTable = DBMS.map

        // Breadth-first, root first: reversed, every map is deleted before its master.
        let subtreeOfMap = try Self.readSubmapsTree(
            for: dbConnection,
            master: map.lowercased(),
            game: game.lowercased()
        )

        var deletedMapsCount: Int = 0

        for mapToDelete in subtreeOfMap.reversed() {
            deletedMapsCount += try dbConnection.run(
                mapTable.table.filter(
                    mapTable.nameColumn == mapToDelete.getName() &&
                    mapTable.foreignKeys.gameColumn == game.lowercased()
                ).delete()
            )
        }

        return deletedMapsCount
    }

    /// Deletes the specified first-level map along with all the submaps rooted in it.
    ///
    /// - Returns: The number of deleted maps (the whole subtree) + the number of updated positions.
    ///
    /// - `MAP(name, position, assetsImageName, game)`
    /// - `PK(name, game)`
    /// - `FK(game) REFERENCES GAME(name) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult internal static func deleteFirstLevelMap(
        for dbConnection: Connection,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteFirstLevelMapCounting(
            for: dbConnection,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteFirstLevelMapCounting(
        for dbConnection: Connection,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        guard shouldDecreasePositions else {
            return DeletionOutcome(deleted: try Self.deleteMapTree(for: dbConnection, map: map, game: game), decremented: 0)
        }

        guard let position = try Self.readMapPosition(
            for: dbConnection,
            game: game,
            map: map
        ) else {
            throw SQLQueryError.readError(reason: "Attempted to delete a map but could not find its position.")
        }

        let decrementsCount: Int = try Self.decrementPositionsForFirstLevelMapsInGame(
            for: dbConnection,
            game: game,
            threshold: position
        )

        return DeletionOutcome(
            deleted: try Self.deleteMapTree(for: dbConnection, map: map, game: game),
            decremented: decrementsCount
        )
    }


    /// Deletes the specified submap along with all the submaps rooted in it.
    ///
    /// - Returns: The number of deleted maps (the whole subtree) + the number of updated positions, or `0` if `map` has no master.
    ///
    /// - `MAP(name, position, assetsImageName, game)`
    /// - `PK(name, game)`
    /// - `FK(game) REFERENCES GAME(name) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult internal static func deleteSubmapOfMap(
        for dbConnection: Connection,
        map: String,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteSubmapOfMapCounting(
            for: dbConnection,
            map: map,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteSubmapOfMapCounting(
        for dbConnection: Connection,
        map: String,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        guard let masterOfThisMap = try Self.readMapMaster(for: dbConnection, map: map, game: game) else {
            Self.logger.error("Attempted to delete immediate submap of map but couldn't find its master")
            return .none
        }

        guard shouldDecreasePositions else {
            return DeletionOutcome(deleted: try Self.deleteMapTree(for: dbConnection, map: map, game: game), decremented: 0)
        }

        guard let position = try Self.readMapPosition(
            for: dbConnection,
            game: game,
            map: map
        ) else {
            throw SQLQueryError.readError(reason: "Attempted to delete a submap but could not find its position.")
        }

        let numberOfDecrements: Int = try Self.decrementPositionsForSubmapsOfMaster(
            for: dbConnection,
            master: masterOfThisMap.getName(),
            game: game,
            threshold: position
        )

        return DeletionOutcome(
            deleted: try Self.deleteMapTree(for: dbConnection, map: map, game: game),
            decremented: numberOfDecrements
        )
    }


    /// - `MAP(name, position, assetsImageName, game)`
    /// - `PK(name, game)`
    /// - `FK(game) REFERENCES GAME(name) ON DELETE CASCADE ON UPDATE CASCADE`
    static func batchDeleteFirstLevelMapsForGame(
        for dbConnection: Connection,
        game: String,
        shouldRemove: (SerializedMapModel) -> Bool,
        shouldDecreasePositions: Bool = false
    ) throws -> Void {
        guard let firstLevelMapsForThisGame = (try Self.readAllMaps(
            for: dbConnection,
            game: game,
            limitToFirstLevelMasters: true
        )[.maps] as? [SerializedMapModel]) else {
            throw SQLQueryError.readError(reason: "Attempted but failed to read list of first-level maps for game \(game)")
        }

        for mapModel in firstLevelMapsForThisGame where shouldRemove(mapModel) {
            try Self.deleteFirstLevelMap(
                for: dbConnection,
                map: mapModel.getName(),
                game: game,
                shouldDecreasePositions: shouldDecreasePositions
            )
        }
    }


    /// - `MAP(name, position, assetsImageName, game)`
    /// - `PK(name, game)`
    /// - `FK(game) REFERENCES GAME(name) ON DELETE CASCADE ON UPDATE CASCADE`
    static func batchDeleteFirstLevelSubmapsForMap(
        for dbConnection: Connection,
        master: String,
        game: String,
        shouldRemove: (SerializedMapModel) -> Bool,
        shouldDecreasePositions: Bool = false
    ) throws -> Void {
        guard let firstLevelSlavesOfMap = (try Self.readAllSubmaps(
            for: dbConnection,
            master: master,
            game: game,
            limitToFirstLevelMasters: true
        )[.maps] as? [SerializedMapModel]) else {
            throw SQLQueryError.readError(reason: "Attempted but failed to read list of first-level submaps of \(master) for game \(game)")
        }

        for mapModel in firstLevelSlavesOfMap where shouldRemove(mapModel) {
            try Self.deleteSubmapOfMap(
                for: dbConnection,
                map: mapModel.getName(),
                game: game,
                shouldDecreasePositions: shouldDecreasePositions
            )
        }
    }

    // MARK: - GAME
    /// - Parameter shouldDecreasePositions: If set to `true`, the games of the same studio after the deleted one are shifted back by one.
    /// - Returns: The number of deleted games if `shouldDecreasePositions` is `false`, the number of deleted games + the number of updated positions otherwise.
    @discardableResult internal static func deleteGame(
        for dbConnection: Connection,
        game: String,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        return try Self.deleteGameCounting(
            for: dbConnection,
            game: game,
            shouldDecreasePositions: shouldDecreasePositions
        ).total
    }


    private static func deleteGameCounting(
        for dbConnection: Connection,
        game: String,
        shouldDecreasePositions: Bool
    ) throws -> DeletionOutcome {
        let gameTable = DBMS.game

        func delete() throws -> Int {
            let findGameQuery = gameTable.table.filter(
                gameTable.nameColumn == game.lowercased()
            )

            return try dbConnection.run(findGameQuery.delete())
        }

        guard shouldDecreasePositions else {
            return DeletionOutcome(deleted: try delete(), decremented: 0)
        }

        let findGameQuery = gameTable.table
            .select(gameTable.positionColumn, gameTable.foreignKeys.studioColumn)
            .filter(gameTable.nameColumn == game.lowercased())

        guard let gameRow = try dbConnection.readAll(findGameQuery).first else {
            throw SQLQueryError.readError(reason: "Attempted to delete a game but could not find its position.")
        }

        let decreasedPositionsCount: Int = try Self.decrementPositionsForGames(
            for: dbConnection,
            studio: gameRow[gameTable.foreignKeys.studioColumn],
            threshold: gameRow[gameTable.positionColumn]
        )

        return DeletionOutcome(deleted: try delete(), decremented: decreasedPositionsCount)
    }


    /// - Returns: The number of deleted games.
    ///
    /// - `GAME(name, position, studio)`
    /// - `PK(name)`
    /// - `FK(studio) REFERENCES STUDIO(name) ON DELETE CASCADE ON UPDATE CASCADE`
    @discardableResult static func batchDeleteGames(
        for dbConnection: Connection,
        shouldRemove: (SerializedGameModel) -> Bool,
        shouldDecreasePositions: Bool = false
    ) throws -> Int {
        guard let games = (try Self.readAllGames(
            for: dbConnection,
            options: [.games]
        )[.games] as? [SerializedGameModel]) else {
            throw SQLQueryError.readError(reason: "Attempted but failed to read list of all games")
        }

        var deletedGamesCount: Int = 0

        for gameModel in games where shouldRemove(gameModel) {
            deletedGamesCount += try Self.deleteGameCounting(
                for: dbConnection,
                game: gameModel.getName(),
                shouldDecreasePositions: shouldDecreasePositions
            ).deleted
        }

        return deletedGamesCount
    }
}
