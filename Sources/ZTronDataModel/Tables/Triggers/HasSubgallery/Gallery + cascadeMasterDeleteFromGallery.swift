import Foundation
@preconcurrency import SQLite

extension HasSubgallery {
    
    /// When a row from `GALLERY` is deleted, the matching gallery might or might not be a `slave`, a `master`, or both.
    ///
    /// -  if the deleted gallery was a `slave`, there exists a single `gallery` that could be its master, by design, and the relationship must be disposed.
    /// - if the deleted gallery was a `master`, it might have been a `master` for a whole subhierarchy, whose `slave`s need to be removed from `HAS-SUBGALLERY`
    ///     and from `GALLERY`.
    ///
    /// `HAS-SUBGALLERY` carries an explicit referential integrity constraint on its attributes (`slave`, `tool`, `tab`, `game`, `map`) referencing ``GALLERY``
    /// with an `ON DELETE CASCADE` clause.
    ///
    /// This entails that whenever a gallery that's a `slave` is deleted from `GALLERY`, all the rows where it appears as a `slave` (subgallery) get automatically removed.
    /// Though, this doesn't automatically fire the removal of all of its subhierarchy.
    ///
    /// To fire it, this trigger deletes from `GALLERY` all the entries where the deleted gallery appeared as a master
    ///
    /// - Example:
    /// Consider the following `GALLERY` table:
    ///
    /// ```
    ///     ('master', 'master', 'galleryPlaceholder', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals')
    ///     ('1,3,5-tera-nitra-phenol', '1,3,5-tera-nitra-phenol', 'galleryPlaceholder', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals');
    ///     ('phenol', 'phenol', 'galleryPlaceholder', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals');
    ///     ('phenosulphuric acid', 'phenosulphuric acid', 'galleryPlaceholder', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals')
    ///     ('1,3,5-tera-nitra-phenol-chemical', '1,3,5-tera-nitra-phenol', 'galleryPlaceholder', 'Infinite Warfare', 'Attack Of The Radioactive Thing', 'Easter Egg', 'chemicals');
    /// ```
    ///
    /// And the following `HAS_SUBGALLERY` table:
    ///
    /// ```
    ///     ('master', '1,3,5-tera-nitra-phenol', '0', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals');
    ///     ('1,3,5-tera-nitra-phenol', 'phenol', '0', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals');
    ///     ('1,3,5-tera-nitra-phenol', 'phenosulphuric acid', '1', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals');
    ///     ('1,3,5-tera-nitra-phenol', '1,3,5-tera-nitra-phenol-chemical', '2', 'infinite warfare', 'attack of the radioactive thing', 'easter egg', 'chemicals')
    /// ```
    ///
    /// Assume you ask to `DELETE` row `(1,3,5-tera-nitra-phenol)` from `GALLERY`. This would result in the automatic deletion of the row `('master', '1,3,5-tera-nitra-phenol')` from `HAS_SUBGALLERY`
    /// but the remaining rows that have `1,3,5-tera-nitra-phenol` as a `master` would persist, as well as their matching records in `GALLERY`
    ///
    /// The trigger runs after the delete, so it reads the key of the deleted gallery from `OLD` only: `HAS_SUBGALLERY` has no foreign
    /// key on `master`, so the rows that name the deleted gallery as their master are still there. Deleting each slave fires the trigger
    /// again (`recursive_triggers` is on), which removes the whole subtree.
    ///
    /// - Note: Databases created before schema version 1 have a version of this trigger that looks the deleted gallery up in `GALLERY`
    /// by name after it is gone, so it cascades to the slaves of the galleries with the same name in other tools or tabs and never to the
    /// deleted gallery's own slaves. `SchemaMigrator` replaces it.
    func makeCascadeMasterDeleteFromGalleryTrigger(for dbConnection: Connection) throws {
        let subgallery = DomainModel.subgallery
        let gallery = DomainModel.gallery

        let galleries = gallery.table
        let subgalleries = subgallery.table

        let masterIsDeleted = subgallery.masterColumn == OLD[gallery.nameColumn]
        let toolIsDeleted = subgallery.foreignKeys.toolColumn == OLD[gallery.foreignKeys.toolColumn]
        let tabIsDeleted = subgallery.foreignKeys.tabColumn == OLD[gallery.foreignKeys.tabColumn]
        let mapIsDeleted = subgallery.foreignKeys.mapColumn == OLD[gallery.foreignKeys.mapColumn]
        let gameIsDeleted = subgallery.foreignKeys.gameColumn == OLD[gallery.foreignKeys.gameColumn]

        // The slaves of the deleted gallery, as (name, tool, tab, map, game) keys of GALLERY.
        let slavesOfDeletedGallery = subgalleries
            .select(
                subgallery.slaveColumn,
                subgallery.foreignKeys.toolColumn,
                subgallery.foreignKeys.tabColumn,
                subgallery.foreignKeys.mapColumn,
                subgallery.foreignKeys.gameColumn
            )
            .filter(masterIsDeleted && toolIsDeleted && tabIsDeleted && mapIsDeleted && gameIsDeleted)

        let galleryKey = RowValue(
            gallery.nameColumn,
            gallery.foreignKeys.toolColumn,
            gallery.foreignKeys.tabColumn,
            gallery.foreignKeys.mapColumn,
            gallery.foreignKeys.gameColumn
        )

        let slaveIsDeleted = subgallery.slaveColumn == OLD[gallery.nameColumn]
        let isRelationshipWithItsMaster = slaveIsDeleted && toolIsDeleted && tabIsDeleted && mapIsDeleted && gameIsDeleted

        let createTriggerQuery = galleries.createTrigger(
            "cascade_master_delete_from_gallery",
            ifNotExists: true,
            .after,
            .delete
        ) {
            // Remove all the slaves of the deleted gallery from GALLERY
            galleries.filter(galleryKey.in(slavesOfDeletedGallery)).delete()

            // Remove the relationship between the deleted gallery and its master, if exists
            subgalleries.filter(isRelationshipWithItsMaster).delete()
        }

        try dbConnection.run(createTriggerQuery)
    }
}
