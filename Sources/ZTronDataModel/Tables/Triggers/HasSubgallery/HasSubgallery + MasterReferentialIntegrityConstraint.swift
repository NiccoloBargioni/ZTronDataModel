import Foundation
@preconcurrency import SQLite

extension HasSubgallery {
    /// `master_referential_integrity_subgallery`: before an insert on `HAS_SUBGALLERY`, the master must already be in `GALLERY`,
    /// under the same tool, tab, map and game.
    internal func makeMasterReferentialIntegrityConstraintTrigger(for dbConnection: Connection) throws {
        let subgallery = DomainModel.subgallery
        let gallery = DomainModel.gallery

        let isMaster = gallery.nameColumn == NEW[subgallery.masterColumn]
        let sameTool = gallery.foreignKeys.toolColumn == NEW[subgallery.foreignKeys.toolColumn]
        let sameTab = gallery.foreignKeys.tabColumn == NEW[subgallery.foreignKeys.tabColumn]
        let sameMap = gallery.foreignKeys.mapColumn == NEW[subgallery.foreignKeys.mapColumn]
        let sameGame = gallery.foreignKeys.gameColumn == NEW[subgallery.foreignKeys.gameColumn]

        let masterExists = gallery.table
            .filter(isMaster && sameTool && sameTab && sameMap && sameGame)
            .exists

        let createTriggerQuery = subgallery.table.createTrigger(
            "master_referential_integrity_subgallery",
            ifNotExists: true,
            .before,
            .insert
        ) {
            caseWhen(
                !masterExists.condition,
                then: raise(.abort, "Attempted to add a new Subgallery before inserting master into Gallery")
            ).end
        }

        try dbConnection.run(createTriggerQuery)
    }
}
