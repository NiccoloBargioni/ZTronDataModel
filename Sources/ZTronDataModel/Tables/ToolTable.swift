import Foundation
@preconcurrency import SQLite

/// - `TOOL(name, position, assetsImageName, isSolver, tab, map, game)`
/// - `PK(name, tab, map, game)`
/// - `FK(tab, map, game) REFERENCES TAB(name, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
///
/// By naming convention design, `name` shouldn't contain any uppercased letter
///
/// Represents a game tool inside the tab, map and game specified by the `tab`, `map` and `game` fields.
///
/// Up to date (29 Nov 2023), each tool is uniquely identified by the subset of the primary key (`name`, `game`, `map`),
/// as there currently aren't any two tools with the same name under different (or even same) tabs for a specified game and map.
///
/// Though, by design the primary key contains `tab` to guarantee referential integrity with respect to the table `TAB`.
///
/// - **CONSTRAINTS:**
///     - `position >= 0`
///
/// - **ACTIVE TRIGGERS:**
///     None
///
/// - **CONSTRAINTS NOT ENFORCED BY TRIGGERS:**
///     - The `position`s should be unique for each (tab, map, game); this constraint can be temporarily violated while sorting the tabs for a given (tab, game, map), but SQLite doesn't support `DISABLE TRIGGER`,
///         therefore it's the user's responsibility to maintain this invariant.
///     - `positions` should span the whole `{0..<tools.count}` interval, with no duplicates,  where `tools` is the array af all the tools
///     for a given (`game`, `map`, `tab`).
public final class Tool: DBTableCreator {
    let tableName = "TOOL"
    
    let nameColumn: SQLite.Expression<String>
    let positionColumn: SQLite.Expression<Int>
    let assetsImageNameColumn: SQLite.Expression<String>
    let isSolver: SQLite.Expression<Bool>
    let foreignKeys: Tool.ForeignKeys
    let table: SQLite.Table
    
    internal init() {
        self.table = Table(tableName)
        self.nameColumn = SQLite.Expression<String>("name")
        self.positionColumn = SQLite.Expression<Int>("position")
        self.foreignKeys = Tool.ForeignKeys()
        self.assetsImageNameColumn = SQLite.Expression<String>("assetsImageName")
        self.isSolver = SQLite.Expression<Bool>("isSolver")
    }
    
    func makeTable(for dbConnection: Connection) throws {
        let tabModel = DomainModel.tab
        
        try dbConnection.run(
            self.table.create(ifNotExists: true) { t in
                t.column(self.nameColumn)
                t.column(self.positionColumn, check: self.positionColumn >= 0)
                t.column(self.assetsImageNameColumn)
                t.column(self.isSolver)
                t.column(self.foreignKeys.tabColumn)
                t.column(self.foreignKeys.gameColumn)
                t.column(self.foreignKeys.mapColumn)
                t.primaryKey([
                    self.nameColumn,
                    self.foreignKeys.tabColumn,
                    self.foreignKeys.mapColumn,
                    self.foreignKeys.gameColumn
                ])
                t.foreignKey(
                    [
                        self.foreignKeys.tabColumn,
                        self.foreignKeys.gameColumn,
                        self.foreignKeys.mapColumn
                    ],
                    references: tabModel.table,
                    [
                        tabModel.nameColumn,
                        tabModel.foreignKeys.gameColumn,
                        tabModel.foreignKeys.mapColumn
                    ],
                    update: .cascade,
                    delete: .cascade
                )
            }
        )
    }
    
    final class ForeignKeys: Sendable {
        let tabColumn: SQLite.Expression<String>
        let mapColumn: SQLite.Expression<String>
        let gameColumn: SQLite.Expression<String>
        
        internal init() {
            self.tabColumn = SQLite.Expression<String>("tab")
            self.mapColumn = SQLite.Expression<String>("map")
            self.gameColumn = SQLite.Expression<String>("game")
        }
    }
}
