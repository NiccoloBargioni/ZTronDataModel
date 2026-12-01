import Foundation
@preconcurrency import SQLite

extension HasSubgallery {
    /// `cascade_master_rename_from_gallery`: after the name of a gallery changes, the `HAS_SUBGALLERY` rows that name it as
    /// their master, under the same tool, tab, map and game, are updated to the new name.
    ///
    /// `HAS_SUBGALLERY` has a foreign key on (`slave`, `tool`, `tab`, `map`, `game`) with `ON UPDATE CASCADE`, which keeps the
    /// rows where the renamed gallery is the slave, but none on `master`. Without this trigger, renaming a master
    /// (`DBMS.updateGalleryName`) would leave its subgalleries pointing at a name that no longer exists: unreachable from
    /// the master, and deleted by `SchemaMigrator` as orphans.
    ///
    /// Added in schema version 1.
    func makeCascadeMasterRenameFromGalleryTrigger(for dbConnection: Connection) throws {
        let subgallery = DomainModel.subgallery
        let gallery = DomainModel.gallery

        let masterIsRenamed = subgallery.masterColumn == OLD[gallery.nameColumn] &&
            subgallery.foreignKeys.toolColumn == OLD[gallery.foreignKeys.toolColumn] &&
            subgallery.foreignKeys.tabColumn == OLD[gallery.foreignKeys.tabColumn] &&
            subgallery.foreignKeys.mapColumn == OLD[gallery.foreignKeys.mapColumn] &&
            subgallery.foreignKeys.gameColumn == OLD[gallery.foreignKeys.gameColumn]

        let createTriggerQuery = gallery.table.createTrigger(
            "cascade_master_rename_from_gallery",
            ifNotExists: true,
            .after,
            .update(of: [gallery.nameColumn]),
            when: OLD[gallery.nameColumn] != NEW[gallery.nameColumn]
        ) {
            subgallery.table.filter(masterIsRenamed).update(subgallery.masterColumn <- NEW[gallery.nameColumn])
        }

        try dbConnection.run(createTriggerQuery)
    }
}
