import Foundation
@preconcurrency import SQLite

extension VisualMedia {
    /// `cascade_master_rename_from_image`: after the name of a visual media changes, the `IMAGE_VARIANT` rows that name it
    /// as their master, under the same gallery, tool, tab, map and game, are updated to the new name.
    ///
    /// `IMAGE_VARIANT` has a foreign key on (`slave`, `gallery`, `tool`, `tab`, `map`, `game`) with `ON UPDATE CASCADE`,
    /// which keeps the rows where the renamed media is the slave, but none on `master`. Without this trigger, renaming a
    /// master (`DBMS.updateVisualMediaName`) would leave its variants pointing at a name that no longer exists: unreachable
    /// from the master, and deleted by `SchemaMigrator` as orphans.
    ///
    /// Added in schema version 1.
    func makeCascadeMasterRenameFromImageTrigger(for dbConnection: Connection) throws {
        let imageVariant = DomainModel.imageVariant
        let image = DomainModel.visualMedia

        let masterIsRenamed = imageVariant.masterColumn == OLD[image.nameColumn] &&
            imageVariant.foreignKeys.galleryColumn == OLD[image.foreignKeys.galleryColumn] &&
            imageVariant.foreignKeys.toolColumn == OLD[image.foreignKeys.toolColumn] &&
            imageVariant.foreignKeys.tabColumn == OLD[image.foreignKeys.tabColumn] &&
            imageVariant.foreignKeys.mapColumn == OLD[image.foreignKeys.mapColumn] &&
            imageVariant.foreignKeys.gameColumn == OLD[image.foreignKeys.gameColumn]

        let createTriggerQuery = image.table.createTrigger(
            "cascade_master_rename_from_image",
            ifNotExists: true,
            .after,
            .update(of: [image.nameColumn]),
            when: OLD[image.nameColumn] != NEW[image.nameColumn]
        ) {
            imageVariant.table.filter(masterIsRenamed).update(imageVariant.masterColumn <- NEW[image.nameColumn])
        }

        try dbConnection.run(createTriggerQuery)
    }
}
