import Foundation
@preconcurrency import SQLite

extension Outline {
    /// `forbid_outline_on_video`: before an insert on `OUTLINE`, fails with `cannot attach an outline to a video`
    /// when the visual media the new row references is not an `image`.
    ///
    /// A new row that references no visual media is left to the foreign key, which refuses it.
    ///
    /// - Note: Databases created before schema version 1 have a version of this trigger that looks at the type of an
    /// arbitrary visual media that already has an outline instead of the one `NEW` references. `SchemaMigrator`
    /// replaces it.
    func forbidOutlineOnVideo(for dbConnection: Connection) throws {
        let outline = DomainModel.outline
        let visualMedia = DomainModel.visualMedia
        let media = visualMedia.table

        let isNewImage = media[visualMedia.nameColumn] == NEW[outline.foreignKeys.imageColumn] &&
            media[visualMedia.foreignKeys.galleryColumn] == NEW[outline.foreignKeys.galleryColumn] &&
            media[visualMedia.foreignKeys.toolColumn] == NEW[outline.foreignKeys.toolColumn] &&
            media[visualMedia.foreignKeys.tabColumn] == NEW[outline.foreignKeys.tabColumn] &&
            media[visualMedia.foreignKeys.mapColumn] == NEW[outline.foreignKeys.mapColumn] &&
            media[visualMedia.foreignKeys.gameColumn] == NEW[outline.foreignKeys.gameColumn]

        let mediaTypeOfNewImage = media
            .select(media[visualMedia.typeColumn])
            .filter(isNewImage)
            .asScalarSubquery

        let createTriggerQuery = outline.table.createTrigger(
            "forbid_outline_on_video",
            ifNotExists: true,
            .before,
            .insert,
            when: mediaTypeOfNewImage != "image"
        ) {
            raise(.abort, "cannot attach an outline to a video")
        }

        try dbConnection.run(createTriggerQuery)
    }
}
