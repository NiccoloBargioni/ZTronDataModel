import Foundation
@preconcurrency import SQLite

/// - `OUTLINE(resourceName, colorHex, isActive, opacity, boundingBoxOriginX, boundingBoxOriginY,boundingBoxWidth, boundingBoxHeight, image, gallery, tool, tab, map, game)`
/// - `PK(image, gallery, tool, tab, map, game)`
/// - `FK(image, gallery, tool, tab, map, game) REFERENCES VISUAL_MEDIA(type, extension, name, gallery, tool, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
///
/// Represents the outline for the image identified by the tuple (`image`, `gallery`, `tool`, `map`, `game`). The attribute `tab` is
/// included to guarantee the referential integrity constraint with respect to ``IMAGE``.
///
/// This behaves as an optional attachment to an image.
///
/// - **CONSTRAINTS:**
///     - `opacity BETWEEN 0 AND 1`
///     - `boundingBoxOriginX BETWEEN 0 AND 1`
///     - `boundingBoxOriginY BETWEEN 0 AND 1`
///     - `boundingBoxWidth BETWEEN 0 AND 1`
///     - `boundingBoxHeight BETWEEN 0 AND 1``
///
/// - **ACTIVE TRIGGERS:**
///     - `forbid_outline_on_video`: Requires that the visual media referenced by the `image` field has `type`=`image`
///
/// - **CONSTRAINTS NOT ENFORCED BY TRIGGERS:**
///     None
public final class Outline: DBTableCreator {
    
    let tableName: String = "OUTLINE"
    let resourceNameColumn: SQLite.Expression<String>
    let colorHexColumn: SQLite.Expression<String>
    let isActiveColumn: SQLite.Expression<Bool>
    let opacityColumn: SQLite.Expression<Double>
    
    let boundingBoxOriginXColumn: SQLite.Expression<Double>
    let boundingBoxOriginYColumn: SQLite.Expression<Double>
    let boundingBoxWidthColumn: SQLite.Expression<Double>
    let boundingBoxHeightColumn: SQLite.Expression<Double>
    
    let foreignKeys: Outline.ForeignKeys
    
    let table: SQLite.Table
    
    internal init() {
        self.table = Table(tableName)
        self.resourceNameColumn = SQLite.Expression<String>("resourceName")
        self.colorHexColumn = SQLite.Expression<String>("colorHex")
        self.isActiveColumn = SQLite.Expression<Bool>("isActive")
        self.opacityColumn = SQLite.Expression<Double>("opacity")
        self.boundingBoxOriginXColumn = SQLite.Expression<Double>("boundingBoxOriginX")
        self.boundingBoxOriginYColumn = SQLite.Expression<Double>("boundingBoxOriginY")
        self.boundingBoxWidthColumn = SQLite.Expression<Double>("boundingBoxWidth")
        self.boundingBoxHeightColumn = SQLite.Expression<Double>("boundingBoxHeight")
        self.foreignKeys = Outline.ForeignKeys()
    }
    
    
    func makeTable(for dbConnection: Connection) throws {
        try dbConnection.run(self.createTableStatement(for: self.table, ifNotExists: true))
        try self.forbidOutlineOnVideo(for: dbConnection)
    }


    /// The `CREATE TABLE` statement of `OUTLINE`, for a table named like `table`. `SchemaMigrator` uses it to rebuild
    /// the table under a temporary name.
    ///
    /// - Note: Databases created before schema version 1 have a `boundingBoxHeight` CHECK that tests `boundingBoxWidth`.
    /// `SchemaMigrator` rebuilds the table with this definition.
    internal func createTableStatement(for table: SQLite.Table, ifNotExists: Bool) -> String {
        let imageModel = DomainModel.visualMedia

        return table.create(ifNotExists: ifNotExists) { t in
            t.column(self.resourceNameColumn)
            t.column(self.colorHexColumn)
            t.column(self.isActiveColumn)
            t.column(self.opacityColumn, check: (0.0...1.0) ~= self.opacityColumn)
            t.column(self.boundingBoxOriginXColumn, check: (0.0...1.0) ~= self.boundingBoxOriginXColumn)
            t.column(self.boundingBoxOriginYColumn, check: (0.0...1.0) ~= self.boundingBoxOriginYColumn)
            t.column(self.boundingBoxWidthColumn, check: (0.0...1.0) ~= self.boundingBoxWidthColumn)
            t.column(self.boundingBoxHeightColumn, check: (0.0...1.0) ~= self.boundingBoxHeightColumn)
            t.column(self.foreignKeys.imageColumn)
            t.column(self.foreignKeys.galleryColumn)
            t.column(self.foreignKeys.tabColumn)
            t.column(self.foreignKeys.toolColumn)
            t.column(self.foreignKeys.mapColumn)
            t.column(self.foreignKeys.gameColumn)
            t.primaryKey([
                self.foreignKeys.imageColumn,
                self.foreignKeys.galleryColumn,
                self.foreignKeys.tabColumn,
                self.foreignKeys.toolColumn,
                self.foreignKeys.mapColumn,
                self.foreignKeys.gameColumn
            ])
            t.foreignKey(
                [
                    self.foreignKeys.imageColumn,
                    self.foreignKeys.galleryColumn,
                    self.foreignKeys.tabColumn,
                    self.foreignKeys.toolColumn,
                    self.foreignKeys.mapColumn,
                    self.foreignKeys.gameColumn
                ],
                references: imageModel.table,
                [
                    imageModel.nameColumn,
                    imageModel.foreignKeys.galleryColumn,
                    imageModel.foreignKeys.tabColumn,
                    imageModel.foreignKeys.toolColumn,
                    imageModel.foreignKeys.mapColumn,
                    imageModel.foreignKeys.gameColumn
                ],
                update: .cascade,
                delete: .cascade
            )
        }
    }
    
    final class ForeignKeys: Sendable {
        let imageColumn: SQLite.Expression<String>
        let galleryColumn: SQLite.Expression<String>
        let toolColumn: SQLite.Expression<String>
        let tabColumn: SQLite.Expression<String>
        let mapColumn: SQLite.Expression<String>
        let gameColumn: SQLite.Expression<String>
        
        internal init() {
            self.imageColumn = SQLite.Expression<String>("image")
            self.galleryColumn = SQLite.Expression<String>("gallery")
            self.toolColumn = SQLite.Expression<String>("tool")
            self.tabColumn = SQLite.Expression<String>("tab")
            self.mapColumn = SQLite.Expression<String>("map")
            self.gameColumn = SQLite.Expression<String>("game")
        }
    }
}
