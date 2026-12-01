import Foundation
import os
@preconcurrency import SQLite

/// Brings the schema of a database written by an older version of ZTronDataModel up to date.
///
/// The schema version is stored in `PRAGMA user_version`. Every database created before this type existed is at
/// version 0. `DBMSService.make()` calls `migrate(_:isNewDatabase:)` in the same exclusive transaction that creates
/// the tables, so a migration either applies completely together with the new version number, or not at all.
///
/// - A new database is created directly with the latest schema, so it is stamped with `latestVersion` and no
///   migration runs.
/// - An existing database runs, in order, every migration whose version is above its own.
/// - A database whose version is above `latestVersion` was written by a newer version of this package. `make()` leaves
///   it alone, without even creating missing objects: its schema is one this version cannot judge.
///
/// This is a stopgap until ZTronMigrations (`ZTRON_MIGRATIONS_DESIGN.md`) exists. Its adoption step (section 11)
/// fake-applies `0001_initial` on databases that already have the tables; it must only do so on databases that this
/// type has brought to `latestVersion`, since fake-initial checks table names and not trigger bodies.
///
/// Migrations call the current trigger and table builders. A later migration that changes one of the objects a
/// migration recreates must drop and recreate that object again.
///
/// ## Changing the schema in a later version
///
/// `make()` is meant to run at every launch or app version change. What a change needs depends on what it touches:
///
/// - **A new table, or a new trigger or index on any table:** add it to its creator (a new table's creator goes into
///   `DomainModel.allTablesCreators`, after the tables it references). `make()` creates it with `IF NOT EXISTS` on new
///   and existing databases alike. No migration and no version bump are needed, though bumping is harmless.
/// - **A change to an existing table, trigger or index** (a column, a constraint, a trigger body): `IF NOT EXISTS`
///   leaves the existing object as it is, so existing databases keep the old one. Add a migration that drops and
///   recreates the object (rebuild the table for constraint changes, as `rebuildOutline` does), and bump
///   `latestVersion`.
/// - **Data that the old schema let in but the new one refuses:** adapt it in the migration, never let the migration
///   throw on it: a migration that throws makes `make()` throw at every launch.
///
/// `ConvergenceTests` proves that a migrated copy of `Tests/Dump/ztron_dump.sqlite3` and a database created from nothing
/// end up structurally and behaviourally the same; extend its operations when a migration changes behaviour.
internal enum SchemaMigrator {
    internal static let latestVersion: Int32 = 1

    private static let logger: os.Logger = .init(subsystem: "ZTronDataModel", category: "SchemaMigrator")

    private static let migrations: [(version: Int32, apply: @Sendable (Connection) throws -> Void)] = [
        (version: 1, apply: Self.fixTriggerAndCheckBugs),
    ]


    /// Whether the database already contains any of the tables of the domain model. Call it before creating them.
    internal static func containsDomainTables(_ dbConnection: Connection) throws -> Bool {
        let schema = Table("sqlite_master")
        let type = SQLite.Expression<String>("type")
        let name = SQLite.Expression<String>("name")
        let domainTables = DomainModel.allTablesCreators.map(\.tableName)

        return try dbConnection.scalar(schema.filter(type == "table" && domainTables.contains(name)).count) > 0
    }


    /// The schema version stored in the database.
    internal static func version(of dbConnection: Connection) throws -> Int32 {
        guard let version = try dbConnection.scalar("PRAGMA user_version") as? Int64 else {
            throw SQLQueryError.ioException(reason: "Could not read PRAGMA user_version")
        }

        return Int32(truncatingIfNeeded: version)
    }


    /// Whether the database was written by a newer version of this package, whose schema this version must not touch.
    /// Logs a warning when it was.
    internal static func isFromNewerVersion(_ dbConnection: Connection) throws -> Bool {
        let currentVersion = try Self.version(of: dbConnection)
        guard currentVersion > Self.latestVersion else { return false }

        Self.logger.warning(
            "Database schema version \(currentVersion) is newer than \(Self.latestVersion), the latest this version of ZTronDataModel knows. Leaving it as is."
        )
        return true
    }


    /// Brings the database to `latestVersion`. Must run inside a transaction, after every table was created.
    ///
    /// - Parameter isNewDatabase: Whether the tables were created by the transaction this call runs in, rather than
    ///   found in the database.
    internal static func migrate(_ dbConnection: Connection, isNewDatabase: Bool) throws {
        precondition(dbConnection.isInTransaction, "SchemaMigrator.migrate must run inside a transaction")

        if try Self.isFromNewerVersion(dbConnection) {
            return
        }

        let currentVersion = try Self.version(of: dbConnection)

        if isNewDatabase {
            try Self.setVersion(Self.latestVersion, of: dbConnection)
            return
        }

        for migration in Self.migrations where migration.version > currentVersion {
            Self.logger.info("Migrating database schema to version \(migration.version)")
            try migration.apply(dbConnection)
            try Self.setVersion(migration.version, of: dbConnection)
        }
    }


