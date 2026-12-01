import Foundation
@preconcurrency import SQLite

extension HasSubgallery {
    /// `forbid_master_containing_images`: before an insert on `HAS_SUBGALLERY`, the master must not have any visual media.
    /// The master is the gallery named `NEW.master` under the tool, tab, map and game of the new row.
    ///
    /// - Note: Databases created before schema version 1 have a version of this trigger that compares the gallery name
    /// only, so it also refuses a master whose namesake in another tool, tab, map or game has visual media.
    /// `SchemaMigrator` replaces it.
    func makeForbidMasterContainingImagesTrigger(for dbConnection: Connection) throws {
        let subgallery = DomainModel.subgallery
        let visualMedia = DomainModel.visualMedia

        let I = visualMedia.table.alias("I")

        let masterHasMedia = I
            .filter(
                I[visualMedia.foreignKeys.galleryColumn] == NEW[subgallery.masterColumn] &&
                I[visualMedia.foreignKeys.toolColumn] == NEW[subgallery.foreignKeys.toolColumn] &&
                I[visualMedia.foreignKeys.tabColumn] == NEW[subgallery.foreignKeys.tabColumn] &&
                I[visualMedia.foreignKeys.mapColumn] == NEW[subgallery.foreignKeys.mapColumn] &&
                I[visualMedia.foreignKeys.gameColumn] == NEW[subgallery.foreignKeys.gameColumn]
            )
            .exists

        let createTriggerQuery = subgallery.table.createTrigger(
            "forbid_master_containing_images",
            ifNotExists: true,
            .before,
            .insert
        ) {
            caseWhen(
                masterHasMedia.condition,
                then: raise(
                    .abort,
                    "Attempting to create a relationship between two galleries where the master has at least one associated image, on insert on table \(subgallery.tableName)"
                )
            ).end
        }

        try dbConnection.run(createTriggerQuery)
    }
}
