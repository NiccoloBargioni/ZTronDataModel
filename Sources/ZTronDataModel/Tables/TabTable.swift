import Foundation
@preconcurrency import SQLite

/// - `TAB(name, position, rating, map, game)`
/// - `PK(name, map, game)`
/// - `FK(map, game) REFERENCES MAP(name, game) ON DELETE CASCADE ON UPDATE CASCADE`
///
/// Represents a game tab for a map and game specified by `map` and `game` fields.
///
/// By naming convention design, `name` shouldn't contain any uppercased letter.
///
/// - **CONSTRAINTS:**
///     - `position >= 0`
///
/// - **ACTIVE TRIGGERS:**
///     None
///
/// - **CONSTRAINTS NOT ENFORCED BY TRIGGERS:**
///     - The `position`s should be unique for each (map, game); this constraint can be temporarily violated while sorting the tabs for a given (game, map), but SQLite doesn't support `DISABLE TRIGGER`,
///         therefore it's the user's responsibility to maintain this invariant.
///     - `positions` should span the whole `{0..<tabs.count}` interval, with no duplicates,  where `tabs` is the array af all the tabs
///     for a given (`game`, `map`).
public final class Tab: DBTableCreator {
    let tableName = "TAB"
    
    let nameColumn: SQLite.Expression<String>
    let positionColumn: SQLite.Expression<Int>
    let ratingColumn: SQLite.Expression<Int>
    let foreignKeys: Tab.ForeignKeys
    let table: SQLite.Table
    
    internal init() {
        self.table = Table(tableName)
        self.nameColumn = SQLite.Expression<String>("name")
        self.positionColumn = SQLite.Expression<Int>("position")
        self.ratingColumn = SQLite.Expression<Int>("rating")
        self.foreignKeys = Tab.ForeignKeys()
    }
    
    func makeTable(for dbConnection: Connection) throws {
        let mapModel = DomainModel.map
        
        try dbConnection.run(
            self.table.create(ifNotExists: true) { t in
                t.column(self.nameColumn)
                t.column(self.positionColumn, check: self.positionColumn >= 0)
                t.column(self.ratingColumn)
                t.column(self.foreignKeys.gameColumn)
                t.column(self.foreignKeys.mapColumn)
                t.primaryKey([
                    self.nameColumn,
                    self.foreignKeys.mapColumn,
                    self.foreignKeys.gameColumn
                ])
                t.foreignKey(
                    [
                        self.foreignKeys.gameColumn,
                        self.foreignKeys.mapColumn
                    ],
                    references: mapModel.table,
                    [
                        mapModel.foreignKeys.gameColumn,
                        mapModel.nameColumn
                    ],
                    update: .cascade,
                    delete: .cascade
                )
            }
        )
    }
    
    final class ForeignKeys: Sendable {
        let mapColumn: SQLite.Expression<String>
        let gameColumn: SQLite.Expression<String>
        
        internal init() {
            self.mapColumn = SQLite.Expression<String>("map")
            self.gameColumn = SQLite.Expression<String>("game")
        }
    }
}