    private static func setVersion(_ version: Int32, of dbConnection: Connection) throws {
        // PRAGMA takes no bound parameters; `version` is a constant of this type, not a client value.
        try dbConnection.run("PRAGMA user_version = \(version)")
    }


    // MARK: - Version 1

    /// Fixes the triggers and the CHECK that schema version 0 got wrong:
    ///
    /// 1. `forbid_label_on_video` fired on `OUTLINE` instead of `LABEL`.
    /// 2. `forbid_bounding_circle_on_video`, `forbid_outline_on_video` and `forbid_label_on_video` checked the type of an
    ///    arbitrary visual media that already had an overlay, instead of the one the new row references.
    /// 3. `cascade_master_delete_from_gallery` and `cascade_master_delete_from_image` looked the deleted row up by name
    ///    after it was gone, so they cascaded to the slaves of its namesakes and never to its own.
    /// 4. `forbid_attaching_image_to_master` and `forbid_master_containing_images` compared the gallery name only.
    /// 5. The CHECK of `OUTLINE.boundingBoxHeight` tested `boundingBoxWidth`.
    /// 6. Renaming a gallery or a visual media did not update the `master` of its subgalleries or variants, which were left
    ///    pointing at the old name. `cascade_master_rename_from_gallery` and `cascade_master_rename_from_image` are added.
    ///
    /// The triggers are dropped and recreated by their current builders. `OUTLINE` is rebuilt to change the CHECK, with
    /// SQLite's procedure for schema changes that `ALTER TABLE` cannot make (https://sqlite.org/lang_altertable.html#otheralter):
    /// create the new table under a temporary name, copy the rows, drop the old table, rename the new one. No other table
    /// references `OUTLINE`, and `OUTLINE` has no index besides its primary key.
    ///
    /// Rows the new `OUTLINE` cannot hold are adapted instead of failing the migration, which would make `make()` throw on
    /// every launch: a `boundingBoxHeight` outside `[0, 1]`, which the old CHECK accepted, is clamped into it; a row whose
    /// visual media does not exist (only possible in a file written with foreign keys off) is left out, as the
    /// `ON DELETE CASCADE` of its foreign key would have removed it. Both are logged.
    ///
    /// Once the fixed cascades are in place, the subtrees the old ones left behind are deleted: every gallery that is the
    /// slave of a master missing from `GALLERY`, and every visual media that is the slave of a master missing from
    /// `VISUAL_MEDIA`, together with their own subtrees and everything that cascades from them (see
    /// `deleteOrphanedSubtrees(_:)`).
    ///
    /// Overlays written on videos while the old triggers were active are not touched.
    private static func fixTriggerAndCheckBugs(_ dbConnection: Connection) throws {
        let outline = DomainModel.outline
        let label = DomainModel.label
        let boundingCircle = DomainModel.boundingCircle
        let subgallery = DomainModel.subgallery
        let gallery = DomainModel.gallery
        let visualMedia = DomainModel.visualMedia

        let replacedTriggers: [(table: Table, name: String)] = [
            (outline.table, "forbid_label_on_video"),
            (outline.table, "forbid_outline_on_video"),
            (boundingCircle.table, "forbid_bounding_circle_on_video"),
            (gallery.table, "cascade_master_delete_from_gallery"),
            (visualMedia.table, "cascade_master_delete_from_image"),
            (visualMedia.table, "forbid_attaching_image_to_master"),
            (subgallery.table, "forbid_master_containing_images"),
            // New in version 1: `make()` has already created them; recreating keeps this migration self-contained.
            (gallery.table, "cascade_master_rename_from_gallery"),
            (visualMedia.table, "cascade_master_rename_from_image"),
        ]

        for trigger in replacedTriggers {
            try dbConnection.run(trigger.table.dropTrigger(trigger.name, ifExists: true))
        }

        try Self.rebuildOutline(dbConnection)

        try outline.forbidOutlineOnVideo(for: dbConnection)
        try label.forbidLabelOnVideo(for: dbConnection)
        try boundingCircle.forbidBoundingCircleOnVideo(for: dbConnection)
        try subgallery.makeCascadeMasterDeleteFromGalleryTrigger(for: dbConnection)
        try subgallery.makeForbidMasterContainingImagesTrigger(for: dbConnection)
        try visualMedia.makeForbidAttachingImageToMasterTrigger(for: dbConnection)
        try visualMedia.makeCascadeMasterDeleteFromImageTrigger(for: dbConnection)
        try subgallery.makeCascadeMasterRenameFromGalleryTrigger(for: dbConnection)
        try visualMedia.makeCascadeMasterRenameFromImageTrigger(for: dbConnection)

        try Self.deleteOrphanedSubtrees(dbConnection)
    }


