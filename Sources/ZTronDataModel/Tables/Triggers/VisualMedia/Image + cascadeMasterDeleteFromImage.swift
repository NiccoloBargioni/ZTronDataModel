import Foundation
@preconcurrency import SQLite

extension VisualMedia {
    
    /// When a row from `VISUAL MEDIA` is deleted, the matching gallery might or might not be a `slave`, a `master`, or both.
    ///
    /// -  if the deleted image was a `slave`, there exists a single `image` that could be its `master`, by design, and the relationship must be disposed.
    /// - if the deleted image was a `master`, it might have been a `master` for a whole subhierarchy, whose `slave`s need to be removed from `IMAGE_VARIANT`
    ///     and from `IMAGE`.
    ///
    /// `IMAGE_VARIANT` carries an explicit referential integrity constraint on its attributes (`slave`, `tool`, `tab`, `game`, `map`) referencing `GALLERY`
    /// with an `ON DELETE CASCADE` clause.
    ///
    /// This entails that whenever an image that's a `slave` is deleted from `IMAGE`, all the rows where it appears as a `slave` (image variants) get automatically removed.
    /// Though, this doesn't automatically fire the removal of all of its subhierarchy.
    ///
    /// To fire it, this trigger deletes from `IMAGE` all the entries where the deleted image appeared as a `master`
    ///
    /// - Example:
    /// Consider the following `IMAGE` table:
    /// ```
    ///     ('RITR_BelowTableFirstFloor', 'yadayada', 0, 'a search label', 'master', 'puppet strings', 'music', 'rave in the redwoods', 'infinite warfare');
    ///     ('RITR_BelowTableFirstFloorZoom', 'yadayada', 0, 'a search label', 'master', 'puppet strings', 'music', 'rave in the redwoods', 'infinite warfare');
    ///     ('RITR_BelowTableFirstFloorRave', 'yadayada', 0, 'a search label', 'master', 'puppet strings', 'music', 'rave in the redwoods', 'infinite warfare');
    ///     ('RITR_BelowTableFirstFloorRaveZoom', 'yadayada', 0, 'a search label', 'master', 'puppet strings', 'music', 'rave in the redwoods', 'infinite warfare')
    /// ```
    ///
    /// And the following `IMAGE_VARIANT` table:
    /// ```
    ///     ('RITR_BelowTableFirstFloor', 'RITR_BelowTableFirstFloorZoom', 'zoom', 'glass', NULL, NULL, NULL, NULL, 'puppet strings', 'music', 'rave in the redwoods', 'infinite warfare');
    ///     ('RITR_BelowTableFirstFloor', 'RITR_BelowTableFirstFloorRave', 'rave', 'fire', NULL, NULL, NULL, NULL, 'puppet strings', 'music', 'rave in the redwoods', 'infinite warfare');
    ///     ('RITR_BelowTableFirstFloorRave', 'RITR_BelowTableFirstFloorRaveZoom', 'zoom', 'glass', NULL, NULL, NULL, NULL, 'puppet strings', 'music', 'rave in the redwoods', 'infinite warfare');
    /// ```
    ///
    /// Assume you ask to `DELETE` row `(RITR_BelowTableFirstFloorRave)` from `IMAGE`. This would result in the automatic deletion of the row
    /// `('RITR_BelowTableFirstFloor', 'RITR_BelowTableFirstFloorRave')` from `IMAGE_VARIANT` but the remaining rows that have
    /// `RITR_BelowTableFirstFloorRave` as a `master` would persist, as well as their matching records in `IMAGE`
    ///
    /// The trigger runs after the delete, so it reads the key of the deleted image from `OLD` only: `IMAGE_VARIANT` has no foreign
    /// key on `master`, so the rows that name the deleted image as their master are still there. Deleting each slave fires the trigger
    /// again (`recursive_triggers` is on), which removes the whole subtree.
    ///
    /// - Note: Databases created before schema version 1 have a version of this trigger that looks the deleted image up in
    /// `VISUAL_MEDIA` by name after it is gone, so it cascades to the slaves of the images with the same name in other galleries,
    /// tools or tabs and never to the deleted image's own slaves. `SchemaMigrator` replaces it.
    func makeCascadeMasterDeleteFromImageTrigger(for dbConnection: Connection) throws {
        let imageVariant = DomainModel.imageVariant
        let image = DomainModel.visualMedia

        let images = image.table
        let variants = imageVariant.table

        let masterIsDeleted = imageVariant.masterColumn == OLD[image.nameColumn]
        let galleryIsDeleted = imageVariant.foreignKeys.galleryColumn == OLD[image.foreignKeys.galleryColumn]
        let toolIsDeleted = imageVariant.foreignKeys.toolColumn == OLD[image.foreignKeys.toolColumn]
        let tabIsDeleted = imageVariant.foreignKeys.tabColumn == OLD[image.foreignKeys.tabColumn]
        let mapIsDeleted = imageVariant.foreignKeys.mapColumn == OLD[image.foreignKeys.mapColumn]
        let gameIsDeleted = imageVariant.foreignKeys.gameColumn == OLD[image.foreignKeys.gameColumn]

        // The slaves of the deleted image, as (name, gallery, tool, tab, map, game) keys of VISUAL_MEDIA.
        let slavesOfDeletedImage = variants
            .select(
                imageVariant.slaveColumn,
                imageVariant.foreignKeys.galleryColumn,
                imageVariant.foreignKeys.toolColumn,
                imageVariant.foreignKeys.tabColumn,
                imageVariant.foreignKeys.mapColumn,
                imageVariant.foreignKeys.gameColumn
            )
            .filter(masterIsDeleted && galleryIsDeleted && toolIsDeleted && tabIsDeleted && mapIsDeleted && gameIsDeleted)

        let imageKey = RowValue(
            image.nameColumn,
            image.foreignKeys.galleryColumn,
            image.foreignKeys.toolColumn,
            image.foreignKeys.tabColumn,
            image.foreignKeys.mapColumn,
            image.foreignKeys.gameColumn
        )

        let slaveIsDeleted = imageVariant.slaveColumn == OLD[image.nameColumn]
        let isRelationshipWithItsMaster = slaveIsDeleted && galleryIsDeleted && toolIsDeleted &&
            tabIsDeleted && mapIsDeleted && gameIsDeleted

        let createTriggerQuery = images.createTrigger(
            "cascade_master_delete_from_image",
            ifNotExists: true,
            .after,
            .delete
        ) {
            // Remove all the slaves of the deleted image from VISUAL_MEDIA
            images.filter(imageKey.in(slavesOfDeletedImage)).delete()

            // Remove the relationship between the deleted image and its master, if exists
            variants.filter(isRelationshipWithItsMaster).delete()
        }

        try dbConnection.run(createTriggerQuery)
    }
}
