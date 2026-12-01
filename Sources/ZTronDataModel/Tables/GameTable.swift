import Foundation
@preconcurrency import SQLite
    
/// - `GAME(name, position, studio)`
/// - `PK(name)`
/// - `FK(studio) REFERENCES STUDIO(name) ON DELETE CASCADE ON UPDATE CASCADE`
///
/// Represents a game developed by the studio specified in the `studio` field.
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
///     - The `position`s should be unique for each studio; this constraint can be temporarily violated while sorting the games for a given studio, but SQLite doesn't 
///     support `DISABLE TRIGGER`, therefore it's the user's responsibility to maintain this invariant.
///     - `positions` should span the whole `{0..<games.count}` interval, with no duplicates,  where `games` is the array
///     of all the games for a given `studio`.
public final class Game: DBTableCreator {
    let tableName = "GAME"
    let nameColumn: SQLite.Expression<String>
    let positionColumn: SQLite.Expression<Int>
    let foreignKeys: Game.ForeignKeys
    let table: SQLite.Table
    
    internal init() {
        self.table = Table(tableName)
        self.nameColumn = SQLite.Expression<String>("name")
        self.positionColumn = SQLite.Expression<Int>("position")
        self.foreignKeys = Game.ForeignKeys()
    }
    
    func makeTable(for dbConnection: Connection) throws {
        let studioModel = DBMS.studio

        try dbConnection.run(
            self.table.create(ifNotExists: true) { t in
                t.column(self.nameColumn)
                t.column(self.positionColumn, check: self.positionColumn >= 0)
                t.column(self.foreignKeys.studioColumn)
                t.primaryKey(self.nameColumn)
                t.foreignKey(
                    self.foreignKeys.studioColumn,
                    references: studioModel.table,
                    studioModel.nameColumn,
                    update: .cascade,
                    delete: .cascade
                )
            }
        )
    }
    
    final class ForeignKeys: Sendable {
        let studioColumn: SQLite.Expression<String>
        
        internal init() {
            self.studioColumn = SQLite.Expression<String>("studio")
        }
    }
}