    /// Deletes the galleries and the visual media whose master no longer exists, and so, through the fixed cascade
    /// triggers and the foreign keys, their whole subtrees with their media, variants, overlays and search tokens.
    ///
    /// `HAS_SUBGALLERY` and `IMAGE_VARIANT` have no foreign key on `master`, and the app deletes a gallery or an image by
    /// deleting the root of its subtree only, relying on `cascade_master_delete_from_*` for the rest. Before version 1
    /// those triggers missed the subtree, which stayed in the database, unreachable from any master.
    ///
    /// - Important: Before version 1, renaming a master (`updateGalleryName`, `updateVisualMediaName`) did not rewrite the
    ///   `master` of its slaves either. Such a slave looks the same as one whose master was deleted, and is deleted too.
    ///   From version 1 on, `cascade_master_rename_from_*` keep renamed masters linked, so no new orphans of that kind arise.
    private static func deleteOrphanedSubtrees(_ dbConnection: Connection) throws {
        // The cascades below reach past the first level only through recursive triggers.
        guard dbConnection.recursiveTriggers else {
            throw SQLQueryError.tableCreationError(reason: "recursive_triggers must be on to delete orphaned subtrees")
        }

        let gallery = DomainModel.gallery
        let subgallery = DomainModel.subgallery
        let visualMedia = DomainModel.visualMedia
        let imageVariant = DomainModel.imageVariant

        let galleries = gallery.table
        let media = visualMedia.table
        let G = galleries.alias("G")
        let S = subgallery.table.alias("S")
        let M = media.alias("M")
        let V = imageVariant.table.alias("V")

        let galleryMasterExists = G.filter(
            G[gallery.nameColumn] == S[subgallery.masterColumn] &&
            G[gallery.foreignKeys.toolColumn] == S[subgallery.foreignKeys.toolColumn] &&
            G[gallery.foreignKeys.tabColumn] == S[subgallery.foreignKeys.tabColumn] &&
            G[gallery.foreignKeys.mapColumn] == S[subgallery.foreignKeys.mapColumn] &&
            G[gallery.foreignKeys.gameColumn] == S[subgallery.foreignKeys.gameColumn]
        ).exists.condition

        let orphanedGalleries = S
            .select(
                S[subgallery.slaveColumn],
                S[subgallery.foreignKeys.toolColumn],
                S[subgallery.foreignKeys.tabColumn],
                S[subgallery.foreignKeys.mapColumn],
                S[subgallery.foreignKeys.gameColumn]
            )
            .filter(!galleryMasterExists)

        let galleryKey = RowValue(
            gallery.nameColumn,
            gallery.foreignKeys.toolColumn,
            gallery.foreignKeys.tabColumn,
            gallery.foreignKeys.mapColumn,
            gallery.foreignKeys.gameColumn
        )

        let imageMasterExists = M.filter(
            M[visualMedia.nameColumn] == V[imageVariant.masterColumn] &&
            M[visualMedia.foreignKeys.galleryColumn] == V[imageVariant.foreignKeys.galleryColumn] &&
            M[visualMedia.foreignKeys.toolColumn] == V[imageVariant.foreignKeys.toolColumn] &&
            M[visualMedia.foreignKeys.tabColumn] == V[imageVariant.foreignKeys.tabColumn] &&
            M[visualMedia.foreignKeys.mapColumn] == V[imageVariant.foreignKeys.mapColumn] &&
            M[visualMedia.foreignKeys.gameColumn] == V[imageVariant.foreignKeys.gameColumn]
        ).exists.condition

        let orphanedMedia = V
            .select(
                V[imageVariant.slaveColumn],
                V[imageVariant.foreignKeys.galleryColumn],
                V[imageVariant.foreignKeys.toolColumn],
                V[imageVariant.foreignKeys.tabColumn],
                V[imageVariant.foreignKeys.mapColumn],
                V[imageVariant.foreignKeys.gameColumn]
            )
            .filter(!imageMasterExists)

        let mediaKey = RowValue(
            visualMedia.nameColumn,
            visualMedia.foreignKeys.galleryColumn,
            visualMedia.foreignKeys.toolColumn,
            visualMedia.foreignKeys.tabColumn,
            visualMedia.foreignKeys.mapColumn,
            visualMedia.foreignKeys.gameColumn
        )

        let galleriesBefore = try dbConnection.scalar(galleries.count)
        let mediaBefore = try dbConnection.scalar(media.count)

        // One pass reaches every orphan, since the cascades take whole subtrees; the loop only guards against a pass
        // that leaves new orphans behind.
        while try dbConnection.run(galleries.filter(galleryKey.in(orphanedGalleries)).delete()) > 0 { }
        while try dbConnection.run(media.filter(mediaKey.in(orphanedMedia)).delete()) > 0 { }

        let deletedGalleries = galleriesBefore - (try dbConnection.scalar(galleries.count))
        let deletedMedia = mediaBefore - (try dbConnection.scalar(media.count))

        if deletedGalleries > 0 || deletedMedia > 0 {
            Self.logger.warning(
                "Deleted orphaned subtrees: \(deletedGalleries) rows of \(gallery.tableName), \(deletedMedia) rows of \(visualMedia.tableName)"
            )
        }
    }


