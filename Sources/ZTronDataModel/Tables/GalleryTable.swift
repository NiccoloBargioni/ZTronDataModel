import Foundation
@preconcurrency import SQLite

/// - `GALLERY(name, position, assetsImageName, tool, tab, map, game)`
/// - `PK(name, tool, tab, map, game)`
/// - `FK(tool, tab, map, game) REFERENCES TOOL(name, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
///
/// By naming convention design, `name` shouldn't contain any uppercased letter
///
/// Represents a gallery associated with a tool inside the tab, map and game specified by the  `tool`, `tab`, `map` and `game` fields.
///
/// In case of two galleries with the same in-game name under two different paths,  by design each of them should have a distinct identity, so that each of them
/// can be customized independently, and the disposal of the subhierarchy of a gallery is easier.
/// Iin this example:
///
///                                              Master
///                                         /              \
///         3,4-di-nitroxy-methyl-propane                     Octa-hydro-2,5-nitro-3,4,7-para-zokine
///        /                                                                                         \
///     formaldehyde                                                                                  formaldehyde
///
/// The two `formaldehyde` do not have the same identity, and their `name` cannot be the same. For example, call one `formaldehyde-3/4dnmp` and the other `formaldehyde-oh2n3pz`.
///
/// If conforming to this directive, up to date (29 Nov 2023) a gallery is guaranteed to be uniquely identified by the tuple (`name`, `game`, ` map`, `tool`);
/// though `tab`  is included in the primary key to guarantee referential integrity with respect to the table `TOOL`
///
/// - **CONSTRAINTS:**
///     - `position >= 0`
///
/// - **ACTIVE TRIGGERS:**
///     - `cascade_master_delete_from_gallery`: When deleting a gallery from `GALLERY`, this trigger removes all of its subgalleries from `GALLERY` and all of their
///     relationships with other galleries from `HAS_SUBGALLERY` recursively.
///
///         In other words, it removes from the database all the subhierarchy with root in the deleted gallery.
///
///         Requires to open a connection with `PRAGMA recursive_triggers = 1`.
///     - `cascade_master_rename_from_gallery`: When the name of a gallery changes, the `HAS_SUBGALLERY` rows that name it as their master follow it.
///
///         Requires further testing.
///
/// - **CONSTRAINTS NOT ENFORCED BY TRIGGERS:**
///     - `assetsImageName` is nullable, but all the leaf galleries in a gallery's subhierarchy should verify the condition `assetsImageName IS NOT NULL`, while
///     all the internal nodes, including the root, should verify `assetsImageName IS NULL`.
public final class Gallery: DBTableCreator {
    let tableName = "GALLERY"
    
    let nameColumn: SQLite.Expression<String>
    let positionColumn: SQLite.Expression<Int>
    let assetsImageNameColumn: SQLite.Expression<String?>
    let foreignKeys: Gallery.ForeignKeys
    let table: SQLite.Table
    
    internal init() {
        self.table = Table(tableName)
        self.positionColumn = SQLite.Expression<Int>("position")
        self.nameColumn = SQLite.Expression<String>("name")
        self.foreignKeys = Gallery.ForeignKeys()
        self.assetsImageNameColumn = SQLite.Expression<String?>("assetsImageName")
    }
    
    func makeTable(for dbConnection: Connection) throws {
        let toolModel = DomainModel.tool
        
        try dbConnection.run(
            self.table.create(ifNotExists: true) { t in
                t.column(self.nameColumn)
                t.column(self.positionColumn, check: self.positionColumn >= 0)
                t.column(self.assetsImageNameColumn)
                t.column(self.foreignKeys.gameColumn)
                t.column(self.foreignKeys.mapColumn)
                t.column(self.foreignKeys.tabColumn)
                t.column(self.foreignKeys.toolColumn)
                t.primaryKey([
                    self.nameColumn,
                    self.foreignKeys.toolColumn,
                    self.foreignKeys.tabColumn,
                    self.foreignKeys.mapColumn,
                    self.foreignKeys.gameColumn
                ])
                t.foreignKey(
                    [
                        self.foreignKeys.toolColumn,
                        self.foreignKeys.tabColumn,
                        self.foreignKeys.mapColumn,
                        self.foreignKeys.gameColumn
                    ],
                    references: toolModel.table,
                    [
                        toolModel.nameColumn,
                        toolModel.foreignKeys.tabColumn,
                        toolModel.foreignKeys.mapColumn,
                        toolModel.foreignKeys.gameColumn
                    ],
                    update: .cascade,
                    delete: .cascade
                )
            }
        )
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
