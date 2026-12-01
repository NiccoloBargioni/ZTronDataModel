import Foundation
@preconcurrency import SQLite

extension VisualMedia {
    /// `forbid_attaching_image_to_master`: before an insert on `VISUAL_MEDIA`, the gallery of the new row must not be
    /// the master of any subgallery under the same tool, tab, map and game.
    ///
    /// - Note: Databases created before schema version 1 have a version of this trigger that compares the gallery name
    /// only, so it also refuses an image in a gallery whose namesake in another tool, tab, map or game is a master.
    /// `SchemaMigrator` replaces it.
    func makeForbidAttachingImageToMasterTrigger(for dbConnection: Connection) throws {
        let subgallery = DomainModel.subgallery
        let image = DomainModel.visualMedia

        let S = subgallery.table.alias("S")

        let galleryIsMaster = S
            .filter(
                S[subgallery.masterColumn] == NEW[image.foreignKeys.galleryColumn] &&
                S[subgallery.foreignKeys.toolColumn] == NEW[image.foreignKeys.toolColumn] &&
                S[subgallery.foreignKeys.tabColumn] == NEW[image.foreignKeys.tabColumn] &&
                S[subgallery.foreignKeys.mapColumn] == NEW[image.foreignKeys.mapColumn] &&
                S[subgallery.foreignKeys.gameColumn] == NEW[image.foreignKeys.gameColumn]
            )
            .exists

        let createTriggerQuery = image.table.createTrigger(
            "forbid_attaching_image_to_master",
            ifNotExists: true,
            .before,
            .insert
        ) {
            caseWhen(
                galleryIsMaster.condition,
                then: raise(.abort, "Attempting to attach an image to a master gallery, on insert on table \(image.tableName)")
            ).end
        }

        try dbConnection.run(createTriggerQuery)
    }
}
