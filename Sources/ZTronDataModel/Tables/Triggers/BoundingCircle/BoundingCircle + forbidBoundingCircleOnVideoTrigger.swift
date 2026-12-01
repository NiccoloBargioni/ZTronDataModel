import Foundation
@preconcurrency import SQLite

extension BoundingCircle {
    /// `forbid_bounding_circle_on_video`: before an insert on `BOUNDING_CIRCLE`, fails with
    /// `cannot attach a bounding circle to a video` when the visual media the new row references is not an `image`.
    ///
    /// A new row that references no visual media is left to the foreign key, which refuses it.
    ///
    /// - Note: Databases created before schema version 1 have a version of this trigger that looks at the type of an
    /// arbitrary visual media that already has a bounding circle instead of the one `NEW` references.
    /// `SchemaMigrator` replaces it.
    func forbidBoundingCircleOnVideo(for dbConnection: Connection) throws {
        let boundingCircle = DomainModel.boundingCircle
        let visualMedia = DomainModel.visualMedia
        let media = visualMedia.table

        let isNewImage = media[visualMedia.nameColumn] == NEW[boundingCircle.foreignKeys.imageColumn] &&
            media[visualMedia.foreignKeys.galleryColumn] == NEW[boundingCircle.foreignKeys.galleryColumn] &&
            media[visualMedia.foreignKeys.toolColumn] == NEW[boundingCircle.foreignKeys.toolColumn] &&
            media[visualMedia.foreignKeys.tabColumn] == NEW[boundingCircle.foreignKeys.tabColumn] &&
            media[visualMedia.foreignKeys.mapColumn] == NEW[boundingCircle.foreignKeys.mapColumn] &&
            media[visualMedia.foreignKeys.gameColumn] == NEW[boundingCircle.foreignKeys.gameColumn]

        let mediaTypeOfNewImage = media
            .select(media[visualMedia.typeColumn])
            .filter(isNewImage)
            .asScalarSubquery

        let createTriggerQuery = boundingCircle.table.createTrigger(
            "forbid_bounding_circle_on_video",
            ifNotExists: true,
            .before,
            .insert,
            when: mediaTypeOfNewImage != "image"
        ) {
            raise(.abort, "cannot attach a bounding circle to a video")
        }

        try dbConnection.run(createTriggerQuery)
    }
}
