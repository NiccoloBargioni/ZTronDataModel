import Foundation
@preconcurrency import SQLite


/// - `HAS_SUBGALLERY(master, slave, tool, tab, map, game)`
/// - `PK(slave, tool, tab, map, game)`
/// - `FK(slave, tool, tab, map, game) REFERENCES GALLERY(name, tool, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
///
/// Represents a master -> slave relationship between two galleries. A gallery for a specified tuple (`tool`, ` map`,  `game`)
/// can appear at most once as a slave, but many times as a master. `HAS_SUBGALLERY` is a N:1 master-slave relationship. The 0..1 participation constraint is enforced via
/// the primary key of `HAS_SUBGALLERY`.
///
/// - **CONSTRAINTS:**
///     None 
///
/// - **ACTIVE TRIGGERS:**
///     - `master_referential_integrity_subgallery`: When adding a relationship between two galleries, the `master` should respect the referential integrity constraint with
///     respect to `GALLERY`, and the `master` and `slave` should both belong to the same (`game`, ` map`, `tool`).
///     - `forbid_master_containing_images`: Before insertion on this table, this trigger asserts that `master` doesn't have any associated image with it, to guarantee that images can only appear under leaf galleries.
///
/// - **CONSTRAINTS NOT ENFORCED BY TRIGGERS:**
///     - The `position`s should be unique for each (master, tool, map, game); this constraint can be temporarily violated while sorting the subgalleries for a given (game, map, tool, master),
///         but SQLite doesn't support `DISABLE TRIGGER`, therefore it's the user's responsibility to maintain this invariant.
///     - `positions` should span the whole `{0..<subgalleries.count}` interval, with no duplicates,  where `subgalleries` is the array af all the
///     subgalleries for a given (`game`, `map`, `tab`, `tool`, `master`). This should be true for each `master`.
public final class HasSubgallery: DBTableCreator {
    let tableName = "HAS_SUBGALLERY"
    let masterColumn: SQLite.Expression<String>
    let slaveColumn: SQLite.Expression<String>
    let foreignKeys: HasSubgallery.ForeignKeys
    
    let table: SQLite.Table
    
    internal init() {
        self.table = Table(tableName)
        self.masterColumn = SQLite.Expression<String>("master")
        self.slaveColumn = SQLite.Expression<String>("slave")
        self.foreignKeys = HasSubgallery.ForeignKeys()
    }
    
    func makeTable(for dbConnection: Connection) throws {
        let galleryModel = DomainModel.gallery
        
        try dbConnection.run(
            self.table.create(ifNotExists: true) { t in
                t.column(self.masterColumn)
                t.column(self.slaveColumn)
                t.column(self.foreignKeys.gameColumn)
                t.column(self.foreignKeys.mapColumn)
                t.column(self.foreignKeys.tabColumn)
                t.column(self.foreignKeys.toolColumn)
                t.primaryKey([
                    self.slaveColumn,
                    self.foreignKeys.toolColumn,
                    self.foreignKeys.tabColumn,
                    self.foreignKeys.mapColumn,
                    self.foreignKeys.gameColumn
                ])
                t.foreignKey(
                    [
                        self.slaveColumn,
                        self.foreignKeys.toolColumn,
                        self.foreignKeys.tabColumn,
                        self.foreignKeys.mapColumn,
                        self.foreignKeys.gameColumn
                    ],
                    references: galleryModel.table,
                    [
                        galleryModel.nameColumn,
                        galleryModel.foreignKeys.toolColumn,
                        galleryModel.foreignKeys.tabColumn,
                        galleryModel.foreignKeys.mapColumn,
                        galleryModel.foreignKeys.gameColumn
                    ],
                    update: .cascade,
                    delete: .cascade
                )
            }
        )
        try self.makeTriggers(for: dbConnection)
    }
    
    private func makeTriggers(for dbConnection: Connection) throws {
        try makeMasterReferentialIntegrityConstraintTrigger(for: dbConnection)
        try makeCascadeMasterDeleteFromGalleryTrigger(for: dbConnection)
        try makeCascadeMasterRenameFromGalleryTrigger(for: dbConnection)
        try makeForbidMasterContainingImagesTrigger(for: dbConnection)
    }
    
    final class ForeignKeys: Sendable {
        let toolColumn: SQLite.Expression<String>
        let tabColumn: SQLite.Expression<String>
        let mapColumn: SQLite.Expression<String>
        let gameColumn: SQLite.Expression<String>

        internal init() {
            self.toolColumn = SQLite.Expression<String>("tool")
            self.tabColumn = SQLite.Expression<String>("tab")
            self.mapColumn = SQLite.Expression<String>("map")
            self.gameColumn = SQLite.Expression<String>("game")
        }
    }
}

