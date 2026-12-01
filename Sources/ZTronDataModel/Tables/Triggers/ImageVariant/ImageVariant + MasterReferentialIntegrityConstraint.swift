import Foundation
@preconcurrency import SQLite

extension ImageVariant {
    /// `master_referential_integrity_image_variant`: before an insert on `IMAGE_VARIANT`, the master must already be in
    /// `VISUAL_MEDIA`, under the same gallery, tool, tab, map and game.
    func makeMasterReferentialIntegrityConstraintTrigger(for dbConnection: Connection) throws {
        let imageVariant = DomainModel.imageVariant
        let image = DomainModel.visualMedia

        let isMaster = image.nameColumn == NEW[imageVariant.masterColumn]
        let sameGallery = image.foreignKeys.galleryColumn == NEW[imageVariant.foreignKeys.galleryColumn]
        let sameTool = image.foreignKeys.toolColumn == NEW[imageVariant.foreignKeys.toolColumn]
        let sameTab = image.foreignKeys.tabColumn == NEW[imageVariant.foreignKeys.tabColumn]
        let sameMap = image.foreignKeys.mapColumn == NEW[imageVariant.foreignKeys.mapColumn]
        let sameGame = image.foreignKeys.gameColumn == NEW[imageVariant.foreignKeys.gameColumn]

        let masterExists = image.table
            .filter(isMaster && sameGallery && sameTool && sameTab && sameMap && sameGame)
            .exists

        let createTriggerQuery = imageVariant.table.createTrigger(
            "master_referential_integrity_image_variant",
            ifNotExists: true,
            .before,
            .insert
        ) {
            caseWhen(
                !masterExists.condition,
                then: raise(.abort, "Attempted to add a new image variant before inserting master into \(image.tableName)")
            ).end
        }

        try dbConnection.run(createTriggerQuery)
    }
}
