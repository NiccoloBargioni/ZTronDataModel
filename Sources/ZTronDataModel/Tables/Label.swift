import Foundation
@preconcurrency import SQLite

/// - `LABEL(label, isActive, icon, assetsImageName, textColorHex, backgroundColorHex, opacity, maxAABBOriginX, maxAABBOriginY, maxAABBWidth, maxAABBHeight, image, gallery, tool, tab, map, game)`
/// - `PK(label, image, gallery, tool, tab, map, game)`
/// - `FK(image, gallery, tool, tab, map, game) REFERENCES VISUAL_MEDIA(type, extension, name, gallery, tool, tab, map, game) ON DELETE CASCADE ON UPDATE CASCADE`
///
/// Represents a label associated to the image identified by the tuple (`image`, `gallery`, `tool`, `map`, `game`)
///
/// This behaves as an optional attachment to an image.
///
/// - **CONSTRAINTS:**
///     - `opacity` BETWEEN 0 AND 1
///
/// - **ACTIVE TRIGGERS:**
///     - `label_not_null_constraints`:  `maxAABBOriginX, maxAABBOriginY, maxAABBOriginWidth, maxAABBOriginHeight`
///     must either be all NULL or all NOT NULL. In the second case the following constraints are enforced:
///
///         - maxAABBOriginX BETWEEN 0 AND 1
///         - maxAABBOriginY BETWEEN 0 AND 1
///         - maxAABBWidth BETWEEN 0 AND 1
///         - maxAABBHeight BETWEEN 0 AND 1
///
///     - `forbid_label_on_video`: Forces the visual media referenced by the `image` field to have `type`=`image`
///
/// - **CONSTRAINTS NOT ENFORCED BY TRIGGERS:**
///     None
public final class Label: DBTableCreator {
    
    let tableName: String = "LABEL"
    let labelColumn: SQLite.Expression<String>
    let isActiveColumn: SQLite.Expression<Bool>
    let iconColumn: SQLite.Expression<String?>
    let assetsImageNameColumn: SQLite.Expression<String?>
    let textColorHexColumn: SQLite.Expression<String>
    let backgroundColorHexColumn: SQLite.Expression<String>
    let opacityColumn: SQLite.Expression<Double>
    
    let maxAABBOriginXColumn: SQLite.Expression<Double?>
    let maxAABBOriginYColumn: SQLite.Expression<Double?>
    let maxAABBWidthColumn: SQLite.Expression<Double?>
    let maxAABBHeightColumn: SQLite.Expression<Double?>
    
    let foreignKeys: Label.ForeignKeys
    let table: SQLite.Table
    
    init() {
        self.table = Table(tableName)

        self.labelColumn = SQLite.Expression<String>("label")
        self.isActiveColumn = SQLite.Expression<Bool>("isActive")
        self.iconColumn = SQLite.Expression<String?>("icon")
        self.assetsImageNameColumn = SQLite.Expression<String?>("assetsImageName")
        self.textColorHexColumn = SQLite.Expression<String>("textColorHex")
        self.backgroundColorHexColumn = SQLite.Expression<String>("backgroundColorHex")
        self.opacityColumn = SQLite.Expression<Double>("opacity")
        self.maxAABBOriginXColumn = SQLite.Expression<Double?>("maxAABBOriginX")
        self.maxAABBOriginYColumn = SQLite.Expression<Double?>("maxAABBOriginY")
        self.maxAABBWidthColumn = SQLite.Expression<Double?>("maxAABBWidth")
        self.maxAABBHeightColumn = SQLite.Expression<Double?>("maxAABBHeight")
        self.foreignKeys = Label.ForeignKeys()
    }
    
    func makeTable(for dbConnection: Connection) throws {
        let imageModel = DomainModel.visualMedia
        
        try dbConnection.run(
            self.table.create(ifNotExists: true) { t in
                t.column(self.labelColumn)
                t.column(self.isActiveColumn)
                t.column(self.iconColumn)
                t.column(self.assetsImageNameColumn)
                t.column(self.textColorHexColumn)
                t.column(self.backgroundColorHexColumn)
                t.column(self.opacityColumn, check: (0.0...1.0) ~= self.opacityColumn)
                t.column(self.maxAABBOriginXColumn)
                t.column(self.maxAABBOriginYColumn)
                t.column(self.maxAABBWidthColumn)
                t.column(self.maxAABBHeightColumn)
                t.column(self.foreignKeys.imageColumn)
                t.column(self.foreignKeys.galleryColumn)
                t.column(self.foreignKeys.tabColumn)
                t.column(self.foreignKeys.toolColumn)
                t.column(self.foreignKeys.mapColumn)
                t.column(self.foreignKeys.gameColumn)
                t.primaryKey([
                    self.labelColumn,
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
        )
        try self.makeMaxAABBNotNullConstraint(for: dbConnection)
        try self.forbidLabelOnVideo(for: dbConnection)
    }
    
    final class ForeignKeys: Sendable {
        let imageColumn: SQLite.Expression<String>
        let galleryColumn: SQLite.Expression<String>
        let tabColumn: SQLite.Expression<String>
        let toolColumn: SQLite.Expression<String>
        let mapColumn: SQLite.Expression<String>
        let gameColumn: SQLite.Expression<String>

        init() {
            self.imageColumn = SQLite.Expression<String>("image")
            self.galleryColumn = SQLite.Expression<String>("gallery")
            self.toolColumn = SQLite.Expression<String>("tool")
            self.tabColumn = SQLite.Expression<String>("tab")
            self.mapColumn = SQLite.Expression<String>("map")
            self.gameColumn = SQLite.Expression<String>("game")
        }
    }
}