    private static func rebuildOutline(_ dbConnection: Connection) throws {
        let outline = DomainModel.outline
        let visualMedia = DomainModel.visualMedia
        let outlines = outline.table
        let media = visualMedia.table
        let rebuilt = Table("\(outline.tableName)_new")

        let height = outline.boundingBoxHeightColumn
        let heightInRange = (0.0...1.0) ~= height
        let clampedHeight = caseWhen(height < 0.0, then: 0.0).when(height > 1.0, then: 1.0).else(height)

        let mediaExists = media.filter(
            media[visualMedia.nameColumn] == outlines[outline.foreignKeys.imageColumn] &&
            media[visualMedia.foreignKeys.galleryColumn] == outlines[outline.foreignKeys.galleryColumn] &&
            media[visualMedia.foreignKeys.toolColumn] == outlines[outline.foreignKeys.toolColumn] &&
            media[visualMedia.foreignKeys.tabColumn] == outlines[outline.foreignKeys.tabColumn] &&
            media[visualMedia.foreignKeys.mapColumn] == outlines[outline.foreignKeys.mapColumn] &&
            media[visualMedia.foreignKeys.gameColumn] == outlines[outline.foreignKeys.gameColumn]
        ).exists.condition

        let columns: [Expressible] = [
            outline.resourceNameColumn,
            outline.colorHexColumn,
            outline.isActiveColumn,
            outline.opacityColumn,
            outline.boundingBoxOriginXColumn,
            outline.boundingBoxOriginYColumn,
            outline.boundingBoxWidthColumn,
            outline.boundingBoxHeightColumn,
            outline.foreignKeys.imageColumn,
            outline.foreignKeys.galleryColumn,
            outline.foreignKeys.tabColumn,
            outline.foreignKeys.toolColumn,
            outline.foreignKeys.mapColumn,
            outline.foreignKeys.gameColumn,
        ]

        let copiedValues: [Expressible] = columns.map { column in
            column.expression.template == height.expression.template ? clampedHeight : column
        }

        let originalCount = try dbConnection.scalar(outlines.count)
        let orphanCount = try dbConnection.scalar(outlines.filter(!mediaExists).count)
        let clampedCount = try dbConnection.scalar(outlines.filter(mediaExists && !heightInRange).count)

        try dbConnection.run(rebuilt.drop(ifExists: true))
        try dbConnection.run(outline.createTableStatement(for: rebuilt, ifNotExists: false))

        let copiedCount = try dbConnection.run(
            rebuilt.insert(columns: columns, outlines.select(copiedValues).filter(mediaExists))
        )

        guard copiedCount == originalCount - orphanCount else {
            throw SQLQueryError.tableCreationError(
                reason: "Rebuilding \(outline.tableName) copied \(copiedCount) rows out of \(originalCount - orphanCount)"
            )
        }

        try dbConnection.run(outlines.drop())

        // With legacy_alter_table off, RENAME validates the whole schema and fails on any object that referenced the old
        // OUTLINE while it is missing (a view created by an app, say). Nothing references OUTLINE_new, so legacy mode
        // renames just as well, without that check. The flag belongs to the connection, so put it back.
        let wasLegacyAlterTable = dbConnection.legacyAlterTable
        dbConnection.legacyAlterTable = true
        defer { dbConnection.legacyAlterTable = wasLegacyAlterTable }

        try dbConnection.run(rebuilt.rename(outlines))

        if clampedCount > 0 {
            Self.logger.warning("Clamped boundingBoxHeight into [0, 1] for \(clampedCount) rows of \(outline.tableName)")
        }

        if orphanCount > 0 {
            Self.logger.warning("Left out \(orphanCount) rows of \(outline.tableName) whose visual media does not exist")
        }
    }
}
